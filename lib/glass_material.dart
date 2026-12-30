import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show
        BackdropFilterLayer,
        LayerHandle,
        MatrixUtils,
        PaintingContext,
        RenderProxyBox;
import 'package:material_ui/material_ui.dart';

Future<ui.FragmentProgram>? _glassProgram;

Future<ui.FragmentProgram> loadGlassProgram() =>
    _glassProgram ??= ui.FragmentProgram.fromAsset('shaders/dock_glass.frag');

Color trayGlassTint(bool dark) =>
    dark ? const Color(0x4d121216) : const Color(0x57ffffff);

final _trayFallbackBlurs = [
  for (final sigma in [6.0, 8.0])
    ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
];

ui.ImageFilter trayFallbackBlur(bool dark) => _trayFallbackBlurs[dark ? 1 : 0];

final _trayOpticalBlurs = [
  for (final sigma in [3.5, 4.5])
    ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
];

ui.ImageFilter trayOpticalBlur(bool dark) => _trayOpticalBlurs[dark ? 1 : 0];

class GlassBackdrop extends SingleChildRenderObjectWidget {
  const GlassBackdrop({
    super.key,
    required this.blur,
    required this.shader,
    required this.dark,
    this.drop = false,
    this.tray = false,
    required super.child,
  }) : assert(blur != null || shader != null);

  final ui.ImageFilter? blur;
  final ui.FragmentShader? shader;
  final bool dark, drop, tray;

  _GlassOptics _optics(BuildContext context) => (
    blur: blur,
    shader: shader,
    dark: dark,
    drop: drop,
    tray: tray,
    pixelRatio: MediaQuery.devicePixelRatioOf(context),
    viewport: View.of(context).physicalSize,
  );

  @override
  _RenderGlassBackdrop createRenderObject(BuildContext context) =>
      _RenderGlassBackdrop(_optics(context));

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderGlassBackdrop renderObject,
  ) => renderObject.optics = _optics(context);
}

typedef _GlassOptics = ({
  ui.ImageFilter? blur,
  ui.FragmentShader? shader,
  bool dark,
  bool drop,
  bool tray,
  double pixelRatio,
  Size viewport,
});

class _RenderGlassBackdrop extends RenderProxyBox {
  _RenderGlassBackdrop(this._optics);

  _GlassOptics _optics;
  final _refractionLayer = LayerHandle<BackdropFilterLayer>();
  Rect? _lastBounds;
  ui.ImageFilter? _filter;

  set optics(_GlassOptics value) {
    if (_optics == value) return;
    _optics = value;
    _lastBounds = null;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  ui.ImageFilter? _resolveRefraction() {
    final optics = _optics;
    final shader = optics.shader;
    if (shader == null) return null;
    final bounds = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    // Scrolling can change the pixels under the glass without moving its bounds.
    if (bounds == _lastBounds) return _filter!;
    final ratio = optics.pixelRatio;
    shader
      ..setFloat(2, ratio)
      ..setFloat(3, optics.drop ? 1 : 0)
      ..setFloat(4, bounds.left * ratio)
      ..setFloat(5, bounds.top * ratio)
      ..setFloat(6, bounds.width * ratio)
      ..setFloat(7, bounds.height * ratio)
      ..setFloat(8, optics.viewport.width)
      ..setFloat(9, optics.viewport.height)
      ..setFloat(10, optics.dark ? 1 : 0)
      ..setFloat(11, bounds.width / size.width)
      ..setFloat(12, bounds.height / size.height)
      ..setFloat(13, optics.dark && optics.drop && optics.blur == null ? 1 : 0)
      ..setFloat(14, optics.tray ? 1 : 0);
    final filter = ui.ImageFilter.shader(
      shader,
      filterQuality: FilterQuality.low,
    );
    _lastBounds = bounds;
    return _filter = filter;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) {
      layer = null;
      _refractionLayer.layer = null;
      return;
    }
    final blur = _optics.blur;
    final refraction = _resolveRefraction();
    final filterLayer =
        (layer as BackdropFilterLayer?) ?? BackdropFilterLayer();
    filterLayer.filter = blur ?? refraction!;
    layer = filterLayer;
    if (blur == null || refraction == null) {
      _refractionLayer.layer = null;
      context.pushLayer(filterLayer, super.paint, offset);
      return;
    }
    final lens = _refractionLayer.layer ??= BackdropFilterLayer();
    lens.filter = refraction;
    context.pushLayer(filterLayer, (context, offset) {
      context.pushLayer(lens, super.paint, offset);
    }, offset);
  }

  @override
  void dispose() {
    _refractionLayer.layer = null;
    super.dispose();
  }
}

class DarkControlRim extends CustomPainter {
  const DarkControlRim({this.radius});

  final double? radius;

  static const _edgeWidth = 1.35;
  static final _edgePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = _edgeWidth
    ..color = const Color(0xff303030).withValues(alpha: .55);

  static final _highlightPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..shader = SweepGradient(
      transform: const GradientRotation(-20 * math.pi / 180),
      colors: [
        for (var degrees = 0; degrees <= 360; degrees += 15)
          const Color(0xff9a9a9a).withValues(
            alpha:
                .34 *
                math.max(
                  _falloff((degrees - 270).abs()),
                  .90 * _falloff((degrees - 90).abs()),
                ),
          ),
      ],
    ).createShader(Rect.zero);

  static double _falloff(int degrees) {
    final remaining = 1.0 - math.min(degrees / 58, 1.0);
    return remaining * remaining * (3.0 - 2.0 * remaining);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final outline = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(radius ?? size.shortestSide / 2),
    ).deflate(_edgeWidth / 2);
    canvas.drawRRect(outline, _edgePaint);
    final center = bounds.center;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.drawRRect(outline.shift(-center), _highlightPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(DarkControlRim oldDelegate) =>
      radius != oldDelegate.radius;
}
