import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'dsh_remote.dart';
import 'voice_account.dart';

sealed class VoicePlatform {
  String get code;
  String get label;
  String get model;
  String get base;
  String get defaultVoice;
  String get icon;
}

class PluginVoicePlatform implements VoicePlatform {
  const PluginVoicePlatform(this.code, this.label, this.base, this.model);
  factory PluginVoicePlatform.fromCatalog(Map<String, Object?> row) =>
      PluginVoicePlatform(
        row['provider'] as String,
        row['label'] as String,
        row['baseURL'] as String,
        row['model'] as String,
      );
  @override
  final String code;
  @override
  final String label;
  @override
  final String base;
  @override
  final String model;
  @override
  String get defaultVoice => '';
  @override
  String get icon => 'service-voice';
}

enum VoiceProtocol implements VoicePlatform {
  elevenlabs(
    'ElevenLabs',
    'https://api.elevenlabs.io/v1',
    'eleven_v3',
    '',
    'service-eleven',
  ),
  minimax(
    'MiniMax',
    'https://api.minimax.cn/v1',
    'speech-2.8-turbo',
    '',
    'minimax',
  ),
  fish('Fish Audio', 'https://api.fish.audio', 's2-pro', '', 'service-voice'),
  openai(
    'OpenAI',
    'https://api.openai.com/v1',
    'gpt-4o-mini-tts',
    'alloy',
    'openai',
  ),
  google(
    'Google',
    'https://generativelanguage.googleapis.com/v1beta',
    'gemini-2.5-flash-preview-tts',
    'Kore',
    'gemini',
  ),
  xai('xAI', 'https://api.x.ai/v1', 'default', 'eve', 'grok'),
  fal(
    'fal.ai',
    'https://fal.run',
    'fal-ai/minimax/speech-02-hd',
    'Wise_Woman',
    'service-voice',
  ),
  vertex(
    'Google Vertex AI',
    'https://aiplatform.googleapis.com/v1/publishers/google',
    'gemini-2.5-flash-tts',
    'Kore',
    'vertexai',
  ),
  azure('Azure OpenAI', '', 'gpt-4o-mini-tts', 'alloy', 'azure'),
  gateway(
    'Vercel AI Gateway',
    'https://ai-gateway.vercel.sh/v1/ai',
    'openai/gpt-4o-mini-tts',
    'alloy',
    'vercel',
  ),
  deepgram(
    'Deepgram',
    'https://api.deepgram.com',
    'aura-2',
    'thalia',
    'service-voice',
  ),
  cartesia(
    'Cartesia',
    'https://api.cartesia.ai',
    'sonic-3',
    '694f9389-aac1-45b6-b726-9d9369183238',
    'service-voice',
  ),
  assemblyai(
    'AssemblyAI',
    'https://tts.us.assemblyai.com',
    'assemblyai-tts-1',
    '',
    'service-voice',
  ),
  hume(
    'Hume AI',
    'https://api.hume.ai',
    'default',
    'd8ab67c6-953d-4bd8-9370-8fa53a0f1453',
    'service-voice',
  ),
  inworld(
    'Inworld',
    'https://api.inworld.ai',
    'inworld-tts-2',
    'Dennis',
    'service-voice',
  ),
  mistral(
    'Mistral AI',
    'https://api.mistral.ai/v1',
    'voxtral-mini-tts-3-0',
    '',
    'mistral',
  );

  const VoiceProtocol(
    this.label,
    this.base,
    this.model,
    this.defaultVoice,
    this.icon,
  );
  final String label, base, model, defaultVoice, icon;
  @override
  String get code => name;
}

bool _isWave(List<int> bytes) =>
    bytes.length >= 12 &&
    bytes[0] == 82 &&
    bytes[1] == 73 &&
    bytes[2] == 70 &&
    bytes[3] == 70;

final _clipId = RegExp(r'^[a-f0-9]{32}$');
final _voiceMarker = RegExp(r'^【语音(?:[:：]([^】\n]+))?】');

