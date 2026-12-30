part of 'plugins.dart';

enum _Builtin {
  speech(
    '语音输入',
    '选择在手机上转写，或将录音发送到 DeepSeek 云端。',
    LibraryGlyph.voice,
    'speech-to-text',
  ),
  reading('语音朗读', '使用 DeepSeek 云端音色朗读消息', LibraryGlyph.voice, 'text-to-speech'),
  translation(
    '思考过程机器翻译',
    '展开后将思考内容发给所选翻译服务',
    LibraryGlyph.translate,
    'cot-translation',
  ),
  web('网页搜索与获取', '选择搜索和读取网页的服务', LibraryGlyph.search, 'web'),
  agents('子智能体', '设置并行数量、递归深度和使用的模型', LibraryGlyph.spark, 'subagent'),
  loop('Agent 循环', '设置同一步可并行调用的工具数量', LibraryGlyph.refresh, 'agent-loop'),
  shell('终端', '限制命令运行时间和输出大小', LibraryGlyph.code, 'bash-sandbox'),
  titles('会话标题', '选择如何为新对话生成标题', LibraryGlyph.notebook, 'relink-session-title');

  const _Builtin(this.title, this.description, this.icon, this.ns);
  final String title, description, ns;
  final LibraryGlyph icon;
}

(String, Widget) _builtinRow(
  BuildContext context,
  DshRemote? remote,
  _Builtin item, {
  _FeatureSwitch? feature,
  ChatState? readerChat,
}) => (
  item.title,
  _CatalogLink(
    title: item.title,
    icon: item.icon,
    feature: feature,
    fixed:
        feature == null &&
        item != _Builtin.translation &&
        item != _Builtin.speech,
    art:
        const {
          _Builtin.speech,
          _Builtin.reading,
          _Builtin.translation,
        }.contains(item)
        ? item.name
        : null,
    onTap: () {
      if (remote == null) return designNotice(context, '请先连接 DSH');
      Navigator.push(
        context,
        libraryRoute<void>(
          context,
          (_) => _BuiltinPage(item, remote, feature, readerChat),
        ),
      );
    },
  ),
);

class _PluginPage extends StatelessWidget {
  const _PluginPage(this.title, this.body, {this.actions = const []});
  final String title;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: LibraryColors(context).page,
    body: SafeArea(
      child: Column(
        children: [
          LibraryHeader(title, actions: actions),
          Expanded(child: body),
        ],
      ),
    ),
  );
}

Future<void> _openStickerRoles(BuildContext context, ChatState chat) {
  const title = '表情包';
  final roles = chat.roles;
  return Navigator.push(
    context,
    libraryRoute<void>(
      context,
      (page) => _PluginPage(
        title,
        roles.isEmpty
            ? Center(child: Text(uiLabel(context, '请先添加角色')))
            : ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: roles.length,
                itemBuilder: (context, i) {
                  final name = roles[i].name;
                  return ListTile(
                    title: Text(name),
                    trailing: const LibraryIcon(LibraryGlyph.chev),
                    onTap: () {
                      final remote = chat.dshConnection;
                      if (remote == null) return designNotice(page, '请先连接 DSH');
                      try {
                        final id = chat.roleIdFor(name, bindStore: true);
                        Navigator.push(
                          page,
                          libraryRoute<void>(
                            page,
                            (_) => _PluginPage(
                              name,
                              StickerPluginPage(remote: remote, roleId: id),
                            ),
                          ),
                        );
                      } on DshRemoteError catch (e) {
                        designNotice(page, e.message);
                      }
                    },
                  );
                },
              ),
      ),
    ),
  );
}

typedef _SettingsMap = Map<String, Object?>;
typedef _SettingKey = (String, String);
const _selection = 'subagent-model-selection-settings';
const _translationModel = 'auxiliary-model-translation';
const _titleModel = 'auxiliary-model-session-title';
const _webApi = 'web-deepseek-api';

