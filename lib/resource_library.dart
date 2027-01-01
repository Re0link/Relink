import 'app_language.dart';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'chat_state.dart';
import 'companion_chrome.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'folder_action.dart';
import 'resource_store.dart';
import 'image_preview.dart';
import 'space_icon.dart';
import 'space_library.dart';
import 'spaces.dart';
import 'workspace_files.dart';
import 'workspace_location.dart';

class ResourceLibraryPage extends StatefulWidget {
  const ResourceLibraryPage({
    super.key,
    required this.chat,
    required this.onDrawer,
    required this.bottom,
    this.store,
  });
  final ChatState chat;
  final VoidCallback onDrawer;
  final double bottom;
  final ResourceStore? store;
  @override
  State<ResourceLibraryPage> createState() => _ResourceLibraryPageState();
}

class _ResourceLibraryPageState extends State<ResourceLibraryPage> {
  late final store = widget.store ?? ResourceStore(widget.chat.spaces);
  final more = GlobalKey();
  final results = ResourceResults();
  String query = '';
  bool busy = false, loading = true, failed = false;
  bool get list => widget.chat.resourceList;
  int get columns => widget.chat.resourceColumns;

  void _view(bool asList, int count) {
    if (list == asList && columns == count) return;
    setState(() => widget.chat.setResourceView(asList, count));
  }

  ResourceType? type;
  var order = ResourceSort.recent;
  List<ResourceItem> items = [];
  final matches = ValueNotifier<List<ResourceItem>>(const []);
  final tiles = <(ResourceItem, bool), Widget>{};
  final thumbs = <String, Future<Map<String, dynamic>?>>{};
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    matches.dispose();

