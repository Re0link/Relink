import 'app_language.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show getSaveLocation;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart' show RenderImage, RenderObject;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'companion_chrome.dart';
import 'controls.dart';
import 'design_widgets.dart' show designNotice;
import 'video_formats.dart';

final _extensions = {
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/webp': 'webp',
  'image/gif': 'gif',
  'image/heic': 'heic',
  'image/heif': 'heif',
  'image/bmp': 'bmp',
  'image/avif': 'avif',
  for (final e in videoMimeByExtension.entries) e.value: e.key,
};

String _mime(String name) {
  final suffix = name.split('.').last.toLowerCase();
  if (suffix == 'jpeg') return 'image/jpeg';
  return _extensions.entries.where((e) => e.value == suffix).firstOrNull?.key ??
      'application/octet-stream';
}

class PreviewMedia {
  PreviewMedia.file(File source, {String? name, this.video = false})
    : name = name ?? source.uri.pathSegments.last,
      file = (() => Future.value(source)),
      local = source,
      picture = null,
      url = null,
      headers = const {},
      bytes = null,
      mime = null;

  PreviewMedia.resolved(
    this.name,
    this.file, {
    this.picture,
    this.video = false,
  }) : local = null,
       url = null,
       headers = const {},
       bytes = null,
       mime = null;

  PreviewMedia.network(
    this.name,
    this.url, {
    this.headers = const {},
    this.video = false,
    this.picture,
  }) : file = null,
       local = null,
       bytes = null,
       mime = null;

  PreviewMedia.memory(this.name, this.bytes, {this.mime, this.video = false})
    : file = null,
      local = null,
      picture = null,
      url = null,
      headers = const {};

  final String name;
  final String? mime;
  final bool video;
  final File? local;
  final Future<File> Function()? file;
  final Future<Uint8List> Function()? bytes;
  final String? url;
  final Map<String, String> headers;
  final WidgetBuilder? picture;

  // Resolve once per item. A picker can give us a filename without an
  // extension, or just application/octet-stream for a named video.
  late final String _localType = video && !_extensions.containsKey(mime)
      ? _mime(name)
      : mime ?? _mime(name);

  Future<Uint8List>? _read;
  Future<Uint8List> _data() =>
      _read ??= bytes!().onError<Object>((error, stack) {
        _read = null;
        Error.throwWithStackTrace(error, stack);
      });

  Widget image(BuildContext context) {
    if (picture != null) return picture!(context);
    Widget error(BuildContext _, Object error, StackTrace? stack) =>
        const _Unavailable('图片');
    if (local != null)
      return Image.file(local!, fit: BoxFit.contain, errorBuilder: error);
    if (bytes != null)
      return FutureBuilder(
        future: _data(),
        builder: (_, snapshot) => snapshot.hasError
            ? const _Unavailable('图片')
            : snapshot.hasData
            ? Image.memory(
                snapshot.requireData,
                fit: BoxFit.contain,
                errorBuilder: error,
              )
            : const _Loading(),
      );
    return Image.network(
      url!,
      headers: headers,
      fit: BoxFit.contain,
      errorBuilder: error,
    );
  }

  Future<String> _fetch(File target) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    const timeout = Duration(seconds: 30);
    try {
      final request = await client.getUrl(Uri.parse(url!));
      request.followRedirects = headers.isEmpty;
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final type = response.headers.contentType?.mimeType;
      final limit = video ? 128 << 20 : 32 << 20;
      if (response.statusCode != 200 ||
          type == null ||
          !_extensions.containsKey(type) ||
          !type.startsWith(video ? 'video/' : 'image/') ||
          response.contentLength > limit) {
        await response.listen(null).cancel();
        throw const FormatException();
      }
      var received = 0;
      // Video originals can be large. Stream once on download, never on a
      // position tick or while the user is paging through images.
      await response
          .timeout(timeout)
          .map((chunk) {
            received += chunk.length;
            if (received > limit) throw const FormatException();
            return chunk;
          })
          .pipe(target.openWrite());
      if (received == 0) throw const FormatException();
      return type;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> save(BuildContext context) async {
    Directory? temp;
    try {
      final File original;
      var type = _localType;
      if (file != null) {
        original = await file!();
        if (await FileSystemEntity.isLink(original.path) ||
            !await original.exists())
          throw const FileSystemException();
      } else {
        temp = await Directory.systemTemp.createTemp('relink-media-');
        original = File('${temp.path}/original');
        if (bytes != null) {
          await original.writeAsBytes(await _data());
        } else {
          type = await _fetch(original);
        }
      }
      if (!context.mounted || ModalRoute.isCurrentOf(context) == false)
        return false;
      var title = name.replaceAll(RegExp(r'[/\\\x00-\x1f:*?"<>|]'), '_').trim();
      if (title.isEmpty || title == '.' || title == '..')
        title = video ? '视频' : '图片';
      if (_mime(title) != type && _extensions[type] != null)
        title = '$title.${_extensions[type]}';
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await companionPlatform.invokeMethod<bool>('exportResource', {
              'path': original.path,
              'name': title,
              'mime': type,
            }) ==
            true;
      }
      final destination = await getSaveLocation(suggestedName: title);
      if (destination == null) return false;
      if (await File(destination.path).exists() &&
          await FileSystemEntity.identical(original.path, destination.path))
        return true;
      await original.copy(destination.path);
      return true;
    } finally {
      if (temp != null) await temp.delete(recursive: true);
    }
  }
}

