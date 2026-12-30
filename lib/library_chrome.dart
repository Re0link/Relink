import 'app_language.dart';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'library_icons.dart';

class LibraryColors {
  LibraryColors(BuildContext context, {this.cards = false})
    : dark = context.dark;

  final bool dark;
  final bool cards;
  Color get page => dark
      ? const Color(0xff0d0d10)
      : cards
      ? const Color(0xfff7f7f9)
      : const Color(0xfff6f6f8);
  Color get sheet => dark
      ? (cards ? const Color(0xff1e1e26) : const Color(0xff19191f))
      : const Color(0xfff8f8f9);
  Color get card => dark
      ? (cards ? const Color(0xff18181e) : const Color(0xff19191f))
      : Colors.white;
  Color get surface => dark
      ? (cards ? const Color(0xff22222b) : const Color(0xff23232b))
      : const Color(0xffefeff3);
  Color get hover => dark ? const Color(0xff2c2c36) : const Color(0xffe6e6ec);
  Color get ink => dark ? const Color(0xfff2f2f6) : const Color(0xff121215);
  Color get soft => dark ? const Color(0xffbebeca) : const Color(0xff4b4b55);
  Color get muted => dark ? const Color(0xff848492) : const Color(0xff8e8e99);
  Color get line => dark ? const Color(0x14ffffff) : const Color(0x11121216);
  Color get danger => dark ? const Color(0xffff6b70) : const Color(0xffe5484d);

  TextStyle text(double size, FontWeight weight, [Color? color]) =>
      TextStyle(fontSize: size, fontWeight: weight, color: color ?? ink);

  BoxDecoration panel(double radius, {Color? fill}) => BoxDecoration(
    color: fill ?? card,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(width: .5, color: line),
    boxShadow: [
      BoxShadow(
        color: dark ? const Color(0x80000000) : const Color(0x0e0f121c),
        offset: Offset(0, dark ? 6 : 3),
        blurRadius: dark ? 20 : 14,
        spreadRadius: dark ? -6 : -4,
      ),
    ],
  );
}

class LibrarySkeleton extends StatelessWidget {
  const LibrarySkeleton({
    super.key,
    required this.titleWidth,
    this.descriptionWidth = 0,
    this.iconSize = 0,
    this.gap = 13,
    this.toggle = false,
  });

  final double titleWidth, descriptionWidth, iconSize, gap;
  final bool toggle;

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    final ink = dark ? const Color(0xffdfe3f2) : const Color(0xff192340);
    final base = ink.withValues(alpha: dark ? .102 : .072);
    final soft = ink.withValues(alpha: dark ? .083 : .052);
    Widget shape(double width, double height, {bool primary = false}) =>
        Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(height > 30 ? 12 : height / 2),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: primary
                  ? [
                      ink.withValues(alpha: dark ? .156 : .114),
                      ink.withValues(alpha: dark ? .126 : .091),
                    ]
                  : [base, soft],
            ),
          ),
        );
    return Row(
      spacing: gap,
      children: [
        if (iconSize > 0) shape(iconSize, iconSize),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 9,
            children: [
              shape(titleWidth, 11, primary: true),
              if (descriptionWidth > 0) shape(descriptionWidth, 8),
            ],
          ),
        ),
        if (toggle) shape(44, 26),
      ],
    );
  }
}

class LibraryHeader extends StatelessWidget {
  const LibraryHeader(
    this.title, {
    super.key,
    this.actions = const [],
    this.onBack,
    this.leading,
    this.sidePadding = 10,
    this.height = 50,
    this.actionSpacing = 0,
    this.actionEnd = 0,
    this.titleWeight = FontWeight.w700,
  });

