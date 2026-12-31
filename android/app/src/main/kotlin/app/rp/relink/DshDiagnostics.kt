package app.rp.relink

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.SystemClock
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

internal object DshDiagnostics {
    private var journal: DshJournal? = null
    private val sequence = AtomicInteger()
    private val session = System.currentTimeMillis().toString(36)
    private val taskWriter = ThreadPoolExecutor(0, 1, 30, TimeUnit.SECONDS, LinkedBlockingQueue())

    // Service transitions only. Never put a role, message or exception text in this log.
    fun task(context: Context, event: String, error: Exception? = null) {
        val app = context.applicationContext
        val detail = error?.let { " error=${it.javaClass.simpleName}" }.orEmpty()
        taskWriter.execute {
            runCatching { log(app).record("session=$session task=$event$detail", error != null) }
        }
    }

    @Synchronized private fun log(context: Context): DshJournal =
        journal ?: DshJournal(File(context.noBackupFilesDir, "diagnostics")).also { journal = it }

    class Attempt(private val context: Context, action: String) {
        private val id = "$session-${sequence.incrementAndGet()}"
        private val start = SystemClock.elapsedRealtime()
        init { mark("begin action=$action freeMiB=${context.noBackupFilesDir.usableSpace / 1048576}") }
        fun mark(event: String, failed: Boolean = false) {
            runCatching { log(context).record("id=$id +${SystemClock.elapsedRealtime() - start}ms $event", failed) }
        }
    }

    fun client(context: Context, stage: String?, reason: String?, ms: Long) {
        if (stage !in setOf("handshake", "sessions", "ready", "attachmentPrepare", "attachmentUpload", "attachmentSubmit")) return
        val code = when (reason) {
            "timeout", "socket", "connection", "http", "format", "size", "invalid", "other", "ok" -> reason
            else -> "unknown"
        }
        runCatching { log(context).record("session=$session client=$stage result=$code elapsedMs=$ms", code != "ok") }
    }

    fun report(context: Context, phase: String): String = buildString {
        val pkg = context.packageManager.getPackageInfo(context.packageName, 0)
        appendLine("Relink / 本机服务诊断  ${java.util.Date()}")
        val version = androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(pkg)
        appendLine("app=${pkg.versionName} build=$version session=$session phase=$phase")
        appendLine("device=${Build.MANUFACTURER} ${Build.MODEL} android=${Build.VERSION.RELEASE} sdk=${Build.VERSION.SDK_INT}")
        appendLine("abis=${Build.SUPPORTED_ABIS.joinToString()} process64=${android.os.Process.is64Bit()}")
        runCatching {
            val status = AndroidSettings.status(context, "permissions")
            appendLine("backgroundAllowed=${status["background"]} batteryExempt=${status["battery"]}")
            val overlay = TaskOverlay.status(context)
            appendLine("enhancedKeepAlive=${overlay["enabled"]} overlayAllowed=${overlay["overlay"]}")
        }
        val root = context.noBackupFilesDir
        appendLine("freeMiB=${root.usableSpace / 1048576} totalMiB=${root.totalSpace / 1048576} alive=${LocalDshHost.isAlive()}")
        runCatching {
            val revision = context.assets.open("dsh/revision").bufferedReader().use { it.readText().trim() }
            if (revision.matches(Regex("[a-f0-9]{20}"))) {
                val runtime = File(root, "dsh/runtime/$revision")
                appendLine("revision=$revision installed=${runtime.isDirectory}")
                for (path in listOf("app/android-local-host.mjs", "app/android-credentials.mjs",
                    "app/local-host.mjs", "app/android-node-bootstrap.cjs", "rootfs/usr/bin/node")) {
                    appendLine("$path bytes=${File(runtime, path).length()}")
                }
            }
        }.onFailure { appendLine("revision=unavailable") }
        if (Build.VERSION.SDK_INT >= 30) runCatching {
            appendLine("\n[recent Android app exits]")
            val manager = context.getSystemService(ActivityManager::class.java)
            for (exit in manager.getHistoricalProcessExitReasons(context.packageName, 0, 8)) {
                appendLine("${exit.timestamp} reason=${exit.reason} status=${exit.status} importance=${exit.importance} pssKiB=${exit.pss}")
            }
        }.onFailure { appendLine("unavailable") }
        append(runCatching { log(context).report() }.getOrDefault("log unavailable"))
    }
}
