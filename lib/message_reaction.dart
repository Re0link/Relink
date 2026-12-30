import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'companion_chrome.dart';
import 'controls.dart';
import 'dsh_chat.dart' show MessageReaction;

class MessageReactionAnchor extends StatelessWidget {
  const MessageReactionAnchor(this.source, {required this.child, super.key});

  final ValueListenable<MessageReaction?> source;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.bottomRight,
    clipBehavior: Clip.none,
    children: [
      child,
      // Only the bubble sizes the row. The badge and sparks paint into
      // the existing gap, even when a reaction arrives during a reply.
      Positioned(
        right: 6,
        bottom: -19,
        width: 34,
        height: 30,
        child: IgnorePointer(child: _Badge(source)),
      ),
    ],
  );
}

class _Badge extends StatefulWidget {
  const _Badge(this.source);
  final ValueListenable<MessageReaction?> source;

  @override
  State<_Badge> createState() => _BadgeState();
}

class _BadgeState extends State<_Badge> with SingleTickerProviderStateMixin {
  AnimationController? _pop;

  @override
  void initState() {
    super.initState();
    widget.source.addListener(_changed);
  }

  @override
  void didUpdateWidget(_Badge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source == oldWidget.source) return;
    oldWidget.source.removeListener(_changed);
    widget.source.addListener(_changed);
    _pop?.value = 1;
  }

  // Only a live change to this mounted bubble can trigger feedback.
  // Opening history, scrolling back and changing themes stay silent.
  void _changed() {
    if (widget.source.value?.live == true &&
        TickerMode.valuesOf(context).enabled) {
      unawaited(TouchCue.tap.play());
      if (!context.reducedMotion) {
        (_pop ??= AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 440),
        )).forward(from: 0);
      } else {
        _pop?.value = 1;
      }
    } else {
      _pop?.value = 1;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.source.removeListener(_changed);
    _pop?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final emoji = widget.source.value?.emoji;
    if (emoji == null) return const SizedBox.shrink();
    final pop = _pop;
    final badge = DecoratedBox(
      key: const ValueKey('message-reaction'),
      decoration: BoxDecoration(
        color: Color(context.dark ? 0xff1f1f21 : 0xffe9eaec),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Color(context.dark ? 0xff060606 : 0xfffcfcfc),
          width: 2,
        ),
      ),
      child: SizedBox(
        width: 34,
        height: 30,
        child: Center(
          child: Text(
            emoji,
            semanticsLabel: uiLabel(context, '回应 {0}', [emoji]),
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 17, height: 1),
          ),
        ),
      ),
    );
    if (pop == null) return badge;
    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Positioned(
          left: -27,
          top: -29,
          width: 88,
          height: 88,
          child: RepaintBoundary(child: CustomPaint(painter: _Sparkles(pop))),
        ),
        Flow(
          delegate: _BadgePop(pop),
          clipBehavior: Clip.none,
          children: [badge],
        ),
      ],
    );
  }
}

// A widget transition here dirties the surrounding LayoutBuilder on each
// tick. Drive both effects directly from paint (test: message reaction lands).
class _BadgePop extends FlowDelegate {
  _BadgePop(this.progress) : super(repaint: progress);
  final Animation<double> progress;
  static const curve = Interval(0, 0.64, curve: Curves.easeOutBack);

  @override
  void paintChildren(FlowPaintingContext context) {
    final scale = curve.transform(progress.value);
    context.paintChild(
      0,
      transform: Matrix4.identity()
        ..translateByDouble(context.size.width * (1 - scale) / 2, 0, 0, 1)
        ..scaleByDouble(scale, scale, 1, 1),
    );
  }

  @override
  bool shouldRepaint(_BadgePop oldDelegate) => oldDelegate.progress != progress;
}

class _Sparkles extends CustomPainter {
  _Sparkles(this.progress) : super(repaint: progress);
  final Animation<double> progress;
  static const rays = [
    Offset(-29, -13),
    Offset(-9, -18),
    Offset(21, -24),
    Offset(32, 4),
    Offset(12, 29),
    Offset(-23, 23),
  ];

  static final star = Path()
    ..moveTo(0, -5)
    ..quadraticBezierTo(0.8, -0.8, 4.2, 0)
    ..quadraticBezierTo(0.8, 0.8, 0, 5)
    ..quadraticBezierTo(-0.8, 0.8, -4.2, 0)
    ..quadraticBezierTo(-0.8, -0.8, 0, -5)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    if (t <= 0 || t >= 1) return;
    final radius = 0.36 + 0.64 * Curves.easeOutCubic.transform(t);
    final glow = math.sin(t * math.pi);
    final ink = Paint();
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    for (var i = 0; i < rays.length; i++) {
      final p = rays[i] * radius;
      ink.color = (i.isEven ? const Color(0xffffb539) : const Color(0xff73baff))
          .withValues(alpha: glow);
      if (i.isEven) {
        canvas.save();
        canvas.translate(p.dx, p.dy);
        canvas.scale(glow);
        canvas.drawPath(star, ink);
        canvas.restore();
      } else {
        canvas.drawCircle(p, 1.9 * glow, ink);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Sparkles oldDelegate) => oldDelegate.progress != progress;
}
