import 'app_language.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'chat_state.dart';
import 'companion_chrome.dart';
import 'companion_document.dart';
import 'image_preview.dart';
import 'controls.dart';
import 'workspace_location.dart';
import 'design_widgets.dart' show designNotice;
import 'role_catalog.dart';
import 'resource_store.dart';
import 'role_memory.dart';
import 'dsh_remote.dart';

Future<void> openSystemFiles(BuildContext context) async {
  try {
    final root = await WorkspaceLocation.systemDirectory();
    if (!context.mounted) return;
    final view = _View();
    await Navigator.push(
      context,
      pageRoute<void>(context, (_) => _Folder(view, root, '系统文件')),
    );
  } on Exception {
    if (context.mounted) designNotice(context, '无法打开系统文件');
  }
}

Future<void> openMemoryFiles(
  BuildContext context,
  ChatState chat,
  ChatRole role, {
  String? archive,
}) async {
  final _MemoryView view;
  try {
    view = _MemoryView(chat, role);
  } on DshRemoteError catch (error) {
    designNotice(context, error.message);
    return;
  }
  if (archive != null && archive.isNotEmpty) {
    await openMemoryDay(context, chat, view.remote, view.roleId, archive);
    return;
  }
  final days = archive != null;
  await Navigator.push(
    context,
    pageRoute<void>(
      context,
      (_) =>
          _Folder(view, null, days ? '日常点滴' : '记忆', archive: days ? '' : null),
    ),
  );
}

class _View {
  bool grid = false;
  String sort = 'name';
  final opened = <String, DateTime>{};
}

class _MemoryView extends _View {
  _MemoryView(this.chat, this.role)
    : roleId = chat.roleIdFor(role.name),
      remote = chat.dshConnection;
  final String roleId;
  final DshRemote? remote;
  bool get canOrganize {
    final room = chat.current;
    return room?.role == role.name &&
        room?.dshSession != null &&
        room?.dshOrigin == chat.dshOrigin &&
        remote != null &&
        remote == chat.dshConnection;
  }

  Future<Map<String, Object?>> read(String path) {
    if (remote == null || chat.dshConnection != remote) {
      throw const DshRemoteError('memory', '连接对话后可查看日常点滴');
    }
    return remote!.memoryArchive(roleId, path);
  }

  final ChatState chat;
  final ChatRole role;
}

typedef _Item = ({
  String name,
  FileSystemEntity? file,
  DateTime modified,
  String info,
  String? archive,
});

extension on _Item {
  bool get folder =>
      file is Directory || (archive != null && !archive!.endsWith('.md'));
  String get key => archive ?? file?.path ?? name;
}

class _Folder extends StatefulWidget {
  const _Folder(this.view, this.dir, this.title, {this.archive});
  final _View view;
  final Directory? dir;
  final String title;
  final String? archive;
  @override
  State<_Folder> createState() => _FolderState();
}

