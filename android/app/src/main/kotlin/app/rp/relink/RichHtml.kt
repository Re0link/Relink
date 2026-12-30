package app.rp.relink

import android.content.Context
import android.content.MutableContextWrapper
import android.os.MessageQueue
import android.graphics.Canvas
import android.graphics.Color
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Trace
import android.util.Log
import org.json.JSONObject
import android.view.Choreographer
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.webkit.ProcessGlobalConfig
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import androidx.webkit.WebViewOutcomeReceiver
import androidx.webkit.WebViewStartUpConfig
import androidx.webkit.WebViewStartUpResult
import androidx.webkit.WebViewStartupException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.Executors

private const val maxDocumentLength = 300_000

class RichHtmlFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    private var used = false
    private var spare: WebView? = null
    private var idle: MessageQueue.IdleHandler? = null

    // Construct at most one unused renderer after leaving a chat. Never pool
    // a loaded document or keep its Activity/JS callbacks across conversations.
    fun prepareNext(context: Context) {
        if (!used || spare != null || idle != null) return
        val task = MessageQueue.IdleHandler {
            idle = null
            Trace.beginSection("Relink.RichHtml.prepareBlank")
            try {
                val blank = WebView(MutableContextWrapper(context))
                spare = blank
                blank.webViewClient = object : WebViewClient() {
                    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                        if (spare === view) clearSpare()
                        return true
                    }
                }
            } catch (error: RuntimeException) {
                clearSpare()
                Log.w("Relink/RichHtml", "Cannot prepare empty view", error)
            } finally {
                Trace.endSection()
            }
            false
        }
        idle = task
        Looper.myQueue().addIdleHandler(task)
    }

    fun clearSpare() {
        idle?.let { Looper.myQueue().removeIdleHandler(it) }
        idle = null
        val view = spare
        spare = null
        view?.destroy()
        used = false
    }

    private fun acquire(context: Context): WebView {
        val blank = spare
        spare = null
        used = true
        if (blank == null) return WebView(context)
        (blank.context as MutableContextWrapper).baseContext = context
        return blank
    }

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        idle?.let { Looper.myQueue().removeIdleHandler(it) }
        idle = null
        val document = (args as? String)?.takeIf { it.length <= maxDocumentLength }.orEmpty()
        return RichHtmlFloor(context, messenger, viewId, document, ::acquire)
    }

    companion object {
        const val type = "app.rp.preview/rich_html"

        fun prepare(context: Context) = RichHtmlRuntime.prepare(context)
    }
}

private object RichHtmlRuntime {
    private val executor = Executors.newSingleThreadExecutor { task -> Thread(task, "Relink-WebViewStartup") }
    private val pending = LinkedHashMap<RichHtmlFloor, () -> Unit>()
    private var started = false
    private var ready = false
    private var scheduled = false
    private const val startupTrace = "Relink.RichHtml.startup"

    fun prepare(context: Context) {
        if (started) return
        started = true
        if (Build.VERSION.SDK_INT >= 29) Trace.beginAsyncSection(startupTrace, 0)
        val app = context.applicationContext
        executor.execute {
            try {
                when {
                    WebViewFeature.isStartupFeatureSupported(app, WebViewFeature.STARTUP_FEATURE_SET_UI_THREAD_STARTUP_MODE_V2) ->
                        ProcessGlobalConfig.apply(ProcessGlobalConfig().setUiThreadStartupModeV2(app, ProcessGlobalConfig.UI_THREAD_STARTUP_MODE_ASYNC))
                    WebViewFeature.isStartupFeatureSupported(app, WebViewFeature.STARTUP_FEATURE_SET_UI_THREAD_STARTUP_MODE) ->
                        ProcessGlobalConfig.apply(ProcessGlobalConfig().setUiThreadStartupMode(app, ProcessGlobalConfig.UI_THREAD_STARTUP_MODE_ASYNC))
                }
            } catch (_: IllegalStateException) {
                // Another integration may have initialized the process first.
            }
            try {
                WebViewCompat.startUpWebView(app, WebViewStartUpConfig.Builder(executor).build(),
                    object : WebViewOutcomeReceiver<WebViewStartUpResult, WebViewStartupException> {
                        override fun onResult(result: WebViewStartUpResult) = finish()

                        override fun onError(error: WebViewStartupException) {
                            Log.w("Relink/RichHtml", "WebView startup failed", error)
                            finish()
                        }
                    },
                )
            } catch (error: RuntimeException) {
                Log.w("Relink/RichHtml", "Cannot schedule WebView startup", error)
                Handler(Looper.getMainLooper()).post { finish() }
            }
        }
    }

    fun enqueue(context: Context, floor: RichHtmlFloor, create: () -> Unit) {
        pending[floor] = create
        prepare(context)
        schedule()
    }

    fun cancel(floor: RichHtmlFloor) {
        pending.remove(floor)
    }

