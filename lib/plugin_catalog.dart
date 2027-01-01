part of 'plugins.dart';

const _connectorsBundle = '@deepseek-ai/dsh-client-ui-connectors';

typedef _PluginBundle = ({
  String name,
  String title,
  String description,
  String? version,
  String? installSpec,
  bool installed,
  bool experimental,
  bool updatable,
  bool enabled,
  bool failed,
  String? conflict,
  bool editable,
  bool removable,
  bool hasWebSettings,
  String components,
});

Color _pluginPageColor(BuildContext context) =>
    context.dark ? const Color(0xff111114) : Colors.white;

class _PluginCatalog extends StatefulWidget {
  const _PluginCatalog({
    super.key,
    required this.remote,
    required this.onDevice,
    required this.builtins,
    this.refreshFeatures,
    this.connectors = false,
    this.connecting = false,
    this.onDrawer,
  });

  final DshRemote? remote;
  final bool onDevice, connectors, connecting;
  final VoidCallback? onDrawer;

  final List<(String, Widget)> builtins;
  final Future<void> Function()? refreshFeatures;

  @override
  State<_PluginCatalog> createState() => _PluginCatalogState();
}

class _PluginCatalogState extends State<_PluginCatalog> {
  final _query = ValueNotifier('');
  Set<String>? _officialNames;
  List<Map<String, Object?>>? _snapshot;
  Locale? _locale;
  late final _plugins =
      ValueNotifier<({List<_PluginBundle> entries, String? error})>((
        entries: const [],
        error: null,
      ));
  final _changing = <String, ValueNotifier<bool>>{};
  final _bundleRows = <String, (_PluginBundle, Widget)>{};
  late final _listChanges = Listenable.merge([_query, _plugins, _ready]);
  int _readGeneration = 0;
  int get _previewCount => widget.onDevice ? 4 : 3;
  late final _ready = ValueNotifier(widget.remote == null);

