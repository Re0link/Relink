import 'app_language.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'relink_dialog.dart';
import 'chat_state.dart';
import 'companion_chrome.dart';
import 'design_widgets.dart';
import 'workspace_location.dart';

Future<WorkFolder?> addWorkFolderSheet(
  BuildContext context,
  ChatState chat,
  String role, {
  WorkFolder? editing,
}) {
  final c = CompanionColors(context);
  return showModalBottomSheet<WorkFolder>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: c.elevated,
    barrierColor: const Color(0x4d000000),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(38)),
    ),
    builder: (_) => _WorkSheet(chat, role, editing),
  );
}

Widget _button(String title, VoidCallback? tap, {bool primary = false}) =>
    Builder(
      builder: (ctx) {
        final c = CompanionColors(ctx);
        return SizedBox(
          height: 48,
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              backgroundColor: primary ? const Color(0xff0064e0) : c.surface,
              foregroundColor: primary ? Colors.white : c.fg,
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: tap,
            child: Text(uiLabel(ctx, title)),
          ),
        );
      },
    );

Future<String?> _dialog(
  BuildContext context,
  String title, {
  String? initial,
  String? hint,
  String? message,
  required String action,
}) async {
  if (message != null) {
    final confirmed = await confirmRelink(
      context,
      title: title,
      detail: message,
      action: action,
      destructive: true,
    );
    return confirmed ? (initial ?? '').trim() : null;
  }
  String name = initial ?? '';
  return showRelinkDialog<String>(
    context: context,
    builder: (ctx) {
      final c = CompanionColors(ctx);
      void submit() {
        if (name.trim().isEmpty) return;
        Navigator.pop(ctx, name.trim());
      }

      return RelinkDialog(
        title: title,
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          onChanged: (v) => name = v,
          onFieldSubmitted: (_) => submit(),
          style: TextStyle(color: c.fg, fontSize: 15),
          decoration: InputDecoration(
            hintText: uiOptional(context, hint),
            hintStyle: TextStyle(color: c.muted),
            filled: true,
            fillColor: c.surface,
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(14),
            ),
            contentPadding: const EdgeInsets.all(14),
          ),
        ),
        actions: [
          RelinkDialogAction('取消', () => Navigator.pop(ctx)),
          RelinkDialogAction(action, submit),
        ],
      );
    },
  );
}

Future<void> manageWorkFolder(
  BuildContext anchor,
  ChatState chat,
  String role,
  WorkFolder folder,
) async {
  final action = await companionMenu(
    anchor,
    [
      (
        'pin',
        folder.pinned ? 'unpin' : 'pin',
        folder.pinned ? '取消置顶' : '置顶工作区',
      ),
      ('edit', 'settings', '工作区设置'),
      ('remove', 'trash', '移除工作区'),
    ],
    separateBefore: {'remove'},
  );
  if (!anchor.mounted || action == null) return;
  try {
    if (action == 'pin') {
      await chat.updateWorkFolder(folder.updated(pinned: !folder.pinned));
    } else if (action == 'edit') {
      await addWorkFolderSheet(anchor, chat, role, editing: folder);
    } else if (await _dialog(
          anchor,
          '移除「${folder.name}」？',
          message: '将移除工作区和关联的创造记录，保留本地文件夹中的文件。',
          action: '移除',
        ) !=
        null) {
      await chat.removeWorkFolder(folder);
    }
  } catch (e) {
    if (anchor.mounted)
      designNotice(anchor, e is StateError ? e.message : '工作区操作失败');
  }
}

class _WorkSheet extends StatefulWidget {
  const _WorkSheet(this.chat, this.role, this.editing);
  final ChatState chat;
  final String role;
  final WorkFolder? editing;
  @override
  State<_WorkSheet> createState() => _WorkSheetState();
}

class _WorkSheetState extends State<_WorkSheet> {
  late final _name = TextEditingController(text: widget.editing?.name);
  late final _attached = [...?widget.editing?.directories];
  final _trail = <Directory>[];
  Future<List<Directory>>? _listing;
  bool busy = false;
  String? error;
  bool get editing => widget.editing != null;
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _fail(String text) {
    if (mounted)
      setState(() {
        busy = false;
        error = text;
      });
  }

