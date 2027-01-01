package app.rp.relink

import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.os.Build
import android.view.Display
import android.view.Surface

internal class PhoneScreen private constructor(
    val display: Display,
    initial: Surface,
    private val local: VirtualDisplay?,
    private val remote: IPhoneDriver?,
) {
    val remoteDisplay get() = remote != null
    @Volatile private var closed = false
    @Volatile var surface: Surface? = initial
        @Synchronized set(value) {
            if (closed || value == null || field === value) return
            if (local != null) local.surface = value else checkNotNull(remote).outputSurface(display.displayId, value)
            field = value
        }

    @Synchronized fun release() {
        if (closed) return
        closed = true
        if (local != null) local.release() else remote?.releaseDisplay(display.displayId)
    }

    companion object {
        const val BASE = DisplayManager.VIRTUAL_DISPLAY_FLAG_PUBLIC or
            DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY or
            DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION or (1 shl 8)
        const val OWN_FOCUS = 1 shl 11

        fun create(manager: DisplayManager, surface: Surface, driver: IPhoneDriver?): PhoneScreen {
            if (driver != null && Build.VERSION.SDK_INT >= 34) {
                val id = driver.createDisplay(surface)
                if (id > 0) {
                    val display = manager.getDisplay(id)
                    if (display != null && display.isValid && display.flags and OWN_FOCUS != 0)
                        return PhoneScreen(display, surface, null, driver)
                    driver.releaseDisplay(id)
                }
            }
            val local = checkNotNull(manager.createVirtualDisplay("Relink", 720, 1280, 320, surface, BASE))
            return PhoneScreen(local.display, surface, local, null)
        }
    }
}