  @override
  void initState() {
    super.initState();
    if (widget.remote != null) unawaited(_loadFirstPage());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context);
    if (_locale != locale && _snapshot != null) _project(_snapshot!, locale);
    if (!widget.connectors || _ready.value) return;
    final cached = _ConnectorPreview.of(widget.remote!).catalog;
    if (cached != null && cached.locale == Localizations.localeOf(context)) {
      _plugins.value = (entries: cached.entries, error: null);
      _ready.value = true;
    }
  }

  Future<void> _loadFirstPage() async {
    await _reload();
    if (mounted) _ready.value = true;
  }

  @override
  void dispose() {
    for (final pending in _changing.values) {
      pending.dispose();
    }
    _plugins.dispose();
    _ready.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _reload({bool announce = false}) async {
    if (announce && !_ready.value) return;
    final generation = ++_readGeneration;
    final remote = widget.remote;
    if (remote == null) {
      if (announce) designNotice(context, '请先连接 DSH');
      return;
    }
    try {
      final pending = _officialNames == null || announce
          ? remote.officialConnectorNames().onError<Exception>(
              (_, _) => _officialNames ?? const <String>{},
            )
          : Future.value(_officialNames!);
      final refresh = announce ? widget.refreshFeatures?.call() : null;
      final rows = await remote.pluginBundles();
      await refresh;
      final official = await pending;
      if (!mounted || generation != _readGeneration) return;
      _officialNames = official;
      _snapshot = rows;
      _project(rows, Localizations.localeOf(context));
      if (announce) designNotice(context, '已同步最新状态');
    } on Exception catch (error) {
      if (!mounted || generation != _readGeneration) return;
      final message = _pluginError(error, '无法读取 DSH 插件');
      if (_plugins.value.error != message) {
        _plugins.value = (entries: _plugins.value.entries, error: message);
      }
    }
  }

  void _project(List<Map<String, Object?>> rows, Locale locale) {
    _locale = locale;
    final entries = [
      for (final row in rows)
        if (row['name'] case final String name)
          if (name != _connectorsBundle &&
              widget.connectors == _officialNames!.contains(name))
            if (row['installed'] == true ||
                row['installTarget'] != null ||
                (row['optional'] == true && row['availability'] != 'missing'))
              _readBundle(row, name, locale),
    ];
    if (!widget.connectors && entries.any((item) => !item.editable)) {
      // Keep the host order within each group. This only runs on a new snapshot or locale.
      final ordered = [
        ...entries.where((e) => e.editable),
        ...entries.where((e) => !e.editable),
      ];
      entries.setAll(0, ordered);
    }
    if (widget.connectors) {
      _ConnectorPreview.of(widget.remote!).catalog = (
        locale: locale,
        entries: entries,
      );
    }
    if (!listEquals(entries, _plugins.value.entries) ||
        _plugins.value.error != null) {
      final present = {for (final bundle in entries) bundle.name};
      _bundleRows.removeWhere((name, _) => !present.contains(name));
      _plugins.value = (entries: entries, error: null);
    }
  }

  _PluginBundle _readBundle(
    Map<String, Object?> row,
    String name,
    Locale locale,
  ) {
    final meta = row['meta'] as Map?;
    final conflict = _pluginConflict(row['error']);
    String? localized(Object? value) => switch (value) {
      final String text => text,
      final Map translations =>
        (translations[locale.toLanguageTag()] ??
                translations[locale.languageCode] ??
                translations['en'])
            as String?,
      _ => null,
    };
    return (
      name: name,
      hasWebSettings: (row['rows'] as List? ?? const []).whereType<Map>().any(
        (r) => r['rowId'] == 'relink-settings-${Uri.encodeComponent(name)}',
      ),
      components: (row['rows'] as List? ?? const [])
          .whereType<Map>()
          .map((r) => r['moduleName'])
          .whereType<String>()
          .join('\n'),
      title: localized(meta?['title']) ?? name,
      description:
          localized(meta?['description']) ??
          row['description'] as String? ??
          '',
      version: row['version'] as String?,
      installSpec: (row['installTarget'] as Map?)?['spec'] as String?,
      installed:
          row['availability'] != 'missing' &&
          (row['installed'] == true ||
              row['optional'] == true ||
              row['enabled'] == true),
      experimental: row['optional'] == true && row['listedByDefault'] == false,
      updatable: row['update'] == 'registry',
      enabled: conflict == null && row['enabled'] == true,
      failed: row['error'] != null,
      conflict: conflict,
      editable: conflict == null &&
          row['readOnlyReason'] == null &&
          row['availability'] != 'missing',
      removable: row['removable'] == true && row['readOnlyReason'] == null,
    );
  }

  Future<void> _pluginsChanged() async {
    if (!mounted) return;
    final remote = widget.remote;
    if (remote != null && !widget.connectors) {
      // A drawer can keep the model page mounted behind the plugin sheet.
      // Only invalidate this host after a change, not on every catalog read.
      context
          .findAncestorWidgetOfExactType<UncontrolledProviderScope>()
          ?.container
          .invalidate(mediaCatalogProvider(remote));
    }
    await _reload();
  }

  Future<void> _install({String spec = ''}) async {
    final remote = widget.remote;
    if (remote == null) {
      designNotice(context, '请先连接 DSH');
      return;
    }
    await _showPluginSheet<void>(
      context,
      (_) => _PluginInstallSheet(
        remote: remote,
        onDevice: widget.onDevice,
        initialSpec: spec,
        onChange: _pluginsChanged,
      ),
    );
  }

  Future<void> _toggle(_PluginBundle bundle, ValueNotifier<bool> busy) async {
    final remote = widget.remote;
    if (remote == null || busy.value || !bundle.editable) return;
    busy.value = true;
    try {
      final result = await remote.setPluginBundleEnabled(
        bundle.name,
        !bundle.enabled,
      );
      if (!mounted) return;
      final message = _pluginChangeMessage(result);
      if (message != null) designNotice(context, message);
      await _pluginsChanged();
    } on Exception catch (error) {
      if (mounted) designNotice(context, _pluginError(error, '无法修改插件状态'));
      if (mounted) await _reload();
    } finally {
      if (mounted) busy.value = false;
    }
  }

  Future<void> _details(_PluginBundle bundle, ValueNotifier<bool> busy) async {
    final remote = widget.remote;
    if (remote == null || busy.value) return;
    final management = _PluginManagement(bundle, remote, _pluginsChanged);
    final details = _PluginDetailsSheet(
      management: management,
      hasAccount: widget.connectors,
    );
    if (widget.connectors) {
      await _showPluginSheet<void>(context, (_) => details);
    } else {
      await Navigator.push(
        context,
        libraryRoute<void>(
          context,
          (page) => _DetailWeb(
            id: bundle.name,
            title: bundle.title,
            description: bundle.description,
            management: management,
            fallback: (_) => details,
            actions: {
              if (bundle.conflict == null && (bundle.removable || bundle.updatable))
                '管理插件': () async {
                  await Navigator.push(
                    page,
                    libraryRoute<void>(page, (_) => details),
                  );
                  if (mounted &&
                      page.mounted &&
                      !_plugins.value.entries.any(
                        (entry) =>
                            entry.name == bundle.name &&
                            entry.version == bundle.version,
                      )) {
                    Navigator.pop(page);
                  }
                },
            },
            toggle: !bundle.editable
                ? null
                : (value) async {
                    if (value == null) return bundle.enabled;
                    final current = _plugins.value.entries.firstWhere(
                      (b) => b.name == bundle.name,
                    );
                    if (current.enabled != value) await _toggle(current, busy);
                    final updated = _plugins.value.entries.firstWhere(
                      (b) => b.name == bundle.name,
                    );
                    if (updated.enabled != value)
                      throw StateError('not applied');
                    return updated.enabled;
                  },
          ),
        ),
      );
    }
  }

  Widget _bundleRow(_PluginBundle bundle) {
    final previous = _bundleRows[bundle.name];
    if (previous != null && previous.$1 == bundle) return previous.$2;
    final busy = _changing.putIfAbsent(bundle.name, () => ValueNotifier(false));
    if (!widget.connectors) {
      final row = _CatalogLink(
        key: ValueKey(bundle.name),
        title: bundle.title,
        icon: LibraryGlyph.plugin,
        localized: true,
        trailing: bundle.conflict != null
            ? _ConflictBadge(onTap: () => _details(bundle, busy))
            : ValueListenableBuilder(
                valueListenable: busy,
                builder: (context, changing, _) => RelinkToggle(
                  uiLabel(context, '开关 {0}', [bundle.title]),
                  value: bundle.enabled,
                  muted: !bundle.editable,
                  onTap: changing || !bundle.editable
                      ? null
                      : () => _toggle(bundle, busy),
                ),
              ),
        onTap: () => _details(bundle, busy),
      );
      _bundleRows[bundle.name] = (bundle, row);
      return row;
    }
    final subtitle = [
      if (bundle.description.isNotEmpty) bundle.description,
      if (bundle.conflict != null)
        uiLabel(context, '插件与当前 DSH 版本不兼容')
      else if (bundle.failed)
        '启动失败'
      else if (bundle.version != null)
        'v${bundle.version}',
    ].join(' · ');
    final row = ValueListenableBuilder(
      key: ValueKey(bundle.name),
      valueListenable: busy,
      builder: (_, changing, _) => _PluginRow(
        icon: widget.connectors ? LibraryGlyph.connector : LibraryGlyph.plugin,
        title: bundle.title,
        description: subtitle,
        onTap: changing
            ? null
            : bundle.installed
            ? () => _details(bundle, busy)
            : bundle.installSpec == null
            ? null
            : () => _install(spec: bundle.installSpec!),
        trailing: bundle.conflict != null
            ? _ConflictBadge(onTap: () => _details(bundle, busy))
            : !bundle.installed && bundle.installSpec != null
            ? TextButton(
                onPressed: () => _install(spec: bundle.installSpec!),
                child: Text(uiLabel(context, '安装')),
              )
            : RelinkToggle(
                '开关 ${bundle.title}',
                value: bundle.enabled,
                onTap: changing || !bundle.editable
                    ? null
                    : () => _toggle(bundle, busy),
              ),
      ),
    );
    _bundleRows[bundle.name] = (bundle, row);
    return row;
  }

  Future<void> _moreBuiltins() async {
    await Navigator.of(context).push(
      libraryRoute<void>(
        context,
        (_) => Scaffold(
          backgroundColor: _pluginPageColor(context),
          body: SafeArea(
            child: Column(
              children: [
                const LibraryHeader('内置功能'),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(top: 4, bottom: 42),
                    children: [for (final (_, row) in widget.builtins) row],
                  ),
                ),
              ],
            ),
          ),
        ),
        duration: const Duration(milliseconds: 340),
      ),
    );
  }

  Widget _catalog() {
    if (widget.connecting || (!widget.connectors && !_ready.value)) {
      // Search may change on each keystroke. Until the first snapshot arrives
      // the placeholder geometry only depends on the page and row count.
      if (widget.connectors) return const _PluginSkeleton(connectors: true);
      return _previewCount == 4
          ? const _PluginSkeleton(connectors: false, rows: 4)
          : const _PluginSkeleton(connectors: false, rows: 3);
    }
    final query = _query.value;
    final (:entries, :error) = _plugins.value;
    bool matches(_PluginBundle row) =>
        query.isEmpty ||
        row.title.toLowerCase().contains(query) ||
        row.name.toLowerCase().contains(query) ||
        row.description.toLowerCase().contains(query);
    if (widget.connectors) {
      final official = entries.where(matches);
      final header = <Widget>[
        if (error != null)
          _PluginRow(
            icon: LibraryGlyph.refresh,
            title: '重新读取连接器',
            description: error,
            onTap: _reload,
          ),
        if (official.isNotEmpty) ...[
          const _PluginSection('官方连接器'),
          for (final (index, row) in official.indexed)
            _PluginListRow(
              key: ValueKey(row.name),
              row: _bundleRow(row),
              divided: index > 0,
            ),
          const _PluginDivider(),
        ],
      ];
      final remote = widget.remote;
      if (remote != null) {
        return _ConnectorCatalog(
          remote: remote,
          query: query,
          header: header,
          catalogReady: _ready.value,
        );
      }
      return ListView(
        children: [
          _PluginRow(
            icon: LibraryGlyph.connector,
            title: '请先连接 DSH',
            description: '',
          ),
        ],
      );
    }
    final experimental = entries.where(
      (row) => row.installed && row.experimental && matches(row),
    );
    final matching = entries
        .where((row) => row.installed && !row.experimental && matches(row))
        .toList(growable: false);
    final total = matching.length;
    final previewCount = _previewCount;
    final builtins = query.isEmpty
        ? widget.builtins.take(previewCount)
        : widget.builtins.where(
            (row) =>
                row.$1.contains(query) ||
                uiLabel(context, row.$1).toLowerCase().contains(query) ||
                row.$1 == _Builtin.web.title && '联网搜索'.contains(query),
          );
    final pluginRows = <Widget>[
      if (builtins.isNotEmpty) ...[
        _PluginSection('内置功能', action: '更多', onTap: _moreBuiltins),
        for (final (_, row) in builtins) row,
        const _PluginDivider(),
      ],
      ...[
        _PluginSection('扩展插件', action: '安装', onTap: _install),
        if (total > 0)
          for (final bundle in matching) _bundleRow(bundle)
        else if (error == null)
          if (query.isEmpty)
            _CatalogLink(
              title: '安装扩展插件',
              install: true,
              icon: LibraryGlyph.plugin,
              onTap: _install,
            )
          else
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(uiLabel(context, '没有找到匹配的插件')),
            ),
        if (error != null)
          _PluginRow(
            title: '重新读取插件',
            icon: LibraryGlyph.refresh,
            description: error,
            onTap: _reload,
          ),
      ],
      if (experimental.isNotEmpty) ...[
        const _PluginDivider(),
        const _PluginSection('实验性插件'),
        for (final bundle in experimental) _bundleRow(bundle),
      ],
    ];
    return ListView(
      padding: const EdgeInsets.only(top: 6, bottom: 42),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: pluginRows,
    );
  }

  @override
  Widget build(BuildContext context) {
    final secondary = ModalRoute.of(context)?.secondaryAnimation;
    final content = ListenableBuilder(
      listenable: _listChanges,
      builder: (_, _) => _catalog(),
    );
    final page = Column(
      children: [
        LibrarySearchHeader(
          title: widget.connectors ? '连接器' : '插件',
          hint: uiLabel(context, widget.connectors ? '搜索连接器或 MCP…' : '搜索插件…'),
          onQueryChanged: (value) => _query.value = value,
          actions: [
            _PluginRefresh(onTap: () => _reload(announce: true)),
            if (!widget.connectors)
              LibraryIconButton(
                LibraryGlyph.plusBox,
                '安装插件',
                onTap: _install,
                width: 38,
              ),
          ],
          leading: widget.onDrawer == null
              ? null
              : RoundAction(
                  'header_badge_sidebar',
                  '侧边栏',
                  widget.onDrawer,
                  style: RoundStyle.lobby,
                  hitSize: 44,
                  discSize: 44,
                  iconSize: 25,
                  activeFill: Colors.transparent,
                ),
        ),
        Expanded(child: content),
      ],
    );
    return Scaffold(
      backgroundColor: _pluginPageColor(context),
      body: SafeArea(
        child: secondary == null || context.reducedMotion
            ? page
            : SlideTransition(
                textDirection: Directionality.of(context),
                position: secondary.drive(
                  Tween(
                    begin: Offset.zero,
                    end: const Offset(-.24, 0),
                  ).chain(CurveTween(curve: const Cubic(.22, 1, .36, 1))),
                ),
                child: FadeTransition(
                  opacity: secondary.drive(
                    Tween(begin: 1.0, end: .65).chain(
                      CurveTween(
                        curve: const Interval(0, 280 / 340, curve: Curves.ease),
                      ),
                    ),
                  ),
                  child: page,
                ),
              ),
      ),
    );
  }
}

