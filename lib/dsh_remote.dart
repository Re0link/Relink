import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'app_diagnostics.dart';
import 'chat_attachment.dart';
import 'dsh_plan.dart';
import 'sticker_message.dart';

part 'dsh_remote_stream.dart';

const traceDsh = kDebugMode && bool.fromEnvironment('RELINK_TRACE_DSH');
const dshCompanionRequestPrefix = 'relink-companion:';

typedef DshPermissionOption = ({String id, String name});
typedef DshPermissionCatalog = ({
  String defaultId,
  List<DshPermissionOption> options,
});
typedef DshChatPermissions = ({
  String current,
  List<DshPermissionOption> options,
});

typedef VoiceStatus = ({String phase, int bytes, int total});

extension VoiceReadiness on VoiceStatus {
  bool get ready =>
      phase == 'ready' || phase == 'standby' || phase == 'cloud-ready';
  bool get preparing => const {
    'checking',
    'downloading',
    'loading',
    'waking',
    'cancelling',
  }.contains(phase);
}

/// Client for the DSH Host Remote API. The Host owns Agent, sessions and settings.
class DshRemote {
  DshRemote._(this._transport);

  static const _connectTimeout = Duration(seconds: 12);
  static const _requestTimeout = Duration(seconds: 30);

  _DshTransport _transport;
  HttpClient? _pollHttp;
  _DshRemoteStreamMux? _remoteMux;
  Completer<void> _pollReset = Completer<void>();
  Completer<void>? _pollPaused;
  final _random = Random.secure();
  bool _closed = false;
  bool _followingFrames = false;
  int? _scheduledFrame;
  int _permissionDefaultsRevision = 0;
  Completer<Duration?>? _nextFrame;

  String get origin => _transport.origin.toString();
  Future<void> get pollReset => _pollReset.future;
  int get permissionDefaultsRevision => _permissionDefaultsRevision;
  final _modelUpdates = StreamController<void>.broadcast();
  Stream<void> get modelUpdates => _modelUpdates.stream;
  void _modelsChanged() {
    if (!_closed && _modelUpdates.hasListener) _modelUpdates.add(null);
  }

  static Future<DshRemote> connect(Uri invitation) async =>
      DshRemote._(await _openTransport(invitation));

