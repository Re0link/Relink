package app.rp.relink

import android.content.Context
import android.graphics.Color
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class PluginPageFactory(private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        PluginPageView(context, MethodChannel(messenger, "plugin/page/$viewId"))
}

internal fun WebView.configurePluginPage() {
    settings.apply {
        javaScriptEnabled = true
        allowFileAccess = false
        allowContentAccess = false
        blockNetworkLoads = true
        domStorageEnabled = false
        setGeolocationEnabled(false)
        setSupportMultipleWindows(true)
    }
}

internal open class PluginPageClient : WebViewClient() {
    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
        when (request.url.scheme) {
            "data", "blob" -> null
            else -> WebResourceResponse("text/plain", "utf-8", null)
        }
}

private const val ORIGIN = "https://chat.invalid"
private class PluginPageView(
    context: Context,
    private val channel: MethodChannel,
) : PlatformView {
    private val web = WebView(context)
    private var proxy: JavaScriptReplyProxy? = null
    private var closed = false
    private var loaded = false

    init {
        web.setBackgroundColor(Color.TRANSPARENT)
        web.configurePluginPage()
        web.webViewClient = object : PluginPageClient() {
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                proxy = null
                if (!closed) channel.invokeMethod("failed", null)
                return true
            }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "load", "loadSettings" -> {
                    if (loaded || !WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
                        result.error("unavailable", "系统 WebView 不支持此页面", null)
                    } else {
                        loaded = true
                        val pageOrigin = if (call.method == "loadSettings") "https://settings-${java.util.UUID.randomUUID()}.invalid" else ORIGIN
                        WebViewCompat.addWebMessageListener(web, "chatPort", setOf(pageOrigin)) { _, message, origin, main, reply ->
                            if (!closed && main && origin.toString().trimEnd('/') == pageOrigin &&
                                message.type == androidx.webkit.WebMessageCompat.TYPE_STRING) {
                                val data = message.data
                                if (data != null && data.length <= 262144) {
                                    proxy = reply
                                    channel.invokeMethod("call", data)
                                }
                            }
                        }
                        web.loadDataWithBaseURL("$pageOrigin/", call.arguments as String, "text/html", "UTF-8", null)
                        result.success(null)
                    }
                }
                "event" -> {
                    proxy?.postMessage(call.arguments as String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
    override fun getView(): View = web
    override fun dispose() {
        closed = true
        proxy = null
        channel.setMethodCallHandler(null)
        web.destroy()
    }
}
