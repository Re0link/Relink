import 'app_language.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'relink_dialog.dart';
import 'companion_icons.dart';
import 'controls.dart';

const companionEase = Cubic(.22, 1, .36, 1);
const companionPlatform = MethodChannel('app.rp.preview/platform');

enum TouchCue {
  tap(1),
  segment(26),
  threshold(23),
  complete(13),
  enable(21),
  disable(22),
  success(16),
  error(17);

  const TouchCue(this.id);
  final int id;
  Future<void> play() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        await companionPlatform.invokeMethod<void>('companionHaptic', id);
      } else {
        await HapticFeedback.selectionClick();
      }
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}

class CompanionColors {
  CompanionColors(BuildContext context) : dark = context.dark;
  final bool dark;
  Color get bg => Color(dark ? 0xff050505 : 0xfffcfcfc);
  Color get elevated => Color(dark ? 0xff1b1c1f : 0xffffffff);
  Color get chatControl => dark ? const Color(0xff353638) : elevated;
  Color get surface => Color(dark ? 0xff222327 : 0xfff1f2f4);
  Color get pressed => Color(dark ? 0xff2c2d33 : 0xffe7e9ec);
  Color get fg => Color(dark ? 0xfff5f5f7 : 0xff111112);
  Color get muted => Color(dark ? 0x94f2f7ff : 0x8f000409);
  Color get subtle => Color(dark ? 0x61f1f6ff : 0x5c000711);
  Color get line => Color(dark ? 0x1fffffff : 0x1b111112);
  Color get soft => Color(dark ? 0x12ffffff : 0x11111112);
  List<BoxShadow> get pill => dark
      ? const [
          BoxShadow(
            color: Color(0x26000000),
            offset: Offset(0, 2),
            blurRadius: 6,
          ),
        ]
      : const [
          BoxShadow(
            color: Color(0x06091120),
            offset: Offset(0, 2),
            blurRadius: 6,
          ),
        ];
  List<BoxShadow> get menuShadow => dark
      ? const [
          BoxShadow(
            color: Color(0x85000000),
            offset: Offset(0, 6),
            blurRadius: 22,
          ),
          BoxShadow(color: Color(0x14ffffff), spreadRadius: .6),
        ]
      : const [
          BoxShadow(
            color: Color(0x18101624),
            offset: Offset(0, 4),
            blurRadius: 18,
          ),
          BoxShadow(
            color: Color(0x0b101624),
            offset: Offset(0, 1),
            blurRadius: 4,
          ),
        ];
  BoxDecoration ring({bool raised = false}) => !raised
      ? controlSurface(dark)
      : BoxDecoration(
          color: elevated,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: line),
          boxShadow: menuShadow,
        );
}

Widget companionIcon(String name, double size, Color color) {
  if (name == 'inboxPin') {
    return Transform.rotate(
      angle: math.pi / 4,
      child: Icon(Icons.push_pin_rounded, size: size, color: color),
    );
  }
  if (name == 'hideChat') {
    return Icon(Icons.visibility_off_outlined, size: size, color: color);
  }
  return SvgPicture.string(
    companionIcons[name]!,
    width: size,
    height: size,
    excludeFromSemantics: true,
    theme: SvgTheme(currentColor: color),
  );
}

class CompanionTextAction extends StatelessWidget {
  const CompanionTextAction(
    this.text, {
    super.key,
    this.icon,
    this.label,
    this.color,
    required this.tap,
  });
  final String text;
  final String? icon, label;
  final Color? color;
  final VoidCallback? tap;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? CompanionColors(context).muted;
    final content = Container(
      height: 40,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (icon case final name?) companionIcon(name, 14, ink),
          Text(
            uiLabel(context, text),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: ink,
            ),
          ),
        ],
      ),
    );
    if (tap == null) return Opacity(opacity: .45, child: content);
    return CompanionPress(
      tap: tap!,
      label: uiOptional(context, label),
      child: content,
    );
  }
}

class CompanionPress extends StatefulWidget {
  const CompanionPress({
    super.key,
    required this.child,
    required this.tap,
    this.label,
    this.scale = .92,
    this.longPress,
    this.cue = TouchCue.tap,
    this.duration = 140,
    this.fill,
    this.radius = 99,
  });
  final Widget child;
  final VoidCallback tap;
  final VoidCallback? longPress;
  final String? label;
  final double scale, radius;
  final TouchCue? cue;
  final int duration;
  final Color? fill;
  @override
  State<CompanionPress> createState() => _CompanionPressState();
}