  static Future<_DshTransport> _openTransport(Uri invitation) async {
    final local =
        invitation.host == 'localhost' ||
        (InternetAddress.tryParse(invitation.host)?.isLoopback ?? false);
    if (invitation.host.isEmpty ||
        invitation.userInfo.isNotEmpty ||
        (invitation.scheme != 'https' &&
            !(local && invitation.scheme == 'http'))) {
      throw const DshRemoteError('connection', '请使用 DSH 的 HTTPS 连接地址或本机地址');
    }
    final client = HttpClient()..connectionTimeout = _connectTimeout;
    try {
      final request = await client.getUrl(invitation).timeout(_connectTimeout);
      request.followRedirects = false;
      final response = await request.close().timeout(_connectTimeout);
      final cookies = response.cookies;
      final nativeHandshake =
          invitation.path == '/connect' &&
          response.statusCode == HttpStatus.found &&
          response.headers.value(HttpHeaders.locationHeader) ==
              './api/remote.mux';
      await response.drain<void>().timeout(_connectTimeout);
      if ((!nativeHandshake && response.statusCode != HttpStatus.seeOther) ||
          cookies.isEmpty) {
        throw const DshRemoteError('connection', 'DSH 未授权这个客户端，请使用新的连接地址');
      }
      return _DshTransport(client, Uri.parse(invitation.origin), cookies);
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  void pausePolling() {
    if (_closed || _pollPaused != null) return;
    _pollPaused = Completer<void>();
    _resetPolling();
  }

  void resumePolling() {
    final paused = _pollPaused;
    _pollPaused = null;
    paused?.complete();
  }

  Future<void> reconnect(Uri invitation) async {
    _ensureOpen();
    final next = await _openTransport(invitation);
    if (_closed) {
      next.http.close(force: true);
      throw const DshRemoteError('connection', 'DSH 连接已关闭');
    }
    final previous = _transport;
    _transport = next;
    unawaited(loadReaders());
    _remoteMux?.dispose();
    _remoteMux = null;
    _resetPolling();
    previous.http.close(force: true);
  }

  void _resetPolling() {
    final previous = _pollReset;
    _pollReset = Completer<void>();
    previous.complete();
    _pollHttp?.close(force: true);
    _pollHttp = null;
    if (_scheduledFrame case final id?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(id);
      _scheduledFrame = null;
      _nextFrame?.complete(null);
      _nextFrame = null;
    }
  }

  Future<Map<String, Object?>> deepSeekAccountState() =>
      _call('account/getState', {});

  Future<Map<String,Object?>> pluginSettingsPage(String bundle, String operation, Map<String,Object?> data) =>
    _call('relinkPluginSettings/${Uri.encodeComponent(bundle)}',{'operation':operation,'data':data});

  Future<List<Map<String, Object?>>> pluginBundles() async =>
      ((await _invoke('pluginManager/listBundles', {})) as List)
          .cast<Map<String, Object?>>();

  Stream<Map<String, Object?>> watchMcpServers() =>
      _watchRemote('connectors/watchServers');

  Future<Set<String>> officialConnectorNames() async =>
      ((await _invoke('relinkConnectors/official', {})) as List)
          .cast<String>()
          .toSet();

  Future<void> saveMcpServer(
    Map<String, Object?> draft,
    String revision, {
    String? id,
  }) async {
    await _invoke('connectors/saveServer', {
      'draft': draft,
      'revision': revision,
      if (id != null) 'id': id,
    });
  }

  Future<void> setMcpServerEnabled(
    String id,
    bool enabled,
    String revision,
  ) async {
    await _invoke('connectors/setServerEnabled', {
      'id': id,
      'enabled': enabled,
      'revision': revision,
    });
  }

  Future<void> removeMcpServer(String id, String revision) async {
    await _invoke('connectors/removeServer', {'id': id, 'revision': revision});
  }

  Future<List<Map<String, Object?>>> scanMcpImports() =>
      _readList('connectors/scanImports', {});

  Future<List<Map<String, Object?>>> importMcpServers(
    List<Map<String, String>> picks,
  ) => _readList('connectors/importServers', {'picks': picks});

  Future<Map<String, Object?>> probeMcpServer(String name) => _call(
    'mcpManager/probe',
    {'name': name},
    timeout: const Duration(seconds: 60),
  );

  Stream<Map<String, Object?>> watchConnectorAccounts() =>
      _watchRemote('connectorAccounts/watch');

  Future<String> startConnectorAccountAction(
    String key,
    String operation,
  ) async =>
      (await _invoke('connectorAccounts/start', {
            'key': key,
            'operation': operation,
          }))
          as String;

  Future<void> cancelConnectorAccountAction(String key, String id) async {
    await _invoke('connectorAccounts/cancel', {'key': key, 'id': id});
  }

  Stream<Map<String, Object?>> _watchRemote(String endpoint) {
    _ensureOpen();
    return (_remoteMux ??= _DshRemoteStreamMux(
      _transport,
    )).watch(_id(), endpoint);
  }

  Future<Map<String, Object?>> installPluginBundle(
    String spec, {
    required String requestId,
    String? registry,
    List<String>? approvedBuilds,
  }) => _call('pluginManager/installBundle', {
    'spec': spec,
    'options': {
      'requestId': requestId,
      if (registry != null) 'registry': registry,
      if (approvedBuilds != null) 'approvedBuilds': approvedBuilds,
    },
  }, timeout: const Duration(minutes: 15));

  Future<Map<String, Object?>> cancelPluginInstall(String requestId) =>
      _call('pluginManager/cancelInstall', {'requestId': requestId});

  Future<Map<String, Object?>> setPluginBundleEnabled(
    String name,
    bool enabled,
  ) => _call('pluginManager/setBundleEnabled', {
    'name': name,
    'enabled': enabled,
  });

  Future<Map<String, Object?>> removePluginBundle(String name) =>
      _call('pluginManager/removeBundle', {'name': name});

  Future<Map<String, Object?>> pluginBundleVersions(String name) =>
      _call('pluginManager/listVersions', {'name': name});

  Future<Map<String, Object?>> updatePluginBundle(
    String name,
    String version, {
    String? registry,
  }) => _call('pluginManager/updateBundle', {
    'name': name,
    'version': version,
    if (registry != null) 'options': {'registry': registry},
  }, timeout: const Duration(minutes: 15));

  static const _voiceProvider = 'sensevoice-local';

  Future<Map<String, Object?>> featureStatus(
    String key, {
    bool? enabled,
  }) async {
    final result = await _call('relinkFeatures/status', {
      'key': key,
      if (enabled != null) 'enabled': enabled,
    });
    if (key == 'translation') {
      if (result['enabled'] == true) {
        _translationKeys[this] ??= Object();
      } else {
        _translationKeys[this] = null;
      }
    }
    return result;
  }

  Future<List<String>?> translateReasoning(
    String sessionId,
    List<String> parts,
    String locale,
  ) async {
    if (translationKey == null) return null;
    final result = await _call('relinkFeatures/translate', {
      'sessionId': sessionId,
      'parts': parts,
      'locale': locale,
    }, timeout: const Duration(minutes: 2));
    return (result['translations'] as List?)?.cast<String>();
  }

  Future<Map<String, Object?>> speechCatalog() =>
      _call('speech/catalog', {}, timeout: const Duration(seconds: 4));

  Future<VoiceStatus> voiceStatus() async {
    final catalog = await speechCatalog();
    final id = (catalog['selection'] as Map?)?['providerId'] ?? _voiceProvider;
    for (final provider in catalog['providers'] as List) {
      if (provider['id'] != id) continue;
      if (provider['location'] == 'cloud') {
        return (
          phase: provider['preparation']['phase'] == 'ready'
              ? 'cloud-ready'
              : 'cloud-unavailable',
          bytes: 0,
          total: 0,
        );
      }
      final state = provider['preparation'];
      return (
        phase: state['phase'] as String,
        bytes: state['completedBytes'] as int? ?? 0,
        total: state['totalBytes'] as int? ?? 0,
      );
    }
    throw const DshRemoteError('speech/unavailable', '本机语音插件暂不可用');
  }

  Future<void> prepareVoice() =>
      _invoke('speech/prepare', {'providerId': _voiceProvider});

  Future<void> cancelVoicePreparation() =>
      _invoke('speech/cancelPreparation', {'providerId': _voiceProvider});

  Future<String> transcribeVoice(String audio) async {
    final result = await _call('speech/transcribe', {
      'request': {'audioBase64': audio},
    }, timeout: const Duration(minutes: 2));
    return (result['text'] as String).trim();
  }

  Future<Map<String, Object?>> startDeepSeekSignIn(
    Map<String, Object?> client,
  ) => _call('account/startSignIn', {
    'client': client,
    'callbackOrigin': _transport.origin.toString(),
    'loginSource': 'web',
  });

  Future<Map<String, Object?>> cancelDeepSeekSignIn(String attemptId) =>
      _call('account/cancelSignIn', {'attemptId': attemptId});

  Future<Map<String, Object?>> signOutDeepSeek(Map<String, Object?> client) =>
      _call('account/signOut', {'client': client});

  Future<Map<String, Object?>> deepSeekBalance(Map<String, Object?> client) =>
      _call('account/getBalance', {'client': client});

  Future<void> initializeAccountModel() async {
    await _invoke('models/initializeDefaultModel', {});
  }

  Future<List<Map<String, Object?>>> listSessions() async {
    final result = await _call('session/list', {
      '_request': <String, Object?>{},
    });
    return (result['items'] as List).cast<Map<String, Object?>>();
  }

  final _roleDirectories = <String, Future<String>>{};

  // Chat and creation can open together. Resolve once per role and host,
  // never per draft change. See "creation shares the chat directory".
  Future<String> roleWorkspace(String roleId) {
    _ensureOpen();
    final pending = _roleDirectories[roleId];
    if (pending != null) return pending;
    final result = _call('relinkMemory/workspace', {
      'roleId': roleId,
    }).then((data) => data['directory'] as String);
    _roleDirectories[roleId] = result;
    result.then<void>(
      (_) {},
      onError: (Object error) {
        if (identical(_roleDirectories[roleId], result)) {
          _roleDirectories.remove(roleId);
        }
      },
    );
    return result;
  }

  Future<void> deleteRoleMemory(String roleId) async {
    await _call('relinkMemory/deleteRole', {'roleId': roleId});
    _roleDirectories.remove(roleId);
  }

  Future<String> createSession({
    String? roleId,
    String? agentPreset,
    String? reuseBlank,
    String? cwd,
  }) async {
    if (cwd == null && roleId != null) cwd = await roleWorkspace(roleId);
    final result = await _call('session/create', {
      'request': {
        if (agentPreset != null) 'agentPreset': agentPreset,
        if (reuseBlank != null) 'sessionId': reuseBlank,
        if (cwd != null) 'cwd': cwd,
      },
    });
    return result['sessionId'] as String;
  }

  Future<Map<String, Object?>> readChat(
    String sessionId,
    Map<String, Object?>? cursor, {
    bool prepareDraft = false,
    bool waitForChange = true,
  }) async {
    final reset = pollReset;
    final update = await _call('relinkChat/read', {
      'sessionId': sessionId,
      if (cursor != null) 'cursor': cursor,
      if (prepareDraft) 'prepareDraft': true,
      if (!waitForChange) 'waitForChange': false,
    }, longPoll: true);
    if (update['flutterFrames'] == true &&
        identical(reset, pollReset) &&
        !_followingFrames &&
        !_closed) {
      _followingFrames = true;
      unawaited(_followFrames());
    }
    return update;
  }

  Future<void> _followFrames() async {
    int? ticket;
    Duration? timestamp;
    var retries = 0;
    Future<void>? generation;
    while (!_closed) {
      final reset = pollReset;
      if (!identical(generation, reset)) {
        generation = reset;
        ticket = null;
        timestamp = null;
        retries = 0;
      }
      try {
        final reply = await _call('relinkChat/frame', {
          if (ticket != null) 'ticket': ticket,
          if (timestamp != null) 'timeMicros': timestamp.inMicroseconds,
        }, longPoll: true);
        if (_closed) return;
        if (!identical(reset, pollReset)) continue;
        retries = 0;
        ticket = reply['ticket'] as int?;
        timestamp = null;
        if (ticket == null) continue;

        // One outstanding request for the whole Host, even with several
        // followed chats. It stays idle without demand or while Flutter has
        // suspended frames in the background. Chat reads stay independent.
        final next = Completer<Duration?>();
        _nextFrame = next;
        _scheduledFrame = SchedulerBinding.instance.scheduleFrameCallback((_) {
          _scheduledFrame = null;
          _nextFrame = null;
          final time = SchedulerBinding.instance.currentSystemFrameTimeStamp;
          if (traceDsh) developer.Timeline.instantSync('Relink/DSH frame');
          next.complete(time);
        });
        timestamp = await next.future;
      } catch (error) {
        if (_closed) return;
        if (!identical(reset, pollReset)) continue;
        if (!isDshTransportError(error)) {
          // A later successful chat read can restart the frame connection.
          _followingFrames = false;
          return;
        }
        await waitForDshRetry(reset, retries++);
      }
    }
  }

  Future<void> sendChat(
    String sessionId,
    String text, {
    Map<String, String>? roleContext,
    bool work = false,
    bool steer = false,
    List<String> receipts = const [],
    String? requestId,
    DshModelSelection? modelSelection,
    DshChatModelParameters modelParameters = const {},
  }) async {
    await _call('relinkChat/send', {
      'role': ?roleContext,
      'sessionId': sessionId,
      if (work) 'work': true,
      if (steer) 'steer': true,
      'text': text,
      if (receipts.isNotEmpty) 'receipts': receipts,
      if (requestId != null) 'requestId': requestId,
      if (modelSelection != null) 'modelSelection': modelSelection.toJson(),
      if (modelParameters.isNotEmpty) 'modelParameters': modelParameters,
    });
  }

  Future<void> sendCompanionChat(
    String sessionId,
    List<String> messages, {
    required Map<String, String> roleContext,
    required String requestId,
    bool work = false,
    Map<String, Object>? voiceOutput,
    bool stickers = false,
    bool richMessages = false,
    List<String> receipts = const [],
    DshModelSelection? modelSelection,
    DshChatModelParameters modelParameters = const {},
  }) async {
    await _call('relinkChat/send', {
      'role': roleContext,
      'sessionId': sessionId,
      if (work) 'work': true,
      'requestId': requestId,
      'text': messages.join('\n'),
      if (receipts.isNotEmpty) 'receipts': receipts,
      'companion': {
        'messages': messages,
        if (voiceOutput != null) 'voiceOutput': voiceOutput,
        if (stickers) 'stickers': true,
        if (richMessages) 'richMessages': true,
      },
      if (modelSelection != null) 'modelSelection': modelSelection.toJson(),
      if (modelParameters.isNotEmpty) 'modelParameters': modelParameters,
    });
  }

  Future<Map<String, Object?>> stickerSettings() =>
      _call('relinkStickers/settings', {});

  Future<Map<String, Object?>> stickerCatalog(String roleId) =>
      _call('relinkStickers/catalog', {'roleId': roleId});

  Future<void> setStickerSending(String roleId, bool allow) async {
    await _call('relinkStickers/setSending', {
      'roleId': roleId,
      'allow': allow,
    });
  }

  Future<void> deleteRoleStickers(String roleId) async {
    await _call('relinkStickers/deleteRole', {'roleId': roleId});
  }

  Future<Map<String, Object?>> memorySettings(
    String roleId, {
    DshModelSelection? modelSelection,
  }) => _call('relinkMemory/settings', {
    'roleId': roleId,
    'modelSelection': ?modelSelection?.toJson(),
  });

  Future<Map<String, Object?>> phoneControl({bool? enabled, String? roleId}) =>
      _call(enabled == null ? 'relinkCua/settings' : 'relinkCua/configure', {
        if (roleId != null) 'roleId': roleId,
        if (enabled != null) 'enabled': enabled,
      });

  Future<Map<String, Object?>> configureMemory(
    String roleId,
    Map<String, Object?> patch,
  ) => _call('relinkMemory/configure', {...patch, 'roleId': roleId});

  Future<Map<String, Object?>> memorySummary(String sessionId) =>
      _call('relinkMemory/summary', {'sessionId': sessionId});

  Future<Map<String, Object?>> saveMemoryDocument(
    String roleId,
    int revision,
    List<Map<String, Object?>> pages,
  ) => _call('relinkMemory/document', {
    'roleId': roleId,
    'revision': revision,
    'pages': pages,
  });

  Future<Map<String, Object?>> organizeMemory(
    String sessionId,
    String requestId,
    String? latestInput,
    String roleId, {
    required String roleName,
    required String userName,
  }) => _call('relinkMemory/compact', {
    'roleId': roleId,
    'roleName': roleName,
    'userName': userName,
    'sessionId': sessionId,
    'latestInput': ?latestInput,
    'requestId': requestId,
  }, timeout: const Duration(minutes: 5));

  Future<Map<String, Object?>> memoryArchive(String roleId, String path) =>
      _call('relinkMemory/archive', {'roleId': roleId, 'path': path});

  Future<Map<String, Object?>> memoryCore(String roleId) =>
      _call('relinkMemory/core', {'roleId': roleId});

  Future<Map<String, Object?>> richMessageSettings() =>
      _call('relinkRich/settings', {});

  Future<Object?> richCardTemplate(String id) async =>
      (await _call('relinkRich/template', {'id': id}))['template'];

  Future<Object?> saveRichCardTemplate(Map<String, Object?> template) async =>
      (await _call('relinkRich/saveTemplate', template))['template'];

  Future<Object?> addRichCardTemplate(String id) async =>
      (await _call('relinkRich/addTemplate', {'id': id}))['template'];

  Future<bool> canSeeDrawing(String sessionId, Future<void> cancelled) async {
    try {
      final result = await _call(
        'relinkCoDraw/capability',
        {'sessionId': sessionId},
        timeout: const Duration(seconds: 4),
        cancelled: cancelled,
      );
      return result['image'] == true;
    } on Exception {
      return false;
    }
  }

  Future<Map<String, Object?>> relayDrawing({
    required String sessionId,
    required String role,
    required String description,
    required String note,
    required List<Map<String, Object?>> strokes,
    Uint8List? previewPng,
    Future<void>? cancelled,
  }) => _call(
    'relinkCoDraw/relay',
    {
      'sessionId': sessionId,
      'role': role,
      'description': description,
      'note': note,
      'strokes': strokes,
      if (previewPng != null && previewPng.length <= 128 * 1024)
        'previewPng': base64Encode(previewPng),
    },
    timeout: const Duration(seconds: 48),
    cancelled: cancelled,
  );

  Future<void> hideRichCardTemplate(String id) async {
    await _call('relinkRich/hideTemplate', {'id': id});
  }

  Future<void> setRichCardTemplateActive(
    String id,
    bool active, {
    String? expectedRevision,
  }) async {
    await _call('relinkRich/setTemplateActive', {
      'id': id,
      'active': active,
      'expectedRevision': ?expectedRevision,
    });
  }

  Future<void> setRichMessagesEnabled(bool enabled) async {
    await _call('relinkRich/setEnabled', {'enabled': enabled});
  }

  Future<Object?> resolveRichMessage(
    String sessionId,
    String requestId,
    String id,
  ) async => (await _call('relinkRich/resolve', {
    'sessionId': sessionId,
    'requestId': requestId,
    'id': id,
  }, timeout: const Duration(seconds: 5)))['message'];

  Future<void> setStickersEnabled(bool enabled) async {
    await _call('relinkStickers/setEnabled', {'enabled': enabled});
  }

  Future<Map<String, Object?>> uploadSticker(
    String roleId,
    String filename,
    Stream<List<int>> data, {
    required int byteLength,
    String? folderId,
  }) async {
    _ensureOpen();
    final transport = _transport;
    final url = transport.origin.replace(
      path: '/api/relinkStickers/uploadBinary',
      queryParameters: {
        'roleId': roleId,
        'filename': filename,
        if (folderId != null) 'folderId': folderId,
      },
    );
    final request = await transport.http.postUrl(url).timeout(_connectTimeout);
    request.followRedirects = false;
    transport.headers.forEach(request.headers.set);
    request.headers.contentType = ContentType.binary;
    request.contentLength = byteLength;
    try {
      await request.addStream(data).timeout(const Duration(minutes: 2));
      final response = await request.close().timeout(_requestTimeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_requestTimeout);
      if (response.statusCode != HttpStatus.ok) {
        throw DshRemoteError('http/${response.statusCode}', '表情包上传失败');
      }
      final result = _decode(body);
      if (result['ok'] != true) throw DshRemoteError.fromJson(result['error']);
      return result['value'] as Map<String, Object?>;
    } catch (_) {
      request.abort();
      rethrow;
    }
  }

  Future<Map<String, Object?>> setStickerFolder(
    String roleId,
    String name, {
    String? id,
  }) => _call('relinkStickers/setFolder', {
    'roleId': roleId,
    'name': name,
    if (id != null) 'id': id,
  });

  Future<void> removeStickerFolder(
    String roleId,
    String id, {
    bool withContents = false,
  }) async {
    await _call('relinkStickers/removeFolder', {
      'roleId': roleId,
      'id': id,
      if (withContents) 'withContents': true,
    });
  }

  Future<Map<String, Object?>> renameSticker(
    String roleId,
    String id,
    String name,
  ) => _call('relinkStickers/rename', {
    'roleId': roleId,
    'id': id,
    'name': name,
  });

  Future<Map<String, Object?>> moveSticker(
    String roleId,
    String id,
    String? folderId,
  ) => _call('relinkStickers/move', {
    'roleId': roleId,
    'id': id,
    'folderId': folderId,
  });

  Future<List<Object?>> moveStickers(
    String roleId,
    Iterable<String> ids,
    String? folderId,
  ) async =>
      (await _call('relinkStickers/moveMany', {
            'roleId': roleId,
            'ids': ids.toList(),
            'folderId': folderId,
          }))['items']
          as List;

  Future<void> removeSticker(String roleId, String id) async {
    await _call('relinkStickers/remove', {'roleId': roleId, 'id': id});
  }

  Future<void> removeStickers(String roleId, Iterable<String> ids) async {
    await _call('relinkStickers/removeMany', {
      'roleId': roleId,
      'ids': ids.toList(),
    });
  }

  Future<String?> resolveListedSticker(
    String sessionId,
    String requestId,
    int number,
  ) async => readStickerId(
    (await _call('relinkStickers/resolve', {
      'sessionId': sessionId,
      'requestId': requestId,
      'number': number,
    }, timeout: const Duration(seconds: 5)))['id'],
  );

  Future<bool> resolveSticker(
    String sessionId,
    String requestId,
    String id,
    String proof,
  ) async =>
      (await _call('relinkStickers/resolve', {
        'sessionId': sessionId,
        'requestId': requestId,
        'id': id,
        'proof': proof,
      }, timeout: const Duration(seconds: 5)))['id'] ==
      id;

  ({String url, Map<String, String> headers}) generatedMedia(String id) => (
    url: _transport.origin
        .replace(path: '/api/relinkMedia/resource', queryParameters: {'id': id})
        .toString(),
    headers: _transport.headers.cast<String, String>(),
  );

  // One authenticated GET per explicit /export. Let DSH flush and archive its
  // own history. Never rebuild the timeline or buffer attachments in Dart.
  Future<bool> exportSessionLog(
    String sessionId,
    Future<bool> Function(File archive) save,
  ) async {
    _ensureOpen();
    final transport = _transport;
    final uri = transport.origin.replace(
      path: '/api/session.export',
      queryParameters: {'sessionId': sessionId, 'includeDescendants': 'true'},
    );
    final temp = await Directory.systemTemp.createTemp('relink-log-');
    try {
      final request = await transport.http.getUrl(uri).timeout(_connectTimeout);
      request.followRedirects = false;
      transport.headers.forEach(request.headers.set);
      final response = await request.close().timeout(
        _requestTimeout,
        onTimeout: () {
          request.abort();
          throw TimeoutException('session export');
        },
      );
      if (response.statusCode != HttpStatus.ok ||
          response.headers.contentType?.mimeType != 'application/zip') {
        await response.listen(null).cancel();
        if (response.statusCode == HttpStatus.notFound) {
          throw const DshRemoteError('export/unavailable', '会话日志不可用');
        }
        throw const FormatException();
      }
      final id = sessionId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final file = File('${temp.path}/dsh-session-$id.zip');
      await response.timeout(_requestTimeout).pipe(file.openWrite());

      // DSH writes a ZIP without a comment. Check the end marker before
      // offering a possibly interrupted chunked download to the file picker.
      final reader = await file.open();
      try {
        final length = await reader.length();
        if (length < 22) throw const FormatException();
        await reader.setPosition(length - 22);
        if (!listEquals(await reader.read(4), const [0x50, 0x4b, 5, 6])) {
          throw const FormatException();
        }
      } finally {
        await reader.close();
      }
      return await save(file);
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<Uint8List> generatedBytes(String id, {required bool audio}) async {
    final source = generatedMedia(id);
    final request = await _transport.http
        .getUrl(Uri.parse(source.url))
        .timeout(_connectTimeout);
    request.followRedirects = false;
    source.headers.forEach(request.headers.set);
    final response = await request.close().timeout(_requestTimeout);
    final limit = audio ? 16 << 20 : 32 << 20;
    final types = audio
        ? const {'audio/wav', 'audio/mpeg'}
        : const {
            'image/png',
            'image/jpeg',
            'image/gif',
            'image/webp',
            'image/bmp',
            'image/heic',
          };
    if (response.statusCode != 200 ||
        !types.contains(response.headers.contentType?.mimeType) ||
        response.contentLength > limit) {
      await response.listen(null).cancel();
      throw const FormatException();
    }
    final data = BytesBuilder(copy: false);
    await for (final block in response.timeout(_requestTimeout)) {
      if (data.length + block.length > limit) throw const FormatException();
      data.add(block);
    }
    return data.takeBytes();
  }

  ({String url, Map<String, String> headers}) stickerImage(String id) => (
    url: _transport.origin
        .replace(path: '/api/relinkStickers/image', queryParameters: {'id': id})
        .toString(),
    headers: _transport.headers.cast<String, String>(),
  );

  // Feed the sandbox in bounded chunks. Never send the DSH URL or cookies
  // to a page, or encode an entire animated sticker in one frame.
  Stream<({String mime, Uint8List bytes})> stickerChunks(String id) async* {
    if (readStickerId(id) == null) return;
    final source = stickerImage(id);
    final request = await _transport.http
        .getUrl(Uri.parse(source.url))
        .timeout(_connectTimeout);
    request.followRedirects = false;
    source.headers.forEach(request.headers.set);
    final response = await request.close().timeout(_requestTimeout);
    final mime = response.headers.contentType?.mimeType;
    if (response.statusCode != 200 ||
        mime == null ||
        !const {
          'image/png',
          'image/jpeg',
          'image/gif',
          'image/webp',
          'image/bmp',
        }.contains(mime) ||
        response.contentLength > stickerMaxBytes) {
      await response.listen(null).cancel();
      return;
    }
    var total = 0;
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_requestTimeout)) {
      total += chunk.length;
      if (total > stickerMaxBytes) throw const FormatException();
      buffer.add(chunk);
      if (buffer.length >= 96 * 1024)
        yield (mime: mime, bytes: buffer.takeBytes());
    }
    if (buffer.isNotEmpty) yield (mime: mime, bytes: buffer.takeBytes());
  }

  Future<Uint8List> synthesizeVoice(
    Map<String, Object> profile,
    String text, {
    String? emotion,
    bool readAloud = false,
    Future<void>? cancelled,
  }) async {
    final result = await _call(
      'relinkVoice/synthesize',
      {
        'profile': profile,
        'text': text,
        if (emotion != null) 'emotion': emotion,
        if (readAloud) 'readAloud': true,
      },
      timeout: profile['protocol'] == 'deepseek-tts'
          ? const Duration(minutes: 2) : const Duration(seconds: 25),
      cancelled: cancelled,
    );
    return base64Decode(result['audio'] as String);
  }

  Future<Map<String, Object?>> draftVoices(
    Map<String, Object> profile,
    String apiKey, {
    String? cursor,
  }) => _call('relinkVoice/catalog', {
    'profile': profile,
    'apiKey': apiKey,
    if (cursor != null) 'cursor': cursor,
  }, timeout: const Duration(seconds: 25));

  Future<Uint8List> previewDraftVoice(
    Map<String, Object> profile,
    String apiKey,
    Future<void> cancelled,
  ) async {
    final result = await _call(
      'relinkVoice/synthesize',
      {'profile': profile, 'apiKey': apiKey, 'text': '你好，很高兴见到你。'},
      timeout: const Duration(seconds: 25),
      cancelled: cancelled,
    );
    return base64Decode(result['audio'] as String);
  }

  Future<Map<String, Object?>> listAccountVoices(
    Map<String, Object> profile, {
    String? cursor,
  }) => _call('relinkVoice/catalog', {
    'profile': profile,
    if (cursor != null) 'cursor': cursor,
  }, timeout: const Duration(seconds: 25));

  String newCompanionRequestId() => '$dshCompanionRequestPrefix${_id()}';

  Future<void> answerPhoneChoice(
    String sessionId,
    String id,
    String choice,
  ) async {
    await _call('relinkChat/review', {
      'sessionId': sessionId,
      'id': id,
      'choice': choice,
    });
  }

  Future<String> claimCreator(String sessionId, String id) async =>
      (await _call('relinkChat/review', {
            'sessionId': sessionId,
            'id': id,
            'claim': true,
          }))['token']
          as String;

  Future<void> finishCreator(
    String sessionId,
    String id,
    Map<String, Object?> result, {
    String? token,
  }) async {
    await _call('relinkChat/review', {
      'sessionId': sessionId,
      'id': id,
      'token': ?token,
      'result': result,
    });
  }

  Future<Map<String, Object?>> approvalAlerts(
    String owner,
    String? version,
    Future<void> cancelled,
  ) => _call(
    'relinkChat/approvals',
    {'owner': owner, if (version != null) 'version': version},
    timeout: const Duration(seconds: 35),
    cancelled: cancelled,
  );

  Future<void> answerReview(String sessionId, String id, bool allow) async {
    await _call('relinkChat/review', {
      'sessionId': sessionId,
      'id': id,
      'allow': allow,
    });
  }

  Future<bool> confirmChatInput(String sessionId) async =>
      (await _call('relinkChat/confirmInput', {
        'sessionId': sessionId,
      }))['saved'] ==
      true;

  Future<String> uploadAttachment(String sessionId, ChatAttachment file) async {
    _ensureOpen();
    final bytes = file.bytes!;
    final transport = _transport;
    final url = transport.origin.replace(
      path: '/api/session/uploadFileBinary',
      queryParameters: {
        'sessionId': sessionId,
        'name': file.name,
        if (file.image) 'mediaType': file.mediaType!,
      },
    );
    final request = await transport.http.postUrl(url).timeout(_connectTimeout);
    request.followRedirects = false;
    transport.headers.forEach(request.headers.set);
    request.headers.contentType = ContentType.binary;
    request.contentLength = bytes.length;
    request.add(bytes);
    try {
      final response = await request.close().timeout(_requestTimeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_requestTimeout);
      if (response.statusCode != HttpStatus.ok) {
        throw const DshRemoteError('attachment/upload', '附件上传失败');
      }
      final result = _decode(body);
      if (result['ok'] != true) throw DshRemoteError.fromJson(result['error']);
      return (result['value'] as Map)['receiptId'] as String;
    } catch (_) {
      request.abort();
      rethrow;
    }
  }

  Stream<List<int>> deliveredBytes(String id, {int? size}) async* {
    var offset = 0;
    do {
      final response = await _call('relinkFiles/read', {
        'id': id,
        'offset': offset,
      });
      final total = response['size'] as int;
      if ((size == null && total > 524288) || (size != null && size != total)) {
        throw const FormatException('文件大小不符');
      }
      size = total;
      final data = await compute(base64Decode, response['data'] as String);
      offset += data.length;
      if (offset > total || (data.isEmpty && offset < total)) {
        throw const FormatException('文件不完整');
      }
      yield data;
    } while(offset < size);
  }

  Stream<List<int>> messageBytes(
    String session,
    int seq,
    String requestId,
    int index,
  ) => _originalBytes(
    _transport.origin.replace(
      path: '/api/relinkMessageActions/attachment',
      queryParameters: {
        'sessionId': session,
        'seq': '$seq',
        'requestId': requestId,
        'index': '$index',
      },
    ),
  );

  Stream<List<int>> generatedOriginal(String id) =>
      _originalBytes(Uri.parse(generatedMedia(id).url));

  Stream<List<int>> _originalBytes(Uri uri) async* {
    _ensureOpen();
    final request = await _transport.http.getUrl(uri).timeout(_connectTimeout);
    request.followRedirects = false;
    _transport.headers.forEach(request.headers.set);
    final response = await request.close().timeout(_requestTimeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.listen(null).cancel();
      throw const DshRemoteError('media', '原件不可用');
    }
    yield* response.timeout(_requestTimeout);
  }

  Future<Uint8List> attachmentImage(
    String sessionId,
    ChatAttachment file,
  ) async {
    final result = await _call('session/attachment', {
      'request': {'sessionId': sessionId, 'attachment': file.reference},
    });
    return compute(base64Decode, result['data'] as String);
  }

  Future<
    ({
      String sessionId,
      int previousTurn,
      int? previousInputs,
      String requestId,
    })
  >
  restartMessage(
    String sessionId,
    int seq,
    String? replacement, {
    Map<String, String>? roleContext,
    Map<String, Object>? companion,
    bool work = false,
    List<Object>? attachments,
    DshModelSelection? modelSelection,
    DshChatModelParameters modelParameters = const {},
  }) async {
    final result = await _call('relinkMessageActions/restart', {
      'role': ?roleContext,
      'companion': ?companion,
      'sessionId': sessionId,
      'seq': seq,
      if (work) 'work': true,
      if (replacement != null) 'replacement': replacement,
      if (attachments != null) 'attachments': attachments,
      if (modelSelection != null) 'modelSelection': modelSelection.toJson(),
      if (modelParameters.isNotEmpty) 'modelParameters': modelParameters,
    });
    return (
      sessionId: result['sessionId'] as String,
      previousTurn: result['previousTurn'] as int,
      previousInputs: result['previousInputs'] as int?,
      requestId: result['requestId'] as String,
    );
  }

  Future<String> changeReply(
    String sessionId,
    int seq,
    String requestId,
    String action,
    String expected, {
    int? step,
    List<Map<String, Object?>> earlier = const [],
    String? text,
  }) async {
    final result = await _call('relinkMessageActions/reply', {
      'sessionId': sessionId,
      'seq': seq,
      'requestId': requestId,
      'action': action,
      'expected': expected,
      'step': ?step,
      if (earlier.isNotEmpty) 'earlier': earlier,
      'text': ?text,
    });
    return result['sessionId'] as String;
  }

  Future<void> stopChat(String sessionId) async {
    await _call('relinkChat/stop', {'sessionId': sessionId});
  }

  Future<List<String>> deleteConversation(String sessionId) async {
    final result = await _call('relinkConversation/delete', {
      'sessionId': sessionId,
    });
    return (result['removed'] as List).cast<String>();
  }

  Future<void> loadOlderChat(String sessionId) async {
    await _call('relinkChat/older', {'sessionId': sessionId});
  }

  Future<Map<String, Object?>> mediaCatalog() =>
      _call('relinkMedia/catalog', {});

  Future<void> removeMediaPlatform(String provider, String revision) async {
    await _invoke('relinkMedia/removePlatform', {
      'provider': provider,
      'platformRevision': revision,
    });
  }

  Future<String> imageSettingsPage(String id, String revision) async {
    final result = await _call('relinkMedia/imagePage', {
      'id': id,
      'revision': revision,
    });
    return result['html'] as String;
  }

  Future<void> saveImageProfile(Map<String, Object?> profile) async {
    await _invoke('relinkMedia/saveImage', profile);
    _modelsChanged();
  }

  Future<void> saveVideoProfile(Map<String, Object?> profile) async {
    await _invoke('relinkMedia/saveVideo', profile);
    _modelsChanged();
  }

  Future<Map<String, Object?>> modelCatalog() => _call('models/catalog', {});

  Future<void> selectSessionModel(
    String sessionId,
    DshModelSelection selection,
  ) async {
    await _invoke('session/selectModel', {
      'request': {'sessionId': sessionId, ...selection.toJson()},
    });
  }

  Future<void> confirmDefaultModel(DshModelSelection selection) async {
    // DSH acknowledges the session selection before saving the profile. Read
    // the config here so opening a new chat can use the committed default.
    for (final milliseconds in [0, 60, 140, 300, 650]) {
      if (milliseconds > 0) {
        await Future<void>.delayed(Duration(milliseconds: milliseconds));
      }
      final settings = await _call(
        'settings/describe',
        {},
        timeout: const Duration(seconds: 2),
      );
      final model = (settings['namespaces'] as List? ?? const [])
          .whereType<Map<String, Object?>>()
          .where((namespace) => namespace['ns'] == 'agent-default-model')
          .firstOrNull;
      if (DshModelSelectionJson.read(model?['value']) == selection) {
        _modelsChanged();
        return;
      }
      if (model == null || settings['writable'] != true) break;
    }
    throw const DshRemoteError('model/default', '当前对话已切换，DSH 未确认新的默认模型');
  }

  Future<Map<String, Object?>> toolboxSettings({
    DshModelSelection? modelSelection,
    required bool work,
    required String roleId,
    String? sessionId,
  }) => _call('relinkTools/settings', {
    'modelSelection': ?modelSelection?.toJson(),
    'work': work,
    'roleId': roleId,
    'includeTools': true,
    'sessionId': ?sessionId,
  });

  Future<void> setToolGroup(
    String key,
    bool enabled, {
    DshModelSelection? modelSelection,
    required bool work,
    required String roleId,
  }) async {
    await _call('relinkTools/configure', {
      'modelSelection': ?modelSelection?.toJson(),
      'roleId': roleId,
      'key': key,
      'enabled': enabled,
      'work': work,
    });
  }

  Future<List<Map<String, Object?>>> toolboxCatalog(
    String? sessionId, {
    DshModelSelection? modelSelection,
    required String roleId,
    required bool work,
  }) async {
    final catalog = await _call('relinkTools/catalog', {
      'modelSelection': ?modelSelection?.toJson(),
      'work': work,
      'roleId': roleId,
      if (sessionId != null) 'sessionId': sessionId,
    });
    return (catalog['tools'] as List).cast<Map<String, Object?>>();
  }

  Future<DshPermissionCatalog> permissionCatalog() async {
    final result = await _call('permissionPresets/catalog', {});
    final defaultId = result['defaultPreset'];
    if (defaultId is! String || result['options'] is! List) {
      throw const DshRemoteError('permission/catalog', 'DSH 未提供权限预设');
    }
    return (
      defaultId: defaultId,
      options: [
        for (final option in result['options'] as List)
          if (option case {'value': final String id, 'name': final String name})
            (id: id, name: name),
      ],
    );
  }

  Future<String> sessionPermission(String sessionId) async {
    final projection = await _call('session/projections', {
      'request': {'sessionId': sessionId},
    });
    if (projection case {
      'values': {'permissions': {'currentValue': final String id}},
    }) {
      return id;
    }
    throw const DshRemoteError('permission/projection', '此对话的权限暂不可用');
  }

  Future<void> changeGoal(
    String sessionId,
    SessionGoal goal,
    GoalAction action, {
    String? objective,
  }) async {
    await _call('goals/${action.name}', {
      'agentId': sessionId,
      'ref': {'id': goal.id, 'revision': goal.revision},
      if (action == GoalAction.edit) 'request': {'objective': objective},
    });
  }

  Future<void> selectSessionPermission(String sessionId, String id) async {
    if (id.isEmpty || id.contains(RegExp(r'\r|\n'))) {
      throw const DshRemoteError('permission/invalid', '权限预设无效');
    }
    final change = await _call('commands/execute', {
      'agentId': sessionId,
      'line': '/permission $id',
      'submittedAttachments': <Object?>[],
    });
    if (change case {'result': {'kind': 'success'}}) {
      if (await sessionPermission(sessionId) == id) return;
    }
    throw const DshRemoteError('permission/change', 'DSH 未确认权限变更');
  }

  Future<void> saveDefaultPermission(String id) async {
    if (id == 'auto' || id == 'custom') return;
    final description = await describeSettings();
    final namespaces = (description['namespaces'] as List? ?? const [])
        .whereType<Map<String, Object?>>();
    final permissions = namespaces
        .where((item) => item['ns'] == 'permission')
        .firstOrNull;
    if (permissions?['value'] case {
      'defaultPreset': final String current,
    } when current == id) {
      return;
    }
    if (description['writable'] != true || permissions?['revision'] is! int) {
      throw const DshRemoteError('permission/default', 'DSH 无法保存默认权限');
    }
    await mutateSettings('permission', permissions!['revision'] as int, [
      {
        'op': 'set',
        'path': ['defaultPreset'],
        'value': id,
      },
    ]);
    _permissionDefaultsRevision++;
  }

  Future<Map<String, Object?>> describeSettings() =>
      _call('settings/describe', {});

  Future<Map<String, Object?>> webProviders() => _call('web/listProviders', {});

  Future<List<Map<String, Object?>>> configurableProviders() =>
      _readList('llm/listConfigurableProviders', {});

  Future<List<Map<String, Object?>>> discoverModels(
    Map<String, Object?> draft,
  ) => _readList('relinkModels/discover', draft);

  Future<String> revealModelKey(String provider) async =>
      (await _call('relinkModels/revealKey', {'provider': provider}))['key']
          as String;

  Future<Map<String, Object?>> describeCredentials(List<String> refs) =>
      _call('credentials/describe', {'refs': refs});

  Future<void> putCredential(String ref, String value) async {
    await _invoke('credentials/set', {'ref': ref, 'value': value});
    _modelsChanged();
  }

  Future<void> removeCredential(String ref) async {
    await _invoke('credentials/unset', {'ref': ref});
    _modelsChanged();
  }

  Future<Map<String, Object?>> mutateSettings(
    String namespace,
    int revision,
    List<Map<String, Object?>> operations,
  ) async {
    final result = await _call('settings/mutate', {
    'ns': namespace,
    'expectedRevision': revision,
    'ops': operations,
    });
    if (namespace.startsWith('llm-') || const {'relink-chat-platforms','relink-model-preferences','agent-default-model'}.contains(namespace)) _modelsChanged();
    return result;
  }

  Future<List<Map<String, Object?>>> _readList(
    String method,
    Map<String, Object?> args,
  ) async => (await _invoke(method, args) as List).cast<Map<String, Object?>>();

  Future<Map<String, Object?>> _call(
    String method,
    Map<String, Object?> args, {
    bool longPoll = false,
    Duration timeout = _requestTimeout,
    Future<void>? cancelled,
  }) async =>
      (await _invoke(
            method,
            args,
            longPoll: longPoll,
            timeout: timeout,
            cancelled: cancelled,
          )
          as Map<String, Object?>?) ??
      const {};

  static void _reportFailure(String method, Object error) {
    if (error is DshRemoteError &&
        const {'cancelled', 'poll-reset'}.contains(error.code)) return;
    final stage = switch (method) {
      'relinkChat/send' => 'chatSend',
      'relinkChat/read' => 'chatRead',
      _ => switch (method.split('/').first) {
        'relinkChat' || 'relinkMessageActions' => 'chat',
        'relinkConversation' => 'conversation',
        'session' || 'permission' || 'permissionPresets' => 'session',
        'models' || 'model' || 'llm' || 'relinkModels' => 'model',
        'pluginManager' || 'relinkFeatures' || 'relinkRich' => 'plugin',
        'relinkVoice' || 'audio' => 'voice',
        'relinkCua' => 'phone',
        'relinkMedia' || 'image' || 'relinkStickers' || 'relinkCoDraw' => 'media',
        'relinkFiles' || 'workspace' => 'workspace',
        'account' || 'credentials' => 'account',
        'relinkMemory' => 'memory',
        'settings' => 'settings',
        'relinkTools' || 'mcpManager' || 'connectors' || 'relinkConnectors' || 'connectorAccounts' => 'tool',
        'stream' => 'stream',
        _ => 'rpc',
      },
    };
    final code = switch (error) {
      DshRemoteError(code: 'http/401' || 'http/403') => 'auth',
      DshRemoteError(code: 'http/429') => 'rate',
      DshRemoteError(:final code) when code.startsWith('http/5') => 'server',
      DshRemoteError(:final code) when code.startsWith('http/4') => 'client',
      DshRemoteError(:final code) when const {'timeout', 'protocol', 'connection', 'busy', 'permission'}.contains(code) => code,
      DshRemoteError() => 'failed',
      _ => AppDiagnostics.reason(error),
    };
    AppDiagnostics.record(stage, code);
  }

  Future<Object?> _invoke(
    String method,
    Map<String, Object?> args, {
    bool longPoll = false,
    Duration timeout = _requestTimeout,
    Future<void>? cancelled,
  }) async {
    if (longPoll) {
      final reset = pollReset;
      var paused = _pollPaused;
      while (paused != null) {
        await paused.future;
        paused = _pollPaused;
      }
      if (!identical(reset, pollReset)) {
        throw const DshRemoteError('poll-reset', 'DSH 读取连接已更新');
      }
    }
    _ensureOpen();
    final transport = _transport;
    final reset = longPoll ? pollReset : null;
    var stopped = false;
    try {
      final traceSend = traceDsh && method == 'relinkChat/send';
      if (traceSend) developer.Timeline.instantSync('Relink/DSH submit connect');
      final rpcId = _id();
      // A parked read holds its HTTP socket until the next change. Give reads
      // their own pool so a prepared draft leaves its command socket idle for Send.
      final client = longPoll
          ? (_pollHttp ??= (HttpClient()..connectionTimeout = _connectTimeout))
          : transport.http;
      HttpClientRequest? activeRequest;
      if (cancelled != null) {
        unawaited(
          cancelled.then((_) {
            stopped = true;
            activeRequest?.abort(const DshRemoteError('cancelled', '语音已取消'));
          }),
        );
      }
      final request = await client
          .postUrl(transport.origin.resolve('/api/$method'))
          .timeout(_connectTimeout);
      if (stopped) {
        request.done.ignore();
        request.abort();
        throw const DshRemoteError('cancelled', '语音已取消');
      }
      if (cancelled != null) activeRequest = request;
      if (traceSend)
        developer.Timeline.instantSync('Relink/DSH submit connected');
      request.followRedirects = false;
      transport.headers.forEach(request.headers.set);
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'type': 'client-request',
          'rpcId': rpcId,
          'method': method,
          'payload': {'args': args},
        }),
      );
      if (traceSend) developer.Timeline.instantSync('Relink/DSH submit flush');
      final HttpClientResponse response;
      try {
        response = await request.close().timeout(
          timeout,
          onTimeout: () {
            request.abort();
            throw const DshRemoteError('timeout', 'DSH 响应超时');
          },
        );
      } finally {
        activeRequest = null;
      }
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().timeout(_requestTimeout);
        throw DshRemoteError(
          'http/${response.statusCode}',
          'DSH 返回 HTTP ${response.statusCode}',
        );
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_requestTimeout);
      final envelope = traceDsh && method == 'relinkChat/read'
          ? developer.Timeline.timeSync(
              'Relink/DSH decode',
              () => _decode(body),
              arguments: {'chars': body.length},
            )
          : _decode(body);
      if (envelope['type'] != 'server-response' || envelope['rpcId'] != rpcId) {
        throw const DshRemoteError('protocol', 'DSH 返回了无法识别的响应');
      }
      final result = envelope['result'] as Map<String, Object?>;
      if (result['ok'] != true) throw DshRemoteError.fromJson(result['error']);
      return result['value'];
    } catch (error) {
      if (!_closed && !stopped && identical(transport, _transport) &&
          (reset == null || identical(reset, pollReset))) {
        _reportFailure(method, error);
      }
      rethrow;
    }
  }

  String _id() =>
      base64UrlEncode(List.generate(18, (_) => _random.nextInt(256)));

  void _ensureOpen() {
    if (_closed) throw const DshRemoteError('connection', 'DSH 连接已关闭');
  }

  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_modelUpdates.close());
    _roleDirectories.clear();
    _remoteMux?.dispose();
    _remoteMux = null;
    _resetPolling();
    resumePolling();
    _transport.http.close(force: true);
  }
}

