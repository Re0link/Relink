part of 'voice_call.dart';

const _white = Color(0xffffffff);

String _time(int seconds) =>
    '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';

class VoiceCallStamp extends StatelessWidget {
  const VoiceCallStamp(this.seconds, {this.companion = false, super.key});
  final List<int> seconds;
  final bool companion;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final value in seconds)
        Padding(
          padding: companion
              ? const EdgeInsets.only(top: companionMessageGap)
              : const EdgeInsets.symmetric(vertical: 8),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                mistIcon('phone', 14, context.secondaryText),
                Text(
                  uiLabel(context, '语音通话 {0}', [_time(value)]),
                  style: TextStyle(fontSize: 12, color: context.secondaryText),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class _InlineControls extends StatelessWidget {
  const _InlineControls(this.call);
  final _Call call;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    Widget button(String label, VoidCallback tap, Widget icon) => _Button(
      label,
      tap,
      SizedBox.square(dimension: 48, child: Center(child: icon)),
    );
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.chatControl,
          border: Border.all(color: c.soft, width: .6),
          borderRadius: BorderRadius.circular(26),
          boxShadow: c.pill,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(
              '挂断',
              call.leaveRoom,
              CustomPaint(
                size: const Size.square(24),
                painter: _CallIcon(
                  _CallMark.handset,
                  c.dark ? const Color(0xffff6965) : const Color(0xffd52c39),
                ),
              ),
            ),
            _Mic(call, color: c.fg),
            button(
              '全屏通话',
              call.expand,
              CustomPaint(size: const Size.square(22), painter: _Corners(c.fg)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Mic extends StatelessWidget {
  const _Mic(this.call, {required this.color});
  final _Call call;
  final Color color;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: call.mute,
    builder: (_, muted, _) => _Button(
      muted ? '取消静音' : '静音',
      call.toggleMute,
      SizedBox.square(
        dimension: 48,
        child: Center(
          child: CustomPaint(
            size: const Size.square(24),
            painter: _CallIcon(
              muted ? _CallMark.muted : _CallMark.mic,
              muted ? const Color(0xffed5656) : color,
            ),
          ),
        ),
      ),
    ),
  );
}

class _InlineStatus extends StatelessWidget {
  const _InlineStatus(this.call);
  final _Call call;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: call,
    builder: (context, _) => Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Text(
        uiLabel(context, call.phase == _Phase.ringing ? '正在接通…' : call.label),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          height: 1.25,
          color: context.secondaryText,
        ),
      ),
    ),
  );
}

class _Identity extends StatelessWidget {
  const _Identity(this.call);
  final _Call call;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,

    children: [
      Text(
        call.role.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: _white,
          fontSize: 16.5,
          height: 1.2,
          fontWeight: FontWeight.w600,
          shadows: const [
            Shadow(color: Colors.black38, blurRadius: 12, offset: Offset(0, 2)),
          ],
        ),
      ),
      const SizedBox(height: 2),
      RepaintBoundary(
        child: ValueListenableBuilder(
          valueListenable: call.elapsed,
          builder: (_, seconds, _) => Text(
            uiLabel(
              context,
              call.phase == _Phase.ringing ? '正在接通…' : _time(seconds),
            ),
            style: TextStyle(
              color: Colors.white70,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              height: 1.22,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    ],
  );
}

class _CallInsets extends StatelessWidget {
  const _CallInsets({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}

class _CallPage extends StatelessWidget {
  const _CallPage(this.call, this.collapse);
  final VoidCallback collapse;
  final _Call call;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    key: const ValueKey('call-fullscreen'),
    value: SystemUiOverlayStyle.light,
    child: Material(
      color: const Color(0xff13151d),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: ListenableBuilder(
          listenable: call,
          builder: (context, _) {
            return Stack(
              fit: StackFit.expand,
              children: [
                _Backdrop(call, call.aura, call.phase == _Phase.speaking),
                IgnorePointer(
                  child: AnimatedOpacity(
                    duration: Duration(
                      milliseconds: context.reducedMotion ? 0 : 240,
                    ),
                    opacity: call.typing ? 1 : 0,
                    child: const ColoredBox(color: Colors.black26),
                  ),
                ),
                SafeArea(
                  child: _CallInsets(
                    child: LayoutBuilder(
                      builder: (context, limits) {
                        final compact = limits.maxHeight < 500;
                        return Column(
                          children: [
                            SizedBox(
                              height: math.min(52, limits.maxHeight * .23),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                ),
                                child: Row(
                                  children: [
                                    _circle(
                                      context,
                                      '返回聊天',
                                      const CustomPaint(
                                        size: Size.square(21),
                                        painter: _Corners(_white, inward: true),
                                      ),
                                      collapse,
                                    ),
                                    const SizedBox(width: 48),
                                    Expanded(child: _Identity(call)),
                                    _Mic(call, color: _white),
                                    _circle(
                                      context,
                                      '切换立绘或柔焦',
                                      const Icon(
                                        Icons.portrait_rounded,
                                        color: _white,
                                        size: 18,
                                      ),
                                      call.toggleMode,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (!call.typing)
                              SizedBox(
                                height: math.min(
                                  math.max(
                                    0.0,
                                    limits.maxHeight - (compact ? 260 : 345),
                                  ),
                                  callPortraitOffset(context) +
                                      callPortraitSide(context, full: true) -
                                      24,
                                ),
                              ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                ),
                                child: Column(
                                  children: [
                                    Expanded(
                                      child: Align(
                                        alignment: Alignment.bottomCenter,
                                        child: _Captions(
                                          call.caption,
                                          call.phase,
                                          call.subtitles,
                                        ),
                                      ),
                                    ),
                                    SizedBox(height: compact ? 0 : 14),
                                    if (limits.maxHeight >= 260)
                                      _Stage(call, compact),
                                    SizedBox(height: compact ? 6 : 18),
                                    AnimatedSwitcher(
                                      duration: Duration(
                                        milliseconds: context.reducedMotion
                                            ? 0
                                            : 220,
                                      ),
                                      transitionBuilder: (child, animation) =>
                                          SizeTransition(
                                            sizeFactor: animation,
                                            child: FadeTransition(
                                              opacity: animation,
                                              child: child,
                                            ),
                                          ),
                                      child: call.typing
                                          ? _TypeBar(call)
                                          : null,
                                    ),
                                    SizedBox(
                                      height: math.min(
                                        98,
                                        limits.maxHeight * .31,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: _Controls(call),
                                      ),
                                    ),
                                    SizedBox(height: compact ? 6 : 32),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _circle(
    BuildContext context,
    String label,
    Widget icon,
    VoidCallback tap,
  ) => _Button(
    label,
    tap,
    SizedBox.square(
      dimension: 44,
      child: Center(
        child: _Disc(size: 38, fill: const Color(0x1fffffff), child: icon),
      ),
    ),
  );
}

class _Captions extends StatelessWidget {
  const _Captions(this.text, this.phase, this.visible);
  final String text;
  final _Phase phase;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final waiting = phase == _Phase.ringing;
    final user = phase == _Phase.thinking;
    final line = waiting ? '等待对方接听…' : text;
    final aside = user || waiting
        ? null
        : RegExp(r'[（(][^（）()\n]+[）)]$').firstMatch(line);
    final duration = Duration(milliseconds: context.reducedMotion ? 0 : 300);
    return AnimatedOpacity(
      duration: duration,
      opacity: visible ? 1 : 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: SingleChildScrollView(
            primary: false,
            child: AnimatedSwitcher(
              duration: duration,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, .12),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: Column(
                key: ValueKey((line, user)),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    aside == null
                        ? line
                        : line.substring(0, aside.start).trim(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: waiting
                          ? Colors.white70
                          : user
                          ? const Color(0xbbe6eeff)
                          : _white,
                      fontSize: waiting
                          ? 13
                          : user
                          ? 14.5
                          : 16.5,
                      fontWeight: waiting ? FontWeight.normal : FontWeight.w500,
                      height: 1.62,
                      letterSpacing: .25,
                      shadows: const [
                        Shadow(
                          color: Colors.black45,
                          blurRadius: 14,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                  if (aside != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: Text(
                        aside.group(0)!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          height: 1.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage(this.call, this.compact);
  final _Call call;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final talking = call.phase == _Phase.speaking;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: talking
          ? call.interrupt
          : call._heard
          ? call.finishSpeech
          : null,
      child: SizedBox(
        width: double.infinity,
        height: compact ? 56 : 92,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(child: Center(child: _Wave(call))),
            DecoratedBox(
              decoration: BoxDecoration(
                color: talking ? Colors.white12 : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 3,
                  horizontal: 12,
                ),
                child: Text(
                  uiLabel(context, call.label),
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 12.5,
                    color: talking ? _white : const Color(0xc2ffffff),
                    letterSpacing: .25,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls(this.call);
  final _Call call;

  @override
  Widget build(BuildContext context) {
    Widget button(String name, VoidCallback tap, Widget disc) => _Button(
      name,
      tap,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(dimension: 68, child: Center(child: disc)),
          const SizedBox(height: 8),
          Text(
            name,
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.3,
              color: Color(0xc7ffffff),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
    return SizedBox(
      width: 282,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          button(
            call.typing ? '收起' : '打字',
            call.toggleType,
            _Disc(
              fill: call.typing
                  ? const Color(0xebffffff)
                  : const Color(0x24ffffff),
              child: call.typing
                  ? const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: Color(0xff16171c),
                      size: 24,
                    )
                  : const CustomPaint(
                      size: Size.square(24),
                      painter: _Glyph(_Symbol.keyboard),
                    ),
            ),
          ),
          button(
            '挂断',
            call.leaveRoom,
            const _Disc(
              size: 68,
              fill: Color(0xfff14635),
              child: CustomPaint(
                size: Size(34, 16),
                painter: _Glyph(_Symbol.handset),
              ),
            ),
          ),
          button(
            call.subtitles ? '字幕开' : '字幕关',
            call.toggleSubtitle,
            _Disc(
              fill: call.subtitles
                  ? Colors.white.withValues(alpha: .2)
                  : Colors.white10,
              child: CustomPaint(
                size: const Size.square(24),
                painter: _Glyph(
                  call.subtitles ? _Symbol.captions : _Symbol.off,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Disc extends StatelessWidget {
  const _Disc({this.size = 56, required this.fill, required this.child});
  final double size;
  final Color fill;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Duration(milliseconds: context.reducedMotion ? 0 : 180),
    height: size,
    width: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: fill,
      border: size == 68
          ? null
          : Border.all(
              color: Colors.white.withValues(alpha: fill.a.clamp(.14, .24)),
              width: .5,
            ),
      boxShadow: size == 68
          ? const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ]
          : null,
    ),
    child: Center(child: child),
  );
}

class _Button extends StatefulWidget {
  const _Button(this.label, this.tap, this.child);
  final String label;
  final VoidCallback tap;
  final Widget child;
  @override
  State<_Button> createState() => _ButtonState();
}

class _ButtonState extends State<_Button> {
  bool pressed = false;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: uiLabel(context, widget.label),
    excludeSemantics: true,
    onTap: widget.tap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => pressed = true),
      onTapCancel: () => setState(() => pressed = false),
      onTapUp: (_) => setState(() => pressed = false),
      onTap: widget.tap,
      child: AnimatedScale(
        scale: pressed ? .92 : 1,
        duration: Duration(milliseconds: context.reducedMotion ? 0 : 130),
        child: widget.child,
      ),
    ),
  );
}

class _TypeBar extends StatelessWidget {
  const _TypeBar(this.call);
  final _Call call;

  @override
  Widget build(BuildContext context) => Container(
    height: 46,
    constraints: const BoxConstraints(maxWidth: 326),
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.only(left: 14, right: 5),
    decoration: BoxDecoration(
      color: const Color(0x99181a22),
      borderRadius: BorderRadius.circular(28),
      border: Border.all(width: .5, color: Colors.white24),
    ),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: call.draft,
            autofocus: true,
            textInputAction: TextInputAction.send,
            onSubmitted: call.send,
            cursorColor: _white,
            style: const TextStyle(color: _white, fontSize: 13.5),
            decoration: InputDecoration.collapsed(
              hintText: uiLabel(context, '不方便出声？发句文字给 TA…'),
              hintStyle: TextStyle(color: Colors.white54, fontSize: 13.5),
            ),
          ),
        ),
        _Button(
          '发送',
          () => call.send(call.draft.text),
          const SizedBox(
            width: 40,
            height: 44,
            child: Center(
              child: _Disc(
                size: 34,
                fill: Color(0xebffffff),
                child: Icon(
                  Icons.arrow_upward_rounded,
                  color: Color(0xff16171c),
                  size: 19,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