class _PluginSkeleton extends StatelessWidget {
  const _PluginSkeleton({required this.connectors, this.rows = 2});
  final bool connectors;
  final int rows;

  @override
  Widget build(BuildContext context) => Semantics(
    label: uiLabel(context, connectors ? '连接器加载中' : '插件加载中'),
    excludeSemantics: true,
    child: ListView(
      key: const ValueKey('catalog-skeleton'),
      padding: const EdgeInsets.only(top: 6, bottom: 42),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        if (connectors)
          const _PluginSection('官方连接器')
        else
          const _PluginSection('内置功能', action: '更多'),
        for (var i = 0; i < rows; i++)
          if (connectors)
            _PluginListRow(
              divided: i > 0,
              row: _PluginPlaceholder(index: i),
            )
          else
            _LinkPlaceholder(i),
        const _PluginDivider(),
        if (connectors)
          const _PluginSection('自定义 MCP 服务器', action: '导入')
        else
          const _PluginSection('扩展插件', action: '安装'),
        if (connectors)
          const _PluginPlaceholder(index: 3)
        else
          const _LinkPlaceholder(3),
      ],
    ),
  );
}

class _PluginPlaceholder extends StatelessWidget {
  const _PluginPlaceholder({this.index = 1});
  final int index;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
    child: LibrarySkeleton(
      iconSize: 44,
      titleWidth: const [52.0, 68.0, 96.0, 94.0][index],
      descriptionWidth: const [114.0, 145.0, 84.0, 193.0][index],
      toggle: index != 3,
    ),
  );
}

