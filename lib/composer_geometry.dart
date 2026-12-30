import 'dart:math' as math;
import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'ime_trace.dart';

const mistKeyboardGap = 6.0;
const _mistRestingGap = 28.0;
const mistInputHeight = 52.0;
const mistInputRadius = mistInputHeight / 2;
const mistRestingHeight = mistInputHeight + _mistRestingGap;

typedef NativeKeyboardFrame = ({
  double current,
  double resting,
  double open,
  bool moving,
  int timeUs,
});

class ComposerKeyboard extends ChangeNotifier
    implements ValueListenable<KeyboardFrame> {
  ComposerKeyboard({this.ownsInput, this.onVisibilityChanged});

  final ValueChanged<bool>? onVisibilityChanged;

  final bool Function()? ownsInput;
  FlutterView? _view;
  double _observedOpen = 0;
  double _androidOpen = 0;
  ({double current, double resting, double open})? _insets;
  KeyboardFrame? _geometry;

  void useView(FlutterView view) {
    if (!identical(_view, view)) {
      _view = view;
      _observedOpen = 0;
    }
    metricsChanged();
  }

  void androidBounds({required bool moving, required double open}) {
    final next = moving ? open : 0.0;
    if (_androidOpen == next) return;
    _androidOpen = next;
    metricsChanged();
  }

  void metricsChanged() {
    final view = _view;
    if (view == null) return;
    final ratio = view.devicePixelRatio;
    final resting = view.viewPadding.bottom / ratio;
    final current = _observedOpen > 0 || ownsInput?.call() != false
        ? math.max(view.viewInsets.bottom / ratio, resting)
        : resting;
    _observedOpen = current <= resting ? 0 : math.max(_observedOpen, current);
    final open = current <= resting
        ? resting
        : math.max(_androidOpen, _observedOpen);
    final insets = (current: current, resting: resting, open: open);
    if (_insets == insets) return;
    final wasOpen = (_insets?.open ?? 0) > (_insets?.resting ?? 0);
    _insets = insets;
    _geometry = null;
    if (wasOpen != (current > resting)) onVisibilityChanged?.call(!wasOpen);
    notifyListeners();
  }

  double get bottom => _insets?.current ?? 0;
  double get openBottom => _insets?.open ?? 0;
  @override
  KeyboardFrame get value {
    final insets = _insets;
    if (insets == null) return KeyboardFrame.initial;
    // The window metrics already contain the latest system inset. Convert it
    // to the matching width and position once, when layout needs them.
    return _geometry ??= KeyboardFrame.fromInsets(
      insets.current,
      insets.resting,
      insets.open,
    );
  }
}

class KeyboardFrame {
  const KeyboardFrame._(this.bottom, this.progress);
  static const initial = KeyboardFrame._(0, 0);
  final double bottom, progress;
  factory KeyboardFrame.fromInsets(
    double current,
    double resting,
    double open,
  ) {
    final bottom = math.max(current, resting);
    final progress = bottom <= resting
        ? 0.0
        : (bottom - resting) / (math.max(open, bottom) - resting);
    return KeyboardFrame._(bottom, progress);
  }
}

class ComposerInsets extends SingleChildRenderObjectWidget {
  const ComposerInsets({required this.keyboard, required super.child});

  final ValueListenable<KeyboardFrame> keyboard;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderComposerInsets()..update(keyboard);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderComposerInsets renderObject,
  ) => renderObject.update(keyboard);
}

class _RenderComposerInsets extends RenderShiftedBox {
  _RenderComposerInsets() : super(null);

  ValueListenable<KeyboardFrame>? _keyboard;

  void update(ValueListenable<KeyboardFrame> keyboard) {
    if (!identical(_keyboard, keyboard)) {
      if (attached) _keyboard?.removeListener(markNeedsLayout);
      _keyboard = keyboard;
      if (attached) keyboard.addListener(markNeedsLayout);
      markNeedsLayout();
    }
  }

  EdgeInsets get _padding {
    final frame = _keyboard!.value;
    // The bar already includes the keyboard gap. Only the offset changes
    // on IME frames, never the surface.

    final closed = 1 - frame.progress;
    return EdgeInsets.only(
      bottom: math.max(
        (_mistRestingGap - mistKeyboardGap) * closed,
        frame.bottom - mistKeyboardGap * closed,
      ),
    );
  }

  @override
  void performLayout() {
    final padding = _padding;
    final panel = child;
    panel?.layout(constraints.deflate(padding), parentUsesSize: true);
    if (panel != null) {
      (panel.parentData! as BoxParentData).offset = padding.topLeft;
    }
    size = constraints.constrain(padding.inflateSize(panel?.size ?? Size.zero));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final padding = _padding;
    final panelSize = child?.getDryLayout(constraints.deflate(padding));
    return constraints.constrain(padding.inflateSize(panelSize ?? Size.zero));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final panel = child;
    if (ImeTrace.enabled && panel != null) {
      final panelOffset = (panel.parentData! as BoxParentData).offset;
      ImeTrace.composer(
        width: panel.size.width,
        bottom: size.height - panelOffset.dy - panel.size.height,
      );
    }
    super.paint(context, offset);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _keyboard?.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _keyboard?.removeListener(markNeedsLayout);
    super.detach();
  }
}

class ComposerCapsuleLayout extends SingleChildRenderObjectWidget {
  const ComposerCapsuleLayout({
    required this.keyboard,
    required this.expanded,
    required this.start,
    required this.end,
    required super.child,
  });

  final ComposerKeyboard? keyboard;
  final bool expanded;
  final double start, end;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderComposerCapsule()..update(this);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderComposerCapsule renderObject,
  ) => renderObject.update(this);
}

