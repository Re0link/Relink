import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_state.dart';
import 'chat_mist.dart' show mistIcon;
import 'companion_chrome.dart';
import 'controls.dart';
import 'dsh_remote.dart' show VoiceReadiness, DshRemoteError;
import 'local_feature.dart';
import 'message_frame.dart' show companionMessageGap;
import 'role_catalog.dart';
import 'voice_input.dart';
import 'voice_output.dart';
import 'voice_output_widgets.dart' show ConversationVoiceScope;

part 'voice_call_view.dart';
part 'voice_call_motion.dart';

class VoiceCallHost extends StatefulWidget {
  const VoiceCallHost({super.key, required this.chat, required this.child});
  final ChatState chat;
  final Widget child;

  @override
  State<VoiceCallHost> createState() => VoiceCallHostState();
}

class VoiceCallHostState extends State<VoiceCallHost> {
  _Call? _call;
  bool _full = false;
  bool get active => _call != null;

  void open() {
    if (active) return;
    ConversationVoiceScope.of(context)?.reset();
    setState(() => _call = _Call(widget.chat, _leaveRoom, _expand));
  }

  bool sendFromChat(String message, bool Function() send) =>
      _call?.sendFromChat(message, send) ?? send();

  void _expand() {
    final call = _call;
    if (call == null || _full) return;
    FocusScope.of(context).unfocus();
    if (!call.typing && call.draft.text.isNotEmpty) call.toggleType();
    call.showClock();
    setState(() => _full = true);
  }

  void _collapse() {
    if (!_full) return;
    _call?.hideClock();
    if (_call?.typing == true) _call!.toggleType();
    setState(() => _full = false);
  }

  void _leaveRoom() {
    final call = _call;
    if (call == null) return;
    setState(() {
      _call = null;
      _full = false;
    });
    call.dispose();
  }

  @override
  void dispose() {
    _call?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_full,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _collapse();
    },
    child: VoiceCallScope._(_call, _full, _collapse, child: widget.child),
  );
}

double callPortraitSide(BuildContext context, {bool full = false}) {
  final size = MediaQuery.sizeOf(context);
  final width = full
      ? size.width * .54
      : math.min(size.width * .4, size.width - 150);
  return math.max(
    0.0,
    math.min(
      width,
      math.min(full ? 226.0 : 164.0, size.height * (full ? .26 : .2)),
    ),
  );
}

double callPortraitOffset(BuildContext context) =>
    (MediaQuery.sizeOf(context).height * .095).clamp(48.0, 100.0);

enum _CallAspect { active, mode }

class VoiceCallScope extends InheritedModel<_CallAspect> {
  const VoiceCallScope._(
    this._call,
    this.full,
    this._collapse, {
    required super.child,
  });
  final _Call? _call;
  final bool full;
  final VoidCallback _collapse;

  static bool activeOf(BuildContext context) =>
      InheritedModel.inheritFrom<VoiceCallScope>(
        context,
        aspect: _CallAspect.active,
      )?._call !=
      null;

  static VoiceCallScope? of(BuildContext context) {
    final scope = InheritedModel.inheritFrom<VoiceCallScope>(
      context,
      aspect: _CallAspect.mode,
    );
    return scope?._call == null ? null : scope;
  }

  Widget get controls => _InlineControls(_call!);
  Widget get status => _InlineStatus(_call!);
  Widget page(BuildContext context) => MediaQuery.fromView(
    view: View.of(context),
    child: _CallPage(_call!, _collapse),
  );

  ValueListenable<bool> get typing => _call!._typing;

  void tapPortrait() {
    final call = _call!;
    if (call.phase == _Phase.speaking) {
      call.interrupt();
    } else if (call._heard) {
      call.finishSpeech();
    } else if (!full) {
      call.expand();
    }
  }

  @override
  bool updateShouldNotify(VoiceCallScope old) =>
      old._call != _call || old.full != full;

  @override
  bool updateShouldNotifyDependent(
    VoiceCallScope old,
    Set<_CallAspect> dependencies,
  ) =>
      old._call != _call ||
      dependencies.contains(_CallAspect.mode) && old.full != full;
}

enum _Phase { ringing, listening, recognizing, thinking, speaking }

class _Call extends ChangeNotifier with WidgetsBindingObserver {
  _Call(this.chat, this.leaveRoom, this.expand)
    : role = chat.role(chat.activeRole),
      room = chat.openId,
      playback = ConversationVoicePlayback(chat.voiceOutput) {
    chat.addListener(_chatChanged);
    WidgetsBinding.instance.addObserver(this);
    _connecting = Timer(const Duration(milliseconds: 2100), _connect);
  }
  final ChatState chat;
  final ChatRole role;
  final VoidCallback leaveRoom, expand;
  final ConversationVoicePlayback playback;
  final draft = TextEditingController();
  final elapsed = ValueNotifier(0);
  final _clock = Stopwatch();
  String room;
  bool aura = true;
  bool subtitles = true;
  final _typing = ValueNotifier(false);
  bool get typing => _typing.value;
  set typing(bool value) => _typing.value = value;
  bool ended = false;
  final mute = ValueNotifier(false);
  bool get muted => mute.value;
  bool _foreground = true;
  bool _sending = false;
  bool _heard = false;
  int _turn = 0;
  _Phase phase = _Phase.ringing;
  String caption = '';
  String? status, playbackError;
  double level = 0;
  Timer? _connecting, _timer;
  int? _recording;
  StreamSubscription<dynamic>? _events;
  int _capture = 0;