class _PluginRefresh extends StatefulWidget {
  const _PluginRefresh({required this.onTap});
  final Future<void> Function() onTap;

  @override
  State<_PluginRefresh> createState() => _PluginRefreshState();
}

class _PluginRefreshState extends State<_PluginRefresh>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  );
  bool _running = false;

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_running) return;
    _running = true;
    if (!context.reducedMotion) unawaited(_motion.forward(from: 0));
    try {
      await widget.onTap();
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: uiLabel(context, '刷新插件'),
    child: LibraryPress(
      onTap: _refresh,
      scale: .86,
      child: SizedBox(
        width: 38,
        height: 44,
        child: Center(
          child: RotationTransition(
            turns: _motion.drive(
              CurveTween(curve: const Cubic(.32, .1, .24, 1)),
            ),
            child: LibraryIcon(
              LibraryGlyph.refresh,
              color: LibraryColors(context).ink,
            ),
          ),
        ),
      ),
    ),
  );
}

class _PluginSection extends StatelessWidget {
  const _PluginSection(this.title, {this.action, this.onTap});
  final String title;
  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 18, 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(uiLabel(context, title), style: c.text(14.5, FontWeight.w600)),
          if (action case final label?)
            LibraryPress(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  spacing: 2,
                  children: [
                    Text(
                      uiLabel(context, label),
                      style: c.text(13, FontWeight.w400, c.muted),
                    ),
                    LibraryIcon(LibraryGlyph.chev, size: 13.5, color: c.muted),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PluginListRow extends StatelessWidget {
  const _PluginListRow({super.key, required this.row, required this.divided});
  final Widget row;
  final bool divided;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (divided)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 77, end: 20),
          child: ColoredBox(
            color: LibraryColors(context).line,
            child: const SizedBox(height: .5, width: double.infinity),
          ),
        ),
      row,
    ],
  );
}

