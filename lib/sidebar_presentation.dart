import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'companion_chrome.dart';
import 'controls.dart' show RelinkColors;

class _PanelSpring extends Curve {
  const _PanelSpring();
  @override
  double transformInternal(double t) {
    final x = math.sqrt(1500) * .30 * t;
    return 1 - (1 + x) * math.exp(-x);
  }
}

class PushSidebar extends StatefulWidget {
  const PushSidebar({
    super.key,
    required this.panel,
    required this.child,
    this.canOpen,
    this.onOpen,
    this.onBack,
    this.width = 276,
    this.radius = 44,
    this.overlap = 2,
  });
  final Widget Function(VoidCallback close, ValueChanged<VoidCallback> leave)
  panel;
  final Widget child;
  final bool Function()? canOpen, onBack;
  final VoidCallback? onOpen;
  final double width, radius, overlap;
  static void open(BuildContext context) =>
      context.findAncestorStateOfType<PushSidebarState>()?.settle(true);
  @override
  State<PushSidebar> createState() => PushSidebarState();
}

class PushSidebarState extends State<PushSidebar>
    with SingleTickerProviderStateMixin {
  late final slide = AnimationController(vsync: this);
  bool active = false;
  double travel = 276;
  static const _openDistance = .45;
  static const _closeDistance = .20;
  static const _flingWidthsPerSecond = .60;
  bool? _dragFromOpen;
  Duration? _lastMove;
  double _lastVelocity = 0;

  bool get _pastThreshold => _dragFromOpen == true
      ? slide.value <= 1 - _closeDistance
      : slide.value >= _openDistance;

  void _startDrag(DragStartDetails details) {
    _dragFromOpen = active;
    _lastMove = details.sourceTimeStamp;
    _lastVelocity = 0;
  }

  void _move(DragUpdateDetails details) {
    final dx = details.delta.dx;
    if (!active && (dx <= 0 || widget.canOpen?.call() == false)) return;
    beginPanel();
    // Short closing flicks may have too few samples for the fling tracker.
    // Only keep the latest horizontal delta; the panel and chat stay cached.
    if (_dragFromOpen == true) {
      final previous = _lastMove;
      final now = details.sourceTimeStamp;
      _lastMove = now;
      final micros = now != null && previous != null
          ? now.inMicroseconds - previous.inMicroseconds
          : 0;
      _lastVelocity = micros > 0
          ? dx * Duration.microsecondsPerSecond / micros
          : 0;
    }
    final crossed = _pastThreshold;
    slide.value += dx / travel;
    if (crossed != _pastThreshold) TouchCue.threshold.play();
  }

  void _endDrag(DragEndDetails details) {
    final closing = _dragFromOpen;
    if (closing == null) return;
    final velocity = details.primaryVelocity ?? 0;
    final speed = travel * _flingWidthsPerSecond;
    final fling = closing
        ? velocity <= -speed || _lastVelocity <= -speed
        : velocity >= speed;
    final change = _pastThreshold || fling;
    _dragFromOpen = null;
    if (active) settle(closing ? !change : change, gesture: true);
  }

  void _cancelDrag() {
    final wasOpen = _dragFromOpen;
    _dragFromOpen = null;
    if (wasOpen != null && active) settle(wasOpen);
  }

  @override
  void dispose() {
    slide.dispose();
    super.dispose();
  }

  void beginPanel() {
    if (active) return;
    widget.onOpen?.call();
    setState(() => active = true);
  }

  Future<void> settle(
    bool open, {
    bool gesture = false,
    VoidCallback? after,
  }) async {
    if (open && !active && widget.canOpen?.call() == false) return;
    if (open) beginPanel();
    if (gesture) {
      TouchCue.complete.play();
    } else if (open) {
      TouchCue.tap.play();
    }
    final duration = Duration(
      milliseconds: context.reducedMotion
          ? 0
          : open
          ? 320
          : 250,
    );
    try {
      await slide
          .animateTo(
            open ? 1 : 0,
            duration: duration,
            curve: open ? const _PanelSpring() : Curves.fastOutSlowIn,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (!open && mounted) {
      setState(() => active = false);
      after?.call();
    }
  }

  void close() => settle(false);
  void back() {
    if (widget.onBack?.call() != true) close();
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    travel = (MediaQuery.sizeOf(context).width - 44)
        .clamp(1.0, widget.width)
        .toDouble();
    // Drag frames move only the clipped layer. Neither the conversation nor
    // its menu is rebuilt or captured while the finger moves.
    final foreground = AnimatedBuilder(
      animation: slide,
      child: RepaintBoundary(child: widget.child),
      builder: (_, child) {
        final p = slide.value;
        final radius = BorderRadius.circular(p * widget.radius);
        return Transform.translate(
          key: const ValueKey('sidebar-foreground'),
          offset: Offset(travel * p, 0),
          child: ClipRRect(
            borderRadius: radius,
            clipBehavior: active ? Clip.antiAlias : Clip.none,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeSemantics(
                  excluding: active,
                  child: ExcludeFocus(
                    excluding: active,
                    child: AbsorbPointer(absorbing: active, child: child),
                  ),
                ),
                if (active)
                  GestureDetector(
                    onTap: close,
                    child: ColoredBox(
                      color: (c.dark ? Colors.white : Colors.black).withValues(
                        alpha: p * (c.dark ? .08 : .16),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    return PopScope(
      canPop: !active,
      onPopInvokedWithResult: (did, _) {
        if (!did && active) back();
      },
      child: CallbackShortcuts(
        bindings: {
          if (active) const SingleActivator(LogicalKeyboardKey.escape): back,
        },
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: _startDrag,
          onHorizontalDragUpdate: _move,
          onHorizontalDragCancel: _cancelDrag,
          onHorizontalDragEnd: _endDrag,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (active && widget.overlap == 0) ColoredBox(color: c.bg),
              if (active)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: travel + widget.overlap,
                  child: RepaintBoundary(
                    child: Focus(
                      autofocus: true,
                      child: widget.panel(
                        close,
                        (action) => settle(false, after: action),
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                key: const ValueKey('front-shell'),
                child: foreground,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
