part of 'role_profile.dart';

class _RoleVoicePage extends StatefulWidget {
  const _RoleVoicePage(this.role, this.chat, this.save);

  final ChatRole role;
  final ChatState chat;
  final Future<String?> Function(ChatRole) save;

  @override
  State<_RoleVoicePage> createState() => _RoleVoicePageState();
}

class _RoleVoicePageState extends State<_RoleVoicePage> {
  ChatRole get _role => widget.role;
  late final _signals = Listenable.merge([
    widget.chat.voiceOutput.settings,
    widget.chat.dshStatus,
  ]);
  bool _saving = false;

  Future<void> _commit(ChatRole role) async {
    if (_saving || _role.hasSameDetails(role)) return;
    setState(() => _saving = true);
    String? error;
    try {
      error = await widget.save(role);
    } catch (_) {
      error = '声音保存失败，请重试';
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
    });
    if (error != null) designNotice(context, error);
  }

  @override
  Widget build(BuildContext context) {
    final output = widget.chat.voiceOutput;
    return ListenableBuilder(
      listenable: _signals,
      builder: (context, _) {
        final settings = output.settings.value;
        final profile = settings.forRole(_role.voiceOutput);
        final remote = widget.chat.dshConnection;
        return _RoleVoiceCatalog(
          key: ValueKey((remote, profile?.id, profile?.model)),
          output: output,
          remote: remote,
          profile: profile,
          playbackRate: _role.voicePlaybackRate,
          onPlaybackRate: _saving
              ? null
              : (value) => _commit(
                  _role.copyWith(voicePlaybackRate: (value as num).toDouble()),
                ),
          selected: _role.accountVoice?.provider == profile?.id
              ? _role.accountVoice
              : null,
          onSelect: _saving || profile == null
              ? null
              : (voice) => _commit(
                  _role.copyWith(
                    accountVoice: RoleVoiceSelection(
                      profile.id,
                      voice.id,
                      voice.name,
                      settings: voice.settings,
                    ),
                  ),
                ),
          onParameter: _saving
              ? null
              : (name, value) {
                  if (_role.accountVoice case final selected?) {
                    _commit(
                      _role.copyWith(
                        accountVoice: selected.withSetting(name, value),
                      ),
                    );
                  }
                },
          provider: companionGroup(context, [
            companionRow(
              '语音提供商',
              profile?.name ?? '未选择',
              (ctx) async {
                if (_saving) return;
                final choice = await companionMenu(
                  ctx,
                  [
                    for (final (id, name) in [
                      ('', '未选择'),
                      if (remote != null)
                        (VoiceOutputSettings.deepSeekId, 'DeepSeek'),
                      for (final p in settings.profiles) (p.id, p.name),
                    ])
                      (id, (profile?.id ?? '') == id ? 'check' : '', name),
                  ],
                  customLabels: {
                    VoiceOutputSettings.deepSeekId,
                    for (final p in settings.profiles) p.id,
                  },
                );
                if (mounted && choice != null && choice != _role.voiceOutput)
                  _commit(
                    _role.copyWith(
                      voiceOutput: choice,
                      clearAccountVoice: true,
                    ),
                  );
              },
              customValue: _role.voiceOutput.isNotEmpty && profile != null,
              dropdown: true,
            ),
          ]),
          onSetup: () => const OpenLobbyTab(LobbyTab.models).dispatch(context),
          needsSetup:
              settings.profiles.isEmpty && remote == null && profile == null,
        );
      },
    );
  }
}

class _RoleVoiceCatalog extends StatefulWidget {
  const _RoleVoiceCatalog({
    super.key,
    required this.output,
    required this.remote,
    required this.profile,
    required this.playbackRate,
    required this.onPlaybackRate,
    required this.selected,
    required this.onSelect,
    required this.onParameter,
    required this.provider,
    required this.onSetup,
    required this.needsSetup,
  });

  final VoiceOutput output;
  final DshRemote? remote;
  final VoiceOutputProfile? profile;
  final double playbackRate;
  final ValueChanged<Object>? onPlaybackRate;
  final RoleVoiceSelection? selected;
  final ValueChanged<AccountVoice>? onSelect;
  final void Function(String, Object)? onParameter;
  final Widget provider;
  final VoidCallback onSetup;
  final bool needsSetup;

  @override
  State<_RoleVoiceCatalog> createState() => _RoleVoiceCatalogState();
}

