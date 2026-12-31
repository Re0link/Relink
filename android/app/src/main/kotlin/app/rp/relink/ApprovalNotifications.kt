package app.rp.relink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import java.util.UUID

class RejectApprovalReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        ApprovalNotifications.reject(context, intent)
    }
}

internal object ApprovalNotifications {
    private const val CHANNEL = "task_approval"
    private const val TOKEN = "relink.approval"
    private const val NOTICE = 310
    private class Request(
        val source: String, val id: String, val session: String, val role: ReplyRole,
        val terminal: Boolean, val deadline: Long
    ) {
        val token = UUID.randomUUID().toString()
        var posted = false
        var rejecting = false
        val arguments get() = mapOf("source" to source, "id" to id,
            "sessionId" to session, "owner" to role.id)
    }
    private val pending = mutableMapOf<String, Request>()
    private var channel: MethodChannel? = null
    private var localProcess: Process? = null

    fun bind(platform: MethodChannel) { channel = platform }

    fun unbind(platform: MethodChannel?) {
        if (channel === platform) channel = null
    }

    fun ensureChannel(context: Context): NotificationChannel {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.getNotificationChannel(CHANNEL)?.let { return it }
        val created = NotificationChannel(CHANNEL, context.getString(R.string.approval_channel),
            NotificationManager.IMPORTANCE_HIGH)
        manager.createNotificationChannel(created)
        return created
    }

    fun local(context: Context, process: Process, items: JSONArray?) {
        if (items == null && localProcess !== process) return
        localProcess = if (items == null) null else process
        replace(context, "local", items ?: JSONArray())
    }

    fun replace(context: Context, source: String, items: JSONArray) {
        val live = mutableSetOf<String>()
        for (index in 0 until items.length()) {
            val data = items.optJSONObject(index) ?: continue
            val id = data.optString("id")
            val session = data.optString("sessionId")
            val role = ReplyRole(data.optString("owner"), data.optString("name"))
            val ttl = data.optLong("remainingMs").coerceIn(0L, 300000L)
            if (id.isBlank() || session.isBlank() || role.id.isBlank() || ttl == 0L) continue
            val key = "$source/$id"
            live.add(key)
            pending.getOrPut(key) {
                Request(source, id, session, role, data.optBoolean("terminal"), SystemClock.elapsedRealtime() + ttl)
            }
        }
        pending.entries.removeAll { (key, item) ->
            if (item.source != source || key in live) false else {
                cancel(context, item)
                true
            }
        }
        visibility(context)
    }

    private fun cancel(context: Context, item: Request) {
        if (!item.posted) return
        item.posted = false
        context.getSystemService(NotificationManager::class.java).cancel(item.token, NOTICE)
    }

    fun visibility(context: Context) {
        if (pending.isEmpty()) return
        val app = context.applicationContext
        val interval = DshTaskService.background()
        for (item in pending.values) {
            if (interval == null || item.deadline <= SystemClock.elapsedRealtime()) {
                cancel(app, item)
                continue
            }
            if (item.posted || item.rejecting) continue
            val manager = app.getSystemService(NotificationManager::class.java)
            if (!manager.areNotificationsEnabled() || ensureChannel(app).importance == NotificationManager.IMPORTANCE_NONE) continue
            item.posted = true
            ReplyNotifications.loadAvatar(app, item.role) { picture ->
                val remaining = item.deadline - SystemClock.elapsedRealtime()
                if (!item.posted || interval !== DshTaskService.background() || remaining <= 0) return@loadAvatar
                val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                val view = PendingIntent.getActivity(app, 0, Intent(app, MainActivity::class.java)
                    .setAction("relink.view.${item.token}").putExtra(TOKEN, item.token)
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP), flags)
                val deny = PendingIntent.getBroadcast(app, 0, Intent(app, RejectApprovalReceiver::class.java)
                    .setAction("relink.deny.${item.token}").putExtra(TOKEN, item.token), flags)
                val body = app.getString(if (item.terminal) R.string.approval_terminal else R.string.approval_tool)
                val builder = NotificationCompat.Builder(app, CHANNEL)
                    .setSmallIcon(R.drawable.ic_dsh_task)
                    .setSubText(app.getString(if (item.source == "local") R.string.approval_local else R.string.approval_cloud))
                    .setContentTitle(app.getString(R.string.approval_title, item.role.name.ifBlank { app.getString(R.string.app_name) }))
                    .setContentText(body)
                    .setContentIntent(view)
                    .setVisibility(Notification.VISIBILITY_PRIVATE)
                    .setCategory(Notification.CATEGORY_MESSAGE)
                    .setTimeoutAfter(remaining)
                    .setAutoCancel(true)
                    .setOnlyAlertOnce(true)
                    .addAction(0, app.getString(R.string.approval_view), view)
                    .addAction(0, app.getString(R.string.approval_reject), deny)
                if (picture != null) builder.setLargeIcon(picture)
                try {
                    manager.notify(item.token, NOTICE, builder.build())
                } catch (_: RuntimeException) {
                    item.posted = false
                }
            }
        }
    }

    private fun find(intent: Intent): Request? {
        val token = intent.getStringExtra(TOKEN) ?: return null
        return pending.values.firstOrNull { it.token == token && it.deadline > SystemClock.elapsedRealtime() }
    }

    fun open(intent: Intent) {
        val item = find(intent) ?: return
        channel?.invokeMethod("openApproval", item.arguments)
    }

    fun reject(context: Context, intent: Intent) {
        val item = find(intent) ?: return
        val bridge = channel ?: return
        if (!item.posted || item.rejecting) return
        item.rejecting = true
        bridge.invokeMethod("rejectApproval", item.arguments, object : MethodChannel.Result {
            override fun success(result: Any?) {
                item.rejecting = false
                if (result == true) cancel(context, item)
            }
            override fun error(code: String, message: String?, details: Any?) { item.rejecting = false }
            override fun notImplemented() { item.rejecting = false }
        })
    }
}
