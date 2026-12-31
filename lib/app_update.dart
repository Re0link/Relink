import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:package_info_plus/package_info_plus.dart';

enum UpdatePhase {
  idle,
  available,
  downloading,
  paused,
  interrupted,
  checking,
  ready,
}

class AppRelease {
  const AppRelease._(
    this.version,
    this.code,
    this.size,
    this.notes,
    this.url,
    this.sha256,
    this.mirror,
    this.repository, {
    this.preview = false,
  });
  final String version, notes, url, sha256;
  final String? mirror, repository;
  final int code, size;
  final bool preview;
  static const github = 'https://github.com/Re0link/Relink';

  static const demo = AppRelease._(
    '1.1.0',
    0,
    178 * 1024 * 1024,
    '### 新增功能\n\n- 长按消息，选择 **引用回复**。\n- 支持为不同角色设置聊天背景。\n\n'
        '### 体验优化\n\n- 重新打开对话时保留阅读位置。\n- 修复收起键盘时消息跳动的问题。',
    '',
    '',
    '',
    null,
    preview: true,
  );

  static AppRelease? parse(Map data, int installed) {
    if (data['schemaVersion'] != 1 ||
        data['platform'] != 'android' ||
        data['channel'] != 'stable' ||
        !data.containsKey('latest')) {
      throw const FormatException();
    }
    if (data['latest'] == null) return null;
    final m = data['latest'] as Map;
    final code = m['versionCode'] as int;
    if (code <= installed) return null;
    final version = m['version'] as String;
    final size = m['size'] as int;
    final hash = m['sha256'] as String;
    final url = m['url'] as String;
    final mirror = m['mirrorUrl'] as String?;
    final repo = m['githubUrl'] as String?;
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._+-]{0,31}$').hasMatch(version) ||
        size <= 0 ||
        size > 1024 * 1024 * 1024 ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hash) ||
        !RegExp(
          r'^https://download\.re0link\.com/android/stable/[a-zA-Z0-9][a-zA-Z0-9._+-]*\.apk$',
        ).hasMatch(url) ||
        (mirror != null &&
            mirror !=
                '$github/releases/download/v$version/${url.split('/').last}') ||
        (repo != null && repo != github)) {
      throw const FormatException();
    }
    return AppRelease._(
      version,
      code,
      size,
      m['notes'] as String? ?? '',
      url,
      hash.toLowerCase(),
      mirror,
      repo,
    );
  }

  Map<String, Object?> toMap() => {
    'version': version,
    'versionCode': code,
    'size': size,
    'notes': notes,
    'url': url,
    'mirrorUrl': mirror,
    'githubUrl': repository,
    'sha256': sha256,
    'preview': preview,
  };
}

typedef UpdateProgress = ({int bytes, int speed});
typedef UpdateStatus = ({UpdatePhase phase, bool mirror, String? error});

class AppUpdates {
  AppUpdates({Future<Map> Function()? readManifest, DateTime Function()? now})
    : _readManifest = readManifest ?? _downloadManifest,
      _now = now ?? DateTime.now;

