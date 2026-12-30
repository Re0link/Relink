package app.rp.relink

import android.Manifest
import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

private const val CHANNEL = "android-updates"
private const val ID = 6408
private const val OPEN = "app.rp.relink.OPEN_UPDATE"
private const val RUN = "downloading"
private const val VERIFY = "checking"
private const val READY = "ready"
private const val PAUSE = "paused"
private const val ERROR = "interrupted"
private const val STORE = "relink_updates"
private const val SAVED = "release"

private fun Context.apk() = File(cacheDir, "updates/relink.apk")

private class Transfer(val release: JSONObject, var phase: String, var bytes: Long) {
    val size = release.getLong("size")
    val preview = release.getBoolean("preview")
    val version = release.getString("version")
    val mirror = release.getBoolean("mirror")
    var speed = 0L
    var error: String? = null
    var lastNotice = 0L
    @Volatile var cancelled = false

    fun snapshot() = mapOf("phase" to phase, "bytes" to bytes, "speed" to speed,
        "error" to error, "mirror" to mirror)

    fun notice(context: Context): Notification {
        val launch = Intent(context, MainActivity::class.java).setAction(OPEN)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(context, ID, launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val active = phase == RUN || phase == VERIFY
        val percent = (bytes * 100 / size).coerceIn(0, 100).toInt()
        val label = when (phase) {
            RUN -> "正在下载更新 · $percent%"
            VERIFY -> "正在校验安装包"
            PAUSE -> "下载已暂停 · $percent%"
            READY -> if (preview) "更新演示完成" else "更新已就绪，点按安装"
            else -> "下载中断，点按重试"
        }
        val title = if (preview) "Relink 更新演示" else "Relink $version"
        val builder = NotificationCompat.Builder(context, CHANNEL)
            .setContentTitle(title).setContentText(label).setContentIntent(pending)
            .setSmallIcon(if (active) android.R.drawable.stat_sys_download else android.R.drawable.stat_sys_download_done)
            .setOnlyAlertOnce(true).setSilent(true).setOngoing(active).setAutoCancel(!active)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        if (active || phase == PAUSE) builder.setProgress(100, percent, phase == VERIFY)
        return builder.build()
    }
}

class UpdateService : Service() {
    companion object {
        private val worker = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
        private var current: Transfer? = null
        private var channel: MethodChannel? = null
        private var connected = false
        private var pendingOpen = false
        private var service: UpdateService? = null

        fun open(intent: Intent?) {
            if (intent?.action != OPEN) return
            intent.action = null
            if (connected) channel?.invokeMethod("open", null) else pendingOpen = true
        }

        fun detach() {
            connected = false
            channel?.setMethodCallHandler(null)
            channel = null
        }

        fun bind(activity: Activity, messenger: BinaryMessenger) {
            val context = activity.applicationContext
            val prefs = context.getSharedPreferences(STORE, MODE_PRIVATE)
            val manager = context.getSystemService(NotificationManager::class.java)
            val bridge = MethodChannel(messenger, "relink/android-updates")
            channel = bridge
            bridge.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "attach" -> {
                            if (current == null) {
                                val saved = prefs.getString(SAVED, null)?.let { JSONObject(it) }
                                if (saved != null && saved.getLong("versionCode") > UpdateFile.installedCode(context)) {
                                    val done = prefs.getBoolean("ready", false) &&
                                        context.apk().length() == saved.getLong("size")
                                    current = Transfer(saved, if (done) READY else PAUSE, context.apk().length())
                                } else if (saved != null) {
                                    prefs.edit().clear().apply()
                                    worker.execute { context.apk().delete() }
                                    manager.cancel(ID)
                                }
                            }
                            connected = true
                            val job = current
                            result.success(job?.let {
                                val data = it.release
                                it.snapshot() + mapOf("open" to pendingOpen, "release" to
                                    data.keys().asSequence().associateWith { key -> data.opt(key).takeUnless { it == JSONObject.NULL } })
                            })
                            pendingOpen = false
                        }
                        "start" -> {
                            val release = JSONObject(call.arguments as Map<*, *>)
                            val old = current
                            val demo = release.getBoolean("preview")
                            require(!demo || context.packageName.endsWith(".flutterdev"))
                            require(demo || release.getLong("versionCode") > UpdateFile.installedCode(context))
                            val same = old?.release?.getString("sha256") == release.getString("sha256")
                            val job = Transfer(release, RUN, if (same) old!!.bytes else 0)
                            require(job.size in 1..1073741824L)
                            if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                                !prefs.getBoolean("asked", false)) {
                                prefs.edit().putBoolean("asked", true).apply()
                                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ID)
                            }
                            manager.createNotificationChannel(NotificationChannel(CHANNEL,"版本更新",NotificationManager.IMPORTANCE_LOW))
                            context.startForegroundService(Intent(context, UpdateService::class.java))
                            old?.cancelled = true
                            current = job
                            if (!demo) {
                                if (!same) worker.execute { context.apk().delete() }
                                prefs.edit().putString(SAVED, release.toString()).putBoolean("ready", false).apply()
                            }
                            publish(context, job)
                            result.success(null)
                        }
                        "pause" -> {
                            current?.takeIf { it.phase == RUN }?.let {
                                it.cancelled = true
                                it.phase = PAUSE
                                publish(context, it)
                            }
                            result.success(null)
                        }
                        "cancel" -> {
                            val job = current
                            job?.cancelled = true
                            current = null
                            service?.finish()
                            manager.cancel(ID)
                            prefs.edit().remove(SAVED).remove("ready").apply()
                            if (job != null && !job.preview) worker.execute { context.apk().delete() }
                            result.success(null)
                        }
                        "install" -> {
                            val job = current
                            require(job != null && job.phase == READY && !job.preview)
                            if (!context.packageManager.canRequestPackageInstalls()) {
                                activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:" + context.packageName)))
                                result.error("permission","允许安装后，请再次点按立即安装",null)
                            } else {
                                worker.execute {
                                    val valid = runCatching { UpdateFile.verify(context, context.apk(), job.release) }.isSuccess
                                    main.post {
                                        if (job !== current || activity.isFinishing || activity.isDestroyed) {
                                            result.error("cancelled","请重新打开更新",null)
                                        } else if (!valid) {
                                            fail(context, job, "安装包校验失败，请重新下载", true)
                                            result.success(null)
                                        } else runCatching {
                                            val uri = FileProvider.getUriForFile(context, context.packageName + ".chat-capture", context.apk())
                                            activity.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri,
                                                "application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                                            result.success(null)
                                        }.onFailure { result.error("installer","无法打开系统安装器",null) }
                                    }
                                }
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) { result.error("update", "操作失败，请重试", null) }
            }
        }

