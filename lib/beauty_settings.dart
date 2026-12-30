import 'app_language.dart';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'chat_beauty.dart';
import 'chat_display.dart';
import 'beauty_import.dart';
import 'beauty_media.dart';
import 'companion_chrome.dart' show CompanionColors, companionIcon;
import 'composer_geometry.dart' show mistInputHeight;
import 'chat_mist.dart';
import 'chat_state.dart';
import 'composer.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'settings.dart' show SettingsTopBar;
import 'role_catalog.dart';

Widget creatorBeautyPreview(ChatState chat, Map<String, Object?> changes) {
  final children = <Widget>[];
  for (final entry in changes.entries) {
    final part = BeautyPart.values.byName(entry.key);
    final style = chat.beauty.styles(part)[entry.value];
    if (style == null) return Builder(builder:(context)=>Text(uiLabel(context, '样式已变更，请重新选择')));
    children.add(Text('${part.label} · ${style.name}'));
    children.add(switch (part) {
      BeautyPart.composer => _ComposerSample(style: style, compact: true),
      BeautyPart.frame => _PreviewAvatar(style: style, user: false, size: 44),
      _ => _PreviewBubble(
        style: style,
        user: part == BeautyPart.userBubble,
        text: '你好，今天过得怎么样？',
      ),
    });
  }
  return _BeautyPeople(
    chat: chat,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [Builder(builder:(context)=>Text(uiLabel(context, '应用到全部聊天，重置所选部件的调色。'))), ...children],
    ),
  );
}

class BeautySettings extends StatefulWidget {
  const BeautySettings({super.key, required this.chat});
  final ChatState chat;

  @override
  State<BeautySettings> createState() => _BeautySettingsState();
}

const _themeDefaults = <String, Map<BeautyPart, String>>{
  '默认': {},
  '日常': {BeautyPart.userBubble: 'mist', BeautyPart.replyBubble: 'cloud'},
  '浅樱': {BeautyPart.userBubble: 'blush', BeautyPart.replyBubble: 'apricot'},
};

class _BeautySettingsState extends State<BeautySettings> {
  final _scroll = ScrollController();
  final _draftBubble = ValueNotifier<({BeautyPart part, BubbleTuning tuning})?>(
    null,
  );
  bool _customColor = false;
  int _tab = 0;
  var _bubble = BeautyPart.userBubble;
  bool _busy = false;
  ChatBeauty get _beauty => widget.chat.beauty;