    private fun finish() {
        if (Build.VERSION.SDK_INT >= 29) Trace.endAsyncSection(startupTrace, 0)
        ready = true
        schedule()
    }

    private fun schedule() {
        if (!ready || scheduled || pending.isEmpty()) return
        scheduled = true
        Choreographer.getInstance().postFrameCallback {
            scheduled = false
            val entries = pending.entries.iterator()
            if (entries.hasNext()) {
                val create = entries.next().value
                entries.remove()
                create()
            }
            schedule()
        }
    }
}

private class RichHtmlFloor(context: Context, messenger: BinaryMessenger, id: Int, document: String,
    private val acquire: (Context) -> WebView) :
    PlatformView {
    private val channel = MethodChannel(messenger, "app.rp.preview/rich_html/$id")
    private var awaitingDraw = false
    private val container = object : FrameLayout(context) {
        override fun dispatchDraw(canvas: Canvas) {
            super.dispatchDraw(canvas)
            // The visual callback promises content on the next draw. Notify
            // the timeline only after that draw has reached the platform view.
            if (!awaitingDraw) return
            awaitingDraw = false
            post {
                if (web != null && visualState == null) publishVisualState("ready")
            }
        }
    }
    private var opened: Boolean? = null
    private var ready = false
    private var observing = false
    private var contentHeight: Int? = null
    private var visualState: String? = null
    private var amount: String? = null
    private var web: WebView? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "watchReady" -> {
                    observing = true
                    contentHeight?.let { channel.invokeMethod("height", it) }
                    result.success(visualState)
                }
                "opened" -> {
                    opened = true
                    amount = call.arguments as? String
                    if (ready) dispatchOpenState()
                    result.success(null)
                }
                "closed" -> {
                    opened = false
                    if (ready) dispatchOpenState()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        RichHtmlRuntime.enqueue(context, this) {
            Trace.beginSection("Relink.RichHtml.createWebView")
            try {
                createWebView(context, document)
            } catch (error: RuntimeException) {
                releaseWebView()
                publishVisualState("failed")
                Log.w("Relink/RichHtml", "Cannot show HTML card", error)
            } finally {
                Trace.endSection()
            }
        }
    }

    private fun createWebView(context: Context, document: String) {
        val view = acquire(context)
        web = view
        view.setBackgroundColor(Color.TRANSPARENT)
        view.isHorizontalScrollBarEnabled = false
        view.isVerticalScrollBarEnabled = false
        view.overScrollMode = View.OVER_SCROLL_NEVER
        view.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = false
            allowFileAccess = false
            allowContentAccess = false
            blockNetworkLoads = true
            textZoom = 100
        }
        val origin = "https://relink-card.invalid"
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            WebViewCompat.addWebMessageListener(view, "relinkSize", setOf(origin)) { source, message, url, main, _ ->
                if (source !== web || !main || url.toString().trimEnd('/') != origin ||
                    message.type != androidx.webkit.WebMessageCompat.TYPE_STRING) return@addWebMessageListener
                val height = message.data?.toIntOrNull() ?: return@addWebMessageListener
                // Only this card may resize its own texture. Bound untrusted HTML.
                if (height !in 1..4096 || height == contentHeight) return@addWebMessageListener
                contentHeight = height
                if (observing) channel.invokeMethod("height", height)
            }
        } else {
            publishVisualState("failed")
            releaseWebView()
            return
        }
        view.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (request.isForMainFrame && request.hasGesture() &&
                    request.url.toString() == "relink-card://open"
                ) channel.invokeMethod("open", null)
                return true
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (view !== web || visualState != null) return
                ready = true
                if (opened != null) dispatchOpenState()
                view.postVisualStateCallback(0, object : WebView.VisualStateCallback() {
                    override fun onComplete(requestId: Long) {
                        if (view !== web || visualState != null) return
                        awaitingDraw = true
                        container.invalidate()
                    }
                })
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame && view === web) publishVisualState("failed")
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                releaseWebView()
                publishVisualState("failed")
                return true
            }
        }
        container.addView(view, FrameLayout.LayoutParams(-1, -1))
        view.loadDataWithBaseURL("$origin/", document, "text/html", "UTF-8", null)
    }

    private fun dispatchOpenState() {
        if (opened == true) {
            val detail = JSONObject().put("amount", amount ?: "")
            web?.evaluateJavascript("window.dispatchEvent(new CustomEvent('relink:host-opened', {detail:$detail}))", null)
        } else {
            web?.evaluateJavascript("window.dispatchEvent(new Event('relink:host-closed'))", null)
        }
    }

    private fun publishVisualState(state: String) {
        if (visualState == state) return
        visualState = state
        if (observing) channel.invokeMethod(state, null)
    }

    override fun getView(): View = container

    private fun releaseWebView() {
        val view = web ?: return
        web = null
        container.removeView(view)
        view.destroy()
    }

    override fun dispose() {
        RichHtmlRuntime.cancel(this)
        channel.setMethodCallHandler(null)
        releaseWebView()
    }
}
