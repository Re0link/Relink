import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class AppDiagnostics {
  static const _channel = MethodChannel('app.rp.preview/platform');
  static final _clock = Stopwatch()..start();
  static final _last = <(String, String), int>{};

  static String reason(Object error) => switch (error) {
    TimeoutException() => 'timeout',
    HandshakeException() => 'tls',
    SocketException() => 'socket',
    HttpException() => 'http',
    FileSystemException() => 'storage',
    FormatException() => 'format',
    PlatformException() => 'platform',
    MissingPluginException() => 'missing',
    RangeError() => 'range',
    StateError() => 'state',
    TypeError() => 'type',
    AssertionError() => 'assertion',
    _ => 'other',
  };

  // Retried polls and repeated framework errors must not flood the platform channel.
  static void record(String stage, String code, {int? ms}) {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final now = _clock.elapsedMilliseconds;
    final key = (stage, code);
    final last = _last[key];
    if (last != null && now - last < 5000) return;
    if (_last.length >= 64 && last == null) _last.remove(_last.keys.first);
    _last[key] = now;
    try {
      _channel.invokeMethod<void>('dshClientResult', {
        'stage': stage,
        'code': code,
        if (ms != null) 'ms': ms,
      }).ignore();
    } catch (_) {}
  }
}
