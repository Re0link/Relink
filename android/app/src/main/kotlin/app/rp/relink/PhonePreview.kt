package app.rp.relink

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.SurfaceTexture
import android.graphics.drawable.GradientDrawable
import android.os.SystemClock
import android.view.Gravity
import android.view.MotionEvent
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.roundToInt

internal class PhonePreview {
    private var foreground: MainActivity? = null
    private var connected = false
    private var closeWindow: (() -> Unit)? = null
    private var placement: PreviewPlacement? = null
    private var body: PreviewViewport? = null
    private var display: PhoneScreen? = null
    private var fallback: Surface? = null
    private var output: Surface? = null
    private var driver: IPhoneDriver? = null
    private var touches: PreviewTouches? = null
    private var status: TextView? = null
    private var message = "等待 AI 操作"

    fun activity(value: MainActivity?) {
        if (value !== foreground) hide()
        foreground = value
    }

    fun connected(value: Boolean) {
        connected = value
        if (!value) hide()
    }

    fun hide() {
        closeWindow?.invoke()
        closeWindow = null
    }

    fun show(dark: Boolean) {
        val activity = foreground ?: return
        if (!connected || closeWindow != null || activity.isFinishing || activity.isDestroyed) return
        val density = activity.resources.displayMetrics.density
        fun dp(size: Int) = (size * density).roundToInt()
        fun surface(color: Int, radius: Int) = GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radius).toFloat()
        }
        val paper = if (dark) 0xff1c1d20.toInt() else Color.WHITE
        val well = if (dark) 0xff101113.toInt() else 0xfff2f3f5.toInt()
        val ink = if (dark) 0xfff5f5f7.toInt() else 0xff111112.toInt()
        val host = activity.findViewById<FrameLayout>(android.R.id.content) ?: return
        val edge = dp(4)
        val header = dp(38)
        val footer = dp(26)
        val bounds = placement ?: PreviewPlacement(density, 2 * edge, header + footer)
            .also { placement = it }
        val card = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            isMotionEventSplittingEnabled = false
            background = surface(paper, 17)
            clipToOutline = true
            elevation = dp(6).toFloat()
            setPadding(edge, 0, edge, 0)
        }
        fun render() {
            // Pointer moves only translate the card. Resize never replaces the TextureView.
            card.translationX = bounds.x.toFloat()
            card.translationY = bounds.y.toFloat()
            val params = card.layoutParams
            if (params.width != bounds.width || params.height != bounds.height) {
                params.width = bounds.width
                params.height = bounds.height
                card.layoutParams = params
            }
        }
        fun fit(insets: WindowInsets) {
            val safe = insets.getInsets(WindowInsets.Type.systemBars() or
                WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
            val margin = dp(8)
            val room = host.height - safe.top - safe.bottom
            val composer = (room - dp(160)).coerceIn(0, dp(66))
            if (bounds.fit(safe.left + margin, safe.top + margin,
                    host.width - safe.right - margin, host.height - safe.bottom - margin - composer)) {
                render()
            }
        }
        fun drag(view: View, fromLeft: Boolean? = null) {
            var x = 0f
            var y = 0f
            view.setOnTouchListener { _, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        bounds.begin()
                        x = event.rawX
                        y = event.rawY
                    }
                    MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP -> {
                        val dx = (event.rawX - x).roundToInt()
                        val dy = (event.rawY - y).roundToInt()
                        val changed = if (fromLeft == null) bounds.move(dx, dy)
                            else bounds.resize(fromLeft, dx, dy)
                        if (changed) render()
                    }
                }
                true
            }
        }
        val muted = if (dark) 0xffb5b6bd.toInt() else 0xff64666d.toInt()
        val bar = FrameLayout(activity)
        drag(bar)
        bar.addView(TextView(activity).apply {
            text = "虚拟屏"
            gravity = Gravity.CENTER_VERTICAL
            textSize = 13f
            setSingleLine()
            setPadding(dp(10), 0, 0, 0)
            setTextColor(ink)
        }, FrameLayout.LayoutParams(-1, -1).apply { rightMargin = dp(36) })
        bar.addView(object : View(activity) {
            val pen = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                strokeCap = Paint.Cap.ROUND
                strokeWidth = density * 1.6f
            }
            override fun onDraw(canvas: Canvas) {
                canvas.translate(width / 2f, height / 2f)
                pen.color = well
                canvas.drawCircle(0f, 0f, dp(12).toFloat(), pen)
                pen.color = ink
                val r = 3.8f * density
                canvas.drawLine(-r, -r, r, r, pen)
                canvas.drawLine(-r, r, r, -r, pen)
            }
        }.apply {
            contentDescription = "关闭虚拟屏"
            setOnClickListener { hide() }
        }, FrameLayout.LayoutParams(dp(36), header, Gravity.RIGHT))
        card.addView(bar, -1, header)
        val screen = PreviewViewport(activity).apply {
            background = surface(well, 12)
            clipToOutline = true
        }
        card.addView(screen, LinearLayout.LayoutParams(-1, 0, 1f))
        status = TextView(activity).apply {
            gravity = Gravity.CENTER
            textSize = 12f
            setTextColor(muted)
            background = surface(paper, 14)
            setPadding(dp(8), dp(5), dp(8), dp(5))
            screen.addView(this, FrameLayout.LayoutParams(-2, -2, Gravity.CENTER))
        }
        val handles = FrameLayout(activity)
        for (left in listOf(true, false)) {
            val handle = object : View(activity) {
                val pen = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = muted
                    alpha = 160
                    strokeCap = Paint.Cap.ROUND
                    strokeWidth = density * 1.6f
                }
                override fun onDraw(canvas: Canvas) {
                    canvas.translate(if (left) dp(8).toFloat() else width - dp(8).toFloat(), dp(7).toFloat())
                    canvas.scale(if (left) density else -density, density)
                    canvas.drawLine(0f, 0f, 10f, 10f, pen)
                    canvas.drawLine(6f, 0f, 10f, 4f, pen)
                }
            }
            handle.contentDescription = "拖动调整虚拟屏大小"
            drag(handle, left)
            handles.addView(handle, FrameLayout.LayoutParams(dp(44), footer,
                if (left) Gravity.LEFT else Gravity.RIGHT))
        }
        card.addView(handles, -1, footer)

        val resize = View.OnLayoutChangeListener { _, l, t, r, b, ol, ot, or, ob ->
            if (r - l != or - ol || b - t != ob - ot) host.rootWindowInsets?.let(::fit)
        }
        card.layoutParams = FrameLayout.LayoutParams(bounds.width, bounds.height, Gravity.TOP or Gravity.LEFT)
        render()
        host.rootWindowInsets?.let(::fit)
        card.setOnApplyWindowInsetsListener { _, insets ->
            fit(insets)
            insets
        }
        host.addOnLayoutChangeListener(resize)
        host.addView(card)
        closeWindow = {
            host.removeOnLayoutChangeListener(resize)
            unbindVideo()
            body = null
            status = null
            host.removeView(card)
        }
        body = screen
        bindVideo()
    }

    fun attach(screen: PhoneScreen, idle: Surface, input: IPhoneDriver) {
        unbindVideo()
        display = screen
        driver = input
        fallback = idle
        message = "等待应用打开"
        bindVideo()
    }

    fun launchState(screen: PhoneScreen, state: String) {
        if (screen !== display) return
        showStatus(when (state) {
            "starting" -> "正在打开应用…"
            "choice" -> ""
            "touchFailed" -> "触摸未送达，请重新连接"
            "escaped", "idle" -> "等待应用打开"
            "visible" -> ""
            else -> "未在虚拟屏找到应用窗口"
        })
    }

    private fun showStatus(text: String) {
        message = text
        status?.apply {
            val visible = if (text.isEmpty()) View.GONE else View.VISIBLE
            if (this.text == text && visibility == visible) return
            this.text = text
            visibility = visible
        }
    }

    fun detach(screen: PhoneScreen) {
        if (screen !== display) return
        unbindVideo()
        display = null
        driver = null
        fallback = null
        showStatus("等待 AI 操作")
    }

    private fun releaseOutput() {
        val current = output ?: return
        output = null
        runCatching { display?.surface = fallback }
        current.release()
    }

    private fun unbindVideo() {
        touches?.cancel()
        touches = null
        body?.setOnTouchListener(null)
        releaseOutput()
        body?.bind(null)
    }

    private fun bindVideo() {
        val root = body ?: return
        showStatus(message)
        val id = display?.display?.displayId ?: return
        val input = driver ?: return
        if (id <= 0) return
        root.bind(texture(root))
        touches = PreviewTouches(id, input)
        root.setOnTouchListener(touches)
    }

    private inner class PreviewTouches(id: Int, input: IPhoneDriver) : View.OnTouchListener {
        private val gesture = PreviewGesture { action, px, py, down, time ->
            try {
                input.touch(id, action, px, py, down, time)
            } catch (_: android.os.RemoteException) {
                showStatus("触摸未送达，请重新连接")
            }
        }

        override fun onTouch(view: View, event: MotionEvent): Boolean {
            if (touches !== this || output == null) return false
            gesture.accept(event.actionMasked, event.pointerCount, view.width, view.height,
                event.x, event.y, event.downTime, event.eventTime)
            return true
        }

        fun cancel() = gesture.cancel(SystemClock.uptimeMillis())
    }

    private fun texture(root: View) = TextureView(root.context).apply {
        // Feed the display directly to the texture. No frame capture, decoding or Flutter updates.
        surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(texture: SurfaceTexture, w: Int, h: Int) {
                if (body?.video !== this@apply) return
                val next = Surface(texture)
                output = next
                runCatching { this@PhonePreview.display?.surface = next }.onFailure { releaseOutput() }
            }
            override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, w: Int, h: Int) = Unit
            override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
            override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
                if (body?.video === this@apply) releaseOutput()
                return true
            }
        }
    }
}
