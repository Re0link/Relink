package app.rp.relink

import android.app.Application
import android.os.Binder
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference
import moe.shizuku.server.IRemoteProcess
import moe.shizuku.server.IShizukuService
import rikka.shizuku.Shizuku
import rikka.shizuku.ShizukuProvider

class PhoneProvider : ShizukuProvider() {
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        if (method != "relink.phone") return super.call(method, arg, extras)
        val uid = Binder.getCallingUid()
        if (uid != 0 && uid != 2000) return null
        return PhoneCompat.receive(uid, arg, extras?.getBinder("driver") ?: return null)
    }
}

internal class PhoneCompat(
    private val uid: Int,
    private val connected: (IBinder) -> Unit,
    private val failed: (String, Throwable?) -> Unit,
) {
    private val ticket = UUID.randomUUID().toString()
    private val lifetime = Binder()
    private val death = IBinder.DeathRecipient { report("compat_dead") }
    private var driver: IBinder? = null
    @Volatile private var closed = false
    private var child: IRemoteProcess? = null

    companion object {
        private val pending = AtomicReference<PhoneCompat?>()
        private val main = Handler(Looper.getMainLooper())
        private val worker = Executors.newSingleThreadExecutor()

        fun receive(uid: Int, ticket: String?, binder: IBinder): Bundle? {
            val link = pending.get() ?: return null
            if (uid != link.uid || link.ticket != ticket || !pending.compareAndSet(link, null)) return null
            main.post { link.attach(binder) }
            return Bundle().apply { putBinder("lifetime", link.lifetime) }
        }
    }

    private fun report(stage: String, error: Throwable? = null) {
        main.post { if (!closed) failed(stage, error) }
    }

    private fun attach(binder: IBinder) {
        if (closed) return
        try {
            binder.linkToDeath(death, 0)
            driver = binder
            connected(binder)
        } catch (e: Exception) {
            report("compat_attach", e)
        }
    }

    fun launch(app: Application) {
        check(uid == 0 || uid == 2000)
        val service = IShizukuService.Stub.asInterface(checkNotNull(Shizuku.getBinder()))
        val command = arrayOf("/system/bin/env", "CLASSPATH=${app.applicationInfo.sourceDir}",
            "/system/bin/app_process", "/system/bin", PhoneCompatMain::class.java.name,
            app.packageName, Process.myUid().toString())
        check(pending.compareAndSet(null, this))
        worker.execute {
            if (closed) return@execute
            try {
                val process = checkNotNull(service.newProcess(command, null, null))
                child = process
                if (closed) return@execute
                ParcelFileDescriptor.AutoCloseOutputStream(process.outputStream).use {
                    it.write((ticket + "\n").toByteArray())
                }
            } catch (e: Exception) {
                report("compat_launch", e)
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        pending.compareAndSet(this, null)
        driver?.let { runCatching { it.unlinkToDeath(death, 0) } }
        driver = null
        worker.execute {
            runCatching { child?.destroy() }
            child = null
        }
    }
}
