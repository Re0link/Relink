import 'app_language.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';

Future<T?> showRelinkDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useSafeArea = true,
  bool? requestFocus,
}) => showDialog<T>(
  context: context,
  barrierColor: const Color(0x66000000),
  requestFocus: requestFocus,
  builder: builder,
  useSafeArea: useSafeArea,
);

Future<bool> confirmRelink(
  BuildContext context, {
  required String title,
  required String action,
  String? detail,
  int? detailMaxLines,
  String cancel = '取消',
  bool destructive = false,
  bool? requestFocus,
}) async =>
    await showRelinkDialog<bool>(
      context: context,
      requestFocus: requestFocus,
      builder: (dialog) => RelinkDialog(
        title: title,
        detail: detail,
        detailMaxLines: detailMaxLines,
        actions: [
          RelinkDialogAction(cancel, () => Navigator.pop(dialog, false)),
          RelinkDialogAction(
            action,
            () => Navigator.pop(dialog, true),
            destructive: destructive,
          ),
        ],
      ),
    ) ==
    true;

class RelinkDialogAction {
  const RelinkDialogAction(
    this.label,
    this.onPressed, {
    this.destructive = false,
    this.requiredInput,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;
  final TextEditingController? requiredInput;

  Widget _button(BuildContext context, {required bool primary}) {
    final danger = context.dark
        ? const Color(0xffff696e)
        : const Color(0xffcf333c);
    Widget buildButton(bool enabled) => TextButton(
      onPressed: enabled ? onPressed : null,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        foregroundColor: destructive ? danger : accent,
        shape: const RoundedRectangleBorder(),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 16,
          letterSpacing: 0,
          fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      child: Text(uiLabel(context, label), textAlign: TextAlign.center),
    );
    final input = requiredInput;
    final enabled = buildButton(true);
    if (input == null) return enabled;
    final disabled = buildButton(false);
    return ValueListenableBuilder(
      valueListenable: input,
      builder: (_, value, _) => value.text.trim().isEmpty ? disabled : enabled,
    );
  }
}

class RelinkDialog extends StatelessWidget {
  const RelinkDialog({
    super.key,
    required this.title,
    this.detail,
    this.detailMaxLines,
    this.content,
    this.anchored = false,
    required this.actions,
  });

  final String title;
  final String? detail;
  final int? detailMaxLines;
  final Widget? content;
  final bool anchored;
  final List<RelinkDialogAction> actions;

  @override
  Widget build(BuildContext context) {
    final bodyStyle = TextStyle(
      fontSize: 14.5,
      height: 1.5,
      color: context.secondaryText,
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            uiLabel(context, title),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: context.foreground,
            ),
          ),
        ),
        if (detail case final message?) ...[
          const SizedBox(height: 8),
          Text(
            uiLabel(context, message),
            maxLines: detailMaxLines,
            overflow: detailMaxLines == null ? null : TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: bodyStyle,
          ),
        ],
        if (content case final child?) ...[
          const SizedBox(height: 14),
          DefaultTextStyle.merge(style: bodyStyle, child: child),
        ],
      ],
    );
    final panel = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 23, 22, 21),
            // 键盘逐帧改变可用高度时，锚定弹窗只移动视口，复用标题和输入区。
            child: anchored ? RepaintBoundary(child: body) : body,
          ),
        ),
        Divider(height: 1, thickness: 0, color: context.outline),
        Row(
          children: [
            for (final (i, action) in actions.indexed) ...[
              if (i > 0)
                SizedBox(
                  height: 24,
                  child: VerticalDivider(
                    width: 1,
                    thickness: 0,
                    color: context.outline,
                  ),
                ),
              Expanded(
                child: action._button(
                  context,
                  primary: i == actions.length - 1,
                ),
              ),
            ],
          ],
        ),
      ],
    );
    return RelinkDialogFrame(anchored: anchored, child: panel);
  }
}

class RelinkDialogFrame extends StatelessWidget {
  const RelinkDialogFrame({
    super.key,
    required this.child,
    this.anchored = false,
  });
  final bool anchored;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
    );
    const constraints = BoxConstraints(maxWidth: 328);
    if (anchored) {
      return ConstrainedBox(
        constraints: constraints,
        child: Material(
          type: MaterialType.card,
          color: context.drawer,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    }
    return Dialog(
      backgroundColor: context.drawer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      alignment: Alignment.center,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      constraints: constraints,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
