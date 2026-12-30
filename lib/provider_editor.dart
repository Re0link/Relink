import 'app_language.dart';
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'credential_input.dart';
import 'controls.dart';
import 'dsh_models.dart';
import 'dsh_remote.dart';
import 'model_identity.dart';
import 'model_form_ui.dart';
import 'model_service_picker.dart' show ServiceIcon;

class ProviderEditor extends StatefulWidget {
  const ProviderEditor(this.models, this.provider, {super.key});
  final DshModels models;
  final ModelProvider? provider;

  @override
  State<ProviderEditor> createState() => _ProviderEditorState();
}

class _ProviderEditorState extends State<ProviderEditor> {
  static const _storedKeyMask = '••••••••';
  final _addressField = GlobalKey<FormFieldState<String>>();
  final _apiKeyField = GlobalKey<FormFieldState<String>>();
  final _modelFields = <(String, String), GlobalKey<FormFieldState<String>>>{};
  final _dirty = ValueNotifier(false);
  final _headerName = TextEditingController();
  final _headerValue = TextEditingController();
  late final _name = TextEditingController(
    text: _original['displayName'] as String? ?? widget.provider?.name,
  );
  late final _target = widget.provider ?? widget.models.newCustomProvider();
  late final _base = TextEditingController(
    text:
        _original['baseURL'] as String? ??
        (_deepSeek
            ? 'https://api.deepseek.com/anthropic'
            : widget.provider?.defaultUrl),
  );
  late final _key = CredentialController(
    text: widget.provider?.keyRemovable == true ? _storedKeyMask : null,
  );
  late final _protocols = widget.models.protocols;
  late String? _api =
      _original['api'] as String? ??
      (widget.provider == null
          ? _protocols.contains('openai-responses')
                ? 'openai-responses'
                : _protocols.firstOrNull
          : null);
  late int _revision = widget.models.namespaces[_namespace]!['revision'] as int;
  late int? _preferencesRevision =
      widget.models.namespaces[DshModels.preferencesNamespace]?['revision']
          as int?;
  late final _parametersByModel = widget.models.parametersFor(
    widget.provider?.id ?? '',
  );
  late final _catalogModels = {
    for (final row in widget.models.catalogFor(_target.id))
      row['id'] as String: row,
  };
  late final _overrides = {
    for (final entry
        in (_original['modelOverrides'] as ModelJson? ?? const {}).entries)
      entry.key: Map<String, Object?>.of(entry.value as ModelJson),
  };
  late bool _useDirectory = _catalogBacked && _draftModels.isEmpty;
  bool _directoryChanged = false;
  late int? _compactionRevision =
      widget.models.namespaces[DshModels.compactionNamespace]?['revision']
          as int?;
  final _compactionEdits = <String>{};
  final _budget = ValueNotifier(0);
  late final _draftModels = {
    for (final row
        in (_original['models'] as List? ?? const []).cast<ModelJson>())
      row['id'] as String: Map<String, Object?>.of(row),
    if ((_deepSeek || _plugin) &&
        (_original['models'] as List?)?.isNotEmpty != true)
      for (final entry in _catalogModels.entries)
        entry.key: {
          'id': entry.key,
          for (final key in [
            'name',
            'contextWindow',
            'maxTokens',
            'inputModalities',
          ])
            if (entry.value[key] != null) key: entry.value[key],
        },
  };
  late final _headers = Map<String, String>.from(
    _original['headers'] as Map? ?? const {},
  );
  // Model picks update the label, parameters and save action only. Compare
  // against the opening selection without clearing unrelated form edits.
  late final _initialModelId = _modelIds.contains(_target.selectedModel)
      ? _target.selectedModel
      : _modelIds.firstOrNull;
  late final _selected = ValueNotifier<String?>(_initialModelId);
  late final _edits = Listenable.merge([_dirty, _selected]);
  bool _modelsChanged = false;
  bool _headersChanged = false;
  bool _parametersChanged = false;
  bool _busy = false;
  bool _reading = false;
  bool get _showKey => !_key.masked;
  bool _keyEdited = false;
  bool _revealingKey = false;
  bool _changed = false;

  ModelJson get _original => widget.provider?.settings ?? const {};
  String get _namespace =>
      widget.provider?.namespace ?? DshModels.customNamespace;
  bool get _deepSeek => _namespace == 'llm-deepseek';
  bool get _pi => _namespace == DshModels.customNamespace;
  bool get _plugin => _namespace == DshModels.pluginNamespace;
  bool get _catalogBacked => _pi && _target.catalogBacked;
  bool get _locked => _busy || _reading;
  Iterable<String> get _modelIds =>
      _useDirectory ? _catalogModels.keys : _draftModels.keys;

  String? get _activeModelId => _selected.value;
  bool get _selectionChanged => _activeModelId != _initialModelId;
  String get _keyDraft => _keyEdited ? _key.text.trim() : '';

  void _selectModel(String? id) {
    if (id != null && id != _activeModelId && _modelIds.contains(id)) {
      _selected.value = id;
    }
  }

  void _markDirty() => _dirty.value = true;

  ModelJson _modelDraft(String id) =>
      _useDirectory ? _overrides.putIfAbsent(id, () => {}) : _draftModels[id]!;

