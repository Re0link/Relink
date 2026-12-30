import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'chat_failure_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'dsh_remote.dart';

const voiceChannel = MethodChannel('app.rp.preview/chat_speech');
const voiceEvents = EventChannel('app.rp.preview/chat_speech/events');
final speechEvents = voiceEvents.receiveBroadcastStream();
int _nextId = 0;
int nextSpeechId() => ++_nextId;

class VoiceHold extends ChangeNotifier {
  VoiceHold(this.origin);
  final Offset origin;
  bool _cancelling = false;
  bool released = false;
  bool interrupted = false;

  bool get cancelling => _cancelling;

  void move(Offset value) {
    final next = value.dy - origin.dy < -68;
    if (released || next == _cancelling) return;
    _cancelling = next;
    notifyListeners();
  }

  void release({bool interrupted = false}) {
    if (released) return;
    this.interrupted = interrupted;
    released = true;
    notifyListeners();
  }
}

Future<bool> hasInlineVoice() async {
  try {
    return await voiceChannel.invokeMethod<bool>('available') == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

Future<String?> openVoiceInput(
  BuildContext context, {
  required VoiceHold hold,
  required DshRemote remote,
}) {
  final result = Completer<String?>();
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  LocalHistoryEntry? history;

  void finish(String? text) {
    if (result.isCompleted) return;
    result.complete(text);
    final back = history;
    history = null;
    back?.remove();
    entry.remove();
    entry.dispose();
  }

  // Pushing a Navigator route cancels active pointers, including the finger
  // that is still holding the microphone. Keep the current route instead.
  final body = InheritedTheme.captureAll(
    context,
    Stack(
      fit: StackFit.expand,
      children: [
        ModalBarrier(onDismiss: () => finish(null), semanticsLabel: uiLabel(context, '取消录音')),
        _VoiceInput(hold: hold, remote: remote, onFinished: finish),
      ],
    ),
  );
  entry = OverlayEntry(builder: (_) => body);
  if (ModalRoute.of(context) case final route?) {
    history = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        history = null;
        finish(null);
      },
    );
    route.addLocalHistoryEntry(history!);
  }
  overlay.insert(entry);
  return result.future;
}

class _VoiceInput extends StatefulWidget {
  const _VoiceInput({
    required this.hold,
    required this.remote,
    required this.onFinished,
  });
  final VoiceHold hold;
  final DshRemote remote;
  final ValueChanged<String?> onFinished;

  @override
  State<_VoiceInput> createState() => _VoiceInputState();
}

class _VoiceInputState extends State<_VoiceInput> with WidgetsBindingObserver {
  final _id = nextSpeechId();
  final _motion = _VoiceMotion();
  StreamSubscription<dynamic>? _subscription;
  Timer? _deadline;
  bool _finishing = false;
  bool _closing = false;
  bool _ready = false;
  bool _cancel = false;
  bool _received = false;
  String? _audio;