class _DshTransport {
  _DshTransport(this.http, this.origin, List<Cookie> cookies)
    : headers = {
        HttpHeaders.cookieHeader: cookies
            .map((cookie) => '${cookie.name}=${cookie.value}')
            .join('; '),
        'origin': origin.toString(),
        'sec-fetch-site': 'same-origin',
      };

  final HttpClient http;
  final Uri origin;
  final Map<String, Object> headers;
}

bool isDshTransportError(Object error) =>
    error is SocketException ||
    error is HttpException ||
    error is TimeoutException ||
    error is DshRemoteError &&
        (error.code.startsWith('http/5') || error.code == 'timeout');

Future<void> waitForDshRetry(Future<void> reset, int attempt) => Future.any([
  reset,
  Future<void>.delayed(
    Duration(milliseconds: min(3000, 250 << min(attempt, 4))),
  ),
]);

typedef ModelRoute = (String, String);
typedef DshChatModelParameters = Map<String, Map<String, Object?>>;

typedef DshModelSelection = ({String provider, String model, String? effort});

extension DshModelSelectionJson on DshModelSelection {
  Map<String, Object?> toJson() => {
    'provider': provider,
    'model': model,
    if (effort != null) 'reasoningEffort': effort,
  };

  static DshModelSelection? read(Object? value) => switch (value) {
    {'provider': final String provider, 'model': final String model} => (
      provider: provider,
      model: model,
      effort: (value as Map)['reasoningEffort'] as String?,
    ),
    _ => null,
  };
}