class _RenderComposerCapsule extends RenderShiftedBox {
  _RenderComposerCapsule() : super(null);
  ComposerKeyboard? _keyboard;
  bool _expanded = false;
  double _start = 0, _end = 0;

  void update(ComposerCapsuleLayout next) {
    if (!identical(_keyboard, next.keyboard)) {
      if (attached) _keyboard?.removeListener(markNeedsLayout);
      _keyboard = next.keyboard;
      if (attached) _keyboard?.addListener(markNeedsLayout);
    } else if (_expanded == next.expanded &&
        _start == next.start &&
        _end == next.end) {
      return;
    }
    _expanded = next.expanded;
    _start = next.start;
    _end = next.end;
    markNeedsLayout();
  }

  // Keep the editing width fixed between endpoints so a long draft is
  // not rewrapped for every IME frame. See "mist bar keeps".
  BoxConstraints _field(BoxConstraints box) => BoxConstraints.tightFor(
    width: math.max(1, box.maxWidth - (_expanded ? 32 : _start + _end)),
  );

  double get _progress => !_expanded ? 0 : _keyboard?.value.progress ?? 1;
  static const _editorTop = 14.0;
  static const _editorGap = 1.0;

  Size _size(BoxConstraints box, double height) => box.constrain(
    Size(
      box.maxWidth,
      mistInputHeight + (height + _editorTop + _editorGap) * _progress,
    ),
  );

  @override
  void performLayout() {
    final field = child!;
    field.layout(_field(constraints), parentUsesSize: true);
    final height = field.size.height;
    final progress = _progress;
    final top = math.max(0.0, (mistInputHeight - height) / 2);
    (field.parentData! as BoxParentData).offset = Offset(
      _start + (16 - _start) * progress,
      top + (_editorTop - top) * progress,
    );
    size = _size(constraints, height);
    // Clip the moving draft before it can cover the actions. Do not change
    // RenderEditable's width or line limit to fit an intermediate frame.
    _clip = progress > 0 && progress < 1
        ? Rect.fromLTRB(
            0,
            0,
            size.width - (_end + (16 - _end) * progress),
            math.max(36.0, size.height - mistInputHeight),
          )
        : null;
  }

  Rect? _clip;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_clip case final rect?) {
      layer = context.pushClipRect(
        needsCompositing,
        offset,
        rect,
        super.paint,
        oldLayer: layer as ClipRectLayer?,
      );
    } else {
      layer = null;
      super.paint(context, offset);
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _size(constraints, child!.getDryLayout(_field(constraints)).height);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _keyboard?.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _keyboard?.removeListener(markNeedsLayout);
    super.detach();
  }
}

const composerModelRevealStart = .6;

class ComposerModelReveal extends SingleChildRenderObjectWidget {
  const ComposerModelReveal({required this.keyboard, required super.child});

  final ComposerKeyboard? keyboard;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderComposerModelReveal()..keyboard = keyboard;

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderComposerModelReveal renderObject,
  ) => renderObject.keyboard = keyboard;
}

class _RenderComposerModelReveal extends RenderOpacity {
  ComposerKeyboard? _keyboard;

  set keyboard(ComposerKeyboard? value) {
    if (identical(_keyboard, value)) return;
    if (attached) _keyboard?.removeListener(_reveal);
    _keyboard = value;
    if (attached) _keyboard?.addListener(_reveal);
    _reveal();
  }

  void _reveal() {
    final progress = _keyboard?.value.progress ?? 1;
    opacity = ((progress - composerModelRevealStart) / .3).clamp(0.0, 1.0);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      opacity == 1 && super.hitTest(result, position: position);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _keyboard?.addListener(_reveal);
  }

  @override
  void detach() {
    _keyboard?.removeListener(_reveal);
    super.detach();
  }
}

class ComposerEditorLimit extends SingleChildRenderObjectWidget {
  const ComposerEditorLimit({
    required this.keyboard,
    required this.lineHeight,
    required this.availableHeight,
    required this.lines,
    this.followCapsule = false,
    required super.child,
  });

  final ComposerKeyboard? keyboard;
  final double lineHeight;
  final double availableHeight;
  final int? lines;
  final bool followCapsule;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderComposerEditorLimit()..update(this);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderComposerEditorLimit renderObject,
  ) => renderObject.update(this);
}

class _RenderComposerEditorLimit extends RenderConstrainedBox {
  _RenderComposerEditorLimit()
    : super(additionalConstraints: const BoxConstraints());

  ComposerEditorLimit? _settings;

  void update(ComposerEditorLimit settings) {
    if (!identical(_settings?.keyboard, settings.keyboard)) {
      if (attached) _settings?.keyboard?.removeListener(_fit);
      if (attached) settings.keyboard?.addListener(_fit);
    }
    _settings = settings;
    _fit();
  }

  void _fit() {
    final settings = _settings!;
    final available = math.max(
      settings.lineHeight,
      // A descending IME must not grow the editable while the pill shrinks.
      settings.availableHeight -
          ((settings.followCapsule
                  ? settings.keyboard?.openBottom
                  : settings.keyboard?.bottom) ??
              0),
    );
    final maxHeight = switch (settings.lines) {
      1 => settings.lineHeight,
      final int lines => math.min(settings.lineHeight * lines, available),
      null => available,
    };
    if (additionalConstraints.maxHeight != maxHeight)
      additionalConstraints = BoxConstraints(maxHeight: maxHeight);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _settings?.keyboard?.addListener(_fit);
  }

  @override
  void detach() {
    _settings?.keyboard?.removeListener(_fit);
    super.detach();
  }
}
