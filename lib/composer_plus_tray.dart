import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'chat_model_picker.dart' show ChatModelAnchor;
import 'composer_plus_icons.dart';
import 'chat_mist.dart';
import 'companion_chrome.dart';
import 'controls.dart';
import 'design_widgets.dart' show designNotice;
import 'library_chrome.dart';
import 'rich_message.dart';
import 'rich_message_html.dart';

class ComposerPlusActions {
  const ComposerPlusActions({
    required this.open,
    this.onPick,
    this.onToolbox,
    this.onCommands,
    this.onCall,
    this.loadCards,
    this.sendCard,
  });

  final ValueNotifier<bool> open;
  final void Function(String source, bool restoreFocus)? onPick;
  final ValueChanged<bool>? onToolbox;
  final VoidCallback? onCall;
  final void Function(ChatModelAnchor anchor, bool restoreFocus)? onCommands;
  final Future<List<RichTemplate>> Function()? loadCards;
  final bool Function(RichTemplate, String, String, String?)? sendCard;
}

class ComposerPlusButton extends StatelessWidget {
  const ComposerPlusButton(this.actions, this.toggle, {super.key});

  final ComposerPlusActions actions;
  final VoidCallback toggle;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: actions.open,
    builder: (_, open, _) => RoundAction(
      'plus',
      open ? '关闭附件菜单' : '添加附件',
      toggle,
      style: RoundStyle.composer,
      hitSize: mistActionSize,
      tint: CompanionColors(context).fg,
      activeFill: CompanionColors(context).pressed,
      glyphBuilder: (_, color) => AnimatedContainer(
        duration: context.reducedMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.transparent,
        ),
        alignment: Alignment.center,
        child: AnimatedRotation(
          turns: open ? .125 : 0,
          duration: context.reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: const Cubic(.22, 1.2, .36, 1),
          child: companionIcon('plus', mistIconSize, color),
        ),
      ),
    ),
  );
}

class ComposerPlusTray extends StatefulWidget {
  const ComposerPlusTray({
    super.key,
    required this.actions,
    required this.pick,
    required this.toolbox,
    required this.anchor,
    this.commands,
  });

  final ComposerPlusActions actions;
  final ValueChanged<String>? pick;
  final VoidCallback? toolbox;
  final Widget anchor;
  final VoidCallback? commands;

  @override
  State<ComposerPlusTray> createState() => _ComposerPlusTrayState();
}