  String get label => switch (phase) {
    _Phase.ringing => '呼叫中…',
    _Phase.thinking => '思考中…',
    _Phase.recognizing => '识别中…',
    _Phase.speaking => '轻点打断',
    _Phase.listening =>
      typing
          ? '打字中…'
          : muted
          ? '静音'
          : _heard
          ? '正在听你说…'
          : playbackError ?? status ?? '聆听中',
  };

  void toggleMute() {
    mute.value = !muted;
    if (muted) {
      _cancelCapture();
    } else {
      _listen();
    }
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _listen();
    } else {
      _cancelCapture();
      if (phase == _Phase.speaking) interrupt();
    }
  }

  // Inline calls display the speech phase. Only the full screen needs ticks.
  void showClock() {
    elapsed.value = _clock.elapsed.inSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      elapsed.value = _clock.elapsed.inSeconds;
    });
  }

  void hideClock() {
    _timer?.cancel();
    _timer = null;
  }

  void _connect({bool listen = true}) {
    if (ended || phase != _Phase.ringing) return;
    _connecting?.cancel();
    _clock.start();
    phase = _Phase.listening;
    if (listen) {
      notifyListeners();
      _listen();
    }
  }

  void toggleType() {
    typing = !typing;
    if (typing) {
      _cancelCapture();
    } else {
      _listen();
    }
    notifyListeners();
  }

  void toggleMode() {
    aura = !aura;
    notifyListeners();
  }

  void toggleSubtitle() {
    subtitles = !subtitles;
    notifyListeners();
  }

  bool get _canListen =>
      !ended &&
      !muted &&
      _foreground &&
      !typing &&
      phase == _Phase.listening &&
      _recording == null;

  Future<void> _listen() async {
    if (!_canListen) return;
    final ticket = ++_capture;
    final remote = chat.localDshConnection;
    void unavailable(String text) {
      if (ticket != _capture || ended) return;
      _cancelCapture();
      status = text;
      phase = _Phase.listening;
      notifyListeners();
    }

    try {
      if (remote == null ||
          !await hasInlineVoice() ||
          !await LocalFeature.voiceInput.enabled() ||
          !(await remote.voiceStatus()).ready) {
        unavailable('语音输入未就绪，可打字');
        return;
      }
      if (ticket != _capture ||
          !_canListen ||
          remote != chat.localDshConnection)
        return;
      final id = _recording = nextSpeechId();
      status = null;
      _events ??= speechEvents.listen(
        _onLevel,
        onError: (Object _) {
          if (ended || _recording == null) return;
          _cancelCapture();
          status = '麦克风不可用，可打字';
          notifyListeners();
        },
      );
      notifyListeners();
      final wave = await voiceChannel.invokeMethod<String>('start', {
        'id': id,
        'call': true,
      });
      if (ticket != _capture || ended) return;
      _clearRecording();
      if (wave == null) {
        unavailable('麦克风不可用，可打字');
        return;
      }
      phase = _Phase.recognizing;
      notifyListeners();
      final text = (await remote.transcribeVoice(wave)).trim();
      if (ticket != _capture || ended) return;
      if (remote != chat.localDshConnection) {
        unavailable('语音输入未就绪，可打字');
        return;
      }
      phase = _Phase.listening;
      if (text.isEmpty) {
        notifyListeners();
        _listen();
      } else {
        send(text);
      }
    } on Exception {
      unavailable(phase == _Phase.recognizing ? '未能识别，可打字' : '麦克风不可用，可打字');
    }
  }

  void _onLevel(dynamic event) {
    final id = _recording;
    if (id == null || event is! Map || event['id'] != id) return;
    if (event['type'] == 'speech' && !_heard) {
      _heard = true;
      status = null;
      notifyListeners();
      return;
    }
    if (event['type'] != 'level') return;
    final value = event['value'];
    if (value is! num || !value.isFinite) return;
    // Visual levels can skip unchanged samples. Only the recorder has the
    // full stream needed for speech onset and end-of-utterance detection.
    level = value.toDouble().clamp(0, 1);
  }

  void finishSpeech() {
    final id = _recording;
    if (id != null && _heard) unawaited(_command('stop', id));
  }

  Future<void> _command(String method, int id) async {
    try {
      await voiceChannel.invokeMethod<void>(method, {'id': id});
    } on Exception {
      if (_recording == id) _cancelCapture();
    }
  }

  void _clearRecording() {
    _recording = null;
    _heard = false;
    level = 0;
  }

  void _cancelCapture() {
    _capture++;
    final id = _recording;
    _clearRecording();
    if (id != null) unawaited(_command('cancel', id));
    if (phase == _Phase.recognizing) phase = _Phase.listening;
  }

  void send(String input) {
    final text = input.trim();
    if (text.isEmpty || ended) return;
    if (phase == _Phase.thinking) {
      caption = '正在等待回复，文字已保留';
      notifyListeners();
      return;
    }
    if (chat.reply != null ||
        chat.companionReplyQueuedFor(chat.current) ||
        !sendFromChat(text, () => chat.send(text))) {
      _cancelCapture();
      phase = _Phase.listening;
      if (!typing) draft.text = text;
      typing = true;
      caption = chat.notice ?? '暂时无法发送，请稍后再试';
      expand();
      notifyListeners();
      return;
    }
    draft.clear();
  }

  bool sendFromChat(String text, bool Function() send) {
    if (ended) return false;
    _sending = true;
    try {
      if (!send()) return false;
    } finally {
      _sending = false;
    }
    if (phase == _Phase.ringing) _connect(listen: false);
    if (phase == _Phase.speaking) {
      _turn++;
      playback.reset();
    }
    _cancelCapture();
    playbackError = null;
    room = chat.openId;
    typing = false;
    caption = text;
    phase = _Phase.thinking;
    notifyListeners();
    _chatChanged();
    return true;
  }

  void _chatChanged() {
    if (ended || _sending) return;
    if (room != chat.openId || (room.isEmpty && chat.activeRole != role.name)) {
      end();
      leaveRoom();
      return;
    }
    if (phase != _Phase.thinking || chat.reply != null) return;
    final record = chat.current;
    if (record == null || chat.companionReplyQueuedFor(record)) return;
    final nodes = chat.officialChat(record.dshSession)?.nodes;
    final lines = <(Message, String)>[];
    for (final m in record.messages.reversed) {
      if (m.user || m.id == 'role-opening') break;
      final text = m.replyText(nodes)?.trim();
      if (text != null && text.isNotEmpty) lines.add((m, text));
    }
    if (lines.isEmpty) {
      phase = _Phase.listening;
      caption = chat.notice ?? '未收到回复';
      notifyListeners();
      _listen();
      return;
    }
    unawaited(_speak(lines.reversed));
  }

  Future<void> _speak(Iterable<(Message, String)> lines) async {
    final ticket = ++_turn;
    final remote = chat.dshConnection;
    final output = chat.voiceOutput;
    final currentRole = chat.role(role.name);
    final profile = output.settings.value.synthesis(
      currentRole.voiceOutput,
      currentRole.accountVoice,
    );
    final rate = profile?.usesPlaybackRate == true
        ? currentRole.voicePlaybackRate
        : 1.0;
    for (final (message, text) in lines) {
      if (ended || ticket != _turn) return;
      caption = text;
      if (!_foreground ||
          !VoiceOutput.supportsPlayback ||
          profile == null ||
          (message.voice?.clip == null && remote == null)) {
        if (_foreground) {
          playbackError = profile == null ? '请先选择音色' : '语音播放失败';
        }
        caption = lines.map((line) => line.$2).join('\n');
        break;
      }
      phase = _Phase.speaking;
      notifyListeners();
      try {
        final id = message.voice?.provider == profile.id
            ? message.voice?.clip
            : null;
        final clip = id == null ? null : await output.clipDetails(id);
        if (ended || ticket != _turn) return;
        if (id != null && clip != null) {
          await playback.playClip(id, clip, rate: rate);
        } else if (remote != null) {
          await playback.readAloud(
            remote,
            profile,
            message.id,
            text,
            rate: rate,
          );
        } else {
          playbackError = '语音播放失败';
          break;
        }
      } on Exception catch (error) {
        if (ended || ticket != _turn) return;
        playbackError =
            error is DshRemoteError && error.code == 'features/speech'
            ? error.message
            : '语音播放失败';
        caption = lines.map((line) => line.$2).join('\n');
        break;
      }
    }
    if (ticket == _turn && !ended) interrupt();
  }

  void interrupt() {
    _turn++;
    playback.reset();
    phase = _Phase.listening;
    notifyListeners();
    _listen();
  }

  void end() {
    if (ended) return;
    ended = true;
    _turn++;
    _clock.stop();
    _connecting?.cancel();
    _timer?.cancel();
    chat.removeListener(_chatChanged);
    WidgetsBinding.instance.removeObserver(this);
    _cancelCapture();
    _events?.cancel();
    playback.close();
  }

  @override
  void dispose() {
    end();
    _typing.dispose();
    mute.dispose();
    elapsed.dispose();
    draft.dispose();
    super.dispose();
  }
}
