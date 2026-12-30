import 'app_language.dart';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;
import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_attachment.dart';
import 'chat_mist.dart' show WallpaperMist;
import 'controls.dart';
import 'image_preview.dart';

typedef LoadAttachmentImage = Future<Uint8List> Function(ChatAttachment);

void _viewAttachment(
  BuildContext context,
  List<ChatAttachment> files,
  ChatAttachment selected,
  LoadAttachmentImage? load,
) {
  // Reuse the message's existing byte future. Build the group only on tap,
  // not on composer edits or when a new reply fragment arrives.
  final items = <PreviewMedia>[];
  int? start;
  for (final file in files) {
    final video = file.video;
    if ((!file.image && !video) || (file.bytes == null && load == null))
      continue;
    if (identical(file, selected)) start = items.length;
    items.add(
      PreviewMedia.memory(
        file.name,
        () => file.bytes != null
            ? Future.value(file.bytes!)
            : video
            ? load!(file)
            : file.preview(load!),
        mime: file.mediaType,
        video: video,
      ),
    );
  }
  if (start != null)
    openMediaPreview(context, items, index: start, thumbnail: context);
}

class AttachmentStrip extends StatelessWidget {
  const AttachmentStrip({
    super.key,
    required this.files,
    this.loadImage,
    this.onRemove,
    this.size = 86,
  });

