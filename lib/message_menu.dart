import 'app_language.dart';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'token_stats.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'font_library.dart' show MessageFonts;
import 'chat_state.dart' show ReplyAction;
import 'dsh_remote.dart' show DshRemoteError;

Future<MessageMenuAction?> showMessageMenu(
  BuildContext context,
  Rect bounds,
  List<MessageMenuAction> actions,
) async {
  final navigator = Navigator.of(context);
  final route = _MessageMenuRoute(
    bounds,
    MediaQuery.disableAnimationsOf(context),
    dark: Theme.of(context).brightness == Brightness.dark,
    dismissLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    actions: actions,
  );
  final action = await navigator.push(route);
  await route.completed;
  return context.mounted ? action : null;
}

typedef ReadMenuAction = ({bool active, VoidCallback run});
typedef ReadMenuBuilder = ReadMenuAction? Function(BuildContext, String);

class MessageMenu {
  const MessageMenu(
    this.readText, {
    this.quote,
    this.readAloud,
    this.copyImage,
    this.retry,
    this.edit,
    this.reply,
    this.editable = true,
  });
  final String Function() readText;
  final ValueChanged<String>? quote;
  final ReadMenuBuilder? readAloud;
  final VoidCallback? copyImage;
  final VoidCallback? retry, edit;
  final ReplyMenu? reply;
  final bool editable;

  Widget wrap(Widget child) => messageMenuTarget(child: child, onOpen: _open);

  Future<void> _open(BuildContext context, Rect anchor, Offset press) async {
    final text = readText();
    final hasText = copyImage == null && text.trim().isNotEmpty;
    final area = hasText ? _selectionAt(context, press) : null;
    final reading = hasText ? readAloud?.call(context, text) : null;
    final actions = [
      if (copyImage != null) MessageMenuAction.copyImage,
      if (hasText) MessageMenuAction.copy,
      if ((hasText || copyImage != null) && quote != null)
        MessageMenuAction.quote,
      if (area != null) MessageMenuAction.select,
      if (reading != null)
        reading.active ? MessageMenuAction.stopReading : MessageMenuAction.read,
      if (edit != null) MessageMenuAction.edit,
      if (retry != null) MessageMenuAction.retry,
      if (reply != null) ...[
        if (hasText || copyImage != null) MessageMenuAction.branch,
        if (editable && hasText) MessageMenuAction.edit,
        if (reply!.readUsage != null) MessageMenuAction.usage,
        MessageMenuAction.delete,
      ],
    ];
    if (actions.isEmpty) return;
    final action = await showMessageMenu(context, anchor, actions);
    if (!context.mounted) return;
    switch (action) {
      case MessageMenuAction.copyImage:
        copyImage?.call();
      case MessageMenuAction.copy:
        await Clipboard.setData(ClipboardData(text: text));
        if (context.mounted) designNotice(context, '已复制文字');
      case MessageMenuAction.quote:
        quote?.call(text);
      case MessageMenuAction.edit:
        if (reply != null) {
          await reply!.run(context, ReplyAction.edit, text);
        } else {
          edit?.call();
        }
      case MessageMenuAction.branch:
        await reply?.run(context, ReplyAction.branch, text);
      case MessageMenuAction.usage:
        await reply?.showUsage(context);
      case MessageMenuAction.delete:
        await reply?.run(context, ReplyAction.delete, text);
      case MessageMenuAction.read || MessageMenuAction.stopReading:
        reading?.run();
      case MessageMenuAction.retry:
        retry?.call();
      case MessageMenuAction.select:
        if (area == null || !area.mounted) return;
        area.widget.focusNode?.requestFocus();
        area.selectableRegion.selectAll(SelectionChangedCause.toolbar);
      default:
        break;
    }
  }
}