class _BuiltinPage extends StatefulWidget {
  const _BuiltinPage(this.item, this.host, this.feature, this.readerChat);
  final ChatState? readerChat;
  final _FeatureSwitch? feature;
  final _Builtin item;
  final DshRemote host;
  @override
  State<_BuiltinPage> createState() => _BuiltinPageState();
}

class _BuiltinPageState extends State<_BuiltinPage> {
  final _docs = <String, _SettingsMap>{};
  final _draft = <_SettingKey, Object?>{};
  final _canSave = ValueNotifier(false);
  final _form = GlobalKey<FormState>();
  final _models = <(String, String), String>{};
  final _efforts = <(String, String), Map<String, String>>{};
  Object? _primary, _automatic;
  Object? _route(Object? model) => switch (model) {
    {'provider': final String provider, 'model': final String id} => (
      provider,
      id,
    ),
    _ => model,
  };
  _SettingsMap _providers = const {};
  String? _readerRole;
  late Future<void> _loading = _load();
  bool _saving = false;
  String get ns =>
      widget.item == _Builtin.shell && !_docs.containsKey('bash-sandbox')
      ? 'pwsh-sandbox'
      : widget.item.ns;

  @override
  void dispose() {
    _canSave.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final item = widget.item;
    final host = widget.host;
    final (settings, providers, models) = await (
      host.describeSettings(),
      item == _Builtin.web
          ? host.webProviders()
          : item == _Builtin.reading
          ? host.featureStatus('readAloud')
          : item == _Builtin.speech
          ? host.speechCatalog()
          : Future.value(<String, Object?>{}),
      item == _Builtin.agents ||
              item == _Builtin.titles ||
              item == _Builtin.translation
          ? host.modelCatalog().onError((_, _) => <String, Object?>{})
          : Future.value(<String, Object?>{}),
    ).wait;
    if (!mounted) return;
    _docs.clear();
    for (final doc in (settings['namespaces'] as List).cast<_SettingsMap>()) {
      _docs[doc['ns'] as String] = doc;
    }
    if (!_docs.containsKey(ns)) throw StateError(ns);
    _providers = providers;
    final chat = widget.readerChat;
    if (chat != null) {
      final role = chat.savedRole(chat.activeRole);
      if (role != null && role.voiceOutput == VoiceOutputSettings.deepSeekId) {
        _readerRole = role.name;
      }
    }
    _models.clear();
    _efforts.clear();
    _primary = _route(models['default']);
    _automatic = _route(models['auxiliaryAutomatic']);
    if (models.isNotEmpty) {
      final catalog = ChatModelCatalog(models, settings);
      for (final group in catalog.groups) {
        for (final row in group.models) {
          if (item == _Builtin.translation) {
            final efforts =
                (row.details['reasoning'] as Map?)?['efforts'] as List?;
            if (efforts != null)
              _efforts[row.route] = {
                for (final level in efforts.cast<Map>())
                  if (level['id'] case final String id)
                    id: level['name'] as String? ?? id,
              };
          }
          _models[row.route] =
              '${row.name} · ${catalog.providerNames[group.id] ?? group.name}';
        }
      }
    }
  }

  Object? _original(_SettingKey key) {
    if (_readerRole case final String name when key == (ns, 'voice')) {
      final voice = widget.readerChat!.savedRole(name)?.accountVoice;
      return voice?.provider == VoiceOutputSettings.deepSeekId ? voice!.id : '';
    }
    return (_docs[key.$1]?['value'] as Map?)?[key.$2];
  }

  Object? _get(String key, [String? section]) {
    final id = (section ?? ns, key);
    return _draft.containsKey(id) ? _draft[id] : _original(id);
  }

  void _edit(
    String key,
    Object? value, {
    String? section,
    bool rebuild = true,
  }) {
    final id = (section ?? ns, key);
    final original = _original(id);
    if (original == value ||
        (original is Map && value is Map && mapEquals(original, value))) {
      _draft.remove(id);
    } else {
      _draft[id] = value;
    }
    _canSave.value = _draft.isNotEmpty;
    if (rebuild) setState(() {});
  }

