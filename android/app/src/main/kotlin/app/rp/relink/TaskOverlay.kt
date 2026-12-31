package app.rp.relink

import android.content.Context
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.os.Build
import android.provider.Settings
import android.view.Display
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.WindowManager.LayoutParams

internal class TaskOverlay {
    private var window: Pair<WindowManager, View>? = null

    fun update(context: Context, backgroundWork: Boolean) {
        val active = window
        if (!backgroundWork || !enabled(context)) {
            if (active == null) return
            try {
                active.first.removeViewImmediate(active.second)
                DshDiagnostics.task(context, "overlay_removed")
            } catch (error: RuntimeException) {
                DshDiagnostics.task(context, "overlay_remove_failed", error)
            } finally {
                window = null
            }
            return
        }
        if (active != null) return
        if (!allowed(context)) {
            DshDiagnostics.task(context, "overlay_permission_missing")
            return
        }
        try {
            val type = LayoutParams.TYPE_APPLICATION_OVERLAY
            val ui = if (Build.VERSION.SDK_INT >= 30) {
                val display = context.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
                context.createDisplayContext(display).createWindowContext(type, null)
            } else context
            val manager = ui.getSystemService(WindowManager::class.java)
            val view = View(ui).apply { importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }
            val params = LayoutParams(
                1, 1, type, LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_NOT_TOUCHABLE,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                alpha = 0f
                title = "Relink:TaskOverlay"
            }
            manager.addView(view, params)
            window = manager to view
            DshDiagnostics.task(context, "overlay_added")
        } catch (error: RuntimeException) {
            DshDiagnostics.task(context, "overlay_add_failed", error)
        }
    }

    companion object {
        private const val KEY = "enhancedKeepAlive"
        private fun prefs(context: Context) = context.getSharedPreferences("rp_preview", Context.MODE_PRIVATE)
        private fun enabled(context: Context) = prefs(context).getBoolean(KEY, false)
        private fun allowed(context: Context) = runCatching { Settings.canDrawOverlays(context) }.getOrDefault(false)

        fun status(context: Context) = mapOf("enabled" to enabled(context), "overlay" to allowed(context))

        fun setEnabled(context: Context, value: Boolean): Map<String, Boolean> {
            val granted = allowed(context)
            if (!value || granted) prefs(context).edit().putBoolean(KEY, value).apply()
            return mapOf("enabled" to enabled(context), "overlay" to granted)
        }
    }
}