// Look up only the pressed bubble, once per menu. Markdown can have several
// mounted regions, so prefer the one under the finger, including its padding.
SelectionAreaState? _selectionAt(BuildContext bubble, Offset press) {
  SelectionAreaState? closest;
  double distance = double.infinity;
  void visit(Element element) {
    if (distance == 0) return;
    if (element is StatefulElement && element.state is SelectionAreaState) {
      final box = element.findRenderObject();
      if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
      final point = box.globalToLocal(press);
      final dy = point.dy - point.dy.clamp(0, box.size.height);
      final dx = point.dx - point.dx.clamp(0, box.size.width);
      final gap = dx * dx + dy * dy;
      if (gap < distance) {
        distance = gap;
        closest = element.state as SelectionAreaState;
      }
      return;
    }
    element.visitChildren(visit);
  }

  bubble.visitChildElements(visit);
  return closest;
}

Widget messageMenuTarget({
  required Widget child,
  required void Function(BuildContext, Rect, Offset) onOpen,
}) => Builder(
  builder: (context) {
    void open(Offset point) {
      final box = context.findRenderObject()! as RenderBox;
      final overlay =
          Navigator.of(context).overlay!.context.findRenderObject()!
              as RenderBox;
      final bounds =
          box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
      final anchor = bounds.height > 180
          ? Rect.fromCenter(
              center: overlay.globalToLocal(point),
              width: 2,
              height: 32,
            )
          : bounds;
      onOpen(context, anchor, point);
    }

    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                duration: const Duration(milliseconds: 300),
              ),
              (recognizer) =>
                  recognizer.onLongPressStart = (details) =>
                      open(details.globalPosition),
            ),
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              TapGestureRecognizer.new,
              (recognizer) =>
                  recognizer.onSecondaryTapUp = (details) =>
                      open(details.globalPosition),
            ),
      },
      child: child,
    );
  },
);

enum MessageMenuAction {
  transcribe(
    '转文字',
    '<rect x="3.5" y="4.5" width="17" height="15" rx="3.2"/><path d="M7.5 10h6M10.5 8.2V10c0 2.5-1.4 4.4-3.2 5.4M9.2 12.2c.9 1.2 2.2 2.2 3.8 2.8M15.6 15.2l1.6-4.6 1.6 4.6M16 13.8h2.4"/>',
  ),
  hide(
    '取消转文字',
    '<path d="M4 4l16 16M9.5 4.5h7.8A3.2 3.2 0 0 1 20.5 7.7v7.8M15.8 19.5H6.7a3.2 3.2 0 0 1-3.2-3.2V7.2M8 10h2m-1 2.4c-.5 1.1-1.3 2-2.2 2.6"/>',
  ),
  earpiece(
    '听筒播放',
    '<path d="M6.5 9a5.8 5.8 0 1 1 11.6 0c0 5-5.2 5.2-5.2 8.8a3 3 0 1 1-6 0M14.4 9a2.2 2.2 0 0 0-4.4 0v.8a1.9 1.9 0 1 1 0 3.8"/>',
  ),
  speaker(
    '扬声器播放',
    '<path d="M4.5 9.8h3.6l4.6-3.8v12l-4.6-3.8H4.5zM16.2 9.2a4.2 4.2 0 0 1 0 5.6M18.8 6.8a7.4 7.4 0 0 1 0 10.4"/>',
  ),
  copyImage(
    '复制图片',
    '<rect x="4" y="4" width="16" height="16" rx="3"/><circle cx="9" cy="9" r="1.5"/><path d="m5 17 4-4 3 3 4-5 4 4"/>',
  ),
  copy(
    '复制文字',
    '<rect x="8.5" y="8.5" width="11" height="11" rx="2.4"/><path d="M15.5 8.5V6.6a2.1 2.1 0 0 0-2.1-2.1H6.6a2.1 2.1 0 0 0-2.1 2.1v6.8a2.1 2.1 0 0 0 2.1 2.1h1.9"/>',
  ),
  quote(
    '引用',
    '<path d="M8 19.2l-3.6 2 .7-4A8 8 0 0 1 3 11.8C3 7.2 7 3.5 12 3.5s9 3.7 9 8.3-4 8.2-9 8.2a10 10 0 0 1-4-.8Z"/><path d="M7.5 12.9c0-2.3 1-3.8 3.1-4.5l.5 1.3c-1.2.5-1.8 1.1-1.9 2h1.6v3.1H7.5Zm5.4 0c0-2.3 1-3.8 3.1-4.5l.5 1.3c-1.2.5-1.8 1.1-1.9 2h1.6v3.1h-3.3Z" fill="currentColor" stroke="none"/>',
  ),
  usage(
    '用量',
    '<rect x="3" y="3" width="18" height="18" rx="5"/><path d="M8 16v-4m4 4V8m4 8v-6"/>',
  ),
  branch(
    '创建分支',
    '<path d="M3 12h6l6-7h6m-4-3 4 3-4 3m-6 6 5 5h5m-4-3 4 3-4 3"/>',
  ),
  edit('编辑', '<path d="m14 6 4 4M4 20l5-1L20 8a2.8 2.8 0 0 0-4-4L5 15Z"/>'),
  select(
    '选择文字',
    '<path d="M8 4H5a1 1 0 0 0-1 1v3m12-4h3a1 1 0 0 1 1 1v3M4 16v3a1 1 0 0 0 1 1h3m12-4v3a1 1 0 0 1-1 1h-3M8 9h8m-4 0v7m-2 0h4"/>',
  ),
  synthesize('重新配音', '<path d="M4 10v4m4-7v10m4-14v18m4-14v10m4-7v4"/>'),
  read(
    '朗读',
    '<path d="M4 9h4l5-4v14l-5-4H4zM16 9a4 4 0 0 1 0 6M19 6a8 8 0 0 1 0 12"/>',
  ),
  stopReading('停止朗读', '<rect x="5" y="5" width="14" height="14" rx="3"/>'),
  retry('重新生成', '<path d="M19.2 11a7.4 7.4 0 1 1-1.9-4.9M19.5 4.6v3.8h-3.8"/>'),
  replay('重新播放', '<polygon points="8.5 6.8 18.2 12 8.5 17.2 8.5 6.8"/>'),
  delete(
    '删除',
    '<path d="M4.8 7.2h14.4M9.4 7.2V5.3c0-.7.6-1.3 1.3-1.3h2.6c.7 0 1.3.6 1.3 1.3v1.9M6.8 7.2l.9 11.4c.1 1 .9 1.7 1.9 1.7h4.8c1 0 1.8-.7 1.9-1.7l.9-11.4"/>',
  );

