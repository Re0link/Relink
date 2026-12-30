import 'app_language.dart';
import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'relink_dialog.dart';
import 'plugin_web_surface.dart';
import 'companion_chrome.dart';
import 'controls.dart';
import 'space_icon.dart';
import 'design_widgets.dart';
import 'lobby_tab.dart';
import 'space_library.dart';

Future<void> exportSpace(String html) => SharePlus.instance.share(
  ShareParams(
    files: [XFile.fromData(utf8.encode(html), mimeType: 'text/html')],
    fileNameOverrides: ['空间.html'],
  ),
);

class SpaceScreen extends StatefulWidget {
  const SpaceScreen({
    super.key,
    required this.id,
    required this.library,
    required this.onExit,
    this.onDrawer,
  });
  final String id;
  final SpaceLibrary library;
  final VoidCallback onExit;
  final VoidCallback? onDrawer;

  @override
  State<SpaceScreen> createState() => _SpaceScreenState();
}

class _SpaceScreenState extends State<SpaceScreen> {
  late Widget _page;

  @override
  void initState() {
    super.initState();
    _bindDocument();
  }

  @override
  void didUpdateWidget(SpaceScreen old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id ||
        old.library != widget.library ||
        (old.onDrawer == null) != (widget.onDrawer == null))
      _bindDocument();
  }

  // Sidebar and parent refreshes keep the live document and its navigation.
  // Only a new publication resets custom controls. See "space stays full screen".
  void _bindDocument() {
    _page = ValueListenableBuilder<int>(
      valueListenable: widget.library.version(widget.id),
      builder: (_, version, _) => SpacePage(
        key: ValueKey((widget.library, widget.id, version)),
        id: widget.id,
        library: widget.library,
        onExit: () => widget.onExit(),
        onDrawer: widget.onDrawer == null
            ? null
            : () => widget.onDrawer?.call(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CompanionColors(context).bg,
    body: SizedBox.expand(child: _page),
  );
}

class SpacePage extends StatefulWidget {
  const SpacePage({
    super.key,
    required this.id,
    required this.library,
    required this.onExit,
    this.onDrawer,
  }) : preview = null;
  const SpacePage.preview(String html, {super.key})
    : id = 'preview',
      preview = html,
      library = null,
      onDrawer = null,
      onExit = null;
  final String id;
  final String? preview;
  final SpaceLibrary? library;
  final VoidCallback? onExit, onDrawer;
  @override
  State<SpacePage> createState() => SpacePageState();
}

class SpacePageState extends State<SpacePage> {
  final _customNavigation = ValueNotifier(false);
  bool _failed = false;
  Object? _sample;
  late final Future<String> _document = widget.preview == null
      ? widget.library!.source(widget.id)
      : Future.value(widget.preview!);

  @override
  void dispose() {
    _customNavigation.dispose();
    super.dispose();
  }

  Future<Object?> request(String method, Map<String, dynamic> args) async {
    if (!mounted || _failed) return null;
    if (method == 'ready') {
      return {
        'dark': context.dark,
        'preview': widget.preview != null,
        'canOpenSidebar': widget.onDrawer != null,
      };
    }
    if (widget.preview != null) {
      if (method == 'load') return _sample;
      if (method == 'save') {
        _sample = args['value'];
        return null;
      }
      return false;
    }
    switch (method) {
      case 'load':
        return widget.library!.load(widget.id);
      case 'save':
        await widget.library!.save(widget.id, args['value']);
        return null;
      case 'setNavigation':
        final mode = args['mode'];
        if (mode != 'custom' && mode != 'default')
          throw ArgumentError.value(mode);
        _customNavigation.value = mode == 'custom';
        return true;
      case 'openSidebar':
      case 'exit':
        final action = method == 'exit' ? widget.onExit : widget.onDrawer;
        if (action == null || ModalRoute.isCurrentOf(context) != true)
          return false;
        action();
        return true;
      default:
        throw UnsupportedError(method);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview != null;
    final safe = MediaQuery.viewPaddingOf(context);
    final page = _failed
        ? Center(child: Text(uiLabel(context, '网页无法加载')))
        : !Platform.isAndroid
        ? Center(child: Text(uiLabel(context, '空间需要 Android WebView')))
        : PluginWebSurface(
            safeArea: preview ? null : safe,
            document: _document,
            sdkAsset: 'assets/spaces/sdk.js',
            onRequest: request,
            onFailure: () {
              if (mounted) setState(() => _failed = true);
            },
          );
    if (preview) return page;
    final drawer = widget.onDrawer;
    return Stack(
      fit: StackFit.expand,
      children: [
        page,
        Positioned(
          top: safe.top + 14,
          left: safe.left + 16,
          child: ValueListenableBuilder<bool>(
            valueListenable: _customNavigation,
            builder: (_, custom, child) =>
                custom && !_failed ? const SizedBox.shrink() : child!,
            child: drawer != null
                ? companionButton(context, 'menu', '侧边栏', drawer)
                : Tooltip(
                    message: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    child: companionButton(
                      context,
                      'back',
                      '返回',
                      widget.onExit!,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class SpaceMenu {
  const SpaceMenu({required this.tab, required this.library});
  final LobbyTab tab;
  final SpaceLibrary library;

  Future<void> manage(BuildContext context, String action) async {
    final id = tab.spaceId!;
    try {
      switch (action) {
        case 'add':
          await library.setSidebar(id, true);
        case 'hide':
          await library.setSidebar(id, false);
        case 'rename':
          final name = await confirmResourceEdit(
            context,
            tab.label,
            space: true,
            delete: false,
          );
          if (name != null) await library.rename(id, name);
        case 'delete':
          if (await confirmResourceEdit(
                context,
                tab.label,
                space: true,
                delete: true,
              ) !=
              null)
            await library.remove(id);
        case 'export':
          await exportSpace(await library.source(id));
        case 'icon':
          final icon = await pickSpaceIcon(
            context,
            tab.icon,
            library.originalIcon(id),
          );
          if (icon != null && icon != tab.icon)
            await library.changeIcon(id, icon);
      }
    } catch (e) {
      if (context.mounted)
        designNotice(context, e is FormatException ? e.message : '操作未完成，请重试');
    }
  }

  Future<void> show(BuildContext context, {Rect? anchorRect}) async {
    final action = await companionMenu(
      context,
      [
        ('rename', 'pencil', '重命名'),
        ('icon', 'sticker', '更改图标'),
        if (library.isInSidebar(tab.spaceId!))
          ('hide', 'chatDrawer', '移出侧边栏')
        else
          ('add', 'chatDrawer', '移至侧边栏'),
        ('export', 'share', '导出网页'),
        ('delete', 'trash', '删除'),
      ],
      anchorRect: anchorRect,
      separateBefore: {'delete'},
    );
    if (action != null && context.mounted) await manage(context, action);
  }
}

Future<String?> confirmResourceEdit(
  BuildContext context,
  String initial, {
  required bool space,
  required bool delete,
}) async {
  if (delete) {
    final confirmed = await confirmRelink(
      context,
      title: '删除「$initial」？',
      detail: space ? '空间与存档将一起删除。' : '文件将从资源库删除。',
      action: '删除',
      destructive: true,
    );
    return confirmed ? initial.trim() : null;
  }
  var name = initial;
  return showRelinkDialog<String>(
    context: context,
    builder: (ctx) {
      final c = CompanionColors(ctx);
      void finish() => Navigator.pop(ctx, name.trim());
      return RelinkDialog(
        title: '重命名',
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          maxLength: space ? 48 : null,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => finish(),
          onChanged: (v) => name = v,
          decoration: InputDecoration(
            filled: true,
            fillColor: c.surface,
            counterText: '',
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 15,
            ),
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        actions: [
          RelinkDialogAction('取消', () => Navigator.pop(ctx)),
          RelinkDialogAction('保存', finish),
        ],
      );
    },
  );
}
