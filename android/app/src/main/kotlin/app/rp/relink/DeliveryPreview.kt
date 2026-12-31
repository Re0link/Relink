package app.rp.relink

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.ZipFile

internal fun previewDelivery(cache: File, id: String, ext: String, page: Int): Any? {
    require(id.matches(Regex("[a-f0-9]{32}")))
    val file = File(cache, "deliveries/$id")
    if (ext == "zip") {
        return ZipFile(file).use { zip ->
            val names = zip.entries().asSequence().take(200).map { it.name.take(256) }.toList()
            mapOf("entries" to names, "count" to zip.size())
        }
    }
    if (ext != "pdf") return null
    ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
        PdfRenderer(fd).use { pdf ->
            pdf.openPage(page.coerceAtLeast(0)).use { current ->
                val max = if (page < 0) 760 else 1800
                val scale = minOf((if (page < 0) 600f else 1280f) / current.width, max.toFloat() / current.height)
                val bitmap = Bitmap.createBitmap((current.width * scale).toInt().coerceAtLeast(1),
                    (current.height * scale).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
                try {
                    bitmap.eraseColor(Color.WHITE)
                    current.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val data = ByteArrayOutputStream()
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, data)
                    return mapOf("count" to pdf.pageCount, "image" to data.toByteArray())
                } finally {
                    bitmap.recycle()
                }
            }
        }
    }
}
