import 'dart:async';

import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RichFloorLimit {
  static const defaultCount = 5;
  static const maxCount = 12;
  static const _key = 'rich.liveFloorCount';
  static final _value = ValueNotifier(defaultCount);
  static ValueListenable<int> get value => _value;
  static final _initialRead = _read();
  static bool _loaded = false;

  // Share only the in-flight read. A completed Future would keep scheduling
  // later catalog listeners in the first caller's async zone.
  static Future<void> load() => _loaded ? Future.value() : _initialRead;

  static Future<void> _read() async {
    try {
      final saved = await SharedPreferencesAsync().getInt(_key);
      if (saved != null) _value.value = saved.clamp(1, maxCount);
    } on Object {
      return;
    } finally {
      _loaded = true;
    }
  }

  static Future<void> save(int count) async {
    await load();
    final next = count.clamp(1, maxCount);
    if (_value.value == next) return;
    await SharedPreferencesAsync().setInt(_key, next);
    _value.value = next;
  }
}

typedef _Floor = ({
  BuildContext context,
  void Function(bool, bool) onLive,
  bool Function() waiting,
});

class RichFloorViewport {
  RichFloorViewport._(this._position);

  static const _retainedDistance = 96.0;
  static final _viewports = Expando<RichFloorViewport>();
  static RichFloorViewport of(ScrollPosition position) =>
      _viewports[position] ??= RichFloorViewport._(position);

  static void metricsChanged(ScrollPosition position) =>
      _viewports[position]?.schedule();

  // Cache the boundary during the existing visibility pass. A fling only
  // checks this one coordinate, even with thousands of messages above it.
  static double historyOverscroll(ScrollPosition position, double target) {
    final viewport = _viewports[position];
    final stop = viewport?._stop;
    if (stop == null || target >= stop.offset || !stop.floor.waiting())
      return 0;
    return target - stop.offset.clamp(target, position.pixels);
  }

  final ScrollPosition _position;
  ValueChanged<bool>? onWaiting;
  void _reportWait() {
    final boundary = _stop;
    onWaiting?.call(
      boundary != null &&
          boundary.floor.waiting() &&
          _position.pixels <= boundary.offset + .5,
    );
  }

  ({_Floor floor, double offset})? _stop;
  late double _previousPixels;
  bool _towardHistory = false;
  bool get towardHistory =>
      onWaiting != null &&
      _towardHistory &&
      _position.isScrollingNotifier.value;
  final _floors = <_Floor>{};
  final _live = <_Floor>{};
  final _undecided = <_Floor>{};
  bool _scheduled = false;
  double _lower = 0, _upper = 0;

  @visibleForTesting
  int geometryPasses = 0;

  void _onScroll() {
    final pixels = _position.pixels;
    _towardHistory = pixels < _previousPixels;
    _previousPixels = pixels;
    if (pixels > _lower && pixels < _upper) {
      if (_stop != null) _reportWait();
      return;
    }
    schedule();
  }

  VoidCallback register(
    BuildContext context,
    void Function(bool, bool) onLive,
    bool Function() waiting,
  ) {
    final floor = (context: context, onLive: onLive, waiting: waiting);
    if (_floors.isEmpty) {
      _previousPixels = _position.pixels;
      _towardHistory = _position.userScrollDirection == ScrollDirection.forward;
      _position.addListener(_onScroll);
      RichFloorLimit.value.addListener(schedule);
      unawaited(RichFloorLimit.load());
    }
    _floors.add(floor);
    _undecided.add(floor);
    schedule();
    return () {
      if (_stop?.floor == floor) {
        _stop = null;
        schedule();
      }
      _floors.remove(floor);
      _undecided.remove(floor);
      if (_live.remove(floor)) schedule();
      if (_floors.isEmpty) {
        _position.removeListener(_onScroll);
        RichFloorLimit.value.removeListener(schedule);
      }
    };
  }

  void schedule({bool recheckEmpty = false}) {
    if (_scheduled || (_floors.isEmpty && !recheckEmpty)) return;
    _scheduled = true;
    final binding = SchedulerBinding.instance;
    binding.addPostFrameCallback((_) {
      _scheduled = false;
      _update();
    });
    binding.ensureVisualUpdate();
  }

