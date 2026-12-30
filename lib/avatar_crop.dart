import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'design_widgets.dart';

class ProfileSaveButton extends StatelessWidget {
  const ProfileSaveButton({
    super.key,
    required this.onPressed,
    this.label = '保存',
  });

  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: context.foreground,
      disabledForegroundColor: context.subtle,
      backgroundColor: context.dark
          ? const Color(0xff303030)
          : const Color(0xffe2e2e2),
      disabledBackgroundColor: context.dark
          ? const Color(0xff1c1c1c)
          : const Color(0xffececec),
      minimumSize: const Size(64, 38),
      padding: const EdgeInsets.symmetric(horizontal: 17),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
    child: Text(uiLabel(context, label)),
  );
}

Future<Uint8List?> pickCroppedAvatar(
  BuildContext context, {
  required String routeName,
  double? coverAspectRatio,
}) async {
  const platform = MethodChannel('app.rp.preview/platform');
  FocusScope.of(context).unfocus();
  try {
    final original = await platform.invokeMethod<Uint8List>('pickProfilePhoto');
    if (original == null ||
        !context.mounted ||
        ModalRoute.isCurrentOf(context) != true) {
      return null;
    }
    return await Navigator.of(context).push(
      pageRoute<Uint8List>(
        context,
        (_) => AvatarCropPage(original, coverAspectRatio: coverAspectRatio),
        settings: RouteSettings(name: routeName),
      ),
    );
  } on MissingPluginException {
    if (context.mounted) designNotice(context, '这台设备暂不支持选择照片');
  } on PlatformException catch (error) {
    if (context.mounted && error.code != 'photo_busy') {
      designNotice(context, error.message ?? '无法打开照片');
    }
  }
  return null;
}

Size _fit(double width, double height, double aspectRatio) {
  final fittedWidth = math.min(width, height * aspectRatio);
  return Size(fittedWidth, fittedWidth / aspectRatio);
}

Rect _source(ui.Image image, Offset center, double zoom, double aspectRatio) {
  final extent =
      _fit(image.width.toDouble(), image.height.toDouble(), aspectRatio) / zoom;
  return Rect.fromCenter(
    center: center,
    width: extent.width,
    height: extent.height,
  );
}

Future<Uint8List> renderRolePicture(
  ui.Image image, {
  double? coverAspectRatio,
  required Offset center,
  required double zoom,
}) async {
  final aspect = coverAspectRatio ?? 1.0;
  final longestEdge = coverAspectRatio == null ? 512.0 : 768.0;
  final target = _fit(longestEdge, longestEdge, aspect);
  final width = target.width.round();
  final height = target.height.round();
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    _source(image, center, zoom, aspect),
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  ui.Image? cropped;
  try {
    cropped = await picture.toImage(width, height);
    final encoded = await cropped.toByteData(format: ui.ImageByteFormat.png);
    if (encoded == null) throw StateError('Empty avatar');
    return encoded.buffer.asUint8List(
      encoded.offsetInBytes,
      encoded.lengthInBytes,
    );
  } finally {
    cropped?.dispose();
    picture.dispose();
  }
}

class AvatarCropPage extends StatefulWidget {
  const AvatarCropPage(this.photo, {super.key, this.coverAspectRatio});

  final Uint8List photo;
  final double? coverAspectRatio;

  @override
  State<AvatarCropPage> createState() => _AvatarCropPageState();
}