  final String title;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final Widget? leading;
  final double height, actionSpacing, actionEnd, sidePadding;
  final FontWeight titleWeight;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: sidePadding),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 90),
            child: Semantics(
              header: true,
              child: Text(
                uiLabel(context, title),
                style: LibraryColors(context).text(17, titleWeight),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child:
                leading ??
                LibraryIconButton(
                  LibraryGlyph.back,
                  '返回',
                  onTap: onBack ?? () => Navigator.maybePop(context),
                ),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: EdgeInsetsDirectional.only(end: actionEnd),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: actionSpacing,
                children: actions,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class LibraryIconButton extends StatelessWidget {
  const LibraryIconButton(
    this.glyph,
    this.label, {
    super.key,
    required this.onTap,
    this.extent = 44,
    this.size = 24,
    this.color,
    this.width,
  });

  final LibraryGlyph glyph;
  final String label;
  final VoidCallback? onTap;
  final double extent, size;
  final double? width;
  final Color? color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: Semantics(
      label: uiLabel(context, label),
      button: true,
      enabled: onTap != null,
      child: LibraryPress(
        onTap: onTap,
        scale: .86,
        child: SizedBox(
          width: width ?? extent,
          height: extent,
          child: Center(
            child: LibraryIcon(
              glyph,
              size: size,
              color: color ?? LibraryColors(context).ink,
            ),
          ),
        ),
      ),
    ),
  );
}

class LibraryPress extends StatefulWidget {
  const LibraryPress({
    super.key,
    required this.onTap,
    required this.child,
    this.scale = .975,
    this.pressedOpacity,
    this.onLongPress,
  });

  final VoidCallback? onTap;
  final Widget child;
  final double scale;
  final double? pressedOpacity;
  final VoidCallback? onLongPress;

  @override
  State<LibraryPress> createState() => _LibraryPressState();
}

class _LibraryPressState extends State<LibraryPress> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onHighlightChanged: (value) => setState(() => _pressed = value),
      borderRadius: BorderRadius.circular(13),
      splashFactory: NoSplash.splashFactory,
      child: widget.pressedOpacity != null
          ? AnimatedOpacity(
              opacity: _pressed ? widget.pressedOpacity! : 1,
              duration: context.reducedMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              child: widget.child,
            )
          : AnimatedScale(
              duration: context.reducedMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: const Cubic(.34, 1.56, .64, 1),
              scale: _pressed ? widget.scale : 1,
              child: widget.child,
            ),
    ),
  );
}

PageRoute<T> libraryRoute<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool fromBottom = false,
  Duration? duration,
}) {
  final motion = context.reducedMotion
      ? Duration.zero
      : duration ?? Duration(milliseconds: fromBottom ? 360 : 320);
  final rtl = Directionality.of(context) == TextDirection.rtl;
  return PageRouteBuilder<T>(
    transitionDuration: motion,
    reverseTransitionDuration: motion,
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (_, animation, _, child) => SlideTransition(
      position:
          Tween(
            begin: fromBottom ? const Offset(0, 1) : Offset(rtl ? -1 : 1, 0),
            end: Offset.zero,
          ).animate(
            animation.drive(CurveTween(curve: const Cubic(.22, 1, .36, 1))),
          ),
      child: child,
    ),
  );
}

class KeyboardAnchoredDialog extends StatelessWidget {
  const KeyboardAnchoredDialog({
    super.key,
    this.avoidKeyboard = true,
    this.anchor = Alignment.center,
    this.margin = const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
    required this.child,
  });

  final bool avoidKeyboard;
  final Alignment anchor;
  final EdgeInsets margin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.viewPaddingOf(context);
    final keyboard = avoidKeyboard
        ? MediaQuery.viewInsetsOf(context).bottom
        : 0.0;
    return Padding(
      padding: safe + margin,
      child: CustomSingleChildLayout(
        delegate: _KeyboardAnchoredDialogLayout(
          bottomOverlap: math.max(0.0, keyboard - safe.bottom),
          anchor: anchor,
        ),
        child: child,
      ),
    );
  }
}

class _KeyboardAnchoredDialogLayout extends SingleChildLayoutDelegate {
  const _KeyboardAnchoredDialogLayout({
    required this.bottomOverlap,
    required this.anchor,
  });

  final double bottomOverlap;
  final Alignment anchor;

  // Keyboard frames only change the visible limit. Keep the full-screen
  // anchor until that limit intersects the panel.
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: constraints.maxWidth,
        maxHeight: math.max(0.0, constraints.maxHeight - bottomOverlap),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final anchored = anchor.alongOffset(
      Offset(size.width - childSize.width, size.height - childSize.height),
    );
    final visibleBottom = math.max(0.0, size.height - bottomOverlap);
    return Offset(
      anchored.dx,
      math.min(anchored.dy, visibleBottom - childSize.height),
    );
  }

  @override
  bool shouldRelayout(covariant _KeyboardAnchoredDialogLayout oldDelegate) =>
      bottomOverlap != oldDelegate.bottomOverlap ||
      anchor != oldDelegate.anchor;
}

