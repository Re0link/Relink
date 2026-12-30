import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'reply_pacing.dart';

class ReplyOutputScope extends InheritedWidget {
  const ReplyOutputScope({
    super.key,
    required this.track,
    required super.child,
  });

  final void Function(Object, bool)? track;

  @override
  bool updateShouldNotify(ReplyOutputScope oldWidget) =>
      track != oldWidget.track;
}

class StreamingReply extends StatefulWidget {
  const StreamingReply({super.key, required this.child});

  final Widget child;

  @override
  State<StreamingReply> createState() => _StreamingReplyState();
}

class _StreamingReplyState extends State<StreamingReply>
    with SingleTickerProviderStateMixin {
  late final _sequence = _ReplySequence(this);

  @override
  Widget build(BuildContext context) =>
      _ReplyScope(sequence: _sequence, child: widget.child);

  @override
  void dispose() {
    _sequence.dispose();
    super.dispose();
  }
}

class _ReplyScope extends InheritedWidget {
  const _ReplyScope({required this.sequence, required super.child});

  final _ReplySequence sequence;

  @override
  bool updateShouldNotify(_ReplyScope oldWidget) =>
      !identical(sequence, oldWidget.sequence);
}

class StreamingReplyText extends StatefulWidget {
  const StreamingReplyText({
    super.key,
    required this.child,
    this.background,
    this.onPacing,
    this.animateFirstText = false,
  });

  final Text child;
  final Color? background;
  final void Function(Object, bool)? onPacing;
  final bool animateFirstText;

  @override
  State<StreamingReplyText> createState() => _StreamingReplyTextState();
}

class _StreamingReplyTextState extends State<StreamingReplyText>
    with SingleTickerProviderStateMixin {
  late String _text = _plainText(widget.child);
  late final _motion = _ReplyMotion(_text.length);
  _ReplySequence? _sequence;
  _ReplySequence? _standalone;
  void Function(Object, bool)? _track;
  bool _initialized = false;
  bool _reduceMotion = false;

  static String _plainText(Text text) =>
      text.data ??
      text.textSpan?.toPlainText(includeSemanticsLabels: false) ??
      '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sequence = context
        .dependOnInheritedWidgetOfExactType<_ReplyScope>()
        ?.sequence;
    final track = context
        .dependOnInheritedWidgetOfExactType<ReplyOutputScope>()
        ?.track;
    if (_sequence != sequence || _track != track) {
      _finish(_text.length);
      _sequence = sequence;
      _track = track;
    }
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _finish(_text.length);
    if (_initialized) return;
    _initialized = true;
    if (!_reduceMotion &&
        widget.animateFirstText &&
        _text.isNotEmpty &&
        !_text.contains('\uFFFC')) {
      _append(0, _text.length);
    }
  }

  @override
  void didUpdateWidget(StreamingReplyText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child.data == widget.child.data &&
        identical(oldWidget.child.textSpan, widget.child.textSpan))
      return;
    final next = _plainText(widget.child);
    if (next == _text) return;
    if (!_reduceMotion &&
        next.length > _text.length &&
        !next.contains('\uFFFC') &&
        next.startsWith(_text)) {
      _append(_text.length, next.length);
    } else {
      _finish(next.length);
    }
    _text = next;
  }

  void _append(int previous, int length) {
    final sequence = _sequence ?? (_standalone ??= _ReplySequence(this));
    if (sequence.append(this, previous, length)) {
      _pacing(true);
    }
  }

  void _pacing(bool active) {
    _track?.call(this, active);
    widget.onPacing?.call(this, active);
  }

  void _finish(int length) {
    (_sequence ?? _standalone)?.cancel(this);
    _settle(length);
  }

  void _settle(int length) {
    final active = _motion.frame.active;
    _motion.setFrame((
      visible: length,
      front: length.toDouble(),
      fadeEnd: length,
      active: false,
    ));
    if (active) _pacing(false);
  }

  @override
  void dispose() {
    (_sequence ?? _standalone)?.cancel(this);
    if (_motion.frame.active) _pacing(false);
    _standalone?.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ReplyReveal(
    text: _text,
    motion: _motion,
    background: widget.background,
    child: widget.child,
  );
}

