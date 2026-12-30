package app.rp.relink

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebView
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread

internal fun captureSpacePreview(activity: Activity, html: String, result: MethodChannel.Result) {
    val parent = activity.findViewById<ViewGroup>(android.R.id.content)
    val web = WebView(activity)
    val handler = Handler(Looper.getMainLooper())
    var done = false
    lateinit var timeout: Runnable
    fun finish(image: Bitmap?) {
        if (done) return
        done = true
        handler.removeCallbacks(timeout)
        parent.removeView(web)
        web.destroy()
        if (image == null) {
            result.success(null)
            return
        }
        thread(name = "SpacePreview") {
            val data = try {
                ByteArrayOutputStream().use {
                    if (image.compress(Bitmap.CompressFormat.JPEG, 90, it)) it.toByteArray() else null
                }
            } finally {
                image.recycle()
            }
            handler.post { result.success(data) }
        }
    }
    timeout = Runnable { finish(null) }
    handler.postDelayed(timeout, 6000)
    web.configurePluginPage()
    web.alpha = 0f
    web.isFocusable = false
    web.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
    web.webViewClient = object : PluginPageClient() {
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            finish(null)
            return true
        }
        override fun onPageFinished(view: WebView, url: String) {
            if (done) return
            view.postVisualStateCallback(1L, object : WebView.VisualStateCallback() {
                override fun onComplete(requestId: Long) {
                    if (done || view.width == 0) return
                    val bitmap = Bitmap.createBitmap(720, 405, Bitmap.Config.ARGB_8888)
                    val canvas = Canvas(bitmap)
                    val scale = 720f / view.width
                    canvas.scale(scale, scale)
                    view.draw(canvas)
                    finish(bitmap)
                }
            })
        }
    }
    val density = activity.resources.displayMetrics.density
    parent.addView(web, 0, ViewGroup.LayoutParams((360 * density).toInt(), (720 * density).toInt()))
    web.loadDataWithBaseURL("https://preview.invalid/", html, "text/html", "UTF-8", null)
}
