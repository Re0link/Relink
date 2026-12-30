import 'app_language.dart';
import 'dart:async';
import 'dart:io' show Directory, File;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'relink_dialog.dart';
import 'image_preview.dart';
import 'chat_state.dart';
import 'companion_chrome.dart'
    show CompanionColors, CompanionTextAction, companionPlatform;
import 'chat_failure_ui.dart';
import 'controls.dart' show RelinkToggle, accent;
import 'design_widgets.dart' show designNotice;
import 'dsh_remote.dart';
import 'library_chrome.dart' show KeyboardAnchoredDialog;
import 'sticker_message.dart';

part 'sticker_library_icons.dart';
part 'sticker_library_design.dart';
part 'sticker_library_overlays.dart';

typedef _SendingSettings = ({bool enabled, bool allow, bool smart});

class _StickerSending extends StatefulWidget {
  const _StickerSending({
    super.key,
    required this.remote,
    required this.roleId,
    required this.initial,
  });

  final DshRemote remote;
  final String roleId;
  final _SendingSettings initial;

  @override
  State<_StickerSending> createState() => _StickerSendingState();
}

class _StickerSendingState extends State<_StickerSending> {
  late bool _allow = widget.initial.allow;
  late bool _smart = widget.initial.smart;
  bool _saving = false;

  Future<void> _setMode(bool smart) async {
    if (_saving || smart == _smart) return;
    _saving = true;
    try {
      await widget.remote.setToolGroup(
        'stickers',
        smart,
        work: false,
        roleId: widget.roleId,
      );
      if (mounted) setState(() => _smart = smart);
    } on Exception {
      if (mounted) showChatError(context, '无法保存表情包模式');
    } finally {
      _saving = false;
    }
  }

  Future<void> _toggle() async {
    if (_saving) return;
    _saving = true;
    try {
      await widget.remote.setStickerSending(widget.roleId, !_allow);
      if (mounted) setState(() => _allow = !_allow);
    } on Exception {
      if (mounted) showChatError(context, '无法保存表情包设置');
    } finally {
      _saving = false;
    }
  }

