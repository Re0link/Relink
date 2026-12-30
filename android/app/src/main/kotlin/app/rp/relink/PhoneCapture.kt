package app.rp.relink

import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.PixelCopy
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

internal class PhoneCapture(
    private val screen: PhoneScreen,
) {
    private val id = screen.display.displayId.also { require(it > 0) }

    fun dispatch(line: String, request: (String) -> String): String {
        val response = request(line)
        // Keep PNGs out of Binder. Only an explicit screenshot gets a capture plan.
        if (!response.contains("\"captureDisplay\":")) return response
        val envelope = JSONObject(response)
        val plan = envelope.optJSONObject("result") ?: return response
        if (!plan.has("captureDisplay") || JSONObject(line).optString("method") != "screenshot") return response
        return try {
            val source = checkNotNull(screen.surface)
            check(screen.display.displayId == id && source.isValid && plan.getInt("captureDisplay") == id)
            val bounds = plan.getJSONObject("bounds")
            val x = bounds.getInt("x")
            val y = bounds.getInt("y")
            val rect = Rect(x, y, x + bounds.getInt("width"), y + bounds.getInt("height"))
            check(rect == Rect(0, 0, PhoneWindowState.WIDTH, PhoneWindowState.HEIGHT))
            val bitmap = Bitmap.createBitmap(rect.width(), rect.height(), Bitmap.Config.ARGB_8888)
            val copied = CompletableFuture<Int>()
            try {
                PixelCopy.request(source, rect, bitmap, { copied.complete(it) }, Handler(Looper.getMainLooper()))
                check(copied.get(2, TimeUnit.SECONDS) == PixelCopy.SUCCESS)
                // A page transition does not change the display. Reject a replaced surface or session.
                check(screen.surface === source && screen.display.displayId == id && request(line) == response)
                val png = ByteArrayOutputStream()
                check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, png))
                val result = JSONObject().put("windowId", plan.getString("windowId")).put("bounds", bounds)
                    .put("mimeType", "image/png").put("pixelWidth", bitmap.width).put("pixelHeight", bitmap.height)
                    .put("coordinateSpace", "window-pixels").put("data", Base64.encodeToString(png.toByteArray(), Base64.NO_WRAP))
                envelope.put("result", result).toString()
            } finally {
                copied.thenRun { bitmap.recycle() }
            }
        } catch (_: Exception) {
            envelope.remove("result")
            envelope.put("error", JSONObject().put("code", "CAPTURE_UNAVAILABLE")
                .put("message", "虚拟屏画面暂不可用，未取得截图。请说明情况，不要重复请求。")).toString()
        }
    }
}
