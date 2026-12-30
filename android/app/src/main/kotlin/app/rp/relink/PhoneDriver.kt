package app.rp.relink

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.ActivityManager
import android.app.UiAutomation
import android.content.ComponentName
import android.content.Context
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.view.Surface
import android.view.MotionEvent
import android.os.Binder
import android.os.HandlerThread
import android.os.Looper
import java.util.concurrent.TimeUnit
import kotlin.system.exitProcess

@androidx.annotation.Keep
class PhoneDriver : IPhoneDriver.Stub() {
    private val callbacks = HandlerThread("relink-phone-events").apply { start() }
    private var automation: UiAutomation? = null
    @Volatile private var session: AndroidCua? = null
    @Volatile private var owner = -1
    @Volatile private var output: IPhoneDisplay? = null

    private val shellContext by lazy {
        val type = Class.forName("android.app.ActivityThread")
        val thread = checkNotNull(type.getMethod("currentActivityThread").invoke(null))
        val system = type.getMethod("getSystemContext").invoke(thread) as Context
        system.createPackageContext("com.android.shell", 0)
    }

    private val clipboard = shellClipboard({ shellContext }, callbacks.looper)
    private val activities by lazy { shellContext.getSystemService(ActivityManager::class.java) }

    @Suppress("DEPRECATION")
    private fun taskOwner(taskId: Int): String? = runCatching {
        checkNotNull(activities).getRunningTasks(32).firstOrNull { it.taskId == taskId }?.topActivity?.packageName
    }.getOrNull()

    private val displayLock = Any()
    private var owned: VirtualDisplay? = null
    private var ime: PhoneIme? = null

    private fun configureIme(id: Int, manual: Boolean) = synchronized(displayLock) {
        val display = owned?.display ?: return@synchronized
        if (id <= 0 || id != display.displayId || !display.isValid) return@synchronized
        try {
            ime?.manual(manual)
        } catch (_: Exception) {
            android.util.Log.w("RelinkPhone", "Virtual display IME policy unavailable")
            ime = null
        }
    }

    private fun virtualIme(id: Int): PhoneIme {
        val service by lazy {
            Class.forName("android.view.WindowManagerGlobal").getMethod("getWindowManagerService").invoke(null)
        }
        val api by lazy { Class.forName("android.view.IWindowManager") }
        val setter by lazy { api.getMethod("setDisplayImePolicy", Integer.TYPE, Integer.TYPE) }
        val getter by lazy { api.getMethod("getDisplayImePolicy", Integer.TYPE) }
        return PhoneIme { policy ->
            setter.invoke(service, id, policy)
            check(getter.invoke(service, id) == policy)
        }
    }

    // Only this shell service can request independent focus. Keep the IME available
    // for manual editing and verify actual flags instead of assuming OEM support.
    override fun createDisplay(surface: Surface): Int = synchronized(displayLock) {
        check(owned == null && session == null && surface.isValid)
        val uid = Binder.getCallingUid()
        check(owner == -1 || owner == uid)
        owner = uid
        val identity = Binder.clearCallingIdentity()
        try {
            val shell = shellContext
            val manager = shell.getSystemService(DisplayManager::class.java)
            val screen = manager.createVirtualDisplay("Relink", 720, 1280, 320, surface,
                PhoneScreen.BASE or (1 shl 10) or (1 shl 14)) ?: return@synchronized -1
            if (screen.display.flags and PhoneScreen.OWN_FOCUS == 0) {
                screen.release()
                return@synchronized -1
            }
            owned = screen
            ime = virtualIme(screen.display.displayId)
            configureIme(screen.display.displayId, false)
            screen.display.displayId
        } catch (_: Exception) {
            -1
        } finally {
            if (owned == null) surface.release()
            Binder.restoreCallingIdentity(identity)
        }
    }

