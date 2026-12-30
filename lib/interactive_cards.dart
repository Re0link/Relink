import 'app_language.dart';
import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'relink_dialog.dart';
import 'app_branding.dart';
import 'chat_state.dart';
import 'co_draw.dart';
import 'co_draw_data.dart';
import 'controls.dart';
import 'design_widgets.dart' show RoleAvatar, designNotice;
import 'dsh_remote.dart';
import 'library_chrome.dart';
import 'library_icons.dart';
import 'library_search.dart';
import 'red_packet_action.dart';
import 'rich_message.dart';
import 'rich_message_html.dart';
import 'rich_message_widgets.dart' show openInteractiveTemplatePreview;
import 'role_catalog.dart' show ChatRole;
import 'state_providers.dart';

part 'interactive_card_design.dart';
part 'interactive_card_editor.dart';

const _plaza = [
  RichTemplate(
    id: 'redpacket',
    name: '红包',
    description: '节日、发零花钱或哄对方开心时发红包',
    style: defaultRedPacketStyle,
    action: RichCardAction.redPacket,
    example: '买杯热奶茶，别冻着',
    pendingStatus: '正在包红包',
  ),
  RichTemplate(
    id: 'draw',
    name: '一起画画',
    description: '闲聊解闷时发起涂鸦接龙，在同一张画板上共创',
    style: defaultDrawStyle,
    action: RichCardAction.coDraw,
    example: '先画了只小猫，你帮它添点什么？',
    pendingStatus: '正在画小涂鸦',
  ),
];

class InteractiveCardsDestination extends StatelessWidget {
  const InteractiveCardsDestination({super.key, required this.chat});

  final ChatState chat;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.dshStatus,
    builder: (context, _, _) => _InteractiveCardsPage(
      key: ObjectKey(chat.dshConnection),
      chat: chat,
      remote: chat.dshConnection,
    ),
  );
}

enum _TemplateChoice { import, blank }

enum _LibraryTab { plaza, installed }

enum _TemplateMenu { edit, share, delete }

class _InteractiveCardsPage extends StatefulWidget {
  const _InteractiveCardsPage({
    super.key,
    required this.chat,
    required this.remote,
  });

  final ChatState chat;
  final DshRemote? remote;

  @override
  State<_InteractiveCardsPage> createState() => _InteractiveCardsPageState();
}

