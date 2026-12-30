import 'app_language.dart';
import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/scheduler.dart' show Ticker, TickerCallback;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

import 'glass_material.dart' show DarkControlRim;

const accent = Color(0xff306af7);
const pageDuration = Duration(milliseconds: 310);

abstract final class RelinkDarkColors {
  static const background = Color(0xff111111);
  static const surface = Color(0xff1c1c1c);
  static const panel = Color(0xff292929);
  static const control = Color(0xff333333);
  static const foreground = Color(0xffdedede);
  static const secondary = Color(0xffadadad);
  static const muted = Color(0xff929292);
  static const outline = Color(0xff303030);
}

extension RelinkColors on BuildContext {
  bool get dark => Theme.of(this).brightness == Brightness.dark;
  Color get background =>
      dark ? RelinkDarkColors.background : const Color(0xfffbfbfb);
  Color get lobbyBackground => dark ? const Color(0xff0a0a0c) : Colors.white;
  Color get foreground =>
      dark ? RelinkDarkColors.foreground : const Color(0xff0d0d0d);
  Color get secondaryText =>
      dark ? RelinkDarkColors.secondary : const Color(0xff646464);
  Color get panel => dark ? RelinkDarkColors.panel : Colors.white;
  Color get outline =>
      dark ? RelinkDarkColors.outline : const Color(0xffe4e4e4);
  Color get highlight =>
      dark ? RelinkDarkColors.panel : const Color(0xffececec);
  Color get subtle => dark ? RelinkDarkColors.muted : const Color(0xff8e8e93);
  Color get drawer => dark ? RelinkDarkColors.surface : Colors.white;
  Color get settings =>
      dark ? RelinkDarkColors.background : const Color(0xfff7f7f7);
  Color get bubble => dark ? RelinkDarkColors.panel : const Color(0xffe8e8ed);
  Color get assistantBubble =>
      dark ? RelinkDarkColors.surface : const Color(0xfff3f3f5);
  bool get reducedMotion => MediaQuery.disableAnimationsOf(this);
}

class HeaderSaveButton extends StatelessWidget {
  const HeaderSaveButton(this.label, this.onSave, {super.key});
  final String label;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onSave,
    style: TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      backgroundColor: Colors.transparent,
      disabledBackgroundColor: Colors.transparent,
      foregroundColor: accent,
      disabledForegroundColor: context.subtle,
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
    child: Text(uiLabel(context, label)),
  );
}

class RelinkToggle extends StatelessWidget {
  const RelinkToggle(
    this.label, {
    super.key,
    required this.value,
    required this.onTap,
    this.hitHeight = 44,
    this.muted = false,
  });

  final String label;
  final bool value;
  final VoidCallback? onTap;
  final double hitHeight;
  final bool muted;

  @override
  Widget build(BuildContext context) => Semantics(
    label: uiLabel(context, label),
    toggled: value,
    enabled: onTap != null,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: SizedBox(
        width: 44,
        height: hitHeight,
        child: Center(
          child: AnimatedContainer(
            duration: Duration(milliseconds: context.reducedMotion ? 0 : 200),
            width: 44,
            height: 26,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              color: muted && value
                  ? (context.dark
                        ? const Color(0xff586377)
                        : const Color(0xffb4c0d4))
                  : value
                  ? accent
                  : context.dark
                  ? const Color(0xff3a3a3f)
                  : const Color(0xffe2e2e6),
            ),
            child: AnimatedAlign(
              duration: Duration(milliseconds: context.reducedMotion ? 0 : 220),
              curve: Curves.easeOutBack,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x38000000),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class RpIcon extends StatelessWidget {
  const RpIcon(
    this.name, {
    super.key,
    this.color,
    this.size = 24,
    this.renderingStrategy = RenderingStrategy.picture,
  });
  final String name;
  final Color? color;
  final double size;
  final RenderingStrategy renderingStrategy;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/rp_$name.svg',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color ?? context.foreground, BlendMode.srcIn),
    renderingStrategy: renderingStrategy,
    excludeFromSemantics: true,
  );
}

class RelinkSlider extends StatefulWidget {
  const RelinkSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.feedbackDivisions,
    this.onChangeEnd,
    this.semanticFormatterCallback,
    this.spectrum,
  });

  final double value, min, max;
  final int? divisions;
  // Continuous previews can display whole units without snapping the thumb.
  final int? feedbackDivisions;
  final ValueChanged<double>? onChanged, onChangeEnd;
  final String Function(double)? semanticFormatterCallback;
  // Only hue and lightness use the track itself as a color reference.
  final List<Color>? spectrum;

  @override
  State<RelinkSlider> createState() => _RelinkSliderState();
}

class _RelinkSliderState extends State<RelinkSlider> {
  // A drag can send multiple samples before the parent rebuilds. Track only
  // the last haptic step, never round the actual zoom or color value.
  int? _lastTick;