  Map<String, Object> get _session => {'id': _id};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.hold.addListener(_updateHold);
    _motion.cancelling = _cancel = widget.hold.cancelling;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _start();
    });
  }

  Future<void> _start() async {
    if (_closing) return;
    if (widget.hold.released) {
      _close();
      return;
    }
    _waitForReady();
    _subscription = speechEvents.listen((event) {
      if (_closing || event is! Map || event['id'] != _id) return;
      switch (event['type']) {
        case 'level':
          if (event['value'] case final num level
              when !_finishing && level.isFinite) {
            _markReady();
            _motion.setLevel(level.toDouble());
          }
        case 'ready':
          _markReady();
        case 'permission':
          _deadline?.cancel();
        case 'starting':
          if (!_finishing) _waitForReady();
      }
    }, onError: (Object _) {});
    try {
      final wave = await voiceChannel.invokeMethod<String>('start', _session);
      if (!mounted || _closing) return;
      _deadline?.cancel();
      _received = true;
      _audio = wave;
      _motion.setLevel(0);
      if (_finishing) {
        await _transcribe();
      } else if (wave == null) {
        _close();
      } else {
        setState(() {});
      }
    } on PlatformException catch (error) {
      if (!mounted || _closing) return;
      _fail(switch (error.code) {
        'speech_permission' => '需要麦克风权限才能语音输入',
        _ => '麦克风未启动，请重试',
      });
    } on MissingPluginException {
      if (mounted) _close();
    }
  }

  void _waitForReady() {
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 8), () => _fail('麦克风未启动，请重试'));
  }

  void _markReady() {
    if (_ready || _finishing || !mounted) return;
    _deadline?.cancel();
    setState(() => _ready = true);
  }

  void _fail(String message) {
    if (!mounted || _closing) return;
    _close();
    if (mounted) showChatError(context, message);
  }

  void _updateHold() {
    if (_closing || !mounted) return;
    final hold = widget.hold;
    if (_cancel != hold.cancelling && !_closing) {
      _motion.cancelling = hold.cancelling;
      setState(() => _cancel = hold.cancelling);
    }
    if (!hold.released) return;
    if (hold.cancelling || hold.interrupted) {
      _close();
    } else {
      _stop();
    }
  }

  void _stop() {
    if (_closing || _finishing) return;
    setState(() => _finishing = true);
    if (_received) {
      unawaited(_transcribe());
      return;
    }
    _motion.setLevel(0);
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 8), () => _fail('语音转写没有返回，请重试'));
    unawaited(_command('stop'));
  }

  Future<void> _transcribe() async {
    final wave = _audio;
    _audio = null;
    if (wave == null || wave.isEmpty) {
      _close();
      return;
    }
    try {
      final text = await widget.remote.transcribeVoice(wave);
      if (text.isEmpty) {
        _fail('没听清，请再说一次');
      } else {
        _close(text);
      }
    } on Exception {
      _fail('语音转写失败，请重试');
    }
  }

  Future<void> _command(String name) async {
    try {
      await voiceChannel.invokeMethod<void>(name, _session);
    } on PlatformException {
      if (name == 'stop' && mounted && !_closing) _close();
    } on MissingPluginException {
      if (name == 'stop' && mounted && !_closing) _close();
    }
  }

  void _close([String? result]) {
    if (_closing || !mounted) return;
    _closing = true;
    if (!_received) unawaited(_command('cancel'));
    widget.onFinished(result);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.hold.removeListener(_updateHold);
    unawaited(_subscription?.cancel());
    _deadline?.cancel();
    if (!_received && !_closing) unawaited(_command('cancel'));
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    final reduced = context.reducedMotion;
    _motion.reduced = reduced;
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final height = math.min(
            constraints.maxHeight,
            math.max(320 + safe, constraints.maxHeight * .46 + 12),
          );
          final waveBottom = math.min(86 + safe, height * .32);
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: height,
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('voice-arc'),
                      painter: _VoiceArc(
                        _motion,
                        dark: dark,
                        staticMotion: reduced,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: waveBottom - 20,
                height: 40,
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('voice-wave'),
                      painter: _VoiceWave(_motion, staticMotion: reduced),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: waveBottom + math.min(60, height * .18),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    uiLabel(context, _cancel
                        ? '松开取消'
                        : _finishing
                        ? '正在转写…'
                        : _received
                        ? '已录满 2 分钟，松手发送'
                        : !_ready
                        ? '正在开启麦克风…'
                        : '松手发送，上滑取消'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      shadows: [
                        Shadow(
                          color: Color(0x40324d8a),
                          blurRadius: 10,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _VoiceMotion extends ChangeNotifier {
  late final _ticker = Ticker(_step);
  final arc = ValueNotifier((entrance: 0.0, cancel: 0.0));
  static const count = 41;
  static final _barFades = _envelopes
      .map((value) => math.pow(value, .65).toDouble())
      .toList(growable: false);
  final bars = List<double>.filled(count, 0);
  static final _envelopes = List<double>.generate(count, (i) {
    final u = i / (count - 1) * 2 - 1;
    return math.exp(-u * u * 2.55);
  });
  double level = 0, energy = 0, time = 0;
  bool cancelling = false;
  bool _reduced = false;
  Duration? _previous;

  void setLevel(double value) {
    if (_reduced || level == value) return;
    level = value.clamp(0, 1);
    start();
  }

  set reduced(bool value) {
    _reduced = value;
    if (value) {
      stop();
    } else {
      start();
    }
  }

  void start() {
    if (!_ticker.isActive) _ticker.start();
  }

  void stop() {
    if (_ticker.isActive) _ticker.stop();
    _previous = null;
  }

  void _step(Duration elapsed) {
    final dt = ((elapsed - (_previous ?? elapsed)).inMicroseconds / 1000000)
        .clamp(0.0, .05);
    _previous = elapsed;
    time += dt;
    // Volume drives the bars. Once the fade finishes the background stays
    // cached until the finger crosses the cancellation threshold.
    final entrance = math.min(1.0, arc.value.entrance + dt * 5);
    final cancel = (arc.value.cancel + (cancelling ? 1 : -1) * dt * 6).clamp(
      0.0,
      1.0,
    );
    arc.value = (entrance: entrance, cancel: cancel);
    energy += (level - energy) * math.min(1, dt * (level > energy ? 17 : 6));
    var moving = level > 0 || energy > .001;
    for (var i = 0; i < count; i++) {
      final u = i / (count - 1) * 2 - 1;
      final phase = time * 5.1 + u.abs() * 10;
      final shape = .48 + .26 * math.sin(phase) + .19 * math.cos(phase * 1.63);
      final target = _envelopes[i] * energy * shape * (1 - cancel * .65);
      bars[i] +=
          (target - bars[i]) * math.min(1, dt * (target > bars[i] ? 18 : 9));
      moving = moving || bars[i] > .001;
    }
    notifyListeners();
    if (!moving && entrance == 1 && cancel == (cancelling ? 1 : 0)) stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    arc.dispose();
    super.dispose();
  }
}

class _VoiceArc extends CustomPainter {
  _VoiceArc(this.motion, {required this.dark, required this.staticMotion})
    : super(repaint: motion.arc);

  final _VoiceMotion motion;
  final bool dark, staticMotion;
  final _paint = Paint();
  Size? _lastSize;
  ui.Shader? _blue, _red;

  void _setArc(Size size) {
    _lastSize = size;
    final radius = math.max(size.width * 1.04, size.height);
    final center = Offset(size.width / 2, radius + size.height * .11);
    final fade = math.min(size.height * .59, 175.0) / radius;
    final surface = dark ? const Color(0xff1b1e26) : const Color(0xfff9fbfe);
    final stops = [0.0, 1 - fade, 1 - fade * .63, 1 - fade * .31, 1.0];
    ui.Shader arc(Color base, Color edge) => ui.Gradient.radial(
      center,
      radius,
      [base, base, edge, surface.withAlpha(206), surface.withAlpha(0)],
      stops,
    );
    _blue = arc(
      dark ? const Color(0xff315da2) : const Color(0xff619ffc),
      dark ? const Color(0xff456bad) : const Color(0xff8dbafe),
    );
    _red = arc(
      dark ? const Color(0xff8a414d) : const Color(0xffd77b85),
      dark ? const Color(0xff925460) : const Color(0xffe6a4a9),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (_lastSize != size) _setArc(size);
    final mix = staticMotion
        ? (motion.cancelling ? 1.0 : 0.0)
        : motion.arc.value.cancel;
    final entrance = staticMotion ? 1.0 : motion.arc.value.entrance;
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      _paint
        ..shader = mix >= 1 ? _red : _blue
        ..color = Colors.white.withValues(alpha: entrance),
    );
    if (mix > 0 && mix < 1) {
      canvas.drawRect(
        bounds,
        _paint
          ..shader = _red
          ..color = Colors.white.withValues(alpha: entrance * mix),
      );
    }
  }

  @override
  bool shouldRepaint(_VoiceArc old) =>
      old.motion != motion ||
      old.dark != dark ||
      old.staticMotion != staticMotion ||
      staticMotion;
}

class _VoiceWave extends CustomPainter {
  _VoiceWave(this.motion, {required this.staticMotion})
    : super(repaint: motion);

  final _VoiceMotion motion;
  final bool staticMotion;
  final _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final entrance = staticMotion ? 1.0 : motion.arc.value.entrance;
    final span = math.min(size.width * .72, 294.0);
    final centerY = size.height / 2;
    for (var i = 0; i < _VoiceMotion.count; i++) {
      final u = i / (_VoiceMotion.count - 1) * 2 - 1;
      final bar = staticMotion ? .14 * (1 - u.abs()) : motion.bars[i];
      final rect = Rect.fromCenter(
        center: Offset(size.width / 2 + u * span / 2, centerY),
        width: 2.5,
        height: 4 + 31 * bar,
      );
      final opacity = .72 * _VoiceMotion._barFades[i] + .17;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(1.25)),
        _paint..color = Colors.white.withValues(alpha: opacity * entrance),
      );
    }
  }

  @override
  bool shouldRepaint(_VoiceWave old) =>
      old.motion != motion || old.staticMotion != staticMotion;
}
