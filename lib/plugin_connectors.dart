part of 'plugins.dart';

typedef _DshRecord = Map<String, Object?>;

List<_DshRecord> _records(Object? value) =>
    (value as List? ?? const []).cast<_DshRecord>();

String _localized(BuildContext context, Object? value) {
  if (value is String) return value;
  if (value is! Map) return '';
  final locale = Localizations.localeOf(context);
  return (value[locale.toLanguageTag()] ??
              value[locale.languageCode] ??
              (locale.languageCode == 'zh' ? value['zh-CN'] : null) ??
              value['en'])
          as String? ??
      '';
}

bool _stdio(_DshRecord? raw) => raw?['transport'] == 'stdio';

Future<bool> _confirmConnector(
  BuildContext context,
  String title,
  String message,
  String action, {
  bool destructive = false,
}) => confirmRelink(
  context,
  title: title,
  detail: message,
  action: action,
  destructive: destructive,
);

Future<bool> _confirmHostCommand(BuildContext context, String command) =>
    _confirmConnector(
      context,
      '运行本地命令',
      '以下命令将在 DSH 所在设备上以当前用户权限运行。\n\n$command',
      '运行',
    );

// Drawer routes and dock tabs both dispose the page. Keep only the last
// successful data per DSH connection, never a widget or a live subscription.
class _ConnectorPreview {
  static final _byHost = Expando<_ConnectorPreview>();
  static _ConnectorPreview of(DshRemote remote) =>
      _byHost[remote] ??= _ConnectorPreview();

  ({Locale locale, List<_PluginBundle> entries})? catalog;
  _DshRecord? servers;
}

class ConnectorsPage extends StatelessWidget {
  const ConnectorsPage({super.key, required this.chat, this.onDrawer});
  final VoidCallback? onDrawer;
  final ChatState chat;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.dshStatus,
    builder: (_, status, _) {
      final remote = chat.dshConnection;
      return _PluginCatalog(
        key: ObjectKey(remote),
        remote: remote,
        connecting: remote == null && status == DshHostStatus.starting,
        onDevice: remote != null && identical(remote, chat.localDshConnection),
        connectors: true,
        onDrawer: onDrawer,
        builtins: const [],
      );
    },
  );
}

typedef _RoleToggle = Widget Function(String name, bool available);
Widget toolboxConnectors(DshRemote remote, _RoleToggle toggle) =>
    _ConnectorCatalog(
      remote: remote,
      query: '',
      header: const [],
      roleToggle: toggle,
    );

class _ConnectorCatalog extends StatefulWidget {
  const _ConnectorCatalog({
    required this.remote,
    required this.query,
    required this.header,
    this.catalogReady = true,
    this.roleToggle,
  });

  final DshRemote remote;
  final String query;
  final List<Widget> header;
  final bool catalogReady;
  final _RoleToggle? roleToggle;

  @override
  State<_ConnectorCatalog> createState() => _ConnectorCatalogState();
}

class _ConnectorCatalogState extends State<_ConnectorCatalog> {
  late final _preview = widget.roleToggle == null
      ? _ConnectorPreview.of(widget.remote)
      : null;
  late final _servers = ValueNotifier<_DshRecord?>(_preview?.servers);
  StreamSubscription<_DshRecord>? _subscription;
  String? _error;
  final _switching = <String, ValueNotifier<bool>>{};

  @override
  void initState() {
    super.initState();
    _listen();
  }

  // DSH revisions cover configuration and switches, but a runtime failure
  // can change the status without changing the configuration.
  bool _sameServers(_DshRecord? previous, _DshRecord next) {
    if (previous == null) return false;
    if (previous['available'] == false && next['available'] == false)
      return true;
    if (previous['revision'] == null ||
        previous['revision'] != next['revision']) {
      return false;
    }
    final before = _records(previous['servers']);
    final after = _records(next['servers']);
    if (before.length != after.length) return false;
    for (var i = 0; i < before.length; i++) {
      final a = before[i], b = after[i];
      if (a['state'] != b['state'] || a['error'] != b['error']) return false;
    }
    return true;
  }

