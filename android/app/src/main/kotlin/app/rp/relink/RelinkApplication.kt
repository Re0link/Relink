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
            pending = false
            if (enabled) refresh()
        }
        Shizuku.addRequestPermissionResultListener { code, result ->
            if (code == permissionCode) {
                pending = false
                denied = result != PackageManager.PERMISSION_GRANTED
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
                    "retry" -> failed = false
                    "status" -> Unit
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(refresh(false))
            } catch (_: Exception) {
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
                Shizuku.bindUserService(args, link)
                main.postDelayed({ if (binding === link && link.server == null) link.fail() }, 12000)
            } catch (_: Exception) {
                failed = true
                stop()
            }
        }
        val state = mapOf("step" to when {
            failed && step == "connect" -> "error"
            ready && binding?.server != null -> "ready"
            else -> step
        })
        preview.connected(state["step"] == "ready")
        if (notify) channel.get()?.invokeMethod("state", state)
        return state
    }

    private fun stop() {
        val link = binding ?: return
        binding = null
        ready = false
        LocalDshHost.phoneEndpoint()
        link.close()
        runCatching { Shizuku.unbindUserService(args, link, true) }
    }

    private inner class Link : ServiceConnection {
        private var catalog = ""
        private var allowed = emptySet<String>()
        private val address = "relink-" + UUID.randomUUID()
        @Volatile var server: LocalServerSocket? = null
        private val clients = PhoneClients()

        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (binding !== this || server != null) return
            // A service connection owns one launcher catalog. Chat tokens, UI resumes and frames reuse it.
            pool.execute {
                val apps = runCatching {
                    val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                    pm.queryIntentActivities(intent, 0).asSequence()
                        .filter { it.activityInfo.exported }
                        .distinctBy { it.activityInfo.packageName }
                        .filter { it.activityInfo.packageName != app.packageName && it.activityInfo.packageName != manager }
                        .associate { it.activityInfo.packageName to it.loadLabel(pm).toString().take(96) }
                }.getOrDefault(emptyMap())
                val json = org.json.JSONObject(apps).toString()
                main.post {
                    if (binding !== this || server != null) return@post
                    if (apps.isEmpty()) { fail(); return@post }
                    catalog = json
                    allowed = apps.keys
                    listen(binder)
                }
            }
        }

        private fun listen(binder: IBinder) {
            val driver = IPhoneDriver.Stub.asInterface(binder)
            val listener = runCatching { LocalServerSocket(address) }.getOrElse { fail(); return }
            server = listener
            thread(name = "relink-phone", isDaemon = true) {
                try {
                    while (server === listener) {
                        listener.accept().use { socket ->
                            val peer = socket.peerCredentials
                            if (peer.uid != Process.myUid() || !LocalDshHost.authorizedHost(peer.pid)) return@use
                            if (server === listener && granted()) serve(socket, driver, listener)
                        }
                    }
                } catch (_: Exception) {
                    main.post { fail() }
                }
            }
            publish()
        }

        fun publish() = LocalDshHost.phoneEndpoint(address, catalog)

        override fun onServiceDisconnected(name: ComponentName) = fail()

        fun fail() {
            if (binding !== this) return
            failed = Shizuku.pingBinder()
            refresh()
        }

        fun close() {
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
                val session = PhoneSession(displays, images.surface, driver, catalog,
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
                    session.open()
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
                                if (!driver.asBinder().isBinderAlive) main.post { fail() }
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