    override fun outputSurface(id: Int, surface: Surface): Unit = synchronized(displayLock) {
        check(owner == Binder.getCallingUid() && id > 0 && surface.isValid)
        val screen = checkNotNull(owned)
        check(screen.display.displayId == id)
        val identity = Binder.clearCallingIdentity()
        try {
            val old = screen.surface
            screen.surface = surface
            old?.release()
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }

    override fun releaseDisplay(id: Int): Unit = synchronized(displayLock) {
        check(owner == Binder.getCallingUid() && id > 0 && owned?.display?.displayId == id)
        val identity = Binder.clearCallingIdentity()
        try {
            val screen = checkNotNull(owned)
            ime = null
            owned = null
            val last = screen.surface
            screen.release()
            last?.release()
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }

    @Synchronized
    override fun open(displayId: Int, catalog: String, display: IPhoneDisplay) {
        require(displayId > 0 && display.valid() && session == null)
        check(owner == -1 || owner == Binder.getCallingUid())
        check(owned == null || owned?.display?.displayId == displayId)
        owner = Binder.getCallingUid()
        val identity = Binder.clearCallingIdentity()
        try {
            val connection = Class.forName("android.app.UiAutomationConnection").getConstructor().newInstance()
            val type = UiAutomation::class.java
            val ui = type.getConstructor(Looper::class.java, Class.forName("android.app.IUiAutomationConnection"))
                .newInstance(callbacks.looper, connection)
            automation = ui
            type.getMethod("connect", Int::class.javaPrimitiveType)
                .invoke(ui, UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES)
            ui.serviceInfo = ui.serviceInfo.apply {
                flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
            }
            val apps = org.json.JSONObject(catalog)
            val catalogEntries = apps.keys().asSequence().associateWith(apps::getString)
            output = display
            session = AndroidCua(ui, displayId, catalogEntries, display::valid, clipboard,
                display::launchState, { configureIme(displayId, false) }, ::taskOwner) { target ->
                check(target in catalogEntries && display.valid())
                val launcher = display.resolveLauncher(target)
                if (launcher.isNotEmpty()) launch(displayId, display, target, launcher)
            }
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }

    // One-way touch calls must not wait behind a launch request polling for a window.
    override fun touch(screenId: Int, action: Int, x: Float, y: Float, down: Long, time: Long) {
        val channel = session ?: return
        if (Binder.getCallingUid() != owner || channel.touch.id != screenId) return
        val identity = Binder.clearCallingIdentity()
        try {
            if (action == MotionEvent.ACTION_DOWN) configureIme(screenId, true)
            channel.touch.manual(action, x, y, down, time)
        } catch (_: Exception) {
            runCatching { channel.touch.cancel() }
            output?.launchState("touchFailed")
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }

    private fun launch(id: Int, display: IPhoneDisplay, target: String, launcher: String) {
        val component = checkNotNull(ComponentName.unflattenFromString(launcher))
        require(component.packageName == target && id > 0 && display.valid())
        // The app UID cannot launch third-party activities on a virtual display.
        // Keep this single launcher operation in the authorized Shizuku service.
        val process = ProcessBuilder(
            "/system/bin/cmd", "activity", "start-activity", "--user", "current",
            "--display", id.toString(), "-a", "android.intent.action.MAIN",
            "-c", "android.intent.category.LAUNCHER", "-f", "0x18000000",
            "-n", component.flattenToString(),
        ).redirectErrorStream(true).start()
        try {
            check(process.waitFor(6, TimeUnit.SECONDS)) { "LAUNCH_TIMEOUT" }
            val result = process.inputStream.bufferedReader().use { it.readText() }
            check(process.exitValue() == 0 && !result.contains("Error:") && !result.contains("Exception")) {
                "VIRTUAL_DISPLAY_LAUNCH_DENIED"
            }
        } finally {
            if (process.isAlive) process.destroyForcibly()
        }
    }

    @Synchronized
    override fun request(channel: Long, message: String): String {
        check(Binder.getCallingUid() == owner)
        val identity = Binder.clearCallingIdentity()
        return try {
            checkNotNull(session).request(message, channel)
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }

    @Synchronized
    override fun close() {
        output = null
        session?.close()
        session = null
        val ui = automation ?: return
        automation = null
        val identity = Binder.clearCallingIdentity()
        try {
            runCatching { UiAutomation::class.java.getMethod("disconnect").invoke(ui) }
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }

    override fun destroy() {
        close()
        callbacks.quitSafely()
        exitProcess(0)
    }
}