    super.dispose();
  }

  void _filter() => matches.value = results.filter(type, query);
  Future<void> _refresh([Future<void> Function()? action]) async {
    if (busy) return;
    busy = true;
    try {
      if (action != null) await action();
      final next = await store.scan();
      if (!mounted) return;
      results.reset(next, order);
      setState(() {
        items = next;
        tiles.clear();
        _filter();
        failed = false;
      });
    } catch (e) {
      if (mounted) {
        if (action == null) {
          setState(() => failed = true);
        } else {
          designNotice(context, e is FormatException ? e.message : '操作未完成，请重试');
        }
      }
    } finally {
      busy = false;
      if (mounted && loading) setState(() => loading = false);
    }
  }

  Future<void> _upload() async {
    try {
      final files = await openFiles();
      if (files.isNotEmpty && mounted)
        await _refresh(() async {
          for (final file in files) {
            await store.upload(file);
          }
        });
    } catch (_) {
      if (mounted) designNotice(context, '无法选择文件');
    }
  }

  Future<void> _more() async {
    final action = await companionMenu(more.currentContext!, [
      ('upload', 'share', '上传资源'),
      ('system', 'folder', '系统文件'),
    ]);
    if (!mounted) return;
    if (action == 'upload') {
      await _upload();
    } else if (action == 'system') {
      await openSystemFiles(context);
    }
  }

  // Metadata edits keep the original file stat and decoded preview. The
  // edit never lists unrelated directories, even when a pin changes order.
  void _edited(
    ResourceItem old, {
    String? name,
    bool? pin,
    bool deleted = false,
  }) {
    if (!mounted) return;
    final space = old.space == null ? null : widget.chat.spaces.tab(old.id);
    final next = [
      for (final item in items)
        if (item.id != old.id)
          item
        else if (!deleted)
          ResourceItem(
            old.id,
            old.file,
            name ?? old.name,
            old.stat,
            pin ?? old.pinned,
            space: space,
          ),
    ];
    results.reset(next, order);
    setState(() {
      items = next;
      _filter();
    });
  }

  Future<void> _menu(BuildContext anchor, ResourceItem item) async {
    final spaces = widget.chat.spaces;
    final tab = item.space == null ? null : spaces.tab(item.id);
    final inBar = spaces.isInSidebar(item.id);
    if (busy) return;
    final action = await companionMenu(
      anchor,
      [
        ('rename', 'pencil', '重命名'),
        if (tab != null) ...[
          ('icon', 'sticker', '更改图标'),
          ('move', 'chatDrawer', inBar ? '移出侧边栏' : '移至侧边栏'),
        ],
        ('share', 'share', '分享'),
        ('download', 'download', '下载'),
        ('pin', 'pin', item.pinned ? '取消固定' : '固定'),
        ('delete', 'trash', '删除'),
      ],
      separateBefore: {'delete'},
    );
    if (!mounted || action == null || busy) return;
    busy = true;
    try {
      switch (action) {
        case 'icon':
          await SpaceMenu(tab: tab!, library: spaces).manage(context, 'icon');
        case 'move':
          await spaces.setSidebar(item.id, !inBar);
        case 'share':
          await SharePlus.instance.share(
            ShareParams(
              files: [XFile(item.file.path)],
              fileNameOverrides: [item.exportName],
            ),
          );
        case 'download':
          final ok = await workspaceChannel
              .invokeMethod<bool>('exportResource', {
                'path': item.file.path,
                'name': item.exportName,
                'mime': 'application/octet-stream',
              });
          if (ok == true && mounted) designNotice(context, '已保存');
        case 'pin':
          await store.update(item, pin: !item.pinned);
          _edited(item, pin: !item.pinned);
        case 'rename':
        case 'delete':
          final delete = action == 'delete';
          final name = await confirmResourceEdit(
            context,
            item.name,
            space: tab != null,
            delete: delete,
          );
          if (!mounted || name == null) return;
          if (!delete &&
              (name.isEmpty ||
                  RegExp(r'[/\\\x00-\x1f]').hasMatch(name) ||
                  name == '.' ||
                  name == '..')) {
            designNotice(context, '请填写有效名称');
            return;
          }
          if (delete) {
            await store.remove(item);
          } else if (tab != null) {
            await spaces.rename(item.id, name);
          } else {
            await store.update(item, name: name);
          }
          _edited(item, name: name, deleted: delete);
      }
    } catch (_) {
      if (mounted) designNotice(context, '操作未完成，请重试');
    } finally {
      busy = false;
    }
  }

  Future<void> _open(ResourceItem r, BuildContext tile) async {
    if (r.type == ResourceType.image || r.type == ResourceType.video) {
      final group = matches.value
          .where(
            (e) => e.type == ResourceType.image || e.type == ResourceType.video,
          )
          .toList();
      final index = group.indexOf(r);
      if (index < 0) return;
      return openMediaPreview(
        context,
        [
          for (final item in group)
            PreviewMedia.file(
              item.file,
              name: item.exportName,
              video: item.type == ResourceType.video,
            ),
        ],
        index: index,
        thumbnail: tile,
      );
    }
    if (r.space != null) {
      await Navigator.push(
        context,
        pageRoute<void>(
          context,
          (ctx) => SpaceScreen(
            id: r.id,
            library: widget.chat.spaces,
            chat: widget.chat,
            onExit: () => Navigator.pop(ctx),
          ),
        ),
      );
      return;
    }
    final key = GlobalKey();
    await Navigator.push(
      context,
      pageRoute<void>(
        context,
        (ctx) => Scaffold(
          appBar: AppBar(
            title: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            centerTitle: true,
            actions: [
              IconButton(
                key: key,
                tooltip: uiLabel(tile, '更多'),
                onPressed: () async {
                  await _menu(key.currentContext!, r);
                  if (ctx.mounted && mounted && !items.contains(r))
                    Navigator.pop(ctx);
                },
                icon: companionIcon('ellipsis', 22, CompanionColors(ctx).fg),
              ),
            ],
          ),
          body: SafeArea(child: _Preview(r)),
        ),
      ),
    );
  }

  Widget _choice(
    String label,
    List<String> values,
    int current,
    ValueChanged<int> select,
  ) {
    final c = CompanionColors(context);
    return PopupMenuButton<int>(
      popUpAnimationStyle: AnimationStyle.noAnimation,
      tooltip: uiLabel(context, label),
      position: PopupMenuPosition.under,
      offset: const Offset(0, 7),
      color: c.elevated,
      surfaceTintColor: Colors.transparent,
      elevation: 5,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(21),
        side: BorderSide(color: c.soft),
      ),
      onSelected: select,
      itemBuilder: (_) => [
        PopupMenuItem<int>(
          enabled: false,
          height: 34,
          child: Text(
            uiLabel(context, label == '筛选' ? '类别' : label),
            style: TextStyle(color: c.subtle, fontSize: 13),
          ),
        ),
        for (int i = 0; i < values.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    uiLabel(context, values[i]),
                    style: TextStyle(fontSize: 15, color: c.fg),
                  ),
                ),
                if (current == i) companionIcon('check', 18, c.fg),
              ],
            ),
          ),
      ],
      child: _pill(
        c,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Text(
                switch (label) {
                  '筛选' => type?.label ?? label,
                  '排序' => ['排序', '名称', '大小'][current],
                  _ => current == 1 ? '紧凑' : label,
                },
                style: TextStyle(
                  color: c.fg,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 5),
              Icon(Icons.keyboard_arrow_down, size: 16, color: c.fg),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill(CompanionColors c, Widget content) =>
      Container(height: 38, decoration: c.ring(), child: content);
  Widget _toolbar(CompanionColors c) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 13, 16, 18),
    child: Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 7,
              children: [
                _choice(
                  '筛选',
                  ['全部', for (final e in ResourceType.values) e.label],
                  type == null ? 0 : type!.index + 1,
                  (i) => setState(() {
                    type = i == 0 ? null : ResourceType.values[i - 1];
                    _filter();
                  }),
                ),
                _choice(
                  '排序',
                  [for (final e in ResourceSort.values) e.label],
                  order.index,
                  (i) => setState(() {
                    order = ResourceSort.values[i];
                    results.reset(items, order);
                    _filter();
                  }),
                ),
                _choice(
                  '尺寸',
                  ['双列大图', '三列紧凑'],
                  columns - 2,
                  (i) => _view(false, i + 2),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 5),
        _pill(
          c,
          Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                for (final l in [false, true])
                  Semantics(
                    button: true,
                    selected: list == l,
                    label: uiLabel(context, l ? '列表' : '网格'),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _view(l, columns),
                      child: Container(
                        width: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: list == l ? c.surface : null,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: companionIcon(
                          l ? 'list' : 'fileGrid',
                          17,
                          list == l ? c.fg : c.muted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    return LobbyPage(
      '资源库',
      onDrawer: widget.onDrawer,
      dividerFollowsScroll: false,
      searchHint: uiLabel(context, '搜索资源'),
      searchLabel: uiLabel(context, '搜索资源'),
      onQuery: (text) {
        if (query == (text ?? '')) return;
        query = text ?? '';
        _filter();
      },
      actions: [LobbyHeaderAction('more_h_wide', '更多', _more, key: more)],
      child: Column(
        children: [
          _toolbar(c),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ValueListenableBuilder(
                valueListenable: matches,
                builder: (_, shown, _) => LayoutBuilder(
                  builder: (_, box) {
                    final pad = EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      widget.bottom + 20,
                    );
                    if (shown.isEmpty) {
                      return Padding(
                        padding: EdgeInsets.only(bottom: widget.bottom),
                        child: SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (box.maxHeight - widget.bottom).clamp(
                                0.0,
                                double.infinity,
                              ),
                            ),
                            child: Center(
                              child: loading
                                  ? const SizedBox.shrink()
                                  : failed
                                  ? TextButton(
                                      onPressed: _refresh,
                                      child: Text(uiLabel(context, '重新加载')),
                                    )
                                  : items.isEmpty
                                  ? FolderAction(
                                      hint: uiLabel(context, '当前暂无资源'),
                                      label: uiLabel(context, '上传资源'),
                                      icon: 'share',
                                      media: true,
                                      onPressed: _upload,
                                    )
                                  : Text(
                                      uiLabel(context, '没有找到相关资源'),
                                      style: TextStyle(color: c.muted),
                                    ),
                            ),
                          ),
                        ),
                      );
                    }
                    Widget tile(BuildContext _, int i) {
                      if (i == shown.length)
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _upload,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AspectRatio(
                                aspectRatio: 1,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: c.surface,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Center(
                                    child: companionIcon(
                                      'share',
                                      30,
                                      folderActionBlue,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                uiLabel(context, '上传资源'),
                                style: const TextStyle(
                                  color: folderActionBlue,
                                  fontWeight: FontWeight.w500,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                uiLabel(context, '图片 · 视频 · 声音'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.muted, fontSize: 12),
                              ),
                            ],
                          ),
                        );
                      final r = shown[i];
                      // Retain visible identities across query changes. Limit decoded
                      // video previews to a window, independent of library length.
                      if (tiles.length >= 64) tiles.remove(tiles.keys.first);
                      if (thumbs.length >= 32) thumbs.remove(thumbs.keys.first);
                      return tiles[(r, list)] ??= _Tile(
                        key: ValueKey(r.id),
                        item: r,
                        library: widget.chat.spaces,
                        list: list,
                        onOpen: (tile) => _open(r, tile),
                        menu: (ctx) => _menu(ctx, r),
                        thumbnail: r.type != ResourceType.video
                            ? null
                            : thumbs.putIfAbsent(
                                '${r.id}/${r.stat.modified}/${r.stat.size}',
                                () => workspaceChannel
                                    .invokeMapMethod<String, dynamic>(
                                      'resourceThumbnail',
                                      r.file.path,
                                    ),
                              ),
                      );
                    }

                    if (list)
                      return ListView.builder(
                        key: const PageStorageKey('resources-list'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: pad,
                        itemCount: shown.length,
                        itemBuilder: tile,
                      );
                    final width =
                        (box.maxWidth - 32 - 12 * (columns - 1)) / columns;
                    return GridView.builder(
                      key: PageStorageKey('resources-$columns'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: pad,
                      itemCount: shown.length + 1,
                      itemBuilder: tile,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 14,
                        mainAxisExtent: width + 54,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.item,
    required this.library,
    required this.list,
    required this.menu,
    required this.onOpen,
    this.thumbnail,
  });
  final ResourceItem item;
  final SpaceLibrary library;
  final bool list;
  final ValueChanged<BuildContext> onOpen;
  final ValueChanged<BuildContext> menu;
  final Future<Map<String, dynamic>?>? thumbnail;
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final more = Builder(
      builder: (ctx) => Semantics(
        button: true,
        label: uiLabel(context, '管理{0}', [item.name]),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => menu(ctx),
          child: Center(
            child: Container(
              alignment: Alignment.center,
              width: 38,
              height: 30,
              decoration: list ? null : c.ring(),
              child: companionIcon('ellipsis', 19, c.fg),
            ),
          ),
        ),
      ),
    );
    final meta = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          item.name,
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
          style: TextStyle(
            fontSize: list ? 16 : 14,
            fontWeight: FontWeight.w500,
            color: c.fg,
          ),
        ),
        Text(
          item.info,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: c.muted),
        ),
      ],
    );
    final fallback = Center(
      child: companionIcon('fileDoc', list ? 24 : 36, c.muted),
    );
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(list ? 12 : 20),
      child: ColoredBox(
        color: c.surface,
        child: Stack(
          fit: StackFit.expand,
          children: [
            switch (item.type) {
              ResourceType.space => DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [c.surface, c.pressed],
                  ),
                ),
                child: Center(
                  // Changing one space icon must not re-sort or rescan the library.
                  child: ValueListenableBuilder(
                    valueListenable: library.label(item.id),
                    builder: (_, label, _) => SpaceIcon(
                      label?.icon ?? item.space!.icon,
                      size: list ? 28 : 52,
                      color: c.fg,
                    ),
                  ),
                ),
              ),
              ResourceType.audio => ColoredBox(
                color: const Color(0xff464749),
                child: Center(
                  child: companionIcon('audio', list ? 23 : 30, Colors.white),
                ),
              ),
              ResourceType.image => Image.file(
                item.file,
                fit: BoxFit.cover,
                cacheWidth: list ? 168 : 576,
                errorBuilder: (_, _, _) => fallback,
              ),
              ResourceType.video => FutureBuilder(
                future: thumbnail,
                builder: (_, snap) {
                  final data = snap.data?['bytes'] as Uint8List?;
                  final sec = ((snap.data?['duration'] as int? ?? 0) / 1000)
                      .round();
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      if (data != null)
                        Image.memory(data, fit: BoxFit.cover)
                      else
                        Center(child: companionIcon('play', 28, c.fg)),
                      if (!list && sec > 0)
                        Positioned(
                          bottom: 9,
                          left: 9,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              children: [
                                companionIcon('play', 12, Colors.white),
                                Text(
                                  ' ${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              _ => fallback,
            },
            if (!list)
              Positioned(right: 6, top: 4, width: 44, height: 40, child: more),
            if (item.pinned)
              Positioned(
                left: 6,
                top: 6,
                child: CircleAvatar(
                  backgroundColor: c.elevated,
                  radius: list ? 9 : 14,
                  child: companionIcon('pin', list ? 12 : 17, c.fg),
                ),
              ),
          ],
        ),
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onOpen(context),
      onLongPress: () => menu(context),
      child: list
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  SizedBox.square(dimension: 56, child: image),
                  const SizedBox(width: 14),
                  Expanded(child: meta),
                  SizedBox(width: 44, height: 44, child: more),
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(aspectRatio: 1, child: image),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 3, 4, 0),
                    child: Align(alignment: Alignment.centerLeft, child: meta),
                  ),
                ),
              ],
            ),
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview(this.item);
  final ResourceItem item;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  VideoPlayerController? player;
  late final Future<String?> loaded = _load();
  Future<String?> _load() async {
    final item = widget.item;
    if (item.type == ResourceType.file) {
      if (item.stat.size > 2 * 1024 * 1024) return '文件较大，请下载后查看';
      try {
        return await item.file.readAsString();
      } catch (_) {
        return '此格式请下载后查看';
      }
    }
    final p = player = VideoPlayerController.file(item.file);
    await p.initialize();
    if (mounted) await p.play();
    return null;
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: loaded,
      builder: (_, snap) {
        if (snap.hasError) return Center(child: Text(uiLabel(context, '无法打开资源')));
        if (snap.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator.adaptive());
        if (snap.data != null)
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: SelectableText(snap.data!),
          );
        final p = player!;
        return Column(
          children: [
            Expanded(
              child: Center(
                child: companionIcon('audio', 64, CompanionColors(context).fg),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  ValueListenableBuilder(
                    valueListenable: p,
                    builder: (_, value, _) => IconButton(
                      onPressed: value.isPlaying ? p.pause : p.play,
                      icon: Icon(
                        value.isPlaying ? Icons.pause : Icons.play_arrow,
                      ),
                    ),
                  ),
                  Expanded(
                    child: VideoProgressIndicator(p, allowScrubbing: true),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