Future<T?> showLibraryMenu<T>(
  BuildContext context,
  BuildContext anchor,
  List<(T, LibraryGlyph, String)> actions, {
  T? destructive,
  bool cards = true,
  bool work = false,
}) {
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final box = anchor.findRenderObject()! as RenderBox;
  final trigger = (box.localToGlobal(Offset.zero, ancestor: overlay) & box.size)
      .deflate(6);
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierColor: work ? const Color(0x1f0a0c12) : Colors.transparent,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: context.reducedMotion
        ? Duration.zero
        : Duration(
            milliseconds: work
                ? 180
                : cards
                ? 190
                : 200,
          ),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation.drive(CurveTween(curve: const Interval(0, .74))),
      child: child,
    ),
    pageBuilder: (context, animation, _) {
      final width = work ? 178.0 : 186.0;
      final height = actions.length * (work ? 42.0 : 41.0) + 12;
      final safe = MediaQuery.paddingOf(context);
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      return LayoutBuilder(
        builder: (context, bounds) {
          final leftInset = safe.left + 14;
          final rightEdge = bounds.maxWidth - safe.right - 14;
          final menuWidth = math.min(
            width,
            math.max(0.0, rightEdge - leftInset),
          );
          final left = (trigger.right - menuWidth).clamp(
            leftInset,
            math.max(leftInset, rightEdge - menuWidth),
          );
          final topInset = safe.top + 8;
          final bottomEdge = bounds.maxHeight - math.max(safe.bottom, keyboard);
          final top = (trigger.bottom + 6).clamp(
            topInset,
            math.max(topInset, bottomEdge - 24 - height),
          );
          return Stack(
            children: [
              Positioned(
                left: left.toDouble(),
                top: top.toDouble(),
                width: menuWidth,
                child: ScaleTransition(
                  alignment: cards && !work
                      ? Alignment.center
                      : Alignment.topRight,
                  scale: Tween(begin: cards && !work ? .9 : .92, end: 1.0)
                      .animate(
                        animation.drive(
                          CurveTween(
                            curve: work
                                ? const Cubic(.23, 1, .32, 1)
                                : const Cubic(.22, 1.18, .36, 1),
                          ),
                        ),
                      ),
                  child: SlideTransition(
                    position:
                        Tween(
                          begin: work
                              ? Offset(0, -4 / height)
                              : cards
                              ? Offset.zero
                              : const Offset(0, -.04),
                          end: Offset.zero,
                        ).animate(
                          animation.drive(
                            CurveTween(
                              curve: work
                                  ? const Cubic(.23, 1, .32, 1)
                                  : const Cubic(.22, 1.15, .36, 1),
                            ),
                          ),
                        ),
                    child: _LibraryMenuPanel(actions, destructive, work),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

class _LibraryMenuPanel<T> extends StatelessWidget {
  const _LibraryMenuPanel(this.actions, this.destructive, this.work);
  final bool work;
  final List<(T, LibraryGlyph, String)> actions;
  final T? destructive;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    const corners = BorderRadius.all(Radius.circular(18));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: [
          BoxShadow(
            color: c.dark ? const Color(0xb3000000) : const Color(0x330f121c),
            blurRadius: c.dark ? 54 : 48,
            spreadRadius: -8,
            offset: Offset(0, c.dark ? 24 : 20),
          ),
          if (!c.dark)
            const BoxShadow(
              color: Color(0x0d0f121c),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: corners,
        child: BackdropFilter(
          enabled: !work,
          filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              borderRadius: corners,
              color: work
                  ? (c.dark ? const Color(0xff15151a) : Colors.white)
                  : c.dark
                  ? const Color(0xf01e1e26)
                  : const Color(0xf0ffffff),
              border: Border.all(
                color: c.dark
                    ? const Color(0x1affffff)
                    : const Color(0x1314141a),
                width: .5,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (action, icon, label) in actions)
                  LibraryPress(
                    pressedOpacity: .7,
                    onTap: () => Navigator.pop(context, action),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: work ? 12 : 10),
                      child: SizedBox(
                        height: work ? 42 : 41,
                        child: Row(
                          spacing: work ? 11 : 10,
                          children: [
                            LibraryIcon(
                              icon,
                              size: work ? 17 : 19,
                              color: _ink(c, action),
                            ),
                            Flexible(
                              child: Text(
                                label,
                                overflow: TextOverflow.ellipsis,
                                style: c.text(
                                  work ? 14.5 : 14,
                                  FontWeight.w500,
                                  _ink(c, action),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _ink(LibraryColors c, T action) =>
      action == destructive ? c.danger : c.ink;
}
