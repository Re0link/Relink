part of 'model_settings.dart';

bool _pluginPlatform(ModelJson row) =>
    row['id'] == null &&
    row['platformRevision'] is String &&
    (row['provider'] as String?)?.startsWith('plugin:') == true;

const _platformRemovalDetail = '仅移除这个模型入口，保留其他服务。若插件仍然安装，重新加载插件后会再次显示。';

Future<void> _removeMediaProfile(DshRemote host, ModelJson profile) {
  if (_pluginPlatform(profile)) {
    return host.removeMediaPlatform(
      profile['provider'] as String,
      profile['platformRevision'] as String,
    );
  }
  if (profile['id'] == null) throw StateError('缺少服务编号');
  return (profile['video'] == true
      ? host.saveVideoProfile
      : host.saveImageProfile)({
    'id': profile['id'],
    'revision': profile['revision'],
    'remove': true,
  });
}

Future<bool?> _openMediaSettings(
  BuildContext context,
  DshRemote host, {
  ModelJson? profile,
  String? preset,
  required bool video,
}) {
  final platform = mediaPresets[preset];
  final draft =
      profile ??
      {
        'label': platform!.name,
        'baseURL': platform.baseURL,
        'provider': preset,
        'model': video ? platform.video : platform.image,
      };
  return Navigator.of(context).push(
    pageRoute<bool>(
      context,
      (_) => draft['hasPage'] == true
          ? _MediaServiceEditor(host, draft, video)
          : _MediaCredential(
              host,
              draft,
              draft['pending'] == false,
              video,
              review: draft['pending'] == true,
            ),
    ),
  );
}

class _MediaServiceEditor extends StatefulWidget {
  const _MediaServiceEditor(this.host, this.profile, this.video);
  final bool video;
  final DshRemote host;
  final ModelJson profile;
  @override
  State<_MediaServiceEditor> createState() => _MediaServiceEditorState();
}

class _MediaServiceEditorState extends State<_MediaServiceEditor> {
  ModelJson get profile => widget.profile;
  String get provider => profile['provider'] as String;
  List<String> get fields => widget.video
      ? const ['label', 'baseURL', 'model']
      : [
          'label',
          'baseURL',
          'model',
          'size',
          if (provider == 'openai-compatible') 'steps',
        ];
  bool get enabled => profile['pending'] == false;
  bool _removing = false, _reviewing = false;
  bool get _busy => _removing || _reviewing;
  // Keyboard inset changes must keep the AI-created document and draft alive.
  late final Widget _page = PluginWebSurface(
    document: widget.host.imageSettingsPage(
      (profile['platformRevision'] != null
              ? profile['provider']
              : profile['id'])
          as String,
      (profile['platformRevision'] ?? profile['revision']) as String,
    ),
    sdkAsset: 'assets/image-settings/sdk.js',
    onRequest: _request,
    onFailure: () {
      if (mounted) designNotice(context, '配置页加载失败，请重新打开');
    },
  );

  Future<Object?> _request(String method, Map<String, dynamic> args) async {
    if (!mounted) return null;
    if (method == 'ready') {
      return {
        for (final key in fields) key: profile[key] ?? '',
        'provider': provider,
        'video': widget.video,
        'hasKey': enabled,
        'dark': context.dark,
      };
    }
    if (method != 'review' ||
        _busy ||
        ModalRoute.isCurrentOf(context) != true) {
      throw UnsupportedError(method);
    }
    String value(String name) => !fields.contains(name)
        ? ''
        : (args[name] ?? profile[name] ?? '').toString().trim();
    final endpoint = value('baseURL');
    final uri = Uri.tryParse(endpoint);
    final steps = int.tryParse(value('steps'));
    final error = switch (true) {
      _ when value('label').isEmpty || value('label').length > 64 =>
        '服务名称应为 1 至 64 个字符',
      _
          when uri == null ||
              uri.scheme != 'https' ||
              uri.host.isEmpty ||
              uri.userInfo.isNotEmpty ||
              uri.hasQuery ||
              uri.hasFragment =>
        '请输入有效的 HTTPS 接口地址',
      _
          when (enabled || profile['platformRevision'] != null) &&
              endpoint != profile['baseURL'] =>
        '服务地址不可更换，请添加新服务',
      _ when !RegExp(r'^[a-zA-Z0-9_./:-]{1,140}$').hasMatch(value('model')) =>
        '请检查模型 ID',
      _
          when value('size').isNotEmpty &&
              !RegExp(
                r'^(auto|[1-9]\d{1,4}x[1-9]\d{1,4})$',
              ).hasMatch(value('size')) =>
        '请输入宽x高，例如 832x1216',
      _
          when value('steps').isNotEmpty &&
              (steps == null || steps < 1 || steps > 200) =>
        '步数应为 1 至 200 的整数',
      _ => null,
    };
    if (error != null) {
      designNotice(context, error);
      return false;
    }
    final draft = <String, Object?>{
      'id': profile['id'],
      'revision': profile['revision'],
      'platformRevision': ?profile['platformRevision'],
      'provider': provider,
      'label': value('label'),
      'baseURL': endpoint,
      'model': value('model'),
      if (!widget.video) 'size': value('size'),
      if (steps != null) 'steps': steps,
    };
    _reviewing = true;
    try {
      final saved = await Navigator.of(context).push(
        pageRoute<bool>(
          context,
          (_) => _MediaCredential(
            widget.host,
            draft,
            enabled,
            widget.video,
            review: true,
          ),
        ),
      );
      if (mounted && saved == true) Navigator.pop(context, true);
      return saved == true;
    } finally {
      _reviewing = false;
    }
  }

