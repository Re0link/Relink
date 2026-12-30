import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

const beautyImageLimit = 3 * 1024 * 1024;
const maxBeautyFrames = 120;

typedef _Slide = ({Uint8List bytes, Duration delay});

class BeautyImage extends MemoryImage {
  BeautyImage._(super.bytes, this.width, this.height, this.slice, this._slides);

  final int width, height;
  final Rect slice;
  final List<_Slide>? _slides;
  int get slides => _slides?.length ?? 1;

  factory BeautyImage(
    List<Uint8List> files, {
    int interval = 100,
    List<int>? point,
  }) {
    if (files.isEmpty ||
        files.length > maxBeautyFrames ||
        interval < 16 ||
        interval > 10000) {
      throw const FormatException('动画帧数或间隔无效');
    }
    final bytes = files.first;
    final (w, h) = _dimensions(bytes);
    _checkSize(w, h, files.length);
    final data = ByteData.sublistView(bytes);
    Rect? slice;
    List<_Slide>? frames;
    if (bytes.first == 137) {
      for (final (type, offset, size) in _chunks(bytes)) {
        if (type == 'npTc' &&
            size >= 48 &&
            bytes[offset + 1] == 2 &&
            bytes[offset + 2] == 2) {
          slice = Rect.fromLTRB(
            data.getUint32(offset + 32).toDouble(),
            data.getUint32(offset + 40).toDouble(),
            data.getUint32(offset + 36).toDouble(),
            data.getUint32(offset + 44).toDouble(),
          );
        }
        if (type == 'acTL' && files.length == 1) {
          frames = _splitAnimation(bytes, w, h);
          break;
        }
        if (type == 'IDAT') break;
      }
    }
    if (files.length > 1) {
      for (final file in files) {
        if (_dimensions(file) != (w, h) || file.first != 137) {
          throw const FormatException('序列帧应为相同尺寸的 PNG');
        }
      }
      frames = [
        for (final file in files)
          (bytes: file, delay: Duration(milliseconds: interval)),
      ];
    }
    final x = point?.first ?? w ~/ 2, y = point?.last ?? h ~/ 2;
    slice ??= Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1);
    if (slice.left < 0 ||
        slice.right > w ||
        slice.top < 0 ||
        slice.bottom > h ||
        slice.isEmpty) {
      throw const FormatException('气泡拉伸位置无效');
    }
    return BeautyImage._(bytes, w, h, slice, frames);
  }

  static void _checkSize(int w, int h, int count) {
    if (w < 8 ||
        h < 8 ||
        w > 1024 ||
        h > 1024 ||
        count < 1 ||
        count > maxBeautyFrames ||
        w * h * count > 5000000) {
      throw const FormatException('图片过大或动画帧数过多');
    }
  }

  Future<void> validate({required bool avatar}) async {
    if (avatar && width != height) throw const FormatException('请选择正方形的透明头像挂件');
    try {
      for (final slide in _slides ?? [(bytes: bytes, delay: Duration.zero)]) {
        final codec = await ui.instantiateImageCodec(slide.bytes);
        try {
          _checkSize(width, height, codec.frameCount);
          final frame = await codec.getNextFrame();
          try {
            if (frame.image.width != width || frame.image.height != height)
              throw const FormatException('图片尺寸无效');
            if (avatar &&
                identical(slide.bytes, _slides?.first.bytes ?? bytes)) {
              final rgba = await frame.image.toByteData();
              if (rgba == null ||
                  rgba.getUint8(((height ~/ 2) * width + width ~/ 2) * 4 + 3) >
                      200) {
                throw const FormatException('挂件中心需要透明，才能看到头像');
              }
            }
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('无法解码装扮图片');
    }
  }

  @override
  ImageStreamCompleter loadImage(MemoryImage key, ImageDecoderCallback decode) {
    final slides = _slides;
    if (slides == null) return super.loadImage(key, decode);
    return MultiFrameImageStreamCompleter(
      codec: Future.value(_SlideCodec(slides)),
      scale: 1,
    );
  }
}

(int, int) _dimensions(Uint8List b) {
  if (b.length >= 24 && b.length <= beautyImageLimit) {
    final d = ByteData.sublistView(b);
    if (d.getUint32(0) == 0x89504e47 &&
        d.getUint32(4) == 0x0d0a1a0a &&
        d.getUint32(12) == 0x49484452) {
      return (d.getUint32(16), d.getUint32(20));
    }
    int word(int i) => d.getUint16(i, Endian.little);
    if (b[0] == 71 && b[1] == 73 && b[2] == 70) return (word(6), word(8));
    if (d.getUint32(0) == 0x52494646 &&
        d.getUint32(8) == 0x57454250 &&
        b.length >= 30) {
      switch (d.getUint32(12)) {
        case 0x56503858:
          return (1 + word(24) + (b[26] << 16), 1 + word(27) + (b[29] << 16));
        case 0x5650384c:
          return (
            1 + (word(21) & 16383),
            1 + ((d.getUint32(21, Endian.little) >> 14) & 16383),
          );
        case 0x56503820:
          return (word(26) & 16383, word(28) & 16383);
      }
    }
  }
  throw const FormatException('请选择 3 MB 以内的 PNG、APNG、GIF 或 WebP');
}

Iterable<(String, int, int)> _chunks(Uint8List bytes) sync* {
  final data = ByteData.sublistView(bytes);
  for (int i = 8; i + 12 <= bytes.length;) {
    final n = data.getUint32(i);
    if (i + 12 + n > bytes.length) throw const FormatException('PNG 数据不完整');
    final type = String.fromCharCodes(bytes, i + 4, i + 8);
    yield (type, i + 8, n);
    i += n + 12;
  }
}

final _crc = List.generate(256, (value) {
  for (int i = 0; i < 8; i++) {
    value = (value >> 1) ^ ((value & 1) == 1 ? 0xedb88320 : 0);
  }
  return value;
});

Uint8List _idat(Uint8List payload) {
  final b = Uint8List(payload.length + 12);
  final data = ByteData.sublistView(b);
  data.setUint32(0, payload.length);
  data.setUint32(4, 0x49444154);
  b.setRange(8, b.length - 4, payload);
  var crc = 0xffffffff;
  for (int i = 4; i < b.length - 4; i++) {
    crc = (crc >> 8) ^ _crc[(crc ^ b[i]) & 255];
  }
  data.setUint32(b.length - 4, crc ^ 0xffffffff);
  return b;
}

List<_Slide> _splitAnimation(Uint8List bytes, int w, int h) {
  final data = ByteData.sublistView(bytes);
  final header = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 8));
  final frames = <_Slide>[];
  final body = BytesBuilder(copy: false);
  var count = 0;
  Duration? delay;
  bool cleared = true;
  void finish() {
    if (delay == null) return;
    if (body.isEmpty || frames.length >= count)
      throw const FormatException('动图帧缺失');
    final frame = BytesBuilder(copy: false)
      ..add(header.toBytes())
      ..add(body.takeBytes())
      ..add(const [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]);
    frames.add((bytes: frame.takeBytes(), delay: delay));
  }

  for (final (type, i, n) in _chunks(bytes)) {
    switch (type) {
      case 'IHDR' || 'PLTE' || 'tRNS':
        if (header.length + n > 2048) throw const FormatException('PNG 头无效');
        header.add(Uint8List.sublistView(bytes, i - 8, i + n + 4));
      case 'acTL':
        if (n != 8) throw const FormatException('动图头无效');
        count = data.getUint32(i);
        BeautyImage._checkSize(w, h, count);
      case 'fcTL':
        finish();
        if (n != 26 ||
            data.getUint32(i + 4) != w ||
            data.getUint32(i + 8) != h ||
            data.getUint32(i + 12) != 0 ||
            data.getUint32(i + 16) != 0 ||
            (!cleared && bytes[i + 25] != 0)) {
          throw const FormatException('暂不支持局部叠帧 APNG，请使用动态 WebP 或 GIF');
        }
        cleared = bytes[i + 24] == 1;
        final denominator = data.getUint16(i + 22);
        delay = Duration(
          milliseconds:
              (1000 *
                      data.getUint16(i + 20) /
                      (denominator == 0 ? 100 : denominator))
                  .round()
                  .clamp(16, 10000),
        );
      case 'IDAT':
        if (delay != null)
          body.add(Uint8List.sublistView(bytes, i - 8, i + n + 4));
      case 'fdAT':
        if (n < 4) throw const FormatException('动画帧损坏');
        body.add(_idat(Uint8List.sublistView(bytes, i + 4, i + n)));
      case 'IEND':
        finish();
    }
  }
  if (count == 0 || frames.length != count)
    throw const FormatException('动图帧数不符');
  return frames;
}

