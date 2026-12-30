package app.rp.relink

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.concurrent.Executor
import org.json.JSONObject

internal class WorkspaceTree(private val activity: Activity, private val io: Executor) {
    private var pending: MethodChannel.Result? = null
    private val resolver get() = activity.contentResolver
    private val root get() = LocalDshHost.workspace(activity)
    private val columns = arrayOf("document_id", "_display_name", "mime_type", "_size", "last_modified")

    @Suppress("DEPRECATION")
    fun pick(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("workspace_busy", "目录选择器已打开", null)
            return
        }
        try {
            pending = result
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            ), requestCode)
        } catch (_: Exception) {
            pending = null
            result.error("workspace_picker", "系统目录选择器不可用", null)
        }
    }

    fun result(resultCode: Int, data: Intent?) {
        val reply = pending ?: return
        pending = null
        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || tree == null) {
            reply.success(null)
            return
        }
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        run(reply) {
            check((data?.flags ?: 0) and flags == flags) { "请选择可读写的目录" }
            resolver.takePersistableUriPermission(tree, flags)
            val id = DocumentsContract.getTreeDocumentId(tree)
            val uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
            val label = resolver.query(uri, columns, null, null, null)?.use {
                if (it.moveToFirst()) it.getString(1) else null
            }
            mapOf("uri" to tree.toString(), "label" to (label ?: id.substringAfterLast('/')))
        }
    }

    fun close() {
        pending?.success(null)
        pending = null
    }

    fun sync(arguments: Map<*, *>?, push: Boolean, result: MethodChannel.Result) = run(result) {
        val binding = arguments?.get("binding") as? String ?: error("工作区配置缺失")
        check(binding.matches(Regex("[a-zA-Z0-9_-]+"))) { "工作区配置无效" }
        val tree = Uri.parse(arguments?.get("uri") as String)
        check(resolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission && it.isWritePermission }) {
            "目录权限已失效，请重新选择"
        }
        val cache = File(root, "linked/$binding").also { it.mkdirs() }.canonicalFile
        check(cache.parentFile == File(root, "linked").canonicalFile)
        val workspace = File(cache, "files").also { it.mkdir() }
        val manifest = File(cache, "baseline.json")
        val before = if (manifest.isFile) JSONObject(manifest.readText()) else JSONObject()
        val after = if (push) publish(tree, workspace, before) else fetch(tree, workspace, before)
        val temp = File(cache, "baseline.tmp")
        temp.writeText(after.toString())
        Files.move(temp.toPath(), manifest.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        if (push) null else workspace.path
    }

    private data class Document(val uri: Uri, val id: String, val name: String, val dir: Boolean, val stamp: String)

    private fun children(tree: Uri, id: String): List<Document> {
        val listing = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        return checkNotNull(resolver.query(listing, columns, null, null, null)) { "无法读取所选目录" }.use {
            buildList {
                while (it.moveToNext()) {
                    val name = it.getString(1) ?: continue
                    if (name.startsWith('.') || name.any { c -> c == '/' || c == '\\' || c.isISOControl() }) continue
                    val key = it.getString(0)
                    add(Document(DocumentsContract.buildDocumentUriUsingTree(tree, key), key, name,
                        it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR,
                        "$key:${it.getLong(3)}:${it.getLong(4)}"))
                }
            }.also { docs -> check(docs.map { doc -> doc.name }.toSet().size == docs.size) { "目录内有重名文件" } }
        }
    }

    private fun fetch(tree: Uri, workspace: File, before: JSONObject): JSONObject {
        val after = JSONObject()
        fun visit(id: String, path: String, depth: Int) {
            check(depth <= 30) { "目录层级过深" }
            for (doc in children(tree, id)) {
                val relative = path + doc.name
                val file = child(workspace, relative)
                if (doc.dir) {
                    check(file.isDirectory || file.mkdirs()) { "文件和目录重名：$relative" }
                    visit(doc.id, "$relative/", depth + 1)
                    continue
                }
                val old = before.optJSONObject(relative)
                if (old != null && file.isFile && file.sha() != old.optString("local")) {
                    check(old.optString("remote") == doc.stamp) { "目录外也修改了 $relative，请先解决冲突" }
                    after.put(relative, old)
                    continue
                }
                if (file.exists() && old == null) {
                    val hash = file.sha()
                    check(checkNotNull(resolver.openInputStream(doc.uri)).use { it.sha() } == hash) {
                        "目录外出现同名文件：$relative"
                    }
                    after.put(relative, record(doc.stamp, hash))
                    continue
                }
                if (old?.optString("remote") != doc.stamp || !file.isFile || doc.stamp.endsWith(":0")) {
                    val temp = Files.createTempFile(file.parentFile!!.toPath(), ".pull-", ".tmp")
                    try {
                        checkNotNull(resolver.openInputStream(doc.uri)).use { input ->
                            Files.newOutputStream(temp).use { output -> input.copyTo(output) }
                        }
                        Files.move(temp, file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
                    } finally {
                        Files.deleteIfExists(temp)
                    }
                }
                after.put(relative, record(doc.stamp, file.sha()))
            }
        }
        visit(DocumentsContract.getTreeDocumentId(tree), "", 0)
        for (name in before.keys()) {
            if (after.has(name)) continue
            val file = child(workspace, name)
            check(!file.isFile || file.sha() == before.getJSONObject(name).getString("local")) {
                "目录外已移除本机改动的文件：$name"
            }
            if (file.isFile) Files.delete(file.toPath())
        }
        return after
    }

    private fun publish(tree: Uri, workspace: File, before: JSONObject): JSONObject {
        val after = JSONObject(before.toString())
        fun visit(id: String, path: String, dir: File) {
            val remote = children(tree, id).associateBy { it.name }
            for (file in dir.listFiles().orEmpty()) {
                if (file.name.startsWith('.') || file.canonicalFile != file.absoluteFile) continue
                val name = path + file.name
                val existing = remote[file.name]
                if (file.isDirectory) {
                    if (existing == null && file.list().isNullOrEmpty()) continue
                    check(existing == null || existing.dir) { "文件和目录重名：$name" }
                    val nestedId = existing?.id ?: DocumentsContract.getDocumentId(create(tree, id,
                        DocumentsContract.Document.MIME_TYPE_DIR, file.name))
                    visit(nestedId, "$name/", file)
                    continue
                }
                if (!file.isFile) continue
                val old = before.optJSONObject(name)
                val hash = file.sha()
                if (hash == old?.optString("local")) continue
                check(!before.has(name) && existing == null ||
                    existing != null && !existing.dir && existing.stamp == old?.optString("remote")) {
                    "目录外也修改了 $name，请先解决冲突"
                }
                if (existing != null && existing.stamp.endsWith(":0")) {
                    val remoteHash = checkNotNull(resolver.openInputStream(existing.uri)).use { it.sha() }
                    check(remoteHash == old?.optString("local")) { "目录外也修改了 $name，请先解决冲突" }
                }
                val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
                    ?: "application/octet-stream"
                val uri = existing?.uri ?: create(tree, id, mime, file.name)
                file.inputStream().use { input ->
                    checkNotNull(resolver.openOutputStream(uri, "rwt")).use { input.copyTo(it) }
                }
                val updated = checkNotNull(children(tree, id).firstOrNull { it.name == file.name }) { "无法确认保存：$name" }
                after.put(name, record(updated.stamp, hash))
                saveProgress(workspace, after)
            }
        }
        visit(DocumentsContract.getTreeDocumentId(tree), "", workspace)
        return after
    }

    private fun saveProgress(workspace: File, data: JSONObject) {
        val dir = workspace.parentFile!!
        val temp = File(dir, "baseline.write")
        temp.writeText(data.toString())
        Files.move(temp.toPath(), File(dir, "baseline.json").toPath(),
            StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
    }

    private fun create(tree: Uri, id: String, mime: String, name: String): Uri =
        checkNotNull(DocumentsContract.createDocument(resolver,
            DocumentsContract.buildDocumentUriUsingTree(tree, id), mime, name)) { "无法创建 $name" }

    private fun record(remote: String, local: String) = JSONObject().put("remote", remote).put("local", local)

    private fun child(dir: File, relative: String): File = File(dir, relative).also {
        check(it.absoluteFile == it.canonicalFile && it.path.startsWith(dir.path + File.separator)) { "文件路径无效" }
    }

    private fun File.sha() = inputStream().use { it.sha() }

    private fun java.io.InputStream.sha(): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(65536)
        while (true) {
            val n = read(buffer)
            if (n < 0) break
            digest.update(buffer, 0, n)
        }
        return android.util.Base64.encodeToString(digest.digest(), android.util.Base64.NO_WRAP)
    }

    private fun run(result: MethodChannel.Result, call: () -> Any?) {
        io.execute {
            try {
                val value = call()
                activity.runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                activity.runOnUiThread { result.error("workspace_access", error.message ?: "无法访问所选目录", null) }
            }
        }
    }

    companion object { const val requestCode = 1209 }
}
