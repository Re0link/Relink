import 'app_language.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'controls.dart';

/// Both edges use the same fade over the wallpaper and the transcript.
class ChatEdgeHaze extends StatelessWidget {
  const ChatEdgeHaze({super.key, required this.color, this.bottom = false});

  final Color color;
  final bool bottom;

  static double height(double statusInset, double portraitSize) {
    final extent = switch (portraitSize) {
      0 => 110.0,
      44 => 136.0,
      56 => 150.0,
      80 => 186.0,
      _ => 166.0,
    };
    return statusInset + 14 + extent - 48;
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: bottom ? Alignment.bottomCenter : Alignment.topCenter,
        end: bottom ? Alignment.topCenter : Alignment.bottomCenter,
        stops: const [0, .12, .24, .36, .48, .60, .72, .84, .93, 1],
        colors: [
          for (final a in const [
            1.0,
            .99,
            .95,
            .86,
            .72,
            .54,
            .34,
            .16,
            .04,
            0.0,
          ])
            color.withValues(alpha: a),
        ],
      ),
    ),
  );
}

const mistActionSize = 36.0;
const mistIconSize = 22.0;
const composerTrailingIconSize = 25.0;
const mistSideGap = 14.0;
const mistTextGap = 16;
const messageHorizontalInset = 12.0;

Color chatSurface(BuildContext context) =>
    context.dark ? const Color(0xff050505) : const Color(0xfffcfcfc);

const _icons = {
  'back':
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none"><path d="M15 2.8L6.4 12L15 21.2" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  'phone':
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none"><path d="M5.5 3.1a1.8 1.8 0 0 1 2.6.4l2.4 3.6a1.8 1.8 0 0 1-.3 2.3L8.6 10.8a16 16 0 0 0 4.6 4.6l1.4-1.6a1.8 1.8 0 0 1 2.3-.3l3.6 2.4a1.8 1.8 0 0 1 .4 2.6l-1.4 1.7c-1 1.1-2.4 1.5-3.8 1C10.4 19.4 4.6 13.6 2.8 8.3c-.5-1.4-.1-2.8 1-3.8Z" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  'menu':
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none"><path d="M3.2 5.5h17.6M3.2 12h17.6M3.2 18.5h17.6" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/></svg>',
  'newChat':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 18.8 4 21l.9-5A8.4 8.4 0 0 1 3.5 11.5C3.5 7 7.3 3.6 12 3.6s8.5 3.4 8.5 7.9-3.8 8-8.5 8c-1.4 0-2.7-.2-4-.7Z"/><path d="M9 11.5h6m-3-3v6"/></svg>',
  'history':
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none"><path d="M4.8 12A7.2 7.2 0 1 1 6.9 17.1" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><path d="M4.6 8.3V12.2H8.3M12 8.5V12.2L14.6 13.7" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  'memory':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><path d="M5 19V5a2 2 0 0 1 2-2h12v18H7a2 2 0 0 1 0-4h12M10 3v7l2.5-2L15 10V3"/></svg>',
  'profile':
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none"><circle cx="12" cy="8.5" r="3.4" stroke="currentColor" stroke-width="2"/><path d="M5.8 19C6.7 15.8 9.1 14.3 12 14.3C14.9 14.3 17.3 15.8 18.2 19" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>',
  'wallpaper':
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none"><rect x="4" y="5" width="16" height="14" rx="3.2" stroke="currentColor" stroke-width="2"/><circle cx="9.2" cy="10" r="1.3" fill="currentColor"/><path d="M5 17L10 12.5L13.5 15.5L16 13.2L19 16.5" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  'beauty':
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none"><path d="M12 4L14.2 9.2L19.8 10.2L15.6 14L16.7 19.5L12 16.7L7.3 19.5L8.4 14L4.2 10.2L9.8 9.2L12 4Z" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"/></svg>',
  'voice':
      '<svg width="25" height="25" viewBox="0 0 25 25" fill="none"><circle cx="12.5" cy="12.5" r="11.25" stroke="currentColor" stroke-width="1.8"/><circle cx="8.65" cy="12.5" r="1.16" fill="currentColor"/><path d="M11.7 9.7a4 4 0 0 1 0 5.6M14.6 7a8 8 0 0 1 0 11" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>',
  'plus':
      '<svg width="25" height="25" viewBox="0 0 25 25" fill="none"><circle cx="12.5" cy="12.5" r="11.25" stroke="currentColor" stroke-width="1.8"/><path d="M12.5 7.25V17.75M7.25 12.5H17.75" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>',
};

Widget mistIcon(String name, double size, Color color) => SvgPicture.string(
  _icons[name]!,
  width: size,
  height: size,
  excludeFromSemantics: true,
  theme: SvgTheme(currentColor: color),
);

