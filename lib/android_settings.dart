part of 'settings.dart';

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
                    _row(
                      '电池优化豁免',
                      'settings_battery',
                      'battery',
                      no: '未开启',
                    ),
                  ]),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