  void _listen() {
    unawaited(_subscription?.cancel());
    var received = false;
    _subscription = widget.remote.watchMcpServers().listen(
      (value) {
        received = true;
        if (_preview == null || !_sameServers(_servers.value, value)) {
          _preview?.servers = value;
          _servers.value = value;
        }
        if (_error != null) setState(() => _error = null);
      },
      onError: (Object error) {
        if (mounted) setState(() => _error = _pluginError(error, '无法读取连接器'));
      },
      onDone: () {
        if (mounted && !received && _error == null) {
          setState(() => _error = '连接已断开');
        }
      },
    );
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _servers.dispose();
    for (final busy in _switching.values) {
      busy.dispose();
    }
    super.dispose();
  }

  Future<void> _switch(
    _DshRecord item,
    bool enabled,
    String revision,
    ValueNotifier<bool> busy,
  ) async {
    final id = item['id'] as String;
    final raw = item['raw'] as _DshRecord?;
    if (busy.value || raw == null) return;
    busy.value = true;
    try {
      if (enabled &&
          _stdio(raw) &&
          !await _confirmHostCommand(
            context,
            [raw['command'], ...(raw['args'] as List? ?? const [])].join(' '),
          ))
        return;
      if (!mounted) return;
      await widget.remote.setMcpServerEnabled(id, enabled, revision);
    } on Exception catch (error) {
      if (mounted) designNotice(context, _pluginError(error, '无法更新 MCP 开关'));
    } finally {
      if (mounted) busy.value = false;
    }
  }

  void _open(String revision, [_DshRecord? row]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push(
      libraryRoute<void>(
        context,
        (_) => _ConnectorForm(
          remote: widget.remote,
          server: row,
          revision: revision,
          snapshots: _servers,
        ),
        duration: const Duration(milliseconds: 340),
      ),
    );
  }

  void _import() {
    FocusManager.instance.primaryFocus?.unfocus();
    _showPluginSheet<void>(
      context,
      (_) => _ConnectorImport(remote: widget.remote),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _servers,
    builder: (context, snapshot, _) {
      if (widget.roleToggle == null &&
          (!widget.catalogReady || snapshot == null && _error == null)) {
        return const _PluginSkeleton(connectors: true);
      }
      final revision = snapshot?['revision'] as String?;
      final rows = _records(snapshot?['servers']);
      if (widget.roleToggle != null) {
        if (_error != null) {
          return TextButton(
            onPressed: _listen,
            child: Text(uiLabel(context, '连接器读取失败，点按重试')),
          );
        }
        if (rows.isEmpty) return const SizedBox.shrink();
        return Column(
          children: [
            for (final (index, row) in rows.indexed)
              _PluginListRow(
                key: ValueKey(row['id']),
                divided: index > 0,
                row: _serverRow(row, revision),
              ),
          ],
        );
      }
      final filtered = rows
          .where((row) {
            final raw = row['raw'] as _DshRecord?;
            return widget.query.isEmpty ||
                [row['name'], raw?['url'], raw?['command']]
                    .whereType<String>()
                    .join(' ')
                    .toLowerCase()
                    .contains(widget.query);
          })
          .toList(growable: false);
      return ListView(
        padding: const EdgeInsets.only(top: 6, bottom: 42),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          ...widget.header,
          _PluginSection(
            '自定义 MCP 服务器',
            action: revision == null ? null : '导入',
            onTap: revision == null ? null : _import,
          ),
          if (_error case final error?)
            _PluginRow(
              icon: LibraryGlyph.refresh,
              title: '重新读取',
              description: error,
              onTap: _listen,
            )
          else if (revision == null)
            const _PluginRow(
              icon: LibraryGlyph.mcp,
              title: 'MCP 服务暂不可用',
              description: '',
            ),
          for (final (i, row) in filtered.indexed)
            _PluginListRow(
              key: ValueKey(row['id']),
              divided: i > 0,
              row: _serverRow(row, revision),
            ),
          if (revision != null)
            _PluginRow(
              icon: LibraryGlyph.plusBox,
              title: widget.query.isNotEmpty && filtered.isEmpty
                  ? '没有找到匹配的 MCP'
                  : '添加 MCP 服务器',
              description: '',
              onTap: widget.query.isNotEmpty && filtered.isEmpty
                  ? null
                  : () => _open(revision),
            ),
        ],
      );
    },
  );

