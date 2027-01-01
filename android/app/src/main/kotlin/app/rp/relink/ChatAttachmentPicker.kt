package app.rp.relink

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.ByteArrayInputStream
import java.io.File
import java.util.concurrent.Executor

class ChatCaptureProvider : FileProvider()

internal class ChatAttachmentPicker(
    private val activity: Activity,
    private val fileIo: Executor,
    private val decodePhoto: (Uri) -> ByteArray,
) {
    private data class Selection(
        val result: MethodChannel.Result, val photo: Boolean,
        val capture: File? = null, val uri: Uri? = null,
    )

    private fun sourceMedia(type: String?) =
        type?.startsWith("video/") == true || type?.startsWith("audio/") == true

    private var pending: Selection? = null

    @Suppress("DEPRECATION")
    fun pick(source: String?, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("attachment_busy", "请选择完当前附件", null)
            return
        }
        var capture: File? = null
        try {
            val fallback = Intent(Intent.ACTION_OPEN_DOCUMENT)
                .setType(when (source) {
                    "photos" -> "image/*"
                    "audio" -> "audio/*"
                    "video" -> "video/*"
                    else -> "*/*"
                })
                .addCategory(Intent.CATEGORY_OPENABLE)
            val intent = when (source) {
                "camera" -> {
                    val folder = File(activity.cacheDir, "chat-captures").apply { mkdirs() }
                    val file = File.createTempFile("capture-", ".jpg", folder)
                    capture = file
                    val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.chat-capture", file)
                    pending = Selection(result, photo = true, capture = file, uri = uri)
                    Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                        .putExtra(MediaStore.EXTRA_OUTPUT, uri)
                        .apply {
                            clipData = ClipData.newRawUri("capture", uri)
                            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                }
                "photos" -> if (Build.VERSION.SDK_INT >= 33) Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*") else fallback
                "files", "audio", "video" -> fallback
                else -> {
                    result.error("attachment_source", "无法识别的附件来源", null)
                    return
                }
            }
            if (pending == null) pending = Selection(result, photo = source == "photos")
            try {
                activity.startActivityForResult(intent, requestCode)
            } catch (error: ActivityNotFoundException) {
                if (intent.action != MediaStore.ACTION_PICK_IMAGES) throw error
                activity.startActivityForResult(fallback, requestCode)
            }
        } catch (_: Exception) {
            pending = null
            capture?.delete()
            result.error("attachment_picker", "无法打开这个附件来源", null)
        }
    }

    fun receive(resultCode: Int, data: Intent?) {
        val selection = pending ?: return
        pending = null
        val uri = selection.uri ?: data?.data
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content") {
            selection.capture?.delete()
            selection.result.success(null)
            return
        }
        fileIo.execute {
            try {
                val resolver = activity.contentResolver
                val name = if (selection.capture != null) "拍摄照片.jpg" else
                    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null }
                        ?.replace(Regex("[\\\\/\\p{Cntrl}]"), "_")?.take(180)
                        ?.takeIf { it.isNotBlank() } ?: "附件"
                val type = if (selection.capture != null) "image/jpeg" else resolver.getType(uri)
                val isImage = selection.photo || type in imageTypes
                val convert = isImage && (type !in imageTypes || (selection.capture?.length() ?: 0) > imageLimit)
                val bytes = if (convert) decodePhoto(uri) else readBytes(uri, if (isImage) imageLimit else fileLimit)
                val mime = when {
                    convert && bytes.firstOrNull() == 0x89.toByte() -> "image/png"
                    convert -> "image/jpeg"
                    isImage || sourceMedia(type) -> type
                    else -> null
                }
                val displayName = if (convert) "${name.substringBeforeLast('.')}.${if (mime == "image/png") "png" else "jpg"}" else name
                val bounds = if (isImage) BitmapFactory.Options().apply {
                    inJustDecodeBounds = true
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, this)
                } else null
                val orientation = if ((bounds?.outMimeType ?: mime) == "image/jpeg") runCatching {
                    ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
                }.getOrDefault(1) else 1
                val width = if (orientation in 5..8) bounds?.outHeight else bounds?.outWidth
                val height = if (orientation in 5..8) bounds?.outWidth else bounds?.outHeight
                activity.runOnUiThread {
                    selection.result.success(mapOf("name" to displayName, "bytes" to bytes, "mediaType" to mime,
                        "width" to width, "height" to height))
                }
            } catch (error: IllegalArgumentException) {
                activity.runOnUiThread { selection.result.error("attachment_size", error.message, null) }
            } catch (_: Exception) {
                activity.runOnUiThread { selection.result.error("attachment_read", "无法读取这个附件，请重新选择", null) }
            } finally {
                selection.capture?.delete()
            }
        }
    }

    private fun readBytes(uri: Uri, limit: Int): ByteArray {
        val source = checkNotNull(activity.contentResolver.openInputStream(uri))
        return source.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(32 * 1024)
            while (true) {
                val length = input.read(buffer)
                if (length < 0) break
                require(output.size() + length <= limit) { "附件太大，请选择 ${limit / (1024 * 1024)} MB 以内的文件" }
                output.write(buffer, 0, length)
            }
            require(output.size() > 0) { "附件为空" }
            output.toByteArray()
        }
    }

    fun dispose() {
        pending?.capture?.delete()
        pending?.result?.success(null)
        pending = null
    }

    companion object {
        const val requestCode = 1208
        private const val imageLimit = 10 * 1024 * 1024
        private const val fileLimit = 20 * 1024 * 1024
        private val imageTypes = setOf("image/jpeg", "image/png", "image/webp", "image/gif")
    }
}