  final List<ChatAttachment> files;
  final LoadAttachmentImage? loadImage;
  final ValueChanged<ChatAttachment>? onRemove;
  final double size;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      spacing: 8,
      children: [
        for (final file in files)
          SizedBox.square(
            key: ObjectKey(file),
            dimension: size,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Builder(
                    builder: (context) => GestureDetector(
                      onTap: file.image || file.video
                          ? () =>
                                _viewAttachment(context, files, file, loadImage)
                          : null,
                      child: ColoredBox(
                        color: context.bubble,
                        child: file.image && !file.video
                            ? _AttachmentImage(file, loadImage)
                            : Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(
                                      Icons.insert_drive_file_outlined,
                                      size: 23,
                                    ),
                                    Text(
                                      file.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
                if (onRemove != null)
                  PositionedDirectional(
                    top: 0,
                    end: 0,
                    child: IconButton(
                      tooltip: uiLabel(context, '移除 {0}', [file.name]),
                      onPressed: () => onRemove!(file),
                      style: IconButton.styleFrom(
                        fixedSize: const Size.square(40),
                        minimumSize: Size.zero,
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: DecoratedBox(
                        decoration: BoxDecoration(
                          color: context.panel,
                          shape: BoxShape.circle,
                        ),
                        child: SizedBox.square(
                          dimension: 26,
                          child: Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: context.foreground,
                          ),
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
}

class _AttachmentImage extends StatefulWidget {
  const _AttachmentImage(
    this.file,
    this.load, {
    this.fit = BoxFit.cover,
    this.cacheWidth = 300,
  });

  final ChatAttachment file;
  final LoadAttachmentImage? load;
  final BoxFit fit;
  final int cacheWidth;

  @override
  State<_AttachmentImage> createState() => _AttachmentImageState();
}

class _AttachmentImageState extends State<_AttachmentImage> {
  late final _image = widget.file.bytes == null && widget.load != null
      ? widget.file.preview(widget.load!)
      : null;

  @override
  Widget build(BuildContext context) {
    Widget image(Uint8List bytes) => Image.memory(
      bytes,
      semanticLabel: widget.file.name,
      cacheWidth: widget.cacheWidth,
      fit: widget.fit,
      errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
    );
    if (widget.file.bytes case final bytes?) return image(bytes);
    return FutureBuilder(
      future: _image,
      builder: (_, snapshot) => snapshot.hasData
          ? image(snapshot.data!)
          : const Icon(Icons.image_outlined, size: 24),
    );
  }
}

class MessageAttachments extends StatelessWidget {
  const MessageAttachments({super.key, required this.files, this.loadImage});

  final List<ChatAttachment> files;
  final LoadAttachmentImage? loadImage;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => Wrap(
      alignment: WrapAlignment.end,
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (index, file) in files.indexed)
          if (file.video || file.image)
            Builder(
              key: ValueKey(index),
              builder: (context) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _viewAttachment(context, files, file, loadImage),
                child: file.video
                    ? _SentFile(file: file)
                    : _image(context, bounds, file, index),
              ),
            )
          else
            _SentFile(key: ValueKey(index), file: file),
      ],
    ),
  );

  Widget _image(
    BuildContext context,
    BoxConstraints bounds,
    ChatAttachment file,
    int index,
  ) {
    final ratio = (file.width ?? 0) > 0 && (file.height ?? 0) > 0
        ? file.width! / file.height!
        : 1.0;
    final width = math.min(math.min(208.0, bounds.maxWidth), 304 * ratio);
    return ClipRRect(
      key: ValueKey(index),
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: width,
        height: width / ratio,
        child: _AttachmentImage(
          file,
          loadImage,
          fit: BoxFit.contain,
          cacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
              .ceil()
              .clamp(1, 900),
        ),
      ),
    );
  }
}

class _SentFile extends StatelessWidget {
  const _SentFile({super.key, required this.file});
  final ChatAttachment file;

  static final _blur = ImageFilter.blur(sigmaX: 16, sigmaY: 16);
  static const _radius = BorderRadius.all(Radius.circular(14));

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    final wallpaper = WallpaperMist.of(context);
    final suffix = file.extensionLabel;
    final content = Container(
      padding: const EdgeInsets.fromLTRB(9, 8, 12, 8),
      decoration: BoxDecoration(
        color: dark
            ? (wallpaper ? const Color(0xe01e1e24) : const Color(0xff1e1e23))
            : (wallpaper ? const Color(0xe6ffffff) : Colors.white),
        borderRadius: _radius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 9,
        children: [
          ExcludeSemantics(child: _FilePaper(suffix)),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 175),
              child: Text(
                file.name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: dark
                      ? const Color(0xffececf0)
                      : const Color(0xff0d0d0d),
                ),
              ),
            ),
          ),
          ExcludeSemantics(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 60),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: dark ? const Color(0xff2c2d35) : const Color(0xfff4f5f8),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                suffix,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: dark
                      ? const Color(0xffa8a8b2)
                      : const Color(0xff646468),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * .82,
      ),
      child: wallpaper
          ? ClipRRect(
              borderRadius: _radius,
              child: BackdropFilter(filter: _blur, child: content),
            )
          : content,
    );
  }
}

class _FilePaper extends StatelessWidget {
  const _FilePaper(this.suffix);
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    final art = switch (suffix) {
      'JSON' ||
      'XML' ||
      'JS' ||
      'TS' ||
      'HTML' ||
      'CSS' ||
      'PY' ||
      'DART' ||
      'YAML' => _PaperArt.code,
      'ZIP' || '7Z' || 'RAR' || 'TAR' || 'GZ' => _PaperArt.archive,
      'MP3' || 'WAV' || 'M4A' || 'AAC' || 'FLAC' || 'OGG' => _PaperArt.audio,
      _ => _PaperArt.document,
    };
    return SizedBox(
      width: 24,
      height: 28,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SvgPicture.string(dark ? art.dark : art.light, width: 24, height: 28),
          Positioned(
            top: 16.5,
            width: 13,
            height: 6,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                suffix,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: 4.4,
                  height: 1,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .23,
                  color: dark ? const Color(0xff14151a) : Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _PaperArt {
  document('M10 15.4H18.5M10 19.2H20', 1.6),
  code(
    'M12.2 15.5L9.8 17.8L12.2 20.1M17.8 15.5L20.2 17.8L17.8 20.1M15.8 14.8L14.2 20.8',
    1.45,
  ),
  archive('M15 9V10.2M15 13.4V14.6M15 17.8V19', 2),
  audio('M10.5 18.2V15.8M13.5 20V14M16.5 19V15M19.5 18V16', 1.65);

  const _PaperArt(this.path, this.stroke);
  final String path;
  final double stroke;

  // Timeline rebuilds reuse the same four glyphs per theme. Filename text stays outside SVG.
  static final _light = {for (final art in values) art: art._svg(false)};
  static final _dark = {for (final art in values) art: art._svg(true)};
  String get light => _light[this]!;
  String get dark => _dark[this]!;

  String _svg(bool dark) =>
      '''
<svg viewBox="0 0 36 40" fill="none">
  <path d="M4 7C4 4.79 5.79 3 8 3H22.2L32 12.8V33C32 35.21 30.21 37 28 37H8C5.79 37 4 35.21 4 33V7Z" fill="#${dark ? '32343e' : 'f2f4f8'}" stroke="#${dark ? 'ffffff' : '0f121c'}" stroke-opacity="0.08" stroke-width="0.9"/>
  <path d="M22.2 3V9.6C22.2 11.37 23.63 12.8 25.4 12.8H32L22.2 3Z" fill="#${dark ? '474a58' : 'dde1eb'}"/>
  <path d="$path" stroke="#${dark ? 'ffffff' : '141824'}" stroke-opacity="${dark ? .22 : .18}" stroke-width="$stroke" stroke-linecap="round" stroke-linejoin="round"/>
  <rect x="7" y="23.5" width="22" height="9.5" rx="3.2" fill="#${dark ? 'e4e6ef' : '1b1d24'}"/>
</svg>''';
}
