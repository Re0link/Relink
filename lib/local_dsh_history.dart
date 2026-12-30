import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'dsh_chat.dart' show DshJson;

class LocalDshHistory {
  static const _platform = MethodChannel('app.rp.preview/platform');
  static const _batchSize = 4;
  static const _cachedPages = 8;
  final _pages = <String, Future<DshJson?>>{};
  final _queued = <String, Completer<DshJson?>>{};
  bool _draining = false;

  Future<DshJson?>? existing(String session) => _pages[session];

  void clearCompleted() =>
      _pages.removeWhere((session, _) => !_queued.containsKey(session));

  Future<DshJson?> read(String session) => _pages.putIfAbsent(session, () {
    final result = _queued.putIfAbsent(session, Completer<DshJson?>.new);
    if (!_draining) {
      _draining = true;
      scheduleMicrotask(_drain);
    }
    return result.future;
  });

  Future<void> _drain() async {
    // The first viewport, lazy rows and an open chat share the pending page.
    // Only sessions requested by those entry points are read.
    while (_queued.isNotEmpty) {
      final batch = _queued.entries.take(_batchSize).toList();
      List<DshJson?> snapshots = const [];
      try {
        final raw = await _platform.invokeMethod<String>(
          'readLocalDshHistory',
          batch.map((entry) => entry.key).toList(),
        );
        if (raw != null) snapshots = await compute(_decodeSnapshots, raw);
      } catch (_) {
        // The live history reader can still serve this page.
      }
      for (final (index, entry) in batch.indexed) {
        _queued.remove(entry.key);
        final snapshot = snapshots.elementAtOrNull(index);
        if (snapshot == null) _pages.remove(entry.key);
        entry.value.complete(snapshot);
      }
      while (_pages.length > _cachedPages) {
        final completed = _pages.keys
            .where((session) => !_queued.containsKey(session))
            .firstOrNull;
        if (completed == null) break;
        _pages.remove(completed);
      }
    }
    _draining = false;
  }
}

List<DshJson?> _decodeSnapshots(String raw) =>
    List<DshJson?>.from(jsonDecode(raw) as List);