class _PluginDivider extends StatelessWidget {
  const _PluginDivider();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
    child: ColoredBox(
      color: LibraryColors(context).line,
      child: const SizedBox(height: .5),
    ),
  );
}

// A built-in can be visible in the preview, search and full list. Cache its
// read for this host, and only notify its switches on a write or explicit refresh.
class _FeatureSwitch extends ChangeNotifier {
  _FeatureSwitch(this.change);
  final _ToggleDetail change;
  bool? enabled;
  bool started = false, failed = false, _disposed = false;
  Future<bool>? _pending;
  bool get busy => _pending != null;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<bool> apply(bool? next) {
    final pending = _pending;
    if (pending != null)
      return next == null ? pending : Future.error(StateError('busy'));
    if (next == null && enabled != null) return Future.value(enabled!);
    return _start(next);
  }

  Future<bool> _start(bool? next) {
    started = true;
    final old = enabled;
    final hadError = failed;
    failed = false;
    final future = Future.sync(() => change(next))
        .then(
          (result) {
            enabled = result;
            return result;
          },
          onError: (Object error, StackTrace stack) {
            failed = enabled == null;
            Error.throwWithStackTrace(error, stack);
          },
        )
        .whenComplete(() {
          _pending = null;
          if (!_disposed &&
              (next != null || old != enabled || failed || hadError))
            notifyListeners();
        });
    _pending = future;
    if (!_disposed && next != null) notifyListeners();
    return future;
  }

