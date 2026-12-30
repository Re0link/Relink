package app.rp.relink

import android.content.Context
import android.content.pm.PackageManager
import androidx.core.content.pm.PackageInfoCompat
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

internal object UpdateFile {
    fun installedCode(context: Context): Long = PackageInfoCompat.getLongVersionCode(
        context.packageManager.getPackageInfo(context.packageName, 0))

    fun fetch(file: File, release: JSONObject, cancelled: () -> Boolean, progress: (Long) -> Unit) {
        val total = release.getLong("size")
        val mirror = release.getBoolean("mirror")
        val url = URL(release.getString(if (mirror) "mirrorUrl" else "url"))
        require(url.protocol == "https" && url.userInfo == null)
        require(mirror || (url.host == "download.re0link.com" && url.path.startsWith("/android/")))
        file.parentFile!!.mkdirs()
        var count = file.length()
        require(count <= total)
        if (count == total) {
            progress(total)
            return
        }
        val connection = url.openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 12000
            connection.readTimeout = 15000
            connection.setRequestProperty("Accept-Encoding", "identity")
            if (count > 0) connection.setRequestProperty("Range","bytes=$count-")
            when (connection.responseCode) {
                HttpURLConnection.HTTP_OK -> count = 0
                HttpURLConnection.HTTP_PARTIAL -> require(
                    connection.getHeaderField("Content-Range") == "bytes $count-${total - 1}/$total")
                else -> throw IOException("HTTP ${connection.responseCode}")
            }
            if (cancelled()) return
            connection.inputStream.use { input ->
                file.outputStreamForRange(count).use { out ->
                    val buffer = ByteArray(65536)
                    while (!cancelled()) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        count += n
                        require(count <= total)
                        out.write(buffer,0,n)
                        progress(count)
                    }
                }
            }
            if (!cancelled() && count != total) throw IOException("incomplete")
        } finally {
            connection.disconnect()
        }
    }

    private fun File.outputStreamForRange(offset: Long) = java.io.FileOutputStream(this,offset > 0)

    @Suppress("DEPRECATION")
    fun verify(context: Context, file: File, release: JSONObject) {
        require(file.length() == release.getLong("size"))
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val bytes = ByteArray(65536)
            while (true) {
                val n = input.read(bytes)
                if (n < 0) break
                digest.update(bytes,0,n)
            }
        }
        require(digest.digest().joinToString("") { "%02x".format(it) } == release.getString("sha256"))
        val pm = context.packageManager
        val flags = PackageManager.GET_SIGNATURES
        val info = requireNotNull(pm.getPackageArchiveInfo(file.path, flags))
        val installed = pm.getPackageInfo(context.packageName, flags)
        val version = PackageInfoCompat.getLongVersionCode(info)
        require(info.packageName == context.packageName && version == release.getLong("versionCode") &&
            version > PackageInfoCompat.getLongVersionCode(installed))
        val signers = requireNotNull(installed.signatures)
        require(signers.isNotEmpty() && signers.toSet() == info.signatures?.toSet())
    }
}