  Future<void> _chooseMode(BuildContext anchor) async {
    if (_saving) return;
    final colors = _StickerPalette.of(context);
    final choice = await _stickerPopup<bool>(
      context,
      anchor,
      width: 236,
      height: 126,
      alignLeft: true,
      builder: (menu) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final smart in [false, true])
              Semantics(
                selected: smart == _smart,
                button: true,
                child: _StickerTouch(
                  onTap: () => Navigator.pop(menu, smart),
                  scale: .97,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 58),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    child: Row(
                      spacing: 6,
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 3,
                            children: [
                              Text(
                                uiLabel(anchor, smart ? '搜索表情包' : '普通模式'),
                                style: colors.style(15, FontWeight.w500),
                              ),
                              Text(
                                uiLabel(anchor, smart ? '仅限支持工具调用的模型' : '每轮发送全部表情包名称'),
                                style: colors.style(
                                  12,
                                  FontWeight.w400,
                                  colors.soft,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (smart == _smart)
                          const Icon(
                            Icons.check_rounded,
                            size: 19,
                            color: accent,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (mounted && choice != null) await _setMode(choice);
  }

  @override
  Widget build(BuildContext context) {
    final colors = _StickerPalette.of(context);
    const label = '允许角色发表情包';
    final enabled = widget.initial.enabled;
    final mode = _smart ? '搜索表情包' : '普通模式';
    final selectable = enabled && _allow;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
      child: Row(
        children: [
          Expanded(
            child: Builder(
              builder: (anchor) => Semantics(
                button: true,
                enabled: selectable,
                label: uiLabel(context, '表情包发送模式'),
                child: _StickerTouch(
                  onTap: selectable ? () => _chooseMode(anchor) : null,
                  scale: .99,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(uiLabel(context, label), style: colors.style(15, FontWeight.w500)),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                uiLabel(context, enabled ? mode : '表情包插件已关闭'),
                                style: colors.style(
                                  12,
                                  FontWeight.w400,
                                  colors.muted,
                                ),
                              ),
                            ),
                            if (selectable)
                              Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 16,
                                color: colors.muted,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          RelinkToggle(
            label,
            value: enabled && _allow,
            onTap: enabled ? _toggle : null,
          ),
        ],
      ),
    );
  }
}

Future<void> copyStickerImage(
  BuildContext context,
  DshRemote remote,
  String id,
) async {
  try {
    if (readStickerId(id) == null) throw const FormatException();
    final root = await getTemporaryDirectory();
    final folder = await Directory(
      '${root.path}/sticker-clipboard',
    ).create(recursive: true);
    final scratch = await root.createTemp('sticker-copy-');
    try {
      final file = File('${scratch.path}/image');
      String? mime;
      await remote
          .stickerChunks(id)
          .map<List<int>>((chunk) {
            mime ??= chunk.mime;
            return chunk.bytes;
          })
          .pipe(file.openWrite());
      if (mime == null) throw const FormatException();
      final name = '$id.${mime!.split('/').last}';
      await file.rename('${folder.path}/$name');
      if (!context.mounted) return;
      final notify = await companionPlatform.invokeMethod<bool>(
        'copyStickerImage',
        name,
      );
      if (notify == true && context.mounted) designNotice(context, '已复制图片');
    } finally {
      await scratch.delete(recursive: true);
    }
  } on Exception {
    if (context.mounted) showChatError(context, '无法复制图片');
  }
}

class StickerImage extends StatelessWidget {
  const StickerImage({
    super.key,
    required this.remote,
    required this.id,
    required this.size,
    this.label = '表情包',
  });

  final DshRemote? remote;
  final String id;
  final double size;
  final String label;

  @override
  Widget build(BuildContext context) {
    final source = remote?.stickerImage(id);
    final fallback = Center(child: Text(label, textAlign: TextAlign.center));
    return SizedBox.square(
      dimension: size,
      child: source == null
          ? fallback
          : GestureDetector(
              onTap: () => openMediaPreview(context, [
                PreviewMedia.network(
                  '表情包',
                  source.url,
                  headers: source.headers,
                ),
              ], thumbnail: context),
              child: Image.network(
                source.url,
                headers: source.headers,
                fit: BoxFit.contain,
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
                semanticLabel: label,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
    );
  }
}

typedef _Sticker = ({String id, String name, String? folderId});
typedef _StickerFolder = ({String id, String name});

_Sticker? _readSticker(Object? value) => switch (value) {
  {'id': final String id, 'name': final String name}
      when readStickerId(id) != null =>
    (id: id, name: name, folderId: readStickerId((value as Map)['folderId'])),
  _ => null,
};

_StickerFolder? _readFolder(Object? value) => switch (value) {
  {'id': final String id, 'name': final String name}
      when readStickerId(id) != null =>
    (id: id, name: name),
  _ => null,
};

class RoleStickers extends StatelessWidget {
  const RoleStickers({
    super.key,
    required this.chat,
    required this.roleName,
    required this.panelKey,
  });

  final ChatState chat;
  final String roleName;
  final GlobalKey panelKey;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.dshStatus,
    builder: (context, status, _) {
      final remote = chat.dshConnection;
      if (remote == null) {
        return Center(
          child: status == DshHostStatus.starting
              ? const CircularProgressIndicator()
              : Text(uiLabel(context, '表情包库暂不可用')),
        );
      }
      try {
        final roleId = chat.roleIdFor(roleName, bindStore: true);
        return StickerPluginPage(
          key: ValueKey((remote, roleId)),
          remote: remote,
          roleId: roleId,
          detailKey: panelKey,
        );
      } on DshRemoteError catch (error) {
        return Center(child: Text(uiLabel(context, error.message)));
      }
    },
  );
}

class StickerPluginPage extends StatefulWidget {
  const StickerPluginPage({
    super.key,
    required this.remote,
    required this.roleId,
    this.detailKey,
  });
  final DshRemote remote;
  final String roleId;
  final GlobalKey? detailKey;

  @override
  State<StickerPluginPage> createState() => _StickerPluginPageState();
}

class _StickerPluginPageState extends State<StickerPluginPage>
    with TickerProviderStateMixin {
  final _folders = <String, _StickerFolder>{};
  final _folderIds = <String>[];
  final _itemsByFolder = <String?, List<_Sticker>>{};
  final _selection = _StickerSelection();
  final _toast = _StickerToastController();
  late final _navigation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  );
  late final _rootEntry = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 540),
  );
  late final _detailEntry = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  );
  static const _looseFolder = (id: '', name: '未归类');
  _StickerFolder? _openFolder;
  bool _loaded = false;
  late final _SendingSettings _sending;
  bool _busy = true;
  bool _closing = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _navigation.dispose();
    _rootEntry.dispose();
    _detailEntry.dispose();
    _selection.dispose();
    _toast.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await widget.remote.stickerCatalog(widget.roleId);
      if (!mounted) return;
      setState(() {
        for (final value in data['folders'] as List? ?? const []) {
          if (_readFolder(value) case final folder?) {
            _folders[folder.id] = folder;
            _folderIds.add(folder.id);
          }
        }
        for (final value in data['items'] as List? ?? const []) {
          if (_readSticker(value) case final item?) _addItem(item);
        }
        _sending = (
          enabled: data['enabled'] == true,
          allow: data['allow'] != false,
          smart: data['smart'] == true,
        );
        _loaded = true;
        _loadFailed = false;
      });
      _play(_rootEntry);
    } on Exception {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _play(AnimationController controller) {
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.value = 1;
    } else {
      controller.forward(from: 0);
    }
  }

  Future<bool> _change(Future<void> Function() operation) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await operation();
      return true;
    } on Exception {
      if (mounted) showChatError(context, '无法读取或保存表情包');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    return false;
  }

  List<_Sticker> _items(String? folderId) =>
      _itemsByFolder[folderId] ?? const [];
  String? _realId(_StickerFolder folder) =>
      folder.id.isEmpty ? null : folder.id;

  void _addItem(_Sticker item) =>
      (_itemsByFolder[item.folderId] ??= []).add(item);

  Future<String?> _destination({
    required String title,
    String? exclude,
    List<XFile> previews = const [],
  }) => _stickerDestination(
    context,
    title: title,
    previews: previews,
    choices: [
      if (exclude != '') (folder: _looseFolder, count: _items(null).length),
      for (final id in _folderIds)
        if (id != exclude) (folder: _folders[id]!, count: _items(id).length),
    ],
  );

  Future<bool> _import({_StickerFolder? folder}) => _change(() async {
    final files = await openFiles(
      acceptedTypeGroups: [
        if (defaultTargetPlatform == TargetPlatform.android)
          XTypeGroup(label: uiLabel(context, '图片'), mimeTypes: ['image/*'])
        else
          XTypeGroup(
            label: uiLabel(context, '表情包'),
            extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'],
            mimeTypes: [
              'image/png',
              'image/jpeg',
              'image/gif',
              'image/webp',
              'image/bmp',
            ],
            uniformTypeIdentifiers: [
              'public.png',
              'public.jpeg',
              'com.compuserve.gif',
              'org.webmproject.webp',
              'com.microsoft.bmp',
            ],
          ),
      ],
    );
    final accepted = <({XFile file, int size})>[];
    var oversized = 0;
    var unsupported = 0;

    void showSkipped() {
      if (oversized + unsupported == 0) return;
      showChatError(
        context,
        [
          if (oversized > 0) '$oversized 张超过 $stickerMaxMiB MB',
          if (unsupported > 0) '$unsupported 张格式不支持，支持 PNG、JPG、GIF、WebP 和 BMP',
        ].join('，'),
      );
    }

    for (final file in files) {
      if (!mounted) return;
      final size = await file.length();
      if (size <= stickerMaxBytes) {
        accepted.add((file: file, size: size));
      } else {
        oversized++;
      }
    }
    if (!mounted) return;
    if (accepted.isEmpty) {
      showSkipped();
      return;
    }

    final target =
        folder?.id ??
        await _destination(
          title: '存到文件夹',
          // The picker decodes previews on demand from file paths. Upload each
          // original separately without retaining the selected originals in memory.
          previews: accepted
              .take(8)
              .map((item) => item.file)
              .toList(growable: false),
        );
    if (!mounted || target == null) return;
    var saved = 0;
    for (final (:file, :size) in accepted) {
      if (!mounted) return;
      try {
        final data = await widget.remote.uploadSticker(
          widget.roleId,
          file.name,
          file.openRead(),
          byteLength: size,
          folderId: target.isEmpty ? null : target,
        );
        if (_readSticker(data) case final item? when mounted) {
          _addItem(item);
          saved++;
        }
      } on DshRemoteError catch (error) {
        switch (error.code) {
          case 'stickers/size':
            oversized++;
          case 'stickers/image':
            unsupported++;
          default:
            rethrow;
        }
      }
    }
    if (!mounted) return;
    if (saved > 0) {
      final title = _folders[target]?.name ?? _looseFolder.name;
      _toast.show(context, '已存入「$title」');
    }
    showSkipped();
  });

  Future<void> _editFolder([_StickerFolder? folder]) async {
    if (_busy) return;
    final name = await _stickerNameDialog(
      context,
      title: folder == null ? '新建文件夹' : '重命名文件夹',
      initial: folder?.name ?? '',
      label: uiLabel(context, '文件夹名称'),
      icon: folder == null ? _StickerGlyph.folderPlus : _StickerGlyph.rename,
      maxLength: 40,
    );
    if (!mounted || name == null || name == folder?.name) return;
    await _change(() async {
      final data = await widget.remote.setStickerFolder(
        widget.roleId,
        name,
        id: folder?.id,
      );
      if (_readFolder(data) case final saved? when mounted) {
        setState(() {
          if (!_folders.containsKey(saved.id)) _folderIds.add(saved.id);
          _folders[saved.id] = saved;
          if (_openFolder?.id == saved.id) _openFolder = saved;
        });
        _toast.show(context, folder == null ? '已创建「${saved.name}」' : '已重命名');
      }
    });
  }

  Future<void> _deleteFolder(_StickerFolder folder) async {
    final count = _items(folder.id).length;
    final confirmed = await _stickerConfirm(
      context,
      title: count == 0
          ? '删除「${folder.name}」？'
          : '删除「${folder.name}」和里面的 $count 张表情包？',
    );
    if (!mounted || !confirmed) return;
    await _change(() async {
      await widget.remote.removeStickerFolder(
        widget.roleId,
        folder.id,
        withContents: count > 0,
      );
      if (!mounted) return;
      if (_openFolder?.id == folder.id) await _backToRoot();
      if (!mounted) return;
      setState(() {
        _folders.remove(folder.id);
        _folderIds.remove(folder.id);
        _itemsByFolder.remove(folder.id);
      });
      _toast.show(context, '已删除「${folder.name}」');
    });
  }

  Future<void> _rename(_Sticker item) async {
    final name = await _stickerNameDialog(
      context,
      title: '重命名表情包',
      initial: item.name,
      label: uiLabel(context, '表情包名称'),
      icon: _StickerGlyph.rename,
      maxLength: 120,
    );
    if (!mounted || name == null || name == item.name) return;
    await _change(() async {
      final data = await widget.remote.renameSticker(
        widget.roleId,
        item.id,
        name,
      );
      if (_readSticker(data) case final renamed? when mounted) {
        final items = _items(item.folderId);
        final index = items.indexOf(item);
        if (index >= 0) setState(() => items[index] = renamed);
        _toast.show(context, '已重命名');
      }
    });
  }

  Future<bool> _move(List<_Sticker> items) async {
    if (items.isEmpty) return false;
    final source = items.first.folderId;
    final target = await _destination(title: '移动至', exclude: source ?? '');
    if (!mounted || target == null) return false;
    return _change(() async {
      final destination = target.isEmpty ? null : target;
      final moved = items.length == 1
          ? [
              await widget.remote.moveSticker(
                widget.roleId,
                items.single.id,
                destination,
              ),
            ]
          : await widget.remote.moveStickers(
              widget.roleId,
              items.map((item) => item.id),
              destination,
            );
      if (!mounted) return;
      setState(() {
        final movedIds = <String>{};
        for (final raw in moved) {
          if (_readSticker(raw) case final item?) {
            _addItem(item);
            movedIds.add(item.id);
          }
        }
        _items(source).removeWhere((item) => movedIds.contains(item.id));
        _selection.clear();
      });
      final title = _folders[target]?.name ?? _looseFolder.name;
      _toast.show(context, '已移至「$title」');
    });
  }

  Future<bool> _delete(List<_Sticker> items) async {
    if (items.isEmpty) return false;
    final confirmed = await _stickerConfirm(
      context,
      title: items.length == 1
          ? '删除「${items.single.name}」？'
          : '删除选中的 ${items.length} 张表情包？',
    );
    if (!mounted || !confirmed) return false;
    return _change(() async {
      final ids = items.map((item) => item.id).toSet();
      if (items.length == 1) {
        await widget.remote.removeSticker(widget.roleId, items.single.id);
      } else {
        await widget.remote.removeStickers(widget.roleId, ids);
      }
      if (mounted) {
        setState(() {
          _items(
            items.first.folderId,
          ).removeWhere((item) => ids.contains(item.id));
          _selection.clear();
        });
        _toast.show(context, '已删除');
      }
    });
  }

  void _enterFolder(_StickerFolder folder) {
    if (_busy || _openFolder != null) return;
    setState(() => _openFolder = folder);
    _play(_navigation);
    _play(_detailEntry);
  }

  Future<void> _backToRoot() async {
    if (_closing || _openFolder == null) return;
    _closing = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _navigation.value = 0;
    } else {
      await _navigation.reverse().orCancel.catchError((Object _) {});
    }
    if (!mounted) return;
    setState(() {
      _selection.clear();
      _openFolder = null;
      _closing = false;
    });
  }

  Future<void> _folderMenu(_StickerFolder folder, BuildContext anchor) async {
    if (_busy) return;
    final action = await _stickerMenu(context, anchor, [
      _StickerAction.upload,
      if (folder.id.isNotEmpty) ...[
        _StickerAction.rename,
        _StickerAction.delete,
      ],
    ]);
    if (!mounted) return;
    switch (action) {
      case _StickerAction.upload:
        await _import(folder: folder);
      case _StickerAction.rename:
        await _editFolder(folder);
      case _StickerAction.delete:
        await _deleteFolder(folder);
      default:
        break;
    }
  }

  Future<void> _itemMenu(_Sticker item, BuildContext anchor) async {
    if (_busy) return;
    await _runItemAction(
      item,
      await _stickerMenu(context, anchor, _itemActions(item)),
    );
  }

  List<_StickerAction> _itemActions(_Sticker item) => [
    _StickerAction.rename,
    if (item.folderId != null || _folders.isNotEmpty) _StickerAction.move,
    _StickerAction.delete,
  ];

  Future<void> _preview(_Sticker item) async {
    final action = await _stickerLightbox(
      context,
      remote: widget.remote,
      item: item,
      actions: _itemActions(item),
    );
    await _runItemAction(item, action);
  }

  Future<void> _runItemAction(_Sticker item, _StickerAction? action) async {
    if (!mounted || _busy) return;
    switch (action) {
      case _StickerAction.rename:
        await _rename(item);
      case _StickerAction.move:
        await _move([item]);
      case _StickerAction.delete:
        await _delete([item]);
      default:
        break;
    }
  }

  Widget _root() {
    final hasLoose = _items(null).isNotEmpty;
    return Column(
      children: [
        if (_loaded)
          _StickerSending(
            key: ValueKey(widget.roleId),
            remote: widget.remote,
            roleId: widget.roleId,
            initial: _sending,
          ),
        _StickerHeader(
          title: '表情文件夹',
          actions: [
            CompanionTextAction(
              '上传',
              icon: 'share',
              label: uiLabel(context, '上传表情包'),
              tap: _busy || !_loaded ? null : () => _import(),
            ),
          ],
        ),
        Expanded(
          child: !_loaded
              ? Center(
                  child: _loadFailed
                      ? TextButton(
                          onPressed: _busy
                              ? null
                              : () {
                                  setState(() => _busy = true);
                                  _load();
                                },
                          child: Text(uiLabel(context, '表情包插件暂不可用 · 重试')),
                        )
                      : const CircularProgressIndicator(),
                )
              : CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                      sliver: SliverGrid.builder(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisExtent: 150,
                              crossAxisSpacing: 14,
                              mainAxisSpacing: 15,
                            ),
                        itemCount: _folderIds.length + (hasLoose ? 2 : 1),
                        itemBuilder: (_, index) {
                          if (index >= _folderIds.length + (hasLoose ? 1 : 0)) {
                            return _NewStickerFolder(
                              onTap: _busy ? null : _editFolder,
                            );
                          }
                          final folder = index == _folderIds.length
                              ? _looseFolder
                              : _folders[_folderIds[index]]!;
                          final items = _items(_realId(folder));
                          // Scrolling builds a tile from its own bucket. Only the first three
                          // images feed the preview, even when a folder contains many images.
                          return _StickerEntrance(
                            key: ValueKey(folder.id),
                            progress: _rootEntry,
                            delay: math.min(index * 35, 180),
                            duration: 360,
                            startScale: .94,
                            startY: 12,
                            child: _StickerFolderCard(
                              folder: folder,
                              count: items.length,
                              previews: items.take(3).toList(growable: false),
                              remote: widget.remote,
                              onTap: _busy ? null : () => _enterFolder(folder),
                              onMenu: _busy
                                  ? null
                                  : (anchor) => _folderMenu(folder, anchor),
                            ),
                          );
                        },
                        findChildIndexCallback: (key) {
                          final id = (key as ValueKey<String>).value;
                          if (id.isEmpty)
                            return hasLoose ? _folderIds.length : null;
                          if (id == _NewStickerFolder.keyId) {
                            return _folderIds.length + (hasLoose ? 1 : 0);
                          }
                          final index = _folderIds.indexOf(id);
                          return index < 0 ? null : index;
                        },
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    final folder = _openFolder;
    return PopScope<void>(
      canPop: folder == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _openFolder != null) _backToRoot();
      },
      child: Material(
        color: palette.background,
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedBuilder(
                animation: _navigation,
                child: ExcludeSemantics(
                  excluding: folder != null,
                  child: IgnorePointer(
                    ignoring: folder != null,
                    child: _root(),
                  ),
                ),
                builder: (_, child) {
                  final progress = _stickerEase.transform(_navigation.value);
                  return FractionalTranslation(
                    translation: Offset(-.22 * progress, 0),
                    child: Transform.scale(
                      scale: 1 - .025 * progress,
                      child: Opacity(opacity: 1 - .55 * progress, child: child),
                    ),
                  );
                },
              ),
              if (folder != null)
                AnimatedBuilder(
                  animation: _navigation,
                  child: ColoredBox(
                    color: palette.background,
                    child: _StickerFolderDetail(
                      key: widget.detailKey ?? ValueKey(folder.id),
                      folder: folder,
                      items: _items(_realId(folder)),
                      remote: widget.remote,
                      selection: _selection,
                      progress: _detailEntry,
                      busy: _busy,
                      onBack: _backToRoot,
                      onUpload: () => _import(folder: folder),
                      onFolderMenu: (anchor) => _folderMenu(folder, anchor),
                      onOpen: _preview,
                      onMenu: _itemMenu,
                      onMove: _move,
                      onDelete: _delete,
                    ),
                  ),
                  builder: (_, child) => FractionalTranslation(
                    translation: Offset(
                      1 - _stickerEase.transform(_navigation.value),
                      0,
                    ),
                    child: child,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
