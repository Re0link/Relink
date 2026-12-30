import 'app_language.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_update.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'relink_dialog.dart';

class _Colors {
  _Colors(BuildContext context) : dark = context.dark;
  final bool dark;
  Color get ink => Color(dark ? 0xfff1f2f5 : 0xff1c1e24);
  Color get sub => Color(dark ? 0xffb5b9c3 : 0xff4a4e57);
  Color get muted => Color(dark ? 0xffa0a5b1 : 0xff8e939e);
  Color get fill => Color(dark ? 0xff25272c : 0xfff5f6f8);
  Color get primary => Color(dark ? 0xff2d3038 : 0xffeceef2);
  Color get bar => Color(dark ? 0xffa2a7b4 : 0xff5a5e69);
  Color get track => Color(dark ? 0xff2a2c32 : 0xffefeff3);
  Color get outline => Color(dark ? 0x1affffff : 0x17000000);
}

TextStyle _type(
  Color color,
  double size, [
  FontWeight weight = FontWeight.w500,
]) => TextStyle(
  color: color,
  fontSize: size,
  fontWeight: weight,
  height: 1.35,
  letterSpacing: 0,
  fontFeatures: const [FontFeature.tabularFigures()],
);

Future<void> previewRelinkUpdate(BuildContext context) async {
  if (kReleaseMode) return;
  final updates = AppUpdates.instance;
  if (updates.release == null) {
    updates.offer(AppRelease.demo);
  } else if (updates.release!.preview) {
    await updates.command('cancel');
    if (context.mounted) designNotice(context, '已退出更新演示');
    return;
  }
  if (context.mounted) await showAppUpdate(context, updates);
}

Future<void> showAppUpdate(BuildContext context, AppUpdates updates) async {
  if (updates.dialogOpen || updates.release == null) return;
  updates.dialogOpen = true;
  try {
    await showRelinkDialog<void>(
      context: context,
      builder: (_) => _UpdatePanel(updates),
    );
  } finally {
    updates.dialogOpen = false;
  }
}

