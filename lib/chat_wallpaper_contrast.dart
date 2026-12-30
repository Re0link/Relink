import 'app_language.dart';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ByteData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'state_providers.dart';

Color chatWallpaperTint(bool dark, int shade) {
  final opacity = dark
      ? (16 + shade * .85).round().clamp(0, 82) / 100
      : shade / 100;
  return (dark ? const Color(0xff08080c) : Colors.white).withValues(
    alpha: opacity,
  );
}

typedef _ImageRequest = ({ImageProvider image, ImageConfiguration config});

final _wallpaperPixels = FutureProvider.autoDispose
    .family<_WallpaperPixels?, _ImageRequest>((ref, request) {
      final stream = ResizeImage(
        request.image,
        width: 96,
        height: 128,
        policy: ResizeImagePolicy.fit,
      ).resolve(request.config);
      final result = Completer<_WallpaperPixels?>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          stream.removeListener(listener);
          result.complete(_WallpaperPixels.read(info));
        },
        onError: (_, _) {
          stream.removeListener(listener);
          result.complete(null);
        },
      );
      ref.onDispose(() {
        stream.removeListener(listener);
        if (!result.isCompleted) result.complete(null);
      });
      stream.addListener(listener);
      return result.future;
    });

class _WallpaperPixels {
  const _WallpaperPixels(this.width, this.height, this.rgba);

  final int width, height;
  final ByteData rgba;

  static Future<_WallpaperPixels?> read(ImageInfo info) async {
    try {
      final image = info.image;
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      return data == null
          ? null
          : _WallpaperPixels(image.width, image.height, data);
    } finally {
      info.dispose();
    }
  }

  List<Color> centerSamples(Size viewport, Color surface) {
    if (viewport.isEmpty) return const [];
    final size = Size(width.toDouble(), height.toDouble());
    final crop = Alignment.center.inscribe(
      applyBoxFit(BoxFit.cover, size, viewport).source,
      Offset.zero & size,
    );
    final center = Rect.fromCenter(
      center: crop.center,
      width: crop.width / 3,
      height: crop.height,
    );
    const rows = 15;
    const columns = 9;
    return [
      for (var row = 0; row < rows; row++)
        for (var column = 0; column < columns; column++)
          _sample(
            (center.left + (column + .5) * center.width / columns).floor(),
            (center.top + (row + .5) * center.height / rows).floor(),
            surface,
          ),
    ];
  }

  Color _sample(int x, int y, Color surface) {
    final offset = (y * width + x) * 4;
    return Color.alphaBlend(
      Color.fromARGB(
        rgba.getUint8(offset + 3),
        rgba.getUint8(offset),
        rgba.getUint8(offset + 1),
        rgba.getUint8(offset + 2),
      ),
      surface,
    );
  }
}

typedef _WallpaperCrop = ({
  _ImageRequest request,
  Size viewport,
  Color surface,
});

final _wallpaperSamples = Provider.autoDispose
    .family<List<Color>?, _WallpaperCrop>(
      (ref, crop) => ref
          .watch(_wallpaperPixels(crop.request))
          .asData
          ?.value
          ?.centerSamples(crop.viewport, crop.surface),
    );

Color _chooseTimeColor(List<Color> samples, Color tint) {
  const dark = Color(0xff141416);
  const light = Colors.white;
  const minimum = 4.5;
  final darkLuminance = dark.computeLuminance();
  var darkMisses = 0;
  var lightMisses = 0;
  var totalDark = 0.0;
  var totalLight = 0.0;
  for (final pixel in samples) {
    final y = Color.alphaBlend(tint, pixel).computeLuminance();
    final darkContrast = (y >= darkLuminance)
        ? (y + .05) / (darkLuminance + .05)
        : (darkLuminance + .05) / (y + .05);
    final lightContrast = 1.05 / (y + .05);
    if (darkContrast < minimum) darkMisses++;
    if (lightContrast < minimum) lightMisses++;
    totalDark += darkContrast;
    totalLight += lightContrast;
  }
  final useDark = darkMisses == lightMisses
      ? totalDark > totalLight
      : darkMisses < lightMisses;
  return useDark ? dark : light;
}

typedef _WallpaperView = ({
  ProviderListenable<ImageProvider?> image,
  ProviderListenable<int> shade,
  ImageConfiguration config,
  Size viewport,
  Color surface,
  bool dark,
});

final _timeColor = Provider.autoDispose.family<Color?, _WallpaperView>((
  ref,
  view,
) {
  final image = ref.watch(view.image);
  if (image == null) return null;
  final samples = ref.watch(
    _wallpaperSamples((
      request: (image: image, config: view.config),
      viewport: view.viewport,
      surface: view.surface,
    )),
  );
  if (samples == null || samples.isEmpty) {
    return Colors.white;
  }
  return _chooseTimeColor(
    samples,
    chatWallpaperTint(view.dark, ref.watch(view.shade)),
  );
});

class ChatWallpaperTimeColors extends StatelessWidget {
  const ChatWallpaperTimeColors({
    super.key,
    required this.wallImage,
    required this.shade,
    required this.surface,
    required this.child,
  });

  final ProviderListenable<ImageProvider?> wallImage;
  final ProviderListenable<int> shade;
  final Color surface;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final config = createLocalImageConfiguration(context);
    final dark = context.dark;
    return LayoutBuilder(
      builder: (_, constraints) {
        final provider = _timeColor((
          image: wallImage,
          shade: shade,
          config: config,
          viewport: constraints.biggest,
          surface: surface,
          dark: dark,
        ));
        return Consumer(
          builder: (_, ref, content) {
            ref.listen(provider, (_, _) {});
            return _TimeColorScope(provider: provider, child: content!);
          },
          child: child,
        );
      },
    );
  }

  static Widget timestamp(
    BuildContext context, {
    required String label,
    required TextStyle style,
  }) {
    Text text(Color? color) => Text(
      uiLabel(context, label),
      key: const ValueKey('message-time-anchor'),
      textAlign: TextAlign.center,
      style: color == null ? style : style.copyWith(color: color),
    );
    return withTimeColor(context, text);
  }

  static Widget withTimeColor(
    BuildContext context,
    Widget Function(Color?) builder,
  ) {
    final scope = context.dependOnInheritedWidgetOfExactType<_TimeColorScope>();
    return scope == null
        ? builder(null)
        : ProviderView(
            provider: scope.provider,
            builder: (_, color) => builder(color),
          );
  }
}

class _TimeColorScope extends InheritedWidget {
  const _TimeColorScope({required this.provider, required super.child});

  final ProviderListenable<Color?> provider;

  @override
  bool updateShouldNotify(_TimeColorScope oldWidget) =>
      provider != oldWidget.provider;
}
