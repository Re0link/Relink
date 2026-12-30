package app.rp.relink

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.os.Bundle
import android.os.PersistableBundle
import android.view.accessibility.AccessibilityNodeInfo
import java.util.UUID

internal fun pastePhoneText(
    value: String,
    clipboard: PhoneClipboard,
    checkWindow: () -> Unit,
    dispatch: () -> Unit,
) {
    // One display-scoped paste. Dispatch is not proof that the app accepted the text.
    clipboard.withTemporaryText(value, checkWindow, dispatch)
}

internal fun AccessibilityNodeInfo.editorText() =
    if (isShowingHintText) "" else text?.toString().orEmpty()

internal fun AccessibilityNodeInfo.replaceText(value: String) =
    performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
        putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value)
    })

internal fun insertPhoneText(
    node: AccessibilityNodeInfo,
    value: String,
    clipboard: PhoneClipboard,
    checkEditor: () -> Unit,
) {
    require(value.isNotEmpty()) { "INVALID_TEXT" }
    val before = node.editorText()
    val left = minOf(node.textSelectionStart, node.textSelectionEnd)
    val right = maxOf(node.textSelectionStart, node.textSelectionEnd)
    // One dispatch per string. Verify only this editor, never traverse the tree per character.
    val expected = if (before.isEmpty()) value else {
        check(left >= 0 && right <= before.length) { "SELECTION_UNAVAILABLE" }
        before.replaceRange(left, right, value)
    }
    if (before.isEmpty()) {
        checkEditor()
        check(node.replaceText(value)) { "TEXT_UNCONFIRMED" }
    } else {
        clipboard.withTemporaryText(value, checkEditor) {
            check(node.performAction(AccessibilityNodeInfo.ACTION_PASTE)) { "TEXT_UNCONFIRMED" }
        }
    }
    check(node.refresh() && !node.isPassword && node.editorText() == expected) { "TEXT_UNCONFIRMED" }
}

private inline fun PhoneClipboard.withTemporaryText(value: String, checkEditor: () -> Unit, paste: () -> Unit) {
    stage(value)
    try {
        checkEditor()
        requireCurrent()
        paste()
    } finally {
        restore()
    }
}

internal class PhoneClipboard @JvmOverloads constructor(
    private val read: (ClipboardManager) -> ClipData? = { it.primaryClip },
    manager: () -> ClipboardManager,
) {
    private val board by lazy(manager)
    private var previous: ClipData? = null
    private var token: String? = null

    @Synchronized fun stage(text: String) {
        check(token == null) { "CLIPBOARD_BUSY" }
        val saved = read(board)
        check(saved != null || !board.hasPrimaryClip()) { "CLIPBOARD_UNAVAILABLE" }
        // Replacing a URI grant can revoke it. Do not overwrite a clip we cannot restore.
        if (saved != null) {
            check((0 until saved.itemCount).all {
                val item = saved.getItemAt(it)
                item.uri == null && item.intent == null
            }) { "CLIPBOARD_RESTORE_UNAVAILABLE" }
        }
        val label = UUID.randomUUID().toString()
        val clip = ClipData.newPlainText(label, text)
        clip.description.extras = PersistableBundle().apply {
            putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
        }
        previous = saved
        token = label
        try {
            board.setPrimaryClip(clip)
        } catch (error: Exception) {
            restore()
            throw error
        }
    }

    @Synchronized fun requireCurrent() {
        val description = board.primaryClipDescription ?: error("CLIPBOARD_UNAVAILABLE")
        check(token != null && description.label?.toString() == token) { "CLIPBOARD_CHANGED" }
    }

    @Synchronized fun restore() {
        try {
            if (token == null || board.primaryClipDescription?.label?.toString() != token) return
            val saved = previous
            if (saved == null) board.clearPrimaryClip() else board.setPrimaryClip(saved)
        } finally {
            previous = null
            token = null
        }
    }
}
