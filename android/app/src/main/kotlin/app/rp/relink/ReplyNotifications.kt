package app.rp.relink

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.JsonReader
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.graphics.drawable.IconCompat
import org.json.JSONObject
import java.io.StringReader
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

internal data class ReplyRole(val id: String, val name: String) {
    val notificationId = (id.ifBlank { name }.hashCode() or Int.MIN_VALUE)
}

internal object ReplyNotifications {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private class Avatar(val name: String, photos: String, val bitmap: Bitmap?) {
        val source = WeakReference(photos)
    }
    private var lastAvatar: Avatar? = null

    private fun avatar(photos: String?, name: String): Bitmap? {
        if (photos == null) return null
        lastAvatar?.let { if (it.name == name && it.source.get() === photos) return it.bitmap }
        val picture = runCatching {
            JsonReader(StringReader(photos)).use { reader ->
                reader.beginObject()
                while (reader.hasNext()) {
                    if (reader.nextName() == name) {
                        val bytes = Base64.decode(reader.nextString(), Base64.DEFAULT)
                        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                        options.inSampleSize = 1
                        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 384) {
                            options.inSampleSize *= 2
                        }
                        options.inJustDecodeBounds = false
                        return@use BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                    }
                    reader.skipValue()
                }
                null
            }
        }.getOrNull()
        lastAvatar = Avatar(name, photos, picture)
        return picture
    }

    private fun build(
        context: Context, channel: String, role: ReplyRole, text: String, time: Long,
        picture: Bitmap?, ongoing: Boolean,
    ): Notification {
        val name = role.name.ifBlank { context.getString(R.string.app_name) }
        val sender = Person.Builder().setName(name).setKey(role.id).setBot(true)
        if (picture != null) sender.setIcon(IconCompat.createWithBitmap(picture))
        val style = NotificationCompat.MessagingStyle(Person.Builder().setName("你").build())
            .addMessage(text, time, sender.build())
        return NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_dsh_task)
            .setContentTitle(name)
            .setContentText(text)
            .setStyle(style)
            .setLargeIcon(picture)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setWhen(time)
            .setContentIntent(AndroidSettings.returnToApp(context))
            .setOngoing(ongoing)
            .setSilent(ongoing)
            .setOnlyAlertOnce(ongoing)
            .setAutoCancel(!ongoing)
            .build()
    }

    // Initial service status uses no MessagingStyle sender. Only add the
    // sender after decoding the avatar so launchers cache the right icon.
    fun loadAvatar(context: Context, role: ReplyRole, ready: (Bitmap?) -> Unit) {
        worker.execute {
            val picture = runCatching {
                val prefs = context.getSharedPreferences("rp_preview", Context.MODE_PRIVATE)
                avatar(prefs.getString("rolePhotos", null), role.name)
            }.getOrNull()
            main.post { ready(picture) }
        }
    }

    fun progress(context: Context, role: ReplyRole, picture: Bitmap?): Notification {
        val channel = AndroidSettings.ensureChannel(context)
        val text = context.getString(R.string.dsh_task_active)
        if (picture != null) {
            return build(context, channel.id, role, text, System.currentTimeMillis(), picture, true)
        }
        // A task without an avatar is service status, not an incoming message.
        return NotificationCompat.Builder(context, channel.id)
            .setSmallIcon(R.drawable.ic_dsh_task)
            .setContentTitle(role.name.ifBlank { context.getString(R.string.app_name) })
            .setContentText(text)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setContentIntent(AndroidSettings.returnToApp(context))
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .build()
    }

    class Completion(val id: Int, val notification: Notification, val stillHidden: () -> Boolean) {
        fun deliver(context: Context) {
            if (!stillHidden()) return
            try {
                context.getSystemService(NotificationManager::class.java).notify(id, notification)
            } catch (error: RuntimeException) {
                Log.w("Relink/DSH", "Reply notification unavailable", error)
            }
        }
    }

    fun post(context: Context, channel: String, payload: String, stillHidden: () -> Boolean) {
        val time = System.currentTimeMillis()
        worker.execute {
            try {
                val message = JSONObject(payload)
                val text = message.getString("text")
                if (text.isBlank()) return@execute
                val id = message.optString("id")
                val prefs = context.getSharedPreferences("rp_preview", Context.MODE_PRIVATE)
                val ids = JSONObject(prefs.getString("roleIds", null) ?: "{}")
                val name = if (id.isBlank()) context.getString(R.string.app_name) else {
                    val original = message.optString("name")
                    if (ids.optString(original) == id) original else
                        ids.keys().asSequence().firstOrNull { ids.optString(it) == id } ?: return@execute
                }
                val picture = if (id.isBlank()) null else avatar(prefs.getString("rolePhotos", null), name)
                val role = ReplyRole(id, name)
                val notification = build(context, channel, role, text, time, picture, false)
                val result = Completion(role.notificationId, notification, stillHidden)
                main.post { DshTaskService.completed(context, result) }
            } catch (_: Exception) {
                Log.w("Relink/DSH", "Could not prepare reply notification")
            }
        }
    }
}