typedef _ReplyFrame = ({int visible, double front, int fadeEnd, bool active});

class _ReplyMotion extends ChangeNotifier {
  _ReplyMotion(int length)
    : frame = (
        visible: length,
        front: length.toDouble(),
        fadeEnd: length,
        active: false,
      );

  _ReplyFrame frame;

  void setFrame(_ReplyFrame next) {
    if (frame == next) return;
    frame = next;
    notifyListeners();
  }
}

class _ReplyRange {
  _ReplyRange(this.owner, this.localStart, this.start, this.end);

  _StreamingReplyTextState? owner;
  final int localStart;
  final int start;
  int end;
  int get length => end - start;
}

class _ReplySequence {
  _ReplySequence(this._vsync);

  static const tailLength = 12;
  final _pending = Queue<_ReplyRange>();
  final _byOwner = <_StreamingReplyTextState, _ReplyRange>{};
  final TickerProvider _vsync;
  Ticker? _ticker;
  var _pacing = ReplyPacing(0);
  Duration? _lastTick;
  int _end = 0;
  bool _disposed = false;

  bool append(_StreamingReplyTextState owner, int previous, int length) {
    final old = _byOwner[owner];
    if (old != null && !identical(_pending.last, old)) {
      cancel(owner);
      owner._settle(length);
      return false;
    }
    _end += length - previous;
    if (old == null) {
      final range = _ReplyRange(
        owner,
        previous,
        _end - (length - previous),
        _end,
      );
      _pending.addLast(range);
      _byOwner[owner] = range;
      owner._motion.setFrame((
        visible: previous,
        front: previous.toDouble(),
        fadeEnd: previous,
        active: true,
      ));
    } else {
      old.end = _end;
    }
    _pacing.append(_end);
    final ticker = _ticker ??= _vsync.createTicker(_tick);
    if (!ticker.isActive) {
      _lastTick = null;
      ticker.start();
    }
    return old == null;
  }

  void cancel(_StreamingReplyTextState owner) {
    final range = _byOwner.remove(owner);
    if (range == null) return;
    range.owner = null;
    if (_byOwner.isEmpty) _stop();
  }

  void _tick(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    _pacing.advance(
      last == null
          ? ReplyPacing.interval
          : (elapsed - last).inMicroseconds / Duration.microsecondsPerSecond,
    );
    final visible = _pacing.visible;
    final front = math.max(_pacing.front, (visible - tailLength).toDouble());
    while (_pending.isNotEmpty && _pending.first.end <= front) {
      final range = _pending.removeFirst();
      final owner = range.owner;
      if (owner == null) continue;
      _byOwner.remove(owner);
      owner._settle(range.localStart + range.length);
    }
    if (_byOwner.isEmpty) {
      _stop();
      return;
    }
    for (final range in _pending) {
      if (range.start >= visible) break;
      final owner = range.owner;
      if (owner == null) continue;
      owner._motion.setFrame((
        visible:
            range.localStart + (visible - range.start).clamp(0, range.length),
        front: range.localStart + front - range.start,
        fadeEnd: range.localStart + visible - range.start,
        active: true,
      ));
    }
  }

  void _stop() {
    if (_disposed) return;
    _ticker?.stop();
    _pending.clear();
    _pacing = ReplyPacing(0);
    _end = 0;
  }

  void dispose() {
    _disposed = true;
    _ticker?.dispose();
    _pending.clear();
    _byOwner.clear();
  }
}

class _ReplyReveal extends SingleChildRenderObjectWidget {
  const _ReplyReveal({
    required this.text,
    required this.motion,
    required this.background,
    required super.child,
  });

