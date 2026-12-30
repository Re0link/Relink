part of 'plugins.dart';

mixin _PhoneEvents on WidgetsBindingObserver {
  static const channel = MethodChannel('relink/phone');
  static final _listeners = <_PhoneEvents>{};

  void _receive(String step);
  void _grantChanged(
    DshRemote remote,
    String? roleId,
    Map<String, Object?> state,
  ) {}

  void _listen() {
    if (!_listeners.add(this)) return;
    WidgetsBinding.instance.addObserver(this);
    if (_listeners.length == 1) {
      channel.setMethodCallHandler((call) async {
        if (call.method != 'state') return;
        final step = (call.arguments as Map)['step'] as String;
        for (final target in _listeners.toList()) {
          target._receive(step);
        }
      });
    }
  }

  void _unlisten() {
    if (!_listeners.remove(this)) return;
    WidgetsBinding.instance.removeObserver(this);
    if (_listeners.isEmpty) channel.setMethodCallHandler(null);
  }

  Future<void> native(String method, [bool? dark]) async {
    try {
      final result = await channel.invokeMapMethod(method, dark);
      if (_listeners.contains(this) && result != null) {
        _receive(result['step'] as String);
      }
    } on Exception {
      if (_listeners.contains(this)) _receive('error');
    }
  }
}

class PhonePreviewAccess extends ValueNotifier<bool>
    with WidgetsBindingObserver, _PhoneEvents {
  PhonePreviewAccess(this.chat, this.role) : super(false) {
    if (kReleaseMode || role.isEmpty) return;
    chat.dshStatus.addListener(_bind);
    _bind();
  }

  final ChatState chat;
  final String role;
  DshRemote? _remote;
  bool _ready = false;
  int _revision = 0;
  bool _requested = false;

  void _hide() {
    if (!_requested) return;
    _requested = false;
    unawaited(native('hidePreview'));
  }

  void _bind() {
    final remote = chat.localDshConnection;
    if (identical(_remote, remote)) return;
    _revision++;
    _ready = false;
    _hide();
    value = false;
    _remote = remote;
    if (remote == null) {
      _unlisten();
    } else {
      _listen();
      unawaited(native('status'));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) unawaited(native('status'));
  }

  @override
  void _receive(String step) {
    final ready = step == 'ready';
    if (_ready == ready) return;
    _ready = ready;
    final revision = ++_revision;
    final id = chat.existingRoleId(role);
    if (!ready || id == null) {
      _hide();
      value = false;
      return;
    }
    unawaited(_checkGrant(id, revision));
  }

  Future<void> _checkGrant(String id, int revision) async {
    try {
      final state = await _remote!.phoneControl(roleId: id);
      if (_revision != revision) return;
      value =
          state['enabled'] == true &&
          state['connected'] == true &&
          state['allowed'] == true;
    } on Exception {
      if (_revision == revision) value = false;
    }
  }

  @override
  void _grantChanged(
    DshRemote remote,
    String? roleId,
    Map<String, Object?> state,
  ) {
    if (!identical(_remote, remote)) return;
    if (roleId == null) {
      if (state['enabled'] != true) _receive('off');
    } else if (roleId == chat.existingRoleId(role)) {
      _revision++;
      value =
          _ready &&
          state['enabled'] == true &&
          state['connected'] == true &&
          state['allowed'] == true;
      if (!value) _hide();
    }
  }

  void open(BuildContext context) {
    if (!value) return;
    _requested = true;
    unawaited(native('preview', context.dark));
  }

  @override
  void dispose() {
    _revision++;
    _hide();
    chat.dshStatus.removeListener(_bind);
    _unlisten();
    super.dispose();
  }
}

class _PhoneControl extends ChangeNotifier
    with WidgetsBindingObserver, _PhoneEvents {
  _PhoneControl({this.roleId});
  final String? roleId;
  String step = 'off';

  @override
  void _receive(String next) {
    if (state?['enabled'] != true || step == next) return;
    step = next;
    if (!busy) notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed && state?['enabled'] == true) {
      unawaited(native('status'));
    }
  }

  DshRemote? _remote;
  Map<String, Object?>? state;
  bool busy = false;

  Future<bool> attach(DshRemote remote) {
    if (identical(_remote, remote)) return Future.value(state != null);
    _listen();
    _remote = remote;
    state = null;
    busy = false;
    return update();
  }

  Future<bool> update([bool? enabled, bool master = false]) async {
    final remote = _remote;
    if (busy || remote == null) return false;
    busy = true;
    if (enabled != null) notifyListeners();
    try {
      final result = await remote.phoneControl(
        enabled: enabled,
        roleId: master ? null : roleId,
      );
      if (enabled != null) {
        for (final target in _PhoneEvents._listeners.toList()) {
          target._grantChanged(remote, master ? null : roleId, result);
        }
      }
      if (!identical(_remote, remote)) return false;
      state = master && roleId != null
          ? {...result, 'allowed': state?['allowed'] == true}
          : result;
      if (result['enabled'] == true) {
        await native('status');
      } else {
        step = 'off';
      }
      return true;
    } on Exception {
      return false;
    } finally {
      if (identical(_remote, remote)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _unlisten();
    _remote = null;
    super.dispose();
  }
}

class _PhoneDetail extends StatelessWidget {
  const _PhoneDetail(this.control, this.feature);
  final _PhoneControl control;
  final _FeatureSwitch feature;
  @override
  Widget build(BuildContext context) => _DetailWeb(
    id: 'phone-control',
    title: '自动手机操作',
    description: '在角色详情中单独授权',
    toggle: feature.apply,
    actions: {
      '打开设置': () async {
        await Navigator.push(
          context,
          libraryRoute<void>(
            context,
            (_) => _PluginPage('自动手机操作', _PhoneSetup(control)),
          ),
        );
      },
    },
    fallback: (_) => _PluginPage('自动手机操作', _PhoneSetup(control)),
  );
}

void _showPhoneSetup(BuildContext context, _PhoneControl control) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: LibraryColors(context).sheet,
    isScrollControlled: true,
    builder: (_) => _PhoneSetup(control),
  );
}

