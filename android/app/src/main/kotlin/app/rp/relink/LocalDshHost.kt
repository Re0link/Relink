package app.rp.relink

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

internal object LocalDshHost {
    private val worker = Executors.newSingleThreadExecutor()
    private val historyWorker = Executors.newSingleThreadExecutor()
    private val runtimeLock = Any()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var host: Host? = null
    internal var onExit: (() -> Unit)? = null
    internal var phoneSetup: ((MethodChannel) -> Unit)? = null
    internal var phoneEnabled: ((Boolean) -> Unit)? = null
    internal var phoneReady: ((Boolean) -> Unit)? = null
    internal var phoneActivity: ((MainActivity?) -> Unit)? = null

    internal fun phoneEndpoint(address: String = "", catalog: String = "") {
        worker.execute {
            val process = host?.process ?: return@execute
            runCatching {
                process.outputStream.apply {
                    write("phone $address $catalog\n".toByteArray())
                    flush()
                }
            }
        }
    }
    @Volatile private var phoneOwner: Pair<Process, Int>? = null

    internal fun phoneAccess(process: Process, line: String) {
        val pid = line.removePrefix("RELINK_CUA_HOST ").toIntOrNull() ?: return
        phoneOwner = if (pid > 0) process to pid else null
    }

    internal fun authorizedHost(pid: Int): Boolean {
        val (process, expected) = phoneOwner ?: return false
        return pid == expected && process.isAlive
    }

    fun workspace(context: Context) = File(context.noBackupFilesDir, "dsh/workspace")

    fun isAlive() = host?.connected == true

    fun cloudMedia(refs: List<String>, result: MethodChannel.Result) {
        worker.execute {
            val active = host
            val nonce = java.util.UUID.randomUUID().toString()
            val reply = runCatching {
                require(active != null && active.connected && refs.isNotEmpty())
                require(refs.all { it.matches(Regex("RELINK_(IMAGE|VIDEO|VOICE)_[A-F0-9]{32}")) })
                active.process.outputStream.apply {
                    write(("cloud-media " + nonce + " " + refs.joinToString(" ") + "\n").toByteArray())
                    flush()
                }
                active.media.poll(15, TimeUnit.SECONDS)?.takeIf { it.startsWith("$nonce ") }?.substringAfter(' ')
            }.getOrNull()
            main.post { result.success(reply) }
        }
    }

    fun readHistory(context: Context, sessions: List<String>, result: MethodChannel.Result) {
        historyWorker.execute {
            val response = try {
                if (sessions.isEmpty() || !File(context.noBackupFilesDir, "dsh/home/sessions").isDirectory) {
                    null
                } else {
                    val process = command(context, "local-history.mjs", listOf("--read") + sessions).start()
                    val stop = Runnable { process.destroyForcibly() }
                    main.postDelayed(stop, 8_000)
                    try {
                        process.outputStream.close()
                        val body = process.inputStream.bufferedReader().useLines { lines ->
                            lines.firstOrNull { it.startsWith(historyPrefix) }?.removePrefix(historyPrefix)
                        }
                        if (process.waitFor() == 0) body else null
                    } finally {
                        main.removeCallbacks(stop)
                        if (process.isAlive) process.destroyForcibly()
                    }
                }
            } catch (error: Exception) {
                Log.w("Relink/DSH", "Local history unavailable (${error.javaClass.simpleName})")
                null
            }
            main.post { result.success(response) }
        }
    }