class _CompanionPressState extends State<CompanionPress> {
  bool pressed = false;
  void press(bool value) {
    if (pressed == value) return;
    if (value) widget.cue?.play();
    setState(() => pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final duration = Duration(
      milliseconds: context.reducedMotion ? 0 : widget.duration,
    );
    return Semantics(
      container: true,
      button: true,
      label: uiOptional(context, widget.label),
      excludeSemantics: false,
      explicitChildNodes: widget.label != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => press(true),
        onTapCancel: () => press(false),
        onTapUp: (_) => press(false),
        onTap: widget.tap,
        onLongPress: widget.longPress,
        child: AnimatedScale(
          scale: pressed ? widget.scale : 1,
          curve: const Cubic(.34, 1.56, .64, 1),
          duration: duration,
          child: widget.fill == null
              ? widget.child
              : AnimatedContainer(
                  duration: duration,
                  decoration: BoxDecoration(
                    color: pressed ? widget.fill : widget.fill!.withAlpha(0),
                    borderRadius: BorderRadius.circular(widget.radius),
                  ),
                  child: widget.child,
                ),
        ),
      ),
    );
  }
}

Widget companionButton(
  BuildContext context,
  String icon,
  String label,
  VoidCallback tap, {
  bool circle = true,
  double size = 24,
  VoidCallback? longPress,
}) {
  final c = CompanionColors(context);
  final glyph = Center(child: companionIcon(icon, size, c.fg));
  return CompanionPress(
    tap: tap,
    label: uiLabel(context, label),
    scale: circle ? .92 : .9,
    duration: circle ? 140 : 130,
    longPress: longPress,
    fill: circle ? null : c.surface,
    child: Container(
      width: circle ? 48 : 44,
      height: circle ? 48 : 42,
      decoration: circle ? c.ring() : null,
      child: glyph,
    ),
  );
}

Widget companionPair(BuildContext context, Widget first, Widget second) =>
    Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: CompanionColors(context).ring(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [first, second],
      ),
    );

final portraitLabels = <double, String>{
  44: '小',
  56: '中',
  68: '大',
  80: '超大型',
  0: '已隐藏',
};
Future<T?> companionSheet<T>(
  BuildContext context,
  String? title,
  Widget content,
) {
  final c = CompanionColors(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: c.elevated,
    barrierColor: const Color(0x4d000000),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(38)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 26),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 6,
                decoration: BoxDecoration(
                  color: c.subtle,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              if (title != null) ...[
                const SizedBox(height: 26),
                Text(
                  uiLabel(context, title),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
                const SizedBox(height: 18),
              ] else
                const SizedBox(height: 6),
              content,
            ],
          ),
        ),
      ),
    ),
  );
}