String _newVoiceId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class VoiceOutputProfile {
  VoiceOutputProfile({
    String? id,
    required this.name,
    required this.protocol,
    required this.base,
    required this.model,
    required this.voice,
    this.settings = const {},
    this.voiceName,
    this.createdAt,
  }) : id = id ?? _newVoiceId();

  final String id, name, base, model, voice;
  final String? voiceName;
  final int? createdAt;
  final VoicePlatform protocol;
  final Map<String, Object> settings;

  bool get usesPlaybackRate =>
      protocol == VoiceProtocol.elevenlabs && model == 'eleven_v3';

  String get credential => 'RELINK_VOICE_${id.toUpperCase()}';

  Map<String, Object> get request => {
    'id': id,
    'protocol': protocol.code,
    'base': base,
    'model': model,
    'voice': voice,
    if (settings.isNotEmpty) 'settings': settings,
  };

  Map<String, Object> toJson() => {
    ...request,
    'name': name,
    if (voiceName != null) 'voiceName': voiceName!,
    if (createdAt != null) 'createdAt': createdAt!,
  };

  VoiceOutputProfile withVoice(RoleVoiceSelection selection) =>
      VoiceOutputProfile(
        id: id,
        name: name,
        protocol: protocol,
        base: base,
        model: model,
        voice: selection.id,
        voiceName: selection.name,
        settings: {...settings, ...selection.settings},
        createdAt: createdAt,
      );

  static VoiceOutputProfile? read(Object? value) {
    if (value case {
      'id': final String id,
      'name': final String name,
      'protocol': final String type,
      'base': final String base,
      'model': final String model,
      'voice': final String voice,
    } when _clipId.hasMatch(id)) {
      final protocol = type.startsWith('plugin:') && type.endsWith(':voice')
          ? PluginVoicePlatform(type, name, base, model)
          : VoiceProtocol.values.where((item) => item.name == type).firstOrNull;
      if (protocol != null)
        return VoiceOutputProfile(
          id: id,
          name: name,
          protocol: protocol,
          base: base,
          model: model,
          voice: voice,
          voiceName: value['voiceName'] as String?,
          settings: readVoiceSettings(value['settings']),
          createdAt: value['createdAt'] as int?,
        );
    }
    return null;
  }
}

class VoiceOutputSettings {
  const VoiceOutputSettings(this.profiles, this.defaultId);

  final List<VoiceOutputProfile> profiles;
  final String defaultId;

  static const deepSeekId = 'deepseek-tts';
  static final deepSeek = VoiceOutputProfile(
    id: deepSeekId,
    name: 'DeepSeek',
    protocol: const PluginVoicePlatform(deepSeekId, 'DeepSeek', '', ''),
    base: '',
    model: '',
    voice: '',
  );

  VoiceOutputProfile? forRole(String id) {
    if (id.isEmpty || id == 'off') return null;
    if (id == deepSeekId) return deepSeek;
    return profiles.where((profile) => profile.id == id).firstOrNull;
  }

  VoiceOutputProfile? synthesis(String id, RoleVoiceSelection? selection) {
    if (selection == null || selection.provider != id || selection.id.isEmpty) {
      return null;
    }
    return forRole(id)?.withVoice(selection);
  }

  static VoiceOutputSettings restore(String? stored) {
    if (stored == null) return const VoiceOutputSettings([], '');
    try {
      if (jsonDecode(stored) case {
        'profiles': final List profiles,
        'defaultId': final String defaultId,
      }) {
        return VoiceOutputSettings(
          List.unmodifiable(profiles.map(VoiceOutputProfile.read).nonNulls),
          defaultId,
        );
      }
    } on FormatException {
      return const VoiceOutputSettings([], '');
    }
    return const VoiceOutputSettings([], '');
  }

  String get encoded =>
      jsonEncode({'profiles': profiles, 'defaultId': defaultId});
}

