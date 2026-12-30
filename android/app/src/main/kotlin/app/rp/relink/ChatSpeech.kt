package app.rp.relink

import android.Manifest
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.NoiseSuppressor
import android.os.Handler
import android.os.Looper
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.sqrt

internal class ChatSpeech(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {
    private val methods = MethodChannel(messenger, "app.rp.preview/chat_speech")
    private val events = EventChannel(messenger, "app.rp.preview/chat_speech/events")
    private val handler = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var session: Session? = null
    private var permissionPending = false

    private class Session(val id: Int, val result: MethodChannel.Result, val call: Boolean) {
        var started = false
        var ready = false
        @Volatile var stopped = false
        @Volatile var cancelled = false
    }

    init {
        events.setStreamHandler(this)
        methods.setMethodCallHandler { call, reply ->
            val id = call.argument<Int>("id")
            when (call.method) {
                "available" -> reply.success(activity.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE))
                "start" -> if (id == null) reply.error("invalid_session", null, null)
                    else begin(id, reply, call.argument<Boolean>("call") == true)
                "stop" -> {
                    session?.takeIf { it.id == id }?.let {
                        it.stopped = true
                        if (!it.started) finish(it)
                    }
                    reply.success(null)
                }
                "cancel" -> {
                    session?.takeIf { it.id == id }?.let { finish(it) }
                    reply.success(null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        session?.takeIf { it.ready && !it.stopped }?.let { emit(it, "ready", true) }
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        cancel()
    }

    private fun begin(id: Int, result: MethodChannel.Result, call: Boolean) {
        if (session != null) {
            result.error("speech_busy", null, null)
            return
        }
        val next = Session(id, result, call)
        session = next
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            start(next)
        } else {
            emit(next, "permission", true)
            if (permissionPending) return
            permissionPending = true
            try {
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), permissionRequest)
            } catch (_: RuntimeException) {
                permissionPending = false
                finish(next, error = "speech_permission")
            }
        }
    }

    fun onPermissionsResult(granted: Boolean) {
        permissionPending = false
        val current = session ?: return
        if (current.started) return
        if (granted) start(current) else finish(current, error = "speech_permission")
    }

    private fun start(current: Session) {
        current.started = true
        emit(current, "starting", true)
        Thread({
            try {
                val wave = capture(current)
                if (current.cancelled) return@Thread
                val encoded = if (wave.position() > headerSize) {
                    Base64.encodeToString(wave.array(), 0, wave.position(), Base64.NO_WRAP)
                } else null
                handler.post { finish(current, encoded) }
            } catch (_: Exception) {
                handler.post { finish(current, error = "speech_failed") }
            }
        }, "relink-speech").start()
    }

    @SuppressLint("MissingPermission")
    private fun capture(current: Session): ByteBuffer {
        val channel = AudioFormat.CHANNEL_IN_MONO
        val format = AudioFormat.ENCODING_PCM_16BIT
        val minimum = AudioRecord.getMinBufferSize(rate, channel, format)
        check(minimum > 0)
        val wave = ByteBuffer.allocate(headerSize + rate * 2 * maxSeconds).order(ByteOrder.LITTLE_ENDIAN)
        wave.position(headerSize)
        val recorder = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION,
            rate, channel, format, maxOf(minimum * 2, rate))
        val suppressor = if (current.call) runCatching {
            NoiseSuppressor.create(recorder.audioSessionId)
        }.getOrNull() else null
        try {
            if (current.stopped) return wave
            if (suppressor != null) runCatching { suppressor.setEnabled(true) }
            recorder.startRecording()
            check(recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING)
            val block = ShortArray(rate / 20)
            val window = if (current.call) CallSpeechWindow(rate) else null
            var previous = -1f
            // Only changed levels cross the channel during capture. Encode the
            // complete WAV once on release, and discard cancelled audio in memory.
            while (!current.stopped && wave.remaining() >= 2) {
                val count = recorder.read(block, 0, minOf(block.size, wave.remaining() / 2))
                check(count > 0)
                var power = 0L
                for (index in 0 until count) {
                    val sample = block[index]
                    if (window == null) wave.putShort(sample)
                    power += sample * sample
                }
                val rms = sqrt(power.toDouble() / count)
                val wasActive = window?.active() == true
                if (window != null) {
                    if (window.accept(block, count, rms, wave)) break
                    if (!wasActive && window.active()) handler.post {
                        emit(current, "speech", true)
                    }
                }
                val level = window?.level() ?: (rms / 3200).toFloat().coerceAtMost(1f)
                if (abs(previous - level) < .02f && !(level == 0f && previous > 0f)) continue
                previous = level
                handler.post {
                    if (session === current && !current.stopped) {
                        current.ready = true
                        emit(current, "level", level)
                    }
                }
            }
        } finally {
            runCatching { suppressor?.release() }
            recorder.release()
        }
        if (!current.cancelled) {
            if (current.call) CallSpeechWindow.amplify(wave, headerSize)
            val size = wave.position()
            wave.rewind()
            wave.put("RIFF".toByteArray()).putInt(size - 8).put("WAVEfmt ".toByteArray())
            wave.putInt(16).putShort(1).putShort(1).putInt(rate).putInt(rate * 2)
            wave.putShort(2).putShort(16).put("data".toByteArray()).putInt(size - headerSize)
            wave.position(size)
        }
        return wave
    }

    private fun emit(current: Session, type: String, value: Any) {
        if (session === current) sink?.success(mapOf("id" to current.id, "type" to type, "value" to value))
    }

    private fun finish(current: Session, audio: String? = null, error: String? = null) {
        if (session !== current) return
        session = null
        current.cancelled = true
        current.stopped = true
        if (error != null) current.result.error(error, null, null)
        else current.result.success(audio)
    }

    fun cancel() { session?.let { finish(it) } }

    fun dispose() {
        cancel()
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
    }

    companion object {
        const val permissionRequest = 1213
        private const val rate = 16000
        private const val headerSize = 44
        private const val maxSeconds = 120
    }
}
