part of 'plugins.dart';

Future<T?> _showPluginSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: _pluginPageColor(context),
      barrierColor: context.dark
          ? const Color(0xa3000000)
          : const Color(0x4d0a0c12),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      sheetAnimationStyle: context.reducedMotion
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 330),
              reverseDuration: Duration(milliseconds: 330),
            ),
      builder: builder,
    );

String _pluginError(Object error, String fallback) => switch (error) {
  DshRemoteError(:final code)
      when code == 'gateway/service-unavailable' || code == 'http/404' =>
    '当前 DSH 未提供插件管理服务',
  DshRemoteError(:final message) when message.isNotEmpty => message,
  _ => fallback,
};

String? _pluginChangeMessage(Map<String, Object?> result) {
  final failure = result['error'] as Map?;
  final process = result['packageResult'] as Map?;
  return switch (result['application']) {
    'applied' || 'cancelled' => null,
    'restart-required' => '更改已保存，重启 DSH 后生效',
    'overridden' => '当前 DSH 配置覆盖了这次修改',
    _ => switch (process?['kind'] ?? failure?['code']) {
      'pnpm-missing' => 'DSH 缺少安装插件需要的 pnpm',
      'incompatible-version' => '插件与当前 DSH 版本不兼容',
      'invalid-spec' => '请检查插件包名或仓库地址',
      'not-a-bundle' || 'not-bundle' => '这个包没有提供 DSH 插件配置',
      'not-found' => '找不到这个插件包',
      'network' => 'DSH 无法连接安装源',
      'timeout' => 'DSH 等待安装源超时',
      'not-removable' => '这个插件由 DSH 提供，无法卸载',
      'bundle-in-use' => '插件仍在使用中，暂停后再尝试卸载',
      _ => failure?['diagnostic'] as String? ?? 'DSH 未能完成操作',
    },
  };
}

class _PluginSheet extends StatelessWidget {
  const _PluginSheet({
    required this.title,
    required this.children,
    this.busy = false,
  });
  final String title;
  final List<Widget> children;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return PopScope(
      canPop: !busy,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (MediaQuery.sizeOf(context).height * .86 - keyboard)
                  .clamp(0, double.infinity),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 9, bottom: 2),
                  width: 34,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.muted.withValues(alpha: .45),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 20, end: 14),
                  child: SizedBox(
                    height: 46,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            uiLabel(context, title),
                            style: c.text(17, FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        LibraryIconButton(
                          LibraryGlyph.close,
                          '关闭',
                          size: 18,
                          extent: 34,
                          color: c.muted,
                          onTap: busy ? null : () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 30),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: children,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PluginField extends StatelessWidget {
  const _PluginField(
    this.label,
    this.hint, {
    this.controller,
    this.onChanged,
    this.readOnly = false,
    this.lines = 1,
  });
  final String label, hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final bool readOnly;
  final int lines;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    final decoration = InputDecoration(
      hintText: uiLabel(context, hint),
      hintStyle: c.text(13, FontWeight.w400, c.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      filled: true,
      fillColor: c.dark ? const Color(0xff1b1b20) : const Color(0xfff6f7f9),
    );
    final style = c.text(14.5, FontWeight.w400);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(
          uiLabel(context, label),
          style: c.text(12.5, FontWeight.w500, c.muted),
        ),
        if (controller case final CredentialController credential)
          CredentialInput(
            controller: credential,
            readOnly: readOnly,
            style: style,
            decoration: decoration,
            onChanged: onChanged,
          )
        else
          TextField(
            controller: controller,
            onChanged: onChanged,
            readOnly: readOnly,
            minLines: lines,
            maxLines: lines,
            autocorrect: false,
            style: style,
            decoration: decoration,
          ),
      ],
    );
  }
}

