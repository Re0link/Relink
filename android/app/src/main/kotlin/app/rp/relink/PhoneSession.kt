package app.rp.relink

import android.hardware.display.DisplayManager
import android.view.Surface
import org.json.JSONObject

internal class PhoneSession(
    private val displays: DisplayManager,
    private val surface: Surface,
    private val driver: IPhoneDriver,
    private val catalog: String,
    private val authorized: () -> Boolean,
    private val callbacks: (PhoneScreen) -> IPhoneDisplay,
    private val attach: (PhoneScreen) -> Unit,
    private val detach: (PhoneScreen) -> Unit,
    private val trace: DshDiagnostics.PhoneAttempt? = null,
) : AutoCloseable {
    private class Active(val screen: PhoneScreen) {
        val capture = PhoneCapture(screen)
    }

    private var active: Active? = null
    private var closed = false

    @Synchronized fun open() {
        check(!closed && active == null && authorized())
        trace?.mark("display_start")
        val screen = try {
            PhoneScreen.create(displays, surface, driver)
        } catch (e: Exception) {
            trace?.mark("display_failed", true, e)
            throw e
        }
        try {
            val display = callbacks(screen)
            trace?.mark("automation_start remoteDisplay=${screen.remoteDisplay}")
            driver.open(screen.display.displayId, catalog, display)
            active = Active(screen)
            attach(screen)
            trace?.mark("automation_ready")
        } catch (e: Exception) {
            trace?.mark("automation_failed", true, e)
            active = null
            runCatching { driver.close() }
            runCatching { screen.release() }
            throw e
        }
    }

    @Synchronized fun request(channel: Long, line: String): String {
        check(!closed)
        // Normal requests reuse the driver's validity check. Never poll the display per frame.
        active?.let { current ->
            return current.capture.dispatch(line) {
                val reply = driver.request(channel, it)
                if (reply.contains("\"code\":\"DISPLAY_CLOSED\"") && !current.screen.display.isValid) {
                    recover(channel, line, reply)
                } else reply
            }
        }
        return recover(channel, line, null)
    }

    private fun recover(channel: Long, line: String, failure: String?): String {
        val message = JSONObject(line)
        if (PhoneBoundary.canStart(message.getString("method")) && authorized()) {
            release()
            try {
                open()
                return driver.request(channel, line)
            } catch (_: Exception) {
                release()
            }
        }
        return failure ?: JSONObject().put("id", message.getString("id")).put("error", JSONObject()
            .put("code", "DISPLAY_CLOSED").put("message", "DISPLAY_CLOSED: 虚拟屏暂不可用")).toString()
    }

    private fun release() {
        val old = active ?: return
        active = null
        detach(old.screen)
        runCatching { driver.close() }
        runCatching { old.screen.release() }
    }

    @Synchronized override fun close() {
        closed = true
        release()
    }
}
