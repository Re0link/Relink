import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'composer.dart';
import 'ime_trace.dart';
import 'message_timeline.dart';

class TimelineViewport extends SingleChildRenderObjectWidget {
  TimelineViewport({
    super.key,
    required this.keyboard,
    this.tailEnd,
    this.topInset = 0,
    this.bottomUnderlay = 0,
    this.fadeSurface,
    required Widget content,
  }) : super(child: RepaintBoundary(child: content));

  final ValueListenable<KeyboardMotion> keyboard;
  final ValueListenable<MessageTailEnd?>? tailEnd;
  final double topInset;
  final double bottomUnderlay;
  // A solid background can be painted directly. Wallpaper needs transparency.
  final Color? fadeSurface;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTimelineViewport(
        keyboard,
        tailEnd,
        topInset,
        bottomUnderlay,
        fadeSurface,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderTimelineViewport renderObject,
  ) {
    renderObject.keyboard = keyboard;
    renderObject.tailEnd = tailEnd;
    renderObject.topInset = topInset;
    renderObject.bottomUnderlay = bottomUnderlay;
    renderObject.fadeSurface = fadeSurface;
  }
}

class _RenderTimelineViewport extends RenderShiftedBox {
  _RenderTimelineViewport(
    this._keyboard,
    this._tailEnd,
    this._topInset,
    this._bottomUnderlay,
    this._fadeSurface,
  ) : super(null);

  ValueListenable<KeyboardMotion> _keyboard;
  ValueListenable<MessageTailEnd?>? _tailEnd;
  double _topInset;
  double _bottomUnderlay;
  Color? _fadeSurface;
  final _mask = LayerHandle<ShaderMaskLayer>();
  Paint? _fadePaint;
  final _clip = LayerHandle<ClipRectLayer>();
  double? _closedHeight;
  double? _width;

  set keyboard(ValueListenable<KeyboardMotion> next) {
    if (identical(_keyboard, next)) return;
    if (attached) _keyboard.removeListener(markNeedsLayout);
    _keyboard = next;
    if (attached) _keyboard.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  set tailEnd(ValueListenable<MessageTailEnd?>? next) {
    if (identical(_tailEnd, next)) return;
    if (attached) _tailEnd?.removeListener(_onTailChanged);
    _tailEnd = next;
    if (attached) next?.addListener(_onTailChanged);
    _onTailChanged();
  }

  void _onTailChanged() {
    if (_keyboard.value.animating) markNeedsLayout();
  }

  set topInset(double value) {
    if (value == _topInset) return;
    _topInset = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  set bottomUnderlay(double value) {
    if (value == _bottomUnderlay) return;
    _bottomUnderlay = value;
    _fadePaint = null;
    markNeedsLayout();
  }

  set fadeSurface(Color? value) {
    if (value == _fadeSurface) return;
    _fadeSurface = value;
    _fadePaint = null;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _keyboard.addListener(markNeedsLayout);
    _tailEnd?.addListener(_onTailChanged);
  }

  @override
  void detach() {
    _keyboard.removeListener(markNeedsLayout);
    _tailEnd?.removeListener(_onTailChanged);
    super.detach();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    size = constraints.biggest;
    final content = child;
    if (content == null) return;
    final motion = _keyboard.value;
    if (_width != size.width) {
      _width = size.width;
      _closedHeight = null;
    }
    if (!motion.animating && !motion.visible) _closedHeight = size.height;
    // During IME motion keep the sliver size stable. Move the retained layer
    // only for a reader already pinned to the tail, otherwise clip from below.
    // Covered by "IME frames clip the transcript without laying it out again".
    final layoutHeight = motion.animating
        ? math.max(size.height, _closedHeight ?? size.height)
        : size.height;
    final childConstraints = BoxConstraints.tight(
      Size(size.width, layoutHeight + _bottomUnderlay),
    );
    if (ImeTrace.enabled) {
      final relayout =
          !content.hasSize ||
          content.constraints != childConstraints ||
          content.debugNeedsLayout;
      ImeTrace.measure(
        relayout ? 'message viewport relayout' : 'message viewport clip',
        () => content.layout(childConstraints),
      );
    } else {
      content.layout(childConstraints);
    }
    final covered = layoutHeight - size.height;
    final end = covered > 0 ? _tailEnd?.value?.call() : null;
    final shift = end == null
        ? 0.0
        : (end - size.height - _bottomUnderlay).clamp(0.0, covered);
    (content.parentData! as BoxParentData).offset = Offset(0, -shift);
  }

  @override
  Rect get paintBounds => Rect.fromLTRB(
    0,
    math.min(_topInset, size.height),
    size.width,
    size.height + _bottomUnderlay,
  );

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      position.dy >= _topInset &&
      super.hitTestChildren(result, position: position);

  @override
  Rect? describeApproximatePaintClip(RenderObject child) => paintBounds;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    if (ImeTrace.enabled) {
      ImeTrace.viewport(
        offset: (child?.parentData as BoxParentData?)?.offset.dy ?? 0,
        height: size.height,
      );
      ImeTrace.measure(
        'message viewport paint',
        () => _paintClipped(context, offset),
      );
    } else {
      _paintClipped(context, offset);
    }
  }

  void _paintClipped(PaintingContext context, Offset offset) {
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      paintBounds,
      _paintTranscript,
      oldLayer: _clip.layer,
    );
  }

  void _paintTranscript(PaintingContext context, Offset offset) {
    if (_bottomUnderlay <= 0) {
      _mask.layer = null;
      super.paint(context, offset);
      return;
    }
    // The IME moves the strip every frame. Its shader depends only on the
    // underlay depth and color, never the viewport height or scroll offset.
    final color = _fadeSurface ?? const Color(0xff000000);
    final paint = _fadePaint ??= Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, _bottomUnderlay),
        [
          for (final alpha in const [0.0, .15, .5, .85, 1.0])
            color.withValues(alpha: alpha),
        ],
        const [0, .25, .5, .75, 1],
      );
    final origin = offset.translate(0, size.height);
    final strip = Size(size.width, _bottomUnderlay);
    if (_fadeSurface == null) {
      final mask = _mask.layer ??= ShaderMaskLayer();
      mask
        ..shader = paint.shader
        ..blendMode = BlendMode.dstOut
        ..maskRect = origin & strip;
      context.pushLayer(mask, super.paint, offset);
    } else {
      _mask.layer = null;
      super.paint(context, offset);
      context.canvas
        ..save()
        ..translate(origin.dx, origin.dy)
        ..drawRect(Offset.zero & strip, paint)
        ..restore();
    }
  }

  @override
  void dispose() {
    _mask.layer = null;
    _clip.layer = null;
    super.dispose();
  }
}