  double? _storedCompaction(String id) {
    final settings =
        widget.models.namespaces[DshModels.compactionNamespace]?['value']
            as ModelJson?;
    final policies = (settings?['modelPolicies'] as List? ?? const [])
        .cast<ModelJson>();
    return (policies
                .where(
                  (row) => row['provider'] == _target.id && row['model'] == id,
                )
                .firstOrNull?['thresholdRatio']
            as num?)
        ?.toDouble();
  }

  int _contextWindow(String id, ModelJson row) =>
      row['contextWindow'] as int? ??
      _catalogModels[id]?['contextWindow'] as int? ??
      (_catalogModels[id]?['context'] as ModelJson?)?['contextWindow']
          as int? ??
      _original['defaultContextWindow'] as int? ??
      128000;

  GlobalKey<FormFieldState<String>> _modelField(String name) =>
      _modelFields.putIfAbsent((_activeModelId!, name), GlobalKey.new);

  bool _validateFields() {
    // Form broadcasts every edit to all its FormFields. These fields only
    // depend on their own input. Visit them together when an action validates.
    BuildContext? firstError;
    for (final key in [_addressField, _apiKeyField, ..._modelFields.values]) {
      final field = key.currentState;
      if (field != null && !field.validate()) firstError ??= field.context;
    }
    if (firstError == null) return true;
    Scrollable.ensureVisible(firstError, alignment: .35);
    return false;
  }