class _ComposerPlusTrayState extends State<ComposerPlusTray>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this);
  final _trayFocus = FocusScopeNode();
  late final _reveal = CurvedAnimation(
    parent: _motion,
    curve: const Cubic(.22, 1, .36, 1),
  );
  bool _mountedContent = false;

  @override
  void initState() {
    super.initState();
    widget.actions.open.addListener(_changed);
    _motion.addStatusListener(_motionStatus);
    _mountedContent = widget.actions.open.value;
    if (_mountedContent) {
      _motion.value = 1;
    }
  }

  void _motionStatus(AnimationStatus status) {
    if (status.isDismissed && !widget.actions.open.value && _mountedContent) {
      setState(() => _mountedContent = false);
    }
  }

  @override
  void didUpdateWidget(ComposerPlusTray oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.actions.open != widget.actions.open) {
      oldWidget.actions.open.removeListener(_changed);
      widget.actions.open.addListener(_changed);
      _changed();
    }
  }

  void _changed() {
    final open = widget.actions.open.value;
    if (!open && _trayFocus.hasFocus) _trayFocus.unfocus();
    setState(() => _mountedContent = _mountedContent || open);
    if (context.reducedMotion) {
      _motion.value = open ? 1 : 0;
      return;
    }
    if (open) {
      _motion.animateTo(1, duration: const Duration(milliseconds: 300));
    } else {
      _motion.animateBack(0, duration: const Duration(milliseconds: 200));
    }
  }

  @override
  void dispose() {
    widget.actions.open.removeListener(_changed);
    _reveal.dispose();
    _motion.dispose();
    _trayFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // ChatConversationBody already fades the wallpaper behind the input and
    // fills the grid below. Keep that same layer through both tray animations.
    final solid = _mountedContent && !WallpaperMist.of(context);
    return ColoredBox(
      key: const ValueKey('composer-tray-background'),
      color: solid ? chatSurface(context) : Colors.transparent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [widget.anchor, _panel(context)],
      ),
    );
  }

  Widget _panel(BuildContext context) {
    if (!_mountedContent) return const SizedBox.shrink();
    final open = widget.actions.open.value;
    final colors = _TrayColors(context.dark);
    final grid = FocusScope(
      node: _trayFocus,
      child: _TrayContent(
        colors: colors,
        pick: widget.pick,
        toolbox: widget.toolbox,
        commands: widget.commands,
        call: widget.actions.onCall,
        loadCards: widget.actions.loadCards,
        sendCard: (template, title, second, amount) {
          final sent =
              widget.actions.sendCard?.call(template, title, second, amount) ??
              false;
          if (sent) widget.actions.open.value = false;
          return sent;
        },
      ),
    );
    final Widget panel;
    {
      panel = Padding(
        padding: EdgeInsets.only(
          bottom: math.max(0, 22 - MediaQuery.viewPaddingOf(context).bottom),
        ),
        child: grid,
      );
    }
    return IgnorePointer(
      ignoring: !open,
      child: ExcludeSemantics(
        excluding: !open,
        child: AnimatedBuilder(
          animation: _reveal,
          builder: (_, child) => ClipRect(
            clipBehavior: _motion.isCompleted ? Clip.none : Clip.hardEdge,
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: _reveal.value,
              child: child,
            ),
          ),
          child: FadeTransition(opacity: _reveal, child: panel),
        ),
      ),
    );
  }
}

class _TrayContent extends StatefulWidget {
  const _TrayContent({
    required this.colors,
    required this.pick,
    required this.commands,
    required this.call,
    required this.toolbox,
    required this.loadCards,
    required this.sendCard,
  });

  final _TrayColors colors;
  final ValueChanged<String>? pick;
  final VoidCallback? commands;
  final VoidCallback? call;
  final VoidCallback? toolbox;
  final Future<List<RichTemplate>> Function()? loadCards;
  final bool Function(RichTemplate, String, String, String?) sendCard;

  @override
  State<_TrayContent> createState() => _TrayContentState();
}

class _TrayContentState extends State<_TrayContent> {
  final _pages = PageController();
  final _page = ValueNotifier(0);
  static const _media = [
    ('photos', '照片', ComposerPlusIcon.photo),
    ('camera', '拍摄', ComposerPlusIcon.camera),
    ('files', '文件', ComposerPlusIcon.file),
  ];
  List<RichTemplate> _cards = const [];
  RichTemplate? _selected;
  int? _dragFrom;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final load = widget.loadCards;
    if (load == null) return;
    try {
      final cards = await load();
      if (mounted && cards.isNotEmpty) setState(() => _cards = cards);
    } on Exception {
      return;
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    _page.dispose();
    super.dispose();
  }

