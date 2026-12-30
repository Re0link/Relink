part of 'model_settings.dart';

enum _ServiceOrder {
  original('默认顺序'),
  name('名称'),
  newest('最近新建');

  const _ServiceOrder(this.label);
  final String label;
}

enum _RowAction { edit, pin, delete }

class _Entry {
  _Entry(
    this.id,
    this.name,
    this.model,
    this.types, {
    this.source,
    this.createdAt,
  });
  final String id, name;
  final String? model;
  final Set<ModelService> types;
  final Object? source;
  final int? createdAt;
  late final sortName = name.toLowerCase();
}

List<_Entry> _chatEntries(DshModels models) {
  final entries = <_Entry>[];
  for (final p in models.providers) {
    if (p.namespace != DshModels.pluginNamespace &&
        (!p.configured ||
            !p.hasKey ||
            (p.id == 'deepseek-official' && !p.keyConfigured)))
      continue;
    entries.add(
      _Entry(
        'chat:${p.id}',
        p.name,
        p.selectedModel,
        const {ModelService.chat},
        source: p,
        createdAt: p.createdAt,
      ),
    );
  }
  return entries;
}

List<_Entry> _mediaEntries(ModelJson? data) {
  final entries = <String, _Entry>{};
  final profileIds = <String>{};
  for (final kind in [ModelService.image, ModelService.video]) {
    final profiles = (data?['${kind.name}Profiles'] as List? ?? const [])
        .cast<ModelJson>();
    for (final p in profiles) {
      profileIds.add(p['id'] as String);
      final id = '${kind.name}:${p['id']}';
      final status = p['pending'] == true
          ? ' · 未填密钥'
          : p['pendingPage'] == true
          ? ' · 新设置页未保存'
          : '';
      entries[id] = _Entry(
        id,
        p['label'] as String,
        p['model'] == ''
            ? Uri.tryParse(p['baseURL'] as String)?.host
            : p['model'] == null
            ? null
            : '${p['model']}$status',
        {kind},
        source: p,
        createdAt: p['createdAt'] as int?,
      );
    }
  }
  for (final plugin
      in (data?['services'] as List? ?? const []).cast<ModelJson>()) {
    final caps = plugin['capabilities'] as List;
    final types = {
      if (caps.contains('image')) ModelService.image,
      if (caps.contains('video')) ModelService.video,
      if (caps.contains('speech') && plugin['id'] != 'relink.role-voice')
        ModelService.voice,
    };
    if (types.isEmpty || profileIds.contains(plugin['id'])) continue;
    final id = 'plugin:${plugin['id']}';
    entries[id] = _Entry(
      id,
      plugin['label'] as String,
      plugin['model'] as String?,
      types,
      createdAt: plugin['createdAt'] as int?,
    );
  }
  return entries.values.toList(growable: false);
}

final _voiceSettings = stateFromValue(
  'modelVoiceSettings',
  (ChatState chat) => chat.voiceOutput.settings,
);
final _pins = stateFromValue('modelPins', (ChatState chat) => chat.modelPins);

class _ServiceDirectory extends ConsumerStatefulWidget {
  const _ServiceDirectory({
    required this.chat,
    required this.models,
    required this.canWrite,
    required this.edit,
    required this.refresh,
  });
  final ChatState chat;
  final DshModels models;
  final bool canWrite;
  final void Function(DshModels, ModelProvider) edit;
  final VoidCallback refresh;

  @override
  ConsumerState<_ServiceDirectory> createState() => _ServiceDirectoryState();
}

class _ServiceDirectoryState extends ConsumerState<_ServiceDirectory> {
  DshRemote get host => widget.models.remote;
  ModelService? _type;
  _ServiceOrder _order = _ServiceOrder.original;
  late List<_Entry> _chats = _chatEntries(widget.models);
  ModelJson? _mediaData;
  List<_Entry> _media = const [];
  List<VoiceOutputProfile>? _profiles;
  Set<String>? _lastPins;
  bool? _writable;
  List<_Entry>? _sorted;
  Map<String, _Entry> _entries = {};
  Map<String, _ServiceRow> _rows = {};
  final _counts = <ModelService, int>{};
  bool _busy = false;

  @override
  void didUpdateWidget(_ServiceDirectory old) {
    super.didUpdateWidget(old);
    if (old.models != widget.models) {
      _chats = _chatEntries(widget.models);
      _sorted = null;
    }
  }

