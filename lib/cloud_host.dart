import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:shared_preferences/shared_preferences.dart';
import 'app_diagnostics.dart';
import 'chat_state.dart';
import 'cloud_models.dart';
import 'cloud_login.dart';
import 'cloud_ssh.dart';
import 'dsh_remote.dart';
import 'workspace_location.dart';

class CloudStore extends PreviewStore {
  CloudStore(this.scope);
  final String scope;
  final _storage = SharedPreferencesAsync();
  static const _allowed = {
    'chats',
    'workFolders',
    'workDrafts',
    'workNav',
    'composerDrafts',
    'roleReplyModes',
    'open',
  };
  @override
  Future<Map<String, Object?>> load() async {
    final result = await _storage.getAll(
      allowList: {for (final field in _allowed) '$scope.$field'},
    );
    return {
      for (final e in result.entries)
        e.key.substring(scope.length + 1): e.value,
    };
  }

  @override
  Future<void> save(Map<String, Object?> changed) async {
    for (final e in changed.entries) {
      if (_allowed.contains(e.key) && e.value is String)
        await _storage.setString('$scope.${e.key}', e.value as String);
    }
  }
}

class CloudHosts extends ValueNotifier<CloudLink?> {
  CloudHosts._(this.parent) : super(null) {
    parent.closeCloud = dispose;
  }
  static final _hosts = Expando<CloudHosts>();
  static CloudHosts of(ChatState parent) =>
      _hosts[parent] ??= CloudHosts._(parent);
  final ChatState parent;
  bool _closed = false, _busy = false;
  CloudLink? forRole(String role) =>
      value?.owner == parent.existingRoleId(role) ? value : null;
  Future<bool> connect(
    String role,
    CloudEndpoint endpoint,
    String password,
    String? key,
    Future<bool> Function(String) trust,
    void Function(String) progress, {
    CloudLogin? savedLogin,
  }) async {
    if (_busy || value != null || parent.cloudOrigin != null)
      throw const CloudFailure('请先断开当前云主机');
    final local = parent.localDshConnection;
    if (local == null) throw const CloudFailure('本机模型服务尚未就绪，请稍后重试');
    final owner = parent.roleIdFor(role);
    final prefs = SharedPreferencesAsync();
    final pin = 'ssh.pin.${endpoint.id}';
    _busy = true;
    CloudTunnel? tunnel;
    ChatState? chat;
    CloudLink? link;
    final timer = Stopwatch()..start();
    var stage = 'cloudLogin';
    void track(String next) {
      stage = next;
      AppDiagnostics.record(
        stage,
        switch (next) {
          'cloudFallback' => 'failed',
          'cloudReady' => 'ok',
          _ => 'started',
        },
        ms: timer.elapsedMilliseconds,
      );
    }

    try {
      final knownKey = await prefs.getString(pin);
      final reuse = key == null && password.isEmpty ? savedLogin : null;
      final secret = reuse == null
          ? password
          : await reuse.unlock(owner, endpoint, knownKey);
      if (key == null && secret.isEmpty) throw const CloudFailure('请输入 SSH 密码');
      track('cloudBundle');
      final revision = await workspaceChannel.invokeMethod<String>(
        'cloudRevision',
      );
      if (revision == null) throw const CloudFailure('缺少云端安装包');
      tunnel = await CloudTunnel.connect(
        endpoint: endpoint,
        password: secret,
        privateKey: key,
        revision: revision,
        loadBundle: () =>
            workspaceChannel.invokeMethod<Uint8List>('cloudBundle'),
        knownKey: knownKey,
        trust: trust,
        progress: progress,
        diagnostic: track,
      );
      if (_closed || parent.existingRoleId(role) != owner)
        throw const CloudFailure('角色已变更');
      track('cloudSession');
      await prefs.setString(pin, tunnel.fingerprint);
      final loginSaved =
          reuse != null ||
          await CloudLogin.save(
            owner,
            endpoint,
            tunnel.fingerprint,
            key == null ? password : null,
          );
      final origin = 'ssh.${endpoint.id}.$owner';
      final store = CloudStore(origin);
      final saved = await store.load();
      final records = saved['chats'] as String?;
      final chats = records == null
          ? const <Conversation>[]
          : await compute(decodeConversations, records);
      if (_closed || parent.existingRoleId(role) != owner)
        throw const CloudFailure('角色已变更');
      chat = ChatState(
        store,
        cloudOrigin: origin,
        cloudParent: parent,
        saved: {
          'roleReplyModes': jsonEncode({
            role: parent.replyModeForRole(role).name,
          }),
          ...saved,
          'draftRole': role,
          'roleIds': jsonEncode({role: owner}),
          'chatDisplay': parent.displayFor(ReplyMode.assistant).value.encode(),
          'chatDisplayCompanion': parent
              .displayFor(ReplyMode.companion)
              .value
              .encode(),
          'portraitSize': parent.portraitSize.value.toInt().toString(),
          'showChatAvatars': parent.showChatAvatars.value.toString(),
          'customRoles': jsonEncode([
            parent.role(role).copyWith(residence: '').toJson(),
          ]),
          'voiceOutput': parent.voiceOutput.settings.value.encoded,
        },
        chats: [
          for (final row in chats)
            if (row.dshOrigin == origin)
              row.role == role ? row : row.withRecord(role: role),
        ],
      );
      progress('读取云端会话');
      await chat.connectDsh(tunnel.invitation.toString());
      track('cloudSync');
      progress('同步模型和凭证');
      if (_closed || parent.localDshConnection != local)
        throw const CloudFailure('本机服务已变更，请重试');
      link = CloudLink(parent, chat, tunnel, owner, role, endpoint);
      await link.start();
      if (_closed || parent.existingRoleId(role) != owner || link.closed)
        throw const CloudFailure('连接已断开');
      value = link;
      track('cloudReady');
      unawaited(
        tunnel.done.then(
          (_) => _lost(link!),
          onError: (Object _) => _lost(link!),
        ),
      );
      return loginSaved;
    } catch (error) {
      final reason = error is CloudFailure
          ? error.reason
          : AppDiagnostics.reason(error);
      AppDiagnostics.record(stage, reason, ms: timer.elapsedMilliseconds);
      if (link != null) {
        link.close();
      } else {
        chat?.dispose();
        tunnel?.close();
      }
      rethrow;
    } finally {
      _busy = false;
    }
  }

