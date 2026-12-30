import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import 'avatar_crop.dart' show renderRolePicture;
import 'portrait_crop.dart';
import 'role_photo.dart';
import 'role_catalog.dart';
import 'workspace_location.dart';
import 'video_formats.dart';

final portraitClipExtensions = [
  ...videoMimeByExtension.keys,
  'gif',
  'webp',
  'png',
];
final portraitClipMimes = [
  ...videoMimeByExtension.values,
  'image/gif',
  'image/webp',
  'image/png',
];
final _managedClip = RegExp(
  r'^portrait-\d+\.(' + portraitClipExtensions.join('|') + r')$',
);
final portraitResourceId = RegExp(
  r'^[a-f0-9]{32}\.(jpg|bmp|heic|' + portraitClipExtensions.join('|') + r')$',
);

bool isPortraitVideo(String path) => isVideoPath(path);

Future<void> discardPortraitClips(Iterable<String> paths) async {
  if (!paths.any((path) => File(path).isAbsolute)) return;
  Directory folder;
  try {
    folder = await getApplicationSupportDirectory();
  } catch (_) {
    return;
  }
  for (final path in paths) {
    final file = File(path);
    if (file.parent.path != folder.path ||
        !_managedClip.hasMatch(file.uri.pathSegments.last))
      continue;
    try {
      await file.delete();
    } on FileSystemException {}
  }
}

(String, PortraitCrop)? portraitPoster(ChatRole role) {
  final slot = role.clips['idle']?.isNotEmpty == true
      ? 'idle'
      : role.clips.entries.where((e) => e.value.isNotEmpty).firstOrNull?.key;
  if (slot == null) return null;
  final crop = role.clipCrops[slot] ?? fullPortrait;
  // Changing when playback stops has no effect on the first frame.
  return (
    role.clips[slot]!,
    (x: crop.x, y: crop.y, zoom: crop.zoom, startMs: crop.startMs, endMs: null),
  );
}

Future<RolePhoto?> portraitPhoto(
  (String, PortraitCrop) poster, {
  Future<Uint8List?>? preview,
}) async {
  final (path, crop) = poster;
  final bytes = await (preview ?? portraitThumbnail(path, crop.startMs));
  if (bytes == null) return null;
  final sprite = path.endsWith('.png');
  if (!sprite && crop.zoom == 1 && crop.x == 0 && crop.y == 0) {
    return RolePhoto.fromPortrait(bytes);
  }
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final width = image.width.toDouble(), height = image.height.toDouble();
        final zoom = sprite ? 4.0 : crop.zoom;
        final side = image.width < image.height ? width / zoom : height / zoom;
        final center = Offset(
          (width - side) * (sprite ? 0 : (crop.x + 1) / 2) + side / 2,
          (height - side) * (sprite ? 0 : (crop.y + 1) / 2) + side / 2,
        );
        return RolePhoto.fromPortrait(
          await renderRolePicture(image, center: center, zoom: zoom),
        );
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } catch (_) {
    return null;
  }
}

// Warm the same provider used by RoleAvatar in Flutter's decoded image
// cache too, so the first painted row already has pixels after a restart.
Future<void> warmPortrait(ImageProvider image) {
  final done = Completer<void>();
  final stream = image.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  void finish() {
    stream.removeListener(listener);
    done.complete();
  }

  listener = ImageStreamListener((image, _) {
    image.dispose();
    finish();
  }, onError: (_, _) => finish());
  stream.addListener(listener);
  return done.future;
}

Future<Uint8List?> portraitThumbnail(String path, int startMs) async {
  try {
    if (isPortraitVideo(path)) {
      final result = await workspaceChannel.invokeMapMethod<String, dynamic>(
        'resourceThumbnail',
        startMs == 0 ? path : {'path': path, 'startMs': startMs},
      );
      return result?['bytes'] as Uint8List?;
    }
    final sprite = path.endsWith('.png');
    final codec = await ui.instantiateImageCodec(
      await File(path).readAsBytes(),
      targetWidth: sprite ? 1024 : 256,
      allowUpscaling: false,
    );
    try {
      final frame = (await codec.getNextFrame()).image;
      try {
        final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
        return bytes?.buffer.asUint8List();
      } finally {
        frame.dispose();
      }
    } finally {
      codec.dispose();
    }
  } catch (_) {
    return null;
  }
}
