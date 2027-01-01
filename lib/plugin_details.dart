part of 'plugins.dart';

typedef _ToggleDetail = Future<bool> Function(bool? value);
const _detailRoot = 'assets/plugin-details';

class _DetailWeb extends StatefulWidget {
  const _DetailWeb({
    required this.title,
    required this.description,
    required this.fallback,
    required this.id,
    this.toggle,
    this.art,
    this.actions = const {},
    this.form,
    this.management,
  });
  final String id, title, description;
  final String? art;
  final WidgetBuilder fallback;
  final _ToggleDetail? toggle;
  final Map<String, Future<void> Function()> actions;
  final _BuiltinPageState? form;
  final _PluginManagement? management;
  @override
  State<_DetailWeb> createState() => _DetailWebState();
}

class _DetailWebState extends State<_DetailWeb> {
  late final _document = _loadDocument();
  bool failed = false, busy = false;
  final _dismissMenu = ValueNotifier(0);
  bool _menuOpen = false;
  @override
  void dispose() {
    _dismissMenu.dispose();
    super.dispose();
  }

  void _back() {
    if (_menuOpen) {
      _dismissMenu.value++;
    } else {
      Navigator.maybePop(context);
    }
  }

  bool? enabled;
  Future<String> _loadDocument() async {
    final (css, html) = await (
      rootBundle.loadString('$_detailRoot/detail.css'),
      rootBundle.loadString('$_detailRoot/detail.html'),
    ).wait;
    return '<style>$css</style>$html';
  }

  Future<String> _image(String name) async {
    final data = await rootBundle.load('$_detailRoot/$name.svg');
    return 'data:image/svg+xml;base64,${base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))}';
  }