  Widget _serverRow(_DshRecord row, String? revision) {
    final raw = row['raw'] as _DshRecord?;
    final enabled = row['state'] != 'off';
    final name = row['name'] as String;
    if (widget.roleToggle != null) {
      final c = LibraryColors(context);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4.5),
        child: Row(
          children: [
            LibraryIcon(LibraryGlyph.mcp, size: 22, color: c.ink),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: c.text(16, FontWeight.w500),
              ),
            ),
            widget.roleToggle!(name, row['state'] == 'on'),
          ],
        ),
      );
    }
    final editable = raw != null && revision != null;
    final busy = _switching.putIfAbsent(
      row['id'] as String,
      () => ValueNotifier(false),
    );
    final toggle = ValueListenableBuilder(
      valueListenable: busy,
      builder: (_, changing, _) => RelinkToggle(
        '开关 $name',
        value: enabled,
        onTap: editable && !changing
            ? () => _switch(row, !enabled, revision, busy)
            : null,
      ),
    );
    return _PluginRow(
      icon: LibraryGlyph.mcp,
      title: name,
      description:
          (row['error'] ?? raw?['url'] ?? raw?['command'] ?? '无法识别的条目')
              as String,
      onTap: editable ? () => _open(revision, row) : null,
      trailing: toggle,
    );
  }
}

Future<String?> openMcpDraft(
  BuildContext context,
  DshRemote remote,
  _DshRecord draft,
  bool Function() active,
) async {
  final snapshot = await remote.watchMcpServers().first;
  if (!context.mounted || !active()) return null;
  final snapshots = ValueNotifier<_DshRecord?>(snapshot);
  String? saved;
  try {
    await Navigator.of(context).push(
      libraryRoute<void>(
        context,
        (_) => _ConnectorForm(
          remote: remote,
          server: null,
          revision: snapshot['revision'] as String,
          snapshots: snapshots,
          initial: draft,
          active: active,
          onSaved: (name) => saved = name,
        ),
        duration: const Duration(milliseconds: 340),
      ),
    );
    return saved;
  } finally {
    snapshots.dispose();
  }
}

class _ConnectorForm extends StatefulWidget {
  const _ConnectorForm({
    required this.remote,
    required this.server,
    required this.revision,
    required this.snapshots,
    this.initial,
    this.active,
    this.onSaved,
  });
  final _DshRecord? initial;
  final bool Function()? active;
  final ValueChanged<String>? onSaved;
  final DshRemote remote;
  final _DshRecord? server;
  final String revision;
  final ValueListenable<_DshRecord?> snapshots;

  @override
  State<_ConnectorForm> createState() => _ConnectorFormState();
}

class _ConnectorFormState extends State<_ConnectorForm> {
  late final _raw =
      widget.server?['raw'] as _DshRecord? ??
      widget.initial ??
      const <String, Object?>{};
  late final _name = TextEditingController(
    text: (widget.server ?? widget.initial)?['name'] as String?,
  );
  late final _url = TextEditingController(text: _raw['url'] as String?);
  late final _command = TextEditingController(text: _raw['command'] as String?);
  late final _args = TextEditingController(
    text: (_raw['args'] as List? ?? const []).join('\n'),
  );
  late final _cwd = TextEditingController(text: _raw['cwd'] as String?);
  late final _oauth = _raw['oauth'] as _DshRecord?;
  late final _client = TextEditingController(
    text: _oauth?['clientId'] as String?,
  );
  late final _scope = TextEditingController(text: _oauth?['scope'] as String?);
  final _token = CredentialController();
  static final _credential = RegExp(r'^\x24\{credential:([^}]+)\}$');
  static final _bearer = RegExp(
    r'^Bearer \x24\{credential:([^}]+)\}$',
    caseSensitive: false,
  );
  late final _tokenRef = (_raw['headers'] as Map? ?? const {}).entries
      .where((row) => row.key.toString().toLowerCase() == 'authorization')
      .map((row) => _bearer.firstMatch(row.value.toString())?.group(1))
      .nonNulls
      .firstOrNull;
  late final _headers = _readPairs('headers');
  late final _env = _readPairs('env');
  final _discarded = <_ConnectorPair>[];
  late bool _local = _stdio(_raw);
  late int _auth = _tokenRef != null
      ? 1
      : _oauth != null
      ? 2
      : 0;
  bool _busy = false;
  String? _status;
  late final String _savedDraft;

