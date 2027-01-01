part of 'plugins.dart';

String? _pluginConflict(Object? error) {
  if (error is! Map || error['code'] != 'incompatible-version') return null;
  final issues = error['incompatible'];
  if (issues is! List) return '';
  return issues
      .whereType<Map>()
      .map((issue) {
        final requirements = issue['requirements'];
        return [
          if (issue['name'] case final String name)
            issue['version'] == null ? name : '$name@${issue['version']}',
          if (issue['runtimeVersion'] case final String version) 'DSH $version',
          if (requirements is Map)
            for (final entry in requirements.entries)
              '${entry.key} ${entry.value}',
        ].join('\n');
      })
      .join('\n\n');
}

class _PluginManagement {
  _PluginManagement(this.bundle, this.remote, this.refresh);
  final _PluginBundle bundle;
  final DshRemote remote;
  final Future<void> Function() refresh;
  String? nextVersion, _registry;
  Future<String?>? _initial;
  bool _checking = false;

  Future<String?> check({bool retry = false}) {
    // Reuse the first lookup if the detail WebView falls back to Flutter.
    if (retry && !_checking && nextVersion == null) _initial = null;
    if (_initial != null) return _initial!;
    _checking = true;
    return _initial = _lookup().whenComplete(() => _checking = false);
  }

  Future<String?> _lookup() async {
    if (!bundle.updatable) return '这个插件没有可查询的安装源';
    try {
      final result = await remote.pluginBundleVersions(bundle.name);
      if (result['status'] != 'listed') {
        return result['problem'] == 'not-updatable'
            ? '这个插件没有可查询的安装源'
            : '无法检查更新';
      }
      // DSH returns only newer releases, newest first, checked against this host.
      for (final item
          in (result['versions'] as List? ?? const []).whereType<Map>()) {
        if (item['bundle'] != true ||
            item['prerelease'] == true ||
            item['deprecated'] != null ||
            item['incompatible'] != null)
          continue;
        final version = item['version'];
        if (version is! String || version.isEmpty || version == bundle.version)
          continue;
        _registry = result['registry'] as String?;
        nextVersion = version;
        return null;
      }
      return bundle.conflict == null ? '没有可用的新版本' : '暂无兼容的新版本';
    } on Exception catch (error) {
      return _pluginError(error, '无法检查更新');
    }
  }

  Future<String?> apply(BuildContext context, {required bool remove}) async {
    final version = nextVersion;
    if (remove ? !bundle.removable : !bundle.updatable || version == null) {
      return '操作失败，请重试';
    }
    Map<String, Object?> result;
    try {
      result = remove
          ? await remote.removePluginBundle(bundle.name)
          : await remote.updatePluginBundle(
              bundle.name,
              version!,
              registry: _registry,
            );
    } on Exception catch (error) {
      await refresh();
      return _pluginError(error, 'DSH 未能完成操作');
    }
    await refresh();
    final message = _pluginChangeMessage(result);
    if (result['application'] == 'applied' ||
        result['application'] == 'restart-required') {
      if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
        designNotice(context, message ?? (remove ? '插件已卸载' : '插件已更新'));
      }
      return null;
    }
    return message;
  }
}

class _ConflictBadge extends StatelessWidget {
  const _ConflictBadge({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return LibraryPress(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.danger.withValues(alpha: .11),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              uiLabel(context, '异常'),
              style: c.text(12, FontWeight.w600, c.danger),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConflictNotice extends StatefulWidget {
  const _ConflictNotice(this.detail);
  final String detail;
  @override
  State<_ConflictNotice> createState() => _ConflictNoticeState();
}

class _ConflictNoticeState extends State<_ConflictNotice> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: .06),
        border: Border.all(color: c.danger.withValues(alpha: .3)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LibraryPress(
            onTap: () => setState(() => expanded = !expanded),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                spacing: 8,
                children: [
                  Icon(Icons.error_outline_rounded, color: c.danger, size: 18),
                  Expanded(
                    child: Text(
                      uiLabel(context, '插件与当前 DSH 版本不兼容'),
                      style: c.text(14, FontWeight.w500),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      uiLabel(context, expanded ? '收起详情' : '查看详情'),
                      style: c.text(12, FontWeight.w400, c.soft),
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: c.soft,
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Text(
                [
                  if (widget.detail.isNotEmpty) widget.detail,
                  uiLabel(context, '已停止加载此插件。请更新或重新安装兼容版本。'),
                ].join('\n\n'),
                style: c.text(13, FontWeight.w400, c.soft),
              ),
            ),
        ],
      ),
    );
  }
}