class _FolderState extends State<_Folder> {
  _View get view => widget.view;
  List<_Item>? items;
  String? error;
  bool opening = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final dir = widget.dir;
    final rows = <_Item>[];
    try {
      if (widget.archive case final path?) {
        final response = await (view as _MemoryView).read(path);
        for (final part in (response['names'] as List).cast<String>()) {
          final next = path.isEmpty ? part : '$path/$part';
          final segments = next.split('/');
          final date = DateTime(
            int.parse(segments.first),
            segments.length >= 2 ? int.parse(segments[1]) : 1,
            segments.length == 3 ? int.parse(part.substring(0, 2)) : 1,
          );
          final (title, info) = switch (segments.length) {
            1 => ('$part 年', '按月查看'),
            2 => ('${date.month} 月', '${date.year} 年'),
            _ => (
              '${date.day}日.md',
              'MD · ${date.year}/${date.month}/${date.day}',
            ),
          };
          rows.add((
            name: title,
            file: null,
            archive: next,
            modified: date,
            info: info,
          ));
        }
      } else if (dir == null) {
        rows.add((
          name: '日常点滴',
          file: null,
          archive: '',
          modified: DateTime(0),
          info: '按聊天日期归档',
        ));
        rows.add((
          name: 'MEMORY.md',
          file: null,
          archive: null,
          modified: DateTime(0),
          info: '关于我 · 关于你',
        ));
      } else {
        // Read just the current directory. Switching view or scrolling must
        // never enumerate the tree or read document contents.
        await for (final item in dir.list(followLinks: false)) {
          if (!mounted) return;
          final name = item.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
          if (name == '.relink-keys') continue;
          if (item is Link) {
            rows.add((
              name: name,
              file: item,
              archive: null,
              modified: DateTime(0),
              info: '符号链接',
            ));
            continue;
          }
          final stat = await item.stat();
          if (stat.type != FileSystemEntityType.directory &&
              stat.type != FileSystemEntityType.file)
            continue;
          final ext = name.contains('.')
              ? name.split('.').last.toUpperCase()
              : '文本';
          final size = stat.size < 1024
              ? '${stat.size} B'
              : '${(stat.size / 1024).toStringAsFixed(1)} KB';
          final date = stat.modified;
          rows.add((
            name: name,
            file: item,
            archive: null,
            modified: date,
            info: item is Directory
                ? '${date.year}/${date.month}/${date.day}'
                : '$ext · $size',
          ));
        }
      }
      if (mounted)
        setState(() {
          items = rows;
          order();
        });
    } on Exception catch (e) {
      if (mounted)
        setState(() => error = e is DshRemoteError ? e.message : '无法打开文件夹');
    }
  }

  void order() {
    int opened(_Item entry) =>
        view.opened[entry.key]?.millisecondsSinceEpoch ?? 0;
    items?.sort((a, b) {
      if (a.folder != b.folder) return a.folder ? -1 : 1;
      final by = switch (view.sort) {
        'modified' => b.modified.compareTo(a.modified),
        'opened' => opened(b).compareTo(opened(a)),
        _ => 0,
      };
      return by != 0
          ? by
          : widget.archive != null
          ? b.modified.compareTo(a.modified)
          : a.name.compareTo(b.name);
    });
  }

  Future<void> menu(BuildContext anchor) async {
    final memory = widget.archive == null && view is _MemoryView
        ? view as _MemoryView
        : null;
    final canOrganize = memory?.canOrganize ?? false;
    final settings = memory?.chat.dshConnection != null;
    final action = await companionMenu<String>(
      anchor,
      [
        ('grid', 'fileGrid', '以网格显示'),
        ('list', 'list', '显示为列表'),
        if (widget.dir != null) ('modified', 'pencil', '按最近修改排序'),
        ('opened', 'fileClock', '按上次打开时间排序'),
        ('name', 'textFormat', '按名称排序'),
        if (canOrganize) ('organize', 'memoryBook', '整理记忆'),
        if (settings) ('settings', 'settings', '记忆设置'),
      ],
      separateBefore: {
        if (widget.dir != null) 'modified' else 'opened',
        if (canOrganize) 'organize' else if (settings) 'settings',
      },
      checked: {view.grid ? 'grid' : 'list', view.sort},
    );
    if (action == null || !mounted) return;
    if (action == 'organize' && memory != null) {
      if (memory.canOrganize) {
        await organizeConversationMemory(
          context,
          memory.chat,
          onOpen: (path) {
            if (!mounted) return;
            if (path == null) {
              open(items!.firstWhere((item) => item.name == 'MEMORY.md'));
            } else {
              openMemoryFiles(context, memory.chat, memory.role, archive: path);
            }
          },
        );
      }
      return;
    }
    if (action == 'settings' && memory != null) {
      await openMemorySettings(context, memory.chat, memory.role.name);
      return;
    }
    if (action == 'grid' || action == 'list') {
      final grid = action == 'grid';
      if (view.grid != grid) setState(() => view.grid = grid);
    } else if (view.sort != action) {
      setState(() {
        view.sort = action;
        order();
      });
    }
  }

  Future<void> push(Directory? dir, String name, {String? archive}) async {
    final sort = view.sort;
    final grid = view.grid;
    await Navigator.push(
      context,
      pageRoute<void>(
        context,
        (_) => _Folder(view, dir, name, archive: archive),
      ),
    );
    if (!mounted) return;
    if (sort != view.sort || view.sort == 'opened') {
      setState(order);
    } else if (view.grid != grid) {
      setState(() {});
    }
  }

  Future<void> open(_Item entry) async {
    if (opening) return;
    opening = true;
    final file = entry.file;
    final name = entry.name;
    try {
      if (file is Link) return designNotice(context, '不支持打开符号链接');
      if (file != null && await FileSystemEntity.isLink(file.path))
        throw const FileSystemException();
      if (!mounted) return;
      view.opened[entry.key] = DateTime.now();
      if (entry.archive case final path?) {
        if (entry.folder) {
          await push(null, name, archive: path);
          return;
        }
        final memory = view as _MemoryView;
        await openMemoryDay(
          context,
          memory.chat,
          memory.remote,
          memory.roleId,
          path,
        );
      } else if (file is Directory) {
        await push(file, name);
        return;
      } else if (file == null) {
        final memory = view as _MemoryView;
        await openCompanionDocument(
          context,
          memory.chat,
          memory.chat.role(memory.role.name),
          kind: CompanionDocument.memory,
        );
      } else if (file is File) {
        final type = ResourceType.of(file.path);
        if (type == ResourceType.image || type == ResourceType.video) {
          await openMediaPreview(context, [
            PreviewMedia.file(
              file,
              name: name,
              video: type == ResourceType.video,
            ),
          ]);
        } else {
          const limit = 1024 * 1024;
          final bytes = await file
              .openRead(0, limit + 1)
              .fold(BytesBuilder(copy: false), (b, part) => b..add(part));
          if (!mounted) return;
          if (bytes.length > limit)
            return designNotice(context, '文件超过 1 MB，暂不支持预览');
          final text = utf8.decode(bytes.takeBytes());
          if (text.contains('\x00')) throw const FormatException();
          await openDocumentPreview(context, name, text);
        }
      }
      if (mounted && view.sort == 'opened') setState(order);
    } on DshRemoteError catch (e) {
      if (mounted) designNotice(context, e.message);
    } on FormatException {
      if (mounted) designNotice(context, '暂不支持此文件格式');
    } on FileSystemException {
      if (mounted) designNotice(context, '无法读取此文件');
    } finally {
      opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final data = items;
    Widget cell(BuildContext _, int index) {
      final row = data![index];
      final folder = row.folder;
      Widget icon() => companionIcon(
        folder ? 'folder' : 'fileDoc',
        view.grid ? 34 : 25,
        c.dark ? c.fg : const Color(0xff494d53),
      );
      final file = row.file;
      final art =
          file is File && ResourceType.of(file.path) == ResourceType.image
          ? SizedBox.square(
              dimension: view.grid ? 54 : 34,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image(
                  image: ResizeImage(
                    FileImage(file),
                    width: view.grid ? 162 : 102,
                    height: view.grid ? 162 : 102,
                    policy: ResizeImagePolicy.fit,
                  ),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Center(child: icon()),
                ),
              ),
            )
          : icon();
      final title = Text(
        row.name,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: TextStyle(
          color: c.fg,
          fontSize: view.grid ? 14 : 16,
          fontWeight: FontWeight.w600,
        ),
      );
      final sub = Text(
        row.info,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: TextStyle(color: c.muted, fontSize: 13),
      );
      return CompanionPress(
        key: ValueKey(row.key),
        tap: () => open(row),
        scale: .98,
        radius: 16,
        fill: view.grid ? c.surface : null,
        child: view.grid
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [art, const SizedBox(height: 10), title, sub],
              )
            : Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 12,
                ),
                child: Row(
                  spacing: 14,
                  children: [
                    SizedBox.square(dimension: 34, child: Center(child: art)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [title, sub],
                      ),
                    ),
                    if (folder) companionIcon('chevR', 16, c.subtle),
                  ],
                ),
              ),
      );
    }

    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 5, 16, 0),
              child: Row(
                children: [
                  companionButton(
                    context,
                    'back',
                    '返回',
                    () => Navigator.maybePop(context),
                  ),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.fg,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Builder(
                    builder: (anchor) => companionButton(
                      context,
                      'ellipsis',
                      '显示与排序',
                      () => menu(anchor),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: error != null
                  ? Center(child: Text(uiLabel(context, error!)))
                  : data == null
                  ? const Center(child: CircularProgressIndicator())
                  : data.isEmpty
                  ? Center(
                      child: Text(
                        widget.archive != null ? '还没有归档的日常点滴' : '空文件夹',
                        style: TextStyle(color: c.muted),
                      ),
                    )
                  : view.grid
                  ? GridView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 165,
                            mainAxisExtent: 126,
                            crossAxisSpacing: 12,
                          ),
                      itemCount: data.length,
                      itemBuilder: cell,
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      itemCount: data.length,
                      itemBuilder: cell,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
