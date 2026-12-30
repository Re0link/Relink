import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_background.dart';
import 'chat_mist.dart';
import 'composer.dart';
import 'composer_geometry.dart' show mistInputHeight, mistRestingHeight;
import 'controls.dart';
import 'message_timeline.dart';
import 'timeline_viewport.dart';

const chatHeaderHeight = 52.0;
const chatMessageBottomGap = 26.0;
// Messages continue past the top corners, fading out before the bottom corners.
// The timeline adds this same distance to its tail padding and jump button.
const chatComposerUnderlay = mistInputHeight * .75;
// Keep the fade below the last message and its actions, even with a tall header.
const _composerFadeOverlap = 10.0;

class ChatTranscriptTransition extends StatelessWidget {
  const ChatTranscriptTransition({
    super.key,
    required this.identity,
    required this.skipFade,
    required this.child,
  });

  final Object? identity;
  final bool skipFade;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = context.reducedMotion;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: TweenAnimationBuilder<double>(
          key: ValueKey(identity),
          tween: Tween(begin: skipFade || reducedMotion ? 1 : 0, end: 1),
          duration: Duration(milliseconds: reducedMotion ? 0 : 190),
          // Fade only the incoming transcript so previous actions cannot linger.
          builder: (_, opacity, child) =>
              Opacity(opacity: opacity, child: child),
          child: child,
        ),
      ),
    );
  }
}

class ChatConversationBody extends StatefulWidget {
  const ChatConversationBody({
    super.key,
    required this.color,
    required this.composerFocus,
    required this.readingInset,
    required this.header,
    required this.timeline,
    required this.composer,
    this.tailEnd,
    this.notices = const [],
    this.background,
    this.backdrop,
  });

  final Color color;
  final FocusNode composerFocus;
  final double readingInset;
  final ValueListenable<MessageTailEnd?>? tailEnd;
  final Widget header, timeline, composer;
  final List<Widget> notices;
  final ChatBackground? background;
  final Widget? backdrop;

  @override
  State<ChatConversationBody> createState() => _ChatConversationBodyState();
}

class _ChatConversationBodyState extends State<ChatConversationBody>
    with SingleTickerProviderStateMixin {
  final _keyboardMotion = ValueNotifier<KeyboardMotion>((
    animating: false,
    visible: false,
  ));
  StreamSubscription<KeyboardMotion>? _keyboardSubscription;
  Ticker? _imeVsync;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // Request the next vsync before Android delivers its next inset, which
      // can arrive after Flutter's frame request deadline. Position still comes
      // from Android, and the ticker does no layout or state updates itself.
      final vsync = _imeVsync = createTicker((_) {});
      _keyboardSubscription = androidKeyboardMotion.listen(
        (motion) {
          if (!mounted) return;
          final acceptsMotion =
              widget.composerFocus.hasFocus || _keyboardMotion.value.visible;
          final next = acceptsMotion
              ? motion
              : (animating: false, visible: false);
          if (next.animating && !vsync.isActive) vsync.start();
          if (!next.animating) vsync.stop();
          _keyboardMotion.value = next;
        },
        onError: (Object _) {
          if (!mounted) return;
          vsync.stop();
          _keyboardMotion.value = (animating: false, visible: false);
        },
      );
    }
  }

  @override
  void dispose() {
    unawaited(_keyboardSubscription?.cancel());
    _imeVsync?.dispose();
    _keyboardMotion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final background = widget.background;
    final content = Stack(
      fit: StackFit.expand,
      children: [
        ?background,
        ?widget.backdrop,
        Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Builder(
                    builder: (context) => TimelineViewport(
                      keyboard: _keyboardMotion,
                      tailEnd: widget.tailEnd,
                      topInset: widget.readingInset,
                      bottomUnderlay: chatComposerUnderlay,
                      fadeSurface:
                          WallpaperMist.of(context) || widget.backdrop != null
                          ? null
                          : widget.color,
                      content: widget.timeline,
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    // The IME moves the transcript underneath this fixed header.
                    // Retain its drawing commands while the backdrop changes.
                    child: RepaintBoundary(
                      child: SafeArea(bottom: false, child: widget.header),
                    ),
                  ),
                ],
              ),
            ),
            Stack(
              clipBehavior: Clip.none,
              children: [
                // Anchor the fade to the input, not the changing IME inset.
                // Reuse its painting during scroll and keyboard frames.
                Positioned(
                  top: -_composerFadeOverlap,
                  left: 0,
                  right: 0,
                  height: mistRestingHeight + _composerFadeOverlap,
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: ChatEdgeHaze(color: widget.color, bottom: true),
                    ),
                  ),
                ),
                Positioned.fill(
                  top: mistRestingHeight,
                  child: IgnorePointer(child: ColoredBox(color: widget.color)),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [...widget.notices, widget.composer],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    return background?.withTimestampContrast(
          surface: widget.color,
          child: content,
        ) ??
        content;
  }
}