Future<void> openMediaPreview(
  BuildContext context,
  List<PreviewMedia> items, {
  int index = 0,
  BuildContext? thumbnail,
}) {
  final navigator = Navigator.of(context);
  final reduced = context.reducedMotion;
  final source = reduced || items[index].video || thumbnail == null
      ? null
      : _Thumbnail.capture(thumbnail, navigator.overlay!.context);
  return navigator.push(_PreviewRoute(items, index, reduced, source));
}

class _Thumbnail {
  const _Thumbnail(this.image, this.rect);
  final ui.Image image;
  final Rect rect;

  static _Thumbnail? capture(BuildContext thumbnail, BuildContext overlay) {
    // Only visit the tapped tile once. Animation frames reuse its decoded
    // image handle and geometry without measuring the chat or reading files.
    RenderImage? found;
    void visit(RenderObject object) {
      if (found != null) return;
      if (object is RenderImage && object.image != null) {
        found = object;
      } else {
        object.visitChildren(visit);
      }
    }

    final root = thumbnail.findRenderObject();
    if (root == null || !root.attached) return null;
    visit(root);
    final box = found;
    if (box == null || !box.hasSize || box.size.isEmpty) return null;
    final image = box.image!;
    final size = Size(image.width.toDouble(), image.height.toDouble());
    final fit = applyBoxFit(
      box.fit ?? BoxFit.scaleDown,
      size / box.scale,
      box.size,
    );
    final origin = box.localToGlobal(
      Offset.zero,
      ancestor: overlay.findRenderObject(),
    );
    final rect = Alignment.center.inscribe(fit.destination, origin & box.size);
    if (!rect.isFinite || rect.isEmpty) return null;
    return _Thumbnail(image.clone(), rect);
  }
}

class _PreviewRoute extends PageRouteBuilder<void> {
  _PreviewRoute(List<PreviewMedia> items, int index, bool reduced, this.source)
    : super(
        transitionDuration: reduced
            ? Duration.zero
            : const Duration(milliseconds: 260),
        reverseTransitionDuration: reduced
            ? Duration.zero
            : const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => _Viewer(items, index),
      );

  final _Thumbnail? source;
  bool returnToSource = true;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (transitionDuration == Duration.zero) return child;
    final t = animation.value;
    final thumb = returnToSource ? source : null;
    final progress = Curves.easeOutCubic.transform(t);
    return CustomPaint(
      key: const ValueKey('fullscreen-media-transition'),
      painter: t == 1 ? null : _PreviewFlight(thumb, progress),
      child: Transform.scale(
        scale: thumb == null ? .94 + .06 * progress : 1,
        child: Opacity(
          opacity: thumb == null
              ? progress
              : const Interval(.7, 1).transform(t),
          child: child,
        ),
      ),
    );
  }

  @override
  void dispose() {
    source?.image.dispose();
    super.dispose();
  }
}