class VoiceMessage {
  const VoiceMessage(
    this.transcript, {
    this.clip,
    this.emotion,
    this.provider,
    this.hidden = false,
  });

  final String transcript;
  final String? clip;
  final String? emotion, provider;
  final bool hidden;

  Map<String, Object> toJson() => {
    'transcript': transcript,
    'clip': ?clip,
    'emotion': ?emotion,
    'provider': ?provider,
    if (hidden) 'hidden': true,
  };

  static VoiceMessage? read(Object? value) {
    if (value case {'transcript': final String transcript}) {
      final clip = (value as Map)['clip'];
      return VoiceMessage(
        transcript,
        clip: clip is String && _clipId.hasMatch(clip) ? clip : null,
        emotion: value['emotion'] as String?,
        provider: value['provider'] as String?,
        hidden: value['hidden'] == true,
      );
    }
    return null;
  }
}

class VoiceClip {
  VoiceClip(this.file, this.duration, {required this.unread});
  final File file;
  final Duration duration;
  final bool unread;
  final _playback = ValueNotifier<VoiceClipPlayback?>(null);
  ValueListenable<VoiceClipPlayback?> get playback => _playback;
}

class VoiceClipPlayback {
  VoiceClipPlayback._(Duration length, double rate)
    : duration = Duration(microseconds: (length.inMicroseconds / rate).round());

  final Duration duration;
  final _elapsed = Stopwatch()..start();
  double get fraction =>
      (_elapsed.elapsedMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0);
}

({String text, String? emotion})? voiceLine(String paragraph) {
  if (!paragraph.startsWith('【语音')) return null;
  final marker = _voiceMarker.firstMatch(paragraph);
  if (marker == null) return null;
  final text = paragraph.substring(marker.end).trim();
  return text.isEmpty ? null : (text: text, emotion: marker[1]?.trim());
}

class VoiceOutputTurn {
  final _cancelled = Completer<void>();
  bool get cancelled => _cancelled.isCompleted;
  Future<void> get cancellation => _cancelled.future;

  void cancel() {
    if (!cancelled) _cancelled.complete();
  }
}

enum VoiceReadPhase { idle, loading, playing }

class ConversationVoicePlayback {
  ConversationVoicePlayback(this._output);

  final VoiceOutput _output;
  Object _owner = Object();
  ({Object id, String message, VoiceReadPhase phase})? _reading;
  final _listeners = <String, Set<VoidCallback>>{};
  bool _closed = false;

  VoiceReadPhase phaseFor(String message) =>
      _reading?.message == message ? _reading!.phase : VoiceReadPhase.idle;

  VoidCallback observeReading(String message, VoidCallback changed) {
    final listeners = _listeners.putIfAbsent(message, () => {});
    listeners.add(changed);
    return () {
      listeners.remove(changed);
      if (listeners.isEmpty) _listeners.remove(message);
    };
  }

  void _notify(String message) {
    final listeners = _listeners[message];
    if (listeners == null) return;
    for (final changed in listeners.toList()) {
      changed();
    }
  }

  void _clearReading() {
    final old = _reading;
    if (old == null) return;
    _reading = null;
    _notify(old.message);
  }

  Future<void> playClip(String id, VoiceClip clip, {double rate = 1}) async {
    if (_closed) return;
    _clearReading();
    await _output.playClip(id, clip, owner: _owner, rate: rate);
  }

  Future<void> stopClip(VoiceClip clip) =>
      _output.stopClip(clip, owner: _owner);

  Future<void> readAloud(
    DshRemote remote,
    VoiceOutputProfile? profile,
    String message,
    String text, {
    double rate = 1,
  }) async {
    if (_closed) return;
    reset();
    final id = Object();
    _reading = (id: id, message: message, phase: VoiceReadPhase.loading);
    _notify(message);
    try {
      final file = await _output.readAloud(remote, profile, message, text);
      if (_reading?.id != id) return;
      _reading = (id: id, message: message, phase: VoiceReadPhase.playing);
      _notify(message);
      await _output.play(file, owner: _owner, rate: rate);
    } on Exception {
      if (_reading?.id == id) rethrow;
    } finally {
      if (_reading?.id == id) _clearReading();
    }
  }

