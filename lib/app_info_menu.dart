import 'app_language.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, kReleaseMode;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException;
import 'package:material_ui/material_ui.dart' hide MenuAnchor;

import 'app_branding.dart';
import 'app_update.dart';
import 'app_update_dialog.dart';
import 'controls.dart';

class AppInfoMenu extends StatelessWidget {
  const AppInfoMenu(this.version, {super.key, this.updates});
  final String version;
  final AppUpdates? updates;

  @override
  Widget build(BuildContext context) {
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final name = android ? '$appDisplayName Android 版' : appDisplayName;
    final source = updates ?? AppUpdates.instance;
    return MenuAnchor(
      actions: const [],
      panel: (
        size: Size(232, android ? 164 : 116),
        child: _InfoPanel(
          name: name,
          version: version,
          updates: android ? source : null,
          showUpdate: () => showAppUpdate(context, source),
          licenses: () => showLicensePage(
            context: context,
            applicationName: appDisplayName,
            applicationVersion: version,
            applicationIcon: const RpIcon('relink_mark', size: 36),
          ),
        ),
      ),
      builder: (_, active, open) => RoundAction(
        'info',
        '应用信息',
        open,
        style: RoundStyle.floating,
        iconSize: 20,
        active: active,
        onLongPress:
            android &&
                !kReleaseMode &&
                const bool.fromEnvironment('RELINK_UPDATE_PREVIEW')
            ? () => previewRelinkUpdate(context)
            : null,
      ),
    );
  }
}

class _InfoPanel extends StatelessWidget {
  const _InfoPanel({
    required this.name,
    required this.version,
    required this.updates,
    required this.showUpdate,
    required this.licenses,
  });
  final String name, version;
  final AppUpdates? updates;
  final VoidCallback showUpdate, licenses;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (updates case final source?) _CheckRow(source, showUpdate),
      _InfoRow(
        icon: 'licenses',
        label: uiLabel(context, '开源许可'),
        onTap: () =>
            Navigator.pop(context, MenuAction('licenses', '开源许可', licenses)),
      ),
      Divider(
        height: 6,
        thickness: 1 / MediaQuery.devicePixelRatioOf(context),
        indent: 14,
        endIndent: 14,
        color: context.outline,
      ),
      _VersionRow(name, version),
    ],
  );
}

enum _Check { idle, checking, current, failed }

class _CheckRow extends StatefulWidget {
  const _CheckRow(this.updates, this.open);
  final AppUpdates updates;
  final VoidCallback open;
  @override
  State<_CheckRow> createState() => _CheckRowState();
}

class _CheckRowState extends State<_CheckRow> {
  _Check state = _Check.idle;

  Future<void> check() async {
    if (state == _Check.checking) return;
    final source = widget.updates;
    if (source.release == null) {
      setState(() => state = _Check.checking);
      final ok = await source.check();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (source.release == null) {
        setState(() => state = ok ? _Check.current : _Check.failed);
        return;
      }
    }
    Navigator.pop(context, MenuAction('download', '检查更新', widget.open));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.updates.status,
    builder: (_, status, _) {
      final label = switch (status.phase) {
        UpdatePhase.available => '查看新版本',
        UpdatePhase.downloading || UpdatePhase.checking => '查看更新进度',
        UpdatePhase.ready => '可安装更新',
        UpdatePhase.paused || UpdatePhase.interrupted => '继续更新',
        UpdatePhase.idle => switch (state) {
          _Check.idle => '检查更新',
          _Check.checking => '正在检查更新',
          _Check.current => '已是最新版本',
          _Check.failed => '检查失败，点按重试',
        },
      };
      return Semantics(
        liveRegion: true,
        child: _InfoRow(
          icon: state == _Check.current && status.phase == UpdatePhase.idle
              ? 'check'
              : 'download',
          label: uiLabel(context, label),
          onTap: state == _Check.checking ? null : check,
          trailing: state == _Check.checking
              ? SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: context.secondaryText,
                  ),
                )
              : null,
        ),
      );
    },
  );
}

class _VersionRow extends StatefulWidget {
  const _VersionRow(this.name, this.version);
  final String name, version;
  @override
  State<_VersionRow> createState() => _VersionRowState();
}

class _VersionRowState extends State<_VersionRow> {
  bool copied = false;
  Future<void> copy() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: '${widget.name} ${widget.version}'),
      );
      if (mounted) setState(() => copied = true);
    } on PlatformException {
      if (mounted) setState(() => copied = false);
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    hint: uiLabel(context, copied ? '版本信息已复制' : '复制版本信息'),
    child: _InfoRow(
      icon: 'relink_mark',
      label: widget.name,
      detail: widget.version,
      onTap: copy,
      trailing: RpIcon(
        copied ? 'check' : 'copy',
        size: 15,
        color: context.subtle,
      ),
    ),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.trailing,
  });
  final String icon, label;
  final String? detail;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: Container(
      constraints: BoxConstraints(minHeight: detail == null ? 48 : 62),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        spacing: 14,
        children: [
          SizedBox.square(
            dimension: 24,
            child: Center(child: RpIcon(icon, size: detail == null ? 21 : 24)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 3,
              children: [
                Text(
                  uiLabel(context, label),
                  style: TextStyle(
                    color: context.foreground,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                    height: 1.35,
                  ),
                ),
                if (detail case final value?)
                  Text(
                    value,
                    style: TextStyle(
                      color: context.subtle,
                      fontSize: 13,
                      height: 1.3,
                      letterSpacing: 0,
                    ),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}