  Future<void> _act(String id, _RowAction action) async {
    final entry = _entries[id];
    if (_busy || entry == null) return;
    final source = entry.source;
    final chat = widget.chat;
    final models = widget.models;
    final pinned = chat.modelPins.value.contains(id);
    if (action == _RowAction.pin) {
      _busy = true;
      try {
        await chat.setModelPinned(id, !pinned);
      } catch (_) {
        if (mounted) designNotice(context, '未能保存置顶设置');
      } finally {
        _busy = false;
      }
      return;
    }
    if (!widget.canWrite || source == null) return;
    if (action == _RowAction.edit) {
      switch (source) {
        case ModelProvider p:
          widget.edit(models, p);
        case VoiceOutputProfile p:
          await openVoiceServiceEditor(
            context,
            host,
            chat.voiceOutput,
            existing: p,
          );
        case ModelJson p when p['kind'] == 'voice':
          await openVoiceServiceEditor(
            context,
            host,
            chat.voiceOutput,
            preset: PluginVoicePlatform.fromCatalog(p),
          );
        case ModelJson p:
          final saved = await _openMediaSettings(
            context,
            host,
            profile: p,
            video: entry.types.contains(ModelService.video),
          );
          if (mounted && saved == true) ref.invalidate(mediaCatalogProvider(host));
      }
      return;
    }
    final yes = await confirmRelink(
      context,
      title: '删除「${entry.name}」？',
      detail: source is ModelJson && _pluginPlatform(source)
          ? _platformRemovalDetail
          : '将移除这项服务的配置和专用密钥。',
      action: '删除',
      destructive: true,
    );
    if (!mounted ||
        yes != true ||
        !widget.canWrite ||
        _entries[id]?.source != source ||
        _busy)
      return;
    _busy = true;
    try {
      switch (source) {
        case ModelProvider p:
          await models.remove(
            p,
            models.namespaces[p.namespace]!['revision'] as int,
          );
          if (mounted) widget.refresh();
        case VoiceOutputProfile p:
          await chat.voiceOutput.removeProfile(host, p);
        case ModelJson p:
          await _removeMediaProfile(host, p);
          if (mounted) ref.invalidate(mediaCatalogProvider(host));
      }
      if (pinned) await chat.setModelPinned(id, false);
    } catch (error) {
      if (!mounted) return;
      if (source is ModelJson) ref.invalidate(mediaCatalogProvider(host));
      designNotice(
        context,
        error is DshRemoteError && error.code == 'platform-changed'
            ? '模型配置已变化，请重新确认'
            : '未能删除服务',
      );
    } finally {
      _busy = false;
    }
  }

  void _updateEntries(
    ModelJson? media,
    List<VoiceOutputProfile> profiles,
    Set<String> pins,
  ) {
    // Filtering and sorting can repeat without any catalog change. Keep the
    // source index and the existing row widgets until their actual inputs change.
    if (_sorted != null &&
        _mediaData == media &&
        _profiles == profiles &&
        _lastPins == pins &&
        _writable == widget.canWrite)
      return;
    if (_mediaData != media) {
      _mediaData = media;
      _media = _mediaEntries(media);
    }
    _profiles = profiles;
    _lastPins = pins;
    _writable = widget.canWrite;
    _sorted = null;
    final rows = <String, _ServiceRow>{};
    final entries = <String, _Entry>{};
    _counts.clear();
    final platforms = (media?['platforms'] as List? ?? const [])
        .cast<ModelJson>();
    final activeVoices = {
      for (final p in platforms)
        if (p['kind'] == 'voice') p['provider']: p['baseURL'],
    };
    final configured = {
      for (final entry in _media)
        if (entry.source case final ModelJson p) p['provider'],
      for (final p in profiles)
        if (activeVoices[p.protocol.code] == p.base) p.protocol.code,
    };
    for (final entry in [
      for (final p in platforms)
        if (!configured.contains(p['provider']))
          _Entry(
            'platform:${p['provider']}',
            p['label'] as String,
            p['model'] as String,
            {ModelService.values.byName(p['kind'] as String)},
            source: p,
          ),
      ..._chats,
      for (final p in profiles)
        if (p.protocol is! PluginVoicePlatform ||
            activeVoices[p.protocol.code] == p.base)
          _Entry(
            'voice:${p.id}',
            p.name,
            p.model,
            const {ModelService.voice},
            source: p,
            createdAt: p.createdAt,
          ),
      ..._media,
    ]) {
      final id = entry.id;
      entries[id] = entry;
      for (final kind in entry.types) {
        _counts[kind] = (_counts[kind] ?? 0) + 1;
      }
      final source = entry.source;
      final edit = widget.canWrite && source != null;
      final data = (
        name: entry.name,
        model: entry.model,
        kind: entry.types.first,
        protocol: source is VoiceOutputProfile ? source.protocol : null,
        pinned: pins.contains(id),
        edit: edit,
        remove:
            edit &&
            (source is! ModelProvider || source.removable) &&
            (source is! ModelJson ||
                source['id'] != null ||
                _pluginPlatform(source)),
      );
      final old = _rows[id];
      rows[id] = old != null && old.data == data
          ? old
          : _ServiceRow(
              id,
              data,
              _act,
              key: ValueKey(source is ModelProvider ? source.id : id),
            );
    }
    _entries = entries;
    _rows = rows;
  }