  void reset() {
    final owner = _owner;
    _owner = Object();
    _clearReading();
    unawaited(_output.stopPlayback(owner));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    reset();
  }
}

class VoiceOutput {
  VoiceOutput(
    String? saved,
    this._save, {
    Future<Directory> Function()? storageDirectory,
  }) : _storageDirectory = storageDirectory ?? getApplicationSupportDirectory,
       settings = ValueNotifier(VoiceOutputSettings.restore(saved));

  static const _playback = MethodChannel('app.rp.preview/voice_output');
  static bool get supportsPlayback =>
      defaultTargetPlatform == TargetPlatform.android && !kIsWeb;

  final Future<void> Function(String) _save;
  final Future<Directory> Function() _storageDirectory;
  final ValueNotifier<VoiceOutputSettings> settings;
  final _jobs = <String, Future<File?>>{};
  final _readings = <(String, String, String, String, String, String), Future<File>>{};
  final _clipDetails = <String, Future<VoiceClip?>>{};
  final _heard = <String>{};
  final expandedClips = <String>{};
  bool earpiece = false;
  static int _nextRequest = 0;
  ({int id, String path, Object? owner, VoiceClip? clip})? _activePlayback;
  Future<Directory>? _storage;

  Future<void> configure(VoiceOutputSettings value) async {
    await _save(value.encoded);
    settings.value = value;
  }

  Future<void> removeProfile(
    DshRemote remote,
    VoiceOutputProfile profile,
  ) async {
    final current = settings.value;
    await configure(
      VoiceOutputSettings(
        List.unmodifiable(
          current.profiles.where((item) => item.id != profile.id),
        ),
        current.defaultId == profile.id ? '' : current.defaultId,
      ),
    );
    await remote.removeCredential(profile.credential);
  }

  Future<Directory> _directory() => _storage ??= _storageDirectory().then(
    (root) => Directory(
      '${root.path}${Platform.pathSeparator}voice-output',
    ).create(recursive: true),
  );

  Future<File> _file(String id, {bool cache = false, bool wav = false}) async {
    final directory = await _directory();
    return File(
      '${directory.path}${Platform.pathSeparator}${cache ? 'reading-' : ''}$id.${wav ? 'wav' : 'mp3'}',
    );
  }

  VoiceMessage receive(
    DshRemote remote,
    VoiceOutputProfile? profile,
    ({String text, String? emotion}) line,
    VoiceOutputTurn turn,
  ) {
    if (profile == null || turn.cancelled || line.text.runes.length > 300)
      return VoiceMessage(line.text);
    final clip = _newVoiceId();
    _jobs[clip] = _saveClip(remote, profile, clip, line, turn).whenComplete(() {
      _jobs.remove(clip);
    });
    return VoiceMessage(
      line.text,
      clip: clip,
      emotion: line.emotion,
      provider: profile.id,
    );
  }

  FutureOr<VoiceMessage> prepareCompanion(
    DshRemote remote,
    VoiceOutputProfile? profile,
    ({String text, String? emotion}) line,
    VoiceOutputTurn turn,
  ) {
    final message = receive(remote, profile, line, turn);
    final id = message.clip;
    if (id == null) return message;
    return Future.any<void>([
      clipDetails(id),
      turn.cancellation,
    ]).then((_) => message);
  }

