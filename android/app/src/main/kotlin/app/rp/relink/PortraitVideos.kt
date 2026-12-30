package app.rp.relink

import android.content.Context
import android.net.Uri
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import java.io.ByteArrayOutputStream
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry.SurfaceProducer
import java.io.File

// Each edit session asks once. Dragging handles only seeks the preview player.
internal fun portraitFilmstrip(path: String): List<ByteArray?> {
    val source = MediaMetadataRetriever()
    try {
        source.setDataSource(path)
        val ms = source.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            ?: return emptyList()
        return List(8) { index ->
            val time = ms * 1000L * (2 * index + 1) / 16
            val mode = MediaMetadataRetriever.OPTION_CLOSEST
            val frame = if (Build.VERSION.SDK_INT >= 27) {
                source.getScaledFrameAtTime(time, mode, 144, 144)
            } else {
                source.getFrameAtTime(time, mode)?.let { raw ->
                    val scale = 144.0 / maxOf(raw.width, raw.height)
                    Bitmap.createScaledBitmap(raw, maxOf(1, (raw.width * scale).toInt()),
                        maxOf(1, (raw.height * scale).toInt()), true).also { if (it !== raw) raw.recycle() }
                }
            }
            frame?.let {
                try {
                    val bytes = ByteArrayOutputStream()
                    it.compress(Bitmap.CompressFormat.JPEG, 80, bytes)
                    bytes.toByteArray()
                } finally { it.recycle() }
            }
        }
    } finally { source.release() }
}

internal class PortraitVideos(
    private val context: Context,
    private val engine: FlutterEngine,
) : FlutterEngine.EngineLifecycleListener {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "relink/portrait")
    private val tracks = mutableMapOf<Long, Track>()
    private var foreground = true

    init {
        engine.addEngineLifecycleListener(this)
        channel.setMethodCallHandler { call, result ->
            val id = call.argument<Number>("id")!!.toLong()
            when (call.method) {
                "open" -> {
                    val path = call.argument<String>("path")!!
                    try {
                        val uri = Uri.fromFile(File(path))
                        val track = Track(id, result)
                        tracks[id] = track
                        val item = MediaItem.Builder().setUri(uri)
                        val start = call.argument<Number>("startMs")?.toLong() ?: 0L
                        val end = call.argument<Number>("endMs")?.toLong()
                        if (start > 0 || end != null) {
                            val clip = MediaItem.ClippingConfiguration.Builder().setStartPositionMs(start)
                            if (end != null) clip.setEndPositionMs(end)
                            item.setClippingConfiguration(clip.build())
                        }
                        track.start(item.build(), call.argument<Boolean>("once") == true)
                    } catch (e: Exception) {
                        val track = tracks.remove(id)
                        if (track != null) track.release(e.message)
                        else result.error("video", e.message, null)
                    }
                }
                "waitEnded" -> {
                    val track = tracks[id]
                    if (track == null) result.success(null) else track.waitEnded(result)
                }
                "visible" -> {
                    tracks[id]?.apply {
                        visible = call.argument<Boolean>("visible")!!
                        updatePlayback()
                    }
                    result.success(null)
                }
                "close" -> {
                    tracks.remove(id)?.release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private inner class Track(
        val id: Long,
        var firstFrame: MethodChannel.Result?,
    ) : Player.Listener, SurfaceProducer.Callback {
        val producer = engine.renderer.createSurfaceProducer()
        var visible = true
        private var player: ExoPlayer? = null

        private var ended = false
        private var completion: MethodChannel.Result? = null

        // One completion per reaction, no position polling or periodic events.
        fun waitEnded(result: MethodChannel.Result) {
            if (ended) result.success(null) else completion = result
        }

        private fun finish() {
            ended = true
            completion?.success(null)
            completion = null
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState == Player.STATE_ENDED) finish()
        }

        fun start(item: MediaItem, once: Boolean) {
            val video = ExoPlayer.Builder(context).build()
            player = video
            video.trackSelectionParameters = video.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true).build()
            video.volume = 0f
            video.repeatMode = if (once) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
            producer.setCallback(this)
            video.setVideoSurface(producer.surface)
            video.addListener(this)
            video.setMediaItem(item)
            updatePlayback()
            video.prepare()
        }

        fun updatePlayback() {
            player?.playWhenReady = foreground && visible
        }

        // READY can precede the first decoded frame. Reply only once, after the
        // decoder has delivered a frame to this track's own Flutter surface.
        override fun onRenderedFirstFrame() {
            val result = firstFrame ?: return
            val size = player?.videoSize ?: return
            firstFrame = null
            val ratio = if (size.width > 0 && size.height > 0) {
                size.width * size.pixelWidthHeightRatio.toDouble() / size.height
            } else 1.0
            result.success(mapOf("texture" to producer.id(), "ratio" to ratio))
        }

        override fun onPlayerError(error: PlaybackException) {
            if (firstFrame != null && tracks.remove(id) === this) release(error.message)
            else finish()
        }

        override fun onSurfaceCleanup() {
            player?.clearVideoSurface()
        }

        override fun onSurfaceAvailable() {
            player?.setVideoSurface(producer.surface)
        }

        fun release(error: String? = null) {
            finish()
            val pending = firstFrame
            firstFrame = null
            producer.setCallback(null)
            player?.removeListener(this)
            player?.release()
            player = null
            producer.release()
            if (error == null) pending?.success(null)
            else pending?.error("video", error, null)
        }
    }

    fun foreground(value: Boolean) {
        foreground = value
        tracks.values.forEach { it.updatePlayback() }
    }

    override fun onPreEngineRestart() {
        tracks.values.forEach { it.release() }
        tracks.clear()
    }

    override fun onEngineWillDestroy() = onPreEngineRestart()

    fun dispose() {
        channel.setMethodCallHandler(null)
        engine.removeEngineLifecycleListener(this)
        onPreEngineRestart()
    }
}
