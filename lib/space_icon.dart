import 'app_language.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'companion_chrome.dart';
import 'space_icons.dart';

class SpaceIcon extends StatelessWidget {
  const SpaceIcon(
    this.icon, {
    super.key,
    required this.size,
    required this.color,
  });
  final String icon;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget fallback() => companionIcon('spaces', size, color);
    if (icon == 'home') return fallback();
    if (icon.startsWith('<svg')) {
      return SvgPicture.string(
        icon,
        width: size,
        height: size,
        errorBuilder: (_, _, _) => fallback(),
      );
    }
    return Text(
      icon,
      maxLines: 1,
      textScaler: TextScaler.noScaling,
      style: TextStyle(fontSize: size, height: 1, color: color),
    );
  }
}

Future<String?> pickSpaceIcon(
  BuildContext context,
  String current,
  String? original,
) {
  final initial = spaceIconPages.values.toList().indexWhere(
    (icons) => icons.contains(current),
  );
  return companionSheet<String>(
    context,
    null,
    DefaultTabController(
      length: spaceIconPages.length,
      initialIndex: initial < 0 ? 0 : initial,
      child: _IconPicker(current, original),
    ),
  );
}

class _IconPicker extends StatelessWidget {
  const _IconPicker(this.current, this.original);
  final String current;
  final String? original;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final controller = DefaultTabController.of(context);
    Widget arrow(int delta) => CompanionPress(
      label: uiLabel(context, delta == 1 ? '下一页' : '上一页'),
      tap: () =>
          controller.animateTo((controller.index + delta) % controller.length),
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: RotatedBox(
            quarterTurns: delta == 1 ? 0 : 2,
            child: companionIcon('chevR', 16, c.muted),
          ),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  uiLabel(context, '更改图标'),
                  style: TextStyle(
                    color: c.fg,
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (original case final icon?)
                CompanionPress(
                  label: uiLabel(context, '使用原图标'),
                  tap: () => Navigator.pop(context, icon),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      spacing: 6,
                      children: [
                        SpaceIcon(icon, size: 24, color: c.fg),
                        Text(
                          uiLabel(context, '原图标'),
                          style: TextStyle(color: c.muted, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(width: 10),
              CompanionPress(
                label: uiLabel(context, '关闭'),
                tap: () => Navigator.pop(context),
                child: SizedBox.square(
                  dimension: 44,
                  child: Center(
                    child: CircleAvatar(
                      backgroundColor: c.surface,
                      radius: 15,
                      child: companionIcon('close', 14, c.fg),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: TabBar(
                dividerHeight: 0,
                splashFactory: NoSplash.splashFactory,
                overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                indicatorSize: TabBarIndicatorSize.tab,
                indicator: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: c.pill,
                ),
                labelColor: c.fg,
                unselectedLabelColor: c.muted,
                labelStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                labelPadding: EdgeInsets.zero,
                tabs: [
                  for (final category in spaceIconPages.keys)
                    Tab(height: 38, child: FittedBox(child: Text(category))),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, box) => SizedBox(
              height: (box.maxWidth / 6).clamp(44.0, 58.0) * 5,
              child: TabBarView(
                children: [
                  for (final page in spaceIconPages.entries)
                    _IconGrid(
                      key: ValueKey(page.key),
                      icons: page.value,
                      current: current,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              arrow(-1),
              TabPageSelector(
                indicatorSize: 7,
                color: c.line,
                selectedColor: c.fg,
                borderStyle: BorderStyle.none,
              ),
              arrow(1),
            ],
          ),
        ],
      ),
    );
  }
}

class _IconGrid extends StatelessWidget {
  const _IconGrid({super.key, required this.icons, required this.current});
  final List<String> icons;
  final String current;
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    return Column(
      children: [
        for (int start = 0; start < icons.length; start += 6)
          Expanded(
            child: Row(
              children: [
                for (final icon in icons.skip(start).take(6))
                  Expanded(
                    child: Semantics(
                      selected: icon == current,
                      child: CompanionPress(
                        label: uiLabel(context, icon == 'home' ? '空间默认图标' : icon),
                        tap: () => Navigator.pop(context, icon),
                        child: Center(
                          child: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: icon == current
                                ? BoxDecoration(
                                    color: c.surface,
                                    border: Border.all(color: c.fg, width: 1.5),
                                    borderRadius: BorderRadius.circular(14),
                                  )
                                : null,
                            child: SpaceIcon(icon, size: 27, color: c.fg),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