  Future<void> _save() async {
    if (_locked || !_validateFields()) return;
    if (!_useDirectory &&
        (widget.provider == null || _directoryChanged) &&
        _draftModels.isEmpty) {
      _message('请先添加或读取一个模型');
      return;
    }
    final provider = _target;
    final base = _base.text.trim();
    final name = _name.text.trim();
    final key = _keyDraft;
    final displayName = name.isEmpty && widget.provider == null
        ? Uri.tryParse(base)?.authority ?? ''
        : name;
    final saveSelection = _selectionChanged && _activeModelId != null;
    if (saveSelection && !_dirty.value && _preferencesRevision == null) {
      _message('未能保存，请检查配置后重试');
      return;
    }
    final saveProfile = _dirty.value || !provider.configured;
    final changes = <String, Object?>{
      if (saveProfile &&
          (_pi || _plugin) &&
          displayName.isNotEmpty &&
          displayName != _original['displayName'])
        'displayName': displayName,
      if (_pi && _api != null && _api != _original['api']) 'api': _api,
      if (saveProfile &&
          base.isNotEmpty &&
          base != _original['baseURL'] &&
          (!_deepSeek ||
              base != 'https://api.deepseek.com/anthropic' ||
              _original['baseURL'] != null))
        'baseURL': base,
      if (_modelsChanged && !_plugin && !_catalogBacked)
        'models': _draftModels.values.toList(growable: false),
      if (_pi && _headersChanged) 'headers': _headers,
    };
    if (_catalogBacked && (_modelsChanged || _directoryChanged)) {
      changes['models'] = _useDirectory
          ? null
          : _draftModels.values.toList(growable: false);
      changes['modelOverrides'] = _useDirectory
          ? {
              for (final entry in _overrides.entries)
                if (entry.value.isNotEmpty) entry.key: entry.value,
            }
          : null;
    }
    setState(() => _busy = true);
    try {
      await widget.models.saveProvider(
        provider: provider,
        revision: _revision,
        changes: changes,
        key: key,
        commitRevision: (revision) {
          _revision = revision;
          _changed = true;
        },
      );
      if (key.isNotEmpty) _changed = true;
      final nameChanged = _deepSeek && name.isNotEmpty && name != provider.name;
      final creating =
          !provider.configured ||
          (_deepSeek && !provider.keyConfigured && key.isNotEmpty);
      if (_preferencesRevision case final int revision
          when creating || nameChanged || _parametersChanged || saveSelection) {
        _preferencesRevision = await widget.models.savePreferences(
          provider.id,
          revision,
          name: nameChanged ? name : null,
          selectedModel: saveSelection ? _activeModelId : null,
          createdAt: creating ? DateTime.now().millisecondsSinceEpoch : null,
          parameters: _parametersChanged ? _parametersByModel : null,
        );
        _changed = true;
      }
      if (_compactionRevision case final int revision
          when _compactionEdits.isNotEmpty) {
        _compactionRevision = await widget.models
            .saveCompaction(provider.id, revision, {
              for (final id in _compactionEdits)
                id: switch (_parametersByModel[id]?['autoCompactTokenLimit']) {
                  final int tokens when _modelIds.contains(id) =>
                    tokens / _contextWindow(id, _modelDraft(id)),
                  _ => null,
                },
            });
        _compactionEdits.clear();
        _changed = true;
      }
      if (_keyEdited && key.isEmpty && provider.keyRemovable) {
        await widget.models.remote.removeCredential(provider.keyRef);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted)
        _message(
          error is DshRemoteError && error.code == 'settings/conflict'
              ? '配置已有更新，请返回刷新后再试'
              : '未能保存，请检查配置后重试',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read() async {
    if (_locked || !_validateFields()) return;
    setState(() => _reading = true);
    try {
      final rows = await widget.models.remote.discoverModels({
        'provider': _target.id,
        if (_api != null) 'api': _api,
        if (_base.text.trim().isNotEmpty) 'baseURL': _base.text.trim(),
        if (!_plugin && _keyDraft.isNotEmpty) 'apiKey': _keyDraft,
        if (_pi) 'headers': _headers,
      });
      if (!mounted) return;
      if (rows.isEmpty) {
        _message('提供商未返回可用模型');
        return;
      }
      if (_useDirectory) {
        setState(() {
          for (final item in rows) {
            _catalogModels.putIfAbsent(item['id'] as String, () => item);
          }
          _selected.value ??= _modelIds.firstOrNull;
        });
      } else {
        setState(() {
          for (final item in rows) {
            final id = item['id'] as String;
            if (_draftModels.containsKey(id)) continue;
            _draftModels[id] = {
              'id': id,
              for (final field in ['name', 'contextWindow', 'maxTokens'])
                if (item[field] != null) field: item[field],
              if (item['inputModalities'] != null)
                _deepSeek ? 'inputModalities' : 'input':
                    item['inputModalities'],
            };
            _selected.value ??= id;
            _modelsChanged = true;
            _markDirty();
          }
        });
      }
      final picked = await showModelOverlay<String>(
        context,
        (_) => _ModelList(
          title: '读取到的模型',
          search: '搜索读取到的模型',
          rows: rows,
          selected: _activeModelId,
        ),
        sheetHeight: .82,
      );
      if (mounted) _selectModel(picked);
    } catch (error) {
      if (mounted) _message(error is DshRemoteError ? error.message : '未能读取模型');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _add() async {
    if (_locked) return;
    final id = await showRelinkDialog<String>(
      context: context,
      builder: (_) => _ManualModel(existing: _modelIds.toSet()),
    );
    if (!mounted || id == null) return;
    setState(() {
      if (_useDirectory) _changeDirectory(false);
      _draftModels[id] = {'id': id};
      _parametersByModel.putIfAbsent(id, () => {})['manual'] = true;
      _parametersChanged = true;
      _selected.value = id;
      _modelsChanged = true;
      _markDirty();
    });
  }

  void _addHeader() {
    if (_locked) return;
    final name = _headerName.text.trim(), value = _headerValue.text.trim();
    if (!RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$").hasMatch(name)) {
      _message('请求头名称无效');
      return;
    }
    setState(() {
      _headers[name] = value;
      _headersChanged = true;
      _headerName.clear();
      _headerValue.clear();
      _markDirty();
    });
  }

  Future<void> _remove() async {
    final provider = widget.provider!;
    final confirmed = await confirmRelink(
      context,
      title: '删除配置',
      detail: '确认删除「${provider.name}」配置？已保存的密钥与参数将一并清除。',
      action: '删除',
      destructive: true,
    );
    if (!mounted || confirmed != true || _locked) return;
    setState(() => _busy = true);
    try {
      await widget.models.remove(provider, _revision);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) _message('未能移除提供商');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String label) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(uiLabel(context, label))));

  Future<void> _toggleKey() async {
    final provider = widget.provider;
    if (_showKey ||
        _keyEdited ||
        (_key.text.isNotEmpty && _key.text != _storedKeyMask) ||
        provider?.keyConfigured != true) {
      setState(() => _key.masked = !_key.masked);
      return;
    }
    setState(() => _revealingKey = true);
    try {
      final key = await widget.models.remote.revealModelKey(provider!.id);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (_keyEdited) return;
      setState(() => _key.masked = false);
      _key.text = key;
    } catch (_) {
      if (mounted) _message('未能读取已保存的 API Key');
    } finally {
      if (mounted) setState(() => _revealingKey = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _base.dispose();
    _key.dispose();
    _headerName.dispose();
    _headerValue.dispose();
    _selected.dispose();
    _dirty.dispose();
    _budget.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final title = provider?.name ?? '自定义提供商';
    final remove = !_locked && provider?.removable == true ? _remove : null;
    final sections = <WidgetBuilder>[
      _identity,
      _connection,
      _catalog,
      _parameters,
      _network,
    ];
    return PopScope<bool>(
      canPop: !_locked && !_changed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_locked && _changed) Navigator.pop(context, true);
      },
      child: ModelEditorPage(
        title: '模型配置',
        onBack: _locked ? null : () => Navigator.pop(context, _changed),
        save: ListenableBuilder(
          listenable: _edits,
          builder: (_, _) => HeaderSaveButton(
            '保存',
            !_locked && (_dirty.value || _selectionChanged) ? _save : null,
          ),
        ),
        child: CustomScrollView(
          slivers: [
            _formSection(_providerCard(title, remove), top: 4),
            for (final section in sections) _formSection(section(context)),
            const SliverToBoxAdapter(child: SizedBox(height: 48)),
          ],
        ),
      ),
    );
  }

  Widget _formSection(Widget child, {double top = 20}) => SliverToBoxAdapter(
    child: Padding(
      padding: EdgeInsets.fromLTRB(16, top, 16, 0),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 528),
          child: SizedBox(
            width: double.infinity,
            child: RepaintBoundary(child: child),
          ),
        ),
      ),
    ),
  );