({String title, String body, String? action}) _phoneStep(
  _PhoneControl control,
) {
  final (title, body, action) = switch (control.step) {
    'install' => (
      '先安装 Shizuku',
      '它帮 Relink 申请手机操作权限。到官网下载安装，完成后回到这里。',
      '去官网下载',
    ),
    'start' => (
      '启动 Shizuku',
      '已配对过？直接点「启动」。\n\n首次使用请连上 Wi-Fi。\n1. 在 Shizuku 点「配对」，允许通知。\n2. 进入系统「无线调试」，点「使用配对码配对设备」。\n3. 保留数字窗口，下拉通知栏，点 Shizuku 通知右侧的 ⌄ 展开，填入 6 位数字并发送。\n4. 回到 Shizuku 点「启动」，再返回这里。',
      '打开 Shizuku',
    ),
    'permission' => (
      '允许 Relink 连接',
      '允许后，AI 可以在虚拟屏里打开和切换应用，读取文字、截取窗口画面并操作。仅在信任的聊天中开启。',
      '请求授权',
    ),
    'pending' => ('等待你的确认', '请在 Shizuku 的弹窗中选择是否允许。', null),
    'denied' => (
      '还没有授权',
      '打开 Shizuku，在「已授权应用」里允许 Relink，然后返回这里。',
      '打开 Shizuku',
    ),
    'connect' => ('正在连接 Shizuku', '正在连接手机的虚拟屏。', null),
    'ready' => (
      '已连接 · 虚拟屏',
      '仅允许已授权的角色操作手机。应用列表、界面文字和虚拟屏窗口截图可能发给模型。当前需要会话「完全权限」，也会放宽其他工具的文件权限。请只在信任的聊天中使用。',
      '显示虚拟屏',
    ),
    'unsupported' => ('系统版本不支持', '需要 Android 11 或更新版本。', null),
    'error' => ('连接失败', '确认 Shizuku 正在运行，并且已允许 Relink 连接。', '重试'),
    _ => ('自动手机操作', '开启插件后，已授权的角色可通过 Shizuku 在虚拟屏里操作应用。', '开启'),
  };
  return (title: title, body: body, action: action);
}

class _PhoneSetup extends StatefulWidget {
  const _PhoneSetup(this.control);
  final _PhoneControl control;
  @override
  State<_PhoneSetup> createState() => _PhoneSetupState();
}

class _PhoneSetupState extends State<_PhoneSetup> {
  bool working = false;

