import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

import 'controls.dart';
import 'glass_material.dart';

import 'lobby_tab.dart';
import 'space_icon.dart';

export 'lobby_tab.dart';

class GlassDock extends StatefulWidget {
  static const _glassTop = 20.0;
  static const _navigationHeight = 58.0;
  static const _rowTop = _glassTop + 4;
  static const _rowHeight = 44.0;
  static const _rowEnd = _rowTop + _rowHeight;
  static const _minimumBottomSpace = _glassTop + _navigationHeight - _rowEnd;
  static const _iconFrame = 32.0;
  static const _iconSize = 28.0;

  // Some gesture overlays are drawn by the OS even when its inset is zero.
  static double heightFor(double safeBottom) =>
      _rowEnd + math.max(_minimumBottomSpace, safeBottom);

  const GlassDock({
    super.key,
    required this.selected,
    this.order = LobbyTab.values,
    required this.onSelect,
    this.darkSurface,
  });

  final LobbyTab selected;
  final List<LobbyTab> order;
  final bool? darkSurface;
  final ValueChanged<LobbyTab> onSelect;

  @override
  State<GlassDock> createState() => _GlassDockState();
}

typedef _LensPose = ({double slot, double scaleX, double scaleY});

class _GlassDockState extends State<GlassDock> {
  // Drag coordinates only drive the moving lens. The tray and tabs do not
  // subscribe to pointer updates within a slot.
  final _pose = ValueNotifier<_LensPose?>(null);
  final _icons = <LobbyTab, (bool, bool, Widget)>{};
  double _lastDragX = 0;
  LobbyTab? _dragTab;
  ui.FragmentShader? _trayShader, _dropShader;

  @override
  void initState() {
    super.initState();
    if (ui.ImageFilter.isShaderFilterSupported) unawaited(_loadGlass());
  }

  Future<void> _loadGlass() async {
    try {
      final program = await loadGlassProgram();
      if (!mounted) return;
      setState(() {
        _trayShader = program.fragmentShader();
        _dropShader = program.fragmentShader();
      });
    } catch (error) {
      debugPrint('Relink dock shader: $error');
    }
  }

