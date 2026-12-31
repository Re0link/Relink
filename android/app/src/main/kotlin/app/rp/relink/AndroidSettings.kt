package app.rp.relink

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Log

internal object AndroidSettings {
    private const val REPLY = "reply_complete"
    private var channelReady = false

    fun ensureChannel(context: Context): NotificationChannel {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (channelReady) manager.getNotificationChannel(REPLY)?.let { return it }
        val channel = NotificationChannel(REPLY, context.getString(R.string.dsh_reply_channel), NotificationManager.IMPORTANCE_DEFAULT)
        manager.createNotificationChannel(channel)
        if (manager.getNotificationChannel("local_generation") != null) {
            manager.deleteNotificationChannel("local_generation")
        }
        channelReady = true
        return manager.getNotificationChannel(REPLY) ?: channel
    }

    fun returnToApp(context: Context): PendingIntent = PendingIntent.getActivity(
        context, 0, Intent(context, MainActivity::class.java).addFlags(
            Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        ), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    fun replyCompleted(context: Context, payload: String, current: () -> Boolean) {
        val background = DshTaskService.background() ?: return
        try {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (!manager.areNotificationsEnabled() ||
                ensureChannel(context).importance == NotificationManager.IMPORTANCE_NONE) return
            ReplyNotifications.post(context, REPLY, payload) { background === DshTaskService.background() && current() }
        } catch (e: RuntimeException) {
            Log.w("Relink/DSH", "Reply notification unavailable", e)
        }
    }

    private fun batteryExempt(context: Context) =
        context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)

    fun status(context: Context, page: String?): Map<String, Boolean?> {
        if (page == "keepAlive") return TaskOverlay.status(context)
        if (page == "notifications") {
            val enabled = context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
            return mapOf(
                "notifications" to enabled,
                "reply" to (enabled && ensureChannel(context).importance != NotificationManager.IMPORTANCE_NONE),
                "approvals" to (enabled && ApprovalNotifications.ensureChannel(context).importance != NotificationManager.IMPORTANCE_NONE)
            )
        }
        return mapOf(
            "background" to if (Build.VERSION.SDK_INT >= 28)
                !context.getSystemService(ActivityManager::class.java).isBackgroundRestricted else null,
            "battery" to batteryExempt(context)
        )
    }

    fun open(activity: Activity, key: String?): Boolean = with(activity) {
        val appUri = Uri.fromParts("package", packageName, null)
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, appUri)
        val appNotifications = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        fun launch(intent: Intent) = runCatching { startActivity(intent) }.isSuccess
        when (key) {
            "overlay" -> launch(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, appUri)) ||
                launch(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)) || launch(details)
            "battery" -> {
                if (batteryExempt(activity)) return launch(details)
                launch(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, appUri)) || launch(details)
            }
            "storage" -> launch(Intent(Settings.ACTION_INTERNAL_STORAGE_SETTINGS))
            "device" -> launch(Intent(Settings.ACTION_DEVICE_INFO_SETTINGS))
            "background" -> launch(details)
            "notifications", "reply", "approvals" -> {
                val enabled = getSystemService(NotificationManager::class.java).areNotificationsEnabled()
                if (!enabled && Build.VERSION.SDK_INT >= 33) {
                    val prefs = getSharedPreferences("rp_preview", Context.MODE_PRIVATE)
                    if (!prefs.getBoolean("requestedNotifications", false)) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9382)
                        prefs.edit().putBoolean("requestedNotifications", true).apply()
                        return true
                    }
                }
                if (enabled && key != "notifications") {
                    val channel = if (key == "approvals") ApprovalNotifications.ensureChannel(activity) else ensureChannel(activity)
                    if (launch(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        .putExtra(Settings.EXTRA_CHANNEL_ID, channel.id))) return true
                }
                launch(appNotifications) || launch(details)
            }
            else -> false
        }
    }
}
