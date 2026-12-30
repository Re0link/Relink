import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
  bool _sending = false;
  UpdatePhase get phase => status.value.phase;
  int get percent => release == null
      ? 0
      : (progress.value.bytes * 100 ~/ release!.size).clamp(0, 100);
  Future<void> attach(VoidCallback open) async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') receive(call.arguments as Map);
      if (call.method == 'open') open();
    });
    try {
      final state = await channel.invokeMapMethod<String, dynamic>('attach');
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
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
    if (release == null) await check();
  }

  void detach() => channel.setMethodCallHandler(null);

  Future<bool> check() {
    if (phase != UpdatePhase.idle) return Future.value(true);
    return _pending ??= _fetch().whenComplete(() => _pending = null);
  }

  Future<bool> _fetch() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.packageName != 'com.relink.app') return true;
      final req = await client.getUrl(Uri.parse(endpoint));
      req.followRedirects = false;
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return false;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 8))) {
        if (bytes.length + chunk.length > 65536) return false;
        bytes.add(chunk);
      }
      final next = AppRelease.parse(
        jsonDecode(utf8.decode(bytes.takeBytes())) as Map,
        int.parse(info.buildNumber),
      );
      if (phase == UpdatePhase.idle && next != null) offer(next);
      return true;
    } catch (_) {
      return false;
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
