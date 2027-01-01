package app.rp.relink

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.media.ImageReader
import android.net.LocalServerSocket
import android.net.LocalSocket
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import rikka.shizuku.Shizuku

class RelinkApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= 30) {
            val phone = PhoneLink(this)
            LocalDshHost.phoneSetup = phone::attach
            LocalDshHost.phoneEnabled = phone::enable
            LocalDshHost.phoneReady = phone::ready
        } else {
            LocalDshHost.phoneSetup = { channel ->
                channel.setMethodCallHandler { _, result -> result.success(mapOf("step" to "unsupported")) }
            }
        }
    }
}

private const val manager = "moe.shizuku.privileged.api"
private const val permissionCode = 9043

internal fun phoneLauncher(app: Context, target: String): String {
    val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(target)
    val entry = app.packageManager.queryIntentActivities(launcher, 0)
        .firstOrNull { it.activityInfo.packageName == target && it.activityInfo.exported }?.activityInfo
        ?: error("APP_NO_LAUNCHER")
    return ComponentName(target, entry.name).flattenToString()
}

private class PhoneLink(private val app: Application) {
    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newSingleThreadExecutor()
    private val preview = PhonePreview()
    private val pm get() = app.packageManager
    private var channel = WeakReference<MethodChannel>(null)
    private var enabled = false
    private var ready = false
    private var pending = false
    private var denied = false
    private var failed = false
    private var lastStep = "off"
    private var binding: Link? = null
    private val args by lazy {
        Shizuku.UserServiceArgs(ComponentName(app, PhoneDriver::class.java))
            .daemon(false).processNameSuffix("phone").version(10)
    }

    init {
        LocalDshHost.phoneActivity = preview::activity
        Shizuku.addBinderReceivedListener {
            denied = false
            failed = false
            if (enabled) refresh()
        }
        Shizuku.addBinderDeadListener {
            if (enabled) DshDiagnostics.phone(app, "binder_dead", true)
            pending = false
            if (enabled) refresh()
        }
        Shizuku.addRequestPermissionResultListener { code, result ->
            if (code == permissionCode) {
                pending = false
                denied = result != PackageManager.PERMISSION_GRANTED
                DshDiagnostics.phone(app, if (denied) "denied" else "granted", denied)
                refresh()
            }
        }
    }