  int _tick(double value) =>
      ((value - widget.min) *
              (widget.divisions ?? widget.feedbackDivisions ?? 20) /
              (widget.max - widget.min))
          .round();

  void _change(double value) {
    final tick = _tick(value);
    if (tick != (_lastTick ?? _tick(widget.value))) {
      unawaited(HapticFeedback.selectionClick());
    }
    _lastTick = tick;
    widget.onChanged!(value);
  }

  @override
  Widget build(BuildContext context) => SliderTheme(
    data: SliderTheme.of(context).copyWith(
      trackHeight: 4,
      trackShape: widget.spectrum == null
          ? const RoundedRectSliderTrackShape()
          : _SpectrumTrack(widget.spectrum!),
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 9,
        elevation: 2,
      ),
      thumbColor: Colors.white,
      activeTrackColor: accent,
      inactiveTrackColor: context.bubble,
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
    ),
    child: Slider(
      value: widget.value,
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      semanticFormatterCallback: widget.semanticFormatterCallback,
      onChangeStart: (start) => _lastTick = _tick(start),
      onChanged: widget.onChanged == null ? null : _change,
      onChangeEnd: (end) {
        _lastTick = null;
        widget.onChangeEnd?.call(end);
      },
    ),
  );
}

class _SpectrumTrack extends RoundedRectSliderTrackShape {
  const _SpectrumTrack(this.colors);
  final List<Color> colors;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
    );
    if (rect.isEmpty) return;
    final paint = Paint()
      ..shader = LinearGradient(
        begin: AlignmentDirectional.centerStart,
        end: AlignmentDirectional.centerEnd,
        colors: colors,
      ).createShader(rect, textDirection: textDirection);
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      paint,
    );
  }
}

const _controlRadius = BorderRadius.all(Radius.circular(99));
const _darkControlFill = Color(0xff343638);
BoxDecoration controlSurface(bool dark) => dark
    ? const BoxDecoration(
        color: _darkControlFill,
        border: Border.fromBorderSide(BorderSide(color: _darkControlFill)),
        borderRadius: _controlRadius,
        boxShadow: [],
      )
    : const BoxDecoration(
        color: Colors.white,
        border: Border.fromBorderSide(BorderSide(color: Color(0xffe9eaeb))),
        borderRadius: _controlRadius,
        boxShadow: [],
      );

enum RoundStyle { inline, floating, group, primary, reply, lobby, composer }

class RoundAction extends StatefulWidget {
  const RoundAction(
    this.icon,
    this.label,
    this.onTap, {
    super.key,
    this.style = RoundStyle.inline,
    this.active = false,
    this.tint,
    this.iconSize,
    this.hitSize = 48,
    this.hitWidth,
    this.discSize,
    this.activeFill,
    this.glyphBuilder,
    this.onLongPress,
  });

  final String icon;
  final String label;
  final VoidCallback? onTap;
  final RoundStyle style;
  final bool active;
  final Color? tint;
  final double? iconSize;
  final double hitSize;
  final double? hitWidth;
  final double? discSize;
  final Color? activeFill;
  final Widget Function(bool highlighted, Color color)? glyphBuilder;
  final VoidCallback? onLongPress;

  @override
  State<RoundAction> createState() => _RoundActionState();
}

