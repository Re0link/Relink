part of 'dsh_remote.dart';

class _DshRemoteStreamMux {
  _DshRemoteStreamMux(this.transport);

  final _DshTransport transport;
  final _streams = <String, StreamController<Map<String, Object?>>>{};
  Future<WebSocket>? _opening;
  WebSocket? _socket;
  bool _disposed = false;

  Stream<Map<String, Object?>> watch(String id, String endpoint) {
    late final StreamController<Map<String, Object?>> controller;
    controller = StreamController(
      onListen: () {
        _streams[id] = controller;
        unawaited(_open(id, endpoint));
      },
      onCancel: () {
        if (_streams.remove(id) != null) {
          _socket?.add(jsonEncode({'type': 'cancel', 'streamId': id}));
        }
      },
    );
    return controller.stream;
  }

  Future<void> _open(String id, String endpoint) async {
    try {
      if (_disposed) throw const DshRemoteError('connection', 'DSH 连接已关闭');
      final socket = _socket ?? await (_opening ??= _connect());
      if (!_streams.containsKey(id)) return;
      socket.add(
        jsonEncode({
          'type': 'open',
          'streamId': id,
          'endpoint': endpoint,
          'payload': {'args': <String, Object?>{}},
        }),
      );
    } catch (error, stack) {
      _finish(id, error, stack);
    }
  }

  Future<WebSocket> _connect() async {
    final uri = transport.origin.replace(
      scheme: transport.origin.scheme == 'https' ? 'wss' : 'ws',
      path: '/api/remote.mux',
    );
    try {
      final socket = await WebSocket.connect(
        uri.toString(),
        headers: transport.headers,
        customClient: transport.http,
      ).timeout(DshRemote._connectTimeout);
      if (_disposed) {
        unawaited(socket.close());
        throw const DshRemoteError('connection', 'DSH 连接已关闭');
      }
      _socket = socket;
      socket.listen(
        (message) => _receive(socket, message),
        onError: (Object error, StackTrace stack) =>
            _lost(socket, error, stack),
        onDone: () =>
            _lost(socket, const DshRemoteError('connection', 'DSH 连接已关闭')),
      );
      return socket;
    } catch (error) {
      if (!_disposed) DshRemote._reportFailure('stream', error);
      rethrow;
    } finally {
      _opening = null;
    }
  }

  void _receive(WebSocket socket, Object? message) {
    if (!identical(socket, _socket)) return;
    try {
      final frame = _decode(message as String);
      final id = frame['streamId'] as String?;
      final controller = _streams[id];
      if (id == null || controller == null) return;
      switch (frame['type']) {
        case 'item':
          controller.add(frame['value'] as Map<String, Object?>);
        case 'end':
          _finish(id);
        case 'error':
          final error = DshRemoteError.fromJson(frame['error']);
          DshRemote._reportFailure('stream', error);
          _finish(id, error);
      }
    } catch (error, stack) {
      _lost(socket, error, stack);
    }
  }

  void _finish(String id, [Object? error, StackTrace? stack]) {
    final controller = _streams.remove(id);
    if (controller == null) return;
    if (error != null) controller.addError(error, stack);
    unawaited(controller.close());
  }

  void _lost(WebSocket socket, Object error, [StackTrace? stack]) {
    if (!identical(_socket, socket)) return;
    if (!_disposed && _streams.isNotEmpty) DshRemote._reportFailure('stream', error);
    _socket = null;
    unawaited(socket.close());
    for (final id in _streams.keys.toList()) {
      _finish(id, error, stack);
    }
  }

  void dispose() {
    _disposed = true;
    if (_socket case final socket?) {
      _lost(socket, const DshRemoteError('connection', 'DSH 连接已关闭'));
    }
  }
}
