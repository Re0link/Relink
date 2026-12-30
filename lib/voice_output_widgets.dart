import 'app_language.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'chat_mist.dart' show WallpaperMist;
import 'credential_input.dart';
import 'controls.dart'
    show HeaderSaveButton, RelinkColors, RelinkSlider, RelinkToggle, pageRoute;
import 'companion_chrome.dart' show CompanionColors, CompanionPress, TouchCue;
import 'media_form.dart';
import 'chat_failure_ui.dart';
import 'design_widgets.dart' show designNotice;
import 'dsh_remote.dart';
import 'message_frame.dart' show MessageReplyActions;
import 'message_menu.dart' show ReadMenuAction;
import 'model_form_ui.dart';
import 'voice_account.dart';
import 'voice_output.dart';

class ConversationVoiceScope extends StatefulWidget {
  const ConversationVoiceScope({
    super.key,
    required this.output,
    required this.conversation,
    required this.child,
  });

  final VoiceOutput output;
  final String? conversation;
  final Widget child;

  static ConversationVoicePlayback? of(BuildContext context) => context
      .getInheritedWidgetOfExactType<_ConversationVoiceOwner>()
      ?.playback;

  @override
  State<ConversationVoiceScope> createState() => _ConversationVoiceScopeState();
}

class _ConversationVoiceScopeState extends State<ConversationVoiceScope> {
  late var _playback = ConversationVoicePlayback(widget.output);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: () => _playback.reset());
  }

  @override
  void didUpdateWidget(ConversationVoiceScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.output != widget.output) {
      _playback.close();
      _playback = ConversationVoicePlayback(widget.output);
    } else if (oldWidget.conversation != widget.conversation) {
      _playback.reset();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _playback.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _playback.close();
    },
    child: _ConversationVoiceOwner(playback: _playback, child: widget.child),
  );
}

class _ConversationVoiceOwner extends InheritedWidget {
  const _ConversationVoiceOwner({required this.playback, required super.child});
  final ConversationVoicePlayback playback;

  @override
  bool updateShouldNotify(_ConversationVoiceOwner oldWidget) =>
      oldWidget.playback != playback;
}

class VoiceOutputPicker extends StatelessWidget {
  const VoiceOutputPicker({
    super.key,
    required this.settings,
    required this.selected,
    required this.label,
    this.role = false,
    required this.onChanged,
  });
  final VoiceOutputSettings settings;
  final String selected, label;
  final bool role;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    const disabled = '';
    final entries = <String, String>{
      disabled: role ? '未选择' : '关闭',
      if (role) VoiceOutputSettings.deepSeekId: 'DeepSeek',
      for (final provider in settings.profiles) provider.id: provider.name,
    };
    return VoiceDropdown<String>(
      label: uiLabel(context, label),
      value: entries.containsKey(selected) ? selected : disabled,
      choices: entries,
      onChanged: onChanged,
    );
  }
}

class VoiceDropdown<T extends Object> extends StatefulWidget {
  const VoiceDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> choices;
  final ValueChanged<T>? onChanged;

  @override
  State<VoiceDropdown<T>> createState() => _VoiceDropdownState<T>();
}

class _VoiceDropdownState<T extends Object> extends State<VoiceDropdown<T>> {
  final _menu = MenuController();
  final _fieldFocus = FocusNode();
  late var _options = _buildOptions();