  Future<void> refresh() async {
    if (busy || _disposed) return;
    try {
      await _start(null);
    } catch (_) {
      /* A failed read keeps the last confirmed state. */
    }
  }
}

class _FeatureControl extends StatefulWidget {
  const _FeatureControl(this.feature, this.title);
  final _FeatureSwitch feature;
  final String title;
  @override
  State<_FeatureControl> createState() => _FeatureControlState();
}

class _FeatureControlState extends State<_FeatureControl> {
  void _ensure() {
    final feature = widget.feature;
    if (!feature.started) unawaited(feature.refresh());
  }

  @override
  void initState() {
    super.initState();
    _ensure();
  }

  @override
  void didUpdateWidget(_FeatureControl old) {
    super.didUpdateWidget(old);
    if (old.feature != widget.feature) _ensure();
  }

  Future<void> _toggle(bool next) async {
    try {
      await widget.feature.apply(next);
    } catch (_) {
      if (mounted) designNotice(context, '操作失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.feature,
    builder: (context, _) {
      final state = widget.feature;
      final enabled = state.enabled;
      if (enabled == null) {
        if (state.failed)
          return IconButton(
            tooltip: uiLabel(context, '重试'),
            onPressed: state.refresh,
            icon: const Icon(Icons.refresh_rounded, size: 20),
          );
        return const SizedBox.square(dimension: 44);
      }
      return RelinkToggle(
        uiLabel(context, '开关 {0}', [widget.title]),
        value: enabled,
        onTap: state.busy ? null : () => _toggle(!enabled),
      );
    },
  );
}

class _CatalogLink extends StatelessWidget {
  const _CatalogLink({
    super.key,
    required this.title,
    required this.icon,
    required this.onTap,
    this.art,
    this.feature,
    this.fixed = false,
    this.install = false,
    this.trailing,
    this.localized = false,
  });
  final String title;
  final String? art;
  final LibraryGlyph icon;
  final VoidCallback onTap;
  final _FeatureSwitch? feature;
  final Widget? trailing;
  final bool fixed, localized, install;
  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    final name = localized ? title : uiLabel(context, title);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: LibraryPress(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  spacing: 12,
                  children: [
                    if (art != null)
                      SvgPicture.asset(
                        'assets/plugin-details/$art.svg',
                        width: 20,
                        height: 20,
                      )
                    else
                      LibraryIcon(icon, size: 20, color: accent),
                    Expanded(
                      child: Text(
                        name,
                        style: c.text(15.5, FontWeight.w400, c.ink),
                      ),
                    ),
                    if (install)
                      LibraryIcon(LibraryGlyph.chev, size: 14, color: c.muted),
                  ],
                ),
              ),
            ),
          ),
          if (feature case final state?)
            _FeatureControl(state, name)
          else if (fixed)
            RelinkToggle(
              uiLabel(context, '开关 {0}', [name]),
              value: true,
              muted: true,
              onTap: null,
            )
          else if (!install)
            trailing ?? const SizedBox.square(dimension: 44),
        ],
      ),
    );
  }
}

class _LinkPlaceholder extends StatelessWidget {
  const _LinkPlaceholder(this.index);
  final int index;
  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c.line,
        borderRadius: BorderRadius.circular(5),
      ),
    );
    return SizedBox(
      height: 48,
      child: Row(
        spacing: 12,
        children: [
          const SizedBox(width: 8),
          bar(20, 20),
          bar(const [52.0, 68.0, 96.0, 94.0][index], 13),
        ],
      ),
    );
  }
}