        private fun fail(context: Context, job: Transfer, message: String, invalid: Boolean) {
            if (current !== job || job.cancelled) return
            if (invalid) {
                context.getSharedPreferences(STORE, MODE_PRIVATE).edit().putBoolean("ready",false).apply()
                worker.execute { context.apk().delete() }
                job.bytes = 0
            }
            job.phase = ERROR
            job.error = message
            publish(context,job)
        }

        private fun publish(context: Context, job: Transfer) {
            if (connected) channel?.invokeMethod("progress", job.snapshot())
            val active = job.phase == RUN || job.phase == VERIFY
            if (!active) service?.finish()
            val now = SystemClock.elapsedRealtime()
            if (job.phase == RUN && now - job.lastNotice < 1000) return
            job.lastNotice = now
            val manager = context.getSystemService(NotificationManager::class.java)
            if (manager.areNotificationsEnabled()) {
                runCatching { manager.notify(ID, job.notice(context)) }
            }
        }
    }

    private var running: Transfer? = null
    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val job = current
        if (job == null || job.cancelled) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (running === job) return START_NOT_STICKY
        service = this
        running = job
        try {
            startForeground(ID,job.notice(this))
            worker.execute { download(job) }
        } catch (_: Exception) {
            fail(applicationContext,job,"无法启动后台下载",false)
        }
        return START_NOT_STICKY
    }

    private fun finish() {
        if (service === this) service = null
        stopForeground(STOP_FOREGROUND_DETACH)
        stopSelf()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        running?.takeIf { it === current }?.let {
            it.cancelled = true
            it.phase = PAUSE
            publish(applicationContext,it)
        }
        finish()
    }

    override fun onDestroy() {
        if (service === this) service = null
        super.onDestroy()
    }

    private fun download(job: Transfer) {
        val context = applicationContext
        if (job.cancelled) return
        var last = SystemClock.elapsedRealtime()
        var offset = job.bytes
        var speed = 0L
        fun report(count: Long) {
            val now = SystemClock.elapsedRealtime()
            if (now - last < 250 && count != job.size) return
            val delta = (count - offset).coerceAtLeast(0)
            speed = delta * 1000 / (now - last).coerceAtLeast(1)
            val sample = speed
            last = now
            offset = count
            main.post {
                if (current === job && !job.cancelled) {
                    job.bytes = count
                    job.speed = sample
                    if (count == job.size) job.phase = VERIFY
                    publish(context,job)
                }
            }
        }
        try {
            if (job.preview) {
                var count = job.bytes
                while (count < job.size && !job.cancelled) {
                    Thread.sleep(260)
                    count = minOf(count + (if(job.mirror) 2100000 else 1550000), job.size)
                    report(count)
                }
                Thread.sleep(450)
            } else {
                UpdateFile.fetch(context.apk(),job.release,{job.cancelled},::report)
                if (job.cancelled) return
                UpdateFile.verify(context,context.apk(),job.release)
            }
            main.post {
                if (current !== job || job.cancelled) return@post
                if (!job.preview) context.getSharedPreferences(STORE, MODE_PRIVATE).edit().putBoolean("ready",true).apply()
                job.phase = READY
                publish(context,job)
            }
        } catch (_: IOException) {
            main.post { fail(context,job,"下载中断，请检查网络或存储空间",false) }
        } catch (_: Exception) {
            main.post { fail(context,job,"安装包校验失败，请重新下载",true) }
        }
    }
}