  Future<void> _remove() async {
    if (_busy) return;
    final yes = await confirmRelink(
      context,
      title: '移除 ${profile['label']}？',
      detail: _pluginPlatform(profile) ? _platformRemovalDetail : null,
      action: '移除',
      destructive: true,
    );
    if (!mounted || yes != true || _busy) return;
    setState(() => _removing = true);
    try {
      await _removeMediaProfile(widget.host, profile);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() => _removing = false);
        designNotice(context, '移除失败，请重新打开模型页');
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_removing,
    child: Scaffold(
      backgroundColor: context.modelCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SettingsTopBar(
              widget.video ? '视频服务' : '生图服务',
              trailing: TextButton(
                onPressed: _remove,
                child: Text(uiLabel(context, '移除'), style: TextStyle(color: context.modelDanger)),
              ),
            ),
            Expanded(child: _page),
          ],
        ),
      ),
    ),
  );
}

class _MediaCredential extends StatefulWidget {
  const _MediaCredential(
    this.host,
    this.draft,
    this.enabled,
    this.video, {
    this.review = false,
  });
  final bool review;
  final bool video;
  final DshRemote host;
  final ModelJson draft;
  final bool enabled;
  @override
  State<_MediaCredential> createState() => _MediaCredentialState();
}

class _MediaCredentialState extends State<_MediaCredential> {
  late final _preset = mediaPresets[widget.draft['provider']];
  late final _native =
      _preset != null &&
      !widget.review &&
      (widget.draft['baseURL'] == _preset.baseURL ||
          widget.draft['provider'] == 'azure');
  late final _catalog = MediaCatalog.load(
    widget.video ? 'video' : 'image',
    widget.draft['provider'] as String,
  );
  late final _selected = MediaModelDraft(
    _model.text,
    widget.draft['options'] as Map?,
  );
  String get _modelId => _native && widget.draft['provider'] != 'azure'
      ? _selected.value
      : _model.text.trim();