  final String text;
  final _ReplyMotion motion;
  final Color? background;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReplyReveal()..update(text, motion, background);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReplyReveal renderObject,
  ) {
    renderObject.update(text, motion, background);
  }
}

typedef _TailGlyph = ({ui.TextBox box, int start, int end});

class _RenderReplyReveal extends RenderProxyBox {
  static const _tailLength = _ReplySequence.tailLength;
  final _mask = Paint()..isAntiAlias = false;
  final _layerPaint = Paint();
  String _text = '';
  _ReplyMotion? _motion;
  Color? _background;
  List<_TailGlyph>? _glyphs;
  List<_TailGlyph>? _indexedGlyphs;
  int _indexedVisible = -1;
  int _visibleIndex = 0;
  int _fadingFrom = -1;
  List<_TailGlyph> _fading = const [];
  InlineSpan? _laidOutText;
  BoxConstraints? _laidOutConstraints;
  double _fullHeight = 0;
  bool _waiting = false;
  bool _animating = false;

  @override
  bool get isRepaintBoundary => _animating;

  void update(String text, _ReplyMotion motion, Color? background) {
    final textChanged = _text != text;
    if (textChanged) _glyphs = null;
    final changed =
        textChanged || _motion != motion || _background != background;
    _text = text;
    _background = background;
    if (_motion != motion) {
      if (attached) _motion?.removeListener(_tick);
      _motion = motion;
      if (attached) motion.addListener(_tick);
    }
    if (changed) _tick();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _motion?.addListener(_tick);
    _tick();
  }

  @override
  void detach() {
    _motion?.removeListener(_tick);
    super.detach();
  }

  void _tick() {
    final active = _motion?.frame.active == true;
    if (_animating != active) {
      _animating = active;
      markNeedsCompositingBitsUpdate();
    }
    final glyphs = _glyphs;
    if (hasSize &&
        (_waiting && _motion!.frame.visible > 0 ||
            glyphs != null && size.height != _visibleHeight(glyphs))) {
      markNeedsLayout();
    }
    if (!active) {
      _glyphs = null;
      _indexedGlyphs = null;
      _fading = const [];
    }
    markNeedsPaint();
  }

  @override
  void performLayout() {
    super.performLayout();
    final paragraph = child;
    _fullHeight = size.height;
    _waiting = false;
    if (!_animating ||
        paragraph is! RenderParagraph ||
        paragraph.firstChild != null)
      return;
    if (!identical(_laidOutText, paragraph.text) ||
        _laidOutConstraints != constraints) {
      _glyphs = null;
      _laidOutText = paragraph.text;
      _laidOutConstraints = constraints;
    }
    if (_motion!.frame.visible == 0) {
      _waiting = true;
      size = constraints.constrain(Size(size.width, 0));
      return;
    }
    final glyphs = _glyphs ??= _measureTail(paragraph);
    size = constraints.constrain(Size(size.width, _visibleHeight(glyphs)));
  }

  double _visibleHeight(List<_TailGlyph> glyphs) {
    final visible = _motion!.frame.visible;
    if (visible >= _text.length) return _fullHeight;
    final index = _visibleGlyphIndex(glyphs, visible);
    final bottom = index == glyphs.length ? 0.0 : glyphs[index].box.bottom;
    return constraints.constrainHeight(
      math.min(_fullHeight, bottom.ceilToDouble()),
    );
  }

