import 'app_language.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'font_library.dart';
import 'reply_mode_segment.dart';
import 'settings.dart' show SettingsTopBar, SettingsSection;

class FontSettings extends StatefulWidget {
  const FontSettings(this.fonts, {super.key});
  final FontLibrary fonts;
  @override
  State<FontSettings> createState() => _FontSettingsState();
}

class _FontSettingsState extends State<FontSettings> {
  FontLibrary get fonts => widget.fonts;
  bool _interface = true;
  String? _busy;
  String get _target => _interface
      ? 'ui'
      : fonts.chat.value.repliesOnly
      ? 'reply'
      : 'chat';

  Future<void> _run(String id, Future<void> Function() action) async {
    if (_busy != null) return;
    setState(() => _busy = id);
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) designNotice(context, e.message);
    } catch (_) {
      if (mounted)
        designNotice(
          context,
          fontDownloads.containsKey(id) ? '下载失败，请检查网络后重试' : '未能保存字体，请重试',
        );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _import() async {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: uiLabel(context, '字体'),
          extensions: ['ttf', 'otf'],
          mimeTypes: [
            'font/ttf',
            'font/otf',
            'application/x-font-ttf',
            'application/x-font-opentype',
            'application/octet-stream',
            'application/font-sfnt',
          ],
          uniformTypeIdentifiers: ['public.font'],
        ),
      ],
    );
    if (file == null || !mounted) return;
    await fonts.importFile(
      file.name,
      file.openRead(),
      target: _target,
      active: () => mounted,
    );
  }

  Future<void> _remove(String id) async {
    final ok = await confirmRelink(
      context,
      title: '移除「${fonts.name(id)}」？',
      action: '移除',
      destructive: true,
    );
    if (ok == true && mounted) await _run(id, () => fonts.remove(id));
  }

  Widget _indicator() => const SizedBox.square(
    dimension: 18,
    child: CircularProgressIndicator(strokeWidth: 2, color: accent),
  );

  Widget _installed(String id, String name, String selected) {
    final removable = id != 'system' && id != 'inherit' && id != 'happy';
    return Semantics(
      checked: selected == id,
      inMutuallyExclusiveGroup: true,
      child: ListTile(
        minTileHeight: 56,
        title: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: fonts.preview(id),
            fontSize: 16,
            color: context.foreground,
          ),
        ),
        onTap: () => _run(
          id,
          () => _interface ? fonts.select(ui: id) : fonts.select(chat: id),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_busy == id)
              _indicator()
            else if (selected == id)
              const Icon(Icons.check_rounded, color: accent, size: 22),
            if (removable)
              IconButton(
                tooltip: uiLabel(context, '移除{0}', [name]),
                onPressed: () => _remove(id),
                icon: Icon(
                  Icons.remove_circle_outline_rounded,
                  color: context.secondaryText,
                  size: 19,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _preview(ChatFont chat) {
    Widget bubble(bool user, String text) {
      final family = chat.id == 'inherit' || user && chat.repliesOnly
          ? null
          : FontLibrary.family(chat.id);
      return Align(
        alignment: user ? Alignment.centerRight : Alignment.centerLeft,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: user ? accent : context.settings,
            borderRadius: BorderRadius.circular(17),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Text(
              uiLabel(context, text),
              style: TextStyle(
                fontFamily: family,
                fontSize: 16,
                height: 1.42,
                color: user ? Colors.white : context.foreground,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        spacing: 10,
        children: [
          if (_interface)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  uiLabel(context, '消息'),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
                Text(
                  uiLabel(context, '今天 16:50'),
                  style: TextStyle(fontSize: 13, color: context.secondaryText),
                ),
              ],
            ),
          bubble(true, '傍晚去散步吗？'),
          bubble(false, '好呀，等你一起看晚霞。'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.settings,
    body: SafeArea(
      child: Column(
        children: [
          SettingsTopBar(
            '字体',
            trailing: RoundAction(
              'plus',
              '导入字体',
              _busy == null ? () => _run('import', _import) : null,
              style: RoundStyle.floating,
              iconSize: 20,
              glyphBuilder: (_, color) => _busy == 'import'
                  ? _indicator()
                  : Icon(Icons.add_rounded, color: color, size: 24),
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: fonts,
              builder: (context, _) {
                final installed = fonts.installed;
                final chat = fonts.chat.value;
                final selected = _interface ? fonts.ui.value : chat.id;
                final cloud = fontDownloads.entries.where(
                  (e) => !installed.containsKey(e.key),
                );
                return IgnorePointer(
                  ignoring: _busy != null,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    children: [
                      SettingsSegment<bool>(
                        options: const [true, false],
                        label: (ui) => ui ? '界面字体' : '聊天字体',
                        value: _interface,
                        onChanged: (value) =>
                            setState(() => _interface = value),
                      ),
                      const SizedBox(height: 10),
                      SettingsRows([
                        _preview(chat),
                        if (!_interface && chat.id != 'inherit')
                          ListTile(
                            title: Text(
                              uiLabel(context, '只换角色回复'),
                              style: TextStyle(fontSize: 16),
                            ),
                            trailing: RelinkToggle(
                              '只换角色回复',
                              value: chat.repliesOnly,
                              onTap: () => _run(
                                'reply',
                                () => fonts.select(
                                  repliesOnly: !chat.repliesOnly,
                                ),
                              ),
                            ),
                          ),
                      ], rowRadius: 16),
                      const SizedBox(height: 20),
                      SettingsRows([
                        if (!_interface)
                          _installed('inherit', '跟随界面', selected),
                        for (final item in installed.entries)
                          _installed(item.key, item.value, selected),
                      ]),
                      if (cloud.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        SettingsSection('可下载', [
                          for (final entry in cloud)
                            ListTile(
                              title: Text(
                                entry.value.name,
                                style: TextStyle(
                                  fontSize: 16,
                                  color: context.foreground,
                                ),
                              ),
                              subtitle: Text(
                                '${entry.value.style} · ${entry.value.size}',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: context.secondaryText,
                                ),
                              ),
                              trailing: _busy == entry.key
                                  ? _indicator()
                                  : Icon(
                                      Icons.file_download_outlined,
                                      size: 22,
                                      color: context.foreground,
                                    ),
                              onTap: () => _run(
                                entry.key,
                                () => fonts.download(
                                  entry.key,
                                  target: _target,
                                  active: () => mounted,
                                ),
                              ),
                            ),
                        ]),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