  List<_Entry> _sort() {
    final all = _entries.values.toList();
    if (_order == _ServiceOrder.newest) {
      final positions = {
        for (final (index, entry) in all.indexed) entry.id: index,
      };
      all.sort((a, b) {
        final byTime = (b.createdAt ?? 0).compareTo(a.createdAt ?? 0);
        return byTime != 0
            ? byTime
            : positions[a.id]!.compareTo(positions[b.id]!);
      });
    } else if (_order == _ServiceOrder.name) {
      all.sort((a, b) {
        final byName = a.sortName.compareTo(b.sortName);
        return byName == 0 ? a.id.compareTo(b.id) : byName;
      });
    }
    return all;
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(mediaCatalogProvider(host));
    final profiles = ref.watch(
      _voiceSettings(widget.chat).select((value) => value.profiles),
    );
    final pins = ref.watch(_pins(widget.chat));
    _updateEntries(catalog.value, profiles, pins);
    final ordered = <_ServiceRow>[];
    final rest = <_ServiceRow>[];
    for (final entry in _sorted ??= _sort()) {
      if (_type != null && !entry.types.contains(_type)) continue;
      final row = _rows[entry.id]!;
      (row.data.pinned ? ordered : rest).add(row);
    }
    ordered.addAll(rest);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
          child: Row(
            spacing: 8,
            children: [
              _choiceMenu<int>(
                context,
                '服务类型',
                _pill(context, _type?.title ?? '全部'),
                () => [
                  _heading(context, '服务类型'),
                  _option(
                    context,
                    -1,
                    '全部',
                    selected: _type == null,
                    count: _entries.length,
                  ),
                  for (final kind in ModelService.values)
                    _option(
                      context,
                      kind.index,
                      kind.title,
                      selected: _type == kind,
                      count: _counts[kind] ?? 0,
                    ),
                ],
                (index) {
                  final type = index == -1 ? null : ModelService.values[index];
                  if (type != _type) setState(() => _type = type);
                },
              ),
              _choiceMenu<_ServiceOrder>(
                context,
                '排序方式',
                _pill(
                  context,
                  _order == _ServiceOrder.original ? '排序' : _order.label,
                ),
                () => [
                  _heading(context, '排序方式'),
                  for (final order in _ServiceOrder.values)
                    _option(
                      context,
                      order,
                      order.label,
                      selected: order == _order,
                    ),
                ],
                (order) {
                  if (_order != order)
                    setState(() {
                      _order = order;
                      _sorted = _sort();
                    });
                },
              ),
              const Spacer(),
              Text(
                uiLabel(context, '{0} 项', [ordered.length]),
                style: TextStyle(fontSize: 12.5, color: context.modelSubtle),
              ),
            ],
          ),
        ),
        for (final (i, row) in ordered.indexed) ...[
          if (i > 0)
            Divider(
              height: 0,
              thickness: 0,
              indent: 55,
              color: context.modelText.withValues(alpha: .09),
            ),
          row,
        ],
        if (catalog.hasError)
          TextButton(
            onPressed: () => ref.invalidate(mediaCatalogProvider(host)),
            child: Text(uiLabel(context, '重试加载媒体服务')),
          )
        else if (catalog.isLoading && !catalog.hasValue)
          const _ModelLoading(),
      ],
    );
  }
}

Widget _pill(BuildContext context, String label) {
  final colors = CompanionColors(context);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.fromLTRB(13, 4, 11, 4),
      decoration: colors.ring(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(
            uiLabel(context, label),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: colors.fg,
            ),
          ),
          RpIcon('chev_down', size: 14, color: colors.fg),
        ],
      ),
    ),
  );
}

