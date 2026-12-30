package app.rp.relink

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.Instrumentation
import android.app.Presentation
import android.app.UiAutomation
import android.content.ComponentName
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.media.ImageReader
import android.net.LocalServerSocket
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import org.json.JSONObject
import android.view.KeyEvent
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.RequiresApi
import java.io.File
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.concurrent.CompletableFuture
import kotlin.concurrent.thread
import rikka.shizuku.Shizuku

@RequiresApi(30)
class CuaProbe : Instrumentation() {
    private var fixtureOnly = false
    private var recovery = false
    private var screenInput = false
    private var previewResize = false
    private lateinit var testField: EditText
    private var useShizuku = false
    private var launchOnly: String? = null

    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        screenInput = arguments?.getString("mode") == "screen-input"
        previewResize = arguments?.getString("mode") == "preview-resize"
        recovery = arguments?.getString("mode") == "screen-recovery"
        fixtureOnly = recovery || screenInput || arguments?.getString("mode") == "isolated-fixture"
        useShizuku = arguments?.getString("driver") == "shizuku"
        if (useShizuku && arguments?.getString("mode") == "launch-only") {
            launchOnly = arguments.getString("target")?.takeIf {
                it.matches(Regex("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+")) && it != targetContext.packageName
            }
        }
        start()
    }

    override fun onStart() {
        val result = runCatching { verify() }
        finish(if (result.isSuccess) -1 else 1, Bundle().apply {
            putString("report", result.getOrElse { it.stackTraceToString().take(3600) })
        })
    }

    private fun verify(): String = when {
        previewResize -> verifyPreviewResize(this)
        useShizuku -> withShizuku { verifyDisplay(it) }
        else -> verifyDisplay(null)
    }

    private fun verifyDisplay(driver: IPhoneDriver?): String {
        val app = targetContext
        check(app.packageName == "app.rp.preview.flutterdev")
        check(fixtureOnly || launchOnly != null)
        val manager = app.getSystemService(DisplayManager::class.java)
        ImageReader.newInstance(720, 1280, PixelFormat.RGBA_8888, 2).use { images ->
            images.setOnImageAvailableListener({ it.acquireLatestImage()?.close() }, Handler(Looper.getMainLooper()))
            if (recovery && driver != null) return verifyRecreate(manager, images, driver)
            val screen = PhoneScreen.create(manager, images.surface, driver)
            var dialog: Presentation? = null
            try {
                val number = screen.display.displayId
                check(number > 0)
                val launchFixture: () -> Unit = {
                    val ui = runCatchingOnMain {
                        dialog?.dismiss()
                        val window = Presentation(app, screen.display)
                        dialog = window
                        val label = TextView(window.context).apply { text = "READY_ZERO" }
                        val field = EditText(window.context).apply { showSoftInputOnFocus = false }
                        if (screenInput) testField = field
                        var atDown = false
                        field.setOnKeyListener { _, code, event ->
                            if (code == KeyEvent.KEYCODE_AT) {
                                if (event.action == KeyEvent.ACTION_DOWN) atDown = true
                                if (event.action == KeyEvent.ACTION_UP && atDown) label.text = "AT_KEY_PAIR"
                            }
                            false
                        }
                        var clicks = 0
                        window.setContentView(LinearLayout(window.context).apply {
                            orientation = LinearLayout.VERTICAL
                            addView(label)
                            addView(field)
                            addView(Button(context).apply {
                                text = "Advance"
                                isAllCaps = false
                                setOnClickListener {
                                    label.text = if (++clicks == 1 && field.text.toString() == "鲸鱼42") "REACHED_ONE" else "INVALID"
                                }
                            })
                        })
                        check(window.display.displayId == number)
                        window.show()
                    }
                    ui.getOrThrow()
                    waitForIdleSync()
                    runCatchingOnMain {
                        val actual = dialog?.window?.decorView?.display?.displayId
                        check(actual == number) { "Expected virtual display $number, got $actual" }
                    }.getOrThrow()
                }
                val scratch = java.nio.file.Files.createTempDirectory(app.cacheDir.toPath(), "cua-test-")
                try {
                    val valid = { screen.display.isValid }
                    if (driver != null) {
                        val display = object : IPhoneDisplay.Stub() {
                            override fun launchState(state: String) = Unit
                            override fun valid() = screen.display.isValid
                            override fun resolveLauncher(target: String): String {
                                check(valid())
                                check(target == (launchOnly ?: app.packageName))
                                if (launchOnly != null) return phoneLauncher(app, target)
                                launchFixture()
                                return ""
                            }
                        }
                        verifyShizuku(driver, screen, display, scratch.toFile())
                        if (screenInput) return "PASS display=$number driver=Shizuku fixture click key chinese emoji restore"
                        return "PASS display=$number driver=Shizuku independentFocus=${screen.display.flags and PhoneScreen.OWN_FOCUS != 0} target=${launchOnly ?: "fixture"}"
                    }
                    val automation = getUiAutomation(UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES)
                    automation.serviceInfo = automation.serviceInfo.apply {
                        flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
                    }
                    val boundary = PhoneBoundary(number)
                    return AndroidCua(automation, number, mapOf(app.packageName to app.packageName), valid,
                        PhoneClipboard { checkNotNull(app.getSystemService(android.content.ClipboardManager::class.java)) },
                        boundary = boundary) { launchFixture() }.use { driver ->
                        if (recovery) return verifyMigration(driver, boundary, app.packageName)
                        val capture = PhoneCapture(screen)
                        runHost(scratch.toFile()) { line -> capture.dispatch(line) { driver.request(it) } }
                        check(driver.writes == 5 && driver.reads == 6)
                        "PASS display=$number reads=${driver.reads} writes=${driver.writes}"
                    }
                } finally {
                    java.nio.file.Files.walk(scratch).use { paths ->
                        paths.sorted(Comparator.reverseOrder()).forEach { java.nio.file.Files.deleteIfExists(it) }
                    }
                }
            } finally {
                runOnMainSync { dialog?.dismiss() }
                screen.release()
            }
        }
    }

    private fun verifyMigration(driver: AndroidCua, boundary: PhoneBoundary, pkg: String): String {
        fun call(method: String, params: JSONObject = JSONObject()) = JSONObject(driver.request(
            JSONObject().put("id", "probe").put("method", method).put("params", params).toString()))
        fun select(): JSONObject {
            val selected = call("getApp", JSONObject().put("selector", pkg)).getJSONObject("result")
            check(!selected.getBoolean("running"))
            val args = JSONObject().put("appHandle", selected.getString("appHandle"))
            check(call("launchApp", args).getJSONObject("result").getBoolean("running"))
            return args
        }
        val old = select()
        check(boundary.tracking())
        boundary.observe(2605, 13459)
        check(boundary.moved(0, 2700, 13459))
        check(call("listWindows", old).getJSONObject("error").getString("message").contains("DISPLAY_EXIT"))
        check(call("getCapabilities").has("result"))
        check(call("listApps").getJSONArray("result").length() == 0)
        val fresh = select()
        check(old.getString("appHandle") != fresh.getString("appHandle"))
        check(call("listWindows", old).has("error"))
        check(call("listWindows", fresh).getJSONArray("result").getJSONObject(0).getBoolean("isOnScreen"))
        check(driver.writes == 0)
        return "PASS simulated migration, fresh selection, old handle rejected, zero input"
    }

    private fun verifyRecreate(manager: DisplayManager, images: ImageReader, driver: IPhoneDriver): String {
        val app = targetContext
        val screens = mutableListOf<PhoneScreen>()
        val catalog = JSONObject().put(app.packageName, app.packageName).toString()
        PhoneSession(manager, images.surface, driver, catalog, { true }, { screen ->
            object : IPhoneDisplay.Stub() {
                override fun valid() = screen.display.isValid
                override fun launchState(state: String) = Unit
                override fun resolveLauncher(target: String): String = error("Unexpected launch")
            }
        }, { screens.add(it) }, {}).use { session ->
            session.open()
            val first = screens.single()
            first.release()
            val deadline = android.os.SystemClock.elapsedRealtime() + 2000
            while (first.display.isValid && android.os.SystemClock.elapsedRealtime() < deadline) Thread.sleep(30)
            check(!first.display.isValid)
            fun query() = JSONObject(session.request(1, """{"id":"probe","method":"getCapabilities","params":{}}"""))
            check(query().has("result"))
            check(screens.size == 2 && screens.last().display.isValid)
            repeat(100) { check(query().has("result")) }
            check(screens.size == 2)
            return "PASS display replacement ${first.display.displayId} -> ${screens.last().display.displayId}, 100 reads without recreation"
        }
    }

    private fun runCatchingOnMain(block: () -> Unit): Result<Unit> {
        var outcome: Result<Unit>? = null
        runOnMainSync { outcome = runCatching(block) }
        return checkNotNull(outcome)
    }

    private fun withShizuku(run: (IPhoneDriver) -> String): String {
        val available = CompletableFuture<Unit>()
        val received = Shizuku.OnBinderReceivedListener { available.complete(Unit) }
        Shizuku.addBinderReceivedListenerSticky(received)
        try {
            available.get(5, TimeUnit.SECONDS)
        } finally {
            Shizuku.removeBinderReceivedListener(received)
        }
        check(Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) { "Shizuku permission required" }
        val connected = CompletableFuture<IPhoneDriver>()
        val args = Shizuku.UserServiceArgs(ComponentName(targetContext, PhoneDriver::class.java))
            .daemon(false).processNameSuffix("probe").tag("relink-test").version(8)
        val link = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, service: IBinder) {
                connected.complete(IPhoneDriver.Stub.asInterface(service))
            }
            override fun onServiceDisconnected(name: ComponentName) = Unit
        }
        Shizuku.bindUserService(args, link)
        try {
            return run(connected.get(12, TimeUnit.SECONDS))
        } finally {
            Shizuku.unbindUserService(args, link, true)
        }
    }

    private fun verifyShizuku(driver: IPhoneDriver, screen: PhoneScreen, display: IPhoneDisplay, scratch: File) {
        try {
            val id = launchOnly ?: targetContext.packageName
            driver.open(screen.display.displayId, org.json.JSONObject().put(id, id).toString(), display)
            if (screenInput) {
                check(launchOnly == null && id == targetContext.packageName)
                verifyScreenInput(driver, id, screen.display.displayId)
                return
            }
            val capture = PhoneCapture(screen)
            runHost(scratch) { line ->
                if (launchOnly != null) {
                    check(org.json.JSONObject(line).getString("method") in
                        setOf("getCapabilities", "findApps", "getApp", "launchApp", "listWindows"))
                }
                capture.dispatch(line) { driver.request(1L, it) }
            }
        } finally {
            driver.close()
        }
    }

    private fun verifyScreenInput(driver: IPhoneDriver, id: String, displayId: Int) {
        fun call(method: String, params: org.json.JSONObject): org.json.JSONObject {
            val request = org.json.JSONObject().put("id", "probe").put("method", method).put("params", params)
            val reply = org.json.JSONObject(driver.request(1L, request.toString()))
            check(!reply.has("error")) { reply.getJSONObject("error").optString("message") }
            return reply.getJSONObject("result")
        }
        val handle = call("getApp", org.json.JSONObject().put("selector", id)).getString("appHandle")
        fun app() = org.json.JSONObject().put("appHandle", handle)
        fun win() = app().put("windowId", "display-$displayId")
        check(call("launchApp", app()).getBoolean("running"))
        val position = IntArray(2)
        runCatchingOnMain {
            check(testField.display.displayId == displayId && testField.isShown)
            testField.getLocationOnScreen(position)
            position[0] += testField.width / 2
            position[1] += testField.height / 2
        }.getOrThrow()
        call("click", win().put("x", position[0]).put("y", position[1]).put("snapshotId", "old-tree"))
        waitForIdleSync()
        runCatchingOnMain { check(testField.hasFocus() && testField.hasWindowFocus()) }.getOrThrow()
        call("pressKey", win().put("key", "@"))
        waitForIdleSync()
        runCatchingOnMain { check(testField.text.toString() == "@") }.getOrThrow()
        val board = checkNotNull(targetContext.getSystemService(android.content.ClipboardManager::class.java))
        fun contents() = board.primaryClip?.let { clip ->
            List(clip.itemCount) { clip.getItemAt(it).text?.toString() }
        }
        val before = contents()
        val text = "中文 🌊"
        call("typeText", win().put("text", text))
        waitForIdleSync()
        check(contents() == before) { "Clipboard not restored" }
        runCatchingOnMain { check(testField.text.toString() == "@$text") { "Window paste did not reach fixture" } }.getOrThrow()
    }

    private fun runHost(scratch: File, request: (String) -> String) {
        val app = targetContext
        val script = File(scratch, "cua-probe.mjs")
        app.assets.open(script.name).use { input -> script.outputStream().use { input.copyTo(it) } }
        val endpoint = "relink-" + UUID.randomUUID()
        val launch = LocalDshHost.command(app, "android-local-host.mjs")
        launch.directory(scratch)
        launch.environment().apply {
            val home = File(scratch, "home").apply { mkdirs() }
            put("HOME", home.path)
            put("DSH_HOME", home.path)
            put("TMPDIR", scratch.path)
            put("DSH_PERMISSION_MODE", "danger-full-access")
            if (fixtureOnly && launchOnly == null) put("RELINK_TEST_SCREENSHOT", "1")
        }
        launch.command().apply {
            add(lastIndex, script.absolutePath)
            add(endpoint)
            launchOnly?.let { add(it) }
        }
        LocalServerSocket(endpoint).use { server ->
            val process = DshCredentialKey.start(launch, java.security.SecureRandom().generateSeed(32))
            val output = StringBuilder()
            val logs = thread(isDaemon = true) {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach {
                        if (it.startsWith("RELINK_CUA_HOST ")) LocalDshHost.phoneAccess(process, it)
                        output.appendLine(it)
                        if (output.length > 8000) output.delete(0, 4000)
                    }
                }
            }
            val native = thread(isDaemon = true) {
                runCatching {
                    server.accept().use { client ->
                        check(client.peerCredentials.uid == Process.myUid())
                        AndroidCua.servePhone(client, request)
                    }
                }.onFailure { android.util.Log.e("RelinkCua", "Channel ended", it) }
            }
            try {
                check(process.waitFor(55, TimeUnit.SECONDS)) { "Timed out. " + output.toString().takeLast(2200) }
                logs.join(2000)
                native.join(500)
                check(process.exitValue() == 0 && output.contains("RELINK_CUA_OK")) { output.toString().takeLast(2700) }
            } finally {
                if (process.isAlive) process.destroyForcibly()
            }
        }
    }
}