  Widget _sdkEditor(BuildContext context) {
    final preset = _preset!;
    final video = widget.video;
    final icon = preset.icon.isEmpty
        ? 'service-type-${video ? "video" : "image"}'
        : preset.icon;
    return PopScope(
      canPop: !_saving,
      child: ModelEditorPage(
        title: widget.enabled ? '编辑配置' : '连接 ${preset.name}',
        onBack: _saving ? null : () => Navigator.pop(context),
        save: HeaderSaveButton(_saving ? '保存中…' : '保存', _saving ? null : _save),
        child: AbsorbPointer(
          absorbing: _saving,
          child: MediaForm(
            error: _error,
            children: [
              MediaConnection(
                icon: icon,
                name: _name,
                endpoint: _endpoint,
                apiKey: _key,
                saved: widget.enabled,
                editEndpoint: _azure,
                keyId: video ? 'video-apiKey' : 'image-apiKey',
                revealEndpoint: false,
              ),
              ModelFormSection(
                video ? '视频生成' : '图片生成',
                FutureBuilder(
                  future: _catalog,
                  builder: (context, snapshot) => ValueListenableBuilder(
                    valueListenable: _selected,
                    builder: (context, model, _) {
                      final fields =
                          snapshot.data?.models[model] as Map? ?? const {};
                      return ModelFormBlocks([
                        if (widget.draft['provider'] == 'azure')
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: TextField(
                              controller: _model,
                              decoration: modelInputDecoration(
                                context,
                                hint: uiLabel(context, '部署名称'),
                              ),
                            ),
                          )
                        else
                          MediaModelRow(
                            snapshot.data,
                            model,
                            (next) {
                              _selected.value = next;
                            },
                            defaultId:
                                (video ? preset.video : preset.image) ?? model,
                          ),
                        for (final field in fields.keys.cast<String>())
                          StatefulBuilder(
                            key: ValueKey((model, field)),
                            builder: (context, update) => MediaChoice(
                              field,
                              fields[field] as List,
                              _selected.options[field],
                              (value) => update(() {
                                if (value == null) {
                                  _selected.options.remove(field);
                                } else {
                                  _selected.options[field] = value;
                                }
                              }),
                            ),
                          ),
                      ]);
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  final _key = CredentialController();
  late final _name = TextEditingController(
    text: widget.draft['label'] as String,
  );
  late final _model = TextEditingController(
    text: widget.draft['model'] as String,
  );
  late final _endpoint = TextEditingController(
    text: widget.draft['baseURL'] as String,
  );
  late final bool _azure =
      widget.draft['provider'] == 'azure' && !widget.enabled;
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _name.dispose();
    if (_native) _selected.dispose();
    _model.dispose();
    _endpoint.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final key = _key.text.trim();
    final keyOnly =
        widget.enabled &&
        widget.draft['provider'] == 'openai-compatible' &&
        widget.draft['model'] == '';
    if (_name.text.trim().isEmpty || (!keyOnly && _modelId.isEmpty)) {
      setState(() => _error = '请填写服务名称和模型 ID');
      return;
    }
    if (_azure &&
        !RegExp(
          r'^https://[a-z0-9-]+\.openai\.azure\.com/openai/v1/?$',
        ).hasMatch(_endpoint.text.trim())) {
      setState(() => _error = '请填写 Azure OpenAI 资源地址');
      return;
    }
    if (key.isEmpty && !widget.enabled) {
      setState(() => _error = '请填写密钥');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final save = widget.video
          ? widget.host.saveVideoProfile
          : widget.host.saveImageProfile;
      await save({
        for (final field in [
          'id',
          'revision',
          'platformRevision',
          'provider',
          'size',
          'steps',
        ])
          if (widget.draft.containsKey(field)) field: widget.draft[field],
        'label': _name.text.trim(),
        'baseURL': _endpoint.text.trim(),
        'model': _modelId,
        if (_native && _selected.options.isNotEmpty)
          'options': _selected.options,
        'apiKey': key,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '保存失败，请核对配置或重新打开模型页';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_native) return _sdkEditor(context);
    final data = widget.draft;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: context.modelCanvas,
        body: SafeArea(
          child: Column(
            children: [
              SettingsTopBar(widget.video ? '确认视频服务' : '确认生图服务'),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: context.modelCard,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: [
                          TextField(
                            key: const ValueKey('media-label'),
                            controller: _name,
                            readOnly: _saving,
                            decoration: modelInputDecoration(
                              context,
                            ).copyWith(labelText: uiLabel(context, '服务名称')),
                          ),
                          TextField(
                            key: const ValueKey('media-model'),
                            controller: _model,
                            readOnly: _saving,
                            autocorrect: false,
                            decoration: modelInputDecoration(
                              context,
                            ).copyWith(labelText: uiLabel(context, _azure ? '部署名称' : '模型 ID')),
                          ),
                          if (data['size']?.toString().isNotEmpty == true ||
                              data['steps'] != null)
                            Text(
                              [
                                if (data['size']?.toString().isNotEmpty == true)
                                  data['size'],
                                if (data['steps'] != null) "${data['steps']} 步",
                              ].join(' · '),
                            ),
                          const Divider(height: 1),
                          Text(
                            uiLabel(context, '密钥仅用于以下接口'),
                            style: TextStyle(
                              fontSize: 14,
                              color: context.modelMuted,
                            ),
                          ),
                          if (_azure)
                            TextField(
                              controller: _endpoint,
                              readOnly: _saving,
                              decoration: modelInputDecoration(
                                context,
                                hint: uiLabel(context, 'https://资源名.openai.azure.com/openai/v1'),
                              ),
                            )
                          else
                            Text(
                              data['baseURL'] as String,
                              textDirection: TextDirection.ltr,
                            ),
                          CredentialInput(
                            key: ValueKey(
                              widget.video ? 'video-apiKey' : 'image-apiKey',
                            ),
                            controller: _key,
                            readOnly: _saving,
                            decoration: modelInputDecoration(
                              context,
                              hint: uiOptional(context, widget.enabled ? '留空则保持不变' : null),
                            ).copyWith(labelText: uiLabel(context, 'API Key（密钥）')),
                            onSubmitted: (_) => _save(),
                          ),
                          if (_error != null)
                            Text(
                              uiLabel(context, _error!),
                              style: TextStyle(color: context.modelDanger),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(uiLabel(context, _saving ? '正在保存…' : '保存')),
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