  Future<void> _change(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } on FormatException catch (error) {
      if (mounted) designNotice(context, error.message);
    } catch (_) {
      if (mounted) designNotice(context, '无法读取或保存美化包');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showPreview() => Navigator.of(context).push(
    pageRoute<void>(
      context,
      (_) => _BeautyPreviewPage(chat: widget.chat, beauty: _beauty),
    ),
  );

  void _switchTab(int index, {BeautyPart? target}) {
    setState(() {
      _tab = index;
      if (target != null && target != _bubble) {
        _bubble = target;
        _customColor = false;
      }
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _draftBubble.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _BeautyPeople(
    chat: widget.chat,
    child: Scaffold(
      backgroundColor: context.dark
          ? const Color(0xff151517)
          : const Color(0xfff2f2f5),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _beauty,
          builder: (context, _) => LayoutBuilder(
            builder: (context, bounds) => Column(
              children: [
                SettingsTopBar(
                  '美化',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final action in [
                        ('导入', _openPacks),
                        ('预览', _showPreview),
                      ])
                        TextButton(
                          onPressed: _busy ? null : action.$2,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            foregroundColor: context.secondaryText,
                          ),
                          child: Text(uiLabel(context, action.$1)),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: SizedBox(
                    height: (bounds.maxHeight - 190).clamp(136.0, 248.0),
                    child: _BeautyScene(
                      beauty: _beauty,
                      draftBubble: _draftBubble,
                      onBubble: (part) => _switchTab(2, target: part),
                      active: _tab == 2 ? _bubble : null,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    spacing: 22,
                    children: [
                      for (final (index, label) in [
                        '主题',
                        '输入框',
                        '气泡',
                        '头像框',
                      ].indexed)
                        _BeautyTab(
                          label,
                          active: _tab == index,
                          onTap: () => _switchTab(index),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: .5, color: context.outline),
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    children: [
                      switch (_tab) {
                        1 => _choices(BeautyPart.composer),
                        2 => _bubbleControls(_bubble),
                        3 => _choices(BeautyPart.frame),
                        _ => _themes(),
                      },
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _choices(BeautyPart part) => _BeautyGrid([
    for (final entry in _beauty.styles(part).entries)
      _BeautyCard(
        title: entry.value.name,
        active: _beauty.selected(part) == entry.key,
        onTap: _busy
            ? null
            : () => _change(() => _beauty.select({part: entry.key})),
        child: switch (part) {
          BeautyPart.composer => _BeautyBackdrop(
            child: Center(
              child: _ComposerSample(style: entry.value, compact: true),
            ),
          ),
          BeautyPart.frame => _PreviewAvatar(
            style: entry.value,
            user: false,
            size: 43,
          ),
          _ => _PreviewBubble(
            style: entry.value,
            user: part == BeautyPart.userBubble,
            text: '嗨～',
          ),
        },
      ),
  ]);

  Widget _bubbleControls(BeautyPart part) {
    final other = part == BeautyPart.userBubble
        ? BeautyPart.replyBubble
        : BeautyPart.userBubble;
    final saved = _beauty.tuning(part);
    final base = _beauty.style(part);
    final selected = _beauty.selected(part);
    final dark = context.dark;
    final ink = dark ? saved.inks.dark : saved.inks.light;
    void chooseInk(BubbleInk? value) {
      if (value == ink || _busy) return;
      final pending = _draftBubble.value;
      final current = pending?.part == part ? pending!.tuning : saved;
      _change(
        () => _beauty.adjustBubble(part, (
          hue: current.hue,
          light: current.light,
          opacity: current.opacity,
          inks: dark
              ? (light: current.inks.light, dark: value)
              : (light: value, dark: current.inks.dark),
        )),
      );
    }

    final imported = _beauty
        .styles(part)
        .entries
        .where((item) => item.key.contains('/'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Panel(
          radius: 20,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: ValueListenableBuilder(
              valueListenable: _draftBubble,
              child: _BubbleInkPicker(ink: ink, onChanged: chooseInk),
              builder: (context, draft, inkPicker) {
                final tuning = draft?.part == part ? draft!.tuning : saved;
                final live = draft?.part == part
                    ? _beauty.tunedPreview(part, tuning)
                    : base;
                final opacity = live.opacity;
                final hue =
                    tuning.hue ??
                    HSLColor.fromColor(_bubbleFill(context, part, base)).hue;
                void preview(BubbleTuning value) =>
                    _draftBubble.value = (part: part, tuning: value);
                Future<void> save() async {
                  final pending = _draftBubble.value;
                  if (pending == null || pending.part != part) return;
                  try {
                    await _beauty.adjustBubble(part, pending.tuning);
                  } catch (_) {
                    if (mounted) designNotice(this.context, '无法保存气泡设置');
                  }
                  if (mounted && _draftBubble.value == pending)
                    _draftBubble.value = null;
                }

                Widget slider({
                  required String label,
                  required String detail,
                  required double value,
                  required double min,
                  required double max,
                  required ValueChanged<double> onChange,
                  List<Color>? colors,
                }) => _BubbleColorSlider(
                  key: ValueKey(label),
                  label: uiLabel(context, label),
                  detail: detail,
                  stacked: _customColor,
                  value: value,
                  min: min,
                  max: max,
                  colors: colors,
                  onChange: onChange,
                  onChangeEnd: (_) => save(),
                );

                return Column(
                  children: [
                    Row(
                      children: [
                        for (final target in [
                          BeautyPart.userBubble,
                          BeautyPart.replyBubble,
                        ]) ...[
                          if (target == BeautyPart.replyBubble)
                            Container(
                              width: .5,
                              height: 14,
                              color: context.outline,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                            ),
                          _BubbleAvatarButton(
                            user: target == BeautyPart.userBubble,
                            active: part == target,
                            color: _bubbleFill(
                              context,
                              target,
                              target == part ? live : _beauty.style(other),
                            ),
                            onTap: () => _switchTab(2, target: target),
                          ),
                        ],
                        const Spacer(),
                        Text(
                          '${(opacity * 100).round()}%',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.mutedBeauty,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        for (final item in builtInBeauty[part]!.entries)
                          Expanded(
                            child: Center(
                              child: _BubbleSwatch(
                                label: uiLabel(context, item.key.isEmpty
                                    ? '默认气泡色'
                                    : item.value.name),
                                color: _bubbleFill(context, part, item.value),
                                active:
                                    selected == item.key &&
                                    tuning.hue == null &&
                                    !_customColor,
                                onTap: _busy
                                    ? null
                                    : () => _pickSwatch(part, item.key),
                              ),
                            ),
                          ),
                        Expanded(
                          child: Center(
                            child: _BubbleSwatch(
                              label: uiLabel(context, '颜色微调'),
                              color: live.fill(context) ?? context.panel,
                              custom: tuning.hue == null,
                              active: _customColor || tuning.hue != null,
                              onTap: () =>
                                  setState(() => _customColor = !_customColor),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (imported.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final item in imported)
                              if (item.value.image != null)
                                ActionChip(
                                  backgroundColor: context.settings,
                                  side: BorderSide(
                                    color: selected == item.key
                                        ? context.foreground
                                        : context.outline,
                                  ),
                                  shape: const StadiumBorder(),
                                  label: _PreviewBubble(
                                    style: item.value,
                                    user: part == BeautyPart.userBubble,
                                    text: item.value.name,
                                    compact: true,
                                  ),
                                  avatar: selected == item.key
                                      ? Icon(
                                          Icons.check_rounded,
                                          size: 16,
                                          color: context.foreground,
                                        )
                                      : null,
                                  onPressed: _busy
                                      ? null
                                      : () => _pickSwatch(part, item.key),
                                )
                              else
                                _BubbleSwatch(
                                  label: item.value.name,
                                  color: _bubbleFill(context, part, item.value),
                                  active:
                                      selected == item.key &&
                                      tuning.hue == null &&
                                      !_customColor,
                                  onTap: _busy
                                      ? null
                                      : () => _pickSwatch(part, item.key),
                                ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    Divider(height: 1, thickness: .5, color: context.outline),
                    SizedBox(height: _customColor ? 14 : 7),
                    if (_customColor) ...[
                      slider(
                        label: uiLabel(context, '色相'),
                        detail: '${hue.round()}°',
                        value: hue,
                        min: 0,
                        max: 360,
                        colors: _bubbleHueTrack,
                        onChange: (value) => preview((
                          hue: value,
                          light: tuning.light,
                          opacity: tuning.opacity,
                          inks: tuning.inks,
                        )),
                      ),
                      const SizedBox(height: 8),
                      slider(
                        label: uiLabel(context, '明暗'),
                        detail: '${(tuning.light * 100).round()}%',
                        value: tuning.light,
                        min: 0,
                        max: 1,
                        colors: [
                          HSLColor.fromAHSL(1, hue, .24, .18).toColor(),
                          HSLColor.fromAHSL(1, hue, .28, .66).toColor(),
                          HSLColor.fromAHSL(1, hue, .18, .95).toColor(),
                        ],
                        onChange: (value) => preview((
                          hue: hue,
                          light: value,
                          opacity: tuning.opacity,
                          inks: tuning.inks,
                        )),
                      ),
                      const SizedBox(height: 8),
                    ],
                    slider(
                      label: uiLabel(context, '不透明度'),
                      detail: '${(opacity * 100).round()}%',
                      value: opacity,
                      min: .52,
                      max: 1,
                      onChange: (value) => preview((
                        hue: tuning.hue,
                        light: tuning.light,
                        opacity: value,
                        inks: tuning.inks,
                      )),
                    ),
                    inkPicker!,
                  ],
                );
              },
            ),
          ),
        ),
        Panel(
          radius: 20,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  uiLabel(context, '成对配色'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    for (final (label, mine, reply, mineOpacity, replyOpacity)
                        in _bubblePresets)
                      Expanded(
                        child: _BubblePair(
                          label: uiLabel(context, label),
                          mine: _bubbleFill(
                            context,
                            BeautyPart.userBubble,
                            builtInBeauty[BeautyPart.userBubble]![mine]!,
                          ),
                          reply: _bubbleFill(
                            context,
                            BeautyPart.replyBubble,
                            builtInBeauty[BeautyPart.replyBubble]![reply]!,
                          ),
                          active: _matchesPair(mine, reply),
                          onTap: _busy
                              ? null
                              : () => _change(
                                  () => _beauty.select(
                                    {
                                      BeautyPart.userBubble: mine,
                                      BeautyPart.replyBubble: reply,
                                    },
                                    bubbleTuning: {
                                      BeautyPart.userBubble: (
                                        hue: null,
                                        light: .72,
                                        opacity: mineOpacity,
                                        inks: _beauty
                                            .tuning(BeautyPart.userBubble)
                                            .inks,
                                      ),
                                      BeautyPart.replyBubble: (
                                        hue: null,
                                        light: .72,
                                        opacity: replyOpacity,
                                        inks: _beauty
                                            .tuning(BeautyPart.replyBubble)
                                            .inks,
                                      ),
                                    },
                                  ),
                                ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickSwatch(BeautyPart part, String id) {
    setState(() => _customColor = false);
    final pending = _draftBubble.value;
    final saved = pending?.part == part
        ? pending!.tuning
        : _beauty.tuning(part);
    final opacity = saved.opacity ?? _beauty.style(part).opacity;
    return _change(
      () => _beauty.select(
        {part: id},
        bubbleTuning: {
          part: (hue: null, light: .72, opacity: opacity, inks: saved.inks),
        },
      ),
    );
  }

  bool _matchesPair(String mine, String reply) {
    final mineSelected = _beauty.selected(BeautyPart.userBubble);
    final replySelected = _beauty.selected(BeautyPart.replyBubble);
    return mineSelected == mine &&
        replySelected == reply &&
        _beauty.tuning(BeautyPart.userBubble).hue == null &&
        _beauty.tuning(BeautyPart.replyBubble).hue == null;
  }

  Widget _themes() => _BeautyGrid([
    for (final entry in _themeDefaults.entries)
      _themeTile(entry.key, entry.value, replace: true),
    for (final pack in _beauty.packs)
      for (final entry in pack.presets.entries)
        _themeTile(entry.key, entry.value),
  ]);

  Future<void> _openPacks() async {
    final part = await Navigator.of(context).push(
      pageRoute<BeautyPart>(context, (_) => _BeautyPackPage(beauty: _beauty)),
    );
    if (mounted && part != null)
      _switchTab(
        part == BeautyPart.frame ? 3 : 2,
        target: part == BeautyPart.frame ? null : part,
      );
  }

  Widget _themeTile(
    String name,
    Map<BeautyPart, String> choices, {
    bool replace = false,
  }) {
    BeautyStyle preview(BeautyPart part) {
      final key = choices[part];
      return key == null && !replace
          ? _beauty.style(part)
          : _beauty.styles(part)[key ?? '']!;
    }

    return _BeautyCard(
      title: name,
      active: (replace ? BeautyPart.values : choices.keys).every(
        (part) =>
            _beauty.selected(part) == (choices[part] ?? '') &&
            _beauty.tuning(part) == defaultBubbleTuning,
      ),
      onTap: _busy
          ? null
          : () => _change(() => _beauty.select(choices, replace: replace)),
      child: _BeautyBackdrop(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(7, 5, 7, 0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _PreviewBubble(
                  style: preview(BeautyPart.replyBubble),
                  user: false,
                  text: '嗨～你来啦',
                  compact: true,
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: _PreviewBubble(
                  style: preview(BeautyPart.userBubble),
                  user: true,
                  text: '今天不错',
                  compact: true,
                ),
              ),
              _ComposerSample(
                style: preview(BeautyPart.composer),
                compact: true,
                miniTheme: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BeautyPackPage extends StatefulWidget {
  const _BeautyPackPage({required this.beauty});
  final ChatBeauty beauty;

  @override
  State<_BeautyPackPage> createState() => _BeautyPackPageState();
}

class _BeautyPackPageState extends State<_BeautyPackPage> {
  ChatBeauty get _beauty => widget.beauty;
  bool _busy = false;

  Future<void> _change(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } on FormatException catch (error) {
      if (mounted) designNotice(context, error.message);
    } catch (_) {
      if (mounted) designNotice(context, '无法读取或保存美化包');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _file({bool? avatar}) => _change(() async {
    final file = await openFile(
      acceptedTypeGroups: [
        if (avatar == null)
          XTypeGroup(
            label: uiLabel(context, '美化包'),
            extensions: ['json'],
            uniformTypeIdentifiers: ['public.json'],
            mimeTypes: ['application/json', 'text/plain'],
          )
        else
          XTypeGroup(
            label: uiLabel(context, '装扮图片'),
            extensions: ['png', 'apng', 'gif', 'webp'],
            uniformTypeIdentifiers: ['public.image'],
            mimeTypes: ['image/png', 'image/apng', 'image/gif', 'image/webp'],
          ),
      ],
    );
    if (file == null || !mounted) return;
    final limit = avatar == null ? BeautyPack.maxBytes : beautyImageLimit;
    if (await file.length() > limit) throw const FormatException('文件太大，请换一份素材');
    final bytes = await readBeautyBytes(file.openRead(), limit);
    if (!mounted) return;
    if (avatar != null) {
      await _confirm(picturePack(file.name, bytes, avatar: avatar), avatar);
    } else {
      final pack = BeautyPack.parse(utf8.decode(bytes));
      await _beauty.importPack(pack);
      if (mounted) designNotice(context, '已导入 ${pack.name}');
    }
  });

  Future<void> _confirm(BeautyPack pack, bool avatar) async {
    await pack.validateImages();
    if (!mounted) return;
    final art = pack
        .styles[avatar ? BeautyPart.frame : BeautyPart.userBubble]!
        .values
        .first;
    final part = await designSheet<BeautyPart>(
      context,
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            pack.name,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 16),
          if (avatar)
            BeautyAvatar(
              style: art,
              size: 104,
              child: ClipOval(
                child: ColoredBox(
                  color: context.settings,
                  child: const Icon(Icons.person_outline_rounded, size: 32),
                ),
              ),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: context.settings,
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: _PreviewBubble(style: art, user: true, text: '今天心情不错'),
            ),
          const SizedBox(height: 18),
          SettingsRows([
            for (final target
                in (avatar
                    ? [BeautyPart.frame]
                    : [BeautyPart.userBubble, BeautyPart.replyBubble]))
              ListTile(
                title: Text(uiLabel(context, avatar ? '应用到头像' : '用作${target.label}')),
                trailing: const RpIcon('chevron', size: 14),
                onTap: () => Navigator.pop(context, target),
              ),
          ]),
        ],
      ),
    );
    if (part == null || !mounted) {
      for (final image in pack.images.toSet()) {
        image.evict();
      }
      return;
    }
    try {
      await _beauty.importPack(pack, apply: part);
    } catch (_) {
      for (final image in pack.images.toSet()) {
        image.evict();
      }
      rethrow;
    }
    if (mounted) Navigator.pop(context, part);
  }

  Future<void> _remove(BeautyPack pack) async {
    final confirmed = await confirmRelink(
      context,
      title: '移除 ${pack.name}？',
      action: '移除',
      destructive: true,
    );
    if (confirmed == true && mounted) await _change(() => _beauty.remove(pack));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.settings,
    body: SafeArea(
      child: Column(
        children: [
          const SettingsTopBar('导入美化'),
          Expanded(
            child: ListenableBuilder(
              listenable: _beauty,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  SettingsRows([
                    for (final option in const [
                      ('气泡图片', Icons.chat_bubble_outline_rounded, false),
                      ('头像挂件', Icons.face_outlined, true),
                      ('美化包', Icons.folder_open_rounded, null),
                    ])
                      ListTile(
                        leading: Icon(option.$2, size: 21),
                        title: Text(uiLabel(context, option.$1)),
                        trailing: const RpIcon('chevron', size: 14),
                        onTap: _busy ? null : () => _file(avatar: option.$3),
                      ),
                  ]),
                  if (_busy && ModalRoute.isCurrentOf(context) == true)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: SizedBox.square(
                          dimension: 19,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                  if (_beauty.packs.isNotEmpty) ...[
                    Padding(
                      padding: EdgeInsets.fromLTRB(8, 22, 8, 8),
                      child: Text(
                        uiLabel(context, '已导入'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    SettingsRows([
                      for (final pack in _beauty.packs)
                        ListTile(
                          title: Text(pack.name),
                          trailing: IconButton(
                            tooltip: uiLabel(context, '移除 {0}', [pack.name]),
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: _busy ? null : () => _remove(pack),
                          ),
                        ),
                    ]),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _BeautyTab extends StatelessWidget {
  const _BeautyTab(this.label, {required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: active,
    child: InkWell(
      splashFactory: NoSplash.splashFactory,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Text(
              uiLabel(context, label),
              style: TextStyle(
                color: active ? context.foreground : context.mutedBeauty,
                fontSize: 14,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            if (active)
              Positioned(
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.foreground,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: const SizedBox(width: 17, height: 2),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _BeautyGrid extends StatelessWidget {
  const _BeautyGrid(this.tiles);
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final columns = bounds.maxWidth >= 640
          ? 3
          : bounds.maxWidth >= 228
          ? 2
          : 1;
      final width = (bounds.maxWidth - (columns - 1) * 12) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final tile in tiles) SizedBox(width: width, child: tile),
        ],
      );
    },
  );
}

class _BeautyCard extends StatelessWidget {
  const _BeautyCard({
    required this.title,
    required this.active,
    required this.onTap,
    required this.child,
  });
  final String title;
  final bool active;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: active,
    button: true,
    child: Material(
      color: active
          ? context.panel
          : Color.alphaBlend(
              context.panel.withValues(alpha: .46),
              context.settings,
            ),
      borderRadius: BorderRadius.circular(20),
      elevation: active && !context.dark ? 2 : 0,
      shadowColor: const Color(0x19000000),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(11, 11, 11, 12),
          child: Column(
            children: [
              SizedBox(
                height:
                    80 +
                    (MediaQuery.textScalerOf(context).scale(12) - 12).clamp(
                          0,
                          64,
                        ) *
                        2,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: ColoredBox(
                    color: Color.alphaBlend(
                      context.foreground.withValues(alpha: .025),
                      context.background,
                    ),
                    child: SizedBox.expand(child: Center(child: child)),
                  ),
                ),
              ),
              const SizedBox(height: 9),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      uiLabel(context, title),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (active)
                    const Icon(
                      Icons.check_circle_rounded,
                      color: accent,
                      size: 19,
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

const _bubblePresets = [
  ('默认', '', '', null, null),
  ('中性灰白', 'gray', 'cloud', .96, .96),
  ('墨韵对比', 'ink', 'cloud', .94, .94),
  ('雾蓝清风', 'mist', 'cloud', .94, .92),
  ('樱雾暖纸', 'blush', 'apricot', .94, .92),
];

extension on BuildContext {
  Color get mutedBeauty =>
      dark ? const Color(0xffa1a1aa) : const Color(0xff8e8e9b);
}

Color _bubbleFill(BuildContext context, BeautyPart part, BeautyStyle style) =>
    style.bubbleFill(context, user: part == BeautyPart.userBubble);

class _BeautyPeople extends InheritedWidget {
  _BeautyPeople({required this.chat, required super.child})
    : role = chat.role(chat.activeRole);
  final ChatState chat;
  final ChatRole role;

  BubbleShape get bubbleShape =>
      chat.displayFor(ReplyMode.companion).value.bubbleShape;

  static _BeautyPeople of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BeautyPeople>()!;

  @override
  bool updateShouldNotify(_BeautyPeople oldWidget) =>
      chat != oldWidget.chat ||
      role.name != oldWidget.role.name ||
      role.image != oldWidget.role.image;
}

class _BeautyBackdrop extends StatelessWidget {
  const _BeautyBackdrop({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final people = _BeautyPeople.of(context);
    final role = people.role;
    final chat = people.chat;
    final library = chat.backgrounds;
    return ValueListenableBuilder(
      valueListenable: library.lookOf(chat.chatBackgroundScope(role.name)),
      builder: (context, look, _) => ValueListenableBuilder(
        valueListenable: chat.roleCover(role.name),
        builder: (context, cover, _) => ValueListenableBuilder(
          valueListenable: chat.rolePhoto(role.name),
          builder: (context, photo, _) {
            final image =
                library.image(look.source)?.image ??
                cover?.image ??
                photo?.image ??
                (role.image == null
                    ? null
                    : AssetImage('assets/characters/${role.image}'));
            return Stack(
              fit: StackFit.expand,
              children: [
                if (image != null)
                  Image(
                    image: image,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    opacity: AlwaysStoppedAnimation(context.dark ? .13 : .18),
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.expand(),
                  ),
                WallpaperMist(active: image != null, child: child),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _BubbleAvatarButton extends StatelessWidget {
  const _BubbleAvatarButton({
    required this.user,
    required this.active,
    required this.color,
    required this.onTap,
  });
  final bool user, active;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    child: InkWell(
      splashFactory: NoSplash.splashFactory,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Opacity(
        opacity: active ? 1 : .46,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  _PreviewAvatar(
                    style: BeautyStyle.noFrame,
                    user: user,
                    size: 30,
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: _PaletteDot(color: color, size: 11, shadow: true),
                  ),
                ],
              ),
              Text(
                uiLabel(context, user ? '我' : 'TA'),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _PaletteDot extends StatelessWidget {
  const _PaletteDot({
    required this.color,
    required this.size,
    this.shadow = false,
  });
  final Color color;
  final double size;
  final bool shadow;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: context.panel, width: 1.4),
      boxShadow: shadow
          ? const [
              BoxShadow(
                color: Color(0x29000000),
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ]
          : null,
    ),
  );
}

const _bubbleHueTrack = [
  Color(0xffd5acac),
  Color(0xffd5c9ad),
  Color(0xffa8c9a8),
  Color(0xffa4c9cb),
  Color(0xffa8b4d7),
  Color(0xffc2add4),
  Color(0xffd5afbf),
  Color(0xffd5acac),
];

class _BubbleColorSlider extends StatelessWidget {
  const _BubbleColorSlider({
    super.key,
    required this.label,
    required this.detail,
    required this.stacked,
    required this.value,
    required this.min,
    required this.max,
    required this.colors,
    required this.onChange,
    required this.onChangeEnd,
  });
  final String label, detail;
  final bool stacked;
  final double value, min, max;
  final List<Color>? colors;
  final ValueChanged<double> onChange, onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final textStyle = TextStyle(fontSize: 12, color: context.mutedBeauty);
    final labelView = Text(uiLabel(context, label), style: textStyle);
    final control = Semantics(
      label: uiLabel(context, label),
      child: SizedBox(
        height: 32,
        child: RelinkSlider(
          value: value,
          min: min,
          max: max,
          spectrum: colors,
          onChanged: onChange,
          onChangeEnd: onChangeEnd,
        ),
      ),
    );
    if (!stacked)
      return Row(
        spacing: 10,
        children: [
          labelView,
          Expanded(child: control),
        ],
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            labelView,
            Text(uiLabel(context, detail), style: textStyle),
          ],
        ),
        control,
      ],
    );
  }
}

class _BubbleInkPicker extends StatelessWidget {
  const _BubbleInkPicker({required this.ink, required this.onChanged});
  final BubbleInk? ink;
  final ValueChanged<BubbleInk?> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 6),
      Divider(height: 1, thickness: .5, color: context.outline),
      const SizedBox(height: 8),
      Row(
        children: [
          Text(
            uiLabel(context, '文字颜色'),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          const Spacer(),
          Semantics(
            selected: ink == null,
            button: true,
            child: InkWell(
              onTap: () => onChanged(null),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ink == null ? context.highlight : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  uiLabel(context, '自动'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ink == null
                        ? context.foreground
                        : context.secondaryText,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      Row(
        children: [
          for (final choice in BubbleInk.values)
            Expanded(
              child: _BubbleSwatch(
                label: uiLabel(context, '文字颜色·{0}', [choice.label]),
                color: choice.color,
                active: choice == ink,
                onTap: () => onChanged(choice),
              ),
            ),
        ],
      ),
    ],
  );
}

class _BubbleSwatch extends StatelessWidget {
  const _BubbleSwatch({
    required this.label,
    required this.color,
    required this.active,
    this.custom = false,
    required this.onTap,
  });
  final String label;
  final Color color;
  final bool active, custom;
  final VoidCallback? onTap;

  Color _ringColor(BuildContext context) {
    final fill = color.withValues(alpha: 1);
    final lightness = fill.computeLuminance();
    if (context.dark ? lightness < .09 : lightness > .85) {
      return Color.lerp(fill, context.foreground, .28)!;
    }
    return fill;
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    label: uiLabel(context, label),
    child: InkWell(
      splashFactory: NoSplash.splashFactory,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(
        height: 38,
        child: Center(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final size = bounds.maxWidth.clamp(0.0, 34.0);
              return Container(
                width: size,
                height: size,
                padding: EdgeInsets.all(active ? 3.5 : 2.5),
                foregroundDecoration: active
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _ringColor(context),
                          width: 1.75,
                        ),
                      )
                    : null,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: custom ? null : color.withValues(alpha: 1),
                    gradient: custom
                        ? const SweepGradient(
                            colors: [
                              Color(0xffe7c8d0),
                              Color(0xffecdbc7),
                              Color(0xffd6e7da),
                              Color(0xffd0dff2),
                              Color(0xffdcd3ee),
                              Color(0xffe7c8d0),
                            ],
                          )
                        : null,
                    border: Border.all(
                      color: context.foreground.withValues(alpha: .08),
                      width: .5,
                    ),
                  ),
                  child: custom
                      ? Center(
                          child: Icon(
                            Icons.circle,
                            size: 11,
                            color: context.panel,
                          ),
                        )
                      : null,
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _BubblePair extends StatelessWidget {
  const _BubblePair({
    required this.label,
    required this.mine,
    required this.reply,
    required this.active,
    required this.onTap,
  });
  final String label;
  final Color mine, reply;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 4),
    child: Material(
      color: active
          ? (context.dark ? context.highlight : const Color(0xffebebee))
          : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: Semantics(
        button: true,
        selected: active,
        child: InkWell(
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [
                SizedBox(
                  width: 34,
                  height: 20,
                  child: Stack(
                    children: [
                      _PaletteDot(color: reply, size: 20),
                      PositionedDirectional(
                        end: 0,
                        child: _PaletteDot(color: mine, size: 20),
                      ),
                    ],
                  ),
                ),
                Text(
                  uiLabel(context, label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: active ? context.foreground : context.secondaryText,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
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

class _BeautyScene extends StatelessWidget {
  const _BeautyScene({
    required this.beauty,
    required this.draftBubble,
    required this.onBubble,
    this.active,
  });
  final ChatBeauty beauty;
  final ValueListenable<({BeautyPart part, BubbleTuning tuning})?> draftBubble;
  final ValueChanged<BeautyPart> onBubble;
  final BeautyPart? active;

  @override
  Widget build(BuildContext context) => ClipRRect(
    key: const ValueKey('beauty-chat-preview'),
    borderRadius: BorderRadius.circular(22),
    child: ColoredBox(
      color: context.background,
      child: _BeautyBackdrop(
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) => SingleChildScrollView(
                  reverse: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 5),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (bounds.maxHeight - 5).clamp(
                        0.0,
                        double.infinity,
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: ValueListenableBuilder(
                        valueListenable: draftBubble,
                        builder: (_, pending, _) => _SampleMessages(
                          beauty: beauty,
                          onBubble: onBubble,
                          active: active,
                          overridePart: pending?.part,
                          overrideStyle: pending == null
                              ? null
                              : beauty.tunedPreview(
                                  pending.part,
                                  pending.tuning,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Bubble sliders repaint the scene every frame, but the input
            // only changes with its own style, wallpaper or theme.
            RepaintBoundary(
              child: _ComposerSample(style: beauty.style(BeautyPart.composer)),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SampleMessages extends StatelessWidget {
  const _SampleMessages({
    required this.beauty,
    this.onBubble,
    this.overridePart,
    this.overrideStyle,
    this.active,
  });
  final BeautyPart? active;
  final BeautyPart? overridePart;
  final BeautyStyle? overrideStyle;
  final ChatBeauty beauty;
  final ValueChanged<BeautyPart>? onBubble;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      for (final user in [false, true])
        Builder(
          builder: (_) {
            final part = user ? BeautyPart.userBubble : BeautyPart.replyBubble;
            final avatar = _PreviewAvatar(
              style: beauty.style(BeautyPart.frame),
              user: user,
              size: 28,
            );
            final style = part == overridePart
                ? overrideStyle!
                : beauty.style(part);
            return Row(
              mainAxisAlignment: user
                  ? MainAxisAlignment.end
                  : MainAxisAlignment.start,
              spacing: _BeautyPeople.of(context).bubbleShape == BubbleShape.tail
                  ? 5
                  : 8,
              children: [
                if (!user) avatar,
                Flexible(
                  child: GestureDetector(
                    onTap: onBubble == null ? null : () => onBubble!(part),
                    child: _PreviewBubble(
                      user: user,
                      elevated: part == active,
                      style: style,
                      text: user ? '今天心情不错' : '嗨～你来啦。',
                    ),
                  ),
                ),
                if (user) avatar,
              ],
            );
          },
        ),
    ],
  );
}

class _PreviewAvatar extends StatelessWidget {
  const _PreviewAvatar({
    required this.style,
    required this.user,
    required this.size,
  });
  final BeautyStyle style;
  final bool user;
  final double size;

  @override
  Widget build(BuildContext context) {
    final people = _BeautyPeople.of(context);
    final role = people.role;
    return BeautyAvatar(
      style: style,
      size: size,
      child: user
          ? ValueListenableBuilder(
              valueListenable: people.chat.profile,
              builder: (context, profile, _) => RoleAvatar(
                name: profile.displayName,
                size: size,
                imageProvider: profile.image,
                showBorder: false,
              ),
            )
          : RoleAvatar(
              name: role.name,
              image: role.image,
              photo: people.chat.rolePhoto(role.name),
              size: size,
              showBorder: false,
            ),
    );
  }
}

class _PreviewBubble extends StatelessWidget {
  const _PreviewBubble({
    required this.style,
    required this.user,
    required this.text,
    this.elevated = false,
    this.compact = false,
  });
  final bool elevated, compact;
  final BeautyStyle style;
  final bool user;
  final String text;

  @override
  Widget build(BuildContext context) {
    final shape =
        context
            .dependOnInheritedWidgetOfExactType<_BeautyPeople>()
            ?.bubbleShape ??
        BubbleShape.round;
    final pointed = style.image == null && shape == BubbleShape.tail;
    final bubble = DecoratedBox(
      decoration: BoxDecoration(
        color: style.image == null
            ? style.bubbleFill(context, user: user)
            : Colors.transparent,
        borderRadius: style.bubbleCorners(
          shape: shape,
          companion: true,
          social: true,
          user: user,
        ),
        boxShadow: elevated && !pointed && style.image == null
            ? const [
                BoxShadow(
                  color: Color(0x12000000),
                  blurRadius: 12,
                  offset: Offset(0, 3),
                ),
              ]
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 10,
          vertical: compact ? 2 : 5,
        ).add(pointed ? BubbleTailClipper.inset(user) : EdgeInsets.zero),
        child: Text(
          text,
          style: TextStyle(
            color: style.bubbleForeground(context, user: user),
            fontSize: compact ? 9.5 : 12.5,
            height: compact ? null : 18 / 12.5,
          ),
        ),
      ),
    );
    return pointed
        ? ClipPath(clipper: BubbleTailClipper(user), child: bubble)
        : style.artwork(bubble);
  }
}

class _ComposerSample extends StatelessWidget {
  const _ComposerSample({
    required this.style,
    this.compact = false,
    this.miniTheme = false,
  });
  final BeautyStyle style;
  final bool compact, miniTheme;

  @override
  Widget build(BuildContext context) {
    final colors = CompanionColors(context);
    final mic = _BeautyPeople.of(context).chat.store.canDictate;
    final field = style.fill(context, editor: true);
    const gap = mistTextGap - composerActionInset;
    // Cards scale one resting layout. Only the interactive preview mounts an
    // editor and subscribes to keyboard frames.
    final bar = ComposerInputSurface(
      color: style.fill(context),
      child: SizedBox(
        height: mistInputHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: composerActionInset),
          child: Row(
            children: [
              SizedBox.square(
                key: const ValueKey('beauty-composer-plus'),
                dimension: mistActionSize,
                child: Center(
                  child: companionIcon('plus', mistIconSize, colors.fg),
                ),
              ),
              Expanded(
                child: Container(
                  margin: const EdgeInsets.only(left: gap, right: gap),
                  padding: field == null
                      ? null
                      : const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: field,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    uiLabel(context, composerHint),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: composerTextStyle(
                      context,
                    ).copyWith(color: colors.subtle),
                  ),
                ),
              ),
              if (mic)
                SizedBox.square(
                  key: const ValueKey('beauty-composer-voice'),
                  dimension: mistActionSize,
                  child: Center(child: mistIcon('voice', 25, colors.fg)),
                ),
            ],
          ),
        ),
      ),
    );
    if (!compact) return bar;
    return SizedBox(
      height: miniTheme ? 24 : 36,
      child: FittedBox(
        child: SizedBox(width: miniTheme ? 292 : 224, child: bar),
      ),
    );
  }
}

class _BeautyPreviewPage extends StatefulWidget {
  const _BeautyPreviewPage({required this.chat, required this.beauty});
  final ChatState chat;
  final ChatBeauty beauty;

  @override
  State<_BeautyPreviewPage> createState() => _BeautyPreviewPageState();
}

class _BeautyPreviewPageState extends State<_BeautyPreviewPage> {
  final _draft = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _draft.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _BeautyPeople(
    chat: widget.chat,
    child: Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const SettingsTopBar('预览'),
            Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _SampleMessages(beauty: widget.beauty),
              ),
            ),
            const Spacer(),
            ChatBeautyScope(
              styles: {
                BeautyPart.composer: widget.beauty.style(BeautyPart.composer),
              },
              child: Composer(
                draft: _draft,
                focus: _focus,
                chat: widget.chat,
                generatingHere: false,
                busy: false,
                availableTextHeight: 220,
                onSend: (_) => true,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