  @override
  void didUpdateWidget(GlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.order != oldWidget.order) {
      _icons.removeWhere((tab, _) => !widget.order.contains(tab));
    }
  }

  void _dragAt(double x, double slotWidth, bool reduced) {
    final lastSlot = widget.order.length - 1;
    final slot = x / slotWidth;
    final speed = (x - _lastDragX).abs();
    _lastDragX = x;
    _pose.value = (
      slot: (slot - .5).clamp(0.0, lastSlot.toDouble()),
      scaleX: reduced ? 1 : 1.08 + math.min(.18, speed * .014),
      scaleY: reduced ? 1 : 1.14 - math.min(.12, speed * .009),
    );
    final tab = widget.order[slot.floor().clamp(0, lastSlot)];
    if ((_dragTab ?? widget.selected) == tab) return;
    _dragTab = tab;
    if (tab != LobbyTab.createSpace) _select(tab);
  }

  void _finishDrag() {
    _dragTab = null;
    _pose.value = null;
  }

  void _select(LobbyTab tab) => widget.onSelect(tab);

  Widget _tab(LobbyTab tab, bool dark) {
    final selected = widget.selected == tab;
    final cached = _icons[tab];
    if (cached != null && cached.$1 == dark && cached.$2 == selected) {
      return cached.$3;
    }
    final icon = Expanded(
      key: ValueKey(tab.name),
      child: _DockTab(
        key: ValueKey(tab),
        tab: tab,
        dark: dark,
        selected: selected,
        onTap: _select,
        animateSelection: _pose.value == null,
      ),
    );
    _icons[tab] = (dark, selected, icon);
    return icon;
  }

  @override
  void dispose() {
    _pose.dispose();
    _trayShader?.dispose();
    _dropShader?.dispose();
    super.dispose();
  }

  Widget _tray(bool dark) {
    final shader = _trayShader;
    final tint = CustomPaint(
      key: const ValueKey('dock-tray-tint'),
      painter: dark ? _TrayTint.dark : _TrayTint.light,
    );
    final glass = GlassBackdrop(
      key: const ValueKey('dock-tray-backdrop'),
      blur: shader == null ? trayFallbackBlur(dark) : trayOpticalBlur(dark),
      shader: shader,
      dark: dark,
      tray: true,
      child: tint,
    );
    return IgnorePointer(
      child: RepaintBoundary(
        // Clip both passes together so the blur can never extend past the lip.
        child: ClipRect(child: glass),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.darkSurface ?? context.dark;
    final reduced = context.reducedMotion;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return SizedBox(
      height: GlassDock.heightFor(safeBottom),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(top: GlassDock._glassTop, child: _tray(dark)),
          IgnorePointer(
            child: RepaintBoundary(child: CustomPaint(painter: _TrayLip(dark))),
          ),
          Positioned(
            left: 6,
            right: 6,
            top: GlassDock._rowTop,
            height: GlassDock._rowHeight,
            child: LayoutBuilder(
              builder: (context, box) {
                final slotWidth = box.maxWidth / widget.order.length;
                return RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: {
                    HorizontalDragGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          HorizontalDragGestureRecognizer
                        >(
                          () =>
                              HorizontalDragGestureRecognizer(debugOwner: this),
                          (recognizer) => recognizer
                            ..dragStartBehavior = DragStartBehavior.down
                            ..gestureSettings = const DeviceGestureSettings(
                              touchSlop: 6,
                            )
                            ..onStart = (event) {
                              _lastDragX = event.localPosition.dx;
                              _dragAt(_lastDragX, slotWidth, reduced);
                            }
                            ..onUpdate = (event) {
                              _dragAt(
                                event.localPosition.dx,
                                slotWidth,
                                reduced,
                              );
                            }
                            ..onEnd = (_) {
                              if (_dragTab == LobbyTab.createSpace)
                                _select(LobbyTab.createSpace);
                              _finishDrag();
                            }
                            ..onCancel = _finishDrag,
                        ),
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 0,
                        width: slotWidth,
                        top: 0,
                        bottom: 0,
                        child: IgnorePointer(
                          child: ValueListenableBuilder(
                            valueListenable: _pose,
                            child: _DockLens(dark: dark, shader: _dropShader),
                            builder: (_, pose, lens) => pose == null
                                ? const SizedBox.shrink()
                                : Transform.translate(
                                    offset: Offset(pose.slot * slotWidth, 0),
                                    child: Transform.scale(
                                      scaleX: pose.scaleX,
                                      scaleY: pose.scaleY,
                                      child: lens,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      Row(
                        textDirection: TextDirection.ltr,
                        children: [
                          for (final tab in widget.order) _tab(tab, dark),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TrayTint extends CustomPainter {
  _TrayTint(Color tint)
    : _paint = (Paint()
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 12), [
          tint.withValues(alpha: 0),
          tint,
        ]));

  static final light = _TrayTint(trayGlassTint(false));
  static final dark = _TrayTint(trayGlassTint(true));

  final Paint _paint;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawRect(Offset.zero & size, _paint);

  @override
  bool shouldRepaint(_TrayTint oldDelegate) => oldDelegate != this;
}

class _TrayLip extends CustomPainter {
  const _TrayLip(this.dark);

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    const top = GlassDock._glassTop;
    if (!dark) {
      canvas.drawLine(
        const Offset(0, top),
        Offset(size.width, top),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .6
          ..shader = const LinearGradient(
            colors: [
              Color(0x11000000),
              Color(0x0a000000),
              Color(0x0a000000),
              Color(0x11000000),
            ],
            stops: [0, .16, .84, 1],
          ).createShader(bounds),
      );
    }
    final highlight = dark
        ? const LinearGradient(
            colors: [
              Color(0x47ffffff),
              Color(0x24ffffff),
              Color(0x17ffffff),
              Color(0x24ffffff),
              Color(0x47ffffff),
            ],
            stops: [0, .15, .5, .85, 1],
          )
        : const LinearGradient(
            colors: [
              Color(0xf2ffffff),
              Color(0xb8ffffff),
              Color(0x85ffffff),
              Color(0xb8ffffff),
              Color(0xf2ffffff),
            ],
            stops: [0, .18, .5, .82, 1],
          );
    canvas.drawLine(
      const Offset(0, top + .9),
      Offset(size.width, top + .9),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = dark ? .85 : 1
        ..shader = highlight.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_TrayLip oldDelegate) => oldDelegate.dark != dark;
}

final _dropBlur = [
  for (final sigma in [2.0, 1.0])
    ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
];

class _DockLens extends StatelessWidget {
  const _DockLens({required this.dark, required this.shader});

  final bool dark;
  final ui.FragmentShader? shader;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(26));
    return ClipRRect(
      borderRadius: radius,
      child: GlassBackdrop(
        blur: _dropBlur[shader != null ? 1 : 0],
        shader: shader,
        dark: dark,
        drop: true,
        child: DecoratedBox(
          key: const ValueKey('dock-selection-lens'),
          decoration: BoxDecoration(
            borderRadius: radius,
            color: dark ? null : const Color(0x47ffffff),
            gradient: dark
                ? const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x3dffffff), Color(0x1affffff)],
                  )
                : null,
            border: Border.all(
              color: dark ? const Color(0x75ffffff) : const Color(0x9effffff),
            ),
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _DockTab extends StatefulWidget {
  const _DockTab({
    super.key,
    required this.tab,
    required this.dark,
    required this.selected,
    required this.onTap,
    required this.animateSelection,
  });

  final LobbyTab tab;
  final bool dark, selected, animateSelection;
  final ValueChanged<LobbyTab> onTap;

  @override
  State<_DockTab> createState() => _DockTabState();
}

class _DockTabState extends State<_DockTab>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this, value: 1);
  static const _popCurve = Cubic(.22, 1.4, .36, 1);
  double _from = 1, _to = 1;
  bool _popping = false;

  (double, double) get _transform {
    final t = _motion.value;
    if (!_popping) return (_from + (_to - _from) * _popCurve.transform(t), 0);
    if (t < .45) {
      final phase = _popCurve.transform(t / .45);
      return (.86 + .23 * phase, -phase);
    }
    final phase = 1 - _popCurve.transform((t - .45) / .55);
    return (1 + .09 * phase, -phase);
  }

  void _press(bool down) {
    if (context.reducedMotion || (_popping && _motion.isAnimating)) return;
    _from = _transform.$1;
    _to = down ? .86 : 1;
    _popping = false;
    if (_from == _to) return;
    _motion.duration = Duration(milliseconds: down ? 100 : 280);
    _motion.forward(from: 0);
  }

  @override
  void didUpdateWidget(_DockTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected &&
        !oldWidget.selected &&
        widget.animateSelection &&
        !context.reducedMotion) {
      _popping = true;
      _motion.duration = const Duration(milliseconds: 360);
      _motion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.dark ? Colors.white : const Color(0xff111114);
    return Semantics(
      label: widget.tab.spaceId==null?uiLabel(context,widget.tab.label):widget.tab.label,
      selected: widget.selected,
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => widget.onTap(widget.tab),
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          onHighlightChanged: _press,
          child: Center(
            child: RepaintBoundary(
              child: AnimatedOpacity(
                opacity: widget.selected
                    ? 1
                    : widget.dark
                    ? .40
                    : .34,
                duration: context.reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                child: AnimatedBuilder(
                  animation: _motion,
                  child: SizedBox.square(
                    key: ValueKey(('dock-icon-frame', widget.tab)),
                    dimension: GlassDock._iconFrame,
                    child: Center(
                      child: dockGlyph(
                        widget.tab,
                        widget.selected,
                        color,
                        GlassDock._iconSize,
                      ),
                    ),
                  ),
                  builder: (_, child) {
                    final (scale, dy) = _transform;
                    return Transform.translate(
                      offset: Offset(0, dy),
                      child: Transform.scale(scale: scale, child: child),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget dockGlyph(LobbyTab tab, bool selected, Color color, double size) =>
    tab.spaceId != null && tab.icon != 'home'
    ? ExcludeSemantics(
        child: SpaceIcon(tab.icon, size: size * .88, color: color),
      )
    : RpIcon(
        'dock_${tab.icon}${selected ? '_fill' : ''}',
        color: color,
        size: size,
        renderingStrategy: RenderingStrategy.raster,
      );
