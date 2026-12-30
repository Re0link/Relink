part of 'voice_call.dart';

enum _CallMark { handset, mic, muted }

class _CallIcon extends CustomPainter {
  const _CallIcon(this.mark, this.color);
  final _CallMark mark;
  final Color color;

  static final _receiver = Path()
    ..moveTo(12, 5.5)
    ..cubicTo(6.85, 5.5, 2.16, 7.54, .44, 11.95)
    ..cubicTo(-.1, 13.33, -.04, 14.76, .42, 16.28)
    ..cubicTo(.79, 17.52, 1.93, 18.06, 3.19, 17.64)
    ..lineTo(6.76, 16.42)
    ..cubicTo(7.8, 16.07, 8.3, 15.19, 8.1, 14.12)
    ..lineTo(7.72, 12.06)
    ..cubicTo(7.44, 10.61, 8.68, 9.85, 12, 9.85)
    ..cubicTo(15.32, 9.85, 16.56, 10.61, 16.28, 12.06)
    ..lineTo(15.9, 14.12)
    ..cubicTo(15.7, 15.19, 16.2, 16.07, 17.24, 16.42)
    ..lineTo(20.81, 17.64)
    ..cubicTo(22.07, 18.06, 23.21, 17.52, 23.58, 16.28)
    ..cubicTo(24.04, 14.76, 24.1, 13.33, 23.56, 11.95)
    ..cubicTo(21.84, 7.54, 17.15, 5.5, 12, 5.5)
    ..close();

  static final _mic = Path()
    ..addRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(8.1, 1.35, 15.9, 13.6),
        const Radius.circular(3.9),
      ),
    )
    ..moveTo(3.8, 9.9)
    ..cubicTo(3.8, 14.52, 7.4, 18, 12, 18)
    ..cubicTo(16.6, 18, 20.2, 14.52, 20.2, 9.9)
    ..moveTo(12, 18)
    ..lineTo(12, 22.5)
    ..moveTo(8.6, 22.5)
    ..lineTo(15.4, 22.5);

  static final _muteMask = Path()
    ..moveTo(0, 3.3)
    ..lineTo(20.7, 24)
    ..lineTo(0, 24)
    ..close()
    ..moveTo(3.3, 0)
    ..lineTo(24, 20.7)
    ..lineTo(24, 0)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = color;
    if (mark == _CallMark.handset) {
      canvas.drawPath(_receiver, ink);
      return;
    }
    ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.05
      ..strokeCap = StrokeCap.round;
    if (mark == _CallMark.muted) {
      canvas.drawLine(const Offset(2.8, 2.8), const Offset(21.2, 21.2), ink);
      canvas.clipPath(_muteMask);
    }
    canvas.drawPath(_mic, ink);
  }

  @override
  bool shouldRepaint(_CallIcon old) => old.mark != mark || old.color != color;
}

class _Corners extends CustomPainter {
  const _Corners(this.color, {this.inward = false});
  final Color color;
  final bool inward;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.translate(size.width / 2, size.height / 2);
    final edge = size.width * .4;
    final inner = size.width * .15;
    final corner = inward ? inner : edge;
    final tip = inward ? edge : inner;
    final path = Path()
      ..moveTo(tip, corner)
      ..lineTo(corner, corner)
      ..lineTo(corner, tip);
    for (var i = 0; i < 4; i++) {
      canvas.drawPath(path, ink);
      canvas.rotate(math.pi / 2);
    }
  }

  @override
  bool shouldRepaint(_Corners old) =>
      old.color != color || old.inward != inward;
}