  void _lost(CloudLink link) {
    if (!_closed && value == link) {
      AppDiagnostics.record('cloudLost', 'connection');
      disconnect();
    }
  }

  void disconnect() {
    final link = value;
    value = null;
    link?.close();
  }

  @override
  void dispose() {
    _closed = true;
    value?.close();
    super.dispose();
  }
}

class CloudLink {
  CloudLink(
    this.parent,
    this.chat,
    this.tunnel,
    this.owner,
    this.role,
    this.endpoint,
  ) {
    final prefs = SharedPreferencesAsync();
    final scope = 'ssh.models.${endpoint.id}';
    models = CloudModels(
      chat.dshConnection!,
      load: () => prefs.getString(scope),
      save: (value) => prefs.setString(scope, value),
    );
  }
  final ChatState parent, chat;
  final CloudTunnel tunnel;
  final CloudEndpoint endpoint;
  final String owner, role;
  late final CloudModels models;
  final status = ValueNotifier('已连接');
  bool closed = false, _running = false, _pending = false;
  int _pages = 0;
  DshRemote? _source;
  StreamSubscription<void>? _changes;
  Timer? _batch;
  AppLifecycleListener? _lifecycle;
  CloudApprovalWatch? _approvals;
  Future<void> start() async {
    parent.dshStatus.addListener(_bind);
    parent.voiceOutput.settings.addListener(_schedule);
    _bind();
    _batch?.cancel();
    await _sync();
    if (closed || kIsWeb || defaultTargetPlatform != TargetPlatform.android)
      return;
    final watch = _approvals = CloudApprovalWatch(
      chat.dshConnection!,
      owner,
      (items) => workspaceChannel.invokeMethod<void>('cloudApprovals', {
        'source': chat.cloudOrigin,
        'items': items,
      }),
    );
    _lifecycle = AppLifecycleListener(onHide: watch.start, onShow: watch.stop);
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused)
      watch.start();
  }

  void _bind() {
    final source = parent.localDshConnection;
    if (_source == source) return;
    _source = source;
    _changes?.cancel();
    _changes = source?.modelUpdates.listen((_) => _schedule());
    _schedule();
  }

  // A single save can change settings, credentials and preferences. Never
  // subscribe to chat deltas or composer changes for model synchronization.
  void _schedule() {
    if (closed) return;
    _batch?.cancel();
    _batch = Timer(const Duration(milliseconds: 400), () => _sync().ignore());
  }

  void retrySync() {
    if (!closed && !_running) {
      status.value = '正在同步';
      _sync().ignore();
    }
  }

  Future<void> _sync() async {
    if (closed) return;
    if (_running) {
      _pending = true;
      return;
    }
    _running = true;
    try {
      final voice = parent.voiceOutput.settings.value;
      final source = _source;
      if (source == null) throw const CloudFailure('本机服务尚未就绪');
      await models.sync(source, [for (final p in voice.profiles) p.credential]);
      if (!closed) {
        chat.voiceOutput.settings.value = voice;
        status.value = '已连接';
      }
    } catch (_) {
      if (!closed) status.value = '模型同步失败';
      throw const CloudFailure('模型同步失败，请检查本机服务与云端配置后重试');
    } finally {
      _running = false;
      if (_pending && !closed) {
        _pending = false;
        _schedule();
      }
    }
  }

  Future<WorkFolder> createFolder(String name) async {
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final path = await tunnel.createDirectory(owner, id);
    if (closed) throw const CloudFailure('云主机已断开');
    return chat.addWorkFolder(role, WorkspaceLocation.internal(path, name));
  }

  void attach() => _pages++;
  void detach() {
    if (--_pages == 0 && closed) _dispose();
  }

  void _dispose() {
    chat.dispose();
    status.dispose();
  }

  void close() {
    if (closed) return;
    closed = true;
    _lifecycle?.dispose();
    _approvals?.stop();
    parent.dshStatus.removeListener(_bind);
    parent.voiceOutput.settings.removeListener(_schedule);
    _batch?.cancel();
    _changes?.cancel();
    tunnel.close();
    status.value = '已断开';
    if (_pages == 0) _dispose();
  }
}