class _InteractiveCardsPageState extends State<_InteractiveCardsPage> {
  final _query = ValueNotifier('');
  final _claimed = ValueNotifier<DateTime?>(null);
  final _drawTrial = ValueNotifier<CoDrawBoard>(coDrawSample);
  final _demoRelay = coDrawDemoRelay();
  final _tab = ValueNotifier(_LibraryTab.installed);
  final _templates = ValueNotifier<List<RichTemplate>>(const []);
  late final _galleryChanges = Listenable.merge([_query, _templates, _tab]);
  final _tiles = Expando<Widget>();
  final _saving = <String>{};
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _query.dispose();
    _claimed.dispose();
    _drawTrial.dispose();
    _tab.dispose();
    _templates.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final remote = widget.remote;
    if (remote == null) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final settings = await remote.richMessageSettings();
      if (!mounted) return;
      final data = settings['templates'] as List? ?? const [];
      _templates.value = data
          .map(RichTemplate.read)
          .nonNulls
          .toList(growable: false);
    } on Exception {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _choose(BuildContext anchor) async {
    final choice = await showLibraryMenu(context, anchor, const [
      (_TemplateChoice.import, LibraryGlyph.importIcon, '导入模板'),
      (_TemplateChoice.blank, LibraryGlyph.code, '自己新建'),
    ]);
    if (!mounted) return;
    switch (choice) {
      case _TemplateChoice.import:
        await _import();
      case _TemplateChoice.blank:
        await _edit();
      case null:
        break;
    }
  }

  Future<void> _add(RichTemplate template, bool added) async {
    if (added) {
      _tab.value = _LibraryTab.installed;
      return;
    }
    final remote = widget.remote;
    if (remote == null || !_saving.add(template.id)) return;
    try {
      final result = RichTemplate.read(
        await remote.addRichCardTemplate(template.id),
      );
      if (result == null) throw const FormatException();
      if (mounted && !_templates.value.any((entry) => entry.id == result.id)) {
        _templates.value = [..._templates.value, result];
        designNotice(context, '已安装「${result.name}」');
      }
    } on Exception {
      if (mounted) designNotice(context, '无法添加模板');
    } finally {
      _saving.remove(template.id);
    }
  }

  Future<void> _edit([
    RichTemplate? template,
    ({
      String name,
      String description,
      String html,
      RichCardAction action,
      String pendingStatus,
    })?
    imported,
  ]) async {
    final remote = widget.remote;
    if (remote == null) {
      designNotice(context, '连接 DSH 后可保存模板');
      return;
    }
    final saved = await Navigator.of(context).push(
      libraryRoute<RichTemplate>(
        context,
        (_) => _InteractiveTemplateEditor(
          library: RichTemplateLibrary.of(remote),
          template: template,
          imported: imported,
        ),
      ),
    );
    if (mounted && saved != null) {
      final templates = _templates.value;
      final index = templates.indexWhere((entry) => entry.id == saved.id);
      _templates.value = index == -1
          ? [...templates, saved]
          : ([...templates]..[index] = saved);
    }
  }

  Future<void> _import() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: uiLabel(context, '互动卡片模板'),
            extensions: ['html', 'htm', 'json'],
            mimeTypes: ['text/html', 'application/json'],
            uniformTypeIdentifiers: ['public.html', 'public.json'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      if (await file.length() > maxRichHtmlBytes + 8192)
        throw const FormatException();
      final content = await file.readAsString();
      if (!mounted) return;
      final name = file.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
      if (file.name.toLowerCase().endsWith('.json')) {
        final data = jsonDecode(content);
        if (data case {'html': final String html, 'name': final String name}) {
          await _edit(null, (
            html: html,
            name: name,
            description: data['description'] as String? ?? '',
            action:
                RichCardAction.read(data['action'] as String? ?? 'none') ??
                (throw const FormatException()),
            pendingStatus: data['pendingStatus'] as String? ?? '',
          ));
        } else {
          throw const FormatException();
        }
      } else if (mounted) {
        await _edit(null, (
          html: content,
          name: name,
          description: '',
          action: RichCardAction.none,
          pendingStatus: '',
        ));
      }
    } on Exception {
      if (mounted) designNotice(context, '无法读取模板文件');
    }
  }

  Future<void> _tryCard(RichTemplate template) async {
    switch ((template.id, template.customized)) {
      case ('redpacket', false):
        await _redPacketTrial(context, widget.chat, template, _claimed);
      case ('draw', false):
        final chat = widget.chat;
        final role = _trialPartner(chat);
        final board = await showCoDrawRoom(
          context,
          board: _drawTrial.value,
          partnerName: role?.name ?? 'TA',
          partner: (size) => _CardPartnerAvatar(chat, role, size),
          mine: (size) => _CardAvatar(chat, size),
          relay: _demoRelay,
        );
        if (mounted && board != null) _drawTrial.value = board;
      default:
        final remote = widget.remote;
        final source = template.style != null || remote == null
            ? template
            : await RichTemplateLibrary.of(remote).load(template.id);
        if (!mounted) return;
        if (source?.style case final style?) {
          await openInteractiveTemplatePreview(
            context,
            template: source!,
            style: style,
          );
        } else {
          designNotice(context, '无法读取模板预览');
        }
    }
  }

  Future<void> _menu(RichTemplate template, BuildContext anchor) async {
    final choice = await showLibraryMenu(context, anchor, const [
      (_TemplateMenu.edit, LibraryGlyph.edit, '编辑模板'),
      (_TemplateMenu.share, LibraryGlyph.share, '导出分享'),
      (_TemplateMenu.delete, LibraryGlyph.trash, '删除'),
    ], destructive: _TemplateMenu.delete);
    if (!mounted) return;
    if (choice == _TemplateMenu.edit) {
      await _edit(template);
    } else if (choice == _TemplateMenu.share) {
      await _share(template);
    } else if (choice == _TemplateMenu.delete) {
      await _delete(template);
    }
  }

  Future<void> _share(RichTemplate template) async {
    try {
      final remote = widget.remote;
      final source = template.style != null || remote == null
          ? template
          : await RichTemplateLibrary.of(remote).load(template.id);
      if (source?.style case final style?) {
        final data = utf8.encode(
          jsonEncode({
            'name': source!.name,
            'description': source.description,
            'html': style.html,
            'action': source.action.id,
            'pendingStatus': source.pendingStatus,
          }),
        );
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(data, mimeType: 'application/json')],
            fileNameOverrides: ['互动卡片模板.json'],
          ),
        );
      } else if (mounted) {
        designNotice(context, '无法读取模板源码');
      }
    } on Exception {
      if (mounted) designNotice(context, '无法导出模板');
    }
  }

  Future<void> _delete(RichTemplate template) async {
    final remote = widget.remote;
    if (remote == null) return;
    final confirmed = await confirmRelink(
      context,
      title: '删除「${template.name}」？',
      action: '删除',
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    try {
      await remote.hideRichCardTemplate(template.id);
      if (mounted) {
        _templates.value = _templates.value
            .where((item) => item.id != template.id)
            .toList();
      }
    } on Exception {
      if (mounted) designNotice(context, '无法删除模板');
    }
  }

  Future<void> _toggle(RichTemplate template) async {
    final remote = widget.remote;
    if (remote == null || !_saving.add(template.id)) return;
    try {
      final active = !template.active;
      await remote.setRichCardTemplateActive(template.id, active);
      if (mounted) {
        final templates = _templates.value;
        final index = templates.indexWhere((item) => item.id == template.id);
        if (index >= 0) {
          _templates.value = [...templates]
            ..[index] = templates[index].withActive(active);
        }
      }
    } on Exception {
      if (mounted) designNotice(context, '无法更新卡片开关');
    } finally {
      _saving.remove(template.id);
    }
  }

  Widget _tile(RichTemplate item) => _tiles[item] ??= Padding(
    key: ValueKey(item.id),
    padding: const EdgeInsets.only(bottom: 13),
    child: _Showcase(
      template: item,
      preview: _previewCard(item, plaza: false),
      onEdit: () => _edit(item),
      onMenu: (anchor) => _menu(item, anchor),
      onToggle: widget.remote == null ? null : () => _toggle(item),
    ),
  );

  Widget _previewCard(RichTemplate item, {required bool plaza}) {
    if (item.id == 'draw' && !item.customized) {
      final chat = widget.chat;
      return ValueListenableBuilder(
        valueListenable: _drawTrial,
        builder: (_, board, _) => CoDrawCard(
          board: board,
          plaza: plaza,
          onTap: () => _tryCard(item),
          partner: _CardPartnerAvatar(chat, _trialPartner(chat), 20),
          mine: _CardAvatar(chat, 20),
        ),
      );
    }
    return item.id == 'redpacket' && !item.customized
        ? ValueListenableBuilder(
            valueListenable: _claimed,
            builder: (_, value, _) => _RedPacketCard(
              title: item.example,
              claimed: value != null,
              onTap: () => _tryCard(item),
            ),
          )
        : _cardSample(item, onTap: () => _tryCard(item));
  }

  Widget _gallery(LibraryColors c) {
    final query = _query.value;
    final installed = _tab.value == _LibraryTab.installed;
    final source = installed ? _templates.value : _plaza;
    final entries = query.isEmpty
        ? source
        : source
              .where(
                (template) =>
                    template.name.toLowerCase().contains(query) ||
                    template.description.toLowerCase().contains(query),
              )
              .toList(growable: false);
    final failed = installed && _failed;
    if (entries.isEmpty && !_loading && !failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            uiLabel(context, query.isEmpty ? '还没安装互动卡片，去「模板」挑一张吧' : '未找到模板'),
            textAlign: TextAlign.center,
            style: c.text(13.5, FontWeight.w400, c.muted),
          ),
        ),
      );
    }
    final added = installed
        ? const <String>{}
        : {for (final template in _templates.value) template.id};
    final positions = {
      for (final (index, entry) in entries.indexed) ValueKey(entry.id): index,
    };
    return ListView.builder(
      key: PageStorageKey(_tab.value),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      findChildIndexCallback: (key) => positions[key],
      itemCount: entries.length + (failed ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == entries.length) {
          return TextButton(onPressed: _load, child: Text(uiLabel(context, '读取模板失败 · 重试')));
        }
        final template = entries[index];
        if (installed) return _tile(template);
        final present = added.contains(template.id);
        return Padding(
          key: ValueKey(template.id),
          padding: const EdgeInsets.only(bottom: 13),
          child: _Showcase(
            template: template,
            preview: _previewCard(template, plaza: true),
            plazaAdded: present,
            onAdd: widget.remote == null ? null : () => _add(template, present),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    return Scaffold(
      backgroundColor: c.page,
      body: SafeArea(
        child: Column(
          children: [
            LibrarySearchHeader(
              title: '互动卡片',
              hint: uiLabel(context, '搜索模板…'),
              cards: true,
              onQueryChanged: (value) => _query.value = value,
              actions: [
                Builder(
                  builder: (anchor) => LibraryIconButton(
                    LibraryGlyph.plusBox,
                    '添加模板',
                    onTap: () => _choose(anchor),
                  ),
                ),
              ],
              tabs: ValueListenableBuilder(
                valueListenable: _tab,
                builder: (context, tab, _) => _CardLibraryTabs(
                  tab: tab,
                  change: (value) => _tab.value = value,
                ),
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: _galleryChanges,
                builder: (_, _) => _gallery(c),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