  const MessageMenuAction(this.label, this.icon);
  final String label, icon;
}

class _MessageMenuRoute extends PopupRoute<MessageMenuAction> {
  _MessageMenuRoute(
    this.anchor,
    this.reduced, {
    required this.dark,
    required this.dismissLabel,
    required this.actions,
  }) : super(requestFocus: false);
  final Rect anchor;
  final bool reduced, dark;
  final String dismissLabel;
  final List<MessageMenuAction> actions;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => dismissLabel;
  @override
  Duration get transitionDuration =>
      reduced ? Duration.zero : const Duration(milliseconds: 170);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => LayoutBuilder(
    builder: (context, viewport) {
      final columns = actions.length <= 4
          ? actions.length
          : (actions.length / 2).ceil();
      final rows = (actions.length / columns).ceil();
      final menuHeight = rows * 60.0 + 14;
      final width = math.min(72.0 * columns + 12, viewport.maxWidth - 24);
      final left = (anchor.center.dx - width / 2).clamp(
        12.0,
        viewport.maxWidth - width - 12,
      );
      final safe = MediaQuery.paddingOf(context);
      final minY = safe.top + 8;
      final maxY = math.max(
        minY,
        viewport.maxHeight -
            math.max(safe.bottom, MediaQuery.viewInsetsOf(context).bottom) -
            menuHeight -
            8,
      );
      final below =
          anchor.top - menuHeight - 12 < minY && anchor.bottom + 12 <= maxY;
      final top = (below ? anchor.bottom + 12 : anchor.top - menuHeight - 12)
          .clamp(minY, maxY);
      final arrow = (anchor.center.dx - left).clamp(22.0, width - 22);
      final background = dark
          ? const Color(0xf52c2c31)
          : const Color(0xf2222226);
      final foreground = dark
          ? const Color(0xfff2f2f6)
          : const Color(0xfff4f4f7);
      final motion = animation.drive(
        CurveTween(curve: const Cubic(.2, 0, 0, 1)),
      );
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top - (below ? _MenuOutline.tip : 0),
            width: width,
            child: FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween(begin: .92, end: 1.0).animate(motion),
                alignment: below ? Alignment.topCenter : Alignment.bottomCenter,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: dark
                            ? const Color(0x8c000000)
                            : const Color(0x3d000000),
                        blurRadius: dark ? 40 : 36,
                        offset: Offset(0, dark ? 16 : 14),
                      ),
                    ],
                  ),
                  child: ClipPath(
                    clipper: _MenuOutline(arrow, below),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                      child: Material(
                        key: const ValueKey('chat-message-menu'),
                        color: background,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            6,
                            10 + (below ? _MenuOutline.tip : 0),
                            6,
                            10 + (below ? 0 : _MenuOutline.tip),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              for (var row = 0; row < rows; row++)
                                Row(
                                  children: [
                                    for (final action
                                        in actions
                                            .skip(row * columns)
                                            .take(columns))
                                      Expanded(
                                        child: _item(
                                          context,
                                          action,
                                          foreground,
                                        ),
                                      ),
                                    if (row == rows - 1)
                                      for (
                                        var gap = actions.length % columns;
                                        gap > 0 && gap < columns;
                                        gap++
                                      )
                                        const Spacer(),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _item(
    BuildContext context,
    MessageMenuAction action,
    Color foreground,
  ) {
    final tint = action == MessageMenuAction.delete
        ? const Color(0xffff7a7e)
        : foreground;
    return InkWell(
      onTap: () => Navigator.pop(context, action),
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: 54,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 6,
          children: [
            SvgPicture.string(
              '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${action.icon}</svg>',
              width: 21,
              height: 21,
              colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                uiLabel(context, action.label),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.15,
                  color: tint.withValues(alpha: .92),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// The blur and tint share a single outline. A separate arrow would leave a
// second antialiased edge where the two translucent surfaces meet.
class _MenuOutline extends CustomClipper<Path> {
  const _MenuOutline(this.x, this.above);
  final double x;
  final bool above;
  static const tip = 7.0;

  @override
  Path getClip(Size size) {
    final top = above ? tip : 0.0;
    final bottom = size.height - (above ? 0.0 : tip);
    final w = size.width;
    const r = 14.0;
    const corner = Radius.circular(r);
    final path = Path()..moveTo(r, top);
    if (above) {
      path
        ..lineTo(x - 8, top)
        ..lineTo(x - 1.4, 1)
        ..quadraticBezierTo(x, -.25, x + 1.4, 1)
        ..lineTo(x + 8, top);
    }
    path
      ..lineTo(w - r, top)
      ..arcToPoint(Offset(w, top + r), radius: corner)
      ..lineTo(w, bottom - r)
      ..arcToPoint(Offset(w - r, bottom), radius: corner);
    if (!above) {
      path
        ..lineTo(x + 8, bottom)
        ..lineTo(x + 1.4, size.height - 1)
        ..quadraticBezierTo(x, size.height + .25, x - 1.4, size.height - 1)
        ..lineTo(x - 8, bottom);
    }
    return path
      ..lineTo(r, bottom)
      ..arcToPoint(Offset(0, bottom - r), radius: corner)
      ..lineTo(0, top + r)
      ..arcToPoint(Offset(r, top), radius: corner)
      ..close();
  }

  @override
  bool shouldReclip(_MenuOutline oldClipper) =>
      x != oldClipper.x || above != oldClipper.above;
}

Future<bool> confirmHistoryRetry(BuildContext context) => confirmRelink(
  context,
  title: '从这里重新生成？',
  detail: '这条回复和之后的所有消息都会被移除。',
  action: '重新生成',
);

class ReplyMenu {
  const ReplyMenu(this.apply, {this.readUsage, this.deleteDetail});
  factory ReplyMenu.failure(String detail, VoidCallback dismiss) =>
      ReplyMenu((action, _, _) async {
        if (action == ReplyAction.delete) dismiss();
      }, deleteDetail: detail);
  final String? deleteDetail;
  final Map<String, Object?>? Function()? readUsage;
  Future<void> showUsage(BuildContext context) =>
      showTurnUsage(context, readUsage?.call());

  final Future<void> Function(ReplyAction, String, String?) apply;

  Future<void> run(
    BuildContext context,
    ReplyAction action,
    String text,
  ) async {
    if (action == ReplyAction.edit) {
      final family = MessageFonts.of(context, user: false);
      await Navigator.of(context).push(
        bottomSlideRoute<void>(
          context,
          (_) =>
              _EditReply(text, family, (draft) => apply(action, text, draft)),
        ),
      );
      return;
    }
    if (action == ReplyAction.delete) {
      final confirmed = await confirmRelink(
        context,
        title: '删除这条消息？',
        detail: deleteDetail ?? (text.trim().isEmpty ? '已停止' : text.trim()),
        detailMaxLines: 2,
        action: '删除',
        destructive: true,
      );
      if (!confirmed || !context.mounted) return;
    }
    try {
      await apply(action, text, null);
    } catch (e) {
      if (context.mounted)
        designNotice(context, e is DshRemoteError ? e.message : '消息操作失败，请重试');
    }
  }
}

class _EditReply extends StatefulWidget {
  const _EditReply(this.text, this.family, this.save);
  final String text;
  final String? family;
  final Future<void> Function(String) save;

  @override
  State<_EditReply> createState() => _EditReplyState();
}

class _EditReplyState extends State<_EditReply> {
  // A single scrollable editor owns the draft and selection. Typing never
  // rebuilds the page or measures a hidden copy of the whole reply.
  late final original = widget.text.trim();
  late final controller = TextEditingController.fromValue(
    TextEditingValue(
      text: original,
      selection: const TextSelection.collapsed(offset: 0),
    ),
  );
  final scroll = ScrollController();
  final focus = FocusNode();
  bool saving = false;

  @override
  void dispose() {
    scroll.dispose();
    focus.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> cancel() async {
    if (saving || ModalRoute.isCurrentOf(context) != true) return;
    if (controller.text != original) {
      final discard = await confirmRelink(
        context,
        title: '放弃未保存的修改？',
        action: '放弃修改',
        cancel: '继续编辑',
        destructive: true,
      );
      if (!mounted || !discard) return;
    }
    Navigator.pop(context);
  }

  Future<void> save() async {
    if (saving) return;
    final text = controller.text.trim();
    if (text.isEmpty) {
      designNotice(context, '消息不能为空');
      return;
    }
    if (text == original) {
      Navigator.pop(context);
      return;
    }
    setState(() => saving = true);
    try {
      await widget.save(text);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      focus.requestFocus();
      designNotice(context, e is DshRemoteError ? e.message : '未能保存，请重试');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) cancel();
    },
    child: Scaffold(
      backgroundColor: context.background,
      body: SafeArea(
        child: Column(
          children: [
            DesignHeader(
              height: 56,
              title: Semantics(
                header: true,
                child: Text(uiLabel(context, '编辑消息')),
              ),
              leading: TextButton(
                onPressed: saving ? null : cancel,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(48, 48),
                  foregroundColor: context.secondaryText,
                  textStyle: const TextStyle(fontSize: 16),
                ),
                child: Text(uiLabel(context, '取消')),
              ),
              trailing: HeaderSaveButton(
                saving ? '保存中…' : '保存',
                saving ? null : save,
              ),
            ),
            Divider(height: 1, thickness: 0, color: context.outline),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Scrollbar(
                    controller: scroll,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                      child: TextField(
                        controller: controller,
                        scrollController: scroll,
                        focusNode: focus,
                        autofocus: true,
                        readOnly: saving,
                        expands: true,
                        minLines: null,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textAlignVertical: TextAlignVertical.top,
                        style: TextStyle(
                          fontFamily: widget.family,
                          fontSize: 17,
                          height: 1.6,
                          color: context.foreground,
                        ),
                        decoration: InputDecoration.collapsed(
                          hintText: uiLabel(context, '输入消息'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
