package app.rp.relink

import android.content.AttributionSource
import android.content.pm.ProviderInfo
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.Looper
import android.os.Process
import kotlin.system.exitProcess

@androidx.annotation.Keep
object PhoneCompatMain {
    @JvmStatic
    @Suppress("DEPRECATION")
    fun main(args: Array<String>) {
        try {
            val uid = Process.myUid()
            require(uid == 0 || uid == 2000)
            val owner = args[1].toInt()
            val authority = args[0] + ".shizuku"
            val ticket = checkNotNull(System.`in`.bufferedReader().readLine())
            require(ticket.length == 36)
            Looper.prepareMainLooper()
            Class.forName("android.app.ActivityThread").getMethod("systemMain").invoke(null)
            val driver = PhoneDriver()
            val host = handoff(authority, owner, ticket, driver)
            val death = IBinder.DeathRecipient { exitProcess(0) }
            host.linkToDeath(death, 0)
            Looper.loop()
            host.unlinkToDeath(death, 0)
        } catch (e: Throwable) {
            android.util.Log.e("RelinkPhone", "Driver startup: " + (e.cause ?: e).javaClass.simpleName)
            exitProcess(1)
        }
    }

    private fun handoff(authority: String, owner: Int, ticket: String, driver: IBinder): IBinder {
        val am = Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null)
        val api = Class.forName("android.app.IActivityManager")
        val user = Class.forName("android.os.UserHandle").getMethod("getUserId", Integer.TYPE)
            .invoke(null, owner) as Int
        val token = Binder()
        val holder = checkNotNull(api.getMethod("getContentProviderExternal", String::class.java,
            Integer.TYPE, IBinder::class.java, String::class.java).invoke(am, authority, user, token, authority))
        try {
            val info = holder.javaClass.getField("info").get(holder) as ProviderInfo
            check(info.applicationInfo.uid == owner && info.applicationInfo.sourceDir == System.getenv("CLASSPATH"))
            val provider = holder.javaClass.getField("provider").get(holder)
            val call = Class.forName("android.content.IContentProvider").methods.single {
                it.name == "call" && it.parameterTypes.size == (if (Build.VERSION.SDK_INT >= 31) 5 else 6)
            }
            val extras = Bundle().apply { putBinder("driver", driver) }
            val pkg = if (Process.myUid() == 2000) "com.android.shell" else null
            val reply = if (Build.VERSION.SDK_INT >= 31) {
                val source = AttributionSource.Builder(Process.myUid()).setPackageName(pkg).build()
                call.invoke(provider, source, authority, "relink.phone", ticket, extras)
            } else {
                call.invoke(provider, pkg, null, authority, "relink.phone", ticket, extras)
            }
            return checkNotNull((reply as? Bundle)?.getBinder("lifetime"))
        } finally {
            api.getMethod("removeContentProviderExternalAsUser", String::class.java, IBinder::class.java,
                Integer.TYPE).invoke(am, authority, token, user)
        }
    }
}