    fun invite(context: Context, result: MethodChannel.Result, requested: String?) {
        worker.execute {
            val action = when (requested) {
                "restart", "repair", "reconnect", "retry" -> requested
                else -> "start"
            }
            val trace = DshDiagnostics.Attempt(context, action)
            try {
                if (action == "restart" || action == "repair") {
                    val current = host
                    if (current?.connected == true && current.working) {
                        trace.mark("busy")
                        main.post { result.error("dsh_busy", "请等当前任务结束后再试", null) }
                        return@execute
                    }
                    stopHost()
                    trace.mark("stopped")
                }
                val active = host?.takeIf { it.connected } ?: start(context, action == "repair", trace).also { host = it }
                trace.mark("invite")
                active.process.outputStream.apply {
                    write("invite\n".toByteArray())
                    flush()
                }
                val invitation = active.replies.poll(60, TimeUnit.SECONDS)
                if (invitation == null) throw java.util.concurrent.TimeoutException()
                if (invitation.isBlank()) throw IOException("Process exited")
                trace.mark("invited")
                main.post { result.success(invitation) }
            } catch (error: Exception) {
                val causes = generateSequence<Throwable>(error) { it.cause }.take(6).toList()
                val reason = causes.map { DshJournal.classify(it.message.orEmpty()) }.firstOrNull { it != "unknown" }
                    ?: host?.startupFailure ?: "unknown"
                val outOfSpace = causes.filterIsInstance<android.system.ErrnoException>().any {
                    it.errno == android.system.OsConstants.ENOSPC
                }
                val code = when {
                    outOfSpace || reason == "storage" -> "dsh_storage"
                    reason == "abi" || "arm64-v8a" !in android.os.Build.SUPPORTED_ABIS -> "dsh_abi"
                    error is java.util.concurrent.TimeoutException -> "dsh_timeout"
                    reason == "checksum" -> "dsh_package"
                    reason == "module" || reason == "missing" || error.message?.startsWith("Missing DSH") == true -> "dsh_files"
                    else -> "dsh_start"
                }
                val errno = causes.filterIsInstance<android.system.ErrnoException>().firstOrNull()?.errno
                val frame = error.stackTrace.firstOrNull { it.className.startsWith("app.rp.relink.") }
                val location = frame?.let { "${it.className.substringAfterLast('.')}.${it.methodName}:${it.lineNumber}" }
                trace.mark("failed code=$code cause=${causes.last().javaClass.simpleName} reason=$reason " +
                    "errno=$errno at=$location freeMiB=${context.noBackupFilesDir.usableSpace / 1048576}", true)
                runCatching { stopHost() }
                Log.e("Relink/DSH", "Local DSH failed code=$code reason=$reason")
                main.post { result.error(code, "本机服务启动失败", null) }
            }
        }
    }

    private fun stopHost() {
        val owner = host ?: return
        owner.stopping = true
        val process = owner.process
        runCatching { process.outputStream.close() }
        if (!process.waitFor(3, TimeUnit.SECONDS)) {
            process.destroyForcibly()
            if (!process.waitFor(2, TimeUnit.SECONDS)) throw IOException("Stop timeout")
        }
        host = null
        main.post { if (!isAlive()) phoneEnabled?.invoke(false) }
    }

