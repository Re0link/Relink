part of 'chat_background.dart';

Future<MemoryImage?> _pickCropImage() async {
  final bytes = await companionPlatform.invokeMethod<Uint8List>(
    'pickProfilePhoto',
  );
  return bytes == null ? null : MemoryImage(bytes);
}

Future<Uint8List?> cropRoleCover(
  BuildContext context,
  ImageProvider? current,
) async {
  final image = current ?? await _pickCropImage();
  if (image == null) return null;
  try {
    if (!context.mounted) return null;
    return await _cropBackground(context, image, true);
  } finally {
    if (current == null) await image.evict();
  }
}

Future<Uint8List?> _cropBackground(
  BuildContext context,
  ImageProvider original,
  bool cover,
) => showModalBottomSheet<Uint8List>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  backgroundColor: CompanionColors(context).elevated,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(38)),
  ),
  clipBehavior: Clip.antiAlias,
  barrierColor: const Color(0x4d000000),
  routeSettings: RouteSettings(
    name: cover ? '/role/cover/crop' : '/role/background/crop',
  ),
  builder: (_) => _CropPanel(original, cover),
);

class _CropPanel extends StatefulWidget {
  const _CropPanel(this.original, this.cover);
  final ImageProvider original;
  final bool cover;
  @override
  State<_CropPanel> createState() => _CropPanelState();
}