    fun attach(value: MethodChannel) {
        channel = WeakReference(value)
        value.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "hidePreview" -> {
                        preview.hide()
                        return@setMethodCallHandler result.success(null)
                    }
                    "preview" -> {
                        val state = refresh(false)
                        if (state["step"] == "ready") preview.show(call.arguments == true)
                        return@setMethodCallHandler result.success(state)
                    }
                    "open" -> app.startActivity(checkNotNull(pm.getLaunchIntentForPackage(manager))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    "authorize" -> if (enabled && !pending && Shizuku.pingBinder() && !granted()) {
                        pending = true
                        Shizuku.requestPermission(permissionCode)
                    }
                    "retry" -> {
                        DshDiagnostics.phone(app, "retry")
                        failed = false
                    }
                    "status" -> Unit
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(refresh(false))
            } catch (e: Exception) {
                DshDiagnostics.phone(app, "channel_failed error=${DshDiagnostics.failureType(e)}", true)
                pending = false
                result.error("phone", "请检查 Shizuku 是否已启动", null)
            }
        }
    }

    fun enable(value: Boolean) {
        if (enabled == value && !value) return
        enabled = value
        failed = false
        refresh()
        if (value && binding?.server != null) binding?.publish()
    }

    fun ready(value: Boolean) {
        if (ready == value) return
        ready = value
        if (value) binding?.startup?.finish()
        if (enabled) refresh()
    }

    private fun granted() = runCatching {
        Shizuku.pingBinder() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
    }.getOrDefault(false)

    private fun refresh(notify: Boolean = true): Map<String, String> {
        val step = when {
            !enabled -> "off"
            !Shizuku.pingBinder() -> if (pm.getLaunchIntentForPackage(manager) == null) "install" else "start"
            !granted() -> when {
                pending -> "pending"
                denied && runCatching { Shizuku.shouldShowRequestPermissionRationale() }.getOrDefault(false) -> "denied"
                else -> "permission"
            }
            failed -> "error"
            else -> "connect"
        }
        if (step != "connect") stop()
        if (step == "connect" && binding == null) {
            val link = Link()
            binding = link
            try {
                val mode = when (runCatching { Shizuku.getUid() }.getOrNull()) {
                    0 -> "root"
                    2000 -> "adb"
                    else -> "other"
                }
                val api = runCatching { Shizuku.getVersion() }.getOrDefault(-1)
                link.trace.mark("bind permission=granted mode=$mode api=$api")
                link.startup.start()
                link.standard = true
                Shizuku.bindUserService(args, link)
            } catch (e: Exception) {
                link.trace.mark("bind_failed", true, e)
                link.fallback()
            }
        }
        val state = mapOf("step" to when {
            failed && step == "connect" -> "error"
            ready && binding?.server != null -> "ready"
            else -> step
        })
        val next = state.getValue("step")
        if (next != lastStep) {
            lastStep = next
            if (next != "error") DshDiagnostics.phone(app, "state step=$next")
        }
        preview.connected(next == "ready")
        if (notify) channel.get()?.invokeMethod("state", state)
        return state
    }

    private fun stop() {
        val link = binding ?: return
        binding = null
        ready = false
        LocalDshHost.phoneEndpoint()
        link.close()
        link.unbindStandard()
    }

    private inner class Link : ServiceConnection {
        val trace = DshDiagnostics.PhoneAttempt(app)
        val startup = PhoneStartup(
            { task, ms -> main.postDelayed(task, ms) },
            { main.removeCallbacks(it) },
            { stage ->
                if (stage == "bind") {
                    trace.mark("bind_timeout", true)
                    fallback()
                } else fail("${stage}_timeout")
            },
        )
        var standard = false
        private var compat: PhoneCompat? = null

        fun unbindStandard() {
            if (!standard) return
            standard = false
            runCatching { Shizuku.unbindUserService(args, this, true) }
        }

        fun fallback() {
            if (binding !== this || !startup.fallback()) return
            unbindStandard()
            if (!enabled || !granted()) {
                refresh()
                return
            }
            try {
                trace.mark("compat_start")
                val process = PhoneCompat(Shizuku.getUid(), { acceptDriver(it, true) }, ::fail)
                compat = process
                process.launch(app)
            } catch (e: Exception) {
                fail("compat_unavailable", e)
            }
        }

        private var catalog = ""
        private var allowed = emptySet<String>()
        private val address = "relink-" + UUID.randomUUID()
        @Volatile var server: LocalServerSocket? = null
        private val clients = PhoneClients()

        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (standard) acceptDriver(binder, false)
        }

        private fun acceptDriver(binder: IBinder, compatibility: Boolean) {
            if (binding !== this || !startup.bound(compatibility)) return
            if (!enabled || !granted()) {
                refresh()
                return
            }
            trace.mark("bound compat=$compatibility")
            // A service connection owns one launcher catalog. Chat tokens, UI resumes and frames reuse it.
            pool.execute {
                val apps = runCatching {
                    val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                    pm.queryIntentActivities(intent, 0).asSequence()
                        .filter { it.activityInfo.exported }
                        .distinctBy { it.activityInfo.packageName }
                        .filter { it.activityInfo.packageName != app.packageName && it.activityInfo.packageName != manager }
                        .associate { it.activityInfo.packageName to it.loadLabel(pm).toString().take(96) }
                }.getOrElse { error ->
                    main.post { fail("catalog_failed", error) }
                    return@execute
                }
                val json = org.json.JSONObject(apps).toString()
                main.post {
                    if (binding !== this || server != null) return@post
                    if (apps.isEmpty()) { fail("catalog_empty"); return@post }
                    trace.mark("catalog apps=${apps.size}")
                    catalog = json
                    allowed = apps.keys
                    listen(binder)
                }
            }
        }

        private fun listen(binder: IBinder) {
            val driver = IPhoneDriver.Stub.asInterface(binder)
            val listener = runCatching { LocalServerSocket(address) }.getOrElse { fail("listen_failed", it); return }
            server = listener
            startup.published()
            trace.mark("publish")
            thread(name = "relink-phone", isDaemon = true) {
                try {
                    while (server === listener) {
                        listener.accept().use { socket ->
                            val peer = socket.peerCredentials
                            if (peer.uid != Process.myUid() || !LocalDshHost.authorizedHost(peer.pid)) return@use
                            if (server === listener && granted()) {
                                trace.mark("host_connected")
                                serve(socket, driver, listener)
                            }
                        }
                    }
                } catch (e: Exception) {
                    main.post { fail("socket_failed", e) }
                }
            }
            publish()
        }

        fun publish() = LocalDshHost.phoneEndpoint(address, catalog) { error ->
            main.post { fail("publish_failed", error) }
        }

        override fun onServiceDisconnected(name: ComponentName) {
            if (!standard || binding !== this) return
            if (startup.waitingForService()) {
                trace.mark("bind_disconnected", true)
                fallback()
            } else fail("disconnected")
        }

        fun fail(stage: String, error: Throwable? = null) {
            if (binding !== this) return
            trace.mark(stage, true, error)
            failed = Shizuku.pingBinder()
            refresh()
        }

        fun close() {
            startup.finish()
            compat?.close()
            trace.mark("closed")
            val listener = server
            server = null
            clients.close()
            runCatching { listener?.let { android.system.Os.shutdown(it.fileDescriptor, android.system.OsConstants.SHUT_RDWR) } }
            runCatching { listener?.close() }
        }

        private fun serve(socket: LocalSocket, driver: IPhoneDriver, listener: LocalServerSocket) {
            val displays = app.getSystemService(DisplayManager::class.java)
            ImageReader.newInstance(720, 1280, PixelFormat.RGBA_8888, 2).use { images ->
                images.setOnImageAvailableListener({ it.acquireLatestImage()?.close() }, main)
                val owner = socket.peerCredentials.pid
                fun authorized() = server === listener && LocalDshHost.authorizedHost(owner)
                val session = PhoneSession(displays, images.surface, driver, catalog, trace = trace,
                    authorized = { authorized() && granted() },
                    callbacks = { screen ->
                        object : IPhoneDisplay.Stub() {
                            override fun launchState(state: String) {
                                main.post { if (binding === this@Link) preview.launchState(screen, state) }
                            }

                            override fun valid() = authorized() && screen.display.isValid

                            override fun resolveLauncher(target: String): String {
                                check(valid() && target in allowed)
                                return phoneLauncher(app, target)
                            }
                        }
                    },
                    attach = { screen -> main.post {
                        if (binding === this && screen.display.isValid) preview.attach(screen, images.surface, driver)
                    } },
                    detach = { screen -> main.post { preview.detach(screen) } })
                try {
                    try {
                        session.open()
                    } catch (e: Exception) {
                        main.post { fail("session_failed", e) }
                        return
                    }
                    fun accept(client: LocalSocket) {
                        val peer = client.peerCredentials
                        if (peer.uid != Process.myUid() || peer.pid != owner || !authorized() || !granted()) {
                            client.close()
                            return
                        }
                        clients.accept(client) { channel ->
                            try {
                                AndroidCua.servePhone(client) { line ->
                                    if (!clients.acquire()) {
                                        org.json.JSONObject().put("id", org.json.JSONObject(line).getString("id"))
                                            .put("error", org.json.JSONObject().put("code", "NATIVE_BUSY")
                                                .put("message", "虚拟屏正在处理另一条指令。本次未执行，请勿重复操作。")).toString()
                                    } else try {
                                        session.request(channel, line)
                                    } finally {
                                        clients.release()
                                    }
                                }
                            } catch (_: Exception) {
                                if (!driver.asBinder().isBinderAlive) main.post { fail("driver_dead") }
                            }
                        }
                    }
                    accept(socket)
                    while (server === listener) accept(listener.accept())
                } finally {
                    clients.close()
                    session.close()
                }
            }
        }

    }
}