  Future<void> _save() async {
    if (_saving || _form.currentState?.validate() == false) return;
    if (widget.item == _Builtin.agents &&
        _get('enabled', _selection) == true &&
        (_get('allowedModels', _selection) as List? ?? []).isEmpty) {
      designNotice(context, '请至少选择一个允许使用的模型');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      if (_readerRole case final String name) {
        final chat = widget.readerChat!;
        final role = chat.savedRole(name);
        final voice = _draft[(ns, 'voice')] as String?;
        if (role == null ||
            chat.activeRole != name ||
            role.voiceOutput != VoiceOutputSettings.deepSeekId ||
            widget.host != chat.dshConnection ||
            voice == null) {
          throw StateError('role changed');
        }
        final error = await chat.saveRole(
          role.copyWith(
            accountVoice: voice.isEmpty
                ? null
                : RoleVoiceSelection(role.voiceOutput, voice, voice),
            clearAccountVoice: voice.isEmpty,
          ),
          previousName: name,
          preserveDescription: true,
        );
        if (error != null) throw DshRemoteError('voice/save', error);
        _draft.remove((ns, 'voice'));
      }
      final sections = _draft.keys.map((k) => k.$1).toSet();
      if (sections.remove('relink-session-title'))
        sections.add('relink-session-title');
      for (final section in sections) {
        final keys = _draft.keys.where((k) => k.$1 == section).toList();
        final result = await widget.host.mutateSettings(
          section,
          _docs[section]!['revision'] as int,
          [
            for (final key in keys)
              {
                'op': _draft[key] == null ? 'unset' : 'set',
                'path': [key.$2],
                if (_draft[key] != null) 'value': _draft[key],
              },
          ],
        );
        _docs[section] = result;
        for (final key in keys) {
          _draft.remove(key);
        }
      }
      if (widget.item == _Builtin.translation) widget.host.translationChanged();
      if (mounted && _form.currentState != null) designNotice(context, '已保存');
    } catch (e) {
      if (!mounted) return;
      if (_form.currentState == null) rethrow;
      if (mounted) designNotice(context, _pluginError(e, '保存失败，请重新打开后重试'));
    } finally {
      if (mounted) {
        _canSave.value = _draft.isNotEmpty;
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _native(context);
        if (snapshot.connectionState != ConnectionState.done)
          return Scaffold(
            backgroundColor: _pluginPageColor(context),
            body: const SafeArea(
              child: Column(
                children: [
                  Align(alignment: Alignment.centerLeft, child: BackButton()),
                  Expanded(
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  ),
                ],
              ),
            ),
          );
        final item = widget.item;
        final host = widget.host;
        final flag = item == _Builtin.reading
            ? 'readAloud'
            : item == _Builtin.translation
            ? 'translation'
            : null;
        return _DetailWeb(
          id: ns,
          title: item.title,
          description: item.description,
          form: this,
          fallback: _native,
          art: flag != null || item == _Builtin.speech ? item.name : null,
          actions: {
            if (item == _Builtin.speech)
              '管理语音包': () async {
                await _showPluginSheet<void>(
                  context,
                  (_) => _PluginSheet(
                    title: '语音输入',
                    busy: false,
                    children: [_VoicePlugin(remote: host)],
                  ),
                );
              },
          },
          toggle: widget.feature?.apply,
        );
      },
    );
  }