// One background long poll per link. Neither chat deltas nor an unchanged
// heartbeat should cross the Android channel or reload an avatar.
class CloudApprovalWatch {
  CloudApprovalWatch(this.remote, this.owner, this.publish);
  final DshRemote remote;
  final String owner;
  final Future<void> Function(List items) publish;
  Completer<void>? _read;
  Timer? _retry;
  bool _sent = false;

  void start() {
    if (_read == null && _retry == null) unawaited(_listen());
  }

  Future<void> _listen() async {
    String? version;
    while (true) {
      final cancel = _read = Completer<void>();
      try {
        final state = await remote.approvalAlerts(
          owner,
          version,
          cancel.future,
        );
        if (cancel.isCompleted) return;
        final items = state['items'];
        final next = state['version'];
        if (next is! String || items is! List) {
          _read = null;
          return;
        }
        if (next == version) continue;
        version = next;
        if (items.isNotEmpty || _sent) {
          _sent = items.isNotEmpty;
          await publish(items);
          if (cancel.isCompleted) return;
        }
      } catch (_) {
        if (cancel.isCompleted) return;
        _read = null;
        _retry = Timer(const Duration(seconds: 10), () {
          _retry = null;
          start();
        });
        return;
      }
    }
  }

  void stop() {
    _retry?.cancel();
    _retry = null;
    _read?.complete();
    _read = null;
    if (_sent) publish(const []).ignore();
    _sent = false;
  }
}