  List<_TailGlyph> _measureTail(RenderParagraph paragraph) {
    final glyphs = <_TailGlyph>[];
    final cursor = _text.characters.iteratorAtEnd;
    var end = _text.length;
    final shown = _motion!.frame.visible;
    for (var tail = 0; tail < _tailLength && cursor.moveBack();) {
      if (end <= shown) tail++;
      final start = end - cursor.current.length;
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
        boxHeightStyle: ui.BoxHeightStyle.max,
      )) {
        if (!box.toRect().isEmpty)
          glyphs.add((box: box, start: start, end: end));
      }
      end = start;
    }
    return glyphs;
  }

  List<_TailGlyph> _fadingRuns(Iterable<_TailGlyph> glyphs, double front) {
    final runs = <_TailGlyph>[];
    for (final glyph in glyphs) {
      if (glyph.end <= front) break;
      final last = runs.lastOrNull;
      final box = glyph.box;
      if (last != null &&
          last.box.direction == box.direction &&
          last.box.top == box.top &&
          last.box.bottom == box.bottom &&
          (last.box.start - box.end).abs() < .5) {
        runs[runs.length - 1] = (
          box: ui.TextBox.fromLTRBD(
            math.min(last.box.left, box.left),
            box.top,
            math.max(last.box.right, box.right),
            box.bottom,
            box.direction,
          ),
          start: glyph.start,
          end: last.end,
        );
      } else {
        runs.add(glyph);
      }
    }
    return runs;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paragraph = child;
    if (_animating && _motion!.frame.visible == 0) return;
    if (!_animating ||
        paragraph is! RenderParagraph ||
        paragraph.firstChild != null ||
        paragraph.needsCompositing) {
      super.paint(context, offset);
      return;
    }
    // Animation frames reuse the laid-out tail boxes until text or layout changes.
    final glyphs = _glyphs ??= _measureTail(paragraph);
    if (glyphs.isEmpty) {
      super.paint(context, offset);
      return;
    }
    final frame = _motion!.frame;
    final visible = frame.visible;
    final visibleGlyph = _visibleGlyphIndex(glyphs, visible);
    if (visibleGlyph == glyphs.length) return;
    final tailEnd = math.min(glyphs.length, visibleGlyph + _tailLength);
    final front = frame.front;
    final fadingFrom = front.floor();
    if (fadingFrom != _fadingFrom) {
      _fadingFrom = fadingFrom;
      _fading = _fadingRuns(glyphs.getRange(visibleGlyph, tailEnd), front);
    }
    final fading = _fading;
    final canvas = context.canvas;
    final background = _background;
    if (visible < _text.length) {
      final line = glyphs[visibleGlyph].box;
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(
          offset.dx,
          offset.dy,
          offset.dx + size.width,
          offset.dy + line.bottom,
        ),
        doAntiAlias: false,
      );
      for (var i = visibleGlyph - 1; i >= 0; i--) {
        final box = glyphs[i].box;
        if (box.top != line.top) break;
        canvas.clipRect(
          box.toRect().shift(offset),
          clipOp: ui.ClipOp.difference,
          doAntiAlias: false,
        );
      }
    }
    if (background == null && fading.isNotEmpty)
      canvas.saveLayer(offset & size, _layerPaint);
    super.paint(context, offset);
    _mask.blendMode = background == null ? BlendMode.dstIn : BlendMode.srcOver;
    final length = math.max(1.0, frame.fadeEnd - front);
    const black = Color(0xff000000);
    Color maskColor(int position) {
      final hidden = ((position - front) / length).clamp(0.0, 1.0);
      return background == null
          ? black.withValues(alpha: 1 - hidden)
          : background.withValues(alpha: hidden);
    }

    for (final glyph in fading) {
      final box = glyph.box;
      _mask.shader = ui.Gradient.linear(
        offset + Offset(box.start, 0),
        offset + Offset(box.end, 0),
        [maskColor(glyph.start), maskColor(glyph.end)],
      );
      canvas.drawRect(box.toRect().shift(offset), _mask);
    }
    if (background == null && fading.isNotEmpty) canvas.restore();
    if (visible < _text.length) canvas.restore();
  }

  int _visibleGlyphIndex(List<_TailGlyph> glyphs, int visible) {
    if (identical(_indexedGlyphs, glyphs) && _indexedVisible == visible)
      return _visibleIndex;
    _indexedGlyphs = glyphs;
    _indexedVisible = visible;
    _fadingFrom = -1;
    var low = 0;
    var high = glyphs.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (glyphs[middle].start >= visible) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return _visibleIndex = low;
  }
}
