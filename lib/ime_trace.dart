import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Local Debug diagnostics. The log contains timing and counts only.
abstract final class ImeTrace {
  static const enabled = kDebugMode && bool.fromEnvironment('RELINK_TRACE_IME');
  static final _frames = <FrameTiming>[];
  static final _steps = <_ImeStep>[];
  static bool _installed = false;
  static bool _moving = false;
  static int? _started;
  static int _end = 0;
  static var _direction = '';
  static Timer? _flush;

  static void keyboard({
    required bool moving,
    required double bottom,
    required double resting,
    required int nativeTimeUs,
  }) {
    if (!enabled) return;
    if (!_installed) {
      _installed = true;
      SchedulerBinding.instance.addTimingsCallback(_acceptTimings);
    }
    if (moving && !_moving) {
      if (_started != null) _summarize();
      _started = developer.Timeline.now;
      _direction = bottom > resting ? 'moving' : 'opening';
    } else if (!moving && _moving) {
      _direction = bottom > resting ? 'open' : 'close';
      _end = developer.Timeline.now;
      _flush = Timer(const Duration(milliseconds: 420), _summarize);
    }
    _moving = moving;
    if (_started != null) {
      developer.Timeline.instantSync(
        'Relink/IME position',
        arguments: {
          'bottom': bottom,
          'moving': moving,
          'nativeTimeUs': nativeTimeUs,
        },
      );
      _record('inset', 0, bottom.round());
    }
  }

  static void viewport({required double offset, required double height}) {
    if (!enabled || _started == null) return;
    developer.Timeline.instantSync(
      'Relink/message viewport geometry',
      arguments: {'offset': offset, 'height': height},
    );
  }

  static void composer({required double width, required double bottom}) {
    if (!enabled || _started == null) return;
    developer.Timeline.instantSync(
      'Relink/composer geometry',
      arguments: {'width': width, 'bottom': bottom},
    );
  }

  static T measure<T>(String operation, T Function() work, {int count = 0}) {
    if (!enabled || _started == null) return work();
    final start = developer.Timeline.now;
    try {
      return developer.Timeline.timeSync(
        'Relink/$operation',
        work,
        arguments: {'count': count},
      );
    } finally {
      _record(operation, developer.Timeline.now - start, count);
    }
  }

  static void _record(String operation, int micros, int count) {
    if (_steps.length < 1024)
      _steps.add((
        time: developer.Timeline.now,
        name: operation,
        micros: micros,
        count: count,
      ));
  }

  static void _acceptTimings(List<FrameTiming> batch) {
    _frames.addAll(batch);
    if (_frames.length > 480) _frames.removeRange(0, _frames.length - 480);
  }

  static void _summarize() {
    _flush?.cancel();
    final start = _started;
    if (start == null) return;
    final end = _moving ? developer.Timeline.now : _end;
    final relevant = _frames.where((frame) {
      final time = frame.timestampInMicroseconds(FramePhase.vsyncStart);
      return time >= start - 30000 && time <= end + 50000;
    }).toList();
    final slow = [...relevant]
      ..sort((a, b) => b.totalSpan.compareTo(a.totalSpan));
    final counters = <String, ({int calls, int micros, int count})>{};
    var previousMovement = 0;
    var previousInset = 0;
    var longestMovementGap = 0;
    var longestInsetGap = 0;
    for (final step in _steps) {
      final prior = counters[step.name] ?? (calls: 0, micros: 0, count: 0);
      counters[step.name] = (
        calls: prior.calls + 1,
        micros: prior.micros + step.micros,
        count: prior.count + step.count,
      );
      if (step.name == 'message viewport clip') {
        final gap = step.time - previousMovement;
        if (previousMovement != 0 && gap > longestMovementGap)
          longestMovementGap = gap;
        previousMovement = step.time;
      } else if (step.name == 'inset') {
        final gap = step.time - previousInset;
        if (previousInset != 0 && gap > longestInsetGap) longestInsetGap = gap;
        previousInset = step.time;
      }
    }
    debugPrint(
      'RELINK_IME ${jsonEncode({
        'startUs': start,
        'endUs': end,
        'direction': _direction,
        'frames': relevant.length,
        'viewportGapUs': longestMovementGap,
        'insetGapUs': longestInsetGap,
        'work': {
          for (final entry in counters.entries) entry.key: {'calls': entry.value.calls, 'us': entry.value.micros, if (entry.key != 'inset') 'count': entry.value.count},
        },
        'slow': [
          for (final frame in slow.take(4)) {'atUs': frame.timestampInMicroseconds(FramePhase.vsyncStart), 'uiUs': frame.buildDuration.inMicroseconds, 'rasterUs': frame.rasterDuration.inMicroseconds, 'totalUs': frame.totalSpan.inMicroseconds},
        ],
      })}',
    );
    _steps.clear();
    _started = null;
  }
}

typedef _ImeStep = ({int time, String name, int micros, int count});