  @override
  void initState() {
    super.initState();
    if (widget.server != null) _savedDraft = jsonEncode(_draft());
  }

  List<_ConnectorPair> _readPairs(String field) {
    final values = _raw[field] as Map? ?? const {};
    return [
      for (final row in values.entries)
        if (field != 'headers' ||
            _tokenRef == null ||
            row.key.toString().toLowerCase() != 'authorization')
          _ConnectorPair(
            row.key.toString(),
            row.value.toString(),
            _credential.firstMatch(row.value.toString())?.group(1),
          ),
    ];
  }

  @override
  void dispose() {
    for (final input in [
      _name,
      _url,
      _command,
      _args,
      _cwd,
      _client,
      _scope,
      _token,
    ]) {
      input.dispose();
    }
    for (final pair in [..._headers, ..._env, ..._discarded]) {
      pair.dispose();
    }
    super.dispose();
  }

  _DshRecord _draft() => {
    'name': _name.text.trim(),
    'transport': _local ? 'stdio' : 'streamable-http',
    'url': _url.text.trim(),
    'headers': _local ? [] : _headers.map((row) => row.toJson()).toList(),
    'command': _command.text.trim(),
    'args': _args.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(),
    'env': _local ? _env.map((row) => row.toJson()).toList() : [],
    'cwd': _cwd.text.trim(),
    'auth': const ['none', 'token', 'oauth'][_local ? 0 : _auth],
    'token': _token.text,
    if (!_local && _auth == 1 && _tokenRef != null) 'tokenRef': _tokenRef,
    'clientId': _client.text.trim(),
    'scope': _scope.text.trim(),
  };

  Future<void> _save() async {
    final draft = _draft();
    final enabled = widget.server?['state'] != 'off';
    if (_local &&
        enabled &&
        (draft['command'] as String).isNotEmpty &&
        !await _confirmHostCommand(
          context,
          [draft['command'], ...draft['args'] as List].join(' '),
        ))
      return;
    if (!mounted) return;
    await _apply(() async {
      if (widget.active?.call() == false)
        throw const DshRemoteError('expired', '这次请求已结束，请重新发起');
      await widget.remote.saveMcpServer(
        draft,
        widget.revision,
        id: widget.server?['id'] as String?,
      );
      widget.onSaved?.call(draft['name'] as String);
      return null;
    }, pop: true);
  }

  Future<void> _delete() async {
    if (!await _confirmConnector(
          context,
          '删除 MCP 服务器',
          _name.text,
          '删除',
          destructive: true,
        ) ||
        !mounted)
      return;
    await _apply(() async {
      await widget.remote.removeMcpServer(
        widget.server!['id'] as String,
        widget.revision,
      );
      return null;
    }, pop: true);
  }

  Future<void> _probe() => _apply(() async {
    if (jsonEncode(_draft()) != _savedDraft) return '请先保存修改，再测试已保存的连接';
    final result = await widget.remote.probeMcpServer(_name.text);
    if (result['ok'] != true) return result['message'] as String? ?? '连接测试失败';
    final count = (result['toolNames'] as List).length;
    final suffix = result['truncated'] == true ? '以上' : '';
    return '连接成功 · $count 个工具$suffix';
  });