    private fun start(context: Context, repair: Boolean, trace: DshDiagnostics.Attempt): Host {
        if ("arm64-v8a" !in android.os.Build.SUPPORTED_ABIS) throw UnsupportedOperationException()
        val started = SystemClock.elapsedRealtime()
        val resolver = File(context.noBackupFilesDir, "dsh/resolv.conf")
        val launch = command(context, "android-local-host.mjs", repair = repair, trace = trace)
        trace.mark("runtime_ready")
        watchDns(context, resolver)
        trace.mark("spawn")
        val process = DshCredentialKey.start(launch) { failure ->
            val causes = generateSequence<Throwable>(failure) { it.cause }.take(6).toList()
            val code = if (android.os.Build.VERSION.SDK_INT >= 33) {
                causes.filterIsInstance<android.security.KeyStoreException>().firstOrNull()?.numericErrorCode
            } else null
            trace.mark("credentials=session cause=${causes.last().javaClass.simpleName} keystoreCode=$code")
        }
        val replies = LinkedBlockingQueue<String>()
        val owner = Host(process, replies)
        Thread({
            var ready = false
            var reportedFatal = false
            try {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        if (line.startsWith("RELINK_CLOUD_MEDIA ")) {
                            owner.media.offer(line.substringAfter(' '))
                        } else if (line.startsWith(invitationPrefix)) {
                            ready = true
                            replies.offer(line.removePrefix(invitationPrefix))
                            Log.i("Relink/DSH", "Local DSH ready in ${SystemClock.elapsedRealtime() - started} ms")
                        } else if (!ready && line.startsWith("RELINK_DSH_STAGE ")) {
                            when (val stage = line.substringAfter(' ')) {
                                "profile", "plugins", "webserver" -> trace.mark(stage)
                            }
                        } else if (line.startsWith("RELINK_DSH_WORK ")) {
                            val payload = line.substringAfter(' ')
                            owner.working = payload != "0"
                            val role = if (payload == "0") null else runCatching {
                                val data = JSONObject(payload)
                                ReplyRole(data.optString("id"), data.optString("name"))
                            }.getOrElse { ReplyRole("", "") }
                            main.post {
                                if (host?.process === process) DshTaskService.running(context, process, role)
                            }
                        } else if (line.startsWith("RELINK_DSH_APPROVALS ")) {
                            val items = runCatching { org.json.JSONArray(line.substringAfter(' ')) }.getOrNull()
                            if (items != null) main.post {
                                if (host?.process === process) ApprovalNotifications.local(context, process, items)
                            }
                        } else if (line.startsWith("RELINK_DSH_REPLY ")) {
                            main.post {
                                if (host?.process === process) {
                                    AndroidSettings.replyCompleted(context, line.substringAfter(' ')) {
                                        host?.process === process
                                    }
                                }
                            }
                        } else if (line.startsWith("RELINK_CUA_ENABLED ")) {
                            main.post { if (host?.process === process) phoneEnabled?.invoke(line.endsWith(" 1")) }
                        } else if (line.startsWith("RELINK_CUA_HOST ")) {
                            phoneAccess(process, line)
                            main.post { if (host?.process === process) phoneReady?.invoke(phoneOwner != null) }
                        } else if (ready && !reportedFatal &&
                            (line.startsWith("FATAL ERROR:") || line.startsWith("dsh: fatal") ||
                                line.startsWith("uncaughtException"))) {
                            reportedFatal = true
                            trace.mark("runtime_fatal=${DshJournal.classify(line.take(4096))}", true)
                        } else if (!ready && owner.startupFailure == null) {
                            val reason = DshJournal.classify(line.take(4096))
                            if (reason != "unknown") {
                                owner.startupFailure = reason
                                trace.mark("startup_warning=$reason")
                            }
                        }
                    }
                }
            } catch (_: IOException) {
                trace.mark("output_closed")
            } finally {
                owner.closed = true
                val exit = runCatching {
                    if (process.waitFor(200, TimeUnit.MILLISECONDS)) process.exitValue() else null
                }.getOrNull()
                trace.mark("exit status=$exit ready=$ready requested=${owner.stopping}", ready && !owner.stopping)
                if (phoneOwner?.first === process) phoneOwner = null
                main.post {
                    DshTaskService.running(context, process, null)
                    ApprovalNotifications.local(context, process, null)
                    if (host?.process === process) {
                        phoneEnabled?.invoke(false)
                        if (ready && !owner.stopping) onExit?.invoke()
                    }
                }
                replies.offer("")
            }
        }, "relink-dsh-output").apply { isDaemon = true; start() }
        return owner
    }

    internal fun command(context: Context, script: String, arguments: List<String> = emptyList(),
                         repair: Boolean = false, trace: DshDiagnostics.Attempt? = null): ProcessBuilder {
        val root = File(context.noBackupFilesDir, "dsh")
        val files = synchronized(runtimeLock) {
            val installed = installRuntime(context, File(root, "runtime"), repair, trace)
            val resolverLink = File(installed, "rootfs/usr/glibc/etc/resolv.conf").toPath()
            if (!Files.isSymbolicLink(resolverLink)) {
                Files.createDirectories(resolverLink.parent)
                Files.deleteIfExists(resolverLink)
                Files.createSymbolicLink(resolverLink, File(root, "resolv.conf").toPath())
            }
            installed
        }
        val app = File(files, "app")
        val rootfs = File(files, "rootfs")
        val glibc = File(rootfs, "usr/glibc")
        val native = File(context.applicationInfo.nativeLibraryDir)
        val home = File(root, "home").apply { mkdirs() }
        val workspace = workspace(context).apply { mkdirs() }
        val temp = File(root, "tmp").apply { mkdirs() }
        val resolver = File(root, "resolv.conf")
        return ProcessBuilder(listOf(
            File(native, "librelink_node.so").path,
            "--report-exclude-network", File(app, script).path,
        ) + arguments).directory(workspace).redirectErrorStream(true).apply {
            environment().clear()
            environment().putAll(mapOf(
                "RELINK_GLIBC_ROOT" to rootfs.path,
                "RELINK_GLIBC_LOADER" to File(native, "librelink_glibc_portable.so").path,
                "RELINK_GLIBC_LIBRARIES" to "${File(glibc, "lib")}:${File(rootfs, "usr/lib/aarch64-linux-gnu")}",
                "RELINK_GLIBC_EXEC_SHIM" to File(glibc, "lib/librelink_glibc_exec.so").path,
                "RELINK_NODE_PAYLOAD" to File(rootfs, "usr/bin/node").path,
                "RELINK_NODE_BOOTSTRAP" to File(app, "android-node-bootstrap.cjs").path,
                "RELINK_LINUX_ROOTFS" to rootfs.path,
                "RELINK_RUNTIME_ROOT" to root.path,
                "RELINK_NATIVE_DIRECTORY" to native.path,
                "RELINK_RESOLVER" to resolver.path,
                "RELINK_NATIVE_RG" to File(native, "librelink_rg.so").path,
                "HOME" to home.path,
                "DSH_HOME" to home.path,
                "RELINK_MEDIA_ROOT" to File(context.filesDir, "resources").path,
                "DSH_TELEMETRY_DISABLED" to "1",
                "LANG" to "C.UTF-8",
                "TMPDIR" to temp.path,
                "PATH" to "${File(rootfs, "usr/bin")}:${File(rootfs, "usr/sbin")}:/system/bin",
                "GIT_EXEC_PATH" to File(rootfs, "usr/lib/git-core").path,
                "GIT_SSL_CAINFO" to File(rootfs, "etc/ssl/certs/ca-certificates.crt").path,
                "GIT_TERMINAL_PROMPT" to "0",
            ))
        }
    }

    private fun installRuntime(context: Context, cache: File, repair: Boolean, trace: DshDiagnostics.Attempt?): File {
        val revision = context.assets.open("dsh/revision").bufferedReader().use { it.readText().trim() }
        if (revision.matches(Regex("[a-f0-9]{20}"))) trace?.mark("runtime revision=$revision repair=$repair")
        return DshRuntimeInstaller.install(cache, revision, { path ->
            trace?.mark("verify=$path")
            context.assets.open(path)
        }, { archive, target, bytes ->
            trace?.mark("unpack=${archive.name} bytes=$bytes")
            RuntimeArchiveExtractor.extract(archive, target, bytes)
        }, repair)
    }

    private var dnsStarted = false

    private fun watchDns(context: Context, resolver: File) {
        if (dnsStarted) return
        val network = context.getSystemService(ConnectivityManager::class.java)
        fun write(properties: LinkProperties?) {
            val lines = properties?.dnsServers.orEmpty().mapNotNull { it.hostAddress }
            val temporary = File(resolver.parentFile, "resolv.conf.tmp")
            temporary.writeText(lines.joinToString("\n") { "nameserver $it" } + "\noptions timeout:2 attempts:2\n")
            Files.move(temporary.toPath(), resolver.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        }
        write(network.getLinkProperties(network.activeNetwork))
        network.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                worker.execute {
                    runCatching { write(linkProperties) }.onFailure { Log.w("Relink/DSH", "Resolver update failed", it) }
                }
            }
        })
        dnsStarted = true
    }

    private class Host(val process: Process, val replies: LinkedBlockingQueue<String>) {
        val media = LinkedBlockingQueue<String>(1)
        @Volatile var working = false
        @Volatile var stopping = false
        @Volatile var startupFailure: String? = null
        @Volatile var closed = false
        val connected get() = !closed && process.isAlive
    }
    private const val invitationPrefix = "RELINK_DSH_INVITE "
    private const val historyPrefix = "RELINK_DSH_HISTORY "
}