  @override
  void didUpdateWidget(VoiceDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        !mapEquals(oldWidget.choices, widget.choices)) {
      _options = _buildOptions();
    }
  }

  @override
  void dispose() {
    _fieldFocus.dispose();
    super.dispose();
  }

  List<Widget> _buildOptions() => [
    for (final MapEntry(:key, :value) in widget.choices.entries)
      SizedBox(
        width: double.infinity,
        child: Semantics(
          selected: key == widget.value,
          child: MenuItemButton(
            style: MenuItemButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            trailingIcon: SizedBox.square(
              dimension: 20,
              child: key == widget.value
                  ? const Icon(Icons.check_rounded, size: 20)
                  : null,
            ),
            onPressed: () {
              if (mounted && key != widget.value) widget.onChanged?.call(key);
            },
            child: Text(value, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ),
      ),
  ];

  void _menuChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: !_menu.isOpen,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _menu.isOpen) _menu.close();
      },
      child: LayoutBuilder(
        builder: (context, bounds) => MenuAnchor(
          controller: _menu,
          childFocusNode: _fieldFocus,
          onOpen: _menuChanged,
          onClose: _menuChanged,
          alignmentOffset: const Offset(0, 4),
          consumeOutsideTap: true,
          crossAxisUnconstrained: false,
          animated: !MediaQuery.disableAnimationsOf(context),
          style: MenuStyle(
            alignment: AlignmentDirectional.bottomStart,
            minimumSize: WidgetStatePropertyAll(Size(bounds.maxWidth, 0)),
            maximumSize: WidgetStatePropertyAll(Size(bounds.maxWidth, 288)),
            backgroundColor: WidgetStatePropertyAll(colors.surfaceContainer),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            elevation: const WidgetStatePropertyAll(2),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(vertical: 4),
            ),
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
            ),
          ),
          menuChildren: _options,
          builder: (context, menu, _) => Semantics(
            expanded: menu.isOpen,
            child: TextButton(
              focusNode: _fieldFocus,
              onPressed: widget.onChanged == null
                  ? null
                  : () => menu.isOpen ? menu.close() : menu.open(),
              style: TextButton.styleFrom(
                foregroundColor: colors.onSurface,
                elevation: 0,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                minimumSize: const Size(0, 56),
                shape: RoundedRectangleBorder(
                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                  side: BorderSide(
                    color: menu.isOpen ? colors.outline : colors.outlineVariant,
                  ),
                ),
              ),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          uiLabel(context, widget.label),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          uiLabel(context, widget.choices[widget.value] ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    menu.isOpen
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<bool?> openVoiceServiceEditor(
  BuildContext context,
  DshRemote remote,
  VoiceOutput output, {
  VoiceOutputProfile? existing,
  VoicePlatform? preset,
}) => Navigator.of(context).push(
  pageRoute<bool>(
    context,
    (_) =>
        VoiceServiceEditor(remote, output, existing: existing, preset: preset),
  ),
);

class VoiceServiceEditor extends StatefulWidget {
  const VoiceServiceEditor(
    this.remote,
    this.output, {
    super.key,
    this.existing,
    this.preset,
  });
  final DshRemote remote;
  final VoiceOutput output;
  final VoiceOutputProfile? existing;
  final VoicePlatform? preset;

  @override
  State<VoiceServiceEditor> createState() => _VoiceProviderEditorState();
}

class _VoiceProviderEditorState extends State<VoiceServiceEditor> {
  late final VoicePlatform _protocol =
      widget.existing?.protocol ?? widget.preset!;
  bool get _needsVoice =>
      _protocol is PluginVoicePlatform ||
      const {
        VoiceProtocol.mistral,
        VoiceProtocol.assemblyai,
      }.contains(_protocol);
  late final _draftId =
      (widget.existing ??
              VoiceOutputProfile(
                name: '',
                protocol: _protocol,
                base: '',
                model: '',
                voice: '',
              ))
          .id;
  late final _name = TextEditingController(
    text: widget.existing?.name ?? _protocol.label,
  );
  late final _base = TextEditingController(
    text: widget.existing?.base ?? _protocol.base,
  );
  late final _model = TextEditingController(
    text: widget.existing?.model ?? _protocol.model,
  );
  late final _initialVoice = widget.existing?.voice ?? _protocol.defaultVoice;
  final _key = CredentialController();
  late final _catalog = _protocol is PluginVoicePlatform
      ? Future.value(MediaCatalog.pluginVoice(_protocol.model))
      : MediaCatalog.load('voice', _protocol.code);
  late final _picked = MediaModelDraft(_model.text, widget.existing?.settings);
  late final _chosen = ValueNotifier<AccountVoice?>(
    _initialVoice.isEmpty
        ? null
        : AccountVoice({
            'id': _initialVoice,
            'name': widget.existing?.voiceName ?? _initialVoice,
          }),
  );
  final _previewing = ValueNotifier(false);
  VoiceOutputTurn? _turn;
  bool _saving = false;
  String? _error;
  String? _loadedKey;
  VoiceCatalogPage? _page;

  VoiceOutputProfile get _profile => VoiceOutputProfile(
    id: _draftId,
    createdAt: widget.existing == null
        ? DateTime.now().millisecondsSinceEpoch
        : widget.existing!.createdAt,
    name: _name.text.trim(),
    protocol: _protocol,
    base: _base.text.trim(),
    model: _protocol == VoiceProtocol.azure
        ? _model.text.trim()
        : _picked.value,
    voice: _chosen.value?.id ?? '',
    voiceName: _chosen.value?.name,
    settings: Map.unmodifiable(_picked.options),
  );

  @override
  void dispose() {
    _cancelPreview();
    _previewing.dispose();
    _picked.dispose();
    _chosen.dispose();
    for (final field in [_name, _base, _model, _key]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<VoiceCatalogPage> _voices({String? cursor}) async {
    final key = _key.text.trim();
    if (cursor == null && key == _loadedKey && _page != null) return _page!;
    final profile = _profile;
    final page = key.isEmpty
        ? await widget.output.catalog(widget.remote, profile, cursor: cursor)
        : VoiceCatalogPage(
            await widget.remote.draftVoices(
              profile.request,
              key,
              cursor: cursor,
            ),
          );
    if (mounted && cursor == null && key == _key.text.trim()) {
      _loadedKey = key;
      _page = page;
    }
    return page;
  }

  void _cancelPreview() {
    if (_turn == null) return;
    _turn!.cancel();
    _turn = null;
    _previewing.value = false;
    widget.output.stopPlayback(this);
  }

  Future<void> _play() async {
    if (_turn != null) {
      _cancelPreview();
      return;
    }
    final voice = _chosen.value;
    if (voice == null) return;
    final sample = voice.preview;
    final key = _key.text.trim();
    if (sample == null) {
      if (key.isEmpty && widget.existing == null) {
        designNotice(context, '请先填写 API Key');
        return;
      }
      final ok = await confirmRelink(
        context,
        title: '合成试听',
        detail: '将调用当前模型生成一句语音，可能消耗额度。',
        action: '试听',
      );
      if (!mounted || ok != true) return;
    }
    final turn = _turn = VoiceOutputTurn();
    _previewing.value = true;
    try {
      if (sample != null) {
        await widget.output.previewSample(sample, turn, owner: this);
      } else {
        final audio = await widget.remote.previewDraftVoice(
          _profile.request,
          key,
          turn.cancellation,
        );
        if (!turn.cancelled)
          await widget.output.previewAudio(audio, turn, owner: this);
      }
    } catch (_) {
      if (mounted && !turn.cancelled) designNotice(context, '试听失败，请检查密钥和音色');
    } finally {
      if (mounted && _turn == turn) {
        _turn = null;
        _previewing.value = false;
      }
    }
  }

  Future<void> _chooseVoice(MediaCatalog catalog) async {
    _cancelPreview();
    final remote = catalog.remote;
    final hasKey = _key.text.trim().isNotEmpty || widget.existing != null;

    final selected = await showModelOverlay<AccountVoice>(
      context,
      (_) => _VoiceChoices(
        current: _chosen.value,
        voices: catalog.voices,
        load: remote && hasKey ? _voices : null,
        allowClear: !_needsVoice,
      ),
      sheetHeight: .76,
    );
    if (!mounted || selected == null) return;
    _chosen.value = selected.id.isEmpty ? null : selected;
  }

  Future<void> _save() async {
    if (_saving) return;
    final profile = _profile;
    final existing = widget.existing;
    final key = _key.text.trim();
    final uri = Uri.tryParse(profile.base);
    final error = switch (true) {
      _ when profile.name.isEmpty => '请填写服务名称',
      _
          when uri == null ||
              uri.scheme != 'https' ||
              uri.host.isEmpty ||
              uri.userInfo.isNotEmpty ||
              uri.hasQuery ||
              uri.hasFragment =>
        '请输入 HTTPS API 地址',
      _ when key.isEmpty && existing == null => '请填写密钥',
      _
          when !RegExp(r'^[\w./:-]{1,140}$').hasMatch(profile.model) ||
              profile.model
                  .split('/')
                  .any((p) => p.isEmpty || p == '.' || p == '..') =>
        '模型 ID 无效',
      _ when _needsVoice && profile.voice.isEmpty => '请选择音色',
      _ => null,
    };
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    _cancelPreview();
    setState(() {
      _saving = true;
      _error = null;
    });
    final output = widget.output;
    final remote = widget.remote;
    try {
      final catalog = await _catalog;
      if (catalog.remote && (existing == null || key.isNotEmpty))
        await _voices();
      if (_key.text.trim().isNotEmpty) {
        await remote.putCredential(profile.credential, _key.text.trim());
      }

      final state = output.settings.value;
      await output.configure(
        VoiceOutputSettings(
          List.unmodifiable([
            for (final item in state.profiles)
              item.id == profile.id ? profile : item,
            if (existing == null) profile,
          ]),
          _useByDefault
              ? profile.id
              : state.defaultId == profile.id
              ? ''
              : state.defaultId,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } on Exception catch (error) {
      if (existing == null) {
        try {
          await remote.removeCredential(profile.credential);
        } on Exception {}
      }
      if (mounted)
        setState(() {
          _saving = false;
          _error = error is DshRemoteError
              ? error.message
              : '无法保存提供商，请检查 DSH 连接';
        });
    }
  }

  bool? _defaultChoice;
  bool get _useByDefault {
    final state = widget.output.settings.value;
    return _defaultChoice ??
        (state.profiles.isEmpty || state.defaultId == _draftId);
  }

  Future<void> _remove() async {
    if (_saving) return;
    final profile = widget.existing!;
    final output = widget.output;
    final remote = widget.remote;
    final accepted = await confirmRelink(
      context,
      title: '移除 ${profile.name}？',
      action: '移除',
      destructive: true,
    );
    if (!mounted || accepted != true) return;
    _cancelPreview();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await output.removeProfile(remote, profile);
      if (mounted) Navigator.pop(context, true);
    } on Exception {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '无法保存语音设置';
        });
    }
  }

  Widget _parameters(MediaCatalog catalog, String model) {
    final ids = catalog.models[model] as List? ?? const [];
    if (ids.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: ModelFormSection(
        '声音参数',
        ModelFormCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              spacing: 14,
              children: [
                for (final item in ids)
                  _parameter(
                    VoiceParameter(catalog.controls[item] as Map),
                    model,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _parameter(VoiceParameter p, String model) => StatefulBuilder(
    key: ValueKey((model, p.id)),
    builder: (context, update) => VoiceParameterRow(
      parameter: p,
      value: _picked.options[p.id] ?? p.initial,
      onChanged: (value) {
        _cancelPreview();
        update(() => _picked.options[p.id] = value);
      },
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_saving,
    child: ModelEditorPage(
      title: widget.existing?.name ?? '连接 ${_protocol.label}',
      onBack: _saving ? null : () => Navigator.pop(context),
      save: HeaderSaveButton(
        _saving
            ? '保存中…'
            : widget.existing == null
            ? '保存'
            : '保存修改',
        _saving ? null : _save,
      ),
      child: AbsorbPointer(
        absorbing: _saving,
        child: MediaForm(
          error: _error,
          children: [
            MediaConnection(
              icon: _protocol.icon,
              name: _name,
              endpoint: _base,
              apiKey: _key,
              saved: widget.existing != null,
              editEndpoint: widget.existing == null && _protocol.base.isEmpty,
              keyId: 'voice-apiKey',
              revealEndpoint:
                  _protocol is PluginVoicePlatform ||
                  _base.text != _protocol.base,
            ),
            FutureBuilder(
              future: _catalog,
              builder: (context, snapshot) {
                final catalog = snapshot.data;
                return ValueListenableBuilder(
                  valueListenable: _picked,
                  builder: (context, model, _) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ModelFormSection(
                          '配音',
                          ModelFormBlocks([
                            if (_protocol == VoiceProtocol.azure)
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
                              MediaModelRow(catalog, model, (value) {
                                _cancelPreview();
                                if (_protocol is PluginVoicePlatform &&
                                    value != _picked.value) {
                                  _page = null;
                                  _chosen.value = null;
                                }
                                _picked.value = value;
                              }, defaultId: _protocol.model),
                            ValueListenableBuilder(
                              valueListenable: _chosen,
                              builder: (context, voice, _) => MediaOptionRow(
                                '默认音色',
                                voice?.name ?? '选择音色',
                                () async {
                                  final data = await _catalog;
                                  if (mounted) await _chooseVoice(data);
                                },
                                trailing: voice == null
                                    ? null
                                    : ValueListenableBuilder(
                                        valueListenable: _previewing,
                                        builder: (context, playing, _) =>
                                            IconButton(
                                              tooltip: uiLabel(context, playing ? '停止试听' : '试听'),
                                              onPressed: _play,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              icon: Icon(
                                                playing
                                                    ? Icons.stop_circle_outlined
                                                    : Icons.play_circle_outline,
                                                color: context.modelText,
                                                size: 22,
                                              ),
                                            ),
                                      ),
                              ),
                            ),
                            StatefulBuilder(
                              builder: (context, update) {
                                const label = '设为默认配音服务';
                                void toggle() => update(
                                  () => _defaultChoice = !_useByDefault,
                                );
                                return MergeSemantics(
                                  child: InkWell(
                                    onTap: toggle,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 3,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: ExcludeSemantics(
                                              child: Text(
                                                uiLabel(context, label),
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  color: context.modelText,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                            ),
                                          ),
                                          RelinkToggle(
                                            label,
                                            value: _useByDefault,
                                            onTap: toggle,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ]),
                        ),
                        if (catalog != null) _parameters(catalog, model),
                      ],
                    );
                  },
                );
              },
            ),
            if (widget.existing != null)
              ModelFormCard(
                child: InkWell(
                  onTap: _saving ? null : _remove,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 15,
                      horizontal: 16,
                    ),
                    child: Text(
                      uiLabel(context, '移除此服务'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: context.modelDanger,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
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

class _VoiceChoices extends StatefulWidget {
  const _VoiceChoices({
    required this.current,
    required this.voices,
    required this.load,
    required this.allowClear,
  });
  final AccountVoice? current;
  final List<String> voices;
  final Future<VoiceCatalogPage> Function({String? cursor})? load;
  final bool allowClear;
  @override
  State<_VoiceChoices> createState() => _VoiceChoicesState();
}

class _VoiceChoicesState extends State<_VoiceChoices> {
  final _rows = <String, AccountVoice>{};
  String? _cursor, _error;
  bool _loading = false;
  String _query = '';
  @override
  void initState() {
    super.initState();
    for (final id in widget.voices) {
      _rows[id] = AccountVoice({'id': id, 'name': id});
    }
    if (widget.current case final v?) _rows[v.id] = v;
    if (widget.load != null) _fetch();
  }

  Future<void> _fetch() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.load!(cursor: _cursor);
      if (!mounted) return;
      for (final v in page.voices) {
        _rows[v.id] = v;
      }
      _cursor = page.cursor;
    } catch (e) {
      if (mounted) _error = e is DshRemoteError ? e.message : '音色加载失败';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final term = _query.toLowerCase();
    final matches = [
      for (final v in _rows.values)
        if (term.isEmpty ||
            v.searchText.contains(term) ||
            v.id.toLowerCase().contains(term))
          v,
    ];
    final extra = <Widget>[
      if (widget.allowClear && widget.current != null && term.isEmpty)
        ModelSheetRow(
          title: '不设默认音色',
          onTap: () =>
              Navigator.pop(context, AccountVoice({'id': '', 'name': ''})),
        ),
      if (_query.isNotEmpty &&
          _query.length <= 150 &&
          !_rows.containsKey(_query))
        ModelSheetRow(
          title: '使用音色 ID「$_query」',
          onTap: () => Navigator.pop(
            context,
            AccountVoice({'id': _query, 'name': _query}),
          ),
        ),
      if (_loading)
        const Padding(
          padding: EdgeInsets.all(18),
          child: Center(child: CircularProgressIndicator.adaptive()),
        )
      else if (_error != null || _cursor != null)
        TextButton(
          onPressed: _fetch,
          child: Text(uiLabel(context, _error == null ? '加载更多' : '$_error，重试')),
        )
      else if (matches.isEmpty && _query.isEmpty)
        Padding(padding: EdgeInsets.all(16), child: Text(uiLabel(context, '请输入音色 ID'))),
    ];
    return ModelSheet(
      '选择音色',
      ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
        shrinkWrap: true,
        itemCount: matches.length + extra.length,
        itemBuilder: (context, i) {
          if (i >= matches.length) return extra[i - matches.length];
          final voice = matches[i];
          return ModelSheetRow(
            title: voice.name,
            subtitle: voice.details.isEmpty ? null : voice.details,
            selected: widget.current?.id == voice.id,
            onTap: () => Navigator.pop(context, voice),
          );
        },
      ),
      searchHint: uiLabel(context, '搜索或输入音色 ID'),
      onSearch: (v) {
        if (_query != v.trim()) setState(() => _query = v.trim());
      },
    );
  }
}

class VoiceReadAloudButton extends StatelessWidget {
  const VoiceReadAloudButton(
    this.output,
    this.remote,
    this.roleProfile,
    this.message,
    this.text, {
    super.key,
    this.selection,
    this.playbackRate = 1,
  });
  final VoiceOutput output;
  final DshRemote remote;
  final String roleProfile, message, text;
  final RoleVoiceSelection? selection;
  final double playbackRate;

  // Hidden toolbars have no playback listeners. Resolve the current voice
  // and playback phase only when this reply's menu opens.
  ReadMenuAction? menuAction(BuildContext context) {
    final playback = ConversationVoiceScope.of(context);
    final profile = output.settings.value.synthesis(roleProfile, selection);
    if (playback == null || profile == null) return null;
    final active = playback.phaseFor(message) != VoiceReadPhase.idle;
    return (
      active: active,
      run: () {
        if (active == (playback.phaseFor(message) != VoiceReadPhase.idle)) {
          toggle(context, playback, profile);
        }
      },
    );
  }

  Future<void> toggle(
    BuildContext context,
    ConversationVoicePlayback playback,
    VoiceOutputProfile profile,
  ) async {
    if (playback.phaseFor(message) != VoiceReadPhase.idle) {
      playback.reset();
      return;
    }
    try {
      await playback.readAloud(
        remote,
        profile,
        message,
        text,
        rate: profile.usesPlaybackRate ? playbackRate : 1,
      );
    } on Exception catch (error) {
      if (!context.mounted) return;
      final hint = switch (error) {
        PlatformException(code: 'voice_file') => '找不到可播放的音频文件',
        PlatformException(code: 'voice_playback') => '音频播放失败，请重试',
        DshRemoteError(code: 'features/speech' || 'speech/disabled') =>
          error.message,
        _ when isDshTransportError(error) => '朗读服务连接中断，请重试',
        _ => '语音播放失败，请检查配音服务后再试',
      };
      showChatError(context, hint);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (selection == null || roleProfile != selection!.provider) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder(
      valueListenable: output.settings,
      builder: (_, settings, _) => switch (settings.synthesis(roleProfile, selection)) {
        final profile? => _VoicePlayButton(
          key: ValueKey((message, output, ConversationVoiceScope.of(context))),
          button: this,
          profile: profile,
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }
}

class _VoicePlayButton extends StatefulWidget {
  const _VoicePlayButton({
    super.key,
    required this.button,
    required this.profile,
  });
  final VoiceReadAloudButton button;
  final VoiceOutputProfile profile;

  @override
  State<_VoicePlayButton> createState() => _VoicePlayButtonState();
}

class _VoicePlayButtonState extends State<_VoicePlayButton> {
  late final _scope = ConversationVoiceScope.of(context);
  late final _playback =
      _scope ?? ConversationVoicePlayback(widget.button.output);
  late final VoidCallback _unsubscribe;

  @override
  void initState() {
    super.initState();
    _unsubscribe = _playback.observeReading(
      widget.button.message,
      () => setState(() {}),
    );
  }

  @override
  void dispose() {
    _unsubscribe();
    if (_scope == null) _playback.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phase = _playback.phaseFor(widget.button.message);
    final label = switch (phase) {
      VoiceReadPhase.idle => '朗读回复',
      VoiceReadPhase.loading => '取消朗读',
      VoiceReadPhase.playing => '停止朗读',
    };
    return MessageReplyActions.button(
      WallpaperMist.of(context) ? context.foreground : context.secondaryText,
      phase == VoiceReadPhase.idle ? 'read_aloud' : 'stop',
      label,
      () => widget.button.toggle(context, _playback, widget.profile),
      glyphBuilder: phase == VoiceReadPhase.loading
          ? (_, color) => RepaintBoundary(
              child: SizedBox.square(
                dimension: 13,
                child: CircularProgressIndicator(
                  color: color,
                  strokeWidth: 1.6,
                  strokeCap: StrokeCap.round,
                  value: context.reducedMotion ? .75 : null,
                ),
              ),
            )
          : null,
    );
  }
}

class VoiceParameterRow extends StatefulWidget {
  const VoiceParameterRow({
    super.key,
    required this.parameter,
    required this.value,
    this.onChanged,
  });
  final VoiceParameter parameter;
  final Object value;
  final ValueChanged<Object>? onChanged;

  @override
  State<VoiceParameterRow> createState() => _VoiceParameterRowState();
}

class _VoiceParameterRowState extends State<VoiceParameterRow> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final parameter = widget.parameter;
    final change = widget.onChanged;
    if (widget.value case final bool value) {
      return SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(uiLabel(context, parameter.label)),
        value: value,
        onChanged: change,
      );
    }
    final number = (widget.value as num).toDouble();
    final c = CompanionColors(context);
    Widget heading(String value) => Row(
      children: [
        Expanded(
          child: Text(
            uiLabel(context, parameter.label),
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: c.fg.withValues(alpha: .8),
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: c.fg,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    if (parameter.id == 'stability' && parameter.choices.length == 3) {
      const names = ['柔和', '自然', '稳定'];
      final current = (number * 2).round().clamp(0, 2);
      return Column(
        children: [
          heading(names[current]),
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('voice-stability'),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: c.elevated,
              border: Border.all(color: c.soft, width: .75),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(
              spacing: 4,
              children: [
                for (int i = 0; i < 3; i++)
                  Expanded(
                    child: Semantics(
                      selected: i == current,
                      child: CompanionPress(
                        tap: () {
                          if (current != i) change?.call(i / 2);
                        },
                        cue: TouchCue.segment,
                        child: Container(
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: i == current
                                ? c.surface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            names[i],
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: i == current
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: i == current ? c.fg : c.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    if (parameter.choices.isNotEmpty) {
      final last = parameter.choices.length - 1;
      return VoiceDropdown<int>(
        label: parameter.label,
        value: (number * last).round().clamp(0, last),
        choices: {
          for (final (index, label) in parameter.choices.indexed) index: label,
        },
        onChanged: change == null || last == 0
            ? null
            : (index) => change(index / last),
      );
    }
    final min = parameter.min!.toDouble();
    final max = parameter.max!.toDouble();
    final step = parameter.step!.toDouble();
    final value = (_drag ?? number).clamp(min, max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(
          value.toStringAsFixed(step == 1 ? 0 : 2) +
              (parameter.label == '语速' ? '×' : ''),
        ),
        SizedBox(
          height: 44,
          child: RelinkSlider(
            value: value,
            min: min,
            max: max,
            divisions: ((max - min) / step).round(),
            onChanged: change == null
                ? null
                : (next) {
                    if (_drag != next) setState(() => _drag = next);
                  },
            onChangeEnd: change == null
                ? null
                : (next) {
                    setState(() => _drag = null);
                    change(
                      step == 1
                          ? next.round()
                          : double.parse(next.toStringAsFixed(2)),
                    );
                  },
          ),
        ),
      ],
    );
  }
}