class UpdateBadge extends StatelessWidget {
  const UpdateBadge(this.updates, this.open, {super.key});
  final AppUpdates updates;
  final VoidCallback open;
  @override
  Widget build(BuildContext context) {
    final c = _Colors(context);
    return ValueListenableBuilder(
      valueListenable: updates.status,
      builder: (_, state, _) {
        if (state.phase == UpdatePhase.idle) return const SizedBox.shrink();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: open,
          child: Semantics(
            button: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: Color(c.dark ? 0xff272a31 : 0xfff1f2f5),
                borderRadius: BorderRadius.circular(28),
              ),
              child: DefaultTextStyle(
                style: _type(c.ink, 12, FontWeight.w600),
                child: switch (state.phase) {
                  UpdatePhase.downloading => ValueListenableBuilder(
                    valueListenable: updates.badge,
                    builder: (_, percent, _) => Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        SizedBox.square(
                          dimension: 13,
                          child: CircularProgressIndicator(
                            value: percent / 100,
                            strokeWidth: 1.7,
                            strokeCap: StrokeCap.round,
                            color: c.bar,
                            backgroundColor: c.bar.withValues(alpha: .22),
                          ),
                        ),
                        Text(uiLabel(context, '下载中 {0}%', [percent])),
                      ],
                    ),
                  ),
                  UpdatePhase.ready => Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Icon(Icons.check_rounded, size: 15, color: c.ink),
                      Text(uiLabel(context, '可安装更新')),
                    ],
                  ),
                  UpdatePhase.interrupted => Text(uiLabel(context, '下载中断')),
                  UpdatePhase.paused => Text(uiLabel(context, '已暂停')),
                  UpdatePhase.checking => Text(uiLabel(context, '正在校验')),
                  _ => Text(uiLabel(context, '有新版本')),
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UpdatePanel extends StatefulWidget {
  const _UpdatePanel(this.updates);
  final AppUpdates updates;
  @override
  State<_UpdatePanel> createState() => _UpdatePanelState();
}

class _UpdatePanelState extends State<_UpdatePanel> {
  AppUpdates get u => widget.updates;
  bool picking = false;
  late bool mirror;
  void close() => Navigator.pop(context);
  void pick() => setState(() {
    mirror = u.status.value.mirror;
    picking = true;
  });
  void back() => setState(() => picking = false);
  @override
  Widget build(BuildContext context) {
    final c = _Colors(context);
    return ValueListenableBuilder(
      valueListenable: u.status,
      builder: (_, state, _) {
        final item = u.release;
        if (item == null) return const SizedBox.shrink();
        final phase = state.phase;
        final fresh = phase == UpdatePhase.available;
        final ready = phase == UpdatePhase.ready;
        final checking = phase == UpdatePhase.checking;
        final running = phase == UpdatePhase.downloading;
        final paused = phase == UpdatePhase.paused;
        final routes = picking && !ready && !checking;
        final meta = '${item.version} · ${_mb(item.size)} MB';
        final title = switch (phase) {
          UpdatePhase.available => '发现新版本',
          UpdatePhase.ready => '更新已就绪',
          UpdatePhase.paused => '已暂停下载',
          UpdatePhase.interrupted => '下载中断',
          UpdatePhase.checking => '正在校验安装包',
          _ => '正在下载更新',
        };
        final heading = _type(
          c.ink,
          17,
          FontWeight.w600,
        ).copyWith(letterSpacing: -.34);
        Widget action(String label, VoidCallback tap, {bool primary = false}) =>
            Expanded(
              child: TextButton(
                onPressed: tap,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 9,
                  ),
                  foregroundColor: primary
                      ? c.ink
                      : Color(c.dark ? 0xffa0a5b1 : 0xff757984),
                  backgroundColor: primary ? c.primary : Colors.transparent,
                  side: primary ? null : BorderSide(color: c.outline),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: _type(
                    c.ink,
                    14,
                    primary ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                child: Text(uiLabel(context, label), textAlign: TextAlign.center),
              ),
            );
        Widget route(bool alt) {
          final selected = alt == mirror;
          return Semantics(
            selected: selected,
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => mirror = alt),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: selected ? c.fill : null,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            uiLabel(context, alt ? 'GitHub' : '官方线路'),
                            style: _type(c.ink, 14, FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            uiLabel(context, alt ? '官方线路较慢时切换' : '从 Relink 官方节点直连下载'),
                            style: _type(c.muted, 12),
                          ),
                        ],
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check_rounded, size: 17, color: c.bar),
                  ],
                ),
              ),
            ),
          );
        }

        final actions = Row(
          spacing: 9,
          children: [
            if (routes)
              action('完成', () {
                u.choose(mirror);
                back();
              }, primary: true)
            else if (fresh) ...[
              action('稍后再说', close),
              action('立即更新', () => u.command('start'), primary: true),
            ] else if (ready) ...[
              action('稍后安装', close),
              action(item.preview ? '完成演示' : '立即安装', () async {
                if (item.preview) {
                  close();
                  await u.command('cancel');
                } else {
                  await u.command('install');
                }
              }, primary: true),
            ] else if (running || checking) ...[
              if (running) action('暂停下载', () => u.command('pause')),
              action('后台下载', close, primary: true),
            ] else ...[
              action('取消下载', () {
                if (item.preview) close();
                u.command('cancel');
              }),
              action(
                paused ? '继续下载' : '重试',
                () => u.command('start'),
                primary: true,
              ),
            ],
          ],
        );
        final header = Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(uiLabel(context, title), style: heading),
            Text(meta, style: _type(c.muted, 12)),
          ],
        );
        final content = <Widget>[
          if (routes) ...[
            Row(
              spacing: 9,
              children: [
                IconButton(
                  onPressed: back,
                  tooltip: uiLabel(context, '返回'),
                  style: IconButton.styleFrom(
                    backgroundColor: c.fill,
                    minimumSize: const Size.square(30),
                    padding: EdgeInsets.zero,
                  ),
                  icon: Icon(
                    Icons.chevron_left_rounded,
                    color: c.sub,
                    size: 18,
                  ),
                ),
                Flexible(
                  child: Text(uiLabel(context, '选择下载线路'), style: heading.copyWith(fontSize: 16)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            route(false),
            if (item.mirror != null) route(true),
          ] else if (ready) ...[
            Text(uiLabel(context, title), style: heading),
            const SizedBox(height: 4),
            Text('Relink $meta', style: _type(c.muted, 12.5)),
            const SizedBox(height: 10),
            Row(
              spacing: 6,
              children: [
                Icon(Icons.verified_user_outlined, color: c.bar, size: 15),
                Expanded(
                  child: Text(
                    uiLabel(context, item.preview ? '演示完成，未下载安装包' : '安装包已通过校验'),
                    style: _type(c.sub, 12.5),
                  ),
                ),
              ],
            ),
          ] else ...[
            header,
            if (fresh)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 15),
                child: _Notes(item.notes),
              )
            else
              _Meter(u, item, state),
            if (!checking && item.mirror != null)
              Semantics(
                button: true,
                child: GestureDetector(
                  onTap: pick,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    decoration: BoxDecoration(
                      color: c.fill,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(uiLabel(context, '下载线路'), style: _type(c.sub, 13))),
                        Text(
                          uiLabel(context, state.mirror ? 'GitHub' : '官方线路'),
                          style: _type(c.muted, 12.5),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: c.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
          if (!routes && state.error != null && ready)
            Text(uiLabel(context, state.error!), style: _type(c.sub, 12)),
          if (!routes &&
              (fresh || ready) &&
              (item.preview || item.repository != null))
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Semantics(
                button: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () async {
                    final url = item.repository;
                    if (url == null) {
                      designNotice(context, '项目发布后即可前往 GitHub');
                      return;
                    }
                    try {
                      if (await launchUrl(
                        Uri.parse(url),
                        mode: LaunchMode.externalApplication,
                      ))
                        return;
                    } catch (_) {}
                    if (context.mounted) designNotice(context, '暂时无法打开 GitHub');
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 35),
                    child: Row(
                      mainAxisAlignment: ready
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.center,
                      spacing: 5,
                      children: [
                        Icon(
                          Icons.star_border_rounded,
                          color: c.muted,
                          size: 14,
                        ),
                        Flexible(
                          child: Text(
                            uiLabel(context, '喜欢 Relink？去 GitHub 点个 Star 支持吧 ↗'),
                            textAlign: TextAlign.center,
                            style: _type(c.muted, 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ];
        return PopScope(
          canPop: !routes,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && routes) back();
          },
          child: RelinkDialogFrame(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      key: ValueKey((phase, routes)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: content,
                      ),
                    ),
                  ),
                  SizedBox(height: !routes && (fresh || ready) ? 9 : 16),
                  actions,
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Notes extends StatelessWidget {
  const _Notes(this.data);
  final String data;
  @override
  Widget build(BuildContext context) {
    final c = _Colors(context);
    final heading = _type(c.muted, 11.5, FontWeight.w600);
    return MarkdownBody(
      data: data,
      imageBuilder: (_, _, alt) => Text(alt ?? ''),
      styleSheet: MarkdownStyleSheet(
        h1: heading,
        h2: heading,
        h3: heading,
        h4: heading,
        p: _type(c.sub, 13.5, FontWeight.w400).copyWith(height: 1.52),
        strong: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
        a: TextStyle(color: c.sub, decoration: TextDecoration.underline),
        listIndent: 11,
        listBulletPadding: EdgeInsets.zero,
        listBullet: _type(c.muted, 12),
        blockSpacing: 5,
        h3Padding: const EdgeInsets.only(top: 3),
      ),
    );
  }
}

String _mb(int bytes) =>
    (bytes / 1048576).toStringAsFixed(bytes % 1048576 == 0 ? 0 : 1);

class _Meter extends StatelessWidget {
  const _Meter(this.updates, this.item, this.state);
  final AppUpdates updates;
  final AppRelease item;
  final UpdateStatus state;
  @override
  Widget build(BuildContext context) {
    final c = _Colors(context);
    final checking = state.phase == UpdatePhase.checking;
    final paused = state.phase == UpdatePhase.paused;
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 16),
      child: RepaintBoundary(
        child: ValueListenableBuilder(
          valueListenable: updates.progress,
          builder: (_, p, _) {
            final left = p.speed > 0
                ? ((item.size - p.bytes) / p.speed).ceil()
                : 0;
            final detail =
                state.error ??
                (paused
                    ? '继续下载将保留当前进度'
                    : checking
                    ? '正在检查文件和应用签名'
                    : p.speed <= 0
                    ? '正在连接…'
                    : '${(p.speed / 1048576).toStringAsFixed(1)} MB/s · 剩余约 $left 秒');
            return Column(
              children: [
                SizedBox.square(
                  dimension: 96,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.square(
                        dimension: 82,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(
                            end: (p.bytes / item.size).clamp(0.0, 1.0),
                          ),
                          duration: Duration(
                            milliseconds: context.reducedMotion ? 0 : 240,
                          ),
                          builder: (_, value, _) => CircularProgressIndicator(
                            value: value,
                            strokeWidth: 5.5,
                            strokeCap: StrokeCap.round,
                            backgroundColor: c.track,
                            color: c.bar,
                          ),
                        ),
                      ),
                      Text.rich(
                        TextSpan(
                          text: '${updates.percent}',
                          style: _type(c.ink, 23, FontWeight.w600),
                          children: [
                            TextSpan(
                              text: '%',
                              style: _type(c.muted, 12, FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '${_mb(p.bytes)} / ${_mb(item.size)} MB',
                  style: _type(c.sub, 13),
                ),
                const SizedBox(height: 3),
                Text(
                  uiLabel(context, detail),
                  textAlign: TextAlign.center,
                  style: _type(c.muted, 12),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
