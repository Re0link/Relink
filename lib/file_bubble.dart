import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'companion_chrome.dart';
import 'controls.dart';
import 'delivered_file.dart';
import 'design_widgets.dart';
import 'dsh_remote.dart';
import 'plugin_web_surface.dart';
import 'workspace_location.dart';

const _text = {
  'txt',
  'md',
  'markdown',
  'csv',
  'tsv',
  'json',
  'html',
  'htm',
  'js',
  'mjs',
  'ts',
  'css',
  'xml',
  'svg',
  'py',
  'log',
  'sql',
  'java',
  'kt',
  'dart',
  'yaml',
  'yml',
  'ini',
  'toml',
  'sh',
  'go',
  'rs',
  'srt',
  'ics',
  'tex',
  'c',
  'cpp',
};
const _images = {'jpg', 'jpeg', 'webp', 'png', 'gif', 'bmp'};
const _html = {'html', 'htm'};

final _pending = <String, Future<File>>{};
Future<File> _fetch(DeliveredFile item, DshRemote? remote) =>
    _pending.putIfAbsent(
      item.id,
      () => _load(item, remote).whenComplete(() {
        _pending.remove(item.id);
      }),
    );

Future<File> _load(DeliveredFile item, DshRemote? remote) async {
  final root = await getTemporaryDirectory();
  final target = File('${root.path}/deliveries/${item.id}');
  if (await target.exists() && await target.length() == item.size)
    return target;
  if (remote == null) throw const FileSystemException('尚未连接');
  await target.parent.create(recursive: true);
  final temp = File('${target.path}.part');
  try {
    await remote
        .deliveredBytes(item.id, size: item.size)
        .pipe(temp.openWrite());
    if (await temp.length() != item.size)
      throw const FormatException('文件未下载完整');
    return await temp.rename(target.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

Future<void> _download(
  BuildContext context,
  DeliveredFile item,
  DshRemote? remote,
) async {
  try {
    final file = await _fetch(item, remote);
    if (!context.mounted) return;
    final saved = await workspaceChannel.invokeMethod<bool>('exportResource', {
      'path': file.path,
      'name': item.name,
      'mime': switch (item.ext) {
        'pdf' => 'application/pdf',
        'zip' => 'application/zip',
        'txt' => 'text/plain',
        'md' || 'markdown' => 'text/markdown',
        'xlsx' =>
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'docx' =>
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'pptx' =>
          'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        _ => 'application/octet-stream',
      },
    });
    if (saved == true && context.mounted) designNotice(context, '已保存');
  } catch (_) {
    if (context.mounted) designNotice(context, '下载失败，请检查主机连接或重新生成');
  }
}

Future<Map> _native(DeliveredFile file, int page) async {
  final map = await workspaceChannel.invokeMapMethod<String, Object?>(
    'filePreview',
    {'id': file.id, 'ext': file.ext, 'page': page},
  );
  if (map == null) throw const FormatException('预览不可用');
  return map;
}

// 聊天滚动、输入和主题更新都可能重建卡片。只按不可变文件 ID 生成一次缩略图，限制驻留数量。
final _covers = <String, Future<Uint8List?>>{};
Future<Uint8List?> _thumbnail(DeliveredFile item, DshRemote? remote) {
  final existing = _covers[item.id];
  if (existing != null) return existing;
  if (_covers.length >= 10) _covers.remove(_covers.keys.first);
  final task = () async {
    final file = await _fetch(item, remote);
    if (item.ext == 'pdf')
      return (await _native(item, -1))['image'] as Uint8List?;
    return spacePreview(await file.readAsString());
  }().onError((Object _, StackTrace _) => null);
  _covers[item.id] = task;
  task.then((image) {
    if (image == null && _covers[item.id] == task) _covers.remove(item.id);
  });
  return task;
}

class FileBubble extends StatefulWidget {
  const FileBubble({super.key, required this.file, required this.remote});
  final DeliveredFile file;
  final DshRemote? remote;
  @override
  State<FileBubble> createState() => _FileBubbleState();
}

class _FileBubbleState extends State<FileBubble> {
  bool busy = false;
  late Future<Uint8List?>? cover = _cover();
  // Rebuilding the timeline must not parse the same excerpt or fetch the file.
  // See "Markdown preview reuses the excerpt" in file_bubble_test.dart.
  late Widget? preview = _preview();
  Widget? _preview() {
    final file = widget.file;
    if (file.preview == null) return null;
    return file.isMarkdown ? _MarkdownCover(file.preview!) : _OfficeCover(file);
  }

  Future<Uint8List?>? _cover() {
    final f = widget.file;
    return (f.ext == 'pdf' && f.size <= 8 * 1024 * 1024 ||
            _html.contains(f.ext) && f.size <= 1024 * 1024)
        ? _thumbnail(f, widget.remote)
        : null;
  }

  @override
  void didUpdateWidget(FileBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.file.preview != oldWidget.file.preview ||
        widget.file.ext != oldWidget.file.ext) {
      preview = _preview();
    }
    if (widget.file.id != oldWidget.file.id ||
        widget.remote != oldWidget.remote)
      cover = _cover();
  }

  Future<void> download() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await _download(context, widget.file, widget.remote);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void open() => _open(context, widget.file, widget.remote);

  Future<void> menu(BuildContext anchor) async {
    final action = await companionMenu(anchor, const [
      ('open', 'search', '查看内容'),
      ('download', 'download', '下载'),
    ]);
    if (!mounted) return;
    if (action == 'download') await download();
    if (action == 'open') open();
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final ink = DefaultTextStyle.of(context).style.color ?? context.foreground;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cover != null || preview != null)
            GestureDetector(
              onTap: open,
              behavior: HitTestBehavior.opaque,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: AspectRatio(
                  aspectRatio: 1.72,
                  child: cover != null
                      ? FutureBuilder<Uint8List?>(
                          future: cover,
                          builder: (_, result) {
                            final bytes = result.data;
                            if (bytes != null)
                              return Image.memory(
                                bytes,
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                              );
                            return ColoredBox(
                              color: ink.withValues(alpha: .05),
                              child: Center(child: _Badge(file, large: true)),
                            );
                          },
                        )
                      : preview,
                ),
              ),
            ),
          _Tile(
            file,
            ink: ink,
            onTap: open,
            trailing: Builder(
              builder: (anchor) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => menu(anchor),
                child: Semantics(
                  button: true,
                  label: '更多',
                  child: SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : RpIcon(
                              'more_h_wide',
                              size: 21,
                              color: ink.withValues(alpha: .65),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (file.items.isNotEmpty) ...[
            Divider(height: 1, color: ink.withValues(alpha: .09)),
            GestureDetector(
              onTap: download,
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                height: 42,
                width: double.infinity,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 7,
                  children: [
                    RpIcon('download', size: 17, color: accent),
                    Text(
                      '打包下载',
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MarkdownCover extends StatelessWidget {
  const _MarkdownCover(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final paper = Theme.of(context).colorScheme.surface;
    return IgnorePointer(
      child: ColoredBox(
        color: paper,
        child: Stack(
          children: [
            Positioned(
              left: 16,
              right: 16,
              top: 14,
              child: _MarkdownDocument(text, compact: true),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 24,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [paper.withValues(alpha: 0), paper],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MarkdownDocument extends StatelessWidget {
  const _MarkdownDocument(this.text, {this.compact = false});
  final String text;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    final body = TextStyle(
      fontSize: compact ? 13 : 16,
      height: 1.55,
      color: ink,
    );
    final heading = body.copyWith(fontWeight: FontWeight.bold, height: 1.3);
    return MarkdownBody(
      data: text,
      selectable: !compact,
      imageBuilder: (_, _, alt) => Text(alt ?? '', style: body),
      styleSheet: MarkdownStyleSheet(
        p: body,
        h1: heading.copyWith(fontSize: compact ? 18 : 23),
        h2: heading.copyWith(fontSize: compact ? 16 : 20),
        h3: heading.copyWith(fontSize: compact ? 14 : 18),
        blockSpacing: compact ? 6 : 12,
        listIndent: compact ? 18 : 24,
      ),
    );
  }
}

class _OfficeCover extends StatelessWidget {
  const _OfficeCover(this.file);
  final DeliveredFile file;
  @override
  Widget build(BuildContext context) {
    final slides = file.ext == 'pptx';
    final table = file.ext == 'xlsx';
    final lines = file.preview!
        .split('\n')
        .takeWhile((line) => !slides || line.trim() != '---')
        .take(4)
        .toList();
    final ink = slides ? Colors.white : const Color(0xff1e3858);
    return ColoredBox(
      color: slides ? const Color(0xff163862) : Colors.white,
      child: LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: 320,
            height: 186,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    table
                        ? 'SHEET 1'
                        : slides
                        ? '01   /   PRESENTATION'
                        : 'WORD',
                    style: TextStyle(
                      color: table
                          ? const Color(0xff118354)
                          : slides
                          ? const Color(0xff91ceff)
                          : accent,
                      fontSize: 10,
                      letterSpacing: 1.4,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final (index, line) in lines.indexed)
                    Container(
                      height: 34,
                      alignment: Alignment.centerLeft,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: ink.withValues(alpha: .10)),
                        ),
                      ),
                      child: table
                          ? Row(
                              children: [
                                for (final value in line.split('\t').take(4))
                                  Expanded(
                                    child: Text(
                                      value,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: ink,
                                        fontWeight: index == 0
                                            ? FontWeight.bold
                                            : FontWeight.w400,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                              ],
                            )
                          : Text(
                              line.replaceFirst(RegExp(r'^#+ '), ''),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ink,
                                fontWeight: index == 0
                                    ? FontWeight.bold
                                    : FontWeight.w400,
                                fontSize: index == 0 ? 18 : 13,
                              ),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.file, {this.large = false});
  final DeliveredFile file;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final color = Color(switch (file.ext) {
      'pdf' => 0xffed354d,
      'zip' || 'rar' || '7z' => 0xffeb911b,
      'pptx' || 'ppt' => 0xffe76234,
      'xlsx' || 'xls' || 'csv' || 'tsv' => 0xff22a370,
      'html' || 'htm' => 0xff6958dc,
      _ => 0xff297cf3,
    });
    final tag = file.name.contains('.') && file.ext.length <= 5
        ? file.ext.toUpperCase()
        : 'FILE';
    return SizedBox(
      width: large ? 48 : 33,
      height: large ? 60 : 41,
      child: FittedBox(
        child: SizedBox(
          width: 36,
          height: 44,
          child: CustomPaint(
            painter: _Paper(color),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 23, 4, 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  tag,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Paper extends CustomPainter {
  const _Paper(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final shape = Path()
      ..moveTo(5, 0)
      ..lineTo(23, 0)
      ..lineTo(36, 13)
      ..lineTo(36, 39)
      ..quadraticBezierTo(36, 44, 31, 44)
      ..lineTo(5, 44)
      ..quadraticBezierTo(0, 44, 0, 39)
      ..lineTo(0, 5)
      ..quadraticBezierTo(0, 0, 5, 0)
      ..close();
    canvas.drawPath(
      shape,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(color, Colors.white, .32)!, color],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      Path()
        ..moveTo(23, 0)
        ..lineTo(23, 9)
        ..quadraticBezierTo(23, 13, 27, 13)
        ..lineTo(36, 13)
        ..close(),
      Paint()..color = const Color(0x88ffffff),
    );
  }

  @override
  bool shouldRepaint(_Paper old) => color != old.color;
}

class _Tile extends StatelessWidget {
  const _Tile(
    this.file, {
    required this.ink,
    required this.onTap,
    required this.trailing,
  });
  final DeliveredFile file;
  final Color ink;
  final VoidCallback onTap;
  final Widget trailing;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(11, 8, 0, 8),
            child: Row(
              spacing: 12,
              children: [
                _Badge(file),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.name,
                        style: TextStyle(
                          fontSize: 15,
                          color: ink,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                      ),
                      Text(
                        file.description,
                        style: TextStyle(
                          fontSize: 13,
                          color: ink.withValues(alpha: .66),
                          height: 1.45,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      trailing,
    ],
  );
}

void _open(BuildContext context, DeliveredFile item, DshRemote? remote) {
  designSheet<void>(context, (_) => _Reader(item, remote), horizontalInset: 16);
}

class _OfficePages extends StatelessWidget {
  _OfficePages(String text, this.ext)
    : lines = ext == 'pptx'
          ? text.split(RegExp(r'^---[ \t]*$', multiLine: true))
          : text.split('\n');
  final List<String> lines;
  final String ext;
  late final rows = [for (final line in lines) line.split('\t')];
  late final columns = rows.fold<int>(
    1,
    (max, row) => row.length > max ? row.length : max,
  );

  @override
  Widget build(BuildContext context) {
    if (ext == 'xlsx') {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: columns * 120.0,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: rows.length,
            itemBuilder: (_, index) => Row(
              children: [
                for (int col = 0; col < columns; col++)
                  Container(
                    width: 120,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: index == 0 ? accent.withValues(alpha: .10) : null,
                      border: Border(
                        bottom: BorderSide(
                          color: context.foreground.withValues(alpha: .10),
                        ),
                      ),
                    ),
                    child: Text(
                      col < rows[index].length ? rows[index][col] : '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: index == 0
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      itemCount: lines.length,
      itemBuilder: (_, i) {
        final line = lines[i];
        if (ext == 'pptx') {
          final page = line.trim().split('\n');
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(20),
            constraints: const BoxConstraints(minHeight: 170),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              color: Color(i == 0 ? 0xff163862 : 0xfff1f5fb),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1} / ${lines.length}',
                  style: TextStyle(
                    color: i == 0 ? const Color(0xff91ceff) : accent,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  page.first.replaceFirst(RegExp(r'^#+ '), ''),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                    color: i == 0 ? Colors.white : const Color(0xff183252),
                  ),
                ),
                if (page.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      page.skip(1).join('\n'),
                      style: TextStyle(
                        height: 1.6,
                        color: i == 0
                            ? const Color(0xffd4e6ff)
                            : const Color(0xff314761),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }
        final heading = RegExp(r'^#{1,3} ').firstMatch(line);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
          child: SelectableText(
            line.substring(heading?.end ?? 0),
            style: TextStyle(
              fontSize: heading == null ? 16 : 20,
              height: 1.6,
              color: context.foreground,
              fontWeight: heading == null ? FontWeight.normal : FontWeight.bold,
            ),
          ),
        );
      },
    );
  }
}

class _Reader extends StatefulWidget {
  const _Reader(this.item, this.remote);
  final DeliveredFile item;
  final DshRemote? remote;
  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  int page = 0;
  bool failedWeb = false;
  bool saving = false;
  late Future<Object?> content = _read();
  Future<Object?> _read() async {
    final f = widget.item;
    if (f.items.isNotEmpty) return f.items;
    if (f.source != null && widget.remote != null) {
      final source = await widget.remote!
          .deliveredBytes(f.source!)
          .transform(utf8.decoder)
          .join();
      return _OfficePages(source, f.ext);
    }
    if (!_images.contains(f.ext) &&
        !{'pdf', 'zip'}.contains(f.ext) &&
        (!_text.contains(f.ext) || f.size > 2 * 1024 * 1024))
      return null;
    final file = await _fetch(f, widget.remote);
    if (f.ext == 'pdf' || f.ext == 'zip') return _native(f, page);
    if (_images.contains(f.ext)) return file;
    final text = await file.readAsString();
    // MarkdownBody builds every block up front. Keep large documents readable as text.
    if (f.isMarkdown && text.trim().isNotEmpty && text.length <= 65536) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: _MarkdownDocument(text),
      );
    }
    return text;
  }

  void change(int value) => setState(() {
    page = value;
    content = _read();
  });
  Future<void> download() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await _download(context, widget.item, widget.remote);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget render(Object? data) {
    if (data is Widget) return data;
    if (data is List<DeliveredFile>)
      return ListView.builder(
        shrinkWrap: true,
        itemCount: data.length,
        itemBuilder: (_, index) {
          final item = data[index];
          return _Tile(
            item,
            ink: context.foreground,
            onTap: () => _open(context, item, widget.remote),
            trailing: IconButton(
              tooltip: '下载',
              onPressed: () => _download(context, item, widget.remote),
              icon: const RpIcon('download', size: 20),
            ),
          );
        },
      );
    if (data is File)
      return InteractiveViewer(
        child: Image.file(
          data,
          cacheWidth: 1080,
          errorBuilder: (_, _, _) => const Text('图片预览失败'),
        ),
      );
    if (data is String) {
      if (_html.contains(widget.item.ext) && !failedWeb) {
        return PluginWebSurface(
          document: Future.value(data),
          sdkAsset: 'assets/spaces/sdk.js',
          isolatedOrigin: true,
          onRequest: (_, _) async => null,
          onFailure: () {
            if (mounted) setState(() => failedWeb = true);
          },
        );
      }
      return SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: SelectableText(
          data.isEmpty ? '空文件' : data,
          style: TextStyle(
            color: context.foreground,
            fontSize: 16,
            height: 1.6,
          ),
        ),
      );
    }
    if (data is Map) {
      final count = data['count'] as int;
      if (data['entries'] case final List names) {
        return ListView(
          shrinkWrap: true,
          children: [
            Text('共 $count 项'),
            for (final name in names)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(name as String),
              ),
            if (names.length < count) const Text('只显示前 200 项'),
          ],
        );
      }
      return Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              key: ValueKey(page),
              child: Image.memory(
                data['image'] as Uint8List,
                fit: BoxFit.contain,
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: page > 0 ? () => change(page - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${page + 1} / $count'),
              IconButton(
                onPressed: page + 1 < count ? () => change(page + 1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ],
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 14,
        children: [_Badge(widget.item, large: true), const Text('请下载后打开原文件')],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .78,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.item.name,
                style: TextStyle(
                  color: context.foreground,
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              tooltip: '关闭',
              onPressed: () => Navigator.pop(context),
              icon: const RpIcon('close', size: 20),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Flexible(
          child: FutureBuilder<Object?>(
            future: content,
            builder: (_, state) {
              if (state.connectionState != ConnectionState.done)
                return const Padding(
                  padding: EdgeInsets.all(36),
                  child: CircularProgressIndicator(),
                );
              if (state.hasError)
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('预览失败，请检查主机连接或下载原文件'),
                );
              return render(state.data);
            },
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
            ),
            onPressed: saving ? null : download,
            child: Text(
              saving
                  ? '下载中…'
                  : widget.item.items.isEmpty
                  ? '下载'
                  : '打包下载',
            ),
          ),
        ),
      ],
    ),
  );
}
