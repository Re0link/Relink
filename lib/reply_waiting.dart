import 'app_language.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';

class ReplyArrival extends StatefulWidget {
  const ReplyArrival({super.key, required this.animate, required this.child});

  final bool animate;
  final Widget child;

  @override
  State<ReplyArrival> createState() => _ReplyArrivalState();
}

class _ReplyArrivalState extends State<ReplyArrival> {
  late final _animate = widget.animate && !context.reducedMotion;

  @override
  Widget build(BuildContext context) => _animate
      ? TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: context.reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: const Cubic(.22, 1, .36, 1),
          builder: (_, value, child) => Transform.translate(
            offset: Offset(0, 6 * (1 - value)),
            child: Opacity(opacity: value, child: child),
          ),
          child: widget.child,
        )
      : widget.child;
}

class ReplyWaiting extends StatefulWidget {
  const ReplyWaiting({super.key, required this.height});

  final double height;

  @override
  State<ReplyWaiting> createState() => _ReplyWaitingState();
}

class _ReplyWaitingState extends State<ReplyWaiting>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reducedMotion) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    key: const ValueKey('reply-waiting'),
    label: uiLabel(context, '正在等待回复'),
    child: SizedBox(
      height: widget.height,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: RepaintBoundary(
          child: CustomPaint(
            size: const Size(27, 22),
            painter: _ReplyDots(
              _pulse,
              context.secondaryText,
              still: context.reducedMotion,
            ),
          ),
        ),
      ),
    ),
  );
}

class _ReplyDots extends CustomPainter {
  _ReplyDots(this.phase, this.color, {required this.still})
    : super(repaint: phase);

  final Animation<double> phase;
  final Color color;
  final bool still;
  final _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    for (var index = 0; index < 3; index++) {
      final step = (phase.value - index / 15) % 1;
      final bright =
          (1 - step * 3).clamp(0.0, 1.0) + (step * 3 - 2).clamp(0.0, 1.0);
      _paint.color = color.withValues(alpha: still ? .65 : .30 + .70 * bright);
      canvas.drawCircle(Offset(3 + index * 10.5, size.height / 2), 3, _paint);
    }
  }

  @override
  bool shouldRepaint(_ReplyDots oldDelegate) =>
      phase != oldDelegate.phase ||
      color != oldDelegate.color ||
      still != oldDelegate.still;
}