class _PreviewFlight extends CustomPainter {
  const _PreviewFlight(this.source, this.progress);
  final _Thumbnail? source;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Offset.zero & size;
    canvas.drawRect(
      screen,
      Paint()..color = Colors.black.withValues(alpha: progress),
    );
    final thumb = source;
    if (thumb == null) return;
    final pixels = Size(
      thumb.image.width.toDouble(),
      thumb.image.height.toDouble(),
    );
    final target = Alignment.center.inscribe(
      applyBoxFit(BoxFit.contain, pixels, size).destination,
      screen,
    );
    final rect = Rect.lerp(thumb.rect, target, progress)!;
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(12 * (1 - progress))),
    );
    paintImage(
      canvas: canvas,
      rect: rect,
      image: thumb.image,
      fit: BoxFit.cover,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PreviewFlight old) =>
      old.progress != progress || old.source != source;
}

class _Viewer extends StatefulWidget {
  const _Viewer(this.items, this.initial);
  final List<PreviewMedia> items;
  final int initial;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late final pages = PageController(initialPage: widget.initial);
  late final current = ValueNotifier(widget.initial);
  final saving = ValueNotifier(false);
  final zoomed = ValueNotifier(false);

  @override
  void dispose() {
    pages.dispose();
    current.dispose();
    saving.dispose();
    zoomed.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving.value) return;
    final item = widget.items[current.value];
    saving.value = true;
    try {
      final saved = await item.save(context);
      if (mounted && saved)
        designNotice(context, item.video ? '视频已保存' : '图片已保存');
    } catch (_) {
      if (mounted) designNotice(context, '下载失败，请稍后重试');
    } finally {
      if (mounted) saving.value = false;
    }
  }

  Widget _page(BuildContext context, int i) {
    final item = widget.items[i];
    if (item.video)
      return ValueListenableBuilder(
        valueListenable: current,
        builder: (_, index, _) =>
            i == index ? _Video(item) : const SizedBox.shrink(),
      );
    return _ZoomImage(item.image(context), (value) {
      if (mounted && current.value == i) zoomed.value = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final route = ModalRoute.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (count == 1)
              _page(context, 0)
            else
              ValueListenableBuilder(
                valueListenable: zoomed,
                builder: (_, locked, _) => PageView.builder(
                  controller: pages,
                  itemCount: count,
                  physics: locked
                      ? const NeverScrollableScrollPhysics()
                      : const PageScrollPhysics(),
                  onPageChanged: (index) {
                    current.value = index;
                    if (route is _PreviewRoute) {
                      route.returnToSource = index == widget.initial;
                    }
                    zoomed.value = false;
                  },
                  itemBuilder: _page,
                ),
              ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _Button(
                          '关闭',
                          companionIcon('close', 21, Colors.white),
                          () => Navigator.pop(context),
                        ),
                        ValueListenableBuilder(
                          valueListenable: saving,
                          builder: (_, busy, _) => _Button(
                            '下载',
                            busy
                                ? const _Loading()
                                : companionIcon('download', 23, Colors.white),
                            busy ? null : _save,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    if (count > 1)
                      IgnorePointer(
                        child: ValueListenableBuilder(
                          valueListenable: current,
                          builder: (_, index, _) {
                            final first = (index - 3).clamp(
                              0,
                              math.max(0, count - 7),
                            );
                            return Semantics(
                              label: uiLabel(context, '第 {0} 项，共 {1} 项', [index + 1, count]),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (
                                    var i = first;
                                    i < math.min(first + 7, count);
                                    i++
                                  )
                                    Container(
                                      width: 8,
                                      height: 8,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: index == i
                                            ? Colors.white
                                            : Colors.white30,
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Colors.black45,
                                            blurRadius: 3,
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button(this.label, this.icon, this.tap);
  final String label;
  final Widget icon;
  final VoidCallback? tap;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: uiLabel(context, label),
    onPressed: tap,
    icon: icon,
    style: IconButton.styleFrom(
      fixedSize: const Size.square(48),
      foregroundColor: Colors.white,
      backgroundColor: const Color(0xd9333335),
      disabledBackgroundColor: const Color(0xd9333335),
      shape: const CircleBorder(),
    ),
  );
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) => const Center(
    child: SizedBox.square(
      dimension: 22,
      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
    ),
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable(this.kind);
  final String kind;
  @override
  Widget build(BuildContext context) => Center(
    child: Text(uiLabel(context, '{0}暂时无法查看', [kind]), style: const TextStyle(color: Colors.white70)),
  );
}

class _ZoomImage extends StatefulWidget {
  const _ZoomImage(this.image, this.zoom);
  final ValueChanged<bool> zoom;
  final Widget image;
  @override
  State<_ZoomImage> createState() => _ZoomImageState();
}

class _ZoomImageState extends State<_ZoomImage> {
  final _transform = TransformationController();
  Offset _point = Offset.zero;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_updateLock);
  }

  void _updateLock() =>
      widget.zoom(_transform.value.getMaxScaleOnAxis() > 1.001);

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: (tap) => _point = tap.localPosition,
    onDoubleTap: () {
      final matrix = Matrix4.identity();
      if (_transform.value.getMaxScaleOnAxis() <= 1.01) {
        matrix
          ..translateByDouble(-2 * _point.dx, -2 * _point.dy, 0, 1)
          ..scaleByDouble(3, 3, 1, 1);
      }
      _transform.value = matrix;
    },
    child: InteractiveViewer(
      transformationController: _transform,
      maxScale: 6,
      child: SizedBox.expand(child: widget.image),
    ),
  );
}

class _Video extends StatefulWidget {
  const _Video(this.item);
  final PreviewMedia item;
  @override
  State<_Video> createState() => _VideoState();
}

class _VideoState extends State<_Video> {
  VideoPlayerController? player;
  Directory? temp;
  late final ready = _load();
  final controls = ValueNotifier((playing: false, muted: false, failed: false));

  Future<void> _load() async {
    final item = widget.item;
    final VideoPlayerController controller;
    if (item.bytes != null) {
      final data = await item._data();
      if (!mounted) return;
      final dir = await Directory.systemTemp.createTemp('relink-video-');
      if (!mounted) {
        await dir.delete();
        return;
      }
      temp = dir;
      final ext = _extensions[item._localType];
      final file = File('${dir.path}/video${ext == null ? '' : '.$ext'}');
      await file.writeAsBytes(data);
      if (!mounted) return;
      controller = VideoPlayerController.file(file);
    } else if (item.file != null) {
      final original = await item.file!();
      if (!mounted) return;
      controller = VideoPlayerController.file(original);
    } else {
      controller = VideoPlayerController.networkUrl(
        Uri.parse(item.url!),
        httpHeaders: item.headers,
      );
    }
    player = controller;
    controller.addListener(_update);
    await controller.initialize();
    if (mounted) await controller.play();
  }

  // Position ticks belong to VideoProgressIndicator. Only publish changed
  // button state, so playback never rebuilds the gallery or its video.
  void _update() {
    final value = player!.value;
    controls.value = (
      playing: value.isPlaying,
      muted: value.volume == 0,
      failed: value.hasError,
    );
  }

  @override
  void dispose() {
    player?.removeListener(_update);
    controls.dispose();
    unawaited(_release());
    super.dispose();
  }

  Future<void> _release() async {
    await player?.dispose();
    if (temp != null) {
      if (player == null) {
        try {
          await ready;
        } catch (_) {}
      }
      await temp?.delete(recursive: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: ready,
    builder: (_, result) {
      if (result.hasError) return const _Unavailable('视频');
      if (result.connectionState != ConnectionState.done)
        return const _Loading();
      final p = player!;
      return ValueListenableBuilder(
        valueListenable: controls,
        child: Center(
          child: AspectRatio(
            aspectRatio: p.value.aspectRatio,
            child: VideoPlayer(p),
          ),
        ),
        builder: (_, state, video) {
          if (state.failed) return const _Unavailable('视频');
          void toggle() {
            if (state.playing) {
              p.pause();
            } else {
              p.play();
            }
          }

          return Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: toggle,
                child: video,
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 34),
                    child: DecoratedBox(
                      decoration: const ShapeDecoration(
                        color: Color(0xb31f1f21),
                        shape: StadiumBorder(),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: uiLabel(context, state.playing ? '暂停' : '播放'),
                            onPressed: toggle,
                            color: Colors.white,
                            icon: Icon(
                              state.playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                          ),
                          Expanded(
                            child: RepaintBoundary(
                              child: VideoProgressIndicator(
                                p,
                                allowScrubbing: true,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 20,
                                ),
                                colors: const VideoProgressColors(
                                  playedColor: Colors.white,
                                  bufferedColor: Colors.white38,
                                  backgroundColor: Colors.white24,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: uiLabel(context, state.muted ? '取消静音' : '静音'),
                            onPressed: () => p.setVolume(state.muted ? 1 : 0),
                            color: Colors.white,
                            icon: Icon(
                              state.muted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              size: 21,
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
    },
  );
}