class _SlideFrame implements ui.FrameInfo {
  _SlideFrame(this.image, this.duration);
  @override
  final ui.Image image;
  @override
  final Duration duration;
}

class _SlideCodec implements ui.Codec {
  _SlideCodec(this.slides);
  final List<_Slide> slides;
  final _cache = <ui.Image>[];
  int _index = 0;
  bool _disposed = false;
  @override
  int get frameCount => slides.length;
  @override
  int get repetitionCount => -1;

  // ImageCache shares the stream across rows. A loop only clones decoded
  // handles, without parsing PNG chunks or decoding the same frames again.
  @override
  Future<ui.FrameInfo> getNextFrame() async {
    final index = _index;
    _index = (_index + 1) % frameCount;
    final slide = slides[index];
    if (index < _cache.length)
      return _SlideFrame(_cache[index].clone(), slide.delay);
    final codec = await ui.instantiateImageCodec(slide.bytes);
    try {
      final image = (await codec.getNextFrame()).image;
      if (!_disposed) _cache.add(image.clone());
      return _SlideFrame(image, slide.delay);
    } finally {
      codec.dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final image in _cache) {
      image.dispose();
    }
    _cache.clear();
  }
}

class BubbleArtwork extends StatelessWidget {
  const BubbleArtwork(
    this.base,
    this.overlay,
    this.opacity,
    this.child, {
    super.key,
  });
  final BeautyImage base;
  final BeautyImage? overlay;
  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    clipBehavior: Clip.none,
    children: [
      if (TickerMode.valuesOf(context).enabled)
        Positioned.fill(
          top: overlay == null ? 0 : -4,
          bottom: overlay == null ? 0 : -4,
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (context, bounds) {
                Widget layer(BeautyImage art) {
                  final scale = math.max(
                    art.height / (overlay == null ? 36 : 46),
                    math.max(
                      art.width / math.max(1.0, bounds.maxWidth),
                      art.height / math.max(1.0, bounds.maxHeight),
                    ),
                  );
                  final slice = art.slice;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      image: DecorationImage(
                        image: art,
                        fit: BoxFit.fill,
                        centerSlice: Rect.fromLTRB(
                          slice.left / scale,
                          slice.top / scale,
                          slice.right / scale,
                          slice.bottom / scale,
                        ),
                        scale: scale,
                        opacity: opacity,
                      ),
                    ),
                  );
                }

                return RepaintBoundary(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      layer(base),
                      if (overlay case final art?) layer(art),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      child,
    ],
  );
}