  Future<Object?> _request(String method, Map<String, dynamic> args) async {
    if (method == 'menu' && mounted) {
      final open = args['open'] == true;
      if (open != _menuOpen) setState(() => _menuOpen = open);
      return null;
    }
    if (busy || !mounted) throw StateError('busy');
    final management = widget.management;
    if (method == 'checkCompatibility' && management?.bundle.conflict != null) {
      final lang = AppLanguage.of(context);
      final message = await management!.check(retry: args['retry'] == true);
      return {
        if (message != null) 'message': lang.text(message),
        if (management.nextVersion case final version?)
          'update': lang.text('更新至 v{0}', [version]),
      };
    }
    busy = true;
    try {
      switch (method) {
        case 'ready':
          final lang = AppLanguage.of(context);
          final dark = context.dark;
          final bundle = widget.management?.bundle;
          final art = widget.art;
          final toggle = widget.toggle;
          enabled = toggle == null ? bundle?.enabled : await toggle(null);
          final artwork = art == null
              ? null
              : await (
                  _image(art),
                  _image('$art-${lang == AppLanguage.zh ? 'zh' : 'en'}'),
                ).wait;
          if (!mounted) return null;
          return {
            'locale': lang.name,
            'dark': dark,
            'id': widget.id,
            'title': bundle?.title ?? lang.text(widget.title),
            'description': bundle?.description ?? lang.text(widget.description),
            'version': bundle == null
                ? (art == null ? null : '0.4.0-rc.2')
                : bundle.version,
            'components': bundle?.components,
            if (bundle?.conflict != null) ...{
              'conflict': bundle!.conflict,
              'updatable': bundle.updatable,
              'removable': bundle.removable,
            },
            'experimental': bundle?.experimental ?? (art != null),
            'enabled': enabled,
            'editable': toggle != null,
            'custom': bundle?.hasWebSettings == true,
            'actions': widget.actions.keys.map((k) => lang.text(k)).toList(),
            'icon': artwork?.$1,
            'preview': artwork?.$2,
            'labels': {
              for (final k in [
                '关闭',
                '设置',
                '版本信息',
                '启用插件',
                '停用插件',
                '实验性',
                '保存',
                '已保存',
                '版本',
                '包名',
                '包含的组件',
                '操作失败，请重试',
                '打开设置',
                '暂无设置',
                '管理语音包',
                '内置',
                if (bundle?.conflict != null) ...[
                  '异常',
                  '插件与当前 DSH 版本不兼容',
                  '查看详情',
                  '收起详情',
                  '已停止加载此插件。请更新或重新安装兼容版本。',
                  '检查更新',
                  '正在检查更新',
                  '卸载',
                ],
              ])
                k: lang.text(k),
            },
            'form': widget.form?._webSchema(),
          };
        case 'failed':
          setState(() => failed = true);
          return null;
        case 'upgrade':
        case 'uninstall':
          if (management == null || management.bundle.conflict == null) {
            throw StateError('unavailable');
          }
          final remove = method == 'uninstall';
          final lang = AppLanguage.of(context);
          if (remove && !await confirmRelink(
            context,
            title: '卸载插件',
            detail: management.bundle.name,
            action: '卸载',
            destructive: true,
          )) return null;
          if (!mounted) return null;
          final message = await management.apply(context, remove: remove);
          return message == null ? null : lang.text(message);
        case 'toggle':
          final change = widget.toggle;
          if (change == null || enabled == null)
            throw StateError('unavailable');
          return enabled = await change(!enabled!);
        case 'action':
          await widget.actions.values.elementAt(args['index'] as int)();
          return null;
        case 'settings':
          if (enabled != true || widget.management?.bundle.hasWebSettings != true)
            throw StateError('disabled');
          final remote = widget.management!.remote;
          final name = widget.management!.bundle.name;
          final result = await remote.pluginSettingsPage(name, 'page', {
            'locale': AppLanguage.of(context).name,
            'dark': context.dark,
          });
          final html = result['html'] as String;
          if (html.isEmpty || utf8.encode(html).length > 512 * 1024)
            throw const FormatException();
          if (!mounted) return null;
          await Navigator.push(
            context,
            libraryRoute<void>(
              context,
              (_) => _ExtensionSettings(remote, name, widget.title, html),
            ),
          );
          return null;
        case 'save':
        case 'change':
          final form = widget.form!;
          if (method == 'save') {
            await form._save();
          } else {
            await form._onWebEdit(args['key'] as int, args['value']);
          }
          return mounted ? form._webSchema() : null;
      }
      throw UnsupportedError(method);
    } finally {
      busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid || failed) {
      final child = widget.fallback(context);
      if (widget.toggle == null) return child;
      return Scaffold(
        body: Column(
          children: [
            Expanded(child: child),
            SafeArea(top: false, child: _FallbackAction(widget.toggle!)),
          ],
        ),
      );
    }
    return PopScope(
      canPop: !_menuOpen,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _menuOpen) _back();
      },
      child: Scaffold(
        backgroundColor: _pluginPageColor(context),
        body: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: BackButton(
                  onPressed: _back,
                  color: LibraryColors(context).ink,
                ),
              ),
              Expanded(
                child: PluginWebSurface(
                  document: _document,
                  dismissMenu: _dismissMenu,
                  isolatedOrigin: true,
                  onRequest: _request,
                  sdkAsset: '$_detailRoot/bridge.js',
                  onFailure: () {
                    if (mounted) setState(() => failed = true);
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

class _FallbackAction extends StatefulWidget {
  const _FallbackAction(this.toggle);
  final _ToggleDetail toggle;
  @override
  State<_FallbackAction> createState() => _FallbackActionState();
}

class _FallbackActionState extends State<_FallbackAction> {
  bool? value;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    unawaited(_apply(null));
  }

  Future<void> _apply(bool? next) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      value = await widget.toggle(next);
    } catch (_) {
      if (mounted && value != null) designNotice(context, '操作失败，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: busy ? null : () => _apply(value == null ? null : !value!),
    child: Text(
      uiLabel(
        context,
        busy
            ? '加载中'
            : value == null
            ? '重试'
            : value!
            ? '停用插件'
            : '启用插件',
      ),
    ),
  );
}

class _ExtensionSettings extends StatefulWidget {
  const _ExtensionSettings(this.remote, this.name, this.title, this.html);
  final DshRemote remote;
  final String name, title, html;
  @override
  State<_ExtensionSettings> createState() => _ExtensionSettingsState();
}

class _ExtensionSettingsState extends State<_ExtensionSettings> {
  late final _source = Future.value(widget.html);
  bool failed = false;
  Future<Object?> _call(String method, Map<String, dynamic> args) async {
    if (method == 'ready')
      return {'locale': AppLanguage.of(context).name, 'dark': context.dark};
    if (method != 'load' && method != 'save') throw UnsupportedError(method);
    return widget.remote.pluginSettingsPage(
      widget.name,
      method,
      method == 'load' ? const {} : {'value': args['value']},
    );
  }

  @override
  Widget build(BuildContext context) => _PluginPage(
    widget.title,
    failed
        ? Center(child: Text(uiLabel(context, '操作失败，请重试')))
        : PluginWebSurface(
            document: _source,
            isolatedOrigin: true,
            onRequest: _call,
            sdkAsset: '$_detailRoot/bridge.js',
            onFailure: () {
              if (mounted) setState(() => failed = true);
            },
          ),
  );
}