class _RoundActionState extends State<RoundAction>
    with SingleTickerProviderStateMixin {
  AnimationController? _tapFlash;

  void _runComposerAction() {
    if (!context.reducedMotion) {
      _tapFlash?.forward(from: 0);
    }
    widget.onTap?.call();
  }

  @override
  void dispose() {
    _tapFlash?.dispose();
    super.dispose();
  }

  bool pressed = false;
  bool hovered = false;
  bool focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final highlighted =
        enabled && (pressed || hovered || focused || widget.active);
    final primary = widget.style == RoundStyle.primary;
    final floating = widget.style == RoundStyle.floating;
    final dark = context.dark;
    final reply = widget.style == RoundStyle.reply;
    final lobby = widget.style == RoundStyle.lobby;
    final composer = widget.style == RoundStyle.composer;
    final reduced = context.reducedMotion;
    final pressDisc = composer && widget.activeFill != null;
    final flash = composer && !pressDisc && !reduced
        ? _tapFlash ??= AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 140),
            value: 1,
          )
        : null;
    final disc =
        widget.discSize ??
        switch (widget.style) {
          RoundStyle.floating || RoundStyle.group => 44.0,
          RoundStyle.inline || RoundStyle.composer => 36.0,
          RoundStyle.primary => 32.0,
          RoundStyle.reply => 28.0,
          RoundStyle.lobby => 40.0,
        };
    final background = switch (widget.style) {
      RoundStyle.primary =>
        enabled ? (pressed ? const Color(0xff2b5fde) : accent) : context.bubble,
      RoundStyle.floating =>
        widget.active && widget.activeFill != null
            ? widget.activeFill!
            : highlighted
            ? (dark ? RelinkDarkColors.control : context.highlight)
            : controlSurface(dark).color!,
      RoundStyle.group when dark =>
        highlighted ? RelinkDarkColors.control : Colors.transparent,
      RoundStyle.composer =>
        pressed && pressDisc ? widget.activeFill! : Colors.transparent,
      RoundStyle.lobby =>
        highlighted
            ? widget.activeFill ?? const Color(0x1a7f7f88)
            : Colors.transparent,
      _ => highlighted ? context.highlight : Colors.transparent,
    };
    final glyphColor = !enabled
        ? (reply ? widget.tint : null) ?? context.secondaryText
        : primary
        ? Colors.white
        : widget.tint ?? context.foreground;
    final glyph =
        widget.glyphBuilder?.call(highlighted, glyphColor) ??
        RpIcon(
          widget.icon,
          size: widget.iconSize ?? (reply ? 17 : 24),
          color: glyphColor,
        );
    final badgeScale = pressed && !reduced ? (pressDisc ? .90 : .92) : 1.0;
    final face = AnimatedContainer(
      width: disc,
      height: disc,
      transformAlignment: Alignment.center,
      transform: lobby || pressDisc
          ? Matrix4.diagonal3Values(badgeScale, badgeScale, 1)
          : null,
      duration: Duration(
        milliseconds: reduced
            ? 0
            : lobby
            ? 160
            : pressed
            ? 80
            : 120,
      ),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: background,
        border: focused && enabled
            ? Border.all(color: context.secondaryText)
            : floating
            ? controlSurface(dark).border
            : null,
      ),
      alignment: Alignment.center,
      child: lobby
          ? AnimatedOpacity(
              opacity: pressed ? .55 : 1,
              duration: Duration(milliseconds: reduced ? 0 : 140),
              child: glyph,
            )
          : flash != null
          ? AnimatedBuilder(
              animation: flash,
              child: glyph,
              builder: (_, child) => Opacity(
                opacity: enabled && pressed
                    ? .62
                    : .62 + .38 * Curves.easeOut.transform(flash.value),
                child: child,
              ),
            )
          : composer && !pressDisc && enabled && pressed
          ? Opacity(opacity: .62, child: glyph)
          : glyph,
    );
    return Semantics(
      label: uiLabel(context, widget.label),
      button: true,
      enabled: enabled,
      selected: widget.active ? true : null,
      child: SizedBox(
        width: widget.hitWidth ?? widget.hitSize,
        height: widget.hitSize,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: composer && widget.onTap != null
                ? _runComposerAction
                : widget.onTap,
            onLongPress: widget.onLongPress,
            customBorder: const CircleBorder(),
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            onHighlightChanged: (value) {
              if (pressed != value) setState(() => pressed = value);
            },
            onHover: composer
                ? null
                : (value) => setState(() => hovered = value),
            onFocusChange: (value) => setState(() => focused = value),
            excludeFromSemantics: false,
            child: Align(
              alignment: reply
                  ? AlignmentDirectional.topStart
                  : Alignment.center,
              child: face,
            ),
          ),
        ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.radius = 24,
    this.shadow = const [],
    this.shadowInDark = false,
    this.color,
    this.rim = true,
  });
  final Color? color;
  final bool rim;
  final Widget child;
  final double radius;
  final List<BoxShadow> shadow;
  final bool shadowInDark;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: context.dark && rim
        ? DarkControlRim(radius: radius)
        : null,
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: color ?? context.panel,
        boxShadow: !context.dark || shadowInDark ? shadow : null,
      ),
      child: child,
    ),
  );
}

