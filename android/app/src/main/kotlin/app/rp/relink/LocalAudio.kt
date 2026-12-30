package app.rp.relink

import android.app.Activity
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class LocalAudio(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "app.rp.preview/local_audio")
    private var pickResult: MethodChannel.Result? = null
    private var playResult: MethodChannel.Result? = null
    private var player: MediaPlayer? = null
    private var source: Uri? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickTrack" -> pick(result)
                "play" -> play(call.arguments as? String, result)
                "pause" -> {
                    player?.pause()
                    result.success(null)
                }
                "releaseTrack" -> {
                    val uri = Uri.parse(call.arguments as String)
                    if (source == uri) releasePlayer()
                    try {
                        activity.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (_: SecurityException) {
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun pick(result: MethodChannel.Result) {
        if (pickResult != null) {
            result.error("track_busy", "正在选择音乐", null)
            return
        }
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .setType("audio/*")
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION),
                requestCode,
            )
            pickResult = result
        } catch (_: android.content.ActivityNotFoundException) {
            result.error("track_picker", "系统文件选择器不可用", null)
        }
    }

    fun onActivityResult(resultCode: Int, data: Intent?) {
        val result = pickResult ?: return
        pickResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            check(uri.scheme == "content")
            val name = activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
                ?.substringBeforeLast('.')
                ?.takeIf { it.isNotBlank() } ?: "本地音乐"
            activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            result.success(mapOf("uri" to uri.toString(), "name" to name))
        } catch (_: Exception) {
            result.error("track_permission", "无法读取这首音乐", null)
        }
    }

    private fun play(url: String?, result: MethodChannel.Result) {
        val uri = url?.let(Uri::parse)
        if (uri?.scheme != "content" || playResult != null) {
            result.error("track_invalid", "无法播放这首音乐", null)
            return
        }
        try {
            if (source == uri) {
                checkNotNull(player).start()
                result.success(null)
                return
            }
            releasePlayer()
            val upcoming = MediaPlayer()
            player = upcoming
            source = uri
            playResult = result
            upcoming.setAudioAttributes(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build(),
            )
            upcoming.setDataSource(activity, uri)
            upcoming.isLooping = true
            upcoming.setOnPreparedListener {
                val pending = playResult
                playResult = null
                try {
                    it.start()
                    pending?.success(null)
                } catch (_: IllegalStateException) {
                    releasePlayer()
                    pending?.error("track_play", "无法播放这首音乐", null)
                }
            }
            upcoming.setOnErrorListener { _, _, _ ->
                val pending = playResult
                playResult = null
                releasePlayer()
                if (pending != null) pending.error("track_play", "无法播放这首音乐", null)
                else channel.invokeMethod("stopped", null)
                true
            }
            upcoming.prepareAsync()
        } catch (_: Exception) {
            playResult = null
            releasePlayer()
            result.error("track_play", "无法播放这首音乐", null)
        }
    }

    private fun releasePlayer() {
        player?.release()
        player = null
        source = null
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pickResult?.success(null)
        pickResult = null
        playResult?.error("track_play", "播放已取消", null)
        playResult = null
        releasePlayer()
    }

    companion object {
        const val requestCode = 1207
    }
}
