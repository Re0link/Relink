package app.rp.relink

import android.app.Instrumentation
import android.app.Presentation
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.display.DisplayManager
import android.media.ImageReader
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.PixelCopy
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import kotlin.math.abs

internal fun verifyPreviewResize(probe: Instrumentation): String {
    val app = probe.targetContext
    val main = Handler(Looper.getMainLooper())
    val manager = app.getSystemService(DisplayManager::class.java)
    val flags = DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY or DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION
    val colors = intArrayOf(Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW)
    fun ui(action: () -> Unit) {
        var result: Result<Unit>? = null
        probe.runOnMainSync { result = runCatching(action) }
        checkNotNull(result).getOrThrow()
    }
    ImageReader.newInstance(1080, 1920, PixelFormat.RGBA_8888, 3).use { frames ->
        frames.setOnImageAvailableListener({ it.acquireLatestImage()?.close() }, main)
        val host = checkNotNull(manager.createVirtualDisplay("Preview test", 1080, 1920, 240, frames.surface, flags))
        var stage: Presentation? = null
        var source: Presentation? = null
        var feed: android.hardware.display.VirtualDisplay? = null
        var surface: Surface? = null
        lateinit var viewport: PreviewViewport
        var creates = 0
        var resizes = 0
        var destroys = 0
        val available = CompletableFuture<SurfaceTexture>()
        try {
            ui {
                val panel = Presentation(app, host.display).also { stage = it }
                panel.window!!.addFlags(WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED)
                viewport = PreviewViewport(panel.context)
                val texture = TextureView(panel.context)
                texture.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                    override fun onSurfaceTextureAvailable(t: SurfaceTexture, w: Int, h: Int) {
                        creates++
                        available.complete(t)
                    }
                    override fun onSurfaceTextureSizeChanged(t: SurfaceTexture, w: Int, h: Int) { resizes++ }
                    override fun onSurfaceTextureUpdated(t: SurfaceTexture) = Unit
                    override fun onSurfaceTextureDestroyed(t: SurfaceTexture): Boolean { destroys++; return true }
                }
                viewport.bind(texture)
                panel.setContentView(FrameLayout(panel.context).apply { addView(viewport, 540, 960) })
                panel.show()
            }
            val output = Surface(available.get(5, TimeUnit.SECONDS)).also { surface = it }
            val display = checkNotNull(manager.createVirtualDisplay("Color test", 720, 1280, 320, output, flags))
            feed = display
            ui {
                val page = Presentation(app, display.display).also { source = it }
                page.setContentView(object : View(page.context) {
                    val pen = Paint()
                    override fun onDraw(canvas: Canvas) {
                        colors.forEachIndexed { i, color ->
                            pen.color = color
                            val x = (i % 2) * width / 2f
                            val y = (i / 2) * height / 2f
                            canvas.drawRect(x, y, x + width / 2f, y + height / 2f, pen)
                        }
                    }
                })
                page.show()
            }
            val widths = listOf(540, 972, 414, 720, 1008, 414)
            for (w in widths) {
                val h = w * 16 / 9
                ui { viewport.layoutParams = viewport.layoutParams.apply { width = w; height = h } }
                val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                try {
                    val deadline = SystemClock.elapsedRealtime() + 3000
                    while (true) {
                        Thread.sleep(60)
                        val copied = CompletableFuture<Int>()
                        ui {
                            if (viewport.width != w || viewport.height != h) {
                                copied.complete(PixelCopy.ERROR_SOURCE_NO_DATA)
                                return@ui
                            }
                            val pos = IntArray(2)
                            viewport.getLocationInWindow(pos)
                            val area = Rect(pos[0], pos[1], pos[0] + w, pos[1] + h)
                            PixelCopy.request(stage!!.window!!, area, bitmap, { copied.complete(it) }, main)
                        }
                        if (copied.get(2, TimeUnit.SECONDS) == PixelCopy.SUCCESS && colors.indices.all { i ->
                            val v = bitmap.getPixel(if (i % 2 == 0) 12 else w - 12, if (i < 2) 12 else h - 12)
                            val ref = colors[i]
                            abs(Color.red(v) - Color.red(ref)) + abs(Color.green(v) - Color.green(ref)) +
                                abs(Color.blue(v) - Color.blue(ref)) < 90
                        }) break
                        check(SystemClock.elapsedRealtime() < deadline) { "Missing corners at ${w}x$h" }
                    }
                } finally { bitmap.recycle() }
            }
            ui { check(creates == 1 && resizes == 0 && destroys == 0) }
            return "PASS ${widths.size} sizes, 24 corners, creates=$creates resizes=$resizes destroys=$destroys"
        } finally {
            ui { source?.dismiss(); feed?.release(); surface?.release(); stage?.dismiss() }
            host.release()
        }
    }
}