class MenuAction {
  const MenuAction(this.icon, this.title, this.run, {this.destructive = false});
  final String icon;
  final String title;
  final VoidCallback run;
  final bool destructive;
}

class MenuAnchor extends StatefulWidget {
  const MenuAnchor({
    super.key,
    this.title,
    this.detail,
    this.history = false,
    this.header = false,
    this.panel,
    required this.actions,
    required this.builder,
  });

  final String? title;
  final String? detail;
  final bool history;
  final bool header;
  final ({Size size, Widget child})? panel;
  final List<MenuAction> actions;
  final Widget Function(BuildContext context, bool active, VoidCallback open)
  builder;

  @override
  State<MenuAnchor> createState() => _MenuAnchorState();
}

class _MenuAnchorState extends State<MenuAnchor> {
  bool _active = false;

  Future<void> _open() async {
    if (_active) return;
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final target = context.findRenderObject()! as RenderBox;
    final button =
        target.localToGlobal(Offset.zero, ancestor: overlay) & target.size;
    final position = widget.header ? button.inflate(2) : button;
    setState(() => _active = true);
    final action = await showAnchoredMenu(
      context,
      position,
      widget.actions,
      title: widget.title,
      detail: widget.detail,
      history: widget.history,
      header: widget.header,
      panel: widget.panel,
    );
    if (!mounted) return;
    setState(() => _active = false);
    action?.run();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _active, _open);
}

Future<MenuAction?> showAnchoredMenu(
  BuildContext context,
  Rect anchor,
  List<MenuAction> actions, {
  String? title,
  String? detail,
  bool history = false,
  bool header = false,
  ({Size size, Widget child})? panel,
}) async {
  final navigator = Navigator.of(context);
  final route = _ActionRoute(
    anchor: anchor,
    title: title,
    detail: detail,
    actions: actions,
    history: history,
    header: header,
    panel: panel,
    reducedMotion: context.reducedMotion,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  );
  final action = await navigator.push<MenuAction>(route);
  await route.completed;
  return action;
}

class _ActionRoute extends PopupRoute<MenuAction> {
  _ActionRoute({
    required this.anchor,
    required this.title,
    required this.detail,
    required this.actions,
    required this.history,
    required this.header,
    required this.panel,
    required this.reducedMotion,
    required this.barrierLabel,
  });