  Future<File?> _saveClip(
    DshRemote remote,
    VoiceOutputProfile profile,
    String id,
    ({String text, String? emotion}) line,
    VoiceOutputTurn turn,
  ) async {
    try {
      final audio = await remote.synthesizeVoice(
        profile.request,
        line.text,
        emotion: line.emotion,
        cancelled: turn.cancellation,
      );
      if (turn.cancelled) return null;
      final file = await _file(id, wav: _isWave(audio));
      if (turn.cancelled) return null;
      final temporary = File('${file.path}.part');
      try {
        await temporary.writeAsBytes(audio, flush: true);
        return turn.cancelled ? null : await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    } on Exception {
      return null;
    }
  }

  Future<File?> clip(String id) async {
    if (!_clipId.hasMatch(id)) return null;
    if (_jobs[id] case final pending?) return pending;
    try {
      final file = await _file(id);
      if (await file.exists()) return file;
      final wav = await _file(id, wav: true);
      return await wav.exists() ? wav : null;
    } on Exception {
      return null;
    }
  }

  Future<VoiceClip?> clipDetails(String id) => _clipDetails.putIfAbsent(id, () {
    late final Future<VoiceClip?> pending;
    pending = _readClipDetails(id).then((clip) {
      // The companion queue waits before inserting the row. An already loaded
      // clip must be visible in its first frame, alongside ready text.
      if (identical(_clipDetails[id], pending)) {
        _clipDetails[id] = SynchronousFuture(clip);
      }
      return clip;
    });
    return pending;
  });

  Future<VoiceClip?> _readClipDetails(String id) async {
    final file = await clip(id);
    if (file == null) return null;
    try {
      final milliseconds = await _playback.invokeMethod<int>(
        'duration',
        file.path,
      );
      if (milliseconds == null || milliseconds <= 0) return null;
      final unread =
          !_heard.contains(id) && !await File('${file.path}.heard').exists();
      return VoiceClip(
        file,
        Duration(milliseconds: milliseconds),
        unread: unread,
      );
    } on Exception {
      return null;
    }
  }

  bool wasHeard(String id) => _heard.contains(id);

  Future<void> playClip(
    String id,
    VoiceClip clip, {
    Object? owner,
    double rate = 1,
  }) async {
    if (clip.unread && _heard.add(id)) {
      unawaited(
        File(
          '${clip.file.path}.heard',
        ).writeAsBytes(const []).then<void>((_) {}, onError: (Object _) {}),
      );
    }
    await _playFile(
      clip.file,
      owner: owner,
      clip: clip,
      earpiece: earpiece,
      rate: rate,
    );
  }

  Future<void> stopClip(VoiceClip clip, {Object? owner}) =>
      _stop(owner, clip.file.path);

  Future<void> stopPlayback(Object owner, {String? path}) => _stop(owner, path);

  Future<void> _stop(Object? owner, String? path) async {
    final active = _activePlayback;
    if (active == null ||
        !identical(active.owner, owner) ||
        (path != null && active.path != path))
      return;
    _activePlayback = null;
    active.clip?._playback.value = null;
    try {
      await _playback.invokeMethod<void>('stop', active.id);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> removeClip(String id) async {
    if (!_clipId.hasMatch(id)) return;
    try {
      final file = await clip(id);
      if (file != null) {
        await _stop(_activePlayback?.owner, file.path);
        if (await file.exists()) await file.delete();
        final mark = File('${file.path}.heard');
        if (await mark.exists()) await mark.delete();
      }
    } on Exception {
      return;
    } finally {
      _clipDetails.remove(id);
      _heard.remove(id);
      expandedClips.remove(id);
    }
  }

  Future<bool> regenerate(
    DshRemote remote,
    VoiceOutputProfile profile,
    VoiceMessage message,
    VoiceOutputTurn turn,
  ) async {
    final id = message.clip;
    if (id == null ||
        !_clipId.hasMatch(id) ||
        turn.cancelled ||
        _jobs.containsKey(id))
      return false;
    final file = await _saveClip(remote, profile, id, (
      text: message.transcript,
      emotion: message.provider == profile.id ? message.emotion : null,
    ), turn);
    if (file == null) return false;
    _clipDetails.remove(id);
    expandedClips.remove(id);
    _heard.remove(id);
    final mark = File('${file.path}.heard');
    if (await mark.exists()) await mark.delete();
    return true;
  }

  Future<File> readAloud(
    DshRemote remote,
    VoiceOutputProfile? profile,
    String message,
    String text,
  ) async {
    if (profile == null || profile.voice.isEmpty) {
      throw const DshRemoteError('speech/disabled', '请先选择音色');
    }
    final key = (
      profile.id,
      profile.model,
      profile.voice,
      jsonEncode(profile.settings),
      message,
      text,
    );
    final reading = _readings.putIfAbsent(key, () async {
      final audio = await remote.synthesizeVoice(
        profile.request,
        text,
        readAloud: true,
      );
      final file = await _file(_newVoiceId(), cache: true, wav: _isWave(audio));
      return file.writeAsBytes(audio, flush: true);
    });
    try {
      return await reading;
    } on Exception {
      if (identical(_readings[key], reading)) _readings.remove(key);
      rethrow;
    }
  }

  Future<void> play(File file, {Object? owner, double rate = 1}) =>
      _playFile(file, owner: owner, rate: rate);

  Future<void> _playFile(
    File file, {
    Object? owner,
    VoiceClip? clip,
    bool earpiece = false,
    double rate = 1,
  }) async {
    final request = ++_nextRequest;
    rate = rate.isFinite ? rate.clamp(0.7, 1.5) : 1.0;
    final previous = _activePlayback?.clip;
    _activePlayback = (id: request, path: file.path, owner: owner, clip: clip);
    // Only the old and new clips change. Progress ticks stay in the painter.
    if (previous != clip) previous?._playback.value = null;
    if (clip != null) {
      clip._playback.value = VoiceClipPlayback._(clip.duration, rate);
    }
    try {
      await _playback.invokeMethod<void>('play', {
        'request': request,
        'path': file.path,
        if (earpiece) 'earpiece': true,
        if (rate != 1) 'rate': rate,
      });
    } finally {
      if (_activePlayback?.id == request) {
        _activePlayback = null;
        clip?._playback.value = null;
      }
    }
  }

  Future<VoiceCatalogPage> catalog(
    DshRemote remote,
    VoiceOutputProfile profile, {
    String? cursor,
  }) async => VoiceCatalogPage(
    await remote.listAccountVoices(profile.request, cursor: cursor),
  );

  Future<void> previewSample(
    Uri url,
    VoiceOutputTurn turn, {
    Object? owner,
  }) async {
    if (url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        turn.cancelled)
      return;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != HttpStatus.ok)
        throw const FormatException('Preview unavailable');
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        if (turn.cancelled) return;
        if (bytes.length + chunk.length > 2 * 1024 * 1024)
          throw const FormatException('Preview too large');
        bytes.add(chunk);
      }
      await previewAudio(bytes.takeBytes(), turn, owner: owner);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> previewSynthesis(
    DshRemote remote,
    VoiceOutputProfile profile,
    VoiceOutputTurn turn, {
    double rate = 1,
  }) async {
    if (turn.cancelled) return;
    final bytes = await remote.synthesizeVoice(
      profile.request,
      '你好，很高兴见到你。',
      cancelled: turn.cancellation,
    );
    await previewAudio(bytes, turn, rate: rate);
  }

  Future<void> previewAudio(
    Uint8List audio,
    VoiceOutputTurn turn, {
    double rate = 1,
    Object? owner,
  }) async {
    if (turn.cancelled) return;
    final directory = await _directory();
    final file = File(
      '${directory.path}${Platform.pathSeparator}preview-${_newVoiceId()}.${_isWave(audio) ? 'wav' : 'mp3'}',
    );
    try {
      await file.writeAsBytes(audio);
      if (!turn.cancelled) await play(file, rate: rate, owner: owner);
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> stopPreview() async {
    try {
      await _playback.invokeMethod<void>('stopPreview');
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  void dispose() {
    unawaited(_stop(_activePlayback?.owner, null));
    settings.dispose();
    for (final reading in _readings.values) {
      unawaited(
        reading
            .then((file) => file.delete())
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
    _readings.clear();
  }
}
