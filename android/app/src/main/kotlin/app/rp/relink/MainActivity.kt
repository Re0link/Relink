package app.rp.relink

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import androidx.core.content.FileProvider
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Insets
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.MediaStore
import android.net.Uri
import android.speech.RecognizerIntent
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val submissionOwner = Any()
    private var exitHandler: (() -> Unit)? = null
    private var approvalBridge: MethodChannel? = null
    private var documentExport: Pair<(java.io.OutputStream) -> Unit, MethodChannel.Result>? = null
    private var richHtml: RichHtmlFactory? = null
    private var speechResult: MethodChannel.Result? = null
    private var chatSpeech: ChatSpeech? = null
    private var profilePhoto: MethodChannel.Result? = null
    private val fileIo = Executors.newSingleThreadExecutor()
    private val workspaceTree by lazy { WorkspaceTree(this, fileIo) }
    private val chatAttachments by lazy { ChatAttachmentPicker(this, fileIo, ::readProfilePhoto) }
    private var keyboardFrames: KeyboardFrames? = null
    private var portraits: PortraitVideos? = null
    private var localAudio: LocalAudio? = null
    private var voiceOutput: VoiceOutputPlayback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 30) {
            findViewById<FlutterView>(FLUTTER_VIEW_ID)?.let { keyboardFrames?.attach(it) }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        UpdateService.bind(this, messenger)
        UpdateService.open(intent)
        LocalDshHost.phoneSetup?.invoke(MethodChannel(messenger, "relink/phone"))
        flutterEngine.platformViewsController.registry.registerViewFactory("plugin/page", PluginPageFactory(messenger))
        portraits = PortraitVideos(applicationContext, flutterEngine)
        localAudio = LocalAudio(this, messenger)
        chatSpeech = ChatSpeech(this, messenger)
        voiceOutput = VoiceOutputPlayback(this, messenger)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            RichHtmlFactory.type, RichHtmlFactory(messenger).also { richHtml = it },
        )
        val platform = MethodChannel(messenger, "app.rp.preview/platform")
        approvalBridge = platform
        ApprovalNotifications.bind(platform)
        exitHandler = { platform.invokeMethod("localDshExited", null) }
        LocalDshHost.onExit = exitHandler
        platform.setMethodCallHandler { call, result ->
            val storage = getSharedPreferences("rp_preview", MODE_PRIVATE)
            when (call.method) {
                "androidSettingsStatus" -> result.success(AndroidSettings.status(this, call.arguments as? String))
                "setEnhancedKeepAlive" -> result.success(
                    DshTaskService.setEnhanced(applicationContext, call.arguments == true)
                )
                "openAndroidSettings" -> result.success(AndroidSettings.open(this, call.arguments as? String))
                "spacePreview" -> captureSpacePreview(this, call.arguments as String, result)
                "filePreview" -> fileIo.execute {
                    val value = runCatching {
                        previewDelivery(cacheDir, call.argument<String>("id")!!,
                            call.argument<String>("ext")!!, call.argument<Int>("page") ?: 0)
                    }.getOrNull()
                    runOnUiThread { result.success(value) }
                }
                "companionHaptic" -> {
                    val kind = call.arguments as Int
                    val fallback = when {
                        kind >= 21 && Build.VERSION.SDK_INT < 34 -> 4
                        kind >= 16 && Build.VERSION.SDK_INT < 30 -> 1
                        kind == 13 && Build.VERSION.SDK_INT < 30 -> 1
                        else -> kind
                    }
                    window.decorView.performHapticFeedback(fallback)
                    result.success(null)
                }
                "copyStickerImage" -> copyStickerImage(call.arguments as String, result)
                "exportResource", "exportMarkdown", "exportDshDiagnostics" -> {
                    if (documentExport != null) {
                        result.error("busy", "正在导出", null)
                    } else {
                        val write: (java.io.OutputStream) -> Unit = if (call.method == "exportDshDiagnostics") {
                            val phase = call.argument<String>("phase")?.takeIf { it.matches(Regex("[A-Za-z]{1,32}")) } ?: "unknown";
                            { output -> output.write(DshDiagnostics.report(applicationContext, phase).toByteArray()) }
                        } else if (call.method == "exportResource") {
                            val file = File(call.argument<String>("path")!!);
                            { output -> file.inputStream().use { it.copyTo(output) } }
                        } else {
                            val text = call.argument<String>("text")!!;
                            { output -> output.write(text.toByteArray()) }
                        }
                        documentExport = write to result
                        try {
                            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = call.argument<String>("mime") ?: "text/markdown"
                                putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                            }, 9371)
                        } catch (_: ActivityNotFoundException) {
                            documentExport = null
                            result.error("unsupported", "没有可用的文件管理器", null)
                        }
                    }
                }
                "prepareNextRichHtmlView" -> {
                    if (hasWindowFocus()) richHtml?.prepareNext(this)
                    result.success(null)
                }
                "prepareRichHtml" -> {
                    RichHtmlFactory.prepare(applicationContext)
                    result.success(null)
                }
                "load" -> result.success(buildMap {
                    for (key in storedKeys) storage.getString(key, null)?.let { put(key, it) }
                })
                "save" -> {
                    val values = call.arguments as? Map<*, *>
                    if (values == null || values.any { (key, value) -> key !in storedKeys || value !is String }) {
                        result.error("invalid_save", "Unsupported preview setting", null)
                    } else {
                        val editor = storage.edit()
                        values.forEach { (key, value) -> editor.putString(key as String, value as String) }
                        val changesRole = "customRoles" in values || "rolePhotos" in values || "roleCovers" in values
                        val changesBeauty = "beautyPacks" in values || "beautySelection" in values || "fontLibrary" in values
                        val needsRollback = changesRole || changesBeauty || "modelCover" in values
                        if ("userProfile" in values || needsRollback || ("chats" in values && "preferredChatByRole" in values)) {
                            fileIo.execute {
                                val before = if (needsRollback) values.keys.associate { key ->
                                    val name = key as String
                                    name to storage.getString(name, null)
                                } else emptyMap()
                                val saved = editor.commit()
                                if (!saved && needsRollback) {
                                    val rollback = storage.edit()
                                    before.forEach { (key, value) -> rollback.putString(key, value) }
                                    rollback.apply()
                                }
                                runOnUiThread {
                                    if (saved) result.success(null)
                                    else result.error("save_failed", "Could not save preview settings", null)
                                }
                            }
                        } else {
                            editor.apply()
                            result.success(null)
                        }
                    }
                }
                "version" -> {
                    @Suppress("DEPRECATION")
                    result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                }
                "dictate" -> startSpeech(result)
                "startDsh" -> LocalDshHost.invite(applicationContext, result, call.argument<String>("action"))
                "dshClientResult" -> {
                    val stage = call.argument<String>("stage")
                    val code = call.argument<String>("code")
                    val ms = call.argument<Number>("ms")?.toLong() ?: -1
                    DshDiagnostics.client(applicationContext, stage, code, ms)
                    result.success(null)
                }
                "dshPreparing" -> {
                    val role = call.argument<String>("name")?.let { ReplyRole(call.argument<String>("id").orEmpty(), it) }
                    DshTaskService.preparing(applicationContext, submissionOwner, role)
                    result.success(null)
                }
                "readLocalDshHistory" -> LocalDshHost.readHistory(
                    applicationContext, call.arguments<List<String>>().orEmpty(), result,
                )
                "cloudApprovals" -> {
                    val source = call.argument<String>("source")
                    val items = call.argument<List<*>>("items")
                    if (source != null && source.startsWith("ssh.") && items != null) {
                        ApprovalNotifications.replace(applicationContext, source, org.json.JSONArray(items))
                    }
                    result.success(null)
                }
                "localDshAlive" -> result.success(LocalDshHost.isAlive())
                "systemFilesPath" -> result.success(applicationContext.dataDir.path)
                "workspacePath" -> result.success(LocalDshHost.workspace(applicationContext).path)
                "cloudMedia" -> LocalDshHost.cloudMedia(call.argument<List<String>>("refs").orEmpty(), result)
                "sealCloudPassword", "openCloudPassword" -> fileIo.execute {
                    val value = runCatching {
                        CloudPassword.transform(
                            applicationContext.noBackupFilesDir.toPath(),
                            call.method == "sealCloudPassword",
                            call.argument<String>("binding").orEmpty(),
                            call.argument<String>("value").orEmpty()
                        )
                    }.onFailure {
                        val action = if (call.method == "sealCloudPassword") "save" else "unlock"
                        DshDiagnostics.task(applicationContext, "cloud_password_$action", it)
                    }.getOrNull()
                    runOnUiThread { result.success(value) }
                }
                "cloudRevision" -> fileIo.execute {
                    val revision = runCatching { assets.open("cloud/revision").bufferedReader().use { it.readText() } }.getOrNull()
                    runOnUiThread { result.success(revision) }
                }
                "cloudBundle" -> fileIo.execute {
                    val bytes = runCatching { assets.open("cloud/host.tgz").use { it.readBytes() } }.getOrNull()
                    runOnUiThread { result.success(bytes) }
                }
                "pickWorkspaceTree" -> workspaceTree.pick(result)
                "pullWorkspaceTree" -> workspaceTree.sync(call.arguments as? Map<*, *>, false, result)
                "pushWorkspaceTree" -> workspaceTree.sync(call.arguments as? Map<*, *>, true, result)
                "portraitFilmstrip" -> {
                    val path = call.argument<String>("path")!!
                    fileIo.execute {
                        val frames = runCatching { portraitFilmstrip(path) }.getOrNull()
                        runOnUiThread { result.success(frames) }
                    }
                }
                "resourceThumbnail" -> {
                    val path = call.arguments as? String ?: call.argument<String>("path")!!
                    val startUs = if (call.arguments is String) 0L else
                        (call.argument<Number>("startMs")?.toLong() ?: 0L) * 1000L
                    fileIo.execute {
                        val info = runCatching {
                            val video = android.media.MediaMetadataRetriever()
                            try {
                                video.setDataSource(path)
                                val duration = video.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                                val mode = if (startUs == 0L) android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                                    else android.media.MediaMetadataRetriever.OPTION_CLOSEST
                                val frame = if (android.os.Build.VERSION.SDK_INT >= 27)
                                    video.getScaledFrameAtTime(startUs, mode, 480, 480)
                                    else video.getFrameAtTime(startUs, mode)
                                val data = frame?.let {
                                    val out = java.io.ByteArrayOutputStream()
                                    it.compress(android.graphics.Bitmap.CompressFormat.JPEG, 85, out)
                                    it.recycle()
                                    out.toByteArray()
                                }
                                mapOf("duration" to duration, "bytes" to data)
                            } finally { video.release() }
                        }.getOrNull()
                        runOnUiThread { result.success(info) }
                    }
                }
                "pickProfilePhoto" -> pickProfilePhoto(result)
                "pickChatBackgrounds" -> pickProfilePhoto(result, multiple = true)
                "pickChatAttachment" -> chatAttachments.pick(call.arguments as? String, result)
                "share" -> {
                    val share = Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, call.arguments as? String)
                    startActivity(Intent.createChooser(share, null))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        val keyboard = EventChannel(messenger, "app.rp.preview/keyboard")
        if (Build.VERSION.SDK_INT >= 30) {
            val frames = KeyboardFrames(window.decorView)
            keyboardFrames = frames
            keyboard.setStreamHandler(frames)
        } else {
            keyboard.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) = events.endOfStream()
                override fun onCancel(arguments: Any?) = Unit
            })
        }
    }

    private fun copyStickerImage(name: String, result: MethodChannel.Result) {
        fileIo.execute {
            val image = runCatching {
                require(Regex("[a-f0-9]{32}[.](png|jpeg|gif|webp|bmp)").matches(name))
                val directory = File(cacheDir, "sticker-clipboard")
                val file = File(directory, name)
                require(file.isFile && file.length() > 0)
                val uri = FileProvider.getUriForFile(this, "${packageName}.chat-capture", file)
                val clip = ClipData.newUri(contentResolver, "表情包", uri)
                val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
                directory.listFiles()?.forEach { old ->
                    if (old != file && old.lastModified() < cutoff) old.delete()
                }
                clip
            }
            runOnUiThread {
                try {
                    val clipboard = checkNotNull(getSystemService(ClipboardManager::class.java))
                    clipboard.setPrimaryClip(image.getOrThrow())
                    result.success(Build.VERSION.SDK_INT < 33)
                } catch (_: Exception) {
                    result.error("copy_sticker", "无法复制图片", null)
                }
            }
        }
    }

    private fun pickProfilePhoto(result: MethodChannel.Result, multiple: Boolean = false) {
        if (profilePhoto != null) {
            result.error("photo_busy", "已有照片选择正在进行", null)
            return
        }
        val fallback = Intent(Intent.ACTION_OPEN_DOCUMENT).setType("image/*")
            .addCategory(Intent.CATEGORY_OPENABLE)
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
        val request = if (multiple) backgroundPhotoRequest else profilePhotoRequest
        try {
            profilePhoto = result
            @Suppress("DEPRECATION")
            if (Build.VERSION.SDK_INT >= 33) {
                try {
                    val picker = Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*")
                    if (multiple) picker.putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
                    startActivityForResult(picker, request)
                } catch (_: ActivityNotFoundException) {
                    startActivityForResult(fallback, request)
                }
            } else {
                startActivityForResult(fallback, request)
            }
        } catch (_: ActivityNotFoundException) {
            profilePhoto = null
            result.error("photo_picker", "系统照片选择器不可用", null)
        }
    }

    private fun readProfilePhoto(uri: Uri): ByteArray {
        require(uri.scheme == "content")
        val bitmap = if (Build.VERSION.SDK_INT >= 28) {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { decoder, info, _ ->
                val size = info.size
                val scale = minOf(1.0, 1800.0 / maxOf(size.width, size.height))
                decoder.setTargetSize(maxOf(1, (size.width * scale).toInt()), maxOf(1, (size.height * scale).toInt()))
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } else {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            require(options.outWidth > 0 && options.outHeight > 0)
            var sample = 1
            while (maxOf(options.outWidth, options.outHeight) / sample > 2048) sample *= 2
            options.inSampleSize = sample
            options.inJustDecodeBounds = false
            checkNotNull(contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) })
        }
        try {
            return ByteArrayOutputStream().use { stream ->
                check(bitmap.compress(if (bitmap.hasAlpha()) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG, 95, stream))
                stream.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == ChatSpeech.permissionRequest) {
            chatSpeech?.onPermissionsResult(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
        }
    }

    override fun onTrimMemory(level: Int) {
        richHtml?.clearSpare()
        super.onTrimMemory(level)
    }

    override fun onStart() {
        super.onStart()
        DshTaskService.visible(applicationContext, submissionOwner, true)
    }

    override fun onStop() {
        DshTaskService.visible(applicationContext, submissionOwner, false)
        richHtml?.clearSpare()
        chatSpeech?.cancel()
        super.onStop()
    }

    private fun startSpeech(result: MethodChannel.Result) {
        if (speechResult != null) {
            result.error("speech_busy", "A speech request is already active", null)
            return
        }
        val request = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        try {
            speechResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(request, speechRequest)
        } catch (error: ActivityNotFoundException) {
            speechResult = null
            result.error("speech_unavailable", error.message, null)
        }
    }

    @Deprecated("Activity results are delivered by the Flutter activity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 9371) {
            val (write, result) = documentExport ?: return
            documentExport = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                result.success(false)
                return
            }
            fileIo.execute {
                val saved = runCatching {
                    checkNotNull(contentResolver.openOutputStream(uri, "wt")).use(write)
                }
                runOnUiThread {
                    if (saved.isSuccess) result.success(true)
                    else result.error("write", "未能写入文件", null)
                }
            }
            return
        }
        if (requestCode == ChatAttachmentPicker.requestCode) {
            chatAttachments.receive(resultCode, data)
            return
        }
        if (requestCode == LocalAudio.requestCode) {
            localAudio?.onActivityResult(resultCode, data)
            return
        }
        if (requestCode == profilePhotoRequest || requestCode == backgroundPhotoRequest) {
            val pending = profilePhoto ?: return
            profilePhoto = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                pending.success(null)
                return
            }
            val multiple = requestCode == backgroundPhotoRequest
            val uris = if (multiple && data.clipData != null) {
                val clip = data.clipData!!
                (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }.distinct()
            } else listOfNotNull(data.data)
            if (uris.isEmpty()) {
                pending.success(null)
                return
            }
            fileIo.execute {
                try {
                    var totalBytes = 0L
                    val images = uris.map {
                        readProfilePhoto(it).also { bytes ->
                            totalBytes += bytes.size
                            require(totalBytes <= 24L * 1024 * 1024)
                        }
                    }
                    runOnUiThread { pending.success(if (multiple) images else images.single()) }
                } catch (_: Exception) {
                    runOnUiThread {
                        pending.error(
                            "photo_decode",
                            if (multiple) "图片过大或无法读取，请少选几张再试" else "无法打开这张照片，请换一张",
                            null,
                        )
                    }
                }
            }
            return
        }
        if (requestCode == WorkspaceTree.requestCode) {
            workspaceTree.result(resultCode, data)
            return
        }
        if (requestCode != speechRequest) return
        val pending = speechResult
        speechResult = null
        val text = if (resultCode == Activity.RESULT_OK) {
            data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        } else null
        pending?.success(text)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        UpdateService.open(intent)
        ApprovalNotifications.open(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ApprovalNotifications.unbind(approvalBridge)
        approvalBridge = null
        UpdateService.detach()
        if (LocalDshHost.onExit === exitHandler) LocalDshHost.onExit = null
        exitHandler = null
        DshTaskService.preparing(applicationContext, submissionOwner, null)
        richHtml?.clearSpare()
        richHtml = null
        voiceOutput?.dispose()
        voiceOutput = null
        chatSpeech?.dispose()
        chatSpeech = null
        chatAttachments.dispose()
        portraits?.dispose()
        portraits = null
        localAudio?.dispose()
        localAudio = null
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.rp.preview/platform").setMethodCallHandler(null)
        if (Build.VERSION.SDK_INT >= 30) keyboardFrames?.detach()
        keyboardFrames = null
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "app.rp.preview/keyboard").setStreamHandler(null)
        speechResult?.success(null)
        speechResult = null
        workspaceTree.close()
        profilePhoto?.success(null)
        profilePhoto = null
        documentExport = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        portraits?.foreground(true)
        LocalDshHost.phoneActivity?.invoke(this)
    }

    override fun onPause() {
        portraits?.foreground(false)
        LocalDshHost.phoneActivity?.invoke(null)
        super.onPause()
    }

    override fun onDestroy() {
        fileIo.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val speechRequest = 1204
        const val profilePhotoRequest = 1206
        const val backgroundPhotoRequest = 1210
        val storedKeys = setOf("chats", "open", "theme", "language", "portraitSize", "showChatAvatars", "beautyPacks", "beautySelection", "fontLibrary", "roleDrafts", "chatDisplay", "chatDisplayCompanion", "roleIds", "roleOrigins", "roleReplyModes", "roleTypingSpeeds", "defaultReplyMode", "draftRole", "customRoles", "relinkRemoved", "rolePhotos", "roleCovers", "roleGroups", "contactView", "resourceView", "dockOrder", "modelPins", "modelCover", "workFolders", "workNav", "workDrafts", "composerDrafts", "preferredChatByRole", "inboxMarks", "userProfile", "voiceOutput")
    }
}

