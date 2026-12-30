part of 'chat.dart';

Widget _portraitSurface(Widget video, double ratio, PortraitCrop crop) {
  final alignment = Alignment(crop.x, crop.y);
  return ClipRect(
    child: Transform.scale(
      scale: crop.zoom,
      alignment: alignment,
      child: FittedBox(
        fit: BoxFit.cover,
        alignment: alignment,
        child: SizedBox(width: 256 * ratio, height: 256, child: video),
      ),
    ),
  );
}

String _clipTime(int ms) {
  final minutes = ms ~/ 60000;
  final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds.${(ms ~/ 10 % 100).toString().padLeft(2, '0')}';
}

class _PortraitVideoEditor extends StatefulWidget {
  const _PortraitVideoEditor(this.path, this.initial);
  final String path;
  final PortraitCrop initial;

  @override
  State<_PortraitVideoEditor> createState() => _PortraitVideoEditorState();
}

typedef _ClipRange = ({int start, int end});

enum _ClipDrag { start, end, head }

class _PortraitVideoEditorState extends State<_PortraitVideoEditor> {
  late final player = VideoPlayerController.file(
    File(widget.path),
    videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
  );
  late final zoom = ValueNotifier(widget.initial.zoom);
  late final alignment = ValueNotifier(
    Alignment(widget.initial.x, widget.initial.y),
  );
  late final pose = Listenable.merge([zoom, alignment]);
  PortraitCrop get framing => (
    x: alignment.value.x,
    y: alignment.value.y,
    zoom: zoom.value,
    startMs: 0,
    endMs: null,
  );
  final range = ValueNotifier<_ClipRange>((start: 0, end: 0));
  final head = ValueNotifier(0);
  final playing = ValueNotifier(false);
  late final Future<List<Uint8List?>> strip = _frames();
  int length = 0;
  double ratio = 1;
  bool failed = false;
  int? pending;
  Future<void>? seeking;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<List<Uint8List?>> _frames() async {
    try {
      final result = await workspaceChannel.invokeListMethod<Uint8List?>(
        'portraitFilmstrip',
        {'path': widget.path},
      );
      return result ?? const [];
    } on Exception {
      return const [];
    }
  }

