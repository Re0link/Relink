package app.rp.relink

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process

internal fun shellClipboard(shellContext: () -> Context, looper: Looper): PhoneClipboard {
    // The foreground editor can belong to another UID. Keep the entire transaction
    // in the authorized driver. No clipboard data crosses the app/driver interface.
    val context by lazy {
        val shell = shellContext()
        val info = shell.applicationInfo
        check(info.uid == Process.myUid() && info.packageName == "com.android.shell" &&
            shell.checkSelfPermission("android.permission.READ_CLIPBOARD_IN_BACKGROUND") ==
                PackageManager.PERMISSION_GRANTED) { "CLIPBOARD_UNAVAILABLE" }
        object : ContextWrapper(shell) {
            override fun getOpPackageName(): String = info.packageName
            override fun getPackageName(): String = info.packageName
        }
    }
    val reader by lazy { clipReader(context) }
    return PhoneClipboard({ reader(it) }) {
        ClipboardManager::class.java.getConstructor(Context::class.java, Handler::class.java)
            .newInstance(context, Handler(looper))
    }
}

private fun clipReader(context: Context): (ClipboardManager) -> ClipData? {
    val normal: (ClipboardManager) -> ClipData? = { it.primaryClip }
    if (Build.VERSION.SDK_INT < 34) return normal
    // Some frameworks query Settings through an application process before reading.
    // The shell service has no application thread. Use the extended service signature
    // only where provided, reporting the real shell UID/package and automated access.
    val api = Class.forName("android.content.IClipboard")
    val string = String::class.java
    val read = try {
        api.getMethod("getPrimaryClip", string, string, string, string,
            Integer.TYPE, Integer.TYPE, java.lang.Boolean.TYPE)
    } catch (_: NoSuchMethodException) {
        return normal
    }
    val binder = Class.forName("android.os.ServiceManager")
        .getMethod("getService", string).invoke(null, Context.CLIPBOARD_SERVICE)
    val service = Class.forName("android.content.IClipboard\$Stub")
        .getMethod("asInterface", IBinder::class.java).invoke(null, binder)
    val user = Context::class.java.getMethod("getUserId").invoke(context)
    val label = context.applicationInfo.loadLabel(context.packageManager).toString()
    return {
        read.invoke(service, context.packageName, label, null, context.attributionTag, user,
            context.deviceId, false) as ClipData?
    }
}