class DshRemoteError implements Exception {
  const DshRemoteError(this.code, this.message);

  factory DshRemoteError.fromJson(Object? value) => switch (value) {
    {
      'code': 'session/attachment-invalid',
      'details': {'reason': final String reason},
    } =>
      switch (reason) {
        'IMAGE_TYPE_MISMATCH' || 'UNSUPPORTED_IMAGE_TYPE' || 'INVALID_IMAGE' =>
          const DshRemoteError('attachment/format', '无法识别图片格式，请换一张图片'),
        'IMAGE_TOO_LARGE' ||
        'IMAGE_TOO_MANY_PIXELS' ||
        'IMAGE_DIMENSION_TOO_LARGE' ||
        'IMAGES_TOO_LARGE' => const DshRemoteError(
          'attachment/size',
          '图片太大，请缩小后再发送',
        ),
        _ => const DshRemoteError('session/attachment-invalid', '附件无法读取，请重新选择'),
      },
    {'code': final String code, 'message': final String message} =>
      DshRemoteError(code, message),
    _ => const DshRemoteError('protocol', 'DSH 返回了无法识别的错误'),
  };

  final String code;
  final String message;

  @override
  String toString() => message;
}

Map<String, Object?> _decode(String source) =>
    jsonDecode(source) as Map<String, Object?>;

final _translationKeys = Expando<Object>();

extension DshReader on DshRemote {
  Object? get translationKey => _translationKeys[this];
  void translationChanged() {
    if (translationKey != null) _translationKeys[this] = Object();
  }

  Future<void> loadReaders() async {
    try {
      await featureStatus('translation');
    } on Exception {
      _translationKeys[this] = null;
    }
  }
}