  final Rect anchor;
  final ({Size size, Widget child})? panel;
  final String? title;
  final String? detail;
  final List<MenuAction> actions;
  final bool history;
  final bool header;
  final bool reducedMotion;
  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => true;
  @override
  Color? get barrierColor => history ? const Color(0x29000000) : null;
  @override
  Duration get transitionDuration => Duration(
    milliseconds: reducedMotion
        ? 0
        : history
        ? 180
        : 140,
  );
  @override
  Duration get reverseTransitionDuration =>
      Duration(milliseconds: reducedMotion ? 0 : 90);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final screen = MediaQuery.sizeOf(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final bottom = math.max(
      safe.bottom,
      MediaQuery.viewInsetsOf(context).bottom,
    );
    final reply = actions.firstOrNull?.icon == 'reply_branch';
    final menuWidth = reply ? 226.0 : header ? 180.0 : 192.0;
    final width = math.min(screen.width - 16, panel?.size.width ?? menuWidth);
    final rowHeight = history ? 46.0 : 44.0;
    final padding = history ? 8.0 : 6.0;
    final rowsHeight =
        (title == null ? 0 : 28) +
        (detail == null ? 0 : 36) +
        actions.length * rowHeight +
        (reply ? 9 : 0);
    final height = 2 * padding + (panel?.size.height ?? rowsHeight);
    final left = (rtl ? anchor.left : anchor.right - width - (history ? 10 : 0))
        .clamp(8.0, math.max(8.0, screen.width - width - 8))
        .toDouble();
    final above =
        anchor.bottom + 6 + height > screen.height - bottom - 8 &&
        anchor.top - height - 6 >= safe.top + 8;
    final top = (above ? anchor.top - height - 6 : anchor.bottom + 6)
        .clamp(
          safe.top + 8,
          math.max(safe.top + 8, screen.height - bottom - height - 8),
        )
        .toDouble();
    final curve = animation.drive(CurveTween(curve: const Cubic(.2, 0, 0, 1)));
    final scale = animation.drive(
      CurveTween(
        curve: history
            ? const Cubic(.22, 1.25, .36, 1)
            : const Cubic(.2, 0, 0, 1),
      ),
    );
    final origin = Alignment(
      ((anchor.center.dx - left) / width * 2 - 1).clamp(-1.0, 1.0),
      above ? 1 : -1,
    );
    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          width: width,
          child: FadeTransition(
            opacity: curve,
            child: ScaleTransition(
              alignment: origin,
              scale: Tween(begin: history ? .90 : .95, end: 1.0).animate(scale),
              child: Material(
                elevation: 4,
                shadowColor: context.dark
                    ? Colors.transparent
                    : const Color(0x33000000),
                color: context.panel,
                surfaceTintColor: Colors.transparent,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(history ? 24 : 22),
                  side: context.dark
                      ? BorderSide(color: context.outline, width: .65)
                      : BorderSide.none,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(48, screen.height - top - bottom - 8),
                  ),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(padding),
                    child: panel?.child ?? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (title != null)
                          Container(
                            alignment: AlignmentDirectional.centerStart,
                            height: 28,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              uiLabel(context, title!),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: context.secondaryText,
                              ),
                            ),
                          ),
                        if (detail != null)
                          Container(
                            alignment: AlignmentDirectional.centerStart,
                            constraints: const BoxConstraints(minHeight: 36),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              uiLabel(context, detail!),
                              style: TextStyle(
                                fontSize: 16,
                                color: context.foreground,
                              ),
                            ),
                          ),
                        for (final action in actions) ...[
                          if (reply && action.destructive)
                            Divider(
                              height: 9,
                              thickness: .6,
                              indent: 12,
                              endIndent: 12,
                              color: context.outline,
                            ),
                          InkWell(
                            borderRadius: const BorderRadius.all(
                              Radius.circular(10),
                            ),
                            onTap: () {
                              if (isCurrent) Navigator.of(context).pop(action);
                            },
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minHeight: rowHeight),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: history ? 14 : 12,
                                  vertical: 8,
                                ),
                                child: Row(
                                  children: [
                                    _MenuGlyph(action, curve, history: history),
                                    SizedBox(width: history ? 14 : 12),
                                    Expanded(
                                      child: Text(
                                        uiLabel(context, action.title),
                                        style: TextStyle(
                                          fontSize: 15,
                                          color: action.destructive
                                              ? Theme.of(
                                                  context,
                                                ).colorScheme.error
                                              : context.foreground,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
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
        ),
      ],
    );
  }
}

class _MenuGlyph extends StatelessWidget {
  const _MenuGlyph(this.action, this.animation, {required this.history});
  final MenuAction action;
  final Animation<double> animation;
  final bool history;