@android.annotation.TargetApi(30)
private class KeyboardFrames(
    private val decor: View,
) : EventChannel.StreamHandler {
    private val ime = WindowInsets.Type.ime()
    private var sink: EventChannel.EventSink? = null
    private var flutterView: FlutterView? = null
    private var deliveredInsets: WindowInsets? = null
    private var applyResult: WindowInsets? = null
    private var imePosition: ImePosition? = null
    private var imeAnimation: WindowInsetsAnimation? = null
    private var bounds: WindowInsetsAnimation.Bounds? = null
    private var last: MotionState? = null
    private var lastPosition: Int? = null
    private var tracePositions = false
    private val listener = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
        if (imeAnimation == null && sink != null) decor.rootWindowInsets?.let(::emit)
    }

    private val callback = object : WindowInsetsAnimation.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
        override fun onPrepare(animation: WindowInsetsAnimation) {
            if (animation.typeMask and ime != 0) {
                imePosition = (deliveredInsets ?: decor.rootWindowInsets)?.let(::positionOf)
                imeAnimation = animation
                bounds = null
            }
        }

        override fun onStart(animation: WindowInsetsAnimation, bounds: WindowInsetsAnimation.Bounds): WindowInsetsAnimation.Bounds {
            if (imeAnimation === animation) {
                this@KeyboardFrames.bounds = bounds
                (deliveredInsets ?: decor.rootWindowInsets)?.let(::emit)
            }
            return bounds
        }

        override fun onProgress(insets: WindowInsets, runningAnimations: List<WindowInsetsAnimation>): WindowInsets {
            val animation = imeAnimation
            if (animation != null && runningAnimations.contains(animation)) {
                val current = insets.getInsets(ime)
                val visible = insets.isVisible(ime)
                val previous = imePosition
                if (previous == null || previous.insets != current || previous.visible != visible) {
                    imePosition = ImePosition(current, visible)
                    flutterView?.let { applyInsets(it, insets) }
                }
                emit(insets)
            }
            return insets
        }

        override fun onEnd(animation: WindowInsetsAnimation) {
            if (imeAnimation === animation) {
                imeAnimation = null
                imePosition = null
                bounds = null
                decor.rootWindowInsets?.let { insets ->
                    flutterView?.let { applyInsets(it, insets) }
                    emit(insets)
                }
            }
        }
    }

    fun attach(view: FlutterView) {
        flutterView = view
        view.setOnApplyWindowInsetsListener { _, insets ->
            // Layout can deliver the target while the IME is still in motion.
            // Only onProgress may advance the inset until that animation ends.
            val position = imePosition
            val current = if (position != null &&
                (position.insets != insets.getInsets(ime) || position.visible != insets.isVisible(ime))
            ) {
                WindowInsets.Builder(insets).setInsets(ime, position.insets)
                    .setVisible(ime, position.visible).build()
            } else insets
            val result = applyInsets(view, current)
            if (imeAnimation == null) emit(current)
            result
        }
        decor.setWindowInsetsAnimationCallback(callback)
        decor.addOnLayoutChangeListener(listener)
    }

    fun detach() {
        decor.setWindowInsetsAnimationCallback(null)
        decor.removeOnLayoutChangeListener(listener)
        flutterView?.setOnApplyWindowInsetsListener(null)
        flutterView = null
        deliveredInsets = null
        applyResult = null
        imeAnimation = null
        imePosition = null
        bounds = null
        onCancel(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        tracePositions = arguments == true
        (deliveredInsets ?: decor.rootWindowInsets)?.let(::emit)
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        last = null
        lastPosition = null
        tracePositions = false
    }

    private fun positionOf(insets: WindowInsets) = ImePosition(insets.getInsets(ime), insets.isVisible(ime))

    private fun applyInsets(view: FlutterView, insets: WindowInsets): WindowInsets {
        if (deliveredInsets == insets) return applyResult ?: insets
        val applied = view.onApplyWindowInsets(insets)
        deliveredInsets = insets
        applyResult = applied
        return applied
    }

    private fun emit(insets: WindowInsets) {
        val target = sink ?: return
        val resting = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()).bottom
        val current = maxOf(resting, insets.getInsets(ime).bottom)
        val running = bounds
        val open = if (running != null && running.lowerBound.bottom <= resting) {
            maxOf(current, running.upperBound.bottom)
        } else current
        val state = MotionState(resting, open, running != null, current > resting)
        if (state == last && (!tracePositions || current == lastPosition)) return
        last = state
        lastPosition = current
        val density = decor.resources.displayMetrics.density.toDouble()
        // Layout gets the position through FlutterView. Only the opt-in trace
        // needs a position message for every change on the metadata channel.
        target.success(listOf(
            current / density, resting / density, open / density, state.moving,
            if (tracePositions) System.nanoTime() / 1_000 else 0L,
        ))
    }

    private data class ImePosition(val insets: Insets, val visible: Boolean)
    private data class MotionState(val resting: Int, val open: Int, val moving: Boolean, val visible: Boolean)
}