class _CropPanelState extends State<_CropPanel> {
  ImageInfo? _photo;
  late Size _base;
  MemoryImage? _draft;
  ImageStream? _stream;
  late final _listener = ImageStreamListener(
    _loaded,
    onError: (_, _) => _failed(),
  );
  final _offset = ValueNotifier(Offset.zero);
  final _zoom = ValueNotifier(1.0);
  final _dragging = ValueNotifier(false);
  bool _saving = false, _loading = true, _started = false;
  double _initialZoom = 1;
  Offset _anchor = Offset.zero;
  Size _output = Size.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pixels = widget.cover
        ? const Size(576, 768)
        : MediaQuery.sizeOf(context) * MediaQuery.devicePixelRatioOf(context);
    final output = Size(
      pixels.width.roundToDouble(),
      pixels.height.roundToDouble(),
    );
    if (output.isEmpty) return;
    if (_output != output) {
      final refit =
          _output.isEmpty || _output.aspectRatio != output.aspectRatio;
      _output = output;
      final image = _photo?.image;
      if (refit && image != null) {
        _fit(image);
        _update(_zoom.value, _offset.value);
      }
    }
    if (_started) return;
    _started = true;
    _load(widget.original);
  }

  void _load(ImageProvider image) {
    _stream?.removeListener(_listener);
    _stream = image.resolve(createLocalImageConfiguration(context));
    _stream!.addListener(_listener);
  }

  void _loaded(ImageInfo next, bool sync) {
    _stream?.removeListener(_listener);
    _stream = null;
    _photo?.dispose();
    _photo = next;
    _fit(next.image);
    _offset.value = Offset.zero;
    _zoom.value = widget.cover ? 1 : 1.06;
    if (sync) {
      _loading = false;
    } else {
      setState(() => _loading = false);
    }
  }

  // 拖动每帧只更新位置和缩放。仅换图或窗口比例改变时重新计算取景范围。
  void _fit(ui.Image image) {
    _base = applyBoxFit(
      BoxFit.cover,
      Size(image.width.toDouble(), image.height.toDouble()),
      _output,
    ).source;
  }

  void _failed() {
    _stream?.removeListener(_listener);
    _stream = null;
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _reselect() async {
    try {
      final selected = await _pickCropImage();
      if (!mounted || selected == null) return;
      _draft?.evict();
      _draft = selected;
      setState(() => _loading = true);
      _load(selected);
    } on PlatformException catch (error) {
      if (mounted) designNotice(context, error.message ?? '无法打开照片');
    } on MissingPluginException {
      if (mounted) designNotice(context, '这台设备暂不支持选择照片');
    }
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _photo?.dispose();
    _draft?.evict();
    _zoom.dispose();
    _offset.dispose();
    _dragging.dispose();
    super.dispose();
  }

  void _update(double zoom, Offset center) {
    final image = _photo?.image;
    if (image == null || _saving) return;
    final half = _base / (2 * zoom);
    final x = math.max(0.0, image.width / 2 - half.width);
    final y = math.max(0.0, image.height / 2 - half.height);
    _offset.value = Offset(center.dx.clamp(-x, x), center.dy.clamp(-y, y));
    _zoom.value = zoom;
  }

  Future<void> _save() async {
    final image = _photo?.image;
    if (_loading || image == null || _saving) return;
    setState(() => _saving = true);
    final extent = _base / _zoom.value;
    final center = Offset(image.width / 2, image.height / 2) + _offset.value;
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      image,
      Rect.fromCenter(
        center: center,
        width: extent.width,
        height: extent.height,
      ),
      Offset.zero & _output,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    ui.Image? result;
    try {
      result = await picture.toImage(
        _output.width.toInt(),
        _output.height.toInt(),
      );
      final png = await result.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw StateError('Missing PNG');
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(
          context,
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        designNotice(context, '没有保存成功，请再试一次');
      }
    } finally {
      result?.dispose();
      picture.dispose();
    }
  }

  Widget _stage(ui.Image image) => LayoutBuilder(
    builder: (context, box) {
      final size = box.biggest;
      final frameHeight = math.min(
        widget.cover ? 232.0 : 242.0,
        math.min(size.height - 26, (size.width - 24) / _output.aspectRatio),
      );
      final frame = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: frameHeight * _output.aspectRatio,
        height: frameHeight,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          RawGestureDetector(
            key: const ValueKey('background-crop-stage'),
            behavior: HitTestBehavior.opaque,
            gestures: {
              ScaleGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<ScaleGestureRecognizer>(
                    () => ScaleGestureRecognizer(debugOwner: this),
                    (gesture) => gesture
                      ..gestureSettings = const DeviceGestureSettings(
                        touchSlop: 4,
                      )
                      ..onStart = (event) {
                        _dragging.value = true;
                        _initialZoom = _zoom.value;
                        _anchor =
                            _offset.value +
                            (event.localFocalPoint - frame.center) *
                                ((_base.width / _initialZoom) / frame.width);
                      }
                      ..onUpdate = (event) {
                        final z = (_initialZoom * event.scale).clamp(1.0, 2.4);
                        _update(
                          z,
                          _anchor -
                              (event.localFocalPoint - frame.center) *
                                  ((_base.width / z) / frame.width),
                        );
                      }
                      ..onEnd = (_) => _dragging.value = false,
                  ),
            },
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _CropPainter(
                  image,
                  frame,
                  _base.width,
                  _offset,
                  _zoom,
                  _dragging,
                ),
              ),
            ),
          ),
          Positioned(
            left: 6,
            right: 6,
            bottom: 10,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Container(
                  decoration: const ShapeDecoration(
                    color: Color(0x94111112),
                    shape: StadiumBorder(),
                  ),
                  padding: const EdgeInsets.fromLTRB(12, 4, 10, 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      Text(
                        uiLabel(context, widget.cover ? '3:4 角色封面 · 拖动构图' : '聊天背景 · 拖动构图'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xebffffff),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Container(
                        width: .75,
                        height: 16,
                        color: const Color(0x3dffffff),
                      ),
                      CompanionPress(
                        tap: () => _update(1, Offset.zero),
                        child: Row(
                          spacing: 3,
                          children: [
                            companionIcon('undo', 12, Colors.white),
                            Text(
                              uiLabel(context, '复原'),
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final image = _photo?.image;
    Widget action(String title, bool primary, VoidCallback? tap) => Expanded(
      child: SizedBox(
        height: 48,
        child: TextButton(
          style: TextButton.styleFrom(
            shape: const StadiumBorder(),
            backgroundColor: primary ? _blue(c) : c.surface,
            foregroundColor: primary ? Colors.white : c.fg,
            textStyle: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: tap,
          child: Text(uiLabel(context, title)),
        ),
      ),
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 28),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.pop(context),
              child: Center(
                child: Container(
                  width: 38,
                  height: 6,
                  margin: const EdgeInsets.only(top: 8, bottom: 10),
                  decoration: ShapeDecoration(
                    color: c.dark
                        ? const Color(0x4ff0f6ff)
                        : const Color(0x4a000814),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 30,
              child: Center(
                child: Text(
                  uiLabel(context, widget.cover ? '裁剪角色封面' : '裁剪聊天背景'),
                  style: TextStyle(
                    color: c.fg,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.25,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 286,
              width: double.infinity,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: ColoredBox(
                  color: const Color(0xff101114),
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : image == null
                      ? Center(
                          child: Text(
                            uiLabel(context, '无法打开这张照片'),
                            style: TextStyle(color: Colors.white),
                          ),
                        )
                      : _stage(image),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 2),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(18),
              ),
              child: ValueListenableBuilder(
                valueListenable: _zoom,
                builder: (_, z, _) => _PictureSlider(
                  label: uiLabel(context, '画面缩放'),
                  text: '${z.toStringAsFixed(2)}×',
                  value: z,
                  min: 1,
                  max: 2.4,
                  action: CompanionPress(
                    tap: () {
                      if (!_loading && !_saving) _reselect();
                    },
                    child: Text(
                      uiLabel(context, '重选图片'),
                      style: TextStyle(
                        color: _blue(c),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  onChanged: (v) =>
                      _update((v * 50).round() / 50, _offset.value),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              spacing: 10,
              children: [
                action('取消', false, () => Navigator.pop(context)),
                action(
                  widget.cover ? '保存封面' : '设为背景',
                  true,
                  _loading || _saving || image == null ? null : _save,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter(
    this.image,
    this.frame,
    this.baseWidth,
    this.offset,
    this.zoom,
    this.dragging,
  ) : super(repaint: Listenable.merge([offset, zoom, dragging]));
  final ui.Image image;
  final Rect frame;
  final double baseWidth;
  final ValueListenable<Offset> offset;
  final ValueListenable<double> zoom;
  final ValueListenable<bool> dragging;
  @override
  void paint(Canvas canvas, Size size) {
    final scale = frame.width / baseWidth * zoom.value;
    final dest = Rect.fromCenter(
      center: frame.center - offset.value * scale,
      width: image.width * scale,
      height: image.height * scale,
    );
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      dest,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final cut = RRect.fromRectAndRadius(frame, const Radius.circular(16));
    canvas.drawDRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.zero),
      cut,
      Paint()..color = const Color(0x8f000000),
    );
    final grid = Paint()
      ..color = dragging.value
          ? const Color(0x57ffffff)
          : const Color(0x29ffffff)
      ..strokeWidth = .75;
    for (final f in [1 / 3, 2 / 3]) {
      final x = frame.left + frame.width * f, y = frame.top + frame.height * f;
      canvas.drawLine(Offset(x, frame.top), Offset(x, frame.bottom), grid);
      canvas.drawLine(Offset(frame.left, y), Offset(frame.right, y), grid);
    }
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0xebffffff);
    canvas.drawRRect(cut, edge);
    edge
      ..strokeWidth = 2.5
      ..color = Colors.white;
    final corners = Path();
    for (final point in [
      frame.topLeft,
      frame.topRight,
      frame.bottomLeft,
      frame.bottomRight,
    ]) {
      corners.addRect(Rect.fromCenter(center: point, width: 29, height: 29));
    }
    canvas.save();
    canvas.clipPath(corners);
    canvas.drawRRect(cut.inflate(.5), edge);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.image != image || old.frame != frame || old.baseWidth != baseWidth;
}
