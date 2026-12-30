package app.rp.relink

import android.app.UiAutomation
import android.graphics.Rect
import android.net.LocalSocket
import android.os.SystemClock
import android.view.Display
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import androidx.annotation.RequiresApi
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.UUID

@RequiresApi(30)
internal class AndroidCua(
    private val automation: UiAutomation,
    private val displayId: Int,
    private val apps: Map<String, String>,
    private val valid: () -> Boolean,
    private val clipboard: PhoneClipboard,
    private val launchState: (String) -> Unit = {},
    private val automaticInput: () -> Unit = {},
    private val taskOwner: (Int) -> String? = { null },
    private val boundary: PhoneBoundary = PhoneBoundary(displayId),
    private val launch: (String) -> Unit,
) : AutoCloseable {
    private val handles = mutableMapOf<String, String>()
    private var selectedChannel = 0L
    private val identities = mutableMapOf<String, String>()
    private fun identity(pkg: String) = identities.getOrPut(pkg) {
        val bytes = MessageDigest.getInstance("SHA-256").digest(pkg.toByteArray())
        val hex = "0123456789abcdef"
        buildString(64) {
            for (b in bytes) {
                append(hex[(b.toInt() and 255) ushr 4])
                append(hex[b.toInt() and 15])
            }
        }
    }
    private var target = ""
    private val selection = PhoneWindowState()
    // DSH observes the virtual display. Android window ids only guard the controls
    // from a single observation, and must never be used to address the video surface.
    private val screenId = "display-$displayId"
    val touch = PhoneTouch(automation, displayId) { !boundary.exited() && valid() }
    private val touchEpoch get() = touch.epoch
    private val taskMethod by lazy { runCatching { AccessibilityWindowInfo::class.java.getMethod("getTaskId") }.getOrNull() }
    private fun task(window: AccessibilityWindowInfo) = runCatching { taskMethod?.invoke(window) as? Int }.getOrNull() ?: -1
    private val observedBounds = Rect()
    private val observedRects = mutableMapOf<String, Rect>()
    private var observedEpoch = 0L
    private var snapshot: String? = null
    private var focusedEdit: AccessibilityNodeInfo? = null
    private var screenEpoch = 0L
    private val setKeyDisplay by lazy { KeyEvent::class.java.getMethod("setDisplayId", Int::class.javaPrimitiveType) }
    private val getKeyDisplay by lazy { KeyEvent::class.java.getMethod("getDisplayId") }
    private val injectWithoutAnimationWait by lazy {
        try {
            UiAutomation::class.java.getMethod("injectInputEvent", InputEvent::class.java,
                Boolean::class.javaPrimitiveType, Boolean::class.javaPrimitiveType)
        } catch (_: NoSuchMethodException) {
            null
        }
    }
    private val actions = mutableMapOf<String, AccessibilityNodeInfo>()
    private var windowId = -1
    var reads = 0
        private set
    var writes = 0
        private set

    init {
        require(displayId > Display.DEFAULT_DISPLAY && valid())
        automation.setOnAccessibilityEventListener { event ->
            if (event.eventType == AccessibilityEvent.TYPE_WINDOWS_CHANGED && boundary.tracking() &&
                event.windowChanges and (AccessibilityEvent.WINDOWS_CHANGE_ADDED or AccessibilityEvent.WINDOWS_CHANGE_REMOVED) != 0) {
                runCatching { checkMigration(automation.windowsOnAllDisplays) }
            }
        }
    }

    fun request(line: String, channel: Long = 1L): String {
        require(line.length <= 65536)
        val message = JSONObject(line)
        val response = JSONObject().put("id", message.getString("id"))
        try {
            val result = dispatch(message.getString("method"), message.getJSONObject("params"), channel)
            boundary.requireInside()
            response.put("result", result)
        } catch (e: Exception) {
            if (boundary.exited()) invalidateSnapshot()
            val code = if (e.message == "DISPLAY_CLOSED") "DISPLAY_CLOSED" else "ANDROID_CUA"
            response.put("error", JSONObject().put("code", code).put("message", e.message ?: "Unavailable"))
        }
        return response.toString()
    }

    companion object {
      fun servePhone(client: LocalSocket, request: (String) -> String) {
        val peer = client.peerCredentials
        check(peer.uid == android.os.Process.myUid() && LocalDshHost.authorizedHost(peer.pid))
        val writer = client.outputStream.bufferedWriter()
        client.inputStream.bufferedReader().useLines { lines ->
            lines.forEach { line ->
                require(line.length <= 65536 && LocalDshHost.authorizedHost(peer.pid))
                if (line.contains("\"type\"") && JSONObject(line).has("type")) return@forEach
                writer.write(request(line))
                writer.newLine()
                writer.flush()
            }
        }
      }
    }

    private fun dispatch(method: String, args: JSONObject, channel: Long): Any {
        check(valid()) { "DISPLAY_CLOSED" }
        if (boundary.exited() && boundary.recover(method)) {
            // A new selection must not inherit the old window, coordinates or chooser.
            invalidateSnapshot()
            windowId = -1
            handles.clear()
            selectedChannel = channel
            target = ""
            selection.begin("")
            launchState("idle")
        }
        boundary.requireInside()
        when (method) {
            "getCapabilities" -> return JSONObject().put("sessionLocked", JSONObject.NULL)
                .put("permissions", JSONObject().put("accessibility", true).put("screenRecording", true))
            "listApps", "findApps" -> return JSONArray().apply {
                val active = if (target.isEmpty()) null else try {
                    currentWindow()
                    target.takeUnless { selection.choosing() }
                } catch (_: Transition) { null }
                val query = if (args.isNull("query")) "" else args.getString("query")
                require(query.isEmpty() || !query.isBlank()) { "INVALID_ARGUMENT" }
                val limit = if (query.isEmpty()) Int.MAX_VALUE else args.getInt("maxAppMatches")
                fun add(pkg: String, label: String) {
                    check(length() < limit) { "TOO_MANY_MATCHES" }
                    put(JSONObject().put(if (method == "findApps") "displayName" else "name", label)
                        .put("id", pkg).put("identity", identity(pkg)).put("isRunning", pkg == active))
                }
                if (method == "listApps") {
                    if (active != null) add(active, apps.getValue(active))
                } else apps.forEach { (pkg, label) ->
                    if (label.contains(query, true) || pkg.contains(query, true)) add(pkg, label)
                }
            }
            "getApp" -> {
                val selector = args.getString("selector")
                val pkg = when {
                    selector in apps -> selector
                    selector.length == 64 -> identities.entries.singleOrNull { it.value == selector }?.key
                    else -> apps.entries.singleOrNull { it.value == selector }?.key
                }
                    ?: error("APP_NOT_FOUND_OR_AMBIGUOUS")
                if (channel != selectedChannel) {
                    handles.clear()
                    invalidateSnapshot()
                    selectedChannel = channel
                }
                val handle = handles.getOrPut(pkg) { UUID.randomUUID().toString() }
                // DSH launches on running=false. A missing root during navigation is not an exit.
                // Each window read and action still validates the foreground package.
                val running = selection.matches(pkg) && !selection.choosing()
                if (running) screenEpoch = touchEpoch
                return JSONObject().put("appHandle", handle).put("name", apps[pkg]).put("running", running)
                    .put("authorization", JSONObject().put("name", apps[pkg]).put("id", identity(pkg)))
            }
        }
        check(channel == selectedChannel) { "STALE_SESSION: select the app again with cua.getApp" }
        val handle = args.getString("appHandle")
        if (method != "launchApp") require(handles[target] == handle) { "APP_NOT_ACTIVE" }
        if (args.has("windowId")) check(args.getString("windowId") == screenId) { "STALE_DISPLAY" }
        return when (method) {
            "launchApp" -> {
                val next = handles.entries.singleOrNull { it.value == handle }?.key ?: error("APP_ACCESS_DENIED")
                if (selection.choosing()) {
                    awaitWindow(resolve = true)
                    check(!selection.choosing() || target == next) { selection.label() }
                }
                if (selection.matches(next)) return launchResult(handle, false)
                invalidateSnapshot()
                target = ""
                boundary.selecting()
                selection.begin(next)
                launchState("starting")
                try {
                    automaticInput()
                    launch(next)
                    check(awaitWindow(launching = true, timeout = 6500) != null) {
                        "TARGET_NOT_ON_DISPLAY: 未能确认目标应用进入虚拟屏前台，请勿重复启动"
                    }
                } catch (error: Exception) {
                    selection.begin("")
                    launchState("failed")
                    throw error
                }
                target = next
                launchState(if (selection.choosing()) "choice" else "visible")
                launchResult(handle, true)
            }
            "resolveAppChoice" -> resolveAppChoice(handle, args)
            "listWindows" -> {
                val epoch = touchEpoch
                val visible = awaitWindow() != null
                if (visible) screenEpoch = epoch
                JSONArray().put(screenInfo(onScreen = visible))
            }
            "screenshot" -> {
                check(!selection.choosing()) { selection.label() }
                screenEpoch = touchEpoch
                screenInfo().put("captureDisplay", displayId).put("touchEpoch", screenEpoch)
            }
            "getState" -> observe(args)
            "pressKey" -> keyboard(method, args)
            "typeText" -> keyboard(method, args)
            "click", "drag", "scroll" -> gesture(method, args)
            "invoke", "setValue" -> perform(method, args)
            else -> error("UNSUPPORTED_ACTION")
        }
    }

    private fun launchResult(handle: String, dispatched: Boolean): JSONObject {
        screenEpoch = touchEpoch
        val result = JSONObject().put("appHandle", handle).put("name", apps[target])
            .put("running", !selection.choosing()).put("dispatched", dispatched)
        if (selection.choosing()) result.put("choice", JSONObject().put("id", selection.issueChoice()))
        return result
    }

    // Only opening, reading foreground state and resolving the chooser may wait.
    // Input always validates the original observation once and never retries.
    private class Transition(reason: String) : IllegalStateException(reason)

    private fun awaitWindow(
        launching: Boolean = false,
        resolve: Boolean = false,
        waitForApp: Boolean = false,
        timeout: Long = 1500,
    ): AccessibilityWindowInfo? {
        val deadline = SystemClock.elapsedRealtime() + timeout
        var refreshed = false
        while (true) {
            check(valid()) { "DISPLAY_CLOSED" }
            try {
                val current = currentWindow(launching = launching, resolving = resolve && selection.choosing())
                if (!waitForApp || !selection.choosing()) return current
            } catch (error: Transition) {
                if (!refreshed && android.os.Build.VERSION.SDK_INT >= 34) {
                    automation.clearCache()
                    refreshed = true
                }
            }
            if (SystemClock.elapsedRealtime() >= deadline) return null
            Thread.sleep(100)
        }
    }

    private fun resolveAppChoice(handle: String, args: JSONObject): JSONObject {
        val choice = args.getString("choice")
        require(choice == "original" || choice == "clone" || choice == "confirm")
        require(selection.consumeChoice(args.getString("choiceId"))) { "STALE_APP_CHOICE" }
        val epoch = touchEpoch
        fun manual(): JSONObject {
            check(selection.choosing()) { "TARGET_NOT_ON_DISPLAY" }
            return JSONObject().put("manual", true).put("choiceId", selection.issueChoice())
        }
        val window = awaitWindow(resolve = true, waitForApp = choice == "confirm") ?: return manual()
        if (!selection.choosing()) return launchResult(handle, false)
        if (!touch.available()) return manual()
        val name = apps.getValue(target)
        if (name.isBlank()) return manual()
        val root = window.root?.takeIf { it.windowId == window.id &&
            it.packageName?.toString() == PhoneWindowState.RESOLVER } ?: return manual()
        val buttons = mutableMapOf<String, AccessibilityNodeInfo>()
        // Only resolve the two rows after the user chooses. Never reuse coordinates or an old tree.
        for (node in root.findAccessibilityNodeInfosByText(name)) {
            if (!node.isVisibleToUser || node.windowId != window.id) continue
            val key = PhoneWindowState.option(name, node.text?.toString()).ifEmpty {
                PhoneWindowState.option(name, node.contentDescription?.toString())
            }
            if (key.isEmpty()) continue
            var button = node
            while (!button.isClickable && button != root) button = button.parent ?: break
            if (button == root || !button.isClickable || !button.isEnabled || !button.isVisibleToUser ||
                button.windowId != window.id || button.packageName?.toString() != root.packageName?.toString()) continue
            if (buttons.put(key, button)?.let { it != button } == true) return manual()
        }
        if (buttons.size != 2 || buttons["original"] == buttons["clone"]) return manual()
        val selected = buttons.getValue(choice)
        val current = awaitWindow(resolve = true) ?: return manual()
        if (!selection.choosing()) return launchResult(handle, false)
        if (current.id != window.id) return manual()
        if (!selected.refresh() || !selected.isVisibleToUser || !selected.isEnabled || !selected.isClickable ||
            selected.windowId != current.id || selected.packageName?.toString() != root.packageName?.toString() ||
            !touch.available() || touchEpoch != epoch) return manual()
        invalidateSnapshot()
        if (!selected.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return manual()
        writes++
        awaitWindow(resolve = true, waitForApp = true, timeout = 6500) ?: return manual()
        return launchResult(handle, true)
    }

    // Inspect window metadata only on other displays. Never request their roots or pixels.
    private fun checkMigration(all: android.util.SparseArray<List<AccessibilityWindowInfo>>) {
        for (index in 0 until all.size()) {
            val id = all.keyAt(index)
            if (id == displayId) continue
            for (other in all.valueAt(index)) {
                if (boundary.moved(id, other.id, task(other))) {
                    runCatching { touch.cancel() }
                    launchState("escaped")
                    return
                }
            }
        }
    }

    private fun currentWindow(launching: Boolean = false, touchInput: Boolean = false, resolving: Boolean = false): AccessibilityWindowInfo {
        val all = automation.windowsOnAllDisplays
        val windows = all[displayId].orEmpty()
        if (!launching && windows.none { it.id == windowId }) checkMigration(all)
        boundary.requireInside()
        val top = windows.maxByOrNull { it.layer }
        val window = if (top?.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD) {
            check(!touchInput) { "WINDOW_OBSCURED: keyboard covers the window, use the accessibility tree" }
            windows.asSequence().filterNot { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }.maxByOrNull { it.layer }
        } else top
        if (window == null) {
            if (!launching && !resolving && windows.isEmpty() && selection.empty(SystemClock.elapsedRealtime())) {
                invalidateSnapshot()
                target = ""
                error("DISPLAY_EMPTY: select again if the user wants to reopen this app")
            }
            throw Transition("NO_WINDOW: 虚拟屏暂无前台窗口")
        }
        selection.windowPresent()
        check(window.displayId == displayId) { "WRONG_DISPLAY" }
        val rect = Rect().also { window.getBoundsInScreen(it) }
        if (!PhoneWindowState.inFrame(rect.left, rect.top, rect.right, rect.bottom)) {
            throw Transition("WINDOW_OFFSCREEN: 窗口尚未进入虚拟屏")
        }
        val taskId = task(window)
        // The same window is queried on every read and gesture. Resolve ownership only
        // when it changes, never per frame or per accessibility node (PhoneBoundaryCheck).
        if (!selection.choosing() && boundary.owns(window.id, taskId)) return window
        val pkg = taskId.takeIf { it >= 0 }?.let(taskOwner)
            ?: window.root?.takeIf { it.windowId == window.id }?.packageName?.toString()
            ?: throw Transition("OWNER_UNAVAILABLE: 暂时无法确认前台应用")
        val choosing = selection.choosing()
        val accepted = if (resolving) selection.refreshChoice(target, pkg, window.id)
            else selection.accept(pkg, window.id, launching)
        if (!accepted) throw Transition("FOREGROUND_CHANGED: 当前前台应用与目标不符")
        if (!selection.choosing()) boundary.observe(window.id, taskId)
        if (choosing && !selection.choosing()) launchState("visible")
        return window
    }

    private fun screenInfo(onScreen: Boolean = true): JSONObject = JSONObject().put("windowId", screenId)
        .put("title", selection.label()).put("appName", if (selection.choosing()) "系统应用分身选择器" else apps[target])
        .put("bounds", JSONObject().put("x", 0).put("y", 0)
            .put("width", PhoneWindowState.WIDTH).put("height", PhoneWindowState.HEIGHT))
        .put("isOnScreen", onScreen).put("onCurrentSpace", true)

    private fun observe(args: JSONObject): JSONObject {
        invalidateSnapshot()
        observedEpoch = touchEpoch
        check(touch.available()) { "GESTURE_INTERRUPTED" }
        val window = awaitWindow() ?: error("TREE_UNAVAILABLE: 请用 getScreenshot() 查看虚拟屏，勿重复读取控件")
        val root = window.root
        windowId = window.id
        window.getBoundsInScreen(observedBounds)
        val limit = args.getInt("maxElements").coerceIn(1, 256)
        val depthLimit = args.getInt("maxDepth").coerceIn(1, 24)
        val tree = StringBuilder()
        var truncated = false
        var remaining = limit
        reads++
        fun visit(node: AccessibilityNodeInfo, depth: Int) {
            val index = limit - remaining--
            if (node.windowId != windowId || node.packageName?.toString() != target || !node.isVisibleToUser) return
            val key = "e$index"
            tree.append("  ".repeat(depth)).append("[$key] ")
            if (node.isPassword) {
                tree.appendLine("[private]")
                return
            }
            if (node.isEnabled && (node.isClickable || node.isEditable || node.isLongClickable || node.isScrollable)) {
                observedRects[key] = Rect().also { node.getBoundsInScreen(it) }
                if (node.isLongClickable) tree.append("[long] ")
                if (node.isScrollable) tree.append("[scroll] ")
                actions[key] = node
                if (node.isClickable) tree.append("[click] ")
                if (node.isEditable) {
                    tree.append("[edit] ")
                    if (node.isFocused) {
                        focusedEdit = node
                        tree.append("[focused] ")
                    }
                }
            }
            tree.append(node.className?.toString()?.substringAfterLast('.')).append(' ')
            tree.appendLine((node.text ?: node.contentDescription ?: "").take(300).toString()
                .replace('\n', ' ').replace('\r', ' '))
            for (i in 0 until node.childCount) {
                if (depth >= depthLimit || remaining == 0) {
                    truncated = true
                    break
                }
                node.getChild(i)?.let { visit(it, depth + 1) }
            }
        }
        if (selection.choosing()) tree.appendLine(selection.label()) else if (root != null) visit(root, 0)
        if (tree.isEmpty()) tree.append("当前没有可读控件，请用 getScreenshot() 定位，按坐标操作。")
        screenEpoch = observedEpoch
        snapshot = UUID.randomUUID().toString()
        return JSONObject().put("appHandle", handles[target]).put("snapshotId", snapshot)
            .put("windowId", args.opt("windowId") ?: JSONObject.NULL)
            .put("windows", JSONArray().put(screenInfo())).put("truncated", truncated).put("tree", tree.toString())
    }

    // Only element IDs refer to a particular tree. DSH may send an old snapshotId
    // with coordinates even after a newer screenshot. Never reuse it for node access.
    private fun inputWindow(touchInput: Boolean, epoch: Long): AccessibilityWindowInfo {
        check(!selection.choosing()) { selection.label() }
        check(epoch == touchEpoch && touch.available()) { "GESTURE_INTERRUPTED: 请查看最新画面" }
        automaticInput()
        val window = currentWindow(touchInput = touchInput)
        if (!touchInput) check(window.isFocused) { "WINDOW_CHANGED: 目标窗口未获得焦点" }
        return window
    }

    private fun gesture(method: String, args: JSONObject): JSONObject {
        val element = args.has("elementId")
        if (element) check(snapshot != null && args.optString("snapshotId") == snapshot) { "STALE_SNAPSHOT" }
        val epoch = if (element) observedEpoch else screenEpoch
        val window = inputWindow(true, epoch)
        val bounds = if (element) checkedInputBounds(window, windowId, observedBounds, true)
            else Rect().also { window.getBoundsInScreen(it) }
        require(!args.has("useSystemInput") && args.optString("mouseButton", "left") == "left" &&
            args.optInt("clickCount", 1) == 1 && (!args.has("modifiers") || args.getJSONArray("modifiers").length() == 0)) {
            "UNSUPPORTED_ACTION"
        }
        fun x(key: String) = PhoneWindowState.local(args.getDouble(key).toFloat(), bounds.left, bounds.right)
        fun y(key: String) = PhoneWindowState.local(args.getDouble(key).toFloat(), bounds.top, bounds.bottom)
        val plan = when (method) {
            "drag" -> PhoneGesture.drag(x("fromX"), y("fromY"), x("toX"), y("toY"))
            "scroll" -> PhoneGesture.scroll(x("x"), y("y"),
                args.getInt("deltaLinesX"), args.getInt("deltaLinesY"), bounds.width(), bounds.height())
            else -> {
                val hold = args.optInt("holdMs", 0)
                val timeout = ViewConfiguration.getLongPressTimeout()
                if (element) {
                    val key = args.getString("elementId")
                    val node = actions[key] ?: error("ELEMENT_UNAVAILABLE")
                    val original = node.text?.toString()
                    val desc = node.contentDescription?.toString()
                    check(node.refresh() && node.windowId == windowId && node.packageName?.toString() == target &&
                        node.isVisibleToUser && node.isEnabled && !node.isPassword && node.text?.toString() == original &&
                        node.contentDescription?.toString() == desc) { "STALE_SNAPSHOT" }
                    val rect = Rect().also { node.getBoundsInScreen(it) }
                    check(rect == observedRects[key] && rect.intersect(bounds)) { "STALE_SNAPSHOT" }
                    if (hold > 0 && node.isLongClickable) {
                        require(hold <= 1500)
                        invalidateSnapshot()
                        check(touchEpoch == observedEpoch && !boundary.exited()) { "STALE_SNAPSHOT" }
                        check(node.performAction(AccessibilityNodeInfo.ACTION_LONG_CLICK)) { "LONG_PRESS_FAILED" }
                        writes++
                        return JSONObject().put("dispatched", true)
                    }
                    check(node.isClickable) { "NOT_CLICKABLE" }
                    PhoneGesture.tap(rect.exactCenterX() - bounds.left, rect.exactCenterY() - bounds.top, hold, timeout)
                } else PhoneGesture.tap(x("x"), y("y"), hold, timeout)
            }
        }
        invalidateSnapshot()
        touch.play(plan, bounds.left, bounds.top, epoch) {
            runCatching { currentWindow(touchInput = true).id == window.id }.getOrDefault(false)
        }
        writes++
        return JSONObject().put("dispatched", true)
    }

    private fun keyboard(method: String, args: JSONObject): JSONObject {
        check(!args.has("useSystemInput") && (!args.has("modifiers") || args.getJSONArray("modifiers").length() == 0)) {
            "UNSUPPORTED_KEY_OPTIONS"
        }
        val single = method == "pressKey"
        val value = args.get(if (single) "key" else "text")
        require(value is String && value.isNotEmpty()) { "INVALID_TEXT" }
        val epoch = screenEpoch
        val window = inputWindow(false, epoch)
        val node = focusedEdit?.takeIf { observedEpoch == epoch && window.id == windowId }
        invalidateSnapshot()
        fun checkTarget() {
            check(valid() && epoch == touchEpoch && currentWindow().let { it.id == window.id && it.isFocused }) {
                "WINDOW_CHANGED: 目标窗口已变化"
            }
            boundary.requireInside()
        }
        when {
            single && value == "Back" -> sendKey(KeyEvent.KEYCODE_BACK, 0, epoch)
            single || PhoneKeys.isSymbolKey(value) -> PhoneKeys.dispatch(value) { code, meta ->
                sendKey(code, meta, epoch)
            }
            node == null -> pastePhoneText(value, clipboard, ::checkTarget) {
                sendKey(KeyEvent.KEYCODE_PASTE, 0, epoch)
            }
            else -> {
                val original = node.text?.toString()
                val start = node.textSelectionStart
                val end = node.textSelectionEnd
                insertPhoneText(node, value, clipboard) {
                    checkTarget()
                    check(node.refresh() && node.windowId == window.id && node.packageName?.toString() == target &&
                        node.isVisibleToUser && node.isEnabled && node.isEditable && node.isFocused && !node.isPassword &&
                        node.text?.toString() == original && node.textSelectionStart == start && node.textSelectionEnd == end &&
                        epoch == touchEpoch) { "STALE_SNAPSHOT" }
                }
            }
        }
        writes++
        return JSONObject().put("dispatched", true)
    }

    private fun sendKey(code: Int, meta: Int, epoch: Long) {
        val now = SystemClock.uptimeMillis()
        val down = KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0, meta,
            KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD)
        val up = KeyEvent.changeAction(down, KeyEvent.ACTION_UP)
        setKeyDisplay.invoke(down, displayId)
        setKeyDisplay.invoke(up, displayId)
        check(displayId > Display.DEFAULT_DISPLAY && getKeyDisplay.invoke(down) == displayId &&
            getKeyDisplay.invoke(up) == displayId) { "KEY_DISPLAY_UNAVAILABLE" }
        // Wait for delivery, but avoid a full animation barrier on every down/up where supported.
        val inject = injectWithoutAnimationWait
        fun deliver(event: KeyEvent): Boolean = if (inject == null) automation.injectInputEvent(event, true)
            else inject.invoke(automation, event, true, false) as Boolean
        boundary.requireInside()
        check(epoch == touchEpoch) { "GESTURE_INTERRUPTED" }
        val pressed = try {
            deliver(down)
        } finally {
            check(deliver(up)) { "KEY_RELEASE_FAILED: inspect before further input" }
        }
        check(pressed) { "KEY_DISPATCH_FAILED: inspect before further input" }
    }

    private fun perform(method: String, args: JSONObject): JSONObject {
        check(!selection.choosing()) { selection.label() }
        check(observedEpoch == touchEpoch && snapshot != null && snapshot == args.getString("snapshotId")) { "STALE_SNAPSHOT" }
        val node = actions[args.getString("elementId")] ?: error("ELEMENT_UNAVAILABLE")
        automaticInput()
        val original = node.text?.toString()
        val desc = node.contentDescription?.toString()
        val bounds = observedRects[args.getString("elementId")]
        invalidateSnapshot()
        check(currentWindow().id == windowId) { "STALE_SNAPSHOT" }
        check(observedEpoch == touchEpoch && node.refresh() && node.windowId == windowId && node.packageName?.toString() == target &&
            node.isEnabled && node.isVisibleToUser && !node.isPassword && node.text?.toString() == original &&
            node.contentDescription?.toString() == desc && bounds == Rect().also { node.getBoundsInScreen(it) }) { "STALE_SNAPSHOT" }
        boundary.requireInside()
        val sent = if (method == "invoke") {
            check(node.isClickable) { "NOT_CLICKABLE" }
            node.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        } else {
            val value = args.get("value")
            require(node.isEditable && value is String && value.length <= 4096) { "INVALID_TEXT" }
            node.replaceText(value)
        }
        if (sent) writes++
        return JSONObject().put("dispatched", sent)
    }

    private fun invalidateSnapshot() {
        snapshot = null
        focusedEdit = null
        actions.clear()
        observedRects.clear()
    }

    override fun close() {
        automation.setOnAccessibilityEventListener(null)
        runCatching { touch.cancel() }
        invalidateSnapshot()
    }
}
