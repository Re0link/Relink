import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_beauty.dart';
import 'chat_display.dart';
import 'font_library.dart';
import 'chat_mist.dart';
import 'companion_chrome.dart';
import 'chat_failure_ui.dart';
import 'design_widgets.dart';
import 'message_menu.dart';
import 'voice_output.dart';
import 'voice_output_widgets.dart' show ConversationVoiceScope;

class ChatVoiceBubble extends StatefulWidget {
  const ChatVoiceBubble({
    super.key,
    required this.message,
    required this.output,
    required this.fallback,
    required this.user,
    this.companion = true,
    this.display = ChatDisplay.companionDefault,
    this.playbackRate = 1,
    this.frame,
    this.onQuote,
    this.onRetry,
    this.onRetryTurn,
    this.onDelete,
  });
  final VoiceMessage message;
  final VoiceOutput output;
  final bool user, companion;
  final ChatDisplay display;
  final double playbackRate;
  final Widget fallback;
  final Widget Function(Widget body, bool pointed)? frame;
  final void Function(String text, int seconds)? onQuote;
  final Future<bool> Function(VoiceOutputTurn turn)? onRetry;
  final VoidCallback? onDelete, onRetryTurn;

  @override
  State<ChatVoiceBubble> createState() => _ChatVoiceBubbleState();
}

class _ChatVoiceBubbleState extends State<ChatVoiceBubble> {
  // Only the matching row listens for its clip. Layout and animation frames
  // reuse the same future until the clip changes or is replaced.
  late Future<VoiceClip?> _clip = widget.output.clipDetails(
    widget.message.clip!,
  );
  VoiceOutputTurn? _retry;
  bool _menu = false, _pressed = false;
  String get _id => widget.message.clip!;