  Future<void> _act() async {
    if (working) return;
    setState(() => working = true);
    final control = widget.control;
    try {
      switch (control.step) {
        case 'off':
          if (!await control.update(true, true)) throw StateError('enable');
        case 'install':
          if (!await launchUrl(
            Uri.https('shizuku.rikka.app', '/zh-hans/download/'),
            mode: LaunchMode.externalApplication,
          )) {
            throw StateError('download');
          }
        case 'start' || 'denied':
          await control.native('open');
        case 'permission':
          await control.native('authorize');
        case 'ready':
          await control.native('preview', context.dark);
          if (mounted && control.step == 'ready') Navigator.pop(context);
        case 'error':
          await control.native('retry');
      }
    } catch (_) {
      if (mounted) designNotice(context, '操作失败，请重试');
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.control,
    builder: (context, _) {
      final colors = LibraryColors(context);
      final step = _phoneStep(widget.control);
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                uiLabel(context, step.title),
                style: colors.text(21, FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Text(
                uiLabel(context, step.body),
                style: colors
                    .text(15, FontWeight.w400, colors.soft)
                    .copyWith(height: 1.5),
              ),
              const SizedBox(height: 22),
              if (step.action case final label?)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.ink,
                    foregroundColor: colors.page,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: working || widget.control.busy ? null : _act,
                  child: Text(uiLabel(context, label)),
                ),
              if (widget.control.step == 'start')
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.https('shizuku.rikka.app', '/zh-hans/guide/setup/'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: Text(uiLabel(context, '查看配对图解')),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class RolePhoneSettings extends StatelessWidget {
  const RolePhoneSettings({super.key, required this.chat, required this.name});
  final ChatState chat;
  final String name;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.dshStatus,
    builder: (context, status, _) {
      final remote = chat.localDshConnection;
      if (kReleaseMode || remote == null) {
        return _DeviceStatusRows.unavailable(
          kReleaseMode
              ? '暂不支持'
              : status == DshHostStatus.starting
              ? '正在连接'
              : '本机服务未连接',
        );
      }
      try {
        final id = chat.roleIdFor(name, bindStore: true);
        return _RolePhonePanel(
          key: ValueKey((remote, id)),
          roleId: id,
          remote: remote,
        );
      } on DshRemoteError {
        return const _DeviceStatusRows.unavailable('非本机角色');
      }
    },
  );
}

typedef _PhoneToggleBuilder =
    Widget Function(bool allowed, Future<bool> Function()? toggle);

Widget toolboxPhoneControl(
  DshRemote remote,
  String roleId,
  _PhoneToggleBuilder builder,
  ValueChanged<Widget> onSetup,
) => _RolePhonePanel(
  remote: remote,
  roleId: roleId,
  builder: builder,
  onSetup: onSetup,
);

class _RolePhonePanel extends StatefulWidget {
  const _RolePhonePanel({
    super.key,
    required this.remote,
    required this.roleId,
    this.builder,
    this.onSetup,
  });
  final _PhoneToggleBuilder? builder;
  final ValueChanged<Widget>? onSetup;
  final DshRemote remote;
  final String roleId;
  @override
  State<_RolePhonePanel> createState() => _RolePhonePanelState();
}

class _RolePhonePanelState extends State<_RolePhonePanel> {
  late final control = _PhoneControl(roleId: widget.roleId)
    ..attach(widget.remote);

  @override
  void dispose() {
    control.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: control,
    builder: (_, _) =>
        _DeviceStatusRows(control, widget.builder, widget.onSetup),
  );
}

class _DeviceStatusRows extends StatelessWidget {
  const _DeviceStatusRows(this.control, this.builder, this.onSetup)
    : unavailable = null;
  const _DeviceStatusRows.unavailable(this.unavailable)
    : control = null,
      builder = null,
      onSetup = null;
  final _PhoneToggleBuilder? builder;
  final ValueChanged<Widget>? onSetup;
  final _PhoneControl? control;
  final String? unavailable;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final phone = control;
    final status = phone?.state;
    final allowed = status?['allowed'] == true;
    final busy = phone?.busy ?? true;
    Future<bool> toggle() async {
      if (phone == null || busy) return false;
      if (builder != null && status?['enabled'] == false) {
        designNotice(context, '请先在插件中开启自动手机操作');
        return false;
      }
      final ok = await phone.update(status == null ? null : !allowed);
      if (!context.mounted) return false;
      if (!ok) {
        designNotice(context, '无法更新手机操控设置');
      } else if (!allowed && status != null && phone.step != 'ready') {
        if (onSetup != null) {
          onSetup!(_PhoneSetup(phone));
        } else {
          _showPhoneSetup(context, phone);
        }
      }
      return ok && phone.state?['allowed'] == true;
    }

    if (builder != null)
      return builder!(
        allowed && status?['enabled'] == true,
        busy ? null : toggle,
      );
    if (status == null && busy && unavailable == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: LibrarySkeleton(
          titleWidth: 140,
          descriptionWidth: 72,
          toggle: true,
        ),
      );
    }
    final label =
        unavailable ??
        (status == null
            ? '点按重试'
            : switch (phone!.step) {
                'off' => '插件未开启',
                'install' => '未安装',
                'start' => '未启动',
                'permission' || 'denied' => '未授权',
                'pending' => '等待授权',
                'connect' => '连接中',
                'ready' => '已连接',
                'unsupported' => '系统不支持',
                _ => '连接失败',
              });
    return companionGroup(context, [
      companionRow(
        '允许该角色操控手机',
        '',
        busy ? null : (_) => toggle(),
        trailing: _pluginToggle(
          '开关 允许该角色操控手机',
          value: status == null ? null : allowed,
          onTap: busy ? null : toggle,
        ),
      ),
      companionRow(
        'Shizuku',
        label,
        busy || phone == null
            ? null
            : status == null
            ? (_) => toggle()
            : (ctx) => _showPhoneSetup(ctx, phone),
        trailing: busy ? null : companionIcon('chevR', 14, c.muted),
      ),
      if (phone?.step == 'ready' && allowed)
        companionRow(
          '查看虚拟屏',
          '',
          (ctx) => phone!.native('preview', ctx.dark),
          trailing: companionIcon('chevR', 14, c.muted),
        ),
    ]);
  }
}
