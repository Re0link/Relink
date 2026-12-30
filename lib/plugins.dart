import 'app_language.dart';
import 'plugin_web_surface.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart' show SvgPicture;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show UncontrolledProviderScope;

import 'package:flutter/foundation.dart'
    show kReleaseMode, listEquals, mapEquals, ValueListenable;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'relink_dialog.dart';
import 'chat_state.dart';
import 'voice_account.dart';
import 'voice_output.dart';
import 'chat_model_picker.dart' show ChatModelCatalog;
import 'sticker_widgets.dart' show StickerPluginPage;
import 'companion_chrome.dart';
import 'credential_input.dart';
import 'controls.dart';
import 'dsh_remote.dart';
import 'model_providers.dart' show mediaCatalogProvider;

import 'design_widgets.dart' show designNotice;
import 'interactive_cards.dart';
import 'library_chrome.dart';
import 'library_icons.dart';
import 'library_search.dart';
import 'local_feature.dart';
import 'rich_floor_viewport.dart';

part 'plugin_catalog.dart';
part 'plugin_builtins.dart';
part 'phone_control.dart';
part 'plugin_forms.dart';
part 'plugin_details.dart';
part 'plugin_connectors.dart';

class PluginsPage extends StatelessWidget {
  const PluginsPage({super.key, required this.chat, this.onDrawer});
  final VoidCallback? onDrawer;
  final ChatState chat;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.dshStatus,
    builder: (_, status, _) {
      final remote = chat.dshConnection;
      return _HostPlugins(
        key: ValueKey((remote, chat.localDshConnection)),
        chat: chat,
        remote: remote,
        connecting: remote == null && status == DshHostStatus.starting,
        onDrawer: onDrawer,
      );
    },
  );
}

class _HostPlugins extends StatefulWidget {
  const _HostPlugins({
    super.key,
    required this.chat,
    required this.remote,
    required this.connecting,
    this.onDrawer,
  });
  final ChatState chat;
  final DshRemote? remote;
  final bool connecting;
  final VoidCallback? onDrawer;
  @override
  State<_HostPlugins> createState() => _HostPluginsState();
}

class _HostPluginsState extends State<_HostPlugins> {
  final _features = <String, _FeatureSwitch>{};
  final _phone = _PhoneControl();
  late final _rows = _builtins(widget.remote);

  _FeatureSwitch _feature(String id, _ToggleDetail change) =>
      _features.putIfAbsent(id, () => _FeatureSwitch(change));