class _PluginButton extends StatelessWidget {
  const _PluginButton(
    this.label, {
    this.onTap,
    this.primary = false,
    this.danger = false,
  });
  final String label;
  final VoidCallback? onTap;
  final bool primary, danger;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    final dangerColor = c.dark
        ? const Color(0xffff5e6e)
        : const Color(0xffe03e4e);
    return Opacity(
      opacity: onTap == null ? .5 : 1,
      child: LibraryPress(
        onTap: onTap,
        child: Container(
          height: primary ? 46 : 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(primary ? 14 : 12),
            color: danger
                ? dangerColor.withValues(alpha: .09)
                : primary
                ? c.ink
                : c.dark
                ? const Color(0xff1b1b20)
                : const Color(0xfff6f7f9),
          ),
          child: Text(
            uiLabel(context, label),
            style: c.text(
              14.5,
              FontWeight.w500,
              danger
                  ? dangerColor
                  : primary
                  ? _pluginPageColor(context)
                  : c.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _PluginSegments extends StatelessWidget {
  const _PluginSegments({
    required this.labels,
    required this.index,
    required this.onTap,
  });
  final List<String> labels;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.dark ? const Color(0xff1b1b20) : const Color(0xfff6f7f9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          spacing: 3,
          children: [
            for (final (i, label) in labels.indexed)
              Expanded(
                child: Semantics(
                  selected: i == index,
                  button: true,
                  child: LibraryPress(
                    onTap: () => onTap(i),
                    child: Container(
                      height: 33,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9.5),
                        color: i == index
                            ? _pluginPageColor(context)
                            : Colors.transparent,
                      ),
                      child: Text(
                        uiLabel(context, label),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: c.text(
                          13,
                          FontWeight.w500,
                          i == index ? c.ink : c.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PluginInstallSheet extends StatefulWidget {
  const _PluginInstallSheet({
    required this.remote,
    required this.onDevice,
    required this.onChange,
    this.initialSpec = '',
  });
  final DshRemote remote;
  final bool onDevice;
  final String initialSpec;
  final Future<void> Function() onChange;

  @override
  State<_PluginInstallSheet> createState() => _PluginInstallSheetState();
}

class _PluginInstallSheetState extends State<_PluginInstallSheet> {
  static const _registries = [
    null,
    'https://registry.npmjs.org/',
    'https://registry.npmmirror.com/',
  ];
  static const _registryLabels = ['DSH 默认', 'npm 官方源', '国内镜像源'];
  late final _spec = TextEditingController(text: widget.initialSpec);
  late final _hasSpec = ValueNotifier(widget.initialSpec.isNotEmpty);
  final _registry = ValueNotifier(0);
  bool _busy = false;
  bool _picking = false;
  bool _cancelling = false;
  String? _requestId;
  XFile? _local;
  String? _error;
  List<String> _pendingBuilds = const [];

  @override
  void dispose() {
    _spec.dispose();
    _hasSpec.dispose();
    _registry.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    if (_picking || _busy) return;
    setState(() => _picking = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: uiLabel(context, 'DSH 插件包'),
            extensions: ['tgz', 'gz'],
            mimeTypes: ['application/gzip', 'application/x-compressed-tar'],
            uniformTypeIdentifiers: ['org.gnu.gnu-zip-archive'],
          ),
        ],
      );
      if (!mounted || file == null) return;
      final name = file.name.toLowerCase();
      if (!name.endsWith('.tgz') && !name.endsWith('.tar.gz')) {
        setState(() => _error = '请选择 .tgz 或 .tar.gz 插件包');
        return;
      }
      setState(() {
        _local = file;
        _spec.text = file.name;
        _hasSpec.value = true;
        _pendingBuilds = const [];
        _error = null;
      });
    } on Exception {
      if (mounted) setState(() => _error = '无法读取插件包');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _specChanged(String value) {
    _hasSpec.value = value.trim().isNotEmpty;
    if (_local == null && _pendingBuilds.isEmpty && _error == null) return;
    setState(() {
      _local = null;
      _pendingBuilds = const [];
      _error = null;
    });
  }

  Future<void> _install({List<String>? approve}) async {
    final text = _spec.text.trim();
    if (_busy || _picking || text.isEmpty) return;
    FocusScope.of(context).unfocus();
    final selected = _local;
    final useFile = selected != null && selected.name == text;
    if (useFile && !widget.onDevice) {
      setState(() => _error = '请在 DSH 所在设备安装本地包，或填写包名或仓库地址');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _pendingBuilds = const [];
    });
    File? archive;
    try {
      if (useFile) {
        final support = await getApplicationSupportDirectory();
        final root = Directory(
          '${support.path}${Platform.pathSeparator}dsh-plugin-sources',
        );
        await root.create(recursive: true);
        final folder = await root.createTemp('package-');
        archive = File('${folder.path}${Platform.pathSeparator}plugin.tgz');
        await selected.saveTo(archive.path);
      }
      if (!mounted) return;
      final random = math.Random.secure();
      final requestId = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      setState(() => _requestId = requestId);
      final result = await widget.remote.installPluginBundle(
        archive?.path ?? text,
        requestId: requestId,
        registry: _registries[_registry.value],
        approvedBuilds: approve,
      );
      final disposition = result['application'];
      if (archive != null &&
          result['bundle'] == null &&
          result['changed'] != true) {
        await archive
            .delete()
            .then((_) => archive!.parent.delete())
            .catchError((Object _) => archive!.parent);
      }
      if (!mounted) return;
      await widget.onChange();
      if (!mounted) return;
      final message = _pluginChangeMessage(result);
      if (disposition == 'applied' || disposition == 'restart-required') {
        Navigator.of(context).pop();
        designNotice(context, message ?? '插件已安装');
      } else {
        setState(() {
          _error = message;
          _pendingBuilds = (result['pendingBuilds'] as List? ?? const [])
              .whereType<String>()
              .toList(growable: false);
        });
      }
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() => _error = _pluginError(error, '无法安装插件'));
      await widget.onChange();
    } finally {
      if (mounted)
        setState(() {
          _requestId = null;
          _busy = false;
          _cancelling = false;
        });
    }
  }

  Future<void> _cancel() async {
    final requestId = _requestId;
    if (requestId == null || _cancelling) return;
    setState(() => _cancelling = true);
    try {
      final result = await widget.remote.cancelPluginInstall(requestId);
      if (mounted &&
          _requestId == requestId &&
          result['status'] != 'cancelled') {
        setState(() {
          _cancelling = false;
          _error = result['status'] == 'too-late'
              ? 'DSH 正在应用插件，无法取消'
              : 'DSH 没有找到这次安装';
        });
      }
    } on Exception catch (error) {
      if (mounted && _requestId == requestId)
        setState(() {
          _cancelling = false;
          _error = _pluginError(error, '无法取消安装');
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return _PluginSheet(
      title: '安装插件',
      busy: _busy,
      children: [
        _PluginField(
          '包名或仓库地址',
          '输入包名或 Git 仓库链接',
          controller: _spec,
          onChanged: _specChanged,
          readOnly: _busy,
        ),
        _PluginButton('选择本地插件包（.tgz）', onTap: _busy || _picking ? null : _pick),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Text(uiLabel(context, '安装源'), style: c.text(12.5, FontWeight.w500, c.muted)),
            ValueListenableBuilder<int>(
              valueListenable: _registry,
              builder: (_, index, _) => _PluginSegments(
                labels: _registryLabels,
                index: index,
                onTap: (value) {
                  if (!_busy) _registry.value = value;
                },
              ),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: c.dark ? const Color(0x1cf2ae4b) : const Color(0xfffff8ee),
          ),
          child: Text(
            uiLabel(context, '请确认插件来源可信。插件会以 DSH 的权限在其所在设备上运行。'),
            style: c.text(
              12,
              FontWeight.w400,
              c.dark ? const Color(0xffefc27b) : const Color(0xff8c5b1f),
            ),
          ),
        ),
        if (_error case final error?)
          Text(
            uiLabel(context, error),
            style: c.text(
              13,
              FontWeight.w400,
              Theme.of(context).colorScheme.error,
            ),
          ),
        if (_pendingBuilds.isNotEmpty) ...[
          Text(
            uiLabel(context, '以下依赖请求运行安装脚本\n{0}', [_pendingBuilds.join('、')]),
            style: c.text(13, FontWeight.w400),
          ),
          _PluginButton(
            '允许这些脚本并重试',
            onTap: () => _install(approve: _pendingBuilds),
          ),
        ],
        ValueListenableBuilder(
          valueListenable: _hasSpec,
          builder: (_, hasSpec, _) => _PluginButton(
            _busy ? '安装中…' : '安装',
            primary: true,
            onTap: _busy || _picking || !hasSpec ? null : _install,
          ),
        ),
        if (_busy)
          _PluginButton(
            _cancelling ? '正在取消…' : '取消安装',
            onTap: _requestId == null || _cancelling ? null : _cancel,
          ),
      ],
    );
  }
}

class _PluginDetailsSheet extends StatefulWidget {
  const _PluginDetailsSheet({
    required this.bundle,
    required this.remote,
    required this.onChange,
    required this.hasAccount,
  });
  final _PluginBundle bundle;
  final DshRemote remote;
  final Future<void> Function() onChange;
  final bool hasAccount;

  @override
  State<_PluginDetailsSheet> createState() => _PluginDetailsSheetState();
}

class _PluginDetailsSheetState extends State<_PluginDetailsSheet> {
  bool _busy = false;
  bool _confirmRemoval = false;
  String? _nextVersion, _registry, _status;

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final result = await widget.remote.pluginBundleVersions(
        widget.bundle.name,
      );
      if (!mounted) return;
      final versions = (result['versions'] as List? ?? const [])
          .whereType<Map>();
      final usable = versions
          .where(
            (version) =>
                version['bundle'] == true &&
                version['prerelease'] != true &&
                version['deprecated'] == null &&
                version['incompatible'] == null,
          )
          .firstOrNull;
      setState(() {
        _registry = result['registry'] as String?;
        _nextVersion = usable?['version'] as String?;
        _status = switch (result['status']) {
          'listed' => _nextVersion == null ? '没有可用的新版本' : null,
          _ when result['problem'] == 'not-updatable' => '这个插件没有可查询的安装源',
          _ => '无法检查更新',
        };
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _status = _pluginError(error, '无法检查更新'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() => _apply(
    () => widget.remote.removePluginBundle(widget.bundle.name),
    '插件已卸载',
  );

  Future<void> _apply(
    Future<Map<String, Object?>> Function() perform,
    String success,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final result = await perform();
      if (!mounted) return;
      await widget.onChange();
      if (!mounted) return;
      final message = _pluginChangeMessage(result);
      if (result['application'] == 'applied' ||
          result['application'] == 'restart-required') {
        Navigator.pop(context);
        designNotice(context, message ?? success);
      } else {
        setState(() => _status = message);
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _status = _pluginError(error, 'DSH 未能完成操作'));
      if (mounted) await widget.onChange();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bundle = widget.bundle;
    final c = LibraryColors(context);
    final children = <Widget>[
      if (bundle.description.isNotEmpty)
        Text(bundle.description, style: c.text(13.5, FontWeight.w400, c.muted)),
      _detail('包名', bundle.name),
      if (bundle.version case final version?) _detail('版本', 'v$version'),
      if (bundle.failed) _detail('状态', '启动失败'),
      if (bundle.enabled && !bundle.failed && widget.hasAccount)
        _ConnectorAccount(remote: widget.remote, bundleName: bundle.name),
      if (_status case final status?)
        Text(uiLabel(context, status), style: c.text(13, FontWeight.w400, c.muted)),
      if (bundle.updatable && !_confirmRemoval)
        _PluginButton(
          _nextVersion == null ? '检查更新' : '更新至 v$_nextVersion',
          primary: _nextVersion != null,
          onTap: _busy
              ? null
              : switch (_nextVersion) {
                  null => _check,
                  final version => () => _apply(
                    () => widget.remote.updatePluginBundle(
                      bundle.name,
                      version,
                      registry: _registry,
                    ),
                    '插件已更新',
                  ),
                },
        ),
      if (_confirmRemoval)
        Row(
          spacing: 10,
          children: [
            Expanded(
              child: _PluginButton(
                '取消',
                onTap: _busy
                    ? null
                    : () => setState(() => _confirmRemoval = false),
              ),
            ),
            Expanded(
              child: _PluginButton(
                '卸载',
                danger: true,
                onTap: _busy ? null : _remove,
              ),
            ),
          ],
        )
      else if (bundle.removable)
        _PluginButton(
          '卸载插件',
          danger: true,
          onTap: _busy ? null : () => setState(() => _confirmRemoval = true),
        ),
    ];
    if (widget.hasAccount) {
      return _PluginSheet(title: bundle.title, busy: _busy, children: children);
    }
    return _PluginPage(
      bundle.title,
      ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _detail(String label, String text) => Row(
    spacing: 16,
    children: [
      Text(
        uiLabel(context, label),
        style: LibraryColors(
          context,
        ).text(13, FontWeight.w400, LibraryColors(context).muted),
      ),
      Expanded(child: Text(uiLabel(context, text), textAlign: TextAlign.end)),
    ],
  );
}
