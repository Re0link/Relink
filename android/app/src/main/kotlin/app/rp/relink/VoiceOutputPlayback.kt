package app.rp.relink

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal class VoiceOutputPlayback(context: Context, messenger: BinaryMessenger) {
    private val directory = File(context.filesDir, "voice-output").canonicalFile
    private val channel = MethodChannel(messenger, "app.rp.preview/voice_output")
    private val audio = context.getSystemService(AudioManager::class.java)
    private val metadata = Executors.newSingleThreadExecutor()
    private var player: MediaPlayer? = null
    private var pending: MethodChannel.Result? = null
    private var activeFile: File? = null
    private var activeRequest: Long? = null
    private var restoreAudio: (() -> Unit)? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    val options = call.arguments as? Map<*, *>
                    val requestedRate = (options?.get("rate") as? Number)?.toFloat() ?: 1f
                    val rate = if (requestedRate.isFinite()) requestedRate.coerceIn(0.7f, 1.5f) else 1f
                    val request = (options?.get("request") as? Number)?.toLong()
                    if (options == null || request == null) {
                        result.error("voice_request", "无效的播放请求", null)
                    } else {
                        play(request, options["path"] as? String, options["earpiece"] == true, rate, result)
                    }
                }
                "duration" -> duration(call.arguments as? String, result)
                "stop" -> {
                    val request = (call.arguments as? Number)?.toLong()
                    if (request != null && request == activeRequest) finish()
                    result.success(null)
                }
                "stopPreview" -> {
                    if (activeFile?.name?.startsWith("preview-") == true) finish()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun audioFile(path: String?): File? = VoiceOutputFiles.resolve(directory, path)

    private fun duration(path: String?, result: MethodChannel.Result) {
        metadata.execute {
            val file = audioFile(path)
            val millis = file?.let {
                runCatching {
                    val retriever = MediaMetadataRetriever()
                    try {
                        retriever.setDataSource(file.path)
                        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toIntOrNull()
                    } finally { retriever.release() }
                }.getOrNull()
            }
            result.success(millis)
        }
    }

    private fun play(request: Long, path: String?, earpiece: Boolean, rate: Float, result: MethodChannel.Result) {
        finish()
        val file = audioFile(path)
        if (file == null) {
            result.error("voice_file", "这条语音的音频已不可用", null)
            return
        }
        try {
            val media = MediaPlayer()
            player = media
            pending = result
            activeRequest = request
            activeFile = file
            if (earpiece) useEarpiece()
            media.setAudioAttributes(AudioAttributes.Builder()
                .setUsage(if (earpiece) AudioAttributes.USAGE_VOICE_COMMUNICATION else AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build())
            media.setDataSource(file.path)
            media.setOnPreparedListener { ready ->
                if (player === ready && runCatching {
                    if (rate == 1f) ready.start()
                    else ready.playbackParams = PlaybackParams().setPitch(1f).setSpeed(rate)
                }.isFailure) finish(failed = true)
            }
            media.setOnCompletionListener { completed -> if (player === completed) finish() }
            media.setOnErrorListener { failed, _, _ ->
                if (player === failed) finish(failed = true)
                true
            }
            media.prepareAsync()
        } catch (_: Exception) {
            if (pending == null) pending = result
            finish(failed = true)
        }
    }

    @Suppress("DEPRECATION")
    private fun useEarpiece() {
        val mode = audio.mode
        if (Build.VERSION.SDK_INT >= 31) {
            val previous = audio.communicationDevice
            val target = audio.availableCommunicationDevices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
                ?: error("No earpiece")
            restoreAudio = {
                if (previous != null) audio.setCommunicationDevice(previous) else audio.clearCommunicationDevice()
                audio.mode = mode
            }
            audio.mode = AudioManager.MODE_IN_COMMUNICATION
            check(audio.setCommunicationDevice(target))
        } else {
            val speaker = audio.isSpeakerphoneOn
            restoreAudio = { audio.isSpeakerphoneOn = speaker; audio.mode = mode }
            audio.mode = AudioManager.MODE_IN_COMMUNICATION
            audio.isSpeakerphoneOn = false
        }
    }

    private fun finish(failed: Boolean = false) {
        val media = player
        player = null
        activeRequest = null
        activeFile = null
        media?.release()
        restoreAudio?.let { runCatching(it) }
        restoreAudio = null
        val result = pending
        pending = null
        if (failed) result?.error("voice_playback", "语音播放失败", null) else result?.success(null)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        finish()
        metadata.shutdown()
    }
}