  @override
  void didUpdateWidget(ChatVoiceBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.clip != widget.message.clip ||
        oldWidget.output != widget.output) {
      _clip = widget.output.clipDetails(_id);
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  Future<void> _play(VoiceClip clip, {bool restart = false}) async {
    if (_retry != null) return;
    final playback = ConversationVoiceScope.of(context);
    try {
      if (!restart && clip.playback.value != null) {
        await _stop(clip);
        return;
      }
      final rate = widget.playbackRate;
      await (playback?.playClip(_id, clip, rate: rate) ??
          widget.output.playClip(_id, clip, rate: rate));
    } on Exception {
      if (mounted) showChatError(context, '语音播放失败');
    }
  }

  Future<void> _stop(VoiceClip clip) =>
      ConversationVoiceScope.of(context)?.stopClip(clip) ??
      widget.output.stopClip(clip);

  Future<void> _showMenu(VoiceClip clip, int seconds, Rect bounds) async {
    if (_menu || _retry != null) return;
    setState(() => _menu = true);
    final action = await _voiceMenu(
      context,
      bounds,
      widget.message,
      widget.output,
      user: widget.user,
      quote: widget.onQuote != null,
      retry: widget.onRetryTurn != null,
      synthesize: widget.onRetry != null,
      delete: widget.onDelete != null,
    );
    if (!mounted) return;
    setState(() => _menu = false);
    switch (action) {
      case MessageMenuAction.quote:
        widget.onQuote?.call(widget.message.transcript, seconds);
      case MessageMenuAction.retry:
        if (clip.playback.value != null) await _stop(clip);
        if (mounted) widget.onRetryTurn?.call();
      case MessageMenuAction.synthesize:
        await _regenerate(clip);
      case MessageMenuAction.replay:
        await _play(clip, restart: true);
      case MessageMenuAction.delete:
        widget.onDelete?.call();
      default:
        break;
    }
  }

  Future<void> _regenerate(VoiceClip clip) async {
    final retry = widget.onRetry;
    if (retry == null || _retry != null) return;
    final turn = _retry = VoiceOutputTurn();
    var success = false;
    try {
      if (clip.playback.value != null) await _stop(clip);
      if (!turn.cancelled) success = await retry(turn);
    } on Exception {
      success = false;
    }
    if (!mounted) return;
    _retry = null;
    if (success) {
      setState(() => _clip = widget.output.clipDetails(_id));
    } else {
      showChatError(context, '语音生成失败');
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<VoiceClip?>(
    future: _clip,
    builder: (context, snapshot) {
      final clip = snapshot.data;
      if (clip == null) {
        return snapshot.connectionState == ConnectionState.done
            ? widget.fallback
            : const SizedBox.shrink();
      }
      final seconds = math.max(
        1,
        (clip.duration.inMilliseconds / 1000).round(),
      );
      final expanded = widget.output.expandedClips.contains(_id);
      final look = ChatBeautyScope.of(
        context,
        widget.user ? BeautyPart.userBubble : BeautyPart.replyBubble,
      );
      final pointed =
          look.image == null &&
          widget.companion &&
          widget.display.bubbleShape == BubbleShape.tail;
      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: widget.user
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          ValueListenableBuilder(
            valueListenable: clip.playback,
            builder: (context, playback, _) =>
                _bar(context, clip, seconds, playback, look, pointed),
          ),
          if (expanded)
            _VoiceTranscript(
              widget.message.transcript,
              user: widget.user,
              onMenu: (_, bounds, _) => _showMenu(clip, seconds, bounds),
            ),
        ],
      );
      return widget.frame?.call(body, pointed) ?? body;
    },
  );

  Widget _bar(
    BuildContext context,
    VoiceClip clip,
    int seconds,
    VoiceClipPlayback? playback,
    BeautyStyle look,
    bool pointed,
  ) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final foreground = look.bubbleForeground(context, user: widget.user);
    final remaining = foreground.withValues(alpha: .38);
    final fill = look.image != null
        ? Colors.transparent
        : look.bubbleFill(
            context,
            user: widget.user,
            wallpaper: look.surface == null && WallpaperMist.of(context),
          );
    final corners = look.bubbleCorners(
      shape: widget.display.bubbleShape,
      companion: widget.companion,
      social: widget.display.social,
      user: widget.user,
    );
    final height = widget.companion ? widget.display.avatarSize : 40.0;
    const padding = EdgeInsets.only(left: 10, right: 14);
    Widget outline(Widget bar) => pointed
        ? ClipPath(
            clipper: BubbleTailClipper(widget.user, firstLineHeight: height),
            child: bar,
          )
        : look.artwork(bar);
    final length = math.log(1 + seconds.clamp(1, 60)) / math.log(41);
    final width = math.max(
      134.0,
      (78 + math.min(1, length) * 154).roundToDouble(),
    );
    final caption =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: widget.user ? TextDirection.rtl : TextDirection.ltr,
      children: [
        Flexible(
          child: Semantics(
            button: true,
            label: uiLabel(context, playback == null ? '播放语音，$seconds 秒' : '停止播放，$seconds 秒'),
            excludeSemantics: true,
            child: messageMenuTarget(
              onOpen: (_, bounds, _) => _showMenu(clip, seconds, bounds),
              child: GestureDetector(
                onTap: () {
                  TouchCue.tap.play();
                  _play(clip);
                },
                onTapDown: (_) => setState(() => _pressed = true),
                onTapCancel: () => setState(() => _pressed = false),
                onTapUp: (_) => setState(() => _pressed = false),
                child: AnimatedScale(
                  scale: _pressed ? .985 : 1,
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  curve: const Cubic(.22, 1, .36, 1),
                  child: outline(
                    AnimatedContainer(
                      key: const ValueKey('chat-voice-bar'),
                      duration: reduced
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      width: width + (pointed ? BubbleTailClipper.width : 0),
                      height: height,
                      decoration: BoxDecoration(
                        color: _menu || _pressed
                            ? Color.lerp(fill, foreground, .08)
                            : fill,
                        borderRadius: corners,
                        border: look.bubbleBorder(context),
                      ),
                      child: Padding(
                        padding: pointed
                            ? padding.add(BubbleTailClipper.inset(widget.user))
                            : padding,
                        child: Row(
                          textDirection: TextDirection.ltr,
                          spacing: 10,
                          children: [
                            Container(
                              key: const ValueKey('voice-control'),
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: foreground.withValues(
                                  alpha:
                                      Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? .20
                                      : .10,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: playback != null
                                  ? Icon(
                                      Icons.stop_rounded,
                                      color: foreground,
                                      size: 16,
                                    )
                                  : SvgPicture.string(
                                      '<svg viewBox="0 0 16 16"><path d="M3.6 4.1C3.6 2.5 5 1.8 6.4 2.6L13 6.4C14.5 7.3 14.5 8.7 13 9.6L6.4 13.4C5 14.2 3.6 13.5 3.6 11.9Z"/></svg>',
                                      key: const ValueKey('voice-play'),
                                      width: 14,
                                      height: 14,
                                      colorFilter: ColorFilter.mode(
                                        foreground,
                                        BlendMode.srcIn,
                                      ),
                                    ),
                            ),
                            Expanded(
                              child: RepaintBoundary(
                                child: _WaveProgress(
                                  playback,
                                  foreground,
                                  remaining,
                                ),
                              ),
                            ),
                            Text(
                              uiLabel(context, caption),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                color: foreground.withValues(alpha: .72),
                                fontSize: 12,
                                height: 1,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!widget.user && clip.unread && !widget.output.wasHeard(_id)) ...[
          const SizedBox(width: 8),
          Semantics(
            label: uiLabel(context, '未读语音'),
            child: SizedBox.square(
              dimension: 7,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xfff05252),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _VoiceTranscript extends StatelessWidget {
  const _VoiceTranscript(this.text, {required this.onMenu, required this.user});
  final bool user;
  final String text;
  final void Function(BuildContext, Rect, Offset) onMenu;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reduce ? 1 : 0, end: 1),
      duration: const Duration(milliseconds: 240),
      curve: const Cubic(.22, 1, .36, 1),
      builder: (_, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, -4 * (1 - value)),
          child: child,
        ),
      ),
      child: messageMenuTarget(
        onOpen: onMenu,
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 13),
          decoration: BoxDecoration(
            color: dark ? const Color(0xff1c1c20) : const Color(0xfff5f5f8),
            border: Border.all(
              width: .5,
              color: dark ? const Color(0x0fffffff) : const Color(0x0b0f121c),
            ),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontFamily: MessageFonts.of(context, user: user),
              fontSize: 14,
              height: 1.54,
              color: dark ? const Color(0xffe5e5ea) : const Color(0xff0d0d0d),
            ),
          ),
        ),
      ),
    );
  }
}

class _WaveProgress extends StatefulWidget {
  const _WaveProgress(this.playback, this.played, this.remaining);
  final VoiceClipPlayback? playback;
  final Color played, remaining;

  @override
  State<_WaveProgress> createState() => _WaveProgressState();
}

class _WaveProgressState extends State<_WaveProgress>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );

  void _sync() {
    final playback = widget.playback;
    if (playback == null) {
      _progress.reset();
    } else {
      _progress.duration = playback.duration;
      unawaited(_progress.forward(from: playback.fraction));
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.playback != null) _sync();
  }

  @override
  void didUpdateWidget(_WaveProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playback != oldWidget.playback) _sync();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: const ValueKey('chat-voice-waveform'),
    size: const Size.fromHeight(22),
    painter: _VoiceWaveform(_progress, widget.played, widget.remaining),
  );
}

class _VoiceWaveform extends CustomPainter {
  _VoiceWaveform(this.progress, this.played, this.remaining)
    : super(repaint: progress);

  final Animation<double> progress;
  final Color played, remaining;
  static const _heights = [
    18,
    9,
    8,
    6,
    22,
    15,
    16,
    8,
    21,
    6,
    14,
    6,
    12,
    20,
    9,
    7,
    14,
    14,
    9,
    21,
    19,
    10,
    10,
    22,
    12,
    20,
    18,
    6,
    9,
    8,
    7,
    20,
    12,
    10,
    9,
    12,
    11,
    19,
    7,
    22,
  ];
  Size? _size;
  late Path _bars;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Playback ticks only move the clip. The decorative bars depend on size
    // alone, so no audio decoding or path construction on each frame.
    if (_size != size) {
      _size = size;
      _bars = Path();
      final count = math.max(1, (size.width / 3.35).round());
      final step = size.width / count;
      for (var i = 0; i < count; i++) {
        final rect = Rect.fromCenter(
          center: Offset((i + .5) * step, size.height / 2),
          width: step * .61,
          height: size.height * _heights[i % _heights.length] / 22,
        );
        _bars.addRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(step / 2)),
        );
      }
    }
    final paint = Paint()..color = remaining;
    canvas.drawPath(_bars, paint);
    if (progress.value <= 0) return;
    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(0, 0, size.width * progress.value, size.height),
    );
    canvas.drawPath(_bars, paint..color = played);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VoiceWaveform old) =>
      old.progress != progress ||
      old.played != played ||
      old.remaining != remaining;
}

Future<bool> showPageVoiceMenu(
  BuildContext context,
  Rect bounds,
  VoiceMessage message,
  VoiceOutput output,
) async {
  await _voiceMenu(context, bounds, message, output);
  return output.expandedClips.contains(message.clip);
}

Future<MessageMenuAction?> _voiceMenu(
  BuildContext context,
  Rect bounds,
  VoiceMessage message,
  VoiceOutput output, {
  bool user = false,
  bool quote = false,
  bool retry = false,
  bool synthesize = false,
  bool delete = false,
}) async {
  final id = message.clip!;
  final action = await showMessageMenu(context, bounds, [
    output.expandedClips.contains(id)
        ? MessageMenuAction.hide
        : MessageMenuAction.transcribe,
    output.earpiece ? MessageMenuAction.speaker : MessageMenuAction.earpiece,
    MessageMenuAction.copy,
    if (quote) MessageMenuAction.quote,
    if (user)
      MessageMenuAction.replay
    else if (synthesize)
      MessageMenuAction.synthesize,
    if (!user && retry) MessageMenuAction.retry,
    if (delete) MessageMenuAction.delete,
  ]);
  if (!context.mounted) return null;
  switch (action) {
    case MessageMenuAction.transcribe:
      output.expandedClips.add(id);
    case MessageMenuAction.hide:
      output.expandedClips.remove(id);
    case MessageMenuAction.earpiece || MessageMenuAction.speaker:
      output.earpiece = action == MessageMenuAction.earpiece;
      designNotice(context, output.earpiece ? '已切换为听筒播放' : '已切换为扬声器播放');
    case MessageMenuAction.copy:
      await Clipboard.setData(ClipboardData(text: message.transcript));
      if (context.mounted) designNotice(context, '已复制语音文字');
    default:
      return action;
  }
  return null;
}
