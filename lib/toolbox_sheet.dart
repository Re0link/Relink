import 'app_language.dart';
import 'dart:async';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'companion_icons.dart';
import 'chat_failure_ui.dart' show showToolsDisabled;
import 'controls.dart';
import 'dsh_process_activity.dart' show processToolActivity;
import 'relink_dialog.dart' show confirmRelink;
import 'design_widgets.dart' show ChatSheetHeader, designNotice;
import 'library_chrome.dart';
import 'library_icons.dart';

const _rowHeight = 53.0;
const _headerHeight = 70.0;
const _moreHeight = 46.0;

List<String> _quickTools(bool work) =>
    work ? const ['web', 'coding'] : const ['web', 'forms', 'memory', 'coding'];

Future<void> showToolboxSheet(
  BuildContext context,
  Widget Function(ScrollController) body, {
  required bool work,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  enableDrag: false,
  backgroundColor: Colors.transparent,
  elevation: 0,
  barrierColor: const Color(0x73000000),
  sheetAnimationStyle: context.reducedMotion
      ? AnimationStyle.noAnimation
      : null,
  builder: (context) => _Draggable(body, work),
);

class _Draggable extends StatefulWidget {
  const _Draggable(this.body, this.work);
  final Widget Function(ScrollController) body;
  final bool work;

  @override
  State<_Draggable> createState() => _DraggableState();
}

class _DraggableState extends State<_Draggable> {
  final controller = DraggableScrollableController();
  final expanded = ValueNotifier(false);
  late double compact, full;

  @override
  void initState() {
    super.initState();
    // Drag ticks only affect the label when crossing the compact stop.
    controller.addListener(
      () => expanded.value = controller.size > compact + .01,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    expanded.dispose();
    super.dispose();
  }

  void toggle() {
    final target = expanded.value ? compact : full;
    if (context.reducedMotion) {
      controller.jumpTo(target);
    } else {
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final height = constraints.maxHeight;
      final inset = MediaQuery.paddingOf(context).bottom;
      final count = _quickTools(widget.work).length;
      final base = _headerHeight + count * _rowHeight + _moreHeight;
      compact = ((base + inset) / height).clamp(.15, .66);
      final wide = _twoColumns(context, constraints.maxWidth);
      final extra = 19 - count;
      final rows = wide ? (extra + 1) ~/ 2 : extra;
      full = ((base + inset + rows * _rowHeight) / height).clamp(
        compact + .05,
        .92,
      );
      return DraggableScrollableSheet(
        controller: controller,
        expand: false,
        initialChildSize: compact,
        minChildSize: .10,
        maxChildSize: full,
        snap: true,
        snapSizes: [compact],
        snapAnimationDuration: Duration(
          milliseconds: context.reducedMotion ? 1 : 230,
        ),
        builder: (context, scroll) => Material(
          key: const ValueKey('toolbox-sheet-surface'),
          color: context.drawer,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          clipBehavior: Clip.antiAlias,
          child: widget.body(scroll),
        ),
      );
    },
  );
}

bool _twoColumns(BuildContext context, double width) =>
    width >= 2 * (106 + MediaQuery.textScalerOf(context).scale(14) * 5);

class _MoreTools extends StatelessWidget {
  const _MoreTools();

  @override
  Widget build(BuildContext context) {
    final sheet = context.findAncestorStateOfType<_DraggableState>()!;
    final c = LibraryColors(context);
    return ValueListenableBuilder(
      valueListenable: sheet.expanded,
      builder: (_, expanded, _) => LibraryPress(
        onTap: () {
          final position = Scrollable.of(context).position;
          if (expanded && position.pixels > 0) position.jumpTo(0);
          sheet.toggle();
        },
        child: SizedBox(
          height: _moreHeight,
          width: double.infinity,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                uiLabel(context, expanded ? '收起' : '更多工具'),
                style: c.text(14, FontWeight.w500, c.muted),
              ),
              const SizedBox(width: 4),
              RotatedBox(
                quarterTurns: expanded ? 3 : 1,
                child: LibraryIcon(LibraryGlyph.chev, color: c.muted, size: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _ToggleBuilder = Widget Function(bool enabled, VoidCallback? toggle);
typedef _Save = Future<void> Function(String key, bool enabled);

class ToolboxSheet extends StatefulWidget {
  const ToolboxSheet({
    super.key,
    required this.scroll,
    required this.load,
    required this.catalog,
    required this.save,
    required this.connectors,
    required this.toolsDisabled,
    this.phone,
    this.work = false,
  });
  final ScrollController scroll;
  final Future<Map<String, Object?>> Function() load;
  final _CatalogLoader catalog;
  final bool work;
  final _Save save;
  final Widget Function(Widget Function(String, bool)) connectors;
  final Stream<String> toolsDisabled;
  final Widget Function(
    Widget Function(bool, Future<bool> Function()?),
    ValueChanged<Widget>,
  )?
  phone;

  @override
  State<ToolboxSheet> createState() => _ToolboxSheetState();
}

class _ToolboxSheetState extends State<ToolboxSheet> {
  late Future<Map<String, Object?>> settings = widget.load();
  (String, Widget)? detail;
  double offset = 0;
  late final StreamSubscription<String> _disabled;

  @override
  void initState() {
    super.initState();
    _disabled = widget.toolsDisabled.listen((model) {
      if (!mounted) return;
      setState(() {
        detail = null;
        settings = widget.load();
      });
      if (ModalRoute.isCurrentOf(context) == true) {
        unawaited(showToolsDisabled(context, model));
      }
    });
  }

  @override
  void dispose() {
    unawaited(_disabled.cancel());
    super.dispose();
  }

  void open(String title, Widget page) {
    offset = widget.scroll.offset;
    if (offset > 0) widget.scroll.jumpTo(0);
    setState(() => detail = (title, page));
  }

  void back() {
    setState(() => detail = null);
    widget.scroll.jumpTo(offset);
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: detail == null,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && detail != null) back();
    },
    child: _Frame(
      scroll: widget.scroll,
      title: detail?.$1 ?? '工具箱',
      trailing: detail == null
          ? TextButton(
              style: TextButton.styleFrom(foregroundColor: accent),
              onPressed: () {
                final sheet = context
                    .findAncestorStateOfType<_DraggableState>()!;
                if (!sheet.expanded.value) sheet.toggle();
                open('工具清单', _Inventory(widget.catalog));
              },
              child: Text(uiLabel(context, '清单')),
            )
          : null,
      onBack: detail == null ? null : back,
      inventory: detail?.$2 is _Inventory ? detail!.$2 : null,
      body: Column(
        children: [
          Offstage(
            offstage: detail != null,
            child: FutureBuilder(
              key: ObjectKey(settings),
              future: settings,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () => setState(() => settings = widget.load()),
                    child: Text(uiLabel(context, '读取失败，点按重试')),
                  );
                }
                final values = snapshot.data;
                final quick = _quickTools(widget.work);
                if (values == null) return _ToolSkeleton(rows: quick.length);
                final groups = (values['toolGroups'] as Map?)
                    ?.cast<String, String>();
                if (groups == null) return const _Status('当前连接未提供工具分组');
                final extra = [
                  for (final name in groups.keys)
                    if (!quick.contains(name) && values[name] is bool) name,
                  if (widget.phone != null) 'phone',
                ];
                Widget setting(String name, {bool dense = false}) {
                  final tool = _Tool(
                    name,
                    name == 'phone' ? '手机操控' : groups[name]!,
                  );
                  if (name == "phone") {
                    return widget.phone!((allowed, toggle) {
                      if (values['toolOverride'] != true) {
                        return _Row(
                          tool,
                          enabled: allowed,
                          onTap: toggle,
                          dense: dense,
                        );
                      }
                      return ToolGroupSetting(
                        key: const ValueKey('phone'),
                        name: 'phone',
                        label: uiLabel(context, tool.label),
                        initial: values['phone'] == true,
                        save: widget.save,
                        builder: (enabled, change) => _Row(
                          tool,
                          enabled: allowed && enabled,
                          onTap: allowed || toggle == null
                              ? (allowed ? change : null)
                              : () async {
                                  if (await toggle() && mounted && !enabled)
                                    change?.call();
                                },
                          dense: dense,
                        ),
                      );
                    }, (page) => open('手机操控', page));
                  }
                  final pluginOff = name == 'memory'
                      ? values['memoryAvailable'] == false ||
                            values['memoryEnabled'] == false
                      : values['${tool.name}Enabled'] == false;
                  return ToolGroupSetting(
                    key: ValueKey(name),
                    name: tool.name,
                    label: uiLabel(context, tool.label),
                    initial: values[tool.name] == true,
                    save: widget.save,
                    unavailable: !pluginOff
                        ? null
                        : name == "stickers"
                        ? '请先在插件中开启表情包'
                        : name == "memory"
                        ? values['memoryAvailable'] == false
                              ? '记忆服务暂时不可用'
                              : '请先在插件中开启角色记忆'
                        : '请先在插件中开启${tool.label}',
                    builder: (enabled, toggle) => _Row(
                      tool,
                      enabled: enabled,
                      onTap: toggle,
                      dense: dense,
                    ),
                  );
                }

                return Column(
                  children: [
                    for (final tool in quick)
                      if (groups.containsKey(tool)) setting(tool),
                    const _MoreTools(),
                    SizedBox(height: MediaQuery.paddingOf(context).bottom),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final dense = _twoColumns(
                          context,
                          constraints.maxWidth,
                        );
                        final inset = dense ? 12.0 : 0.0;
                        return Padding(
                          padding: EdgeInsets.symmetric(horizontal: inset),
                          child: Wrap(
                            children: [
                              for (final name in extra)
                                SizedBox(
                                  key: ValueKey(name),
                                  width:
                                      (constraints.maxWidth - inset * 2) /
                                      (dense && !name.startsWith('tool:')
                                          ? 2
                                          : 1),
                                  child: setting(name, dense: dense),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                    widget.connectors(
                      (name, available) => ToolGroupSetting(
                        key: ValueKey(name),
                        name: 'mcp:$name',
                        label: name,
                        initial: values['mcp:$name'] == true,
                        save: widget.save,
                        unavailable: available ? null : '请先在连接器中启用 $name',
                        builder: (enabled, toggle) => RelinkToggle(
                          '开关 $name',
                          value: enabled,
                          onTap: toggle,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (detail case (_, final page) when page is! _Inventory) page,
        ],
      ),
    ),
  );
}

typedef _CatalogLoader = Future<List<Map<String, Object?>>> Function();

class _Inventory extends StatefulWidget {
  const _Inventory(this.load);
  final _CatalogLoader load;
  @override
  State<_Inventory> createState() => _InventoryState();
}

class _InventoryState extends State<_Inventory> {
  late Future<List<Map<String, Object?>>> results = load();
  Future<List<Map<String, Object?>>> load() async {
    final rows = [...await widget.load()];
    rows.sort((a, b) {
      final group = (a['label'] as String).compareTo(b['label'] as String);
      return group != 0
          ? group
          : (a['id'] as String).compareTo(b['id'] as String);
    });
    return rows;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: results,
    builder: (context, snapshot) {
      if (snapshot.hasError)
        return SliverToBoxAdapter(
          child: TextButton(
            onPressed: () => setState(() => results = load()),
            child: Text(uiLabel(context, '读取失败，点按重试')),
          ),
        );
      final rows = snapshot.data;
      if (rows == null) {
        return const SliverToBoxAdapter(child: _ToolSkeleton(inventory: true));
      }
      if (rows.isEmpty) {
        return const SliverToBoxAdapter(child: _Status('暂无已注册工具'));
      }
      final c = LibraryColors(context);
      return SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (_, index) {
          final row = rows[index];
          final label = row['label'] as String;
          final id = row['id'] as String;
          final title = processToolActivity(id).label;
          final plugin = (row['plugin'] as Map?)?['label'];
          final fallback = plugin is String && plugin.isNotEmpty
              ? plugin
              : '扩展工具';
          return Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            margin: const EdgeInsets.symmetric(horizontal: 24),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.line, width: .6)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label == id
                            ? fallback
                            : title == label || title == id
                            ? label
                            : '$label · $title',
                        style: c.text(14, FontWeight.w500),
                      ),
                      const SizedBox(height: 4),
                      Text(id, style: c.text(12, FontWeight.w400, c.soft)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  uiLabel(context, row['state'] as String),
                  style: c.text(
                    13,
                    FontWeight.w500,
                    row['enabled'] == true ? accent : c.muted,
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}

class ToolboxStatus extends StatelessWidget {
  const ToolboxStatus(this.scroll, this.label, {super.key});
  final ScrollController scroll;
  final String label;
  @override
  Widget build(BuildContext context) =>
      _Frame(scroll: scroll, title: '工具箱', body: _Status(label));
}

class _ToolSkeleton extends StatelessWidget {
  const _ToolSkeleton({this.inventory = false, this.rows = 2});
  final bool inventory;
  final int rows;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < rows; index++)
          SizedBox(
            height: inventory ? 66 : _rowHeight,
            child: LibrarySkeleton(
              iconSize: inventory ? 0 : 22,
              gap: 16,
              titleWidth: index.isEven ? 84 : 108,
              descriptionWidth: inventory ? (index.isEven ? 138 : 162) : 0,
              toggle: !inventory,
            ),
          ),
      ],
    ),
  );
}

class _Status extends StatelessWidget {
  const _Status(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: Center(
      child: Text(uiLabel(context, label), style: TextStyle(color: context.secondaryText)),
    ),
  );
}

class _Frame extends StatelessWidget {
  const _Frame({
    required this.scroll,
    required this.title,
    required this.body,
    this.trailing,
    this.inventory,
    this.onBack,
  });
  final ScrollController scroll;
  final String title;
  final Widget body;
  final Widget? trailing, inventory;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: scroll,
    physics: const AlwaysScrollableScrollPhysics(
      parent: ClampingScrollPhysics(),
    ),
    slivers: [
      PinnedHeaderSliver(
        child: ColoredBox(
          color: context.drawer,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 12, bottom: 6),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: context.foreground.withValues(alpha: .2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ChatSheetHeader(title, onBack: onBack, trailing: trailing),
            ],
          ),
        ),
      ),
      if (inventory != null) inventory!,
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(
              context,
            ).bottom.clamp(18, double.infinity),
          ),
          child: body,
        ),
      ),
    ],
  );
}

class ToolGroupSetting extends StatefulWidget {
  const ToolGroupSetting({
    super.key,
    required this.name,
    required this.label,
    required this.initial,
    required this.save,
    this.unavailable,
    required this.builder,
  });
  final String name, label;
  final bool initial;
  final String? unavailable;
  final _ToggleBuilder builder;
  final _Save save;
  @override
  State<ToolGroupSetting> createState() => _SettingState();
}

class _SettingState extends State<ToolGroupSetting> {
  late bool enabled = widget.initial;
  bool saving = false;

  Future<void> toggle() async {
    if (saving) return;
    if (widget.unavailable case final message?) {
      designNotice(context, message);
      return;
    }
    saving = true;
    try {
      const requirement = '此功能需要模型支持工具调用。如果模型不支持，发送消息时可能会报错。';
      final warning = switch (widget.name) {
        'memory' => '开启后，当前角色可以主动查阅和修改记忆。$requirement',
        'forms' => '开启后，当前角色可以发送表单、快捷回复、密钥卡和媒体选择卡，也能通过已配置的账号查询模型。$requirement',
        'stickers' => '只搜索当前角色的表情包库，需模型支持工具调用。',
        _ => null,
      };
      if (!enabled && warning != null) {
        final accepted = await confirmRelink(
          context,
          title: '开启${widget.label}？',
          detail: warning,
          action: '开启',
        );
        if (!mounted || !accepted) return;
      }
      setState(() => enabled = !enabled);
      try {
        await widget.save(widget.name, enabled);
      } on Exception {
        if (!mounted) return;
        setState(() => enabled = !enabled);
        designNotice(context, '无法更新${widget.label}');
      }
    } finally {
      saving = false;
    }
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(enabled && widget.unavailable == null, toggle);
}

class _Row extends StatelessWidget {
  const _Row(
    this.tool, {
    required this.onTap,
    required this.enabled,
    required this.dense,
  });
  final _Tool tool;
  final bool enabled, dense;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    final size = dense ? 18.0 : 22.0;
    return Container(
      constraints: const BoxConstraints(minHeight: _rowHeight),
      margin: EdgeInsets.symmetric(horizontal: dense ? 12 : 24),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.line, width: .6)),
      ),
      child: Row(
        children: [
          SvgPicture.string(
            tool.svg,
            excludeFromSemantics: true,
            width: size,
            height: size,
            colorFilter: ColorFilter.mode(c.ink, BlendMode.srcIn),
          ),
          SizedBox(width: dense ? 7 : 16),
          Expanded(
            child: ExcludeSemantics(
              child: Text(
                uiLabel(context, tool.label),
                style: c.text(dense ? 14 : 16, FontWeight.w500),
              ),
            ),
          ),
          RelinkToggle(tool.label, value: enabled, onTap: onTap),
        ],
      ),
    );
  }
}

class _Tool {
  const _Tool(this.name, this.label);
  final String name, label;
  static const _icons = {
    'web':
        '<circle cx="12" cy="12" r="9.5"/><ellipse cx="12" cy="12" rx="4" ry="9.5"/><path d="M3 12h18"/>',
    'coding': '<path d="m6.5 7-5 5 5 5m11-10 5 5-5 5M14 4l-4 16"/>',
    'planning':
        '<rect x="3" y="4" width="18" height="17" rx="4"/><path d="M8 2v4m8-4v4M3 9h18m-13 6 2.5 2.5L16 12"/>',
    'agents':
        '<circle cx="9" cy="7.5" r="3.7"/><path d="M2 20v-1.4a7.1 5.4 0 0 1 14.2 0V20ZM15 4a3.7 3.7 0 0 1 0 7.1m3 3c2.7.9 4 2.6 4 5v.9h-3"/>',
    'image':
        '<rect x="2" y="3.5" width="20" height="17" rx="4"/><circle cx="8" cy="9" r="1.3"/><path d="m3 17 4-4 3.5 3 5-5a2 2 0 0 1 3 0l3.5 4"/>',
    'video':
        '<rect x="2" y="5" width="14" height="14" rx="3.5"/><path d="m16 10 5-3q1-.5 1 .8v8.4q0 1.3-1 .8l-5-3Z"/>',
    'speech': '<path d="M2.5 10v4M7 6v12m5-15v18m5-14v10m4.5-7v4"/>',
    'stickers':
        '<circle cx="12" cy="12" r="9.5"/><path d="M8.5 9v1m7-1v1M8 14.5q4 5 8 0"/>',
    'cards':
        '<rect x="2" y="4" width="20" height="16" rx="4"/><path d="M9 9c-2.5-2.1-5.6 1.9 0 5.6C14.6 10.9 11.5 6.9 9 9Zm5 1h4m-4 4h2"/>',
    'space':
        '<path d="M3 11q0-2 2-3.6l4-3.3q3-2.5 6 0l4 3.3q2 1.6 2 3.6v6q0 4-4 4H7q-4 0-4-4Z"/><path d="M9 16h6"/>',
    'phone':
        '<rect x="5.5" y="1.8" width="13" height="20.4" rx="3.6"/><path d="M11 18.7h2"/>',
    'portrait':
        '<circle cx="12" cy="12" r="10"/><circle cx="12" cy="9" r="3"/><path d="M5.5 19a7 6 0 0 1 13 0"/>',
    'plugins':
        '<path d="M8 3h3a3 3 0 1 1 6 0h4v7a3 3 0 1 0 0 6v5h-7a3 3 0 1 0-6 0H3v-6a3 3 0 1 1 0-6V3Z"/>',
    'connector':
        '<path d="M9 15l6-6M12 6l2-2a4.2 4.2 0 0 1 6 6l-2 2M12 18l-2 2a4.2 4.2 0 0 1-6-6l2-2"/>',
    'creator':
        '<path d="M3 7h6m5 0h7M3 17h10m5 0h3"/><circle cx="11.5" cy="7" r="2.5"/><circle cx="15.5" cy="17" r="2.5"/>',
    'skills': '<path d="M12 6Q7 3 2 5v14q5-2 10 1 5-3 10-1V5q-5-2-10 1v14"/>',
    'inspect':
        '<circle cx="10" cy="10" r="7"/><path d="M15 15l6 6M7 10h6m-3-3v6"/>',
    'forms':
        '<rect x="4" y="3" width="16" height="18" rx="3"/><path d="M8 8h8m-8 4h8m-8 4h5"/>',
  };
  String get path =>
      _icons[name] ??
      '<path d="M12 2 3 7v10l9 5 9-5V7ZM3 7l9 5 9-5M12 12v10"/>';
  String get svg => name == 'memory'
      ? companionIcons['memoryBook']!
      : '<svg viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round">$path</svg>';
}