  Future<void> _open() async {
    try {
      await player.initialize();
      if (!mounted) return;
      await player.setVolume(0);
      if (!mounted) return;
      final video = player.value;
      final duration = video.duration.inMilliseconds;
      if (duration < 1 || video.size.isEmpty) throw const FormatException();
      final gap = math.min(100, duration);
      final start = widget.initial.startMs.clamp(0, duration - gap);
      final end = (widget.initial.endMs ?? duration).clamp(
        start + gap,
        duration,
      );
      if (start > 0) await player.seekTo(Duration(milliseconds: start));
      if (!mounted) return;
      head.value = start;
      range.value = (start: start, end: end);
      player.addListener(_tick);
      setState(() {
        ratio = video.aspectRatio;
        length = duration;
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void _tick() {
    final state = player.value;
    if (state.hasError) {
      if (!failed) setState(() => failed = true);
      return;
    }
    playing.value = state.isPlaying;
    if (seeking != null || pending != null) return;
    final ms = state.position.inMilliseconds;
    head.value = ms.clamp(range.value.start, range.value.end);
    if (state.isPlaying && ms >= range.value.end) {
      unawaited(player.pause());
      _seek(range.value.end);
    }
  }

  // Keep only the newest drag position while a platform seek is outstanding.
  // The filmstrip and video controller belong to the route, never to a tick.
  void _seek(int ms) {
    head.value = ms;
    final target = ms.clamp(0, length - 1);
    if (seeking == null && player.value.position.inMilliseconds == target)
      return;
    pending = target;
    seeking ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (mounted && pending != null) {
        final ms = pending!;
        pending = null;
        if (player.value.position.inMilliseconds != ms) {
          await player.seekTo(Duration(milliseconds: ms));
        }
      }
    } on Exception {
      if (mounted) setState(() => failed = true);
    } finally {
      seeking = null;
    }
  }

  Future<void> _play() async {
    if (player.value.isPlaying) {
      await player.pause();
      return;
    }
    if (head.value >= range.value.end || head.value < range.value.start) {
      _seek(range.value.start);
    }
    await seeking;
    if (mounted && !failed) await player.play();
  }

  void _scrub(_ClipDrag drag, int ms) {
    if (player.value.isPlaying) unawaited(player.pause());
    final limits = range.value;
    final gap = math.min(100, length);
    switch (drag) {
      case _ClipDrag.start:
        ms = ms.clamp(0, limits.end - gap);
        range.value = (start: ms, end: limits.end);
      case _ClipDrag.end:
        ms = ms.clamp(limits.start + gap, length);
        range.value = (start: limits.start, end: ms);
      case _ClipDrag.head:
        ms = ms.clamp(limits.start, limits.end);
    }
    _seek(ms);
  }

  void _reset() {
    zoom.value = 1;
    alignment.value = Alignment.center;
    range.value = (start: 0, end: length);
    _scrub(_ClipDrag.head, 0);
  }

  void _done() {
    final p = framing;
    final r = range.value;
    Navigator.pop<PortraitCrop>(context, (
      zoom: p.zoom,
      x: p.x,
      y: p.y,
      startMs: r.start,
      endMs: r.end == length ? null : r.end,
    ));
  }

  @override
  void dispose() {
    player.removeListener(_tick);
    unawaited(player.dispose());
    zoom.dispose();
    alignment.dispose();
    range.dispose();
    head.dispose();
    playing.dispose();
    super.dispose();
  }

  Offset _anchor = Offset.zero;
  double _initialZoom = 1;
  double get _width => math.max(1.0, ratio);
  double get _height => math.max(1.0, 1 / ratio);

  Offset _center(PortraitCrop p) =>
      Offset(p.x * (_width - 1 / p.zoom) / 2, p.y * (_height - 1 / p.zoom) / 2);

  void _move(Offset center, double zoom) {
    double align(double value, double side) {
      final excess = side - 1 / zoom;
      return excess <= 0 ? 0 : (2 * value / excess).clamp(-1.0, 1.0);
    }

    this.zoom.value = zoom;
    alignment.value = Alignment(
      align(center.dx, _width),
      align(center.dy, _height),
    );
  }

  Widget _viewport() => LayoutBuilder(
    builder: (context, box) {
      final side = math.max(
        1.0,
        math.min(box.maxWidth - 32, box.maxHeight - 12),
      );
      final middle = Offset(side / 2, side / 2);
      return Center(
        child: SizedBox.square(
          dimension: side,
          child: GestureDetector(
            key: const ValueKey('video-crop-viewport'),
            behavior: HitTestBehavior.opaque,
            onScaleStart: (d) {
              _initialZoom = zoom.value;
              _anchor =
                  _center(framing) +
                  (d.localFocalPoint - middle) / (side * _initialZoom);
            },
            onScaleUpdate: (d) {
              final z = (_initialZoom * d.scale).clamp(1.0, 5.0);
              _move(_anchor - (d.localFocalPoint - middle) / (side * z), z);
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ListenableBuilder(
                    listenable: pose,
                    child: RepaintBoundary(child: VideoPlayer(player)),
                    builder: (_, video) =>
                        _portraitSurface(video!, ratio, framing),
                  ),
                  const IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(painter: _CircleMask()),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _controls(CompanionColors c) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          spacing: 10,
          children: [
            Icon(Icons.zoom_out_rounded, color: c.muted, size: 20),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: zoom,
                builder: (_, p, _) => RelinkSlider(
                  key: const ValueKey('video-crop-zoom'),
                  min: 1,
                  max: 5,
                  value: p,
                  semanticFormatterCallback: (z) => '${z.toStringAsFixed(1)} 倍',
                  onChanged: (z) => _move(_center(framing), z),
                ),
              ),
            ),
            Icon(Icons.zoom_in_rounded, color: c.muted, size: 20),
          ],
        ),
        Row(
          children: [
            ValueListenableBuilder(
              valueListenable: playing,
              builder: (_, active, _) => IconButton(
                tooltip: uiLabel(context, active ? '暂停' : '播放选段'),
                onPressed: _play,
                icon: Icon(
                  active ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 28,
                  color: c.fg,
                ),
              ),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ValueListenableBuilder(
                        valueListenable: head,
                        builder: (_, ms, _) => Text(
                          _clipTime(ms),
                          style: TextStyle(
                            fontSize: 15,
                            color: c.fg,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [
                              ui.FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ),
                      Text(
                        ' / ${_clipTime(length)}',
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            CompanionTextAction('重置', tap: _reset),
          ],
        ),
        const SizedBox(height: 6),
        _ClipStrip(
          length: length,
          range: range,
          head: head,
          frames: strip,
          scrub: _scrub,
        ),
        const SizedBox(height: 7),
        ValueListenableBuilder(
          valueListenable: range,
          builder: (_, r, _) => Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final text in [
                '开始 ${_clipTime(r.start)}',
                '${((r.end - r.start) / 1000).toStringAsFixed(2)} 秒',
                '结束 ${_clipTime(r.end)}',
              ])
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      uiLabel(context, text),
                      style: TextStyle(
                        fontSize: 12,
                        color: c.muted,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final ready = length > 0 && !failed;
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            DesignHeader(
              title: Text(uiLabel(context, '裁剪视频')),
              leading: companionButton(
                context,
                'back',
                '返回',
                () => Navigator.maybePop(context),
                size: 19,
              ),
              trailing: TextButton(
                onPressed: ready ? _done : null,
                style: TextButton.styleFrom(foregroundColor: accent),
                child: Text(
                  uiLabel(context, '完成'),
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
              ),
            ),
            Expanded(
              child: !ready
                  ? Center(
                      child: failed
                          ? Text(uiLabel(context, '无法读取这段视频'))
                          : const CircularProgressIndicator(),
                    )
                  : LayoutBuilder(
                      builder: (context, box) {
                        if (box.maxHeight < 380 && box.maxWidth > 550) {
                          return Row(
                            children: [
                              Expanded(child: _viewport()),
                              SizedBox(
                                width: 320,
                                child: SingleChildScrollView(
                                  child: _controls(c),
                                ),
                              ),
                            ],
                          );
                        }
                        return Column(
                          children: [
                            Expanded(child: _viewport()),
                            _controls(c),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleMask extends CustomPainter {
  const _CircleMask();
  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(box)
        ..addOval(box),
      Paint()..color = const Color(0x99000000),
    );
    canvas.drawOval(
      box.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_CircleMask old) => false;
}

class _ClipStrip extends StatefulWidget {
  const _ClipStrip({
    required this.length,
    required this.range,
    required this.head,
    required this.frames,
    required this.scrub,
  });
  final int length;
  final ValueListenable<_ClipRange> range;
  final ValueListenable<int> head;
  final Future<List<Uint8List?>> frames;
  final void Function(_ClipDrag, int) scrub;
  @override
  State<_ClipStrip> createState() => _ClipStripState();
}

const _grip = 16.0;

class _ClipStripState extends State<_ClipStrip> {
  int? pointer;
  _ClipDrag drag = _ClipDrag.head;
  double offset = 0;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 64,
    child: LayoutBuilder(
      builder: (context, box) {
        final span = math.max(1.0, box.maxWidth - 2 * _grip);
        double x(int time) => _grip + span * (time / widget.length);
        void seek(double local) => widget.scrub(
          drag,
          ((local - offset - _grip) / span * widget.length).round(),
        );
        return Listener(
          key: const ValueKey('video-crop-strip'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (pointer != null) return;
            pointer = e.pointer;
            final dx = e.localPosition.dx;
            final left = x(widget.range.value.start);
            final right = x(widget.range.value.end);
            final a = (dx - left + _grip / 2).abs();
            final b = (dx - right - _grip / 2).abs();
            drag = math.min(a, b) > 21
                ? _ClipDrag.head
                : a <= b
                ? _ClipDrag.start
                : _ClipDrag.end;
            offset = switch (drag) {
              _ClipDrag.start => dx - left,
              _ClipDrag.end => dx - right,
              _ClipDrag.head => 0,
            };
            seek(dx);
          },
          onPointerMove: (e) {
            if (e.pointer == pointer) seek(e.localPosition.dx);
          },
          onPointerUp: (e) {
            if (e.pointer == pointer) pointer = null;
          },
          onPointerCancel: (e) {
            if (e.pointer == pointer) pointer = null;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                top: 6,
                bottom: 6,
                left: _grip,
                right: _grip,
                child: RepaintBoundary(
                  child: ColoredBox(
                    color: CompanionColors(context).surface,
                    child: FutureBuilder<List<Uint8List?>>(
                      future: widget.frames,
                      builder: (_, snap) => Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final bytes in snap.data ?? const <Uint8List?>[])
                            Expanded(
                              child: bytes == null
                                  ? const SizedBox.shrink()
                                  : Image.memory(
                                      bytes,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                    ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              RepaintBoundary(
                child: CustomPaint(
                  painter: _TrimPainter(
                    widget.length,
                    widget.range,
                    widget.head,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _TrimPainter extends CustomPainter {
  _TrimPainter(this.length, this.range, this.head)
    : super(repaint: Listenable.merge([range, head]));
  final int length;
  final ValueListenable<_ClipRange> range;
  final ValueListenable<int> head;

  @override
  void paint(Canvas canvas, Size size) {
    double x(int ms) => _grip + (size.width - 2 * _grip) * (ms / length);
    final left = x(range.value.start), right = x(range.value.end);
    final dark = Paint()..color = const Color(0x99000000);
    final blue = Paint()..color = accent;
    final white = Paint()..color = Colors.white;
    final bottom = size.height - 6;
    canvas.drawRect(Rect.fromLTRB(_grip, 6, left, bottom), dark);
    canvas.drawRect(Rect.fromLTRB(right, 6, size.width - _grip, bottom), dark);
    final border = RRect.fromRectAndRadius(
      Rect.fromLTRB(left - _grip, 4, right + _grip, bottom + 2),
      const Radius.circular(8),
    );
    canvas.drawDRRect(
      border,
      RRect.fromRectXY(Rect.fromLTRB(left, 7, right, bottom - 1), 0, 0),
      blue,
    );
    for (final dx in [left - _grip / 2, right + _grip / 2]) {
      canvas.drawRRect(
        RRect.fromRectXY(
          Rect.fromCenter(
            center: Offset(dx, size.height / 2),
            width: 3,
            height: 18,
          ),
          2,
          2,
        ),
        white,
      );
    }
    final line = RRect.fromRectXY(
      Rect.fromLTRB(x(head.value) - 1.5, 0, x(head.value) + 1.5, size.height),
      2,
      2,
    );
    canvas.drawRRect(line.inflate(1), Paint()..color = const Color(0x44000000));
    canvas.drawRRect(line, white);
  }

  @override
  bool shouldRepaint(_TrimPainter old) =>
      length != old.length || head != old.head || range != old.range;
}