  @override
  void dispose() {
    for (final feature in _features.values) {
      feature.dispose();
    }
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PluginCatalog(
    remote: widget.remote,
    connecting: widget.connecting,
    onDevice:
        widget.remote != null &&
        identical(widget.remote, widget.chat.localDshConnection),
    onDrawer: widget.onDrawer,
    builtins: _rows,
    refreshFeatures: () async {
      await Future.wait([
        for (final feature in _features.values)
          if (feature.started) feature.refresh(),
      ]);
    },
  );

  Future<void> _openCards() => Navigator.of(context).push(
    libraryRoute<void>(
      context,
      (_) => InteractiveCardsDestination(chat: widget.chat),
    ),
  );

  List<(String, Widget)> _builtins(DshRemote? remote) {
    final chat = widget.chat;
    (String, Widget) feature(
      String id,
      String title,
      String description,
      LibraryGlyph icon,
      Future<bool> Function(DshRemote, bool?) change, {
      Map<String, Future<void> Function()> actions = const {},
    }) {
      final state = remote == null
          ? null
          : _feature(id, (value) => change(remote, value));
      return (
        title,
        _CatalogLink(
          title: title,
          icon: icon,
          feature: state,
          onTap: () {
            if (remote == null) return designNotice(context, '请先连接 DSH');
            Navigator.push(
              context,
              libraryRoute<void>(
                context,
                (_) => _DetailWeb(
                  id: id,
                  title: title,
                  description: description,
                  toggle: state!.apply,
                  actions: actions,
                  fallback: (_) => _PluginPage(
                    title,
                    ListView(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(uiLabel(context, description)),
                        ),
                        for (final action in actions.entries)
                          ListTile(
                            title: Text(uiLabel(context, action.key)),
                            onTap: action.value,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    return [
      feature('stickers', '表情包', '按角色管理表情包', LibraryGlyph.sticker, (
        host,
        value,
      ) async {
        if (value == null)
          return (await host.stickerSettings())['enabled'] as bool;
        await host.setStickersEnabled(value);
        return value;
      }, actions: {'管理表情包': () => _openStickerRoles(context, chat)}),
      feature('cards', '互动卡片', '实时渲染楼层数', LibraryGlyph.cards, (
        host,
        value,
      ) async {
        if (value == null)
          return (await host.richMessageSettings())['enabled'] as bool;
        await host.setRichMessagesEnabled(value);
        return value;
      }, actions: {'互动卡片': _openCards, '实时渲染楼层数': () => _cardLimits(context)}),
      if (!kReleaseMode &&
          remote != null &&
          identical(remote, chat.localDshConnection))
        _phoneRow(remote),
      feature(
        'memory',
        '角色记忆',
        '控制所有角色的记忆功能，关闭后保留记录',
        LibraryGlyph.heart,
        (host, value) async =>
            (await host.featureStatus('memory', enabled: value))['enabled']
                as bool,
      ),
      if (chat.localDshEnabled)
        _builtinRow(
          context,
          chat.localDshConnection,
          _Builtin.speech,
          feature: _feature('speech', (value) async {
            if (value != null) {
              await LocalFeature.voiceInput.setEnabled(value);
              return value;
            }
            return LocalFeature.voiceInput.enabled();
          }),
        ),
      _builtinRow(
        context,
        remote,
        _Builtin.translation,
        feature: remote == null
            ? null
            : _feature(
                'translation',
                (value) async =>
                    (await remote.featureStatus(
                          'translation',
                          enabled: value,
                        ))['enabled']
                        as bool,
              ),
      ),
      _builtinRow(context, remote, _Builtin.reading, readerChat: chat),
      for (final item in [
        _Builtin.web,
        _Builtin.agents,
        _Builtin.loop,
        _Builtin.shell,
        _Builtin.titles,
      ])
        _builtinRow(context, remote, item),
    ];
  }

  (String, Widget) _phoneRow(DshRemote remote) {
    final feature = _feature('phone-control', (value) async {
      final ok = _phone.state == null && _phone._remote == null
          ? await _phone.attach(remote)
          : await _phone.update(value, true);
      if (!ok) throw StateError('phone');
      return _phone.state!['enabled'] as bool;
    });
    return (
      '自动手机操作',
      _CatalogLink(
        title: '自动手机操作',
        icon: LibraryGlyph.phoneControl,
        feature: feature,
        onTap: () => Navigator.push(
          context,
          libraryRoute<void>(context, (_) => _PhoneDetail(_phone, feature)),
        ),
      ),
    );
  }

  Future<void> _cardLimits(BuildContext context) async {
    await RichFloorLimit.load();
    if (!context.mounted) return;
    final selected = await showRelinkDialog<int>(
      context: context,
      builder: (context) => RelinkDialog(
        title: '实时渲染楼层数',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var count = 1; count <= RichFloorLimit.maxCount; count++)
              InkWell(
                onTap: () => Navigator.pop(context, count),
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          uiLabel(context, '{0} 层', [count]),
                          style: TextStyle(color: context.foreground),
                        ),
                      ),
                      if (count == RichFloorLimit.value.value)
                        const Icon(
                          Icons.check_rounded,
                          color: accent,
                          size: 20,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [RelinkDialogAction('取消', () => Navigator.pop(context))],
      ),
    );
    if (selected != null) {
      try {
        await RichFloorLimit.save(selected);
      } on Exception {
        if (context.mounted) designNotice(context, '无法保存楼层数');
      }
    }
  }
}

class _PluginRow extends StatelessWidget {
  const _PluginRow({
    required this.title,
    required this.icon,
    required this.description,
    this.trailing,
    this.onTap,
  });
  final LibraryGlyph icon;
  final String title, description;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      child: Row(
        spacing: 14,
        children: [
          Expanded(
            child: LibraryPress(
              onTap: onTap,
              child: Row(
                spacing: 13,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c.dark
                          ? const Color(0xff1c1c22)
                          : const Color(0xfff8f9fb),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.line, width: .5),
                    ),
                    child: Center(
                      child: LibraryIcon(icon, size: 21, color: c.ink),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          uiLabel(context, title),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: c.text(15.5, FontWeight.w500),
                        ),
                        if (description.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            uiLabel(context, description),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: c.text(13, FontWeight.w400, c.muted),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

// A pending read has no switch value. Mount the animated control only once
// the first real value is known, keeping the row geometry stable.
Widget _pluginToggle(
  String label, {
  required bool? value,
  required VoidCallback? onTap,
}) => value == null
    ? const SizedBox.square(dimension: 44)
    : RelinkToggle(label, value: value, onTap: onTap);

class _PluginCard extends StatelessWidget {
  const _PluginCard({
    required this.icon,
    required this.title,
    this.description,
    this.trailing,
  });

  static const _radius = 16.0;
  final IconData icon;
  final String title;
  final String? description;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 66),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Icon(icon, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    uiLabel(context, title),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (description case final detail?)
                    Text(
                      uiLabel(context, detail),
                      style: TextStyle(
                        fontSize: 12,
                        color: context.secondaryText,
                      ),
                    ),
                ],
              ),
            ),
            if (trailing case final action?) ...[
              const SizedBox(width: 8),
              action,
            ],
          ],
        ),
      ),
    );
    return Panel(radius: _radius, child: content);
  }
}

Future<bool> showVoiceDownload(
  BuildContext context,
  DshRemote remote,
  VoiceStatus status,
) async =>
    await showRelinkDialog<bool>(
      context: context,
      builder: (_) => _VoicePlugin(remote: remote, initial: status),
    ) ??
    false;

class _VoicePlugin extends StatefulWidget {
  const _VoicePlugin({required this.remote, this.initial});
  final DshRemote? remote;
  final VoiceStatus? initial;

  @override
  State<_VoicePlugin> createState() => _VoicePluginState();
}

class _VoicePluginState extends State<_VoicePlugin> {
  VoiceStatus? _status;
  Timer? _poll;
  bool _pending = false;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _status = widget.initial;
    if (widget.remote != null && (_status == null || _status!.preparing)) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh([Future<void> Function()? action]) async {
    final request = ++_request;
    _poll?.cancel();
    if (action != null || _failed) setState(() => _pending = true);
    try {
      if (action != null) await action();
      if (!mounted || request != _request) return;
      final status = await widget.remote!.voiceStatus();
      if (!mounted || request != _request) return;
      if (status != _status || _pending || _failed) {
        setState(() {
          _status = status;
          _failed = _pending = false;
        });
      }
      if (status.preparing) {
        _poll = Timer(const Duration(milliseconds: 750), _refresh);
      }
    } on Exception {
      if (mounted && request == _request) {
        setState(() {
          _failed = true;
          _pending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final remote = widget.remote;
    final status = _status;
    final ready = status?.ready == true;
    final busy = status?.preparing == true && !_failed;
    final checking = busy && status?.phase == 'checking';
    final modal = widget.initial != null;
    final description = remote == null
        ? '等待本机 DSH 连接'
        : _failed
        ? '未能连接语音插件，请重试'
        : switch (status?.phase) {
            'ready' || 'standby' => modal ? '语音包已就绪' : 'SenseVoice · 已就绪',
            'downloading' =>
              '下载中 · ${(status!.bytes / 1000000).toStringAsFixed(1)} MB'
                  '${status.total > 0 ? ' / ${(status.total / 1000000).toStringAsFixed(1)} MB' : ''}',
            'loading' || 'waking' => '正在加载语音模型…',
            'cancelling' => '正在取消…',
            'failed' => '语音模型准备失败，请重试',
            'unprepared' || 'cancelled' =>
              modal
                  ? '首次使用需要下载约 241 MB 的 SenseVoice 语音包。下载后在手机上转写。'
                  : 'SenseVoice · 约 241 MB',
            _ => '正在检查语音包…',
          };
    final action = remote == null || ready || checking
        ? null
        : RelinkDialogAction(
            _failed || status?.phase == 'failed'
                ? '重试'
                : busy
                ? '取消下载'
                : '下载',
            _pending ||
                    status?.phase == 'cancelling' ||
                    (status == null && !_failed)
                ? null
                : () => _refresh(
                    _failed
                        ? null
                        : busy
                        ? remote.cancelVoicePreparation
                        : remote.prepareVoice,
                  ),
          );
    if (modal) {
      return RelinkDialog(
        title: '语音输入',
        detail: description,
        actions: [
          RelinkDialogAction(
            ready
                ? '完成'
                : busy && !checking
                ? '后台继续'
                : '稍后',
            () => Navigator.pop(context, ready),
          ),
          ?action,
        ],
      );
    }
    return _PluginCard(
      title: '语音输入',
      icon: Icons.graphic_eq,
      description: description,
      trailing: action == null
          ? null
          : TextButton(
              onPressed: action.onPressed,
              child: Text(uiLabel(context, action.label)),
            ),
    );
  }
}