  void _selectCard(RichTemplate card) {
    if (card.action == RichCardAction.coDraw) {
      widget.sendCard(card, '邀请你一起画画', '铺好画纸啦，快来添一笔～', null);
    } else {
      setState(() => _selected = card);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    if (_selected case final card?) {
      return _CardForm(
        card: card,
        colors: colors,
        back: () => setState(() => _selected = null),
        send: (title, note, amount) =>
            widget.sendCard(card, title, note, amount),
      );
    }
    final tiles = <(String, ComposerPlusIcon, VoidCallback)>[
      if (widget.commands case final commands?)
        ('指令', ComposerPlusIcon.command, commands),
      if (widget.pick case final pick?)
        for (final (source, label, icon) in _media)
          (label, icon, () => pick(source)),
      if (widget.toolbox case final toolbox? when widget.commands != null)
        ('工具箱', ComposerPlusIcon.toolbox, toolbox),
      (
        '语音通话',
        ComposerPlusIcon.call,
        widget.call ?? () => designNotice(context, '语音通话暂未开放'),
      ),
      if (widget.toolbox case final toolbox? when widget.commands == null)
        ('工具箱', ComposerPlusIcon.toolbox, toolbox),
      for (final card in _cards)
        (card.name, _cardIcon(card), () => _selectCard(card)),
    ];
    final count = (tiles.length + 7) ~/ 8;
    final rows = tiles.length <= 4 ? 1 : 2;
    return Column(
      key: const ValueKey('composer-plus-grid'),
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: rows == 1 ? 110 : 210,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notice) {
              if (notice.depth == 0) {
                if (notice is ScrollStartNotification &&
                    notice.dragDetails != null) {
                  _dragFrom = _pages.page?.round();
                } else if (notice is ScrollEndNotification) {
                  _dragFrom = null;
                }
              }
              return false;
            },
            child: PageView.builder(
              controller: _pages,
              itemCount: count,
              pageSnapping: false,
              physics: count == 1
                  ? const NeverScrollableScrollPhysics()
                  : _TrayPagePhysics(
                      () => _dragFrom,
                      parent: const BouncingScrollPhysics(),
                    ),
              onPageChanged: (page) => _page.value = page,
              itemBuilder: (_, page) => Padding(
                padding: const EdgeInsets.fromLTRB(8, 9, 8, 18),
                child: Column(
                  spacing: 17,
                  children: [
                    for (var row = 0; row < rows; row++)
                      Row(
                        spacing: 0,
                        children: [
                          for (var column = 0; column < 4; column++)
                            Expanded(
                              child: switch (page * 8 + row * 4 + column) {
                                final index when index < tiles.length =>
                                  _TrayTile(colors, tiles[index]),
                                _ => const SizedBox(height: 78),
                              },
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (count > 1)
          ValueListenableBuilder(
            valueListenable: _page,
            builder: (context, current, _) => SizedBox(
              height: 20,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < count; i++)
                    Semantics(
                      label: uiLabel(context, '第 {0} 页', [i + 1]),
                      button: true,
                      selected: i == current,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (i == current) return;
                          if (context.reducedMotion) {
                            _pages.jumpToPage(i);
                          } else {
                            _pages.animateToPage(
                              i,
                              duration: const Duration(milliseconds: 300),
                              curve: const Cubic(.22, 1, .36, 1),
                            );
                          }
                        },
                        child: SizedBox(
                          width: 23,
                          height: 20,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: AnimatedContainer(
                              duration: context.reducedMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 180),
                              width: i == current ? 16 : 6,
                              height: 6,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                color: colors.dot(i == current),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _TrayPagePhysics extends PageScrollPhysics {
  const _TrayPagePhysics(this.dragFrom, {super.parent});

  final int? Function() dragFrom;

  @override
  _TrayPagePhysics applyTo(ScrollPhysics? ancestor) =>
      _TrayPagePhysics(dragFrom, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final start = dragFrom();
    if (start == null ||
        position.outOfRange ||
        position.viewportDimension == 0) {
      return super.createBallisticSimulation(position, velocity);
    }
    final width = position.viewportDimension;
    final distance = position.pixels - start * width;
    final target =
        ((start + (distance.abs() > width * .16 ? distance.sign : 0)) * width)
            .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target == position.pixels) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      0,
      tolerance: toleranceFor(position),
    );
  }
}

ComposerPlusIcon _cardIcon(RichTemplate card) => switch (card.action) {
  RichCardAction.redPacket => ComposerPlusIcon.redpacket,
  RichCardAction.coDraw => ComposerPlusIcon.draw,
  _ => card.id == 'gift' ? ComposerPlusIcon.gift : ComposerPlusIcon.note,
};

class _TrayTile extends StatelessWidget {
  const _TrayTile(this.colors, this.item);

  final _TrayColors colors;
  final (String, ComposerPlusIcon, VoidCallback) item;

  @override
  Widget build(BuildContext context) => LibraryPress(
    scale: .90,
    onTap: item.$3,
    child: Column(
      spacing: 8,
      children: [
        Container(
          key: ValueKey('composer-plus-icon-${item.$2.name}'),
          width: 59,
          height: 59,
          decoration: BoxDecoration(
            color: colors.tile,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: ComposerPlusGlyph(item.$2, colors.icon, size: 32),
        ),
        SizedBox(
          height: 16,
          child: Text(
            uiLabel(context, item.$1),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: const FontWeight(480),
              color: colors.muted,
            ),
          ),
        ),
      ],
    ),
  );
}

class _CardForm extends StatefulWidget {
  const _CardForm({
    required this.card,
    required this.colors,
    required this.back,
    required this.send,
  });

  final RichTemplate card;
  final _TrayColors colors;
  final VoidCallback back;
  final bool Function(String, String, String?) send;

  @override
  State<_CardForm> createState() => _CardFormState();
}

class _CardFormState extends State<_CardForm> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _note = TextEditingController();
  final _amount = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final packet = widget.card.action == RichCardAction.redPacket;
    return Form(
      key: _form,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: widget.back,
                icon: const Icon(Icons.chevron_left, size: 16),
                label: Text(uiLabel(context, packet ? '发红包' : widget.card.name)),
                style: TextButton.styleFrom(
                  foregroundColor: widget.colors.foreground,
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsetsDirectional.fromSTEB(2, 4, 6, 4),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (packet) _field('心意金额', _amount, required: true, money: true),
            _field(packet ? '祝福语' : '标题', _title, required: true),
            if (!packet) _field('正文', _note),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: packet
                    ? const Color(0xffe86246)
                    : widget.colors.foreground,
                foregroundColor: packet || !widget.colors.dark
                    ? Colors.white
                    : const Color(0xff141418),
                minimumSize: const Size(0, 38),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight(650),
                ),
              ),
              onPressed: () {
                if (!_form.currentState!.validate()) return;
                if (widget.send(
                  _title.text.trim(),
                  _note.text.trim(),
                  packet
                      ? double.parse(_amount.text.trim()).toStringAsFixed(2)
                      : null,
                )) {
                  FocusScope.of(context).unfocus();
                }
              },
              child: Text(uiLabel(context, packet ? '塞进红包发送' : '发送')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool required = false,
    bool money = false,
  }) => DecoratedBox(
    decoration: BoxDecoration(
      color: widget.colors.tile,
      borderRadius: BorderRadius.circular(13),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        spacing: 8,
        children: [
          Text(
            uiLabel(context, label),
            style: TextStyle(fontSize: 13, color: widget.colors.muted),
          ),
          Expanded(
            child: Semantics(
              label: uiLabel(context, label),
              child: TextFormField(
                controller: controller,
                textAlign: TextAlign.end,
                keyboardType: money
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : TextInputType.text,
                maxLength: money
                    ? 9
                    : identical(controller, _title)
                    ? 32
                    : 64,
                style: TextStyle(fontSize: 14, color: widget.colors.foreground),
                decoration: const InputDecoration(
                  counterText: '',
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (money &&
                      (!RegExp(r'^\d{1,6}(?:\.\d{1,2})?$').hasMatch(text) ||
                          double.parse(text) <= 0)) {
                    return '请输入有效的虚拟金额';
                  }
                  if (required && text.isEmpty) return '请填写$label';
                  return null;
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _TrayColors {
  const _TrayColors(this.dark);
  final bool dark;

  Color get panel => dark ? const Color(0xf01c1c23) : const Color(0xf0ffffff);
  Color get tile =>
      dark ? (const Color(0xe62a2a30)) : (const Color(0xebffffff));
  Color get icon => foreground;
  Color get foreground =>
      dark ? const Color(0xfff3f3f7) : const Color(0xff141418);
  Color get muted => !dark
      ? const Color(0xff646464)
      : dark
      ? const Color(0xff8c8e9a)
      : const Color(0xff848692);
  Color get line => dark ? const Color(0x16ffffff) : const Color(0x1314141a);
  Color dot(bool active) => dark
      ? (active ? const Color(0x85ffffff) : const Color(0x24ffffff))
      : (active ? const Color(0x5714141a) : const Color(0x1f14141a));
}
