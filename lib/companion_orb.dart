import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'controls.dart';

const _draftSide = 104.0;

class CloudPortrait extends StatefulWidget {
  const CloudPortrait({super.key, this.draft = false});
  final bool draft;

  @override
  State<CloudPortrait> createState() => _CloudPortraitState();
}

class _CloudPortraitState extends State<CloudPortrait>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  );

  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCloud());
  }

  Future<void> _loadCloud() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/draft_cloud.frag',
      );
      if (!mounted) return;
      final shader = program.fragmentShader()..setFloat(0, 1 / _draftSide);
      setState(() => _shader = shader);
      _syncMotion();
    } catch (error) {
      debugPrint('Draft cloud shader: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  void _syncMotion() {
    if (_shader == null ||
        context.reducedMotion ||
        !TickerMode.valuesOf(context).enabled) {
      _time.stop();
    } else if (!_time.isAnimating) {
      _time.repeat();
    }
  }

  @override
  void dispose() {
    _time.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: ValueKey(widget.draft ? 'draft-orb' : 'assistant-cloud'),
      size: const Size.square(_draftSide),
      painter: _CloudOrb(_time, _shader, widget.draft),
    ),
  );
}

class _CloudOrb extends CustomPainter {
  _CloudOrb(this.time, this.shader, this.circle) : super(repaint: time);

  final bool circle;
  final Animation<double> time;
  final ui.FragmentShader? shader;
  static const _radius = _draftSide / 2;
  static const _center = Offset(_radius, _radius);
  static final _sky = ui.Gradient.linear(
    const Offset(32, 0),
    const Offset(68, _draftSide),
    const [
      Color(0xff009bea),
      Color(0xff00aff9),
      Color(0xffe0f5ff),
      Color(0xff94d8ff),
    ],
    const [0, .42, .62, 1],
  );
  late final _paint = Paint()..shader = shader ?? _sky;

  @override
  void paint(Canvas canvas, Size size) {
    // Each tick changes only the flow direction. Reuse the shader and keep
    // the antialiased silhouette independent of the cloud motion.
    final phase = time.value * 2 * math.pi;
    shader
      ?..setFloat(1, math.cos(phase))
      ..setFloat(2, math.sin(phase));
    canvas.save();
    canvas.scale(size.width / _draftSide, size.height / _draftSide);
    if (circle) {
      canvas.drawCircle(_center, _radius, _paint);
    } else {
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, _draftSide, _draftSide),
        _paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CloudOrb oldDelegate) =>
      oldDelegate.shader != shader ||
      oldDelegate.time != time ||
      oldDelegate.circle != circle;
}