Widget _choiceMenu<T>(
  BuildContext context,
  String label,
  Widget button,
  List<PopupMenuEntry<T>> Function() items,
  ValueChanged<T> select,
) => PopupMenuButton<T>(
  tooltip: uiLabel(context, label),
  position: PopupMenuPosition.under,
  popUpAnimationStyle: AnimationStyle.noAnimation,
  color: context.modelCard,
  surfaceTintColor: Colors.transparent,
  elevation: 8,
  shadowColor: context.dark ? Colors.black : Colors.black26,
  constraints: const BoxConstraints.tightFor(width: 176),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(21)),
  borderRadius: BorderRadius.circular(22),
  clipBehavior: Clip.antiAlias,
  menuPadding: const EdgeInsets.all(6),
  itemBuilder: (_) => items(),
  onSelected: select,
  child: button,
);

PopupMenuItem<T> _heading<T>(BuildContext context, String title) =>
    PopupMenuItem<T>(
      enabled: false,
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: context.modelSubtle,
        ),
      ),
    );

PopupMenuItem<T> _option<T>(
  BuildContext context,
  T value,
  String title, {
  required bool selected,
  int? count,
}) => PopupMenuItem<T>(
  value: value,
  height: 40,
  padding: const EdgeInsets.symmetric(horizontal: 12),
  child: Semantics(
    selected: selected,
    child: Row(
      spacing: 8,
      children: [
        Expanded(
          child: Row(
            spacing: 8,
            children: [
              Flexible(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: TextStyle(
                    fontWeight: FontWeight.w400,
                    fontSize: 14,
                    color: context.modelText,
                  ),
                ),
              ),
              if (count != null)
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.modelSubtle,
                    fontWeight: FontWeight.w400,
                  ),
                ),
            ],
          ),
        ),
        if (selected)
          RpIcon('check', size: 16, color: CompanionColors(context).fg),
      ],
    ),
  ),
);

typedef _RowData = ({
  String name,
  String? model,
  ModelService kind,
  VoicePlatform? protocol,
  bool pinned,
  bool edit,
  bool remove,
});

class _ServiceRow extends StatelessWidget {
  const _ServiceRow(this.id, this.data, this.act, {super.key});
  final String id;
  final _RowData data;
  final void Function(String, _RowAction) act;

  Future<void> _showActions(BuildContext anchor) async {
    final action = await companionMenu<_RowAction>(anchor, [
      if (data.edit) (_RowAction.edit, 'pencil', '编辑配置'),
      (
        _RowAction.pin,
        data.pinned ? 'unpin' : 'pin',
        data.pinned ? '取消置顶' : '置顶',
      ),
      if (data.remove) (_RowAction.delete, 'trash', '删除'),
    ], separateBefore: data.remove ? const {_RowAction.delete} : null);
    if (anchor.mounted && action != null) act(id, action);
  }

  Widget _icon() {
    if (data.protocol case final protocol?) {
      return ServiceIcon(protocol.icon, 22);
    }
    final provider = id.substring(id.indexOf(':') + 1);
    final model = data.model ?? '';
    if (data.kind != ModelService.chat &&
        ModelIdentityIcon.assetFor(
              provider,
              providerName: data.name,
              model: model,
            ) ==
            null) {
      return ServiceIcon('service-type-${data.kind.name}', 22);
    }
    return ModelIdentityIcon(
      provider,
      providerName: data.name,
      model: model,
      size: 22,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.modelText;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: data.edit ? () => act(id, _RowAction.edit) : null,
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 8, 6, 8),
          constraints: const BoxConstraints(minHeight: 60),
          child: Row(
            children: [
              SizedBox.square(dimension: 24, child: Center(child: _icon())),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [
                    Row(
                      spacing: 5,
                      children: [
                        Flexible(
                          child: Text(
                            data.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: text,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              height: 1.3,
                            ),
                          ),
                        ),
                        if (data.pinned)
                          RpIcon('pin', size: 13, color: context.modelSubtle),
                      ],
                    ),
                    if (data.model case final model? when model.isNotEmpty)
                      Text(
                        model,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: text.withValues(alpha: .56),
                          fontSize: 12.5,
                          fontFamily: 'monospace',
                          height: 1.3,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 9),
              Builder(
                builder: (anchor) => Tooltip(
                  message: '更多',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _showActions(anchor),
                    child: SizedBox.square(
                      dimension: 44,
                      child: Center(
                        child: RpIcon(
                          'more_h',
                          size: 20,
                          color: context.modelSubtle,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