class MistSurface extends StatelessWidget {
  const MistSurface({
    super.key,
    required this.child,
    this.radius = 20,
    this.color,
    this.shadow,
    this.blur = false,
  });
  final Widget child;
  final double radius;
  final bool blur;
  final Color? color;
  final List<BoxShadow>? shadow;
  static final _menuFilter = _frost(24, 1.85);

  static ui.ImageFilter _frost(double radius, double saturation) {
    final inverse = 1 - saturation;
    final r = .213 * inverse, g = .715 * inverse, b = .072 * inverse;
    return ui.ImageFilter.compose(
      outer: ui.ColorFilter.matrix([
        r + saturation,
        g,
        b,
        0,
        0,
        r,
        g + saturation,
        b,
        0,
        0,
        r,
        g,
        b + saturation,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]),
      inner: ui.ImageFilter.blur(sigmaX: radius, sigmaY: radius),
    );
  }

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    final surface = ColoredBox(
      color:
          color ??
          (context.dark ? const Color(0xbd1c1c22) : const Color(0xc7ffffff)),
      child: child,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow:
            shadow ??
            (context.dark
                ? const [
                    BoxShadow(
                      offset: Offset(0, 10),
                      blurRadius: 28,
                      color: Color(0x5c000000),
                    ),
                  ]
                : const [
                    BoxShadow(
                      offset: Offset(0, 6),
                      blurRadius: 22,
                      color: Color(0x0d0d0d12),
                    ),
                    BoxShadow(
                      offset: Offset(0, 1.5),
                      blurRadius: 5,
                      color: Color(0x060d0d12),
                    ),
                  ]),
      ),
      child: ClipRRect(
        clipBehavior: radius == 0 && !blur ? Clip.none : Clip.antiAlias,
        borderRadius: corners,
        child: blur
            ? BackdropFilter(filter: _menuFilter, child: surface)
            : surface,
      ),
    );
  }
}

Future<MenuAction?> showChatMenu(
  BuildContext context,
  Rect anchor,
  List<MenuAction> items,
) {
  final reduce = context.reducedMotion;
  return showGeneralDialog<MenuAction>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    requestFocus: false,
    transitionDuration: Duration(milliseconds: reduce ? 0 : 200),
    pageBuilder: (context, _, _) {
      final screen = MediaQuery.sizeOf(context);
      final safe = MediaQuery.viewPaddingOf(context);
      final width = math.min(162.0, screen.width - 24);
      final top = math.max(safe.top, anchor.bottom + 4);
      return Stack(
        children: [
          Positioned(
            top: top,
            right: (screen.width - anchor.right).clamp(
              12.0,
              screen.width - width - 12,
            ),
            width: width,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(0, screen.height - top - safe.bottom - 4),
              ),
              child: MistSurface(
                key: const ValueKey('chat-header-menu'),
                radius: 16,
                blur: true,
                color: context.dark
                    ? const Color(0xeb1e1e24)
                    : const Color(0xebffffff),
                shadow: const [
                  BoxShadow(
                    offset: Offset(0, 14),
                    blurRadius: 36,
                    color: Color(0x21000000),
                  ),
                ],
                child: Material(
                  type: MaterialType.transparency,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final item in items) ...[
                          if (item.icon == 'beauty')
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 4,
                                horizontal: 8,
                              ),
                              child: Divider(
                                height: .5,
                                thickness: .5,
                                color: context.foreground.withValues(
                                  alpha: .08,
                                ),
                              ),
                            ),
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => Navigator.pop(context, item),
                            child: SizedBox(
                              height: 40,
                              child: Row(
                                children: [
                                  const SizedBox(width: 10),
                                  mistIcon(item.icon, 17, context.foreground),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      uiLabel(context, item.title),
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                        color: context.foreground,
                                      ),
                                    ),
                                  ),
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
      );
    },
    transitionBuilder: (context, animation, _, child) => mistPopupTransition(
      animation,
      child,
      anchor.bottomRight + const Offset(0, 4),
      top: true,
    ),
  );
}

Widget mistPopupTransition(
  Animation<double> animation,
  Widget child,
  Offset origin, {
  required bool top,
}) {
  final scale = animation.drive(
    CurveTween(curve: const Cubic(.22, 1.15, .36, 1)),
  );
  return FadeTransition(
    opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
    child: AnimatedBuilder(
      animation: scale,
      child: child,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, (top ? -4 : 6) * (1 - scale.value)),
        child: Transform.scale(
          scale: 1 - (top ? 0.08 : 0.06) * (1 - scale.value),
          origin: origin,
          alignment: Alignment.topLeft,
          child: child,
        ),
      ),
    ),
  );
}

class WallpaperMist extends InheritedWidget {
  const WallpaperMist({super.key, required this.active, required super.child});
  final bool active;
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WallpaperMist>()?.active ??
      false;

  @override
  bool updateShouldNotify(WallpaperMist oldWidget) =>
      active != oldWidget.active;
}
