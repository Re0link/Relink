package app.rp.relink

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.SystemClock
import java.io.File
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

internal object DshDiagnostics {
    private var journal: DshJournal? = null
    private val sequence = AtomicInteger()
    private val session = System.currentTimeMillis().toString(36)
    private val dropped = AtomicInteger()
    private val taskWriter = ThreadPoolExecutor(0, 1, 30, TimeUnit.SECONDS, ArrayBlockingQueue(128)) { _, _ ->
        dropped.incrementAndGet()
    }

    private fun enqueue(context: Context, event: String, failed: Boolean = false, key: String? = null) {
        val app = context.applicationContext
        val now = SystemClock.elapsedRealtime()
        taskWriter.execute {
            runCatching {
                val journal = log(app)
                val line = "session=$session $event"
                if (key == null) journal.record(line, failed) else journal.sample(key, line, failed, now)
            }
        }
    }

    fun failureType(error: Throwable): String =
        generateSequence(error) { it.cause }.take(3).joinToString("/") {
            it.javaClass.simpleName.take(48)
        }

    fun phone(context: Context, event: String, failed: Boolean = false) =
        enqueue(context, "phone=$event", failed)

    class PhoneAttempt(private val context: Context) {
        private val id = sequence.incrementAndGet()
        private val start = SystemClock.elapsedRealtime()
        fun mark(stage: String, failed: Boolean = false, error: Throwable? = null) {
            val detail = error?.let { " error=${failureType(it)}" }.orEmpty()
            phone(context, "$stage link=$id elapsedMs=${SystemClock.elapsedRealtime() - start}$detail", failed)
        }
    }

    // Service transitions only. Never put a role, message or exception text in this log.
    fun task(context: Context, event: String, error: Throwable? = null) {
        val detail = error?.let { " error=${failureType(it)}" }.orEmpty()
        val label = "task=$event$detail"
        enqueue(context, label, error != null, label)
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

    private val stages = setOf("handshake", "sessions", "ready", "attachmentPrepare", "attachmentUpload",
        "attachmentSubmit", "chatSend", "chatRead", "chat", "reply", "session", "model", "plugin", "tool",
        "voice", "media", "workspace", "phone", "rpc", "stream", "cloudLogin", "cloudBundle", "cloudSsh",
        "cloudAuth", "cloudCheck", "cloudUpload", "cloudReuse", "cloudRuntime", "cloudDependencies",
        "cloudStart", "cloudFallback", "cloudForward", "cloudSession", "cloudSync", "cloudReady", "cloudLost",
        "framework", "async", "settings", "account", "memory", "conversation")
    private val codes = setOf("timeout", "socket", "connection", "http", "format", "size", "invalid", "other",
        "ok", "protocol", "auth", "quota", "context", "limit", "empty", "rate", "permission", "unavailable",
        "failed", "server", "client", "busy", "storage", "unsupported", "dependency", "fingerprint", "cancelled",
        "platform", "state", "type", "range", "assertion", "tls", "started", "missing")

    fun client(context: Context, stage: String?, reason: String?, ms: Long) {
        if (stage !in stages) return
        val code = if (reason in codes) reason else "unknown"
        val key = "client=$stage result=$code"
        val elapsed = if (ms >= 0) " elapsedMs=$ms" else ""
        enqueue(context, key + elapsed, code != "ok" && code != "cancelled" && code != "started", if (stage == "ready") null else key)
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
        appendLine("diagnosticsDropped=${dropped.get()} hardware=${Build.HARDWARE}")
        runCatching {
            val manager = context.packageManager.getPackageInfo("moe.shizuku.privileged.api", 0)
            val name = manager.versionName?.take(48)?.takeWhile { it.isDigit() || it == '.' }?.trimEnd('.')
            appendLine("shizuku=$name build=${androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(manager)}")
        }.onFailure { appendLine("shizuku=unavailable") }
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
