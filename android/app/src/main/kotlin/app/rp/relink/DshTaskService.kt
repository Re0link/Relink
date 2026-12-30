package app.rp.relink

import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log

class DshTaskService : Service() {
    private var cpu: PowerManager.WakeLock? = null
    private var stopping = false
    private var shown: ReplyRole? = null
    private var completion: ReplyNotifications.Completion? = null

    override fun onBind(intent: Intent?) = null

    private val main = Handler(Looper.getMainLooper())
    private var loading: ReplyRole? = null

    private fun show(role: ReplyRole, picture: Bitmap?) {
        val notification = ReplyNotifications.progress(applicationContext, role, picture)
        startForeground(role.notificationId, notification)
        shown = role
        val previous = completion
        completion = null
        if (previous != null && previous.id != role.notificationId) previous.deliver(this)
    }

    private fun changeResponder(role: ReplyRole) {
        if (role == shown || role == loading) return
        loading = role
        ReplyNotifications.loadAvatar(applicationContext, role) { picture ->
            if (loading !== role) return@loadAvatar
            loading = null
            if (current !== this || gate.role() != role) return@loadAvatar
            try {
                show(role, picture)
            } catch (e: RuntimeException) {
                Log.w(TAG, "Responder update unavailable", e)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val role = gate.role()
        if (role == null || role.name.isBlank()) {
            promote(startId, null)
        } else {
            // Android requires prompt promotion even if preferences or image
            // decoding stalls. Exactly one path publishes the notification.
            loading = role
            val deadline = Runnable {
                loading = null
                promote(startId, null)
            }
            main.postDelayed(deadline, 500)
            ReplyNotifications.loadAvatar(applicationContext, role) { picture ->
                if (loading !== role) return@loadAvatar
                main.removeCallbacks(deadline)
                loading = null
                promote(startId, picture.takeIf { gate.role() == role })
            }
        }
        return START_NOT_STICKY
    }

    private fun promote(startId: Int, picture: Bitmap?) {
        try {
            show(gate.role() ?: ReplyRole("", ""), picture)
        } catch (e: RuntimeException) {
            gate.startFailed()
            Log.w(TAG, "Foreground promotion unavailable", e)
            stopSelf(startId)
            return
        }
        if (!gate.promoted(this)) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            shown = null
            stopSelf(startId)
            return
        }
        current = this
        if (cpu == null) {
            try {
                cpu = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Relink:DshTask")
                    .apply { setReferenceCounted(false); acquire() }
            } catch (e: SecurityException) {
                Log.w(TAG, "CPU wake lock unavailable", e)
            }
        }
    }

    private fun release() {
        loading = null
        main.removeCallbacksAndMessages(null)
        if (current === this) current = null
        shown = null
        completion = null
        gate.destroyed(this)
        cpu?.let { if (it.isHeld) it.release() }
        cpu = null
    }

    private fun stopWhenIdle() {
        if (stopping) return
        stopping = true
        // The host pipe and the Flutter submission callback can arrive together.
        // Drain queued main-thread events before deciding to release the lock.
        main.post {
            stopping = false
            if (gate.stopIfIdle(this)) {
                val result = completion?.takeIf { it.stillHidden() }
                release()
                stopForeground(if (result == null) STOP_FOREGROUND_REMOVE else STOP_FOREGROUND_DETACH)
                result?.deliver(this)
                stopSelf()
            }
        }
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "Relink/DSH"
        private val gate = DshTaskGate<ReplyRole>()
        private var current: DshTaskService? = null

        internal fun preparing(context: Context, owner: Any, role: ReplyRole?) =
            apply(context, gate.preparing(owner, role))

        internal fun running(context: Context, process: Process, role: ReplyRole?) =
            apply(context, gate.running(process, role))

        internal fun completed(context: Context, result: ReplyNotifications.Completion) {
            val service = current
            if (service != null && service.shown?.notificationId == result.id) {
                service.completion = result
            } else {
                result.deliver(context)
            }
        }

        internal fun visible(context: Context, owner: Any, visible: Boolean) =
            apply(context, gate.visible(owner, visible))

        internal fun background(): Any? = gate.background()

        private fun apply(context: Context, action: DshTaskGate.Action) {
            when (action) {
                DshTaskGate.Action.START -> try {
                    context.startForegroundService(Intent(context, DshTaskService::class.java))
                } catch (e: RuntimeException) {
                    gate.startFailed()
                    Log.w(TAG, "Foreground start unavailable", e)
                }
                DshTaskGate.Action.STOP -> current?.stopWhenIdle()
                DshTaskGate.Action.NONE -> gate.role()?.let { current?.changeResponder(it) }
            }
        }
    }
}
