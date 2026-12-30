import 'dart:typed_data';
import 'video_formats.dart';

class ChatAttachment {
  factory ChatAttachment.picked(
    String name,
    Uint8List bytes, {
    String? mediaType,
    int? width,
    int? height,
  }) {
    // Some pickers label JPEG captures as PNG. Inspect at most 12 bytes
    // once on selection, never during thumbnail rebuilds, retries or uploads.
    if (mediaType != null && mediaType.startsWith('image/')) {
      final format = switch (bytes) {
        [0xff, 0xd8, 0xff, ...] => ('image/jpeg', 'jpg'),
        [137, 80, 78, 71, 13, 10, 26, 10, ...] => ('image/png', 'png'),
        [71, 73, 70, 56, 55 || 57, 97, ...] => ('image/gif', 'gif'),
        [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => (
          'image/webp',
          'webp',
        ),
        _ => null,
      };
      if (format != null && format.$1 != mediaType) {
        mediaType = format.$1;
        final dot = name.lastIndexOf('.');
        final base = dot > 0 ? name.substring(0, dot) : name;
        name = '$base.${format.$2}';
      }
    }
    return ChatAttachment._(name, bytes, mediaType, width, height);
  }

  ChatAttachment._(
    this.name,
    this.bytes,
    this.mediaType,
    this.width,
    this.height,
  ) : reference = null;

  ChatAttachment.saved(Map<String, Object?> ref)
    : reference = ref,
      name = ref['name'] as String? ?? '图片',
      mediaType = ref['mediaType'] as String?,
      width = ref['width'] as int?,
      height = ref['height'] as int?,
      bytes = null;

  final String name;
  final Uint8List? bytes;
  final String? mediaType;
  final int? width, height;
  final Map<String, Object?>? reference;
  late final bool image = mediaType?.startsWith('image/') == true;

  late final bool video =
      mediaType?.startsWith('video/') == true || (!image && isVideoPath(name));

  late final String extensionLabel = _extensionLabel(name);

  static String _extensionLabel(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return 'FILE';
    final suffix = name.substring(dot + 1).trim();
    return suffix.isEmpty || suffix.contains(' ')
        ? 'FILE'
        : suffix.toUpperCase();
  }

  Future<Uint8List>? _preview;

  Future<Uint8List> preview(Future<Uint8List> Function(ChatAttachment) load) =>
      _preview ??= load(this).onError<Object>((error, stack) {
        _preview = null;
        Error.throwWithStackTrace(error, stack);
      });
}
