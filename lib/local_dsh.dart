part of 'chat_state.dart';

enum LocalService {
  idle,
  starting,
  slow,
  connected,
  reconnecting,
  restarting,
  repairing,
  startFailed,
  disconnected,
  retryFailed,
  restartFailed,
  repairFailed,
  storage,
  files,
  unsupported,
  package,
  timeout;

  bool get busy => switch (this) {
    starting || slow || reconnecting || restarting || repairing => true,
    _ => false,
  };
  bool get failed => !busy && this != idle && this != connected;
}

enum LocalAction { start, reconnect, retry, restart, repair }

class _LocalAttempt {
  _LocalAttempt(this.action);
  final LocalAction action;
  final clock = Stopwatch()..start();
  String stage = 'invite';

  Future<Uri> invite() async {
    final address = await _platform.invokeMethod<String>('startDsh', {
      'action': action.name,
    });
    stage = 'handshake';
    final uri = Uri.tryParse(address ?? '');
    if (uri == null || uri.host != '127.0.0.1' || uri.path != '/connect') {
      throw const DshRemoteError('connection', '本机服务没有提供连接地址');
    }
    return uri;
  }

  void finish([Object? error]) {
    if (stage == 'invite') return;
    final code = switch (error) {
      null => 'ok',
      TimeoutException() => 'timeout',
      SocketException() => 'socket',
      HttpException() => 'http',
      FormatException() => 'format',
      DshRemoteError() => 'connection',
      _ => 'other',
    };
    _platform.invokeMethod<void>('dshClientResult', {
      'stage': error == null ? 'ready' : stage,
      'code': code,
      'ms': clock.elapsedMilliseconds,
    }).ignore();
  }
}

extension LocalDshRecovery on ChatState {
  bool get _remoteIsLocal => _remote == null || _managedConnection;

  Future<String?> recoverLocalDsh(LocalAction action) async {
    if (_disposed || !localDshEnabled || !_remoteIsLocal) return '当前未使用本机服务';
    if (_connecting || _resumingDsh || _service.value.busy) return '正在连接本机服务';
    if (action != LocalAction.reconnect &&
        (_reply != null ||
            _rewritingDsh ||
            _changingModel ||
            _changingPermission ||
            _submittingAttachment ||
            _deleting.isNotEmpty ||
            _deletingRole != null ||
            _dshPreparing != 0)) {
      return '请等当前任务结束后再试';
    }

    final attempt = _LocalAttempt(action);
    final remote = _remote;
    final previous = _service.value;
    final priorStatus = _dshStatus.value;
    _exitWhileConnecting = false;
    _service.value = switch (action) {
      LocalAction.start => LocalService.starting,
      LocalAction.restart => LocalService.restarting,
      LocalAction.repair => LocalService.repairing,
      _ => LocalService.reconnecting,
    };
    // Only cold starts that cross the threshold update the banner. Healthy
    // resume checks never run a timer or rebind a chat (dsh_resume_test).
    if (action == LocalAction.start) {
      _slowStart = Timer(const Duration(seconds: 3), () {
        if (!_disposed && _service.value == LocalService.starting) {
          _service.value = LocalService.slow;
        }
      });
    }
    try {
      if (remote == null) {
        await _connectDsh(attempt.invite, attempt: attempt);
      } else {
        _resumingDsh = true;
        remote.pausePolling();
        _dshStatus.value = DshHostStatus.starting;
        _preparedDshDraft = null;
        if (action == LocalAction.reconnect) _hostGeneration.value++;
        final uri = await attempt.invite();
        if (_disposed) return null;
        if (action != LocalAction.reconnect) _hostGeneration.value++;
        await remote.reconnect(uri);
        if (_disposed) return null;
        _dshStatus.value = DshHostStatus.connected;
      }
      if (_disposed) return null;
      if (action != LocalAction.reconnect) _lastAutomaticRestart = null;
      attempt.finish();
      _service.value = LocalService.connected;
    } catch (error) {
      if (_disposed) return null;
      attempt.finish(error);
      if (error is PlatformException && error.code == 'dsh_busy') {
        _dshStatus.value = priorStatus;
        _service.value = previous;
        return '请等当前任务结束后再试';
      }
      _dshStatus.value = DshHostStatus.failed;
      _service.value = switch (error is PlatformException ? error.code : null) {
        'dsh_storage' => LocalService.storage,
        'dsh_abi' => LocalService.unsupported,
        'dsh_package' => LocalService.package,
        'dsh_files' => LocalService.files,
        'dsh_timeout' => LocalService.timeout,
        _ => switch (action) {
          LocalAction.start => LocalService.startFailed,
          LocalAction.reconnect => LocalService.disconnected,
          LocalAction.retry => LocalService.retryFailed,
          LocalAction.restart => LocalService.restartFailed,
          LocalAction.repair => LocalService.repairFailed,
        },
      };
    } finally {
      _slowStart?.cancel();
      _slowStart = null;
      _resumingDsh = false;
      if (!_disposed &&
          _service.value == LocalService.connected &&
          !_dshInBackground) {
        _remote?.resumePolling();
        if (_companionQueues.isNotEmpty) scheduleMicrotask(_drainCompanion);
        if (_exitWhileConnecting) unawaited(localDshExited());
      }
    }
    return null;
  }
}