  void _update() {
    // Scroll and resize share one geometry pass over mounted HTML rows only.
    // Existing offscreen views within the edge buffer can reuse spare slots.
    if (_floors.isEmpty) {
      onWaiting?.call(false);
      return;
    }
    assert(() {
      geometryPasses++;
      return true;
    }());
    // For a single mounted card, ordinary scroll deltas translate the same
    // rectangle. Only a visibility boundary, layout or metrics change needs
    // a new transform. Multiple cards may compete for slots on every frame.
    _lower = _upper = 0;
    _stop = null;
    final visible = <(_Floor, int, double?)>[];
    final near = <_Floor>[];
    final scrollingBack = towardHistory;
    for (final floor in _floors) {
      final box = floor.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null) continue;
      final rect = MatrixUtils.transformRect(
        box.getTransformTo(viewport),
        Offset.zero & box.size,
      );
      final bounds = viewport.paintBounds;
      final overlap = bounds.intersect(rect);
      if (_floors.length == 1 &&
          viewport is RenderViewport &&
          viewport.axisDirection == AxisDirection.down &&
          identical(viewport.offset, _position) &&
          rect.width > 0 &&
          rect.height > 0) {
        final start = _position.pixels + rect.top - bounds.bottom;
        final end = _position.pixels + rect.bottom - bounds.top;
        if (!overlap.isEmpty) {
          _lower = start;
          _upper = end;
        } else if (rect.top >= bounds.bottom && !_live.contains(floor)) {
          _lower = double.negativeInfinity;
          _upper = start;
        } else if (rect.bottom <= bounds.top && !_live.contains(floor)) {
          _lower = end;
          _upper = double.infinity;
        }
      }
      if (!overlap.isEmpty) {
        // Group near-equal exposures so a few pixels of scroll do not swap views.
        final exposure = (6 * overlap.height / rect.height).round();
        final inset = viewport is RenderViewport
            ? viewport.anchor * bounds.height
            : 0.0;
        // Leave a small strip below the header for the single history spinner.
        final stop =
            onWaiting != null &&
                (rect.top < inset || scrollingBack || floor.waiting())
            ? _position.pixels + rect.bottom - inset - 36
            : null;
        visible.add((floor, exposure, stop));
      } else if (_live.contains(floor) &&
          rect.bottom > bounds.top - _retainedDistance &&
          rect.top < bounds.bottom + _retainedDistance) {
        near.add(floor);
      }
    }
    final limit = RichFloorLimit.value.value;
    if (visible.length > limit) {
      visible.sort((a, b) {
        final byHeight = b.$2.compareTo(a.$2);
        if (byHeight != 0) return byHeight;
        return (_live.contains(b.$1) ? 1 : 0) - (_live.contains(a.$1) ? 1 : 0);
      });
    }
    final next = {for (final (floor, _, _) in visible.take(limit)) floor};
    next.addAll(near.take(limit - next.length));
    for (final floor in _live.difference(next)) {
      floor.onLive(false, false);
    }
    for (final floor in _undecided.difference(next)) {
      floor.onLive(false, false);
    }
    for (final (floor, _, offset) in visible.take(limit)) {
      if (!_live.contains(floor)) floor.onLive(true, offset != null);
      if (offset != null &&
          floor.waiting() &&
          (_stop == null || offset > _stop!.offset)) {
        _stop = (floor: floor, offset: offset);
      }
    }
    _reportWait();
    _live
      ..clear()
      ..addAll(next);
    _undecided.clear();
  }
}

class RichFloorLayout extends SingleChildRenderObjectWidget {
  const RichFloorLayout({
    super.key,
    required this.onLayout,
    required super.child,
  });
  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _FloorLayout(onLayout);

  @override
  void updateRenderObject(BuildContext context, _FloorLayout renderObject) {
    renderObject.onLayout = onLayout;
  }
}

class _FloorLayout extends RenderProxyBox {
  _FloorLayout(this.onLayout);
  VoidCallback onLayout;

  @override
  void performLayout() {
    super.performLayout();
    onLayout();
  }
}
