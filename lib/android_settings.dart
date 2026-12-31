part of 'settings.dart';

typedef _KeepAliveStatus = ({bool enabled, bool allowed});

class _KeepAliveEntry extends StatefulWidget {
  const _KeepAliveEntry();

  @override
  State<_KeepAliveEntry> createState() => _KeepAliveEntryState();
}

class _KeepAliveEntryState extends State<_KeepAliveEntry> {
  static const _platform = MethodChannel('app.rp.preview/platform');
  static const _title = '增强后台保活';
  static const _usage = '后台任务使用 1 像素透明悬浮窗';
  final _status = ValueNotifier<_KeepAliveStatus?>(null);
  late final AppLifecycleListener _listener;
  bool _sheetOpen = false;
  bool _enableOnGrant = false;
  bool _opening = false;
  int _query = 0;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onResume: () {
        if (_sheetOpen || ModalRoute.of(context)?.isCurrent == true) _refresh();
      },
    );
    _refresh();
  }

  @override
  void dispose() {
    _listener.dispose();
    _status.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool? enable}) async {
    final query = ++_query;
    Map<String, bool>? values;
    try {
      values = await _platform.invokeMapMethod<String, bool>(
        enable == null ? 'androidSettingsStatus' : 'setEnhancedKeepAlive',
        enable ?? 'keepAlive',
      );
    } on PlatformException {
      values = null;
    } on MissingPluginException {
      values = null;
    }
    if (!mounted || query != _query) return;
    final pending = _enableOnGrant;
    _enableOnGrant = false;
    if (values == null ||
        values['enabled'] == null ||
        values['overlay'] == null) {
      _status.value = null;
      if (_sheetOpen) designNotice(context, '无法打开系统设置');
      return;
    }
    final state = (enabled: values['enabled']!, allowed: values['overlay']!);
    if (pending && state.allowed && !state.enabled && _sheetOpen) {
      await _refresh(enable: true);
      return;
    }
    _status.value = state;
  }

  Future<void> _permission({bool enable = false}) async {
    if (_opening) return;
    _opening = true;
    _enableOnGrant = enable;
    bool? opened;
    try {
      opened = await _platform.invokeMethod<bool>(
        'openAndroidSettings',
        'overlay',
      );
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    } finally {
      _opening = false;
    }
    if (mounted && opened != true) {
      _enableOnGrant = false;
      designNotice(context, '无法打开系统设置');
    }
  }

  Future<void> _show() async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    if (_status.value == null) _refresh();
    try {
      await showModelOverlay<void>(
        context,
        (_) => ModelSheet(
          _title,
          ValueListenableBuilder(
            valueListenable: _status,
            builder: (context, state, _) {
              final enabled = state?.enabled == true;
              void toggle() {
                if (enabled || state?.allowed == true) {
                  _refresh(enable: !enabled);
                } else {
                  _permission(enable: true);
                }
              }

              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ModelSheetRow(
                      title: _usage,
                      onTap: state == null ? null : toggle,
                      trailing: RelinkToggle(
                        _usage,
                        value: enabled,
                        muted: state?.allowed == false,
                        hitHeight: 32,
                        onTap: state == null ? null : toggle,
                      ),
                    ),
                    ModelSheetRow(
                      title: '悬浮窗权限',
                      onTap: _permission,
                      trailing: Text(
                        state == null
                            ? '—'
                            : uiLabel(context, state.allowed ? '已授权' : '未授权'),
                        style: TextStyle(
                          fontSize: 14,
                          color: context.secondaryText,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        sheetHeight: .85,
      );
    } finally {
      _sheetOpen = false;
      _enableOnGrant = false;
    }
  }

  @override
  Widget build(BuildContext context) => _SettingsEntry(
    _title,
    leading: const RpIcon('settings_task'),
    onTap: _show,
    value: ValueListenableBuilder(
      valueListenable: _status,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        return Text(
          uiLabel(
            context,
            !state.enabled
                ? '已关闭'
                : state.allowed
                ? '已开启'
                : '未授权',
          ),
        );
      },
    ),
  );
}

enum _AndroidPage {
  notifications('通知', 'settings_bell'),
  permissions('权限', 'settings_shield');

  const _AndroidPage(this.title, this.icon);
  final String title, icon;
}

class _AndroidSettings extends StatefulWidget {
  const _AndroidSettings(this.page);
  final _AndroidPage page;

  @override
  State<_AndroidSettings> createState() => _AndroidSettingsState();
}

class _AndroidSettingsState extends State<_AndroidSettings> {
  static const _platform = MethodChannel('app.rp.preview/platform');
  late final AppLifecycleListener _listener;
  Map<String, bool?> _states = const {};
  int _query = 0;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final query = ++_query;
    Map<String, bool?>? values;
    try {
      values = await _platform.invokeMapMethod<String, bool?>(
        'androidSettingsStatus',
        widget.page.name,
      );
    } on PlatformException {
      values = null;
    } on MissingPluginException {
      values = null;
    }
    if (!mounted || query != _query) return;
    final next = values ?? const <String, bool?>{};
    if (!mapEquals(next, _states)) setState(() => _states = next);
  }

  Future<void> _open(String key) async {
    if (_opening) return;
    _opening = true;
    bool? opened;
    try {
      opened = await _platform.invokeMethod<bool>('openAndroidSettings', key);
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    } finally {
      _opening = false;
    }
    if (mounted && opened != true) designNotice(context, '无法打开系统设置');
  }

  Widget _row(
    String title,
    String icon,
    String key, {
    String yes = '已开启',
    String no = '已关闭',
  }) {
    final value = _states[key];
    return _SettingsEntry(
      title,
      leading: RpIcon(icon),
      value: value == null ? null : Text(uiLabel(context, value ? yes : no)),
      onTap: () => _open(key),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _menuBackground(context),
    body: SafeArea(
      child: Column(
        children: [
          SettingsTopBar(widget.page.title),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                if (widget.page == _AndroidPage.notifications) ...[
                  _SettingsGroup([
                    _row('允许通知', 'settings_bell', 'notifications'),
                    _row('角色回复', 'settings_chat', 'reply'),
                    _row('请求批准', 'settings_shield', 'approvals'),
                  ]),
                ] else
                  _SettingsGroup([
                    _row(
                      '后台活动',
                      'settings_task',
                      'background',
                      yes: '未限制',
                      no: '已限制',
                    ),
                    _row('电池优化豁免', 'settings_battery', 'battery', no: '未开启'),
                  ]),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