  Future<void> _apply(
    Future<String?> Function() operation, {
    bool pop = false,
  }) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final status = await operation();
      if (!mounted) return;
      if (pop) {
        Navigator.pop(context);
      } else {
        setState(() => _status = status);
      }
    } on DshRemoteError catch (error) {
      if (mounted)
        setState(
          () => _status = error.code == 'connectors/conflict'
              ? '配置已变更，请返回列表后重新打开'
              : error.message,
        );
    } on Exception {
      if (mounted) setState(() => _status = 'DSH 未能完成操作');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  _DshRecord? _current(_DshRecord? snapshot) {
    final id = widget.server?['id'];
    return _records(
      snapshot?['servers'],
    ).where((row) => row['id'] == id).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: _pluginPageColor(context),
        body: SafeArea(
          child: Column(
            children: [
              LibraryHeader(widget.server == null ? '添加 MCP 服务器' : _name.text),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: widget.snapshots,
                  builder: (context, snapshot, _) {
                    final current = _current(snapshot);
                    if (widget.server != null && current?['raw'] == null) {
                      return Center(child: Text(uiLabel(context, '此服务器已删除或无法编辑')));
                    }
                    final pairs = _local ? _env : _headers;
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 14,
                          children: [
                            _PluginField(
                              '名称',
                              '字母、数字、下划线或连字符',
                              controller: _name,
                              readOnly: widget.server != null || _busy,
                            ),
                            _PluginSegments(
                              labels: const ['URL', '本地命令'],
                              index: _local ? 1 : 0,
                              onTap: (i) {
                                if (!_busy) setState(() => _local = i == 1);
                              },
                            ),
                            if (_local) ...[
                              _PluginField(
                                '命令',
                                '',
                                controller: _command,
                                readOnly: _busy,
                              ),
                              _PluginField(
                                '参数',
                                '每行一个参数',
                                controller: _args,
                                lines: 3,
                                readOnly: _busy,
                              ),
                              _PluginField(
                                '工作目录',
                                '可选',
                                controller: _cwd,
                                readOnly: _busy,
                              ),
                            ] else ...[
                              _PluginField(
                                'URL',
                                'https://…',
                                controller: _url,
                                readOnly: _busy,
                              ),
                              _PluginSegments(
                                labels: const ['无认证', 'Bearer 令牌', 'OAuth'],
                                index: _auth,
                                onTap: (i) {
                                  if (!_busy) setState(() => _auth = i);
                                },
                              ),
                              if (_auth == 1)
                                _PluginField(
                                  '令牌',
                                  _tokenRef == null ? '' : '已保存，留空保留',
                                  controller: _token,
                                  readOnly: _busy,
                                ),
                              if (_auth == 2) ...[
                                _PluginField(
                                  'Client ID',
                                  '可选',
                                  controller: _client,
                                  readOnly: _busy,
                                ),
                                _PluginField(
                                  'Scope',
                                  '可选',
                                  controller: _scope,
                                  readOnly: _busy,
                                ),
                                if (current?['state'] == 'on' && _oauth != null)
                                  _ConnectorAccount(
                                    remote: widget.remote,
                                    accountKey: 'mcp:' + _name.text,
                                  ),
                              ],
                            ],
                            for (final pair in pairs)
                              _ConnectorPairFields(
                                key: ObjectKey(pair),
                                pair: pair,
                                busy: _busy,
                                onRemove: () {
                                  setState(() {
                                    pairs.remove(pair);
                                    _discarded.add(pair);
                                  });
                                },
                              ),
                            _PluginButton(
                              _local ? '添加环境变量' : '添加请求头',
                              onTap: _busy
                                  ? null
                                  : () => setState(
                                      () => pairs.add(_ConnectorPair()),
                                    ),
                            ),
                            if (_status case final status?)
                              Text(
                                uiLabel(context, status),
                                style: c.text(13, FontWeight.w400, c.muted),
                              ),
                            _PluginButton(
                              '保存',
                              primary: true,
                              onTap: _busy ? null : _save,
                            ),
                            if (current?['state'] == 'on')
                              _PluginButton(
                                '测试连接',
                                onTap: _busy ? null : _probe,
                              ),
                            if (current?['inherited'] == false)
                              _PluginButton(
                                '删除',
                                danger: true,
                                onTap: _busy ? null : _delete,
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectorPair {
  _ConnectorPair([String name = '', String text = '', this.ref])
    : key = TextEditingController(text: name),
      value = CredentialController(
        text: ref == null ? text : '',
        masked: ref != null,
      );

  final TextEditingController key;
  final CredentialController value;
  final String? ref;
  bool get secret => value.masked;

  _DshRecord toJson() => {
    'key': key.text,
    'value': value.text,
    'secret': secret,
    if (secret && ref != null) 'ref': ref,
  };

  void dispose() {
    key.dispose();
    value.dispose();
  }
}

class _ConnectorPairFields extends StatefulWidget {
  const _ConnectorPairFields({
    super.key,
    required this.pair,
    required this.busy,
    required this.onRemove,
  });
  final _ConnectorPair pair;
  final bool busy;
  final VoidCallback onRemove;
  @override
  State<_ConnectorPairFields> createState() => _ConnectorPairFieldsState();
}

class _ConnectorPairFieldsState extends State<_ConnectorPairFields> {
  @override
  Widget build(BuildContext context) {
    final pair = widget.pair;
    return Row(
      spacing: 6,
      children: [
        Expanded(
          child: _PluginField(
            '名称',
            '',
            controller: pair.key,
            readOnly: widget.busy,
          ),
        ),
        Expanded(
          child: _PluginField(
            '值',
            pair.secret && pair.ref != null ? '已保存' : '',
            controller: pair.value,
            readOnly: widget.busy,
          ),
        ),
        RelinkToggle(
          '密钥',
          value: pair.secret,
          onTap: widget.busy
              ? null
              : () => setState(() => pair.value.masked = !pair.secret),
        ),
        LibraryIconButton(
          LibraryGlyph.close,
          '移除',
          extent: 32,
          size: 16,
          onTap: widget.busy ? null : widget.onRemove,
        ),
      ],
    );
  }
}

class _ConnectorImport extends StatefulWidget {
  const _ConnectorImport({required this.remote});
  final DshRemote remote;
  @override
  State<_ConnectorImport> createState() => _ConnectorImportState();
}

class _ConnectorImportState extends State<_ConnectorImport> {
  List<_DshRecord>? _sources;
  final _selected = <String, _DshRecord>{};
  int _index = 0;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  String _nameKey(_DshRecord row) =>
      (row['name'] as String).toLowerCase().replaceAll('-', '_');

  Future<void> _scan() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sources = await widget.remote.scanMcpImports();
      if (!mounted) return;
      final names = <String>{};
      setState(() {
        _sources = sources;
        _index = math.max(
          0,
          sources.indexWhere(
            (source) => _records(source['servers']).isNotEmpty,
          ),
        );
        _selected.clear();
        for (final source in sources) {
          for (final row in _records(source['servers'])) {
            if (row['blocked'] == null &&
                row['disabled'] != true &&
                row['project'] == null &&
                names.add(_nameKey(row))) {
              _selected[row['id'] as String] = row;
            }
          }
        }
      });
    } on Exception catch (error) {
      if (mounted)
        setState(() => _error = _pluginError(error, '无法读取 DSH 的导入来源'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(_DshRecord row, bool checked) {
    final id = row['id'] as String;
    setState(() {
      if (checked) {
        _selected.removeWhere(
          (_, current) => _nameKey(current) == _nameKey(row),
        );
        _selected[id] = row;
      } else {
        _selected.remove(id);
      }
    });
  }

  Future<void> _import() async {
    if (_busy || _selected.isEmpty) return;
    final commands = _selected.values
        .map((row) => row['command'])
        .whereType<String>()
        .join('\n');
    if (commands.isNotEmpty && !await _confirmHostCommand(context, commands))
      return;
    if (!mounted) return;
    final picks = [
      for (final row in _selected.values)
        {'id': row['id'] as String, 'digest': row['digest'] as String},
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final results = await widget.remote.importMcpServers(picks);
      if (!mounted) return;
      final imported = results
          .where((row) => row['status'] == 'imported')
          .length;
      if (imported == picks.length) {
        Navigator.pop(context);
      } else {
        await _scan();
        if (mounted) setState(() => _error = '已导入 $imported 项，其他条目请重新确认后再导入');
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = _pluginError(error, 'DSH 未能完成导入'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    final source = sources == null || sources.isEmpty ? null : sources[_index];
    final rows = _records(source?['servers']);
    return _PluginSheet(
      title: '导入 MCP 服务器',
      busy: _busy,
      children: [
        if (sources != null && sources.isNotEmpty)
          _PluginSegments(
            labels: [
              for (final source in sources)
                source['kind'] == 'codex' ? 'Codex' : 'Claude Code',
            ],
            index: _index,
            onTap: (index) {
              if (!_busy) setState(() => _index = index);
            },
          ),
        if (source case {'path': final String path}) Text(path),
        if (sources == null && _busy)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: LibrarySkeleton(titleWidth: 96, descriptionWidth: 182),
          )
        else if (rows.isEmpty)
          Text(switch (source?['state']) {
            'missing' => 'DSH 所在设备上没有此配置文件',
            'unreadable' => 'DSH 无法读取此配置文件',
            'read' => '此文件没有 MCP 服务器',
            _ => '',
          }),
        for (final row in rows)
          CheckboxListTile(
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: Text(row['name'] as String),
            subtitle: row['blocked'] != null
                ? Text(uiLabel(context, '无法导入'))
                : row['project'] is String
                ? Text(row['project'] as String)
                : row['disabled'] == true
                ? Text(uiLabel(context, '来源中已停用'))
                : null,
            value: _selected.containsKey(row['id']),
            onChanged: _busy || row['blocked'] != null
                ? null
                : (checked) => _select(row, checked == true),
          ),
        if (_error case final error?) ...[
          Text(uiLabel(context, error)),
          _PluginButton('重新读取', onTap: _busy ? null : _scan),
        ],
        _PluginButton(
          '导入',
          primary: true,
          onTap: _busy || _selected.isEmpty ? null : _import,
        ),
      ],
    );
  }
}

class _ConnectorAccount extends StatefulWidget {
  const _ConnectorAccount({
    required this.remote,
    this.accountKey,
    this.bundleName,
  });
  final DshRemote remote;
  final String? accountKey, bundleName;

  @override
  State<_ConnectorAccount> createState() => _ConnectorAccountState();
}

class _ConnectorAccountState extends State<_ConnectorAccount> {
  StreamSubscription<_DshRecord>? _subscription;
  _DshRecord? _account;
  String? _operationId, _openedUrl;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.remote.watchConnectorAccounts().listen((snapshot) {
      final account = _records(snapshot['accounts'])
          .where(
            (entry) => widget.accountKey != null
                ? entry['key'] == widget.accountKey
                : entry['packageName'] == widget.bundleName,
          )
          .firstOrNull;
      if (_account == null && account == null) return;
      setState(() => _account = account);
      _openStarted();
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _openStarted() {
    final operation = _account?['operation'] as Map?;
    final url = operation?['authorizationUrl'] as String?;
    if (_operationId == null ||
        operation?['id'] != _operationId ||
        url == null ||
        _openedUrl == url)
      return;
    _openedUrl = url;
    unawaited(_open(url));
  }

  Future<void> _open(String rawUrl) async {
    final url = Uri.tryParse(rawUrl);
    if (url == null ||
        url.host.isEmpty ||
        (url.scheme != 'https' && url.scheme != 'http'))
      return;
    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication) &&
          mounted) {
        designNotice(context, '无法打开授权页面');
      }
    } on Exception {
      if (mounted) designNotice(context, '无法打开授权页面');
    }
  }

  Future<void> _action(_DshRecord button, String key) async {
    if (_busy) return;
    if (button['confirm'] case final Map confirm) {
      if (!await _confirmConnector(
        context,
        _localized(context, confirm['title']),
        _localized(context, confirm['body']),
        _localized(context, confirm['label']),
      ))
        return;
    }
    if (!mounted) return;
    final command = button['command'] as Map;
    setState(() => _busy = true);
    try {
      switch (command['kind']) {
        case 'start':
          final id = await widget.remote.startConnectorAccountAction(
            key,
            command['operation'] as String,
          );
          if (!mounted) return;
          _operationId = id;
          _openedUrl = null;
          _openStarted();
        case 'cancel':
          if ((_account?['operation'] as Map?)?['id'] case final String id) {
            await widget.remote.cancelConnectorAccountAction(key, id);
          }
        case 'open':
          if ((_account?['operation'] as Map?)?['authorizationUrl']
              case final String url)
            await _open(url);
      }
    } on Exception catch (error) {
      if (mounted) designNotice(context, _pluginError(error, '无法更新连接器账号'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    if (account == null) return const SizedBox.shrink();
    final display = account['display'] as Map;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(_localized(context, display['status'])),
        if (display['detail'] case final detail?)
          Text(_localized(context, detail)),
        if (display['failure'] case final Map failure)
          Text(_localized(context, failure['text'])),
        for (final button in _records(display['buttons']))
          _PluginButton(
            _localized(context, button['label']),
            primary: button['variant'] == 'primary',
            onTap: _busy
                ? null
                : () => _action(button, account['key'] as String),
          ),
      ],
    );
  }
}