  @override
  Widget build(BuildContext context) {
    final icon = RpIcon(
      action.icon,
      size: 19,
      color: action.destructive ? const Color(0xffe5484d) : null,
    );
    if (!history || context.reducedMotion) return icon;
    return AnimatedBuilder(
      animation: animation,
      child: icon,
      builder: (context, child) {
        final t = 1 - animation.value;
        return switch (action.icon) {
          'pin' => Transform.scale(scale: 1 - t * .16, child: child),
          'pencil' => Transform.translate(
            offset: Offset(-t * 4, 0),
            child: child,
          ),
          'export_share' => Transform.translate(
            offset: Offset(0, t * 5),
            child: child,
          ),
          'trash' => Transform.rotate(angle: t * .19, child: child),
          _ => child!,
        };
      },
    );
  }
}

class ScaffoldKeyboardInsets extends StatelessWidget {
  const ScaffoldKeyboardInsets({
    super.key,
    this.enabled = true,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final metrics = MediaQuery.of(context);
    // Scaffold subscribes to all window metrics. Keep keyboard frames local to
    // the visible editor while preserving safe areas and real size changes.
    return MediaQuery(
      data: enabled && metrics.viewInsets.bottom != 0
          ? metrics.copyWith(
              padding: metrics.padding.copyWith(
                bottom: metrics.viewPadding.bottom,
              ),
              viewInsets: metrics.viewInsets.copyWith(bottom: 0),
            )
          : metrics,
      child: child,
    );
  }
}

PageRoute<T> pageRoute<T>(
  BuildContext context,
  WidgetBuilder builder, {
  RouteSettings? settings,
}) => PageRouteBuilder<T>(
  settings: settings,
  transitionDuration: context.reducedMotion ? Duration.zero : pageDuration,
  reverseTransitionDuration: context.reducedMotion
      ? Duration.zero
      : pageDuration,
  pageBuilder: (context, _, _) => builder(context),
  transitionsBuilder: (context, primary, secondary, child) {
    final sign = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
    const slide = Curves.fastOutSlowIn;
    const enter = Interval(0, 210 / 310, curve: Cubic(0, 0, 0.2, 1));
    const exit = Interval(0, 100 / 310, curve: Curves.fastOutSlowIn);
    return AnimatedBuilder(
      animation: Listenable.merge([primary, secondary]),
      child: child,
      builder: (context, child) {
        final popping = primary.status == AnimationStatus.reverse;
        final uncovering = secondary.status == AnimationStatus.reverse;
        final foreground = popping ? 1 - primary.value : primary.value;
        final background = uncovering ? 1 - secondary.value : secondary.value;
        final position =
            (popping
                ? slide.transform(foreground)
                : 1 - slide.transform(foreground)) -
            (uncovering
                ? 1 - slide.transform(background)
                : slide.transform(background));
        final primaryOpacity = popping
            ? 1 - exit.transform(foreground)
            : enter.transform(foreground);
        final secondaryOpacity = uncovering
            ? enter.transform(background)
            : 1 - exit.transform(background);
        return FractionalTranslation(
          translation: Offset(sign * position / 3, 0),
          child: Opacity(
            opacity: primaryOpacity * secondaryOpacity,
            child: child,
          ),
        );
      },
    );
  },
);

PageRoute<T> bottomSlideRoute<T>(
  BuildContext context,
  WidgetBuilder builder, {
  RouteSettings? settings,
}) {
  final duration = context.reducedMotion
      ? Duration.zero
      : const Duration(milliseconds: 280);
  const curve = Cubic(.32, .72, 0, 1);
  return PageRouteBuilder<T>(
    settings: settings,
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    pageBuilder: (context, _, _) => builder(context),
    // Keep the mounted page (including its WebView) out of the animation tick.
    transitionsBuilder: (_, animation, _, child) => duration == Duration.zero
        ? child
        : FractionalTranslation(
            translation: Offset(0, 1 - curve.transform(animation.value)),
            child: child,
          ),
  );
}

class _ConversationRoute<T> extends PageRouteBuilder<T>
    implements TickerProvider {
  _ConversationRoute({
    required this.frameInterval,
    required super.pageBuilder,
    required super.transitionsBuilder,
    required super.transitionDuration,
    required super.reverseTransitionDuration,
    super.settings,
  });

  final Duration frameInterval;

  @override
  AnimationController createAnimationController() => AnimationController(
    vsync: this,
    duration: transitionDuration,
    reverseDuration: reverseTransitionDuration,
    debugLabel: debugLabel,
  );

  @override
  Ticker createTicker(TickerCallback onTick) {
    // The initial layout happens between ticks zero and one. Discount only
    // that overrun, otherwise a slow mount skips the start of the slide.
    Duration? mountOverrun;
    return navigator!.createTicker((elapsed) {
      if (elapsed == Duration.zero ||
          controller?.status != AnimationStatus.forward) {
        mountOverrun = null;
        onTick(elapsed);
        return;
      }
      mountOverrun ??= elapsed > frameInterval
          ? elapsed - frameInterval
          : Duration.zero;
      onTick(elapsed - mountOverrun!);
    });
  }
}

PageRoute<T> conversationPageRoute<T>(
  BuildContext context,
  WidgetBuilder builder, {
  RouteSettings? settings,
}) {
  final duration = context.reducedMotion
      ? Duration.zero
      : const Duration(milliseconds: 280);
  final hz = View.of(context).display.refreshRate;
  return _ConversationRoute<T>(
    frameInterval: Duration(
      microseconds: (1000000 / (hz > 0 ? hz : 60)).round(),
    ),
    settings: settings,
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, animation, _, child) {
      if (duration == Duration.zero) return child;
      final returning = animation.status == AnimationStatus.reverse;
      final progress = returning ? 1 - animation.value : animation.value;
      final x = const Cubic(.2, 0, 0, 1).transform(progress);
      // The route moves the mounted page as one surface. Keep it opaque on
      // exit so lobby content cannot ghost through the departing conversation.
      final opacity = returning
          ? 1.0
          : .4 +
                .6 *
                    Curves.ease.transform(
                      (progress * 280 / 200).clamp(0.0, 1.0),
                    );
      return FractionalTranslation(
        translation: Offset(returning ? x : 1 - x, 0),
        child: Opacity(opacity: opacity, child: child),
      );
    },
  );
}