  Future<void> _save() async {
    if (busy) return;
    final title = _name.text.trim();
    if (title.isEmpty) return _fail('请先输入工作区名称');
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (_attached.isEmpty) {
        final root = await WorkspaceLocation.workDirectory(
          widget.chat.roleIdFor(widget.role),
        );
        final dir = await root.createTemp('work-');
        _attached.add(WorkspaceLocation.internal(dir.path, workspaceLeaf(dir)));
      }
      if (!mounted) return;
      final edited = widget.editing?.updated(
        title: title,
        directories: _attached,
      );
      if (edited != null) await widget.chat.updateWorkFolder(edited);
      final result =
          edited ??
          await widget.chat.addWorkFolder(
            widget.role,
            _attached.first,
            title: title,
            extra: _attached.skip(1).toList(),
          );
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      _fail(e is StateError ? e.message : '无法保存工作区');
    }
  }

  void _attach(WorkspaceLocation location) {
    if (_attached.any((d) => d.path == location.path && d.uri == location.uri))
      return _fail('此文件夹已添加');
    setState(() {
      error = null;
      _attached.add(location);
      _trail.clear();
      _listing = null;
    });
  }

  Future<void> _pick(bool device) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (device) {
        final picked = await WorkspaceLocation.pickExternal();
        if (mounted && picked != null) _attach(picked);
      } else {
        final root = await WorkspaceLocation.workDirectory(
          widget.chat.roleIdFor(widget.role),
        );
        if (mounted) _browse(root);
      }
    } on PlatformException catch (e) {
      _fail(e.message ?? '无法选择目录');
    } catch (_) {
      _fail('无法打开文件夹');
    } finally {
      if (mounted && busy) setState(() => busy = false);
    }
  }

  Future<List<Directory>> _list(Directory dir, bool root) async {
    final folders = await listWorkspaceFiles(
      dir,
      atRoot: root,
    ).where((e) => e is Directory).cast<Directory>().toList();
    if (root && folders.isEmpty && WorkspaceLocation.hasSystemPicker) {
      for (final name in ['spaces', 'themes', 'avatars', 'plugins']) {
        final folder = Directory('${dir.path}/$name');
        if (await FileSystemEntity.type(folder.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          folders.add(await folder.create());
        }
      }
      return folders;
    }
    return folders
      ..sort((a, b) => workspaceLeaf(a).compareTo(workspaceLeaf(b)));
  }

  void _browse(Directory dir) => setState(() {
    error = null;
    _trail.add(dir);
    _listing = _list(dir, _trail.length == 1);
  });
  void _back([int? index]) {
    if (index == _trail.length - 1) return;
    setState(() {
      error = null;
      _trail.length = index == null ? _trail.length - 1 : index + 1;
      _listing = _trail.isEmpty ? null : _list(_trail.last, _trail.length == 1);
    });
  }

  Future<void> _create() async {
    final parent = _trail.last;
    final name = await _dialog(context, '新建文件夹', hint: uiLabel(context, '输入文件夹名称'), action: '新建');
    if (!mounted || name == null) return;
    if (name.startsWith('.') ||
        RegExp(r'[/\\\x00-\x1f]').hasMatch(name) ||
        (_trail.length == 1 && isManagedWorkspaceName(name)))
      return _fail('请使用有效的文件夹名称');
    try {
      final dir = Directory('${parent.path}/$name');
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.notFound)
        return _fail('同名文件夹或文件已存在');
      await dir.create();
      if (mounted && _trail.lastOrNull == parent) _browse(dir);
    } catch (_) {
      _fail('无法新建文件夹');
    }
  }

  Future<void> _rename() async {
    final name = await _dialog(
      context,
      '重命名工作区',
      initial: _name.text,
      hint: uiLabel(context, '输入新的工作区名称'),
      action: '保存',
    );
    if (mounted && name != null) setState(() => _name.text = name);
  }

  Widget _group(CompanionColors c, List<Widget> rows) => Material(
    color: c.surface,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0)
            Divider(
              height: .5,
              thickness: .5,
              indent: 16,
              endIndent: 16,
              color: c.line,
            ),
          row,
        ],
      ],
    ),
  );
  Widget _row(
    CompanionColors c,
    String icon,
    String text,
    VoidCallback tap, {
    bool source = false,
    bool attached = false,
    bool selected = false,
  }) => InkWell(
    onTap: busy || attached ? null : tap,
    child: Container(
      height: source
          ? 64
          : attached
          ? 46
          : 50,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        spacing: 12,
        children: [
          if (source)
            CircleAvatar(
              radius: 18,
              backgroundColor: c.bg,
              child: companionIcon(icon, 18, c.fg),
            )
          else
            companionIcon(icon, 18, c.fg),
          Expanded(
            child: Text(
              uiLabel(context, text),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: c.fg,
              ),
            ),
          ),
          if (selected) companionIcon('check', 16, c.fg),
          if (attached)
            IconButton(
              tooltip: uiLabel(context, '移除文件夹'),
              onPressed: busy ? null : tap,
              icon: companionIcon('close', 14, c.muted),
            )
          else
            companionIcon('chevR', 15, c.muted),
        ],
      ),
    ),
  );
  Widget _round(
    CompanionColors c,
    String icon,
    String label,
    VoidCallback tap,
  ) => CompanionPress(
    label: uiLabel(context, label),
    tap: tap,
    child: Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: c.surface),
      child: companionIcon(icon, 18, c.fg),
    ),
  );
  Widget _header(CompanionColors c, String text) => Expanded(
    child: Text(
      uiLabel(context, text),
      textAlign: TextAlign.center,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.fg),
    ),
  );
  List<Widget> _main(CompanionColors c) => [
    const SizedBox(height: 26),
    if (editing)
      Row(
        children: [
          const SizedBox(width: 34),
          _header(c, _name.text),
          _round(c, 'pencil', '重命名工作区', _rename),
        ],
      )
    else ...[
      Row(children: [_header(c, '添加工作区')]),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              uiLabel(context, '工作区名称'),
              style: TextStyle(
                fontSize: 12,
                color: c.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _name,
              autofocus: true,
              readOnly: busy,
              onSubmitted: (_) => _save(),
              style: TextStyle(fontSize: 15, color: c.fg),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: uiLabel(context, '输入工作区名称'),
                hintStyle: TextStyle(color: c.muted),
              ),
            ),
          ],
        ),
      ),
    ],
    Padding(
      padding: const EdgeInsets.fromLTRB(6, 15, 6, 10),
      child: Text(
        uiLabel(context, '文件夹'),
        style: TextStyle(
          color: c.muted,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
    if (_attached.isNotEmpty) ...[
      _group(c, [
        for (final dir in _attached)
          _row(
            c,
            dir.uri == null ? 'folder' : 'phoneDevice',
            dir.label,
            () => setState(() => _attached.remove(dir)),
            attached: true,
          ),
      ]),
      const SizedBox(height: 10),
    ],
    _group(c, [
      _row(c, 'folder', '选择应用内目录', () => _pick(false), source: true),
      _row(c, 'phoneDevice', '从手机选择文件夹', () => _pick(true), source: true),
    ]),
  ];
  List<Widget> _picker(CompanionColors c) => [
    const SizedBox(height: 22),
    Row(
      children: [
        _round(c, 'back', '返回上一级', _back),
        _header(c, '选择应用内目录'),
        _round(c, 'folderPlus', '新建文件夹', _create),
      ],
    ),
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          key: ValueKey(_trail.last.path),
          scrollDirection: Axis.horizontal,
          reverse: true,
          child: Row(
            children: [
              for (final (i, dir) in _trail.indexed) ...[
                if (i > 0) companionIcon('chevR', 12, c.muted),
                TextButton(
                  onPressed: () => _back(i),
                  style: TextButton.styleFrom(
                    foregroundColor: i == _trail.length - 1 ? c.fg : c.muted,
                    minimumSize: const Size(20, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    i == 0 ? 'Relink 应用目录' : workspaceLeaf(dir),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    FutureBuilder<List<Directory>>(
      future: _listing,
      builder: (_, snap) {
        if (snap.hasError) return Center(child: Text(uiLabel(context, '无法读取目录')));
        if (snap.connectionState != ConnectionState.done)
          return const SizedBox(height: 60);
        if (snap.requireData.isEmpty)
          return Padding(
            padding: const EdgeInsets.all(18),
            child: Center(
              child: Text(uiLabel(context, '暂无子文件夹'), style: TextStyle(color: c.muted)),
            ),
          );
        final attached = {for (final item in _attached) item.path};
        return _group(c, [
          for (final dir in snap.requireData)
            _row(
              c,
              'folder',
              workspaceLeaf(dir),
              () => _browse(dir),
              selected: attached.contains(dir.path),
            ),
        ]);
      },
    ),
  ];
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final picking = _trail.isNotEmpty;
    return PopScope(
      canPop: !picking && !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && picking) _back();
      },
      child: _KeyboardInset(
        ownsInput: !picking && !editing,
        child: SafeArea(
          maintainBottomViewPadding: picking || editing,
          top: false,
          minimum: const EdgeInsets.only(bottom: 26),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 6,
                    decoration: BoxDecoration(
                      color: c.subtle,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    key: ValueKey(picking),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: picking ? _picker(c) : _main(c),
                    ),
                  ),
                ),
                if (error != null)
                  Text(uiLabel(context, error!), style: const TextStyle(color: Colors.red)),
                const SizedBox(height: 18),
                if (picking)
                  _button(
                    _trail.length == 1
                        ? '添加此目录'
                        : '添加「${workspaceLeaf(_trail.last)}」',
                    () => _attach(
                      WorkspaceLocation.internal(
                        _trail.last.path,
                        _trail.length == 1
                            ? 'Relink 应用目录'
                            : workspaceLeaf(_trail.last),
                      ),
                    ),
                    primary: true,
                  )
                else if (editing)
                  _button('完成', busy ? null : _save)
                else
                  Row(
                    spacing: 10,
                    children: [
                      Expanded(
                        child: _button(
                          '取消',
                          busy ? null : () => Navigator.pop(context),
                        ),
                      ),
                      Expanded(
                        child: _button(
                          '添加',
                          busy ? null : _save,
                          primary: true,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Only the padding observes keyboard animation frames. Reuse the directory
// listing and the same name editor, including its selection.
class _KeyboardInset extends StatelessWidget {
  const _KeyboardInset({required this.child, required this.ownsInput});
  final bool ownsInput;
  final Widget child;
  @override
  Widget build(BuildContext context) => !ownsInput
      ? child
      : Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: child,
        );
}

const spaceWorkTemplate = (
  '搭建交互空间',
  '雨夜小屋、纪念日倒计时或听歌房间',
  '帮我创建一个互动空间，做好后发布到资源库。我想要',
);

const workTemplates = [
  spaceWorkTemplate,
  ('制作动态虚拟形象', '待机、思考或工作循环动图与视频', '请根据我提供的形象素材制作循环动画，保存在当前工作区。动作要求是'),
  ('定制主题美化与互动卡片', '自定义气泡配色、红包或双人画板卡片', '请在当前工作区制作主题或互动卡片。具体要求是'),
  ('接入第三方生图 / 视频接口', '粘贴接口文档自动编写调用脚本', '请根据以下接口文档，在当前工作区编写生成脚本。凭据从环境变量读取。\n'),
];

Future<int?> chooseWorkTemplate(BuildContext context) {
  final c = CompanionColors(context);
  return companionSheet<int>(
    context,
    '创造模板',
    Builder(
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: c.surface,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, item) in workTemplates.indexed) ...[
                  if (i > 0)
                    Divider(
                      height: .5,
                      indent: 16,
                      endIndent: 16,
                      color: c.line,
                    ),
                  ListTile(
                    onTap: () => Navigator.pop(ctx, i),
                    title: Text(
                      item.$1,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: c.fg,
                      ),
                    ),
                    subtitle: Text(
                      item.$2,
                      style: TextStyle(fontSize: 12, color: c.muted),
                    ),
                    trailing: companionIcon('chevR', 15, c.muted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          _button('取消', () => Navigator.pop(ctx)),
        ],
      ),
    ),
  );
}

Future<WorkFolder?> chooseWorkFolder(
  BuildContext context,
  ChatState chat,
  String role,
) async {
  final folders = chat.foldersFor(role).toList();
  if (folders.length <= 1) return chat.defaultFolderFor(role);
  final c = CompanionColors(context);
  final id = await companionSheet<String>(
    context,
    '选择工作区',
    Builder(
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final f in folders)
            ListTile(
              leading: companionIcon('folder', 18, c.fg),
              title: Text(f.name),
              onTap: () => Navigator.pop(ctx, f.id),
            ),
          ListTile(
            leading: companionIcon('folderPlus', 18, c.fg),
            title: Text(uiLabel(context, '添加工作区')),
            onTap: () => Navigator.pop(ctx, ''),
          ),
        ],
      ),
    ),
  );
  if (id == null || !context.mounted) return null;
  if (id.isEmpty) return addWorkFolderSheet(context, chat, role);
  return folders.firstWhere((f) => f.id == id);
}