class _Backdrop extends StatefulWidget {
  const _Backdrop(this.call, this.aura, this.speaking);
  final _Call call;
  final bool aura, speaking;
  @override
  State<_Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<_Backdrop>
    with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2300),
  );
  late final _scale = Tween(
    begin: 1.0,
    end: 1.024,
  ).animate(_breath.drive(CurveTween(curve: Curves.easeInOut)));
  late final _art = _picture();

  Widget _picture() {
    final c = widget.call;
    final asset = c.role.card ?? c.role.image;
    final source =
        c.chat.roleCover(c.role.name).value?.image ??
        (asset == null
            ? c.chat.rolePhoto(c.role.name).value?.image
            : AssetImage('assets/characters/$asset'));
    const fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff857786), Color(0xff536378), Color(0xff23303e)],
        ),
      ),
    );
    return source == null
        ? fallback
        : Image(
            image: source,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -.76),
            errorBuilder: (_, _, _) => fallback,
          );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Backdrop old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (!context.reducedMotion && !widget.aura && widget.speaking) {
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else if (_breath.isAnimating) {
      _breath.animateBack(0, duration: const Duration(milliseconds: 300));
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = Duration(milliseconds: context.reducedMotion ? 0 : 420);
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _BreathingLayer(
            scale: widget.aura ? const AlwaysStoppedAnimation(1.0) : _scale,
            child: RepaintBoundary(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _art,
                  AnimatedOpacity(
                    opacity: widget.aura ? 1 : 0,
                    duration: duration,
                    child: ColoredBox(
                      color: Colors.black38,
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 38,
                          sigmaY: 38,
                          tileMode: TileMode.clamp,
                        ),
                        child: ColorFiltered(
                          colorFilter: const ColorFilter.mode(
                            Color(0x66000000),
                            BlendMode.srcATop,
                          ),
                          child: _art,
                        ),
                      ),
                    ),
                  ),
                  if (!widget.aura)
                    ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.white38, _white],
                        stops: [.48, .657, .854],
                      ).createShader(bounds),
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 22,
                          sigmaY: 22,
                          tileMode: TileMode.clamp,
                        ),
                        child: _art,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 150,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x900a0c12),
                    Color(0x2e0a0c12),
                    Color(0x000a0c12),
                  ],
                  stops: [0, .56, 1],
                ),
              ),
            ),
          ),
          const Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: .58,
              widthFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x000c0e14),
                      Color(0x470c0e14),
                      Color(0xa30c0e14),
                      Color(0xd60a0c12),
                    ],
                    stops: [0, .32, .68, 1],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BreathingLayer extends StatelessWidget {
  const _BreathingLayer({required this.scale, required this.child});
  final Animation<double> scale;
  final Widget child;

  @override
  Widget build(BuildContext context) => Flow(
    clipBehavior: Clip.none,
    delegate: _ScaleLayer(scale),
    children: [child],
  );
}

class _ScaleLayer extends FlowDelegate {
  _ScaleLayer(this.scale) : super(repaint: scale);
  final Animation<double> scale;

  @override
  void paintChildren(FlowPaintingContext context) {
    final factor = scale.value;
    final offset = context.size.center(Offset.zero) * (1 - factor);
    context.paintChild(
      0,
      transform: Matrix4.identity()
        ..translateByDouble(offset.dx, offset.dy, 0, 1)
        ..scaleByDouble(factor, factor, 1, 1),
    );
  }

  @override
  bool shouldRepaint(_ScaleLayer oldDelegate) => oldDelegate.scale != scale;
}

class _Wave extends StatefulWidget {
  const _Wave(this.call);
  final _Call call;

  @override
  State<_Wave> createState() => _WaveState();
}

class _WaveState extends State<_Wave> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reducedMotion) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: const ValueKey('call-wave'),
      size: const Size(120, 64),
      painter: _Pills(_clock, widget.call, widget.call.phase),
    ),
  );
}

class _Pills extends CustomPainter {
  // Frame ticks go straight to this boundary. Keep the transcript, portrait
  // and captions out of the animation (voice call paints only the wave).
  _Pills(this.clock, this.call, this.phase) : super(repaint: clock);
  final Animation<double> clock;
  final _Call call;
  final _Phase phase;