  final Future<Map> Function() _readManifest;
  final DateTime Function() _now;
  static final instance = AppUpdates();
  static const channel = MethodChannel('relink/android-updates');
  static const endpoint =
      'https://download.re0link.com/android/stable/latest.json';
  final status = ValueNotifier<UpdateStatus>((
    phase: UpdatePhase.idle,
    mirror: false,
    error: null,
  ));
  final progress = ValueNotifier<UpdateProgress>((bytes: 0, speed: 0));
  final badge = ValueNotifier<int>(0);
  AppRelease? release;
  bool dialogOpen = false;
  Future<bool>? _pending;
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  DateTime? _lastCheck;
  VoidCallback? _open;
  int? _announced;
  bool _manual = false;
  bool _sending = false;
  UpdatePhase get phase => status.value.phase;
  int get percent => release == null
      ? 0
      : (progress.value.bytes * 100 ~/ release!.size).clamp(0, 100);
  Future<void> attach(VoidCallback open) async {
    _open = open;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') receive(call.arguments as Map);
      if (call.method == 'open') open();
    });
    try {
      final state = await channel.invokeMapMethod<String, dynamic>('attach');
      if (_open != open) return;
      final raw = state?['release'];
      if (raw is Map) {
        release = raw['preview'] == true && !kReleaseMode
            ? AppRelease.demo
            : AppRelease.parse({
                'schemaVersion': 1,
                'channel': 'stable',
                'platform': 'android',
                'latest': raw,
              }, -1);
        receive(state!);
        if (state['open'] == true) open();
      }
      final info = await PackageInfo.fromPlatform();
      if (_open != open || info.packageName != 'com.relink.app') return;
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
    _lifecycle?.dispose();
    _lifecycle = AppLifecycleListener(onStateChange: _visibility);
    _visibility(WidgetsBinding.instance.lifecycleState);
  }

  void detach() {
    _open = null;
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    channel.setMethodCallHandler(null);
  }

  bool get _canCheck =>
      phase == UpdatePhase.idle || phase == UpdatePhase.available;

  void _visibility(AppLifecycleState? state) {
    _timer?.cancel();
    _timer = null;
    if (state != AppLifecycleState.resumed) return;
    _presentAvailable();
    final elapsed = _lastCheck == null ? null : _now().difference(_lastCheck!);
    const minimum = Duration(seconds: 15);
    if (elapsed != null && !elapsed.isNegative && elapsed < minimum) {
      _schedule(minimum - elapsed);
      return;
    }
    _automatic();
  }

  void _schedule([Duration delay = const Duration(minutes: 10)]) {
    if (_lifecycle == null ||
        !_canCheck ||
        _timer != null ||
        _pending != null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    _timer = Timer(delay, () {
      _timer = null;
      _automatic();
    });
  }

  void _automatic() {
    if (!_canCheck || _pending != null) return;
    if (dialogOpen || _sending) {
      _schedule();
      return;
    }
    unawaited(_refresh());
  }

  void _presentAvailable() {
    final item = release;
    if (_open == null ||
        item == null ||
        item.preview ||
        dialogOpen ||
        item.code == _announced ||
        phase != UpdatePhase.available ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    _announced = item.code;
    _open!();
  }

  Future<bool> check() {
    if (phase != UpdatePhase.idle) return Future.value(true);
    _manual = true;
    return _refresh();
  }

  Future<bool> _refresh() {
    if (_pending != null) return _pending!;
    _timer?.cancel();
    _timer = null;
    return _pending = _fetch().whenComplete(() {
      _pending = null;
      if (_manual) {
        _announced = release?.code;
      } else {
        _presentAvailable();
      }
      _manual = false;
      _schedule();
    });
  }

  Future<bool> _fetch() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.packageName != 'com.relink.app') return true;
      final next = AppRelease.parse(
        await _readManifest(),
        int.parse(info.buildNumber),
      );
      if (_canCheck &&
          !dialogOpen &&
          !_sending &&
          next != null &&
          next.code > (release?.code ?? 0))
        offer(next);
      return true;
    } catch (_) {
      return false;
    } finally {
      _lastCheck = _now();
    }
  }

  static Future<Map> _downloadManifest() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.getUrl(Uri.parse(endpoint));
      req.followRedirects = false;
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200)
        throw HttpException('HTTP ${resp.statusCode}');
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 8))) {
        if (bytes.length + chunk.length > 65536) throw const FormatException();
        bytes.add(chunk);
      }
      return jsonDecode(utf8.decode(bytes.takeBytes())) as Map;
    } finally {
      client.close(force: true);
    }
  }

  void offer(AppRelease? next) {
    release = next;
    receive({'phase': next == null ? 'idle' : 'available'});
  }

  void receive(Map event) {
    final next = UpdatePhase.values.byName(event['phase'] as String);
    final changed = next != phase;
    if (next == UpdatePhase.idle) release = null;
    progress.value = (
      bytes: event['bytes'] as int? ?? 0,
      speed: event['speed'] as int? ?? 0,
    );
    badge.value = percent;
    status.value = (
      phase: next,
      mirror: event['mirror'] == true,
      error: event['error'] as String?,
    );
    if (changed) {
      if (_canCheck) {
        _schedule();
      } else {
        _timer?.cancel();
        _timer = null;
      }
    }
  }

  Future<void> command(String method, {bool? mirror}) async {
    final item = release;
    if (item == null || _sending) return;
    _sending = true;
    try {
      if (method == 'start') {
        await channel.invokeMethod<void>('start', {
          ...item.toMap(),
          'mirror': mirror ?? status.value.mirror,
        });
      } else {
        await channel.invokeMethod<void>(method);
      }
      if (method == 'cancel') offer(item.preview ? null : item);
    } on PlatformException catch (e) {
      status.value = (
        phase: method == 'install'
            ? UpdatePhase.ready
            : UpdatePhase.interrupted,
        mirror: status.value.mirror,
        error: e.message ?? '操作失败，请重试',
      );
    } finally {
      _sending = false;
    }
  }

  void choose(bool mirror) {
    if (mirror && release?.mirror == null) return;
    if (status.value.mirror == mirror) return;
    if (phase == UpdatePhase.downloading) {
      unawaited(command('start', mirror: mirror));
    } else {
      status.value = (phase: phase, mirror: mirror, error: status.value.error);
    }
  }
}