class _RoleVoiceCatalogState extends State<_RoleVoiceCatalog> {
  final _voices = <String, AccountVoice>{};
  List<VoiceParameter> _parameters = const [];
  String? _cursor, _error, _previewing;
  // Slider changes keep the same account catalog. Rebuild its rows only on a page response.
  List<AccountVoice> _rows = const [];
  bool _loading = false;
  VoiceOutputTurn? _preview;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _preview?.cancel();
    if (_preview != null) unawaited(widget.output.stopPreview());
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final profile = widget.profile;
    final remote = widget.remote;
    if (profile == null || remote == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.output.catalog(
        remote,
        profile,
        cursor: more ? _cursor : null,
      );
      if (!mounted) return;
      setState(() {
        if (!more) _voices.clear();
        for (final voice in page.voices) {
          _voices[voice.id] = voice;
        }
        _rows = _voices.values.toList(growable: false);
        _cursor = page.cursor;
        _parameters = page.controls;
      });
    } on DshRemoteError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) setState(() => _error = '无法读取音色目录');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _play(
    String id, {
    Uri? sample,
    VoiceOutputProfile? synthesis,
  }) async {
    final stopping = id == _previewing;
    final previous = _preview;
    previous?.cancel();
    if (previous != null) await widget.output.stopPreview();
    if (!mounted) return;
    if (stopping) {
      setState(() {
        _preview = null;
        _previewing = null;
      });
      return;
    }
    final turn = VoiceOutputTurn();
    setState(() {
      _preview = turn;
      _previewing = id;
    });
    try {
      if (sample != null) {
        await widget.output.previewSample(sample, turn);
      } else if ((synthesis, widget.remote) case (
        final profile?,
        final remote?,
      )) {
        await widget.output.previewSynthesis(
          remote,
          profile,
          turn,
          rate: profile.usesPlaybackRate ? widget.playbackRate : 1,
        );
      }
    } on DshRemoteError catch (error) {
      if (mounted && !turn.cancelled) designNotice(context, error.message);
    } on Exception {
      if (mounted && !turn.cancelled) designNotice(context, '试听失败');
    } finally {
      if (mounted && identical(_preview, turn))
        setState(() {
          _preview = null;
          _previewing = null;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final selected = widget.selected;
    final account = _voices[selected?.id];
    final c = CompanionColors(context);
    final title = TextStyle(
      fontSize: 12,
      color: c.muted,
      fontWeight: FontWeight.w500,
    );
    final hasFooter = _loading || _cursor != null || _error != null;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  widget.provider,
                  if (widget.needsSetup)
                    companionGroup(context, [
                      TextButton(
                        onPressed: widget.onSetup,
                        child: const Text('去模型添加语音服务'),
                      ),
                    ])
                  else if (profile != null && widget.remote == null)
                    companionSection(context, '等待 DSH 连接')
                  else if (profile != null) ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            spacing: 6,
                            children: [
                              Expanded(
                                child: Row(
                                  spacing: 7,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        uiLabel(
                                          context,
                                          selected?.name ?? '未选择',
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.fg,
                                        ),
                                      ),
                                    ),
                                    if (profile.model.isNotEmpty)
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 84,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.elevated,
                                            borderRadius: BorderRadius.circular(
                                              99,
                                            ),
                                            border: Border.all(
                                              color: c.soft,
                                              width: .75,
                                            ),
                                          ),
                                          child: Text(
                                            profile.model,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: c.muted,
                                              fontSize: 11,
                                              fontFamily: 'monospace',
                                              height: 1.1,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              CompanionPress(
                                tap: () {
                                  if (selected != null &&
                                      VoiceOutput.supportsPlayback) {
                                    _play(
                                      'synthesis',
                                      synthesis: profile.withVoice(selected),
                                    );
                                  } else {
                                    designNotice(
                                      context,
                                      selected == null ? '请先选择音色' : '当前设备不支持试听',
                                    );
                                  }
                                },
                                child: Container(
                                  height: 34,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 13,
                                  ),
                                  decoration: c.ring(),
                                  child: Row(
                                    spacing: 5,
                                    children: [
                                      if (_previewing == 'synthesis')
                                        _voiceStop(c)
                                      else
                                        companionIcon('play', 16, c.fg),
                                      Text(
                                        uiLabel(
                                          context,
                                          _previewing == 'synthesis'
                                              ? '停止试听'
                                              : '合成试听',
                                        ),
                                        style: TextStyle(
                                          color: c.fg,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          if (profile.usesPlaybackRate)
                            VoiceParameterRow(
                              parameter: const VoiceParameter.playbackRate(),
                              value: widget.playbackRate,
                              onChanged: widget.onPlaybackRate,
                            ),
                          if (selected != null)
                            for (final parameter in _parameters)
                              VoiceParameterRow(
                                key: ValueKey((selected.id, parameter.id)),
                                parameter: parameter,
                                value:
                                    selected.settings[parameter.id] ??
                                    profile.settings[parameter.id] ??
                                    account?.settings[parameter.id] ??
                                    parameter.initial,
                                onChanged: widget.onParameter == null
                                    ? null
                                    : (value) => widget.onParameter!(
                                        parameter.id,
                                        value,
                                      ),
                              ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              header: true,
                              child: Text(
                                uiLabel(context, '可用音色'),
                                style: title,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: uiLabel(context, '刷新音色'),
                            constraints: const BoxConstraints.tightFor(
                              width: 32,
                              height: 32,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: _loading ? null : _load,
                            icon: companionIcon('refresh', 16, c.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (profile != null && widget.remote != null && !widget.needsSetup)
              VoiceResults(
                rows: _rows,
                selected: selected?.id,
                playing: _previewing,
                loading: _loading,
                hasMore: _cursor != null,
                onSelect: widget.onSelect,
                play: (voice) {
                  if (!VoiceOutput.supportsPlayback) {
                    designNotice(context, '当前设备不支持试听');
                    return;
                  }
                  final selection = selected?.id == voice.id
                      ? selected!
                      : RoleVoiceSelection(
                          profile.id,
                          voice.id,
                          voice.name,
                          settings: voice.settings,
                        );
                  _play(
                    voice.id,
                    sample: voice.preview,
                    synthesis: profile.withVoice(selection),
                  );
                },
              ),
            if (hasFooter)
              SliverToBoxAdapter(
                child: Center(
                  child: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(16),
                          child: CircularProgressIndicator(),
                        )
                      : TextButton(
                          onPressed: () => _load(more: _cursor != null),
                          child: Text(uiLabel(context, _error ?? '加载更多音色')),
                        ),
                ),
              ),
            if (profile == null && !widget.needsSetup)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    uiLabel(context, '请选择语音提供商'),
                    textAlign: TextAlign.center,
                    style: title,
                  ),
                ),
              )
            else
              const SliverToBoxAdapter(child: SizedBox(height: 40)),
          ],
        ),
      ),
    );
  }
}

Widget _voiceStop(CompanionColors c) => Container(
  width: 12,
  height: 12,
  decoration: BoxDecoration(
    color: c.fg,
    borderRadius: BorderRadius.circular(2),
  ),
);

class VoiceResults extends StatefulWidget {
  const VoiceResults({
    required this.rows,
    required this.selected,
    required this.playing,
    required this.loading,
    required this.hasMore,
    required this.onSelect,
    required this.play,
  });
  final List<AccountVoice> rows;
  final String? selected, playing;
  final bool loading, hasMore;
  final ValueChanged<AccountVoice>? onSelect;
  final ValueChanged<AccountVoice> play;
  @override
  State<VoiceResults> createState() => _VoiceResultsState();
}

class _VoiceResultsState extends State<VoiceResults> {
  final search = TextEditingController();
  String query = '';
  final filters = <String, String>{};
  final options = <String, Set<String>>{};
  List<AccountVoice> matches = const [];

  @override
  void initState() {
    super.initState();
    indexRows();
  }

  @override
  void didUpdateWidget(VoiceResults old) {
    super.didUpdateWidget(old);
    if (!identical(widget.rows, old.rows)) indexRows();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  // Only a catalog page changes the available filters. Typing reuses each
  // voice's normalized text, and playback or slider updates skip this work.
  void indexRows() {
    options.clear();
    for (final voice in widget.rows) {
      for (final key in const ['性别', '语言', '语气', '类型']) {
        final value = key == '类型' ? voice.categoryLabel : voice.tags[key];
        if (value != null) (options[key] ??= <String>{}).add(value);
      }
    }
    if (options.length > 1 || options['类型']?.length == 1) options.remove('类型');
    filters.removeWhere((key, value) => options[key]?.contains(value) != true);
    filter();
  }

  void filter() {
    matches = query.isEmpty && filters.isEmpty
        ? widget.rows
        : widget.rows
              .where((voice) {
                if (query.isNotEmpty && !voice.searchText.contains(query))
                  return false;
                for (final e in filters.entries) {
                  if ((e.key == '类型'
                          ? voice.categoryLabel
                          : voice.tags[e.key]) !=
                      e.value)
                    return false;
                }
                return true;
              })
              .toList(growable: false);
  }

  void updateQuery(String text) {
    final next = text.trim().toLowerCase();
    if (query == next) return;
    setState(() {
      query = next;
      filter();
    });
  }

  Widget chip(CompanionColors c, String key, Set<String> values) => Builder(
    builder: (anchor) => CompanionPress(
      tap: () async {
        final selected = await companionMenu<String>(anchor, [
          ('', filters[key] == null ? 'check' : '', '全部'),
          for (final value in values)
            (value, filters[key] == value ? 'check' : '', value),
        ], center: true);
        if (!mounted || selected == null) return;
        setState(() {
          if (selected.isEmpty) {
            filters.remove(key);
          } else {
            filters[key] = selected;
          }
          filter();
        });
      },
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: c.ring().copyWith(
          color: filters[key] == null ? Colors.transparent : c.surface,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 105),
              child: Text(
                uiLabel(context, filters[key] ?? key),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.fg, fontSize: 13),
              ),
            ),
            RotatedBox(
              quarterTurns: 1,
              child: companionIcon('chevR', 12, c.muted),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Container(
                  height: 48,
                  decoration: c.ring(),
                  child: TextField(
                    controller: search,
                    onChanged: updateQuery,
                    textInputAction: TextInputAction.search,
                    style: TextStyle(color: c.fg, fontSize: 16),
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      hintText: uiLabel(context, '搜索声音'),
                      hintStyle: TextStyle(color: c.muted),
                      prefixIcon: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: LibraryIcon(
                          LibraryGlyph.search,
                          size: 21,
                          color: c.fg,
                        ),
                      ),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: uiLabel(context, '清空搜索'),
                              icon: companionIcon('close', 18, c.muted),
                              onPressed: () {
                                search.clear();
                                updateQuery('');
                              },
                            ),
                    ),
                  ),
                ),
                if (options.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in options.entries)
                        chip(c, entry.key, entry.value),
                    ],
                  ),
                if (!widget.loading &&
                    matches.isEmpty &&
                    widget.rows.isNotEmpty)
                  Text(
                    uiLabel(
                      context,
                      widget.hasMore ? '已加载的音色中没有匹配项' : '未找到匹配的声音',
                    ),
                    style: TextStyle(color: c.muted, fontSize: 14),
                  ),
                if (!widget.loading && widget.rows.isEmpty && !widget.hasMore)
                  Text(uiLabel(context, '这个账号暂无可用音色')),
              ],
            ),
          ),
        ),
        SliverList.builder(
          itemCount: matches.length,
          itemBuilder: (_, index) {
            final voice = matches[index];
            final active = widget.selected == voice.id;
            final playing = widget.playing == voice.id;
            final last = index == matches.length - 1;
            return Semantics(
              key: ValueKey(voice.id),
              selected: active,
              child: Container(
                padding: const EdgeInsets.only(left: 6, right: 16),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(index == 0 ? 20 : 0),
                    bottom: Radius.circular(last ? 20 : 0),
                  ),
                ),
                child: Row(
                  spacing: 6,
                  children: [
                    CompanionPress(
                      label: uiLabel(
                        context,
                        playing
                            ? '停止试听'
                            : voice.preview == null
                            ? '合成试听 ${voice.name}'
                            : '试听原声 ${voice.name}',
                      ),
                      tap: () => widget.play(voice),
                      child: SizedBox.square(
                        dimension: 48,
                        child: Center(
                          child: Container(
                            width: 38,
                            height: 38,
                            alignment: Alignment.center,
                            decoration: c.ring(),
                            child: playing
                                ? _voiceStop(c)
                                : companionIcon('voicePlay', 34, c.fg),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: CompanionPress(
                        tap: () {
                          if (!active) widget.onSelect?.call(voice);
                        },
                        scale: .985,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 64),
                          decoration: last
                              ? null
                              : BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      width: .65,
                                      color: c.line,
                                    ),
                                  ),
                                ),
                          child: Row(
                            spacing: 8,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      voice.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: c.fg,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (voice.details.isNotEmpty)
                                      Text(
                                        voice.details,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: c.muted,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (active) companionIcon('check', 19, c.fg),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
