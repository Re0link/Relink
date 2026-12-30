import 'app_language.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'chat_display.dart';
import 'controls.dart';
import 'message_frame.dart';
import 'message_menu.dart';
import 'reply_failure.dart';
import 'role_catalog.dart';

class ToolRetryBubble extends StatelessWidget {
  const ToolRetryBubble({
    super.key,
    required this.display,
    required this.role,
    required this.companion,
  });

  final ChatDisplay display;
  final ChatRole role;
  final bool companion;

  @override
  Widget build(BuildContext context) {
    final style = messageTextStyle(
      context,
      display,
      user: false,
      companion: companion,
    );
    final tint = (style.color ?? context.foreground).withValues(alpha: .72);
    return MessageFrame(
      display: display,
      user: false,
      role: role,
      companion: companion,
      showHeading: false,
      body: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 1.6, color: tint),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              uiLabel(context, '正在尝试不使用工具回复…'),
              style: style.copyWith(
                color: tint,
                fontSize: style.fontSize! * .9,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showToolsDisabled(BuildContext context, String model) =>
    showRelinkDialog<void>(
      context: context,
      builder: (dialog) => RelinkDialog(
        title: '已切换为纯对话',
        detail: '「$model」可能不支持工具调用，已为该模型关闭所有工具。\n\n你可以在工具箱里重新开启，或切换到支持工具调用的模型。',
        actions: [RelinkDialogAction('知道了', () => Navigator.pop(dialog))],
      ),
    );

class ReplyFailureBubble extends StatelessWidget {
  const ReplyFailureBubble({
    super.key,
    required this.failure,
    required this.display,
    required this.role,
    required this.companion,
    this.details,
    this.onDelete,
    this.onRetry,
    this.onSignIn,
    this.resend = false,
    this.showToolbar = true,
  });

  final ReplyFailure failure;
  final ChatDisplay display;
  final ChatRole role;
  final bool companion, resend, showToolbar;
  final String Function()? details;
  final VoidCallback? onDelete, onRetry;
  final Future<bool?> Function(BuildContext, bool)? onSignIn;

  @override
  Widget build(BuildContext context) {
    final appearance = display.copyWith(names: false, showAvatars: false);
    final style = messageTextStyle(
      context,
      appearance,
      user: false,
      companion: companion,
    );
    final tint = (style.color ?? context.foreground).withValues(alpha: .72);
    Future<void> showDetails() async {
      if (onSignIn case final login?) {
        final retry = await login(context, onRetry != null);
        if (context.mounted && retry == true) onRetry?.call();
        return;
      }
      final action = await showRelinkDialog<_FailureAction>(
        context: context,
        builder: (_) => _FailureDialog(
          title: resend
              ? '发送失败'
              : failure.summary.startsWith('回复中断')
              ? '回复中断'
              : '回复失败',
          message: failure.reason,
          details: details?.call() ?? '错误类型 · ${failure.name}',
          canDelete: onDelete != null,
          retryLabel: onRetry == null
              ? null
              : resend
              ? '重新发送'
              : '重新生成',
        ),
      );
      if (!context.mounted) return;
      if (action == _FailureAction.retry) onRetry?.call();
      if (action == _FailureAction.delete) onDelete?.call();
    }

    final menu = onDelete == null
        ? null
        : ReplyMenu.failure(failure.summary, onDelete!);
    final frame = MessageFrame(
      menu: menu == null
          ? null
          : MessageMenu(() => '', reply: menu, retry: resend ? null : onRetry),
      actions: menu != null && !companion && display.replyToolbar && showToolbar
          ? MessageReplyActions(reply: menu, retry: onRetry)
          : null,
      display: appearance,
      user: false,
      role: role,
      companion: companion,
      showHeading: false,
      onTap: companion ? null : showDetails,
      body: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: tint),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              uiLabel(
                context,
                onSignIn == null ? failure.summary : '点击登录云端 DeepSeek',
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(
                color: tint,
                fontSize: style.fontSize! * .9,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Icon(Icons.chevron_right_rounded, size: 17, color: tint),
        ],
      ),
    );
    return companion
        ? GestureDetector(onTap: showDetails, child: frame)
        : frame;
  }
}

enum _FailureAction { retry, delete }

final _actionNotices = Expando<OverlayEntry>();

void showChatError(BuildContext context, String message) {
  final overlay = Overlay.of(context, rootOverlay: true);
  void remove() {
    final previous = _actionNotices[overlay];
    if (previous == null) return;
    _actionNotices[overlay] = null;
    previous.remove();
    previous.dispose();
  }

  remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _ActionNotice(message, () {
      if (identical(_actionNotices[overlay], entry)) remove();
    }),
  );
  _actionNotices[overlay] = entry;
  overlay.insert(entry);
}

class _ActionNotice extends StatefulWidget {
  const _ActionNotice(this.message, this.close);
  final String message;
  final VoidCallback close;

  @override
  State<_ActionNotice> createState() => _ActionNoticeState();
}

class _ActionNoticeState extends State<_ActionNotice> {
  late final Timer _expiry;

  @override
  void initState() {
    super.initState();
    _expiry = Timer(const Duration(milliseconds: 2600), widget.close);
  }

  @override
  void dispose() {
    _expiry.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Semantics(
          liveRegion: true,
          child: Material(
            color: context.panel,
            elevation: 6,
            shadowColor: Colors.black26,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Text(
                widget.message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: context.foreground),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _FailureDialog extends StatefulWidget {
  const _FailureDialog({
    required this.title,
    required this.message,
    required this.details,
    required this.canDelete,
    this.retryLabel,
  });

  final String title, message;
  final String details;
  final String? retryLabel;
  final bool canDelete;

  @override
  State<_FailureDialog> createState() => _FailureDialogState();
}

class _FailureDialogState extends State<_FailureDialog> {
  bool expanded = false;
  String copyLabel = '复制详情';

  @override
  Widget build(BuildContext context) {
    final muted = context.secondaryText;
    final soft = context.dark
        ? RelinkDarkColors.control
        : const Color(0xfff2f4f7);
    return RelinkDialog(
      title: widget.title,
      detail: widget.message,
      content: Material(
        color: soft,
        borderRadius: BorderRadius.circular(15),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => expanded = !expanded),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        uiLabel(context, '错误详情'),
                        style: TextStyle(
                          color: context.foreground,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: muted,
                      size: 19,
                    ),
                  ],
                ),
              ),
            ),
            if (expanded) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: SelectableText(
                  widget.details,
                  style: TextStyle(fontSize: 13, height: 1.5, color: muted),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.content_copy_rounded, size: 15),
                  onPressed: () async {
                    try {
                      await Clipboard.setData(
                        ClipboardData(text: widget.details),
                      );
                      if (mounted) setState(() => copyLabel = '已复制');
                    } on PlatformException {
                      if (mounted) setState(() => copyLabel = '复制失败，请重试');
                    }
                  },
                  label: Text(uiLabel(context, copyLabel)),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        RelinkDialogAction(
          widget.retryLabel == null && !widget.canDelete ? '知道了' : '关闭',
          () => Navigator.pop(context),
        ),
        if (widget.canDelete)
          RelinkDialogAction(
            '删除提示',
            () => Navigator.pop(context, _FailureAction.delete),
            destructive: true,
          ),
        if (widget.retryLabel case final label?)
          RelinkDialogAction(
            label,
            () => Navigator.pop(context, _FailureAction.retry),
          ),
      ],
    );
  }
}