class _AvatarCropPageState extends State<AvatarCropPage> {
  ui.Image? _image;
  double get _aspect => widget.coverAspectRatio ?? 1;
  final _center = ValueNotifier(Offset.zero);
  final _zoom = ValueNotifier(1.0);
  Offset _anchor = Offset.zero;
  double _startZoom = 1;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  Future<void> _decode() async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(widget.photo);
      final image = (await codec.getNextFrame()).image;
      if (!mounted) {
        image.dispose();
        return;
      }
      _center.value = Offset(image.width / 2, image.height / 2);
      setState(() => _image = image);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开这张照片');
    } finally {
      codec?.dispose();
    }
  }

  void _updatePose(ui.Image image, Offset center, double zoom) {
    final size =
        _fit(image.width.toDouble(), image.height.toDouble(), _aspect) / zoom;
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;
    _center.value = Offset(
      center.dx.clamp(halfWidth, image.width - halfWidth),
      center.dy.clamp(halfHeight, image.height - halfHeight),
    );
    _zoom.value = zoom;
  }

  Future<void> _save() async {
    final image = _image;
    if (image == null || _saving) return;
    setState(() => _saving = true);
    try {
      final bytes = await renderRolePicture(
        image,
        coverAspectRatio: widget.coverAspectRatio,
        center: _center.value,
        zoom: _zoom.value,
      );
      if (mounted && ModalRoute.isCurrentOf(context) == true)
        Navigator.pop(context, bytes);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        designNotice(context, '没有保存成功，请再试一次');
      }
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    _center.dispose();
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Scaffold(
      backgroundColor: context.settings,
      body: SafeArea(
        child: Column(
          children: [
            DesignHeader(
              title: Text(uiLabel(context, widget.coverAspectRatio == null ? '裁剪头像' : '裁剪封面')),
              leading: RoundAction(
                'back',
                '返回',
                () => Navigator.maybePop(context),
                style: RoundStyle.floating,
                iconSize: 20,
              ),
              trailing: ProfileSaveButton(
                onPressed: image == null || _saving ? null : _save,
              ),
              sidePadding: 12,
              titleSize: 19,
            ),
            Expanded(
              child: image == null
                  ? Center(
                      child: _error == null
                          ? const CircularProgressIndicator()
                          : Text(uiLabel(context, _error!)),
                    )
                  : LayoutBuilder(
                      builder: (context, limits) {
                        final view = _fit(
                          math.max(1, limits.maxWidth - 32),
                          math.max(1, limits.maxHeight - 16),
                          _aspect,
                        );
                        final viewCenter = view.center(Offset.zero);
                        final imageWidth = _fit(
                          image.width.toDouble(),
                          image.height.toDouble(),
                          _aspect,
                        ).width;
                        return Center(
                          child: GestureDetector(
                            key: ValueKey(
                              widget.coverAspectRatio == null
                                  ? 'avatar-crop-viewport'
                                  : 'cover-crop-viewport',
                            ),
                            behavior: HitTestBehavior.opaque,
                            onScaleStart: (details) {
                              _startZoom = _zoom.value;
                              _anchor =
                                  _center.value +
                                  (details.localFocalPoint - viewCenter) *
                                      (imageWidth / _startZoom / view.width);
                            },
                            onScaleUpdate: (details) {
                              if (_saving) return;
                              final zoom = (_startZoom * details.scale).clamp(
                                1.0,
                                5.0,
                              );
                              final center =
                                  _anchor -
                                  (details.localFocalPoint - viewCenter) *
                                      (imageWidth / zoom / view.width);
                              _updatePose(image, center, zoom);
                            },
                            child: RepaintBoundary(
                              child: CustomPaint(
                                size: view,
                                painter: _CropPreview(
                                  image,
                                  _center,
                                  _zoom,
                                  view,
                                  circular: widget.coverAspectRatio == null,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (image != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
                child: Row(
                  spacing: 8,
                  children: [
                    Text(
                      uiLabel(context, '缩放'),
                      style: TextStyle(
                        color: context.secondaryText,
                        fontSize: 13,
                      ),
                    ),
                    Expanded(
                      child: ValueListenableBuilder(
                        valueListenable: _zoom,
                        builder: (context, zoom, _) => RelinkSlider(
                          min: 1,
                          max: 5,
                          value: zoom,
                          semanticFormatterCallback: (value) =>
                              '${value.toStringAsFixed(1)} 倍',
                          onChanged: _saving
                              ? null
                              : (zoom) =>
                                    _updatePose(image, _center.value, zoom),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CropPreview extends CustomPainter {
  _CropPreview(
    this.image,
    this.center,
    this.zoom,
    this.view, {
    required this.circular,
  }) : super(repaint: Listenable.merge([center, zoom]));

  final ui.Image image;
  final ValueListenable<Offset> center;
  final ValueListenable<double> zoom;
  final Size view;
  final bool circular;
  late final _viewport = Offset.zero & view;
  late final _radius = math.max(0.0, view.width / 2 - .75);
  late final _mask = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(_viewport)
    ..addOval(Rect.fromCircle(center: _viewport.center, radius: _radius));
  static final _photoPaint = Paint()..filterQuality = FilterQuality.low;
  static final _maskPaint = Paint()..color = const Color(0x88000000);
  static final _edgePaint = Paint()
    ..color = const Color(0xeaffffff)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    // Dragging changes only the source rectangle. Decode the original once
    // and encode the cropped pixels only when the user presses Save.
    canvas.drawImageRect(
      image,
      _source(image, center.value, zoom.value, view.aspectRatio),
      _viewport,
      _photoPaint,
    );
    if (circular) {
      canvas.drawPath(_mask, _maskPaint);
      canvas.drawCircle(_viewport.center, _radius, _edgePaint);
    } else {
      canvas.drawRect(_viewport.deflate(.75), _edgePaint);
    }
  }

  @override
  bool shouldRepaint(_CropPreview old) =>
      image != old.image ||
      center != old.center ||
      zoom != old.zoom ||
      view != old.view ||
      circular != old.circular;
}
