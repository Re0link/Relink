package app.rp.relink

import android.app.UiAutomation
import android.graphics.Rect
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.accessibility.AccessibilityWindowInfo

// A popup can receive touches while its parent keeps keyboard focus.
// Check geometry once per gesture, never on individual MOVE events.
internal fun checkedInputBounds(
    window: AccessibilityWindowInfo, observedId: Int, observedBounds: Rect, touchInput: Boolean,
): Rect {
    check(window.id == observedId) { "WINDOW_CHANGED: different window" }
    val bounds = Rect().also { window.getBoundsInScreen(it) }
    check(bounds == observedBounds && !bounds.isEmpty && bounds.left >= 0 && bounds.top >= 0 &&
        bounds.right <= 720 && bounds.bottom <= 1280) { "WINDOW_CHANGED: invalid or changed bounds" }
    if (!touchInput) check(window.isFocused) { "FOCUS_REQUIRED: window has no keyboard focus" }
    return bounds
}

internal class PhoneTouch(private val ui: UiAutomation, val id: Int, private val valid: () -> Boolean) {
    private var active = -1L
    private var manual = false
    private var lastX = 0f
    private var lastY = 0f
    @Volatile var epoch = 0L
        private set
    private val setId by lazy { MotionEvent::class.java.getMethod("setDisplayId", Int::class.javaPrimitiveType) }
    private val getId by lazy { MotionEvent::class.java.getMethod("getDisplayId") }

    // Only gesture boundaries need a live window check. MOVE reuses the pinned display,
    // input owner and reflection handles. The manual path never waits for the AI hold.
    private fun emit(action: Int, x: Float, y: Float, time: Long) {
        val event = MotionEvent.obtain(active, time, action, x, y, 0)
        try {
            lastX = x
            lastY = y
            event.source = InputDevice.SOURCE_TOUCHSCREEN
            setId.invoke(event, id)
            check(id > 0 && getId.invoke(event) == id && ui.injectInputEvent(event, false)) { "GESTURE_INTERRUPTED" }
        } finally {
            event.recycle()
        }
    }

    @Synchronized fun available() = active < 0

    @Synchronized fun cancel() {
        if (active < 0) return
        try {
            emit(MotionEvent.ACTION_CANCEL, lastX, lastY, SystemClock.uptimeMillis())
        } finally {
            active = -1
        }
    }

    @Synchronized fun manual(action: Int, x: Float, y: Float, down: Long, time: Long) {
        if (down < 0 || time < down || !x.isFinite() || !y.isFinite()) return
        when (action) {
            MotionEvent.ACTION_DOWN -> {
                epoch++
                cancel()
                if (!valid()) return
                active = down
                manual = true
            }
            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                if (!manual || active != down) return
            else -> return
        }
        emit(action, x.coerceIn(0f, 719f), y.coerceIn(0f, 1279f), time)
        if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
            active = -1
            epoch++
        }
    }

    fun play(plan: PhoneGesture, left: Int, top: Int, observed: Long, stillHere: () -> Boolean) {
        val start = synchronized(this) {
            check(active < 0 && observed == epoch && valid()) { "GESTURE_INTERRUPTED" }
            manual = false
            active = SystemClock.uptimeMillis()
            active
        }
        fun frame(action: Int, x: Float, y: Float) = synchronized(this) {
            check(!manual && active == start && epoch == observed) { "GESTURE_INTERRUPTED" }
            emit(action, left + x, top + y, SystemClock.uptimeMillis())
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) active = -1
        }
        try {
            frame(MotionEvent.ACTION_DOWN, plan.x, plan.y)
            for (i in 1..plan.steps) {
                SystemClock.sleep((start + plan.duration * i / plan.steps - SystemClock.uptimeMillis()).coerceAtLeast(0))
                val t = i.toFloat() / plan.steps
                frame(MotionEvent.ACTION_MOVE, plan.x + (plan.endX - plan.x) * t, plan.y + (plan.endY - plan.y) * t)
            }
            if (plan.duration > 0) {
                if (plan.steps == 0) SystemClock.sleep(plan.duration.toLong())
                check(valid() && stillHere()) { "GESTURE_INTERRUPTED" }
            }
            // Android fires long-click while down. A plain UP on a view that ignored
            // the hold would trigger a short click (for example, opening a profile).
            val hold = plan.duration > 0 && plan.steps == 0
            frame(if (hold) MotionEvent.ACTION_CANCEL else MotionEvent.ACTION_UP, plan.endX, plan.endY)
        } finally {
            synchronized(this) { if (!manual && active == start) cancel() }
        }
    }
}