  Widget _providerCard(String title, VoidCallback? remove) => ModelFormCard(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        spacing: 12,
        children: [
          SizedBox.square(
            dimension: 36,
            child: Center(
              child: widget.provider == null
                  ? const ServiceIcon('service-link', 21)
                  : ModelIdentityIcon(
                      widget.provider!.id,
                      providerName: title,
                      size: 21,
                    ),
            ),
          ),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: _name,
              builder: (context, name, _) {
                final label = name.text.trim();
                return Text(
                  label.isEmpty ? title : label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                  ),
                );
              },
            ),
          ),
          if (widget.provider?.removable == true)
            ModelFormIconButton(
              'trash',
              '删除配置',
              remove,
              color: context.modelMuted,
            ),
        ],
      ),
    ),
  );

  Widget _identity(BuildContext context) => ModelFormSection(
    '配置',
    ModelFormBlocks([_field('配置名称', _name, hint: uiLabel(context, '待命名'))]),
  );

  Widget _connection(BuildContext context) => ModelFormSection(
    '连接',
    ModelFormBlocks([
      _label(
        '接口格式',
        _selectBox(
          _plugin
              ? '插件协议'
              : _deepSeek
              ? _protocolName('anthropic-messages')
              : _api == null
              ? '提供商默认'
              : _protocolName(_api!),
          _locked ||
                  _plugin ||
                  _deepSeek ||
                  _catalogBacked ||
                  _protocols.isEmpty
              ? null
              : _chooseProtocol,
        ),
      ),
      _field(
        'API 地址',
        _base,
        fieldKey: _addressField,
        readOnly: _plugin,
        keyboard: TextInputType.url,
        hint: uiLabel(context, _catalogBacked ? '提供商默认' : 'https://api.example.com/v1'),
        mono: true,
        validate: (value) {
          final address = value?.trim() ?? '';
          if (address.isEmpty)
            return widget.provider == null ? '请输入 API 地址' : null;
          final uri = Uri.tryParse(address);
          return uri == null ||
                  !['https', 'http'].contains(uri.scheme) ||
                  uri.host.isEmpty ||
                  uri.userInfo.isNotEmpty
              ? '请输入有效的 HTTP 或 HTTPS 地址'
              : null;
        },
      ),
      if (_target.hasKey)
        _label(
          'API Key',
          CredentialInput(
            key: const ValueKey('chat-apiKey'),
            formKey: _apiKeyField,
            controller: _key,
            selectAllOnFocus: widget.provider?.keyRemovable == true,
            readOnly: _locked,
            onChanged: (_) {
              _keyEdited = true;
              _markDirty();
            },
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5),
            decoration: modelInputDecoration(
              context,
              hint: 'sk-...',
              suffix: IconButton(
                tooltip: uiLabel(context, _showKey ? '隐藏 API Key' : '显示 API Key'),
                icon: Icon(
                  _showKey
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 18,
                  color: context.modelMuted,
                ),
                onPressed: _revealingKey || _locked ? null : _toggleKey,
              ),
            ),
            validator: (_) {
              final key = _keyDraft;
              if (key.isEmpty)
                return _api == 'google-generative-ai' &&
                        widget.provider?.keyConfigured != true
                    ? '请输入 API Key'
                    : null;
              return RegExp(r'^[\x21-\x7E]+$').hasMatch(key)
                  ? null
                  : '密钥包含空格或无效字符';
            },
          ),
        ),
    ]),
  );

  Widget _selectBox(
    String label,
    void Function(BuildContext anchor)? action, {
    bool parameter = false,
  }) => Builder(
    builder: (anchor) => Material(
      color: action == null ? context.modelInactive : context.modelInput,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: action == null ? null : () => action(anchor),
        child: Container(
          constraints: BoxConstraints(minHeight: parameter ? 38 : 42),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            spacing: 4,
            children: [
              Expanded(
                child: Text(
                  uiLabel(anchor, label),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: parameter ? 13.5 : 14.5,
                    color: action == null
                        ? context.modelMuted
                        : context.modelText,
                  ),
                ),
              ),
              if (action != null)
                RpIcon('chev_down', size: 16, color: context.modelSubtle),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> _chooseProtocol(BuildContext anchor) async {
    final next = await chooseModelOption(anchor, '接口格式', [
      for (final protocol in _protocols) (protocol, _protocolName(protocol)),
    ], _api);
    if (mounted && next != null && next != _api) {
      setState(() => _api = next);
      _markDirty();
    }
  }

  Widget _catalog(BuildContext context) => ModelFormSection(
    '模型',
    Column(
      spacing: 9,
      children: [
        ModelFormBlocks([
          if (_catalogBacked)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      uiLabel(context, '使用内置模型目录'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  _toggle(
                    '使用内置模型目录',
                    _useDirectory,
                    _locked
                        ? null
                        : () =>
                              setState(() => _changeDirectory(!_useDirectory)),
                  ),
                ],
              ),
            ),
          ValueListenableBuilder(
            valueListenable: _selected,
            builder: (context, id, _) => InkWell(
              onTap: _locked || id == null ? null : _pickModel,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          uiLabel(context, id ?? '选择模型'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: id == null
                                ? context.modelSubtle
                                : context.modelText,
                          ),
                        ),
                      ),
                      RpIcon('chevron', size: 16, color: context.modelSubtle),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ]),
        Row(
          spacing: 9,
          children: [
            if (!_plugin)
              Expanded(
                child: _catalogAction('添加模型', 'plus', _locked ? null : _add),
              ),
            Expanded(
              child: _catalogAction(
                _reading ? '读取中…' : '读取模型',
                'download',
                _locked ? null : _read,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _catalogAction(String label, String icon, VoidCallback? onTap) =>
      ModelFormCard(
        radius: 12,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 7,
              children: [
                if (_reading && icon == 'download')
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  )
                else
                  RpIcon(icon, size: 17),
                Text(
                  uiLabel(context, label),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  void _changeDirectory(bool next) {
    if (!next && _draftModels.isEmpty) {
      for (final entry in _catalogModels.entries) {
        final id = entry.key, model = entry.value;
        _draftModels[id] = {
          'id': id,
          if (model['name'] != null) 'name': model['name'],
          ...?_overrides[id],
        };
      }
    }
    _useDirectory = next;
    if (!_modelIds.contains(_activeModelId))
      _selected.value = _modelIds.firstOrNull;
    _directoryChanged = true;
    _markDirty();
  }

  bool _canRemoveModel(String id) =>
      !_useDirectory && _parametersByModel[id]?['manual'] == true;

  void _deleteManualModel(String id) {
    if (!_canRemoveModel(id)) return;
    setState(() {
      _draftModels.remove(id);
      _modelFields.removeWhere((field, _) => field.$1 == id);
      if (_parametersByModel.remove(id) != null) _parametersChanged = true;
      if (_storedCompaction(id) != null) _compactionEdits.add(id);
      if (_activeModelId == id) _selected.value = _modelIds.firstOrNull;
      _modelsChanged = true;
      _markDirty();
    });
  }

  Future<void> _pickModel() async {
    final active = _activeModelId;
    final picked = await showModelOverlay<String>(
      context,
      (_) => _ModelList(
        title: '模型列表',
        search: '搜索模型',
        selected: active,
        rows: [
          for (final id in _modelIds)
            _useDirectory ? _catalogModels[id]! : _draftModels[id]!,
        ],
        canDelete: _canRemoveModel,
        onDelete: _deleteManualModel,
      ),
      sheetHeight: .82,
    );
    if (mounted) _selectModel(picked);
  }

  Widget _parameters(BuildContext context) => ValueListenableBuilder(
    valueListenable: _selected,
    builder: (context, id, _) {
      if (id == null) return const SizedBox.shrink();
      final row = _modelDraft(id);
      final parameters = _parametersByModel.putIfAbsent(id, () => {});
      final inputField = _deepSeek ? 'inputModalities' : 'input';
      final catalog = _catalogModels[id];
      final rawInput =
          row[inputField] ?? catalog?['inputModalities'] ?? catalog?['input'];
      final modalities = (rawInput as List? ?? const ['text'])
          .cast<String>()
          .toSet();
      final rawEfforts = row['reasoningEfforts'];
      final reasoning = catalog?['reasoning'] as ModelJson?;
      final catalogEfforts = (reasoning?['efforts'] as List? ?? const [])
          .cast<ModelJson>();
      final offersCatalogDefaults =
          (_useDirectory || _deepSeek) && catalog != null;
      final inheritsCaps =
          offersCatalogDefaults &&
          row[inputField] == null &&
          rawEfforts == null;
      final efforts = <String, Object?>{
        if (rawEfforts is ModelJson)
          ...rawEfforts
        else if (rawEfforts == false)
          'off': null
        else
          for (final option in catalogEfforts)
            option['id'] as String: option['id'] == 'off' ? null : option['id'],
      };
      final canDeclareEffort = _pi && !_target.catalogBacked;
      final canSetEffort = canDeclareEffort && !inheritsCaps && !_locked;
      final choices = [
        const ('', '上游默认'),
        for (final tier in _reasoningTiers)
          if (efforts.containsKey(tier.$1) && rawEfforts != false) tier,
      ];
      final selected = choices
          .where((choice) => choice.$1 == parameters['reasoningEffort'])
          .firstOrNull;
      void edit(String key, Object? value) {
        if (value == null) {
          row.remove(key);
        } else {
          row[key] = value;
        }
        _modelsChanged = true;
        if (key == 'contextWindow' &&
            parameters['autoCompactTokenLimit'] != null)
          _compactionEdits.add(id);
        _markDirty();
        _budget.value++;
      }

      final storedRatio = _storedCompaction(id);
      if (storedRatio != null && !_compactionEdits.contains(id)) {
        parameters.putIfAbsent(
          'autoCompactTokenLimit',
          () => (_contextWindow(id, row) * storedRatio).round(),
        );
      }
      final originalLimit = parameters['autoCompactTokenLimit'];
      final originalContext =
          row['contextWindow'] ??
          catalog?['contextWindow'] ??
          (catalog?['context'] as ModelJson?)?['contextWindow'];
      final originalOutput = row['maxTokens'] ?? catalog?['maxTokens'];
      return Column(
        key: ValueKey(id),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 20,
        children: [
          ModelFormSection(
            '参数',
            ModelFormBlocks([
              _parameterRow(
                '上下文窗口',
                () => '= ${_compactCount(_contextWindow(id, row))}',
                _number(
                  'contextWindow',
                  originalContext,
                  (value) => edit('contextWindow', value),
                  enabled: !_plugin,
                ),
              ),
              _parameterRow(
                '自动压缩阈值',
                () {
                  final automatic = parameters['autoCompactTokenLimit'] == null;
                  final count =
                      parameters['autoCompactTokenLimit'] as int? ??
                      (_contextWindow(id, row) * .8).floor();
                  return '= ${_compactCount(count)}  ·  ${automatic ? '占上下文 80%' : '自定义'}';
                },
                ValueListenableBuilder(
                  valueListenable: _budget,
                  builder: (context, _, _) => _number(
                    'autoCompactTokenLimit',
                    originalLimit,
                    (value) {
                      if (value == null) {
                        parameters.remove('autoCompactTokenLimit');
                      } else {
                        parameters['autoCompactTokenLimit'] = value;
                      }
                      _parametersChanged = true;
                      _compactionEdits.add(id);
                      _markDirty();
                      _budget.value++;
                    },
                    hint: '自动 ${(_contextWindow(id, row) * .8).floor()}',
                    enabled: _compactionRevision != null,
                    maximum: () => _contextWindow(id, row),
                  ),
                ),
              ),
              _parameterRow(
                '单次最大输出',
                () {
                  final value = row['maxTokens'] ?? originalOutput;
                  return value is num ? '= ${_compactCount(value)}' : '留空由上游决定';
                },
                _number(
                  'maxTokens',
                  originalOutput,
                  (value) => edit('maxTokens', value),
                  enabled: !_plugin,
                  hint: uiLabel(context, '自动'),
                ),
              ),
              _parameterRow(
                '推理强度',
                () => '当前请求',
                _selectBox(
                  selected?.$2 ?? '上游默认',
                  _locked || _preferencesRevision == null || choices.length < 2
                      ? null
                      : (anchor) async {
                          final next = await chooseModelOption(
                            anchor,
                            '推理强度',
                            choices,
                            selected?.$1 ?? '',
                          );
                          if (!mounted ||
                              next == null ||
                              next == (selected?.$1 ?? ''))
                            return;
                          setState(() {
                            if (next.isEmpty) {
                              parameters.remove('reasoningEffort');
                            } else {
                              parameters['reasoningEffort'] = next;
                            }
                            _parametersChanged = true;
                            _markDirty();
                          });
                        },
                  parameter: true,
                ),
              ),
              _parameterRow(
                '温度',
                () => '留空不发送',
                _decimal('temperature', parameters, 2),
              ),
              _parameterRow(
                'Top P',
                () => '留空不发送',
                _decimal('topP', parameters, 1),
              ),
            ]),
          ),
          if (!_plugin)
            ModelFormSection(
              '模型能力',
              ModelFormCard(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 24,
                        children: [
                          for (final (value, label) in const [
                            ('text', '文本'),
                            ('image', '图片'),
                          ])
                            _capCheck(
                              label,
                              modalities.contains(value),
                              _locked || inheritsCaps
                                  ? null
                                  : () {
                                      final next = {...modalities};
                                      if (!next.add(value)) next.remove(value);
                                      if (next.isEmpty) {
                                        _message('至少保留一种输入能力');
                                        return;
                                      }
                                      setState(
                                        () => edit(
                                          inputField,
                                          next.toList(growable: false),
                                        ),
                                      );
                                    },
                            ),
                        ],
                      ),
                      if (canDeclareEffort) ...[
                        const SizedBox(height: 12),
                        const ModelFormDivider(inset: 0),
                        const SizedBox(height: 12),
                        Text(
                          uiLabel(context, '支持推理档位'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: context.modelMuted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (final start in [0, 4]) ...[
                          if (start > 0) const SizedBox(height: 7),
                          Row(
                            spacing: 7,
                            children: [
                              for (
                                var index = start;
                                index < start + 4;
                                index++
                              )
                                Expanded(
                                  child: index >= _reasoningTiers.length
                                      ? const SizedBox()
                                      : _effortTile(
                                          _reasoningTiers[index].$2,
                                          efforts.containsKey(
                                            _reasoningTiers[index].$1,
                                          ),
                                          canSetEffort
                                              ? () {
                                                  final tier =
                                                      _reasoningTiers[index].$1;
                                                  final next = {...efforts};
                                                  if (next.containsKey(tier)) {
                                                    next.remove(tier);
                                                  } else {
                                                    next[tier] = tier == 'off'
                                                        ? null
                                                        : tier;
                                                  }
                                                  setState(() {
                                                    final disabled = next.keys
                                                        .every(
                                                          (level) =>
                                                              level == 'off',
                                                        );
                                                    edit(
                                                      'reasoningEfforts',
                                                      disabled ? false : next,
                                                    );
                                                    if (disabled ||
                                                        !next.containsKey(
                                                          parameters['reasoningEffort'],
                                                        )) {
                                                      if (parameters.remove(
                                                            'reasoningEffort',
                                                          ) !=
                                                          null)
                                                        _parametersChanged =
                                                            true;
                                                    }
                                                  });
                                                }
                                              : null,
                                        ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              trailing: offersCatalogDefaults
                  ? Row(
                      spacing: 8,
                      children: [
                        Text(
                          uiLabel(context, '使用目录默认'),
                          style: TextStyle(
                            fontSize: 12,
                            color: context.modelMuted,
                          ),
                        ),
                        _toggle(
                          '使用目录默认',
                          inheritsCaps,
                          _locked
                              ? null
                              : () => setState(() {
                                  if (inheritsCaps) {
                                    edit(
                                      inputField,
                                      modalities.toList(growable: false),
                                    );
                                    if (_pi)
                                      edit(
                                        'reasoningEfforts',
                                        efforts.isEmpty ? false : efforts,
                                      );
                                  } else {
                                    edit(inputField, null);
                                    edit('reasoningEfforts', null);
                                  }
                                }),
                        ),
                      ],
                    )
                  : null,
            ),
        ],
      );
    },
  );

  Widget _toggle(String label, bool selected, VoidCallback? onTap) =>
      RelinkToggle(label, value: selected, onTap: onTap, hitHeight: 32);

  Widget _capCheck(String label, bool selected, VoidCallback? onTap) =>
      Semantics(
        checked: selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(5),
          child: Opacity(
            opacity: onTap == null ? .42 : 1,
            child: SizedBox(
              height: 38,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: selected ? context.modelText : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: selected
                            ? context.modelText
                            : context.modelSubtle,
                        width: 1.5,
                      ),
                    ),
                    child: selected
                        ? Center(
                            child: RpIcon(
                              'check',
                              color: context.modelCard,
                              size: 12,
                            ),
                          )
                        : null,
                  ),
                  Text(
                    uiLabel(context, label),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _effortTile(String label, bool selected, VoidCallback? onTap) =>
      Semantics(
        button: true,
        selected: selected,
        child: Opacity(
          opacity: onTap == null ? .4 : 1,
          child: Material(
            color: selected ? context.modelText : context.modelInput,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 40,
                child: Center(
                  child: Text(
                    uiLabel(context, label),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? context.modelCard : context.modelMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _parameterRow(String label, String Function() detail, Widget field) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    uiLabel(context, label),
                    style: const TextStyle(
                      fontSize: 14,
                      height: 19 / 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: _budget,
                    builder: (context, _, _) => Text(
                      detail(),
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 15 / 11.5,
                        color: context.modelSubtle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: 122, child: field),
          ],
        ),
      );

  Widget _decimal(String key, ModelJson parameters, double maximum) =>
      TextFormField(
        key: _modelField(key),
        initialValue: parameters[key]?.toString() ?? '',
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        readOnly: _locked || _preferencesRevision == null,
        style: const TextStyle(
          fontSize: 14,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        textAlign: TextAlign.right,
        decoration: modelInputDecoration(context, hint: uiLabel(context, '留空'), parameter: true),
        onChanged: (value) {
          final number = double.tryParse(value);
          if (number == null) {
            parameters.remove(key);
          } else {
            parameters[key] = number;
          }
          _parametersChanged = true;
          _markDirty();
        },
        validator: (value) {
          if (value == null || value.isEmpty) return null;
          final number = double.tryParse(value);
          return number == null ||
                  !number.isFinite ||
                  number < 0 ||
                  number > maximum
              ? '输入 0 到 ${maximum.toStringAsFixed(0)} 之间的数值'
              : null;
        },
      );

  Widget _network(BuildContext context) => ModelFormSection(
    '网络',
    ModelFormBlocks([
      _label(
        '代理',
        TextField(
          enabled: false,
          decoration: modelInputDecoration(
            context,
            hint: uiLabel(context, '使用系统代理'),
            disabled: true,
          ),
        ),
      ),
      if (_pi)
        _label(
          '自定义请求头',
          Column(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final name in _headers.keys) ...[
                TextFormField(
                  key: ValueKey(('header-name', name)),
                  initialValue: name,
                  readOnly: true,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13.5,
                  ),
                  decoration: modelInputDecoration(context),
                ),
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: ValueKey(('header-value', name)),
                        initialValue: _headers[name],
                        readOnly: _locked,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13.5,
                        ),
                        decoration: modelInputDecoration(context),
                        onChanged: (value) {
                          _headers[name] = value;
                          _headersChanged = true;
                          _markDirty();
                        },
                      ),
                    ),
                    Material(
                      color: context.modelInput,
                      borderRadius: BorderRadius.circular(10),
                      child: ModelFormIconButton(
                        'trash',
                        '删除请求头 $name',
                        _locked
                            ? null
                            : () => setState(() {
                                _headers.remove(name);
                                _headersChanged = true;
                                _markDirty();
                              }),
                        color: context.modelMuted,
                        size: 42,
                      ),
                    ),
                  ],
                ),
              ],
              if (_headers.isNotEmpty) const ModelFormDivider(inset: 0),
              TextField(
                controller: _headerName,
                readOnly: _locked,
                autocorrect: false,
                decoration: modelInputDecoration(context, hint: uiLabel(context, 'Header 名称')),
              ),
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _headerValue,
                      readOnly: _locked,
                      onSubmitted: (_) => _addHeader(),
                      decoration: modelInputDecoration(context, hint: uiLabel(context, '值')),
                    ),
                  ),
                  Material(
                    color: context.modelText,
                    borderRadius: BorderRadius.circular(10),
                    child: ModelFormIconButton(
                      'plus',
                      '添加请求头',
                      _locked ? null : _addHeader,
                      size: 42,
                      color: context.modelCard,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
    ]),
  );

  Widget _number(
    String key,
    Object? initial,
    ValueChanged<int?> onChanged, {
    String hint = '自动',
    bool enabled = true,
    int Function()? maximum,
  }) => TextFormField(
    key: _modelField(key),
    initialValue: initial?.toString() ?? '',
    keyboardType: TextInputType.number,
    style: const TextStyle(
      fontSize: 14,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
    textAlign: TextAlign.right,
    readOnly: _locked || !enabled,
    decoration: modelInputDecoration(
      context,
      hint: uiLabel(context, hint),
      parameter: true,
      disabled: !enabled,
    ),
    onChanged: (value) => onChanged(int.tryParse(value)),
    validator: (value) {
      if (!enabled || value == null || value.isEmpty) return null;
      final parsed = int.tryParse(value);
      if (parsed == null || parsed < 1) return '输入大于零的整数';
      final cap = maximum?.call();
      return cap != null && parsed > cap ? '不能超过上下文窗口' : null;
    },
  );

  Widget _field(
    String label,
    TextEditingController controller, {
    Key? fieldKey,
    bool readOnly = false,
    TextInputType? keyboard,
    String? hint,
    bool mono = false,
    String? Function(String?)? validate,
  }) => _label(
    label,
    TextFormField(
      key: fieldKey,
      controller: controller,
      onChanged: (_) => _markDirty(),
      readOnly: _locked || readOnly,
      autocorrect: false,
      keyboardType: keyboard,
      style: TextStyle(
        fontSize: mono ? 13.5 : 14.5,
        fontFamily: mono ? 'monospace' : null,
      ),
      decoration: modelInputDecoration(context, hint: uiOptional(context, hint)),
      validator: validate,
    ),
  );

  Widget _label(String label, Widget field) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 7,
      children: [
        Text(
          uiLabel(context, label),
          style: TextStyle(
            fontSize: 12,
            height: 16 / 12,
            fontWeight: FontWeight.w500,
            color: context.modelMuted,
          ),
        ),
        field,
      ],
    ),
  );
}

const _reasoningTiers = [
  ('off', '关闭'),
  ('minimal', '极低'),
  ('low', '低'),
  ('medium', '中'),
  ('high', '高'),
  ('xhigh', '极高'),
  ('max', '最高'),
];

String _compactCount(num value) {
  if (value < 1000) return '$value';
  final scaled = value / (value >= 1000000 ? 1000000 : 1000);
  return '${scaled.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}${value >= 1000000 ? 'M' : 'K'}';
}

class _ManualModel extends StatefulWidget {
  const _ManualModel({required this.existing});
  final Set<String> existing;

  @override
  State<_ManualModel> createState() => _ManualModelState();
}

class _ManualModelState extends State<_ManualModel> {
  final _controller = TextEditingController();
  String? _error;

  void _confirm() {
    final id = _controller.text.trim();
    if (id.isEmpty || widget.existing.contains(id)) {
      setState(() => _error = id.isEmpty ? '请输入模型名' : '这个模型已添加');
      return;
    }
    Navigator.pop(context, id);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RelinkDialog(
    title: '添加模型',
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 7,
      children: [
        Text(
          uiLabel(context, '模型名'),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: context.modelMuted,
          ),
        ),
        TextField(
          controller: _controller,
          autocorrect: false,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _confirm(),
          style: const TextStyle(fontSize: 13.5, fontFamily: 'monospace'),
          decoration: modelInputDecoration(
            context,
            hint: uiLabel(context, '填写服务商提供的完整模型名'),
          ).copyWith(errorText: uiOptional(context, _error)),
        ),
      ],
    ),
    actions: [
      RelinkDialogAction('取消', () => Navigator.pop(context)),
      RelinkDialogAction('添加并使用', _confirm),
    ],
  );
}

class _ModelList extends StatefulWidget {
  const _ModelList({
    required this.title,
    required this.search,
    required this.rows,
    this.selected,
    this.canDelete,
    this.onDelete,
  });
  final String title, search;
  final List<ModelJson> rows;
  final String? selected;
  final bool Function(String)? canDelete;
  final ValueChanged<String>? onDelete;

  @override
  State<_ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<_ModelList> {
  late final _rows = widget.rows.toList();
  late String? _selected = widget.selected;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final visible = _query.isEmpty
        ? _rows
        : _rows
              .where(
                (row) => '${row['id']} ${row['name'] ?? ''}'
                    .toLowerCase()
                    .contains(_query),
              )
              .toList();
    return ModelSheet(
      widget.title,
      visible.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  uiLabel(context, '暂无匹配模型'),
                  style: TextStyle(fontSize: 13, color: context.modelMuted),
                ),
              ),
            )
          : ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
              itemCount: visible.length,
              itemBuilder: (context, index) {
                final row = visible[index];
                final id = row['id'] as String;
                final name = row['name'] as String?;
                return ModelSheetRow(
                  key: ValueKey(id),
                  title: id,
                  subtitle: name == id ? null : name,
                  selected: _selected == id,
                  onTap: () => Navigator.pop(context, id),
                  trailing: widget.canDelete?.call(id) == true
                      ? ModelFormIconButton('trash', '删除模型 $id', () {
                          widget.onDelete?.call(id);
                          setState(() {
                            _rows.remove(row);
                            if (_selected == id)
                              _selected = _rows.firstOrNull?['id'] as String?;
                          });
                        }, color: context.modelMuted)
                      : null,
                );
              },
            ),
      searchHint: uiLabel(context, widget.search),
      onSearch: (value) => setState(() => _query = value.trim().toLowerCase()),
    );
  }
}

String _protocolName(String id) => switch (id) {
  'openai-completions' => 'OpenAI Chat Completions',
  'openai-responses' => 'OpenAI Responses',
  'anthropic-messages' => 'Anthropic Messages',
  'google-generative-ai' => 'Gemini API',
  _ => id,
};