  final _ink = Paint();
  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value * 2 * math.pi;
    final talking = phase == _Phase.speaking;
    final count = talking ? 5 : 3;
    const width = 10.0;
    for (int i = 0; i < count; i++) {
      final d = i - (count - 1) / 2;
      final s = .5 + .5 * math.sin(t * 4 + d * 1.15);
      double h = width, y = 0, opacity = .96;
      if (phase == _Phase.thinking || phase == _Phase.recognizing) {
        y = (s - .5) * 11;
        opacity = .52 + .46 * s;
      } else if (phase == _Phase.ringing) {
        h += s * 7;
        opacity = .55 + .4 * s;
      } else {
        final weight = const [.58, .86, 1, .86, .58][d.toInt() + 2];
        final energy = talking ? .62 + .32 * math.sin(t * 5) : call.level;
        h +=
            33 *
            energy *
            weight *
            (.55 + .45 * math.sin(t * (6 + i) + i * 1.4));
        if (d.abs() == 2) opacity = .78;
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(size.width / 2 + d * 18, size.height / 2 + y),
            width: width,
            height: h,
          ),
          Radius.circular(width / 2),
        ),
        _ink..color = _white.withValues(alpha: opacity),
      );
    }
  }

  @override
  bool shouldRepaint(_Pills old) => old.phase != phase;
}

enum _Symbol { handset, keyboard, captions, off }

class _Glyph extends CustomPainter {
  const _Glyph(this.symbol);
  final _Symbol symbol;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = _white
      ..strokeCap = StrokeCap.round;
    if (symbol == _Symbol.handset) {
      canvas.drawPath(
        Path()
          ..moveTo(17, 1.2)
          ..cubicTo(10.4, 1.2, 4.6, 3.5, 1.5, 7.1)
          ..relativeCubicTo(-.8, .9, -.9, 2.2, -.2, 3.2)
          ..relativeLineTo(1.6, 2.3)
          ..relativeCubicTo(.7, 1, 2, 1.3, 3.1, .8)
          ..relativeLineTo(3.5, -1.5)
          ..relativeCubicTo(1, -.4, 1.6, -1.4, 1.6, -2.5)
          ..lineTo(11.1, 8.1)
          ..cubicTo(13, 7.6, 15, 7.3, 17, 7.3)
          ..cubicTo(19, 7.3, 21, 7.6, 22.9, 8.1)
          ..relativeLineTo(0, 1.3)
          ..relativeCubicTo(0, 1.1, .6, 2.1, 1.6, 2.5)
          ..relativeLineTo(3.5, 1.5)
          ..relativeCubicTo(1.1, .5, 2.4, .2, 3.1, -.8)
          ..relativeLineTo(1.6, -2.3)
          ..relativeCubicTo(.7, -1, .6, -2.3, -.2, -3.2)
          ..cubicTo(29.4, 3.5, 23.6, 1.2, 17, 1.2)
          ..close(),
        ink,
      );
      return;
    }
    final keys = symbol == _Symbol.keyboard;
    ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    if (symbol == _Symbol.off) ink.color = Colors.white54;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: const Offset(12, 12),
          width: 20,
          height: keys ? 14 : 16,
        ),
        Radius.circular(keys ? 3 : 4),
      ),
      ink,
    );
    if (keys) {
      ink.style = PaintingStyle.fill;
      for (var i = 0; i < 5; i++) {
        for (var j = 0; j < 2; j++) {
          canvas.drawCircle(Offset(5.6 + i * 3.2, 8.8 + j * 3.1), .92, ink);
        }
      }
      canvas.drawLine(const Offset(8.5, 15.2), const Offset(15.5, 15.2), ink);
    } else if (symbol == _Symbol.off) {
      canvas.drawLine(const Offset(4, 2), const Offset(20, 22), ink);
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(5.8, 10.8)
          ..lineTo(8.3, 10.8)
          ..moveTo(12, 10.8)
          ..lineTo(18.2, 10.8)
          ..moveTo(5.8, 15)
          ..lineTo(12.4, 15)
          ..moveTo(16.1, 15)
          ..lineTo(18.2, 15),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_Glyph old) => old.symbol != symbol;
}