Future<T?> companionMenu<T>(
  BuildContext context,
  List<(T, String, String)> items, {
  bool center = false,
  bool pencil = false,
  Set<T>? customLabels,
  Set<T>? checked,
  Set<T>? separateBefore,
  Rect? anchorRect,
}) {
  final rect =
      anchorRect ??
      () {
        final box = context.findRenderObject()! as RenderBox;
        return box.localToGlobal(Offset.zero) & box.size;
      }();
  final anchor = rect.bottomLeft;
  final screen = MediaQuery.sizeOf(context);
  final safe = MediaQuery.paddingOf(context);
  final c = CompanionColors(context);
  final width = (checked == null ? 180.0 : 232.0).clamp(0.0, screen.width - 16);
  final margin = pencil ? 16.0 : 8.0;
  final offset = width - rect.width;
  final left =
      anchor.dx -
      (pencil
          ? 74
          : center
          ? offset / 2
          : offset);
  final x = left.clamp(
    margin,
    (screen.width - width - margin).clamp(margin, double.infinity),
  );
  final bottom = screen.height - safe.bottom - 10;
  final height = (items.length * 44.0 + 14 + (separateBefore?.length ?? 0) * 8)
      .clamp(0.0, bottom - safe.top);
  final y =
      (anchor.dy + 8 + height > bottom ? rect.top - 8 - height : anchor.dy + 8)
          .clamp(safe.top, bottom - height);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: Duration(milliseconds: context.reducedMotion ? 0 : 210),
    pageBuilder: (ctx, a, _) => Stack(
      children: [
        Positioned(
          left: x,
          top: y.toDouble(),
          width: width,
          height: height.toDouble(),
          child: FadeTransition(
            opacity: a,
            child: ScaleTransition(
              scale: Tween(
                begin: .84,
                end: 1.0,
              ).animate(a.drive(CurveTween(curve: companionEase))),
              alignment: center || pencil
                  ? Alignment.topCenter
                  : Alignment.topRight,
              child: Material(
                type: MaterialType.transparency,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: c
                      .ring(raised: true)
                      .copyWith(borderRadius: BorderRadius.circular(20)),
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      for (final (id, icon, label) in items) ...[
                        if (separateBefore?.contains(id) == true)
                          Divider(
                            height: 8,
                            thickness: .7,
                            indent: 6,
                            endIndent: 6,
                            color: c.line,
                          ),
                        CompanionPress(
                          tap: () => Navigator.pop(ctx, id),
                          scale: .97,
                          child: Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              spacing: 10,
                              children: [
                                if (icon != '')
                                  companionIcon(
                                    icon,
                                    18,
                                    icon == 'trash' ? Colors.red : c.fg,
                                  ),
                                Expanded(
                                  child: Text(
                                    customLabels?.contains(id) == true
                                        ? label
                                        : uiLabel(context, label),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: icon == 'trash'
                                          ? Colors.red
                                          : c.fg,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (checked?.contains(id) == true)
                                  companionIcon('check', 17, c.fg),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

Widget companionGroup(BuildContext context, List<Widget> rows) {
  final c = CompanionColors(context);
  return Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: c.surface,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      children: [
        for (final (index, row) in rows.indexed) ...[
          if (index > 0)
            Container(
              height: .6,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              color: c.soft,
            ),
          row,
        ],
      ],
    ),
  );
}

Widget companionRow(
  String label,
  String value,
  void Function(BuildContext)? tap, {
  bool dropdown = false,
  bool customLabel = false,
  bool customValue = false,
  Widget? trailing,
}) => Builder(
  builder: (ctx) {
    final c = CompanionColors(ctx);
    final row = Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        spacing: 5,
        children: [
          Expanded(
            child: Text(
              customLabel ? label : uiLabel(ctx, label),
              style: TextStyle(fontSize: 14.5, color: c.fg),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: Text(
              customValue ? value : uiLabel(ctx, value),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 13.5, color: c.muted),
            ),
          ),
          ?trailing,
          if (dropdown) companionIcon('dropdown', 16, c.muted),
        ],
      ),
    );
    if (tap == null) return row;
    return CompanionPress(tap: () => tap(ctx), scale: .985, child: row);
  },
);
Widget roleTextMenu(
  BuildContext context,
  EditableTextState field, {
  bool variables = true,
}) {
  if (!variables)
    return AdaptiveTextSelectionToolbar.editableText(editableTextState: field);
  return AdaptiveTextSelectionToolbar.buttonItems(
    anchors: field.contextMenuAnchors,
    buttonItems: [
      for (final token in const ['{{char}}', '{{user}}'])
        ContextMenuButtonItem(
          label: token,
          onPressed: () {
            final value = field.textEditingValue;
            final range = value.selection;
            field.hideToolbar();
            if (!range.isValid) return;
            field.userUpdateTextEditingValue(
              value
                  .replaced(range, token)
                  .copyWith(
                    selection: TextSelection.collapsed(
                      offset: range.start + token.length,
                    ),
                    composing: TextRange.empty,
                  ),
              SelectionChangedCause.toolbar,
            );
          },
        ),
      ...field.contextMenuButtonItems,
    ],
  );
}

Future<bool?> confirmDiscardRoleChanges(BuildContext context) => confirmRelink(
  context,
  title: '放弃未保存的修改？',
  cancel: '继续编辑',
  action: '放弃修改',
  destructive: true,
);

Widget companionActions(
  BuildContext context,
  String label,
  VoidCallback save, {
  String? cancel = '取消',
}) {
  final c = CompanionColors(context);
  return Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Row(
      spacing: 10,
      children: [
        for (final primary in [if (cancel != null) false, true])
          Expanded(
            child: CompanionPress(
              tap: primary ? save : () => Navigator.maybePop(context),
              scale: .96,
              child: Container(
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: primary ? const Color(0xff0064e0) : c.surface,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  uiLabel(context, primary ? label : cancel!),
                  style: TextStyle(
                    fontSize: 16,
                    color: primary ? Colors.white : c.fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

Widget companionSection(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.only(left: 6, bottom: 8),
  child: Text(
    uiLabel(context, title),
    style: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: CompanionColors(context).muted,
    ),
  ),
);
