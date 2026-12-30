part of 'settings.dart';

class _AuxiliarySettings extends StatelessWidget {
  const _AuxiliarySettings(this.chat);
  final ChatState chat;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _menuBackground(context),
    body: SafeArea(
      child: Column(
        children: [
          const SettingsTopBar('辅助模型'),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: chat.dshStatus,
              builder: (context, status, _) {
                final host = chat.dshConnection;
                if (host != null)
                  return _AuxiliaryForm(host, key: ObjectKey(host));
                if (status == DshHostStatus.starting) {
                  return const Center(child: CircularProgressIndicator());
                }
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(uiLabel(context, '连接本机服务后可设置辅助模型')),
                      if (chat.localDshEnabled)
                        TextButton(
                          onPressed: () => _openService(context, chat),
                          child: Text(uiLabel(context, '本机服务')),
                        ),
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

class _AuxiliaryForm extends StatefulWidget {
  const _AuxiliaryForm(this.host, {super.key});
  final DshRemote host;

  @override
  State<_AuxiliaryForm> createState() => _AuxiliaryFormState();
}

class _AuxiliaryFormState extends State<_AuxiliaryForm> {
  static const _ns = 'auxiliary-model';
  static const _auto = 'automatic';
  late Future<void> _loading = _load();
  late ModelJson _doc;
  late ChatModelCatalog _catalog;
  late ModelRoute? _automatic;
  late bool _writable;
  bool _saving = false;

  ModelRoute? _route(Object? value) => switch (value) {
    {'provider': final String provider, 'model': final String model} => (
      provider,
      model,
    ),
    _ => null,
  };

  // Only load on entry, host change or explicit retry. The sheet, keyboard
  // and effort changes reuse the same provider groups and route index.
  Future<void> _load() async {
    final (settings, models) = await (
      widget.host.describeSettings(),
      widget.host.modelCatalog(),
    ).wait;
    if (!mounted) return;
    _doc = (settings['namespaces'] as List).cast<ModelJson>().firstWhere(
      (row) => row['ns'] == _ns,
    );
    _writable = settings['writable'] == true;
    _catalog = ChatModelCatalog(models, settings);
    final preview = models['auxiliaryAutomatic'];
    _automatic = _route(preview == 'primary' ? models['default'] : preview);
  }

  Map get _value => _doc['value'] as Map;
  ModelRoute? get _selected => _route(_value['model']);
  String get _effort => _value['reasoningEffort'] as String? ?? '';

  Future<void> _save(List<ModelJson> operations) async {
    if (!mounted || _saving || !_writable) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.host.mutateSettings(
        _ns,
        _doc['revision'] as int,
        operations,
      );
      widget.host.translationChanged();
      if (mounted) _doc = saved;
    } catch (error) {
      if (!mounted) return;
      if (error is DshRemoteError && error.code == 'settings/conflict') {
        _loading = _load();
        designNotice(context, '配置已更新，请重新选择');
      } else {
        designNotice(context, '未能保存辅助模型设置，请重试');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static const _resetEffort = <String, Object?>{
    'op': 'unset',
    'path': ['reasoningEffort'],
  };

  Future<void> _pickModel() async {
    final selected = _selected;
    final choice = await showModelOverlay<Object>(
      context,
      (_) => _AuxiliaryPicker(_catalog, selected),
      sheetHeight: .82,
    );
    if (!mounted || choice == null || choice == (selected ?? _auto)) return;
    await _save([
      {
        'op': 'set',
        'path': ['model'],
        'value': switch (choice) {
          (String provider, String model) => {
            'provider': provider,
            'model': model,
          },
          _ => _auto,
        },
      },
      if (_effort.isNotEmpty) _resetEffort,
    ]);
  }

  Future<void> _pickEffort(
    BuildContext anchor,
    Map<String, String> levels,
  ) async {
    final choice = await chooseModelOption<String>(anchor, '推理等级', [
      for (final e in levels.entries) (e.key, e.value),
    ], _effort);
    if (!mounted || choice == null || choice == _effort) return;
    await _save([
      choice.isEmpty
          ? _resetEffort
          : {
              'op': 'set',
              'path': ['reasoningEffort'],
              'value': choice,
            },
    ]);
  }

  Widget _fields(BuildContext context) {
    final selected = _selected;
    final row = _catalog.byRoute[selected ?? _automatic];
    final raw = (row?.details['reasoning'] as Map?)?['efforts'] as List?;
    final levels = <String, String>{
      '': '默认',
      for (final item in raw?.whereType<Map>() ?? const <Map>[])
        if (item['id'] case final String id) id: item['name'] as String? ?? id,
    };
    final canSave = _writable && !_saving;
    final model = selected == null
        ? '自动'
        : row == null
        ? '不可用 · ${selected.$2}'
        : '${row.name} · ${_catalog.providerNames[selected.$1] ?? selected.$1}';
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        SettingsRows([
          _choice('默认辅助模型', model, canSave ? _pickModel : null),
          Builder(
            builder: (anchor) => _choice(
              '推理等级',
              levels[_effort] ?? '不可用 · $_effort',
              canSave && (levels.length > 1 || _effort.isNotEmpty)
                  ? () => _pickEffort(anchor, levels)
                  : null,
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
          child: Text(
            uiLabel(context, !_writable
                ? '当前连接只允许查看设置。'
                : '用于生成会话标题、自动审查等任务。插件单独指定的模型优先。'
                      '${selected == null ? '\n自动按配置顺序选择第一个可用模型，都不可用时使用主模型。' : ''}'),
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: context.secondaryText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _choice(String title, String value, VoidCallback? onTap) => ListTile(
    title: Text(
      uiLabel(context, title),
      style: TextStyle(fontSize: 16, color: context.foreground),
    ),
    subtitle: Text(
      uiLabel(context, value),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 14, color: context.secondaryText),
    ),
    trailing: companionIcon('chevR', 16, context.subtle),
    enabled: onTap != null,
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _loading,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done)
        return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError)
        return Center(
          child: TextButton(
            onPressed: () => setState(() => _loading = _load()),
            child: Text(uiLabel(context, '无法读取辅助模型，点此重试')),
          ),
        );
      return _fields(context);
    },
  );
}

class _AuxiliaryPicker extends StatelessWidget {
  const _AuxiliaryPicker(this.catalog, this.selected);
  final ChatModelCatalog catalog;
  final ModelRoute? selected;

  @override
  Widget build(BuildContext context) => ModelSheet(
    '默认辅助模型',
    CustomScrollView(
      shrinkWrap: true,
      slivers: [
        SliverToBoxAdapter(
          child: ModelSheetRow(
            title: '自动',
            subtitle: '按配置顺序选择第一个可用模型，都不可用时使用主模型。',
            selected: selected == null,
            leading: const RpIcon('settings_auxiliary'),
            onTap: () => Navigator.pop(context, 'automatic'),
          ),
        ),
        for (final group in catalog.groups)
          if (group.models.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 4),
                child: Text(
                  catalog.providerNames[group.id] ?? group.name,
                  style: TextStyle(fontSize: 13, color: context.secondaryText),
                ),
              ),
            ),
            SliverList.builder(
              itemCount: group.models.length,
              itemBuilder: (context, index) {
                final row = group.models[index];
                return ModelSheetRow(
                  title: row.name,
                  selected: row.route == selected,
                  onTap: () => Navigator.pop(context, row.route),
                );
              },
            ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    ),
  );
}