  Widget _native(BuildContext context) => _PluginPage(
    widget.item.title,
    FutureBuilder<void>(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(
            child: TextButton(
              onPressed: () => setState(() => _loading = _load()),
              child: Text(uiLabel(context, '无法读取设置，点按重试')),
            ),
          );
        if (snapshot.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator.adaptive());
        final c = LibraryColors(context);
        return AbsorbPointer(
          absorbing: _saving,
          child: Form(
            key: _form,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 18),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: c.card,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Center(
                            child: LibraryIcon(widget.item.icon, color: accent),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            uiLabel(context, widget.item.description),
                            style: c.text(14, FontWeight.w400, c.soft),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ..._fields(),
                ],
              ),
            ),
          ),
        );
      },
    ),
    actions: [
      ValueListenableBuilder(
        valueListenable: _canSave,
        builder: (_, dirty, _) => TextButton(
          onPressed: dirty && !_saving ? _save : null,
          child: Text(uiLabel(context, _saving ? '保存中' : '保存')),
        ),
      ),
    ],
  );

  final _editors = <FutureOr<void> Function(Object?)>[];
  List<Map<String, Object?>>? _webRows;
  void _webField(
    String label,
    String type,
    Object? value,
    FutureOr<void> Function(Object?) edit, {
    Map<String, Object?> options = const {},
  }) {
    _webRows!.add({
      'key': _editors.length,
      'label': uiLabel(context, label),
      'type': type,
      'value': value,
      ...options,
    });
    _editors.add(edit);
  }

  Future<void> _onWebEdit(int index, Object? value) async {
    if (_saving) throw StateError('saving');
    await _editors[index](value);
  }

  Map<String, Object?> _webSchema() {
    _editors.clear();
    final rows = <Map<String, Object?>>[];
    _webRows = rows;
    try {
      _fields();
    } finally {
      _webRows = null;
    }
    return {
      'rows': rows,
      'dirty': _draft.isNotEmpty,
      'local':
          widget.item == _Builtin.speech &&
          (_get('defaultProvider') ?? 'sensevoice-local') ==
              'sensevoice-local' &&
          !_draft.containsKey((ns, 'defaultProvider')),
    };
  }

  Widget _section(String title, List<Widget> rows, {String? note}) {
    if (_webRows != null) {
      if (note != null)
        _webRows!.add({'type': 'note', 'label': uiLabel(context, note)});
      return const SizedBox.shrink();
    }
    final c = LibraryColors(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            child: Text(
              uiLabel(context, title),
              style: c.text(13, FontWeight.w500, c.soft),
            ),
          ),
          Material(
            color: c.card,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: c.line,
                    ),
                  row,
                ],
              ],
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
              child: Text(
                uiLabel(context, note),
                style: c
                    .text(13, FontWeight.w400, c.soft)
                    .copyWith(height: 1.5),
              ),
            ),
        ],
      ),
    );
  }

  Widget _number(
    String key,
    String label, {
    int min = 1,
    int max = 9007199254740991,
    String? section,
  }) {
    final current = _get(key, section);
    if (_webRows != null) {
      final limit = key == 'timeoutMs'
          ? (_get('maxTimeoutMs') as int? ?? max)
          : max;
      _webField(label, 'number', current, (v) {
        if (v is! int || v < min || v > limit) throw const FormatException();
        _edit(key, v, section: section, rebuild: false);
      }, options: {'min': min, 'max': limit});
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: TextFormField(
        key: ValueKey(key),
        initialValue: current?.toString(),
        keyboardType: TextInputType.number,
        textAlign: TextAlign.end,
        decoration: InputDecoration(
          border: InputBorder.none,
          prefixIcon: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Text(
              uiLabel(context, label),
              style: LibraryColors(context).text(15, FontWeight.w400),
            ),
          ),
        ),
        validator: (s) {
          final value = int.tryParse(s?.trim() ?? '');
          if (value == null || value < min || value > max)
            return max == 9007199254740991
                ? '请填写不小于 $min 的整数'
                : '请输入 $min 到 $max 之间的整数';
          if (key == 'timeoutMs' &&
              value > ((_get('maxTimeoutMs') as int?) ?? max))
            return '超时不能超过最长运行时间';
          return null;
        },
        onChanged: (s) => _edit(
          key,
          int.tryParse(s.trim()) ?? s,
          section: section,
          rebuild: false,
        ),
      ),
    );
  }

  Widget _toggle(String key, String label, {String? section}) {
    final value = _get(key, section) == true;
    if (_webRows != null) {
      _webField(
        label,
        'checkbox',
        value,
        (v) => _edit(key, v as bool, section: section, rebuild: false),
      );
      return const SizedBox.shrink();
    }
    void toggle() => _edit(key, !value, section: section);
    return ListTile(
      title: Text(
        uiLabel(context, label),
        style: LibraryColors(context).text(15, FontWeight.w400),
      ),
      onTap: toggle,
      trailing: RelinkToggle(label, value: value, onTap: toggle),
    );
  }

  Widget _pick<T extends Object>(
    String label,
    T value,
    Map<T, String> choices,
    FutureOr<void> Function(T) onPick, {
    bool enabled = true,
    T? unavailable,
  }) {
    if (_webRows != null) {
      final keys = choices.keys.toList();
      _webField(
        label,
        'select',
        keys.indexOf(value),
        (v) async {
          final choice = keys[v as int];
          if (!enabled || choice == unavailable) throw const FormatException();
          if (choice != value) await onPick(choice);
        },
        options: {
          'choices': [
            for (final entry in choices.entries)
              entry.key is (String, String)
                  ? entry.value
                  : uiLabel(context, entry.value),
          ],
          'disabled': !enabled,
          'missing': keys.indexWhere((key) => key == unavailable),
        },
      );
      return const SizedBox.shrink();
    }
    final c = LibraryColors(context);
    return ListTile(
      enabled: enabled,
      title: Text(
        uiLabel(context, choices[value] ?? value.toString()),
        style: c.text(15, FontWeight.w500, enabled ? null : c.soft),
      ),
      trailing: const LibraryIcon(LibraryGlyph.chev, size: 17),
      onTap: !enabled
          ? null
          : () async {
              final selected = await _showPluginSheet<T>(
                context,
                (sheet) => _PluginSheet(
                  title: label,
                  busy: false,
                  children: [
                    for (final item in choices.entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(uiLabel(context, item.value)),
                        trailing: item.key == value
                            ? const Icon(Icons.check_rounded, color: accent)
                            : null,
                        enabled: item.key != unavailable,
                        onTap: item.key == unavailable
                            ? null
                            : () => Navigator.pop(sheet, item.key),
                      ),
                  ],
                ),
              );
              if (selected != null && mounted && selected != value)
                onPick(selected);
            },
    );
  }

  Widget _provider(bool search) {
    final label = search ? '网页搜索提供方' : '网页获取提供方';
    final key = search ? 'searchProvider' : 'fetchProvider';
    final current = _get(key) as String? ?? (search ? '' : 'http');
    final options = <String, String>{if (search) '': '自动选择'};
    final notes = <String, String>{
      '': '跟随对话模型。DeepSeek 模型使用 DeepSeek 服务端搜索，其他模型使用 DeepSeek Search API。',
    };
    const labels = {
      'deepseek-official': 'DeepSeek 服务端搜索',
      'deepseek-search-api': 'DeepSeek Search API',
      'http': '本机直接获取',
      'deepseek-fetch-api': 'DeepSeek Fetch API',
    };
    String? local(Object? text) => switch (text) {
      String s => s,
      Map m =>
        (m[Localizations.localeOf(context).languageCode] ?? m['en'] ?? m['zh'])
            as String?,
      _ => null,
    };
    for (final provider
        in (_providers[search ? 'search' : 'fetch'] as List).cast<Map>()) {
      final id = provider['id'] as String;
      options[id] = local(provider['title']) ?? labels[id] ?? id;
      if (local(provider['description']) case final text?) notes[id] = text;
    }
    return _section(
      label,
      [
        _pick(
          label,
          current,
          options,
          (id) => _edit(key, id.isEmpty ? null : id),
        ),
      ],
      note:
          notes[current] ??
          (options.containsKey(current) ? null : '当前提供方不可用，请重新选择'),
    );
  }

  Widget _model(bool title) {
    final key = title ? 'model' : 'defaultModel';
    final section = title ? _titleModel : _selection;
    final selected = _get(key, section);
    final current = selected is Map
        ? (selected['provider'] as String, selected['model'] as String)
        : selected ?? '';
    final options = <Object, String>{
      '': title ? '跟随辅助模型' : '与父 Agent 相同',
      if (title) 'primary': '跟随对话模型',
      ..._models,
    };
    if (selected == 'auxiliary') options['auxiliary'] = '使用辅助模型';
    if (selected is Map)
      options.putIfAbsent(current, () => selected['model'] as String);
    final label = title ? '标题模型' : '子智能体默认模型';
    return _section(label, [
      _pick<Object>(label, current, options, (choice) {
        _edit(key, switch (choice) {
          '' => null,
          (String provider, String model) => {
            'provider': provider,
            'model': model,
          },
          _ => choice,
        }, section: section);
      }),
    ]);
  }

  Future<void> _writeTranslationModel(Object model, {String? effort}) async {
    if (_saving) return;
    final host = widget.host;
    setState(() => _saving = true);
    try {
      _docs[_translationModel] = await host.mutateSettings(
        _translationModel,
        _docs[_translationModel]!['revision'] as int,
        [
          if (effort == null)
            {
              'op': 'set',
              'path': ['model'],
              'value': switch (model) {
                (String provider, String id) => {
                  'provider': provider,
                  'model': id,
                },
                _ => model,
              },
            },
          if (effort == null || effort.isEmpty)
            {
              'op': 'unset',
              'path': ['reasoningEffort'],
            }
          else
            {
              'op': 'set',
              'path': ['reasoningEffort'],
              'value': effort,
            },
        ],
      );
      host.translationChanged();
    } catch (e) {
      if (mounted) designNotice(context, _pluginError(e, '无法保存翻译模型，请重新打开后重试'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<Widget> _translationFields() {
    final model = _route(_get('model', _translationModel)) ?? 'auxiliary';
    final selected = model == 'auxiliary'
        ? _route(_get('model', 'auxiliary-model')) ?? 'automatic'
        : model;
    final resolved = selected == 'automatic' ? _automatic : selected;
    final preview = resolved == 'primary' ? _primary : resolved;
    final efforts = preview is (String, String)
        ? _efforts[preview] ?? const <String, String>{}
        : const <String, String>{};
    final level = _get('reasoningEffort', _translationModel) as String? ?? '';
    final missing = level.isNotEmpty && !efforts.containsKey(level);
    final options = <Object, String>{
      'auxiliary': '使用辅助模型',
      'primary': '使用主模型',
      ..._models,
    };
    final unavailable = !options.containsKey(model);
    if (unavailable && model is (String, String))
      options[model] = '不可用 · ${model.$1}/${model.$2}';
    return [
      _section('翻译模型', [
        _pick<Object>(
          '翻译模型',
          model,
          options,
          (choice) => _writeTranslationModel(choice),
          unavailable: unavailable ? model : null,
        ),
      ]),
      _section('推理等级', [
        _pick(
          '推理等级',
          level,
          {
            '': efforts.isEmpty ? '默认' : '默认（${efforts.values.first}）',
            if (missing) level: '不可用 · $level',
            ...efforts,
          },
          (v) => _writeTranslationModel(model, effort: v),
          enabled: efforts.isNotEmpty || level.isNotEmpty,
          unavailable: missing ? level : null,
        ),
      ], note: '主模型跟随当前对话，推理等级按默认主模型预览。实际模型不支持所选等级时，翻译会失败。'),
    ];
  }

  Widget _allowedModels() {
    final allowed = (_get('allowedModels', _selection) as List? ?? [])
        .cast<Map>();
    final routes = {
      for (final row in allowed)
        (row['provider'] as String, row['model'] as String),
    };
    final choices = {for (final route in routes) route: route.$2, ..._models};
    if (_webRows != null) {
      for (final route in choices.keys) {
        _webField(choices[route]!, 'checkbox', routes.contains(route), (v) {
          if (v == true) {
            routes.add(route);
          } else {
            routes.remove(route);
          }
          _edit(
            'allowedModels',
            [
              for (final r in routes) {'provider': r.$1, 'model': r.$2},
            ],
            section: _selection,
            rebuild: false,
          );
        });
      }
      if (choices.isEmpty)
        _webRows!.add({
          'type': 'note',
          'label': uiLabel(context, '请先在模型设置里添加模型'),
        });
      return const SizedBox.shrink();
    }
    return _section('允许使用的模型', [
      if (choices.isEmpty)
        ListTile(title: Text(uiLabel(context, '请先在模型设置里添加模型'))),
      for (final (provider, model) in choices.keys)
        CheckboxListTile(
          title: Text(choices[(provider, model)]!),
          value: routes.contains((provider, model)),
          onChanged: (enable) {
            final next = {...routes};
            if (enable == true) {
              next.add((provider, model));
            } else {
              next.remove((provider, model));
            }
            _edit('allowedModels', [
              for (final route in next)
                {'provider': route.$1, 'model': route.$2},
            ], section: _selection);
          },
        ),
    ]);
  }

  Widget _noVoices() {
    _webRows!.add({'type': 'note', 'label': uiLabel(context, '当前没有可用音色')});
    return const SizedBox.shrink();
  }

  Widget _webLanguage() {
    _webField('目标语言', 'text', _get('targetLanguage') ?? 'auto', (v) {
      final code = (v as String).trim();
      if (!RegExp(
        r'^(?:auto|[a-zA-Z]{2,8}(?:-[a-zA-Z0-9]{1,8})*)$',
      ).hasMatch(code))
        throw const FormatException();
      _edit('targetLanguage', code, rebuild: false);
    });
    return const SizedBox.shrink();
  }

  List<Widget> _fields() {
    const billing = {
      'auto': '自动选择',
      'account': 'DeepSeek 账号',
      'api-key': 'API Key',
    };
    switch (widget.item) {
      case _Builtin.translation:
        const providers = {'bing': 'Bing', 'google': 'Google', 'llm': '所选模型'};
        final provider = _get('provider') as String? ?? 'bing';
        return [
          _section(
            '翻译服务',
            [
              _pick(
                '翻译服务',
                provider,
                providers,
                (value) => _edit('provider', value),
              ),
            ],
            note:
                '思考内容可能包含私人对话或代码。Bing 和 Google 无需登录或 API Key，匿名请求可能受限。选择「所选模型」并保存后，翻译模型设置才会生效。',
          ),
          _section('目标语言', [
            if (_webRows != null)
              _webLanguage()
            else
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: TextFormField(
                  initialValue: _get('targetLanguage') as String? ?? 'auto',
                  autocorrect: false,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    hintText: 'auto',
                  ),
                  validator: (v) =>
                      RegExp(
                        r'^(?:auto|[a-zA-Z]{2,8}(?:-[a-zA-Z0-9]{1,8})*)$',
                      ).hasMatch(v?.trim() ?? '')
                      ? null
                      : '请输入 auto 或有效的语言代码',
                  onChanged: (v) =>
                      _edit('targetLanguage', v.trim(), rebuild: false),
                ),
              ),
          ], note: 'auto 跟随界面语言，也可填写 zh、en、ja 等语言代码。'),
          if (_docs.containsKey(_translationModel)) ..._translationFields(),
        ];
      case _Builtin.reading:
        final info = _providers['provider'] as Map?;
        final voices = (info?['voices'] as List? ?? const []).cast<String>();
        return [
          _section(
            '朗读音色',
            [
              if (voices.isNotEmpty)
                _pick(
                  '朗读音色',
                  _get('voice') as String? ?? info!['voice'] as String,
                  {
                    if (_readerRole != null) '': '未选择',
                    for (final v in voices) v: v,
                  },
                  (v) => _edit('voice', v),
                )
              else
                _webRows == null
                    ? ListTile(title: Text(uiLabel(context, '当前没有可用音色')))
                    : _noVoices(),
            ],
            note: [
              if (_readerRole == null)
                uiLabel(context, '仅当角色选择 DeepSeek 时，朗读和通话才会使用此服务。')
              else
                uiLabel(context, '正在设置「{0}」的音色，朗读和通话共用。', [_readerRole!]),
              uiLabel(context, '合成时，文字会发送给 DeepSeek。需要登录或配置 API Key。'),
            ].join(' '),
          ),
        ];
      case _Builtin.speech:
        final selected =
            _get('defaultProvider') as String? ?? 'sensevoice-local';
        final local = selected == 'sensevoice-local';
        final providers = (_providers['providers'] as List).cast<Map>();
        final languages =
            (providers
                            .where((item) => item['id'] == selected)
                            .firstOrNull?['languages']
                        as List? ??
                    ['auto'])
                .cast<String>();
        const labels = {
          'auto': '自动识别',
          'zh': '中文',
          'en': '英语',
          'yue': '粤语',
          'ja': '日语',
          'ko': '韩语',
        };
        return [
          _section('识别服务', [
            _pick(
              '识别服务',
              selected,
              {
                for (final p in providers)
                  p['id'] as String: p['id'] == 'sensevoice-local'
                      ? 'SenseVoice · 本机识别'
                      : 'DeepSeek · 云端识别',
              },
              (id) {
                _edit('language', 'auto', rebuild: false);
                _edit('defaultProvider', id);
              },
            ),
          ], note: local ? '录音在手机上转写。' : '录音将发送给 DeepSeek，需要登录或配置 API Key。'),
          _section('识别语言', [
            _pick('识别语言', _get('language') as String? ?? 'auto', {
              for (final lang in languages) lang: labels[lang] ?? lang,
            }, (v) => _edit('language', v)),
          ]),
          if (local && !_draft.containsKey((ns, 'defaultProvider')))
            _VoicePlugin(remote: widget.host),
        ];
      case _Builtin.web:
        return [
          _provider(true),
          _provider(false),
          if (_docs.containsKey(_webApi)) ...[
            for (final (field, label) in [
              ('searchBilling', '搜索计费方式'),
              ('fetchBilling', '网页获取计费方式'),
            ])
              if (_get(field, _webApi) case final String current)
                _section(label, [
                  _pick(
                    label,
                    current,
                    billing,
                    (v) => _edit(field, v, section: _webApi),
                  ),
                ]),
            _section('DeepSeek Search API', [
              _number('count', '返回结果数', max: 50, section: _webApi),
              _number('searchRequestsPerSecond', '每秒搜索次数', section: _webApi),
              _toggle('sendOriginalQuestion', '发送原始问题', section: _webApi),
            ]),
          ],
        ];
      case _Builtin.agents:
        return [
          _section('运行限制', [
            _number('maxDepth', '最大递归深度', min: 0),
            _number('maxActiveSubagents', '子智能体并行数量上限'),
          ]),
          if (_docs.containsKey(_selection)) ...[
            _model(false),
            _section('模型选择', [
              _toggle('enabled', '允许 Agent 为子智能体选择模型', section: _selection),
            ], note: '关闭后，子智能体使用默认模型，未指定时跟随父 Agent。'),
            if (_get('enabled', _selection) == true) _allowedModels(),
          ],
        ];
      case _Builtin.loop:
        return [
          _section('工具调用', [_number('maxParallelToolCalls', '并行工具调用数')]),
        ];
      case _Builtin.shell:
        return [
          _section('运行限制', [
            _number('timeoutMs', '命令超时（毫秒）'),
            _number('maxOutputBytes', '最大输出（字节）'),
          ]),
        ];
      case _Builtin.titles:
        return [
          _section('生成方式', [
            _toggle('enabled', '用模型生成会话标题'),
          ], note: '开启后，新对话的第一条消息会发送给标题模型，可能产生额外费用。关闭后使用消息开头作为标题。'),
          if (_docs.containsKey(_titleModel)) _model(true),
        ];
    }
  }
}
