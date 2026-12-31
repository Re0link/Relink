import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui show Gradient, ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:material_ui/material_ui.dart';

import 'chat_beauty.dart' show defaultBubbleFill;
import 'companion_chrome.dart' show companionIcon;
import 'companion_reply.dart' show companionBubbles;
import 'controls.dart';
import 'design_widgets.dart' show designSheet;
import 'app_language.dart';
import 'dsh_chat.dart';
import 'dsh_process_activity.dart';
import 'dsh_process_icons.dart';

part 'dsh_process_sections.dart';

const _processTitle = '思考与工具调用';
const _processRailWidth = 20.0;
const _processRowGap = 12.0;
const _processRowHeight = 40.0;

extension _ProcessSheetColors on BuildContext {
  Color get _processForeground =>
      dark ? const Color(0xfff3f3f7) : const Color(0xff141418);
  Color get _processMuted =>
      dark ? const Color(0xffa0a0ad) : const Color(0xff5c5c66);
  Color get _processSubtle =>
      dark ? const Color(0xff6a6a78) : const Color(0xff9696a2);
  Color get _processRail => (dark ? Colors.white : const Color(0xff111114))
      .withValues(alpha: dark ? .15 : .125);
  Color get _processScroll =>
      (dark ? Colors.white : Colors.black).withValues(alpha: dark ? .18 : .14);
}

void showDshProcessSheet(
  BuildContext context,
  WidgetBuilder body, {
  String title = _processTitle,
}) {
  final focus = FocusManager.instance.primaryFocus;
  if (focus?.context?.findAncestorStateOfType<EditableTextState>() != null) {
    focus!.unfocus();
  }
  unawaited(
    designSheet<void>(
      context,
      (context) => _ProcessSheetFrame(title: title, body: body(context)),
      horizontalInset: 0,
    ),
  );
}

void showDshTurnProcess(BuildContext context, DshTurnProcess process) =>
    showDshProcessSheet(context, (_) => _ProcessPanel(process));

class DshProcessCapsule extends StatelessWidget {
  const DshProcessCapsule(this.process, {super.key});

  final DshTurnProcess process;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: process.summary,
    builder: (context, summary, _) => _Capsule(
      summary: summary,
      onTap: () => showDshTurnProcess(context, process),
    ),
  );
}

class DshAssistantProcessDisclosure extends StatelessWidget {
  const DshAssistantProcessDisclosure({
    super.key,
    required this.process,
    required this.onTap,
    required this.inline,
  });

  final DshTurnProcess process;
  final VoidCallback? onTap;
  final bool inline;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: 1,
    child: RepaintBoundary(
      child: ValueListenableBuilder(
        valueListenable: process.summary,
        builder: (_, summary, _) => _Capsule(
          summary: summary,
          onTap: onTap,
          assistant: true,
          inline: inline,
        ),
      ),
    ),
  );
}

Widget _thoughtChevron(Color color) => RepaintBoundary(
  child: companionIcon('chevR', 10.5, color.withValues(alpha: color.a * .72)),
);

class _Capsule extends StatefulWidget {
  const _Capsule({
    required this.summary,
    required this.onTap,
    this.assistant = false,
    this.inline = false,
  });

  final DshProcessSummary summary;
  final VoidCallback? onTap;
  final bool assistant, inline;

  @override
  State<_Capsule> createState() => _CapsuleState();
}

class _CapsuleState extends State<_Capsule>
    with SingleTickerProviderStateMixin {
  AnimationController? _motion;
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  void _syncMotion() {
    if (widget.summary.activeKey != null && !context.reducedMotion) {
      final motion = _motion ??= AnimationController(
        vsync: this,
        duration: const Duration(seconds: 1),
      );
      if (!motion.isAnimating) motion.repeat();
    } else {
      _motion?.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(_Capsule oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.summary.activeKey != oldWidget.summary.activeKey ||
        widget.summary.activeTool != oldWidget.summary.activeTool) {
      _motion?.reset();
      _syncMotion();
    }
  }

  @override
  void dispose() {
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final live = summary.activeKey != null;
    final reduced = context.reducedMotion;
    final animate = live && !reduced;
    final active = summary.activeTool == null
        ? null
        : processToolActivity(summary.activeTool!);
    final muted = context.dark
        ? const Color(0xff9898a2)
        : const Color(0xff66666d);
    final foreground = context.dark
        ? const Color(0xfff3f3f6)
        : context.foreground;
    final color = _hovered ? foreground : muted;
    final thought = active == null;
    final chevron = context.dark
        ? const Color(0xff666670)
        : const Color(0xff9898a0);
    final label = _PhaseLabel(
      key: ValueKey((
        summary.activeKey,
        active?.label,
        summary.outcome,
        summary.waiting,
      )),
      summary: summary,
      toolLabel: active?.label,
      style: TextStyle(
        color: animate
            ? Colors.white
            : live
            ? foreground
            : color,
        fontSize: 12.5,
        height: 1.2,
        fontWeight: FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      shimmer: animate ? _motion : null,
      enter: !reduced && _motion != null,
    );
    return Semantics(
      button: widget.onTap != null,
      label: uiLabel(context, '查看{0}', [_processTitle]),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          onTap: widget.onTap,
          onHighlightChanged: (value) => setState(() => _pressed = value),
          onHover: (value) => setState(() => _hovered = value),
          onFocusChange: (value) => setState(() => _focused = value),
          child: Padding(
            padding: widget.assistant
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(vertical: 7),
            child: AnimatedScale(
              duration: Duration(milliseconds: reduced ? 0 : 140),
              curve: Curves.ease,
              scale: _pressed && !reduced ? .95 : 1,
              child: AnimatedContainer(
                key: const ValueKey('dsh-process-pill'),
                duration: Duration(milliseconds: reduced ? 0 : 160),
                constraints: BoxConstraints(
                  minHeight: widget.inline
                      ? 28
                      : widget.assistant
                      ? 34
                      : 30,
                ),
                padding: widget.inline
                    ? const EdgeInsets.symmetric(vertical: 4)
                    : widget.assistant
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 5)
                    : const EdgeInsetsDirectional.fromSTEB(9, 5, 11, 5),
                decoration: BoxDecoration(
                  color: widget.inline
                      ? Colors.transparent
                      : _hovered
                      ? context.bubble
                      : defaultBubbleFill(context.dark, false),
                  borderRadius: BorderRadius.circular(999),
                  border: _focused ? Border.all(color: color) : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: thought ? 3.5 : 6,
                  children: [
                    if (thought)
                      _thoughtChevron(color)
                    else
                      RepaintBoundary(
                        child: CustomPaint(
                          size: const Size.square(13.5),
                          painter: ProcessGlyphPainter(
                            active.glyph,
                            live ? foreground : color,
                            animate ? _motion : null,
                          ),
                        ),
                      ),
                    // Only the clock label updates on each 100 ms tick.
                    Flexible(child: label),
                    if (!thought && widget.onTap != null)
                      CustomPaint(
                        size: const Size.square(12),
                        painter: ProcessGlyphPainter(
                          ProcessGlyph.chevron,
                          chevron,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhaseLabel extends StatefulWidget {
  const _PhaseLabel({
    super.key,
    required this.summary,
    required this.toolLabel,
    required this.style,
    required this.enter,
    this.shimmer,
  });

  final DshProcessSummary summary;
  final String? toolLabel;
  final TextStyle style;
  final AnimationController? shimmer;
  final bool enter;

  @override
  State<_PhaseLabel> createState() => _PhaseLabelState();
}

class _PhaseLabelState extends State<_PhaseLabel> {
  static final _digits = RegExp(r'[1-9]');
  Timer? _timer;

  bool get _liveClock =>
      (widget.summary.activeKey != null || widget.summary.waiting) &&
      widget.toolLabel == null &&
      widget.summary.startedAt != null;

  @override
  void initState() {
    super.initState();
    _syncClock();
  }

  @override
  void didUpdateWidget(_PhaseLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncClock();
  }

  void _syncClock() {
    if (_liveClock) {
      _timer ??= Timer.periodic(
        // A model wait needs no shimmer or tenths-of-a-second ticker.
        widget.summary.waiting
            ? const Duration(seconds: 1)
            : const Duration(milliseconds: 100),
        (_) => setState(() {}),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _caption() {
    final summary = widget.summary;
    if (widget.toolLabel case final tool?) return '$tool…';
    final start = summary.startedAt;
    final stop = _liveClock
        ? DateTime.now().millisecondsSinceEpoch
        : summary.stoppedAt;
    if (summary.waiting && start != null && stop != null) {
      final elapsed = math.max(0, stop - start) ~/ 1000;
      return '等待模型回复 · 已用 ${elapsed}s';
    }
    final seconds = start != null && stop != null
        ? '${(math.max(0, stop - start) / 1000).toStringAsFixed(1)}s'
        : null;
    if (summary.activeKey != null)
      return seconds == null ? '思考中…' : '思考中 $seconds';
    final state = summary.outcome ?? (summary.steps > 0 ? '思考' : '已思考');
    return [state, if (seconds != null) seconds].join(' ') +
        (summary.steps > 0 ? ' · ${summary.steps} 步' : '');
  }

  @override
  Widget build(BuildContext context) {
    Widget text(String value) => Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
    final caption = _caption();
    Widget label = _liveClock
        ? Stack(
            children: [
              ExcludeSemantics(
                child: Visibility.maintain(
                  visible: false,
                  child: text(caption.replaceAll(_digits, '0')),
                ),
              ),
              Positioned.fill(child: text(caption)),
            ],
          )
        : text(caption);
    if (widget.shimmer case final shimmer?) {
      final dark = context.dark;
      final base = dark ? const Color(0xff767680) : const Color(0xff7c7c85);
      final peak = dark ? Colors.white : const Color(0xff0d0d0d);
      label = RepaintBoundary(
        child: AnimatedBuilder(
          animation: shimmer,
          child: label,
          builder: (context, child) {
            final elapsed = shimmer.lastElapsedDuration?.inMicroseconds ?? 0;
            final fraction = Curves.fastOutSlowIn.transform(
              elapsed % 1900000 / 1900000,
            );
            return ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (rect) {
                final width = rect.width * 2.4;
                final center = Offset(
                  width / 2 - rect.width * 1.4 * (1.8 - 2.6 * fraction),
                  rect.height / 2,
                );
                const angle = math.pi / 18;
                final axis = Offset(math.cos(angle), math.sin(angle));
                final distance =
                    axis.dx * width / 2 + axis.dy * rect.height / 2;
                return ui.Gradient.linear(
                  center - axis * distance,
                  center + axis * distance,
                  [base, base, peak, base, base],
                  const [0, .34, .5, .66, 1],
                );
              },
              child: child,
            );
          },
        ),
      );
    }
    if (!widget.enter) return label;
    return ClipRect(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 340),
        curve: const Cubic(.22, 1.25, .36, 1),
        child: label,
        builder: (_, progress, child) {
          final remaining = 1 - progress.clamp(0.0, 1.0);
          return Opacity(
            opacity: 1 - remaining,
            child: Transform.translate(
              offset: Offset(0, 8 * (1 - progress)),
              child: ImageFiltered(
                enabled: remaining > 0,
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: 2 * remaining,
                  sigmaY: 2 * remaining,
                ),
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ProcessPanel extends StatelessWidget {
  const _ProcessPanel(this.process);

  final DshTurnProcess process;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: process.nodes.assistantFlow,
    builder: (_, flow, _) {
      final nodes = process.nodes;
      // Only group boundaries change the flow. Row deltas and live group
      // summaries update their own listeners, never this history selection.
      if (flow != null) {
        final entries = <DshFlowEntry>[];
        bool hasGroup = false;
        for (final entry in flow.reversed) {
          if (entry.group) {
            final data = nodes.flowGroup(entry.key).value?['data'] as DshJson?;
            if (data?['turn'] == process.turn) {
              hasGroup = true;
              entries.add(entry);
            } else if (hasGroup && data?['turn'] != null) {
              break;
            }
          } else {
            final row = nodes.row(entry.key).value;
            if (row?.processTurn != process.turn) continue;
            if (row?.kind == 'turn-process') break;
            if (row?.kind == 'model-retry' ||
                hasGroup &&
                    (entry.part == 'response' || row?.kind == 'compaction'))
              entries.add(entry);
          }
        }
        if (entries.isNotEmpty)
          return _ProcessSections(
            nodes,
            entries.reversed.toList(growable: false),
            process: process,
          );
      }
      return ValueListenableBuilder(
        valueListenable: process.entries,
        builder: (_, entries, _) => _ProcessList(
          nodes: nodes,
          entries: [
            for (final key in entries) (key: key, group: false, part: null),
          ],
          row: process.row,
        ),
      );
    },
  );
}

class _ProcessSheetFrame extends StatelessWidget {
  const _ProcessSheetFrame({required this.title, required this.body});

  final String title;
  final Widget body;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey('dsh-process-sheet'),
    height: MediaQuery.sizeOf(context).height * .68,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProcessPanelHeader(title: title),
        Expanded(child: body),
      ],
    ),
  );
}

class _ProcessList extends StatelessWidget {
  final DshChatNodes nodes;
  const _ProcessList({
    required this.nodes,
    required this.entries,
    required this.row,
  });

  final List<DshFlowEntry> entries;
  final ValueListenable<DshChatRow?> Function(String) row;
  @override
  Widget build(BuildContext context) {
    final visibleEntries = entries;
    String keyOf(DshFlowEntry entry) =>
        entry.part == null ? entry.key : '${entry.part}:${entry.key}';
    final positions = {
      for (final (index, entry) in visibleEntries.indexed) keyOf(entry): index,
    };
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        20,
        6,
        20,
        32 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: visibleEntries.length,
      findChildIndexCallback: (key) =>
          positions[(key as ValueKey<String>).value],
      itemBuilder: (_, index) {
        final entry = visibleEntries[index];
        final key = ValueKey(keyOf(entry));
        final hasPrevious = index > 0;
        final hasNext = index + 1 < visibleEntries.length;
        return _ProcessPanelRow(
          nodes: nodes,
          key: key,
          row: row(entry.key),
          inSheet: true,
          hasPrevious: hasPrevious,
          hasNext: hasNext,
        );
      },
    );
  }
}

class _ProcessStepIcon extends StatelessWidget {
  const _ProcessStepIcon(this.glyph, {required this.color, this.motion});

  final ProcessGlyph glyph;
  final Color color;
  final AnimationController? motion;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: _processRailWidth,
    child: Center(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.square(switch (glyph) {
            ProcessGlyph.thought => 15.5,
            ProcessGlyph.reply => 15,
            _ => 16.5,
          }),
          painter: ProcessGlyphPainter.panel(glyph, color, motion),
        ),
      ),
    ),
  );
}

class _ProcessRailRow extends StatelessWidget {
  const _ProcessRailRow({
    required this.hasPrevious,
    required this.hasNext,
    required this.child,
    this.expanded = false,
  });

  final bool hasPrevious, hasNext, expanded;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = context._processRail;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final width = math.max(1, ratio.round()) / ratio;
    final start = ((_processRailWidth - width) / 2 * ratio).round() / ratio;
    return Stack(
      children: [
        if (hasPrevious)
          PositionedDirectional(
            start: start,
            top: 0,
            width: width,
            height: 6,
            child: ColoredBox(
              key: const ValueKey('dsh-process-leading-rail'),
              color: color,
            ),
          ),
        if (hasNext || expanded)
          PositionedDirectional(
            start: start,
            top: 34,
            bottom: hasNext ? 0 : 10,
            width: width,
            child: DecoratedBox(
              key: const ValueKey('dsh-process-step-rail'),
              decoration: hasNext
                  ? BoxDecoration(color: color)
                  : BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [color, color, color.withValues(alpha: 0)],
                        stops: const [0, .74, 1],
                      ),
                    ),
            ),
          ),
        child,
      ],
    );
  }
}

void showDshAssistantProcess(
  BuildContext context,
  DshChatNodes nodes,
  List<DshFlowEntry> entries, {
  DshTurnProcess? process,
  Widget Function(DshChatRow, String)? response,
}) {
  showDshProcessSheet(
    context,
    (_) =>
        _ProcessSections(nodes, entries, response: response, process: process),
  );
}

class _ProcessPanelHeader extends StatelessWidget {
  const _ProcessPanelHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 52,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 72),
          child: Semantics(
            header: true,
            child: Text(
              uiLabel(context, title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context._processForeground,
                fontSize: 16.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -.35,
              ),
            ),
          ),
        ),
        if (title != _processTitle)
          PositionedDirectional(
            end: 20,
            child: RoundAction(
              'close',
              '关闭$title',
              () => Navigator.pop(context),
              tint: context.secondaryText,
              iconSize: 18,
            ),
          ),
      ],
    ),
  );
}

class _ProcessPanelRow extends StatefulWidget {
  final DshChatNodes? nodes;
  const _ProcessPanelRow({
    required this.nodes,
    super.key,
    required this.row,
    required this.hasPrevious,
    required this.hasNext,
    this.inline = false,
    this.inSheet = false,
    this.preview = false,
  });

  final ValueListenable<DshChatRow?> row;
  final bool hasPrevious, hasNext;
  final bool inline, inSheet, preview;

  @override
  State<_ProcessPanelRow> createState() => _ProcessPanelRowState();
}

class _ProcessPanelRowState extends State<_ProcessPanelRow> {
  late var _header = _readHeader();
  ({Record inputs, Widget entry})? _cachedInjection;

  ({DshJson? payload, bool? thinking, String? kind}) _readHeader() {
    final row = widget.row.value;
    if (widget.inline && row?.visible != true) {
      return (payload: null, thinking: null, kind: null);
    }
    if (row?.kind == 'context') {
      return (payload: row!.data, thinking: null, kind: 'context');
    }
    return switch (row?.data['root']) {
      final DshJson tool => (payload: tool, thinking: null, kind: 'tool-call'),
      _ => (
        payload: null,
        thinking: row?.kind == 'assistant-step'
            ? row!.live && row.processBlocks.thinking
            : null,
        kind: row?.kind,
      ),
    };
  }

  void _onRowChanged() {
    final header = _readHeader();
    if (header != _header) setState(() => _header = header);
  }

  @override
  void initState() {
    super.initState();
    widget.row.addListener(_onRowChanged);
  }

  @override
  void didUpdateWidget(_ProcessPanelRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.row == widget.row && oldWidget.inline == widget.inline)
      return;
    oldWidget.row.removeListener(_onRowChanged);
    _header = _readHeader();
    widget.row.addListener(_onRowChanged);
  }

  @override
  void dispose() {
    widget.row.removeListener(_onRowChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_header) {
    (payload: _, thinking: _, kind: 'context') when widget.inSheet =>
      _injection(context),
    (payload: final DshJson tool, thinking: _, kind: 'tool-call') => _ToolEntry(
      tool,
      preview: widget.preview,
      hasPrevious: widget.hasPrevious,
      hasNext: widget.hasNext,
    ),
    (payload: _, thinking: final bool thinking, kind: _) => _ProcessEntry(
      title: thinking ? '思考中' : '思考过程',
      glyph: ProcessGlyph.thought,
      reasoning: widget.row,
      preview: widget.preview && !thinking
          ? _thoughtPreview(widget.row.value)
          : null,
      nodes: widget.nodes,
      canTranslate: !thinking,
      hasPrevious: widget.hasPrevious,
      hasNext: widget.hasNext,
    ),
    (payload: _, thinking: _, kind: 'compaction' || 'model-retry')
        when widget.inline =>
      _contextRow(context),
    _ => const SizedBox.shrink(),
  };

  Widget _injection(BuildContext context) {
    final row = widget.row.value!;
    final language = AppLanguage.of(context);
    final title = _contextTitle(row.data, language);
    // Live tool deltas can resend a new members list with unchanged context.
    // Keep its selectable text and scroll position; format only on disclosure.
    final inputs = (
      row.data['blocks'] ?? row.data['content'],
      title,
      language,
      context.dark,
      widget.hasPrevious,
      widget.hasNext,
    );
    final cached = _cachedInjection;
    if (cached != null && cached.inputs == inputs) return cached.entry;
    final style = _toolTextStyle(context, false);
    late final details = _ProcessDetailScroll(
      child: SelectableText(_contextDetails(row, language), style: style),
    );
    final entry = _ProcessEntry(
      title: title,
      glyph: ProcessGlyph.book,
      hasPrevious: widget.hasPrevious,
      hasNext: widget.hasNext,
      details: () => details,
    );
    _cachedInjection = (inputs: inputs, entry: entry);
    return entry;
  }

  Widget _contextRow(BuildContext context) {
    final compaction = _header.kind == 'compaction';
    final label = Text(
      uiLabel(context, compaction ? '整理记忆' : '重试模型请求'),
      style: TextStyle(color: context._processMuted, fontSize: 12.5),
    );
    if (!widget.inSheet) return label;
    return _ProcessRailRow(
      hasPrevious: widget.hasPrevious,
      hasNext: widget.hasNext,
      child: SizedBox(
        height: _processRowHeight,
        child: Row(
          spacing: _processRowGap,
          children: [
            _ProcessStepIcon(
              compaction ? ProcessGlyph.book : ProcessGlyph.tool,
              color: context._processMuted,
            ),
            Expanded(child: label),
          ],
        ),
      ),
    );
  }
}

class DshInlineProcessGroup extends StatefulWidget {
  const DshInlineProcessGroup({
    super.key,
    required this.group,
    this.sheetExpanded,
    this.process,
    required this.onTap,
  });

  final ValueListenable<DshJson?> group;
  final bool? sheetExpanded;
  final DshTurnProcess? process;
  final VoidCallback onTap;

  @override
  State<DshInlineProcessGroup> createState() => _DshInlineProcessGroupState();
}

class _DshInlineProcessGroupState extends State<DshInlineProcessGroup> {
  late DshLiveTitle<({String label, String activity})> _liveTitle;
  ({String label, String activity}) get _title => _liveTitle.value;

  ({String label, String activity}) _readTitle() {
    final group = widget.group.value;
    final data = group?['data'] as DshJson?;
    final summary = data?['summary'] as DshJson?;
    final label = group?['label'] as String? ?? '';
    final detail = summary?['runningDetail'] as String? ?? '';
    return (
      label: detail.isEmpty ? label : '$label · $detail',
      activity: group?['activity'] as String? ?? 'thinking',
    );
  }

  bool get _closed =>
      (widget.group.value?['data'] as DshJson?)?['closed'] == true;

  void _refresh() => setState(() {});

  void _onGroupChanged() {
    if (_liveTitle.update(
      _readTitle(),
      active: widget.group.value != null && !_closed,
    )) {
      _refresh();
    }
  }

  void _bind() {
    final initial = _readTitle();
    _liveTitle = DshLiveTitle(initial, _refresh);
    if (widget.group.value != null && !_closed)
      _liveTitle.update(initial, active: true);
    widget.group.addListener(_onGroupChanged);
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(DshInlineProcessGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group == widget.group) return;
    oldWidget.group.removeListener(_onGroupChanged);
    _liveTitle.dispose();
    _bind();
  }

  @override
  void dispose() {
    widget.group.removeListener(_onGroupChanged);
    _liveTitle.dispose();
    super.dispose();
  }

  ProcessGlyph get _glyph => switch (_title.activity) {
    'read' || 'webFetch' => ProcessGlyph.file,
    'readImage' => ProcessGlyph.image,
    'search' => ProcessGlyph.search,
    'edit' => ProcessGlyph.edit,
    'write' => ProcessGlyph.write,
    'commands' => ProcessGlyph.terminal,
    'code' => ProcessGlyph.code,
    'webSearch' => ProcessGlyph.webSearch,
    'subagents' => ProcessGlyph.team,
    'plan' => ProcessGlyph.plan,
    'questions' => ProcessGlyph.question,
    'context' => ProcessGlyph.book,
    'tools' => ProcessGlyph.tool,
    _ => ProcessGlyph.thought,
  };

  @override
  Widget build(BuildContext context) {
    if (widget.group.value == null) return const SizedBox.shrink();
    final color = context._processMuted;
    if (widget.sheetExpanded case final expanded?) {
      final data = widget.group.value?['data'] as DshJson?;
      final live = data?['closed'] == false;
      Widget header(ProcessGlyph glyph, {bool waiting = false}) =>
          _SectionHeader(
            expanded: expanded,
            label: uiLabel(
              context,
              waiting
                  ? '等待模型回复'
                  : _title.label.isEmpty
                  ? (live ? '正在分析请求' : '已完成分析')
                  : _title.label,
            ),
            glyph: glyph,
            live: live,
            onTap: widget.onTap,
          );
      final process = widget.process;
      if (!live || process == null) return header(_glyph);
      return ValueListenableBuilder(
        valueListenable: process.summary,
        builder: (_, summary, _) => header(
          summary.activeTool == null
              ? _glyph
              : processToolActivity(summary.activeTool!).glyph,
          waiting: summary.waiting,
        ),
      );
    }
    final glyph = _glyph;
    final thought = glyph == ProcessGlyph.thought;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        onTap: widget.onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: thought ? 3.5 : 7,
            children: [
              if (thought)
                _thoughtChevron(color)
              else
                CustomPaint(
                  size: const Size.square(14),
                  painter: ProcessGlyphPainter(glyph, color),
                ),
              Flexible(
                child: Text(
                  uiLabel(context, _title.label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 12.5),
                ),
              ),
              if (!thought)
                CustomPaint(
                  size: const Size.square(10),
                  painter: ProcessGlyphPainter(ProcessGlyph.chevron, color),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class DshInlineProcessMember extends StatelessWidget {
  final DshChatNodes? nodes;
  const DshInlineProcessMember({this.nodes, super.key, required this.row});

  final ValueListenable<DshChatRow?> row;

  @override
  Widget build(BuildContext context) => _ProcessPanelRow(
    nodes: nodes,
    row: row,
    hasPrevious: false,
    hasNext: false,
    inline: true,
  );
}

enum _ToolStatus {
  running('进行中'),
  done('已完成'),
  failed('失败', showInRow: true),
  stopped('已停止', showInRow: true);

  const _ToolStatus(this.label, {this.showInRow = false});

  final String label;
  final bool showInRow;
}

class _ToolEntry extends StatelessWidget {
  const _ToolEntry(
    this.tool, {
    super.key,
    this.preview = false,
    this.hasPrevious = false,
    this.hasNext = false,
  });

  final DshJson tool;
  final bool preview;
  final bool hasPrevious, hasNext;

  @override
  Widget build(BuildContext context) {
    final name = tool['name'] as String? ?? '';
    if (name == 'cua' || name == 'functions.cua') return _CuaEntry(this);
    return _row(name, processToolActivity(name));
  }

  Widget _row(
    String name,
    ProcessActivity activity, [
    _ToolArguments? arguments,
  ]) {
    final done = tool['kind'] == 'tool-result';
    final interrupted = (tool['error'] as DshJson?)?['code'] == 'interrupted';
    final status = !done
        ? _ToolStatus.running
        : interrupted
        ? _ToolStatus.stopped
        : tool['isError'] == true
        ? _ToolStatus.failed
        : _ToolStatus.done;
    return _ProcessEntry(
      title: richCardToolTitle(tool) ?? activity.label,
      status: status,
      preview: preview && arguments == null ? _toolPreview(tool) : null,
      glyph: activity.glyph,
      hasPrevious: hasPrevious,
      hasNext: hasNext,
      details: () => _ToolDetails(
        tool,
        arguments: arguments,
        name: name == activity.label ? '' : name,
        monospace:
            activity.glyph == ProcessGlyph.terminal ||
            activity.glyph == ProcessGlyph.code,
      ),
    );
  }
}

Object? _rawToolArgs(DshJson tool) =>
    tool['argsRaw'] ?? (tool['call'] as DshJson?)?['argsRaw'];

class _CuaEntry extends StatefulWidget {
  const _CuaEntry(this.entry);
  final _ToolEntry entry;

  @override
  State<_CuaEntry> createState() => _CuaEntryState();
}

class _CuaEntryState extends State<_CuaEntry> {
  final _arguments = _ToolArguments();
  ProcessActivity? _activity;
  Record? _inputs;
  late Widget _row;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final tool = entry.tool;
    final raw = _rawToolArgs(tool);
    final error = tool['error'] as DshJson?;
    final inputs = (
      tool['name'],
      raw,
      tool['kind'],
      tool['isError'],
      error?['code'],
      error?['reason'],
      tool['content'],
      tool['subCalls'],
      entry.hasPrevious,
      entry.hasNext,
    );
    if (inputs == _inputs) return _row;
    _inputs = inputs;
    // Result fragments and detail toggles reuse the dispatch input per callId.
    if (_activity == null || raw != _arguments._raw) {
      _activity = processCuaActivity(_arguments.read(raw));
    }
    return _row = entry._row(tool['name'] as String, _activity!, _arguments);
  }
}

class _ProcessEntry extends StatefulWidget {
  final DshChatNodes? nodes;
  const _ProcessEntry({
    this.nodes,
    required this.title,
    required this.glyph,
    required this.hasPrevious,
    required this.hasNext,
    this.details,
    this.reasoning,
    this.preview,
    this.canTranslate = false,
    this.status,
  });

  final String title;
  final String? preview;
  final ProcessGlyph glyph;
  final _ToolStatus? status;
  bool get running => status == _ToolStatus.running;
  final Widget Function()? details;
  final ValueListenable<DshChatRow?>? reasoning;
  final bool hasPrevious, hasNext, canTranslate;

  @override
  State<_ProcessEntry> createState() => _ProcessEntryState();
}

class _ProcessEntryState extends State<_ProcessEntry>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => _expanded || _translating || _translation != null;
  AppLanguage? _language;
  Object? _translatedWith;
  Object? get _translationKey {
    final key = widget.nodes?.translationKey == null
        ? widget.nodes?.translate
        : widget.nodes!.translationKey!();
    return key == null ? null : (key, _language);
  }

  bool _expanded = false;
  bool _hovered = false;
  bool _focused = false;
  bool _translating = false;
  bool _showTranslation = false;
  String? _translationError;
  List<String>? _translation;
  List<String>? _translatedSource;
  DshChatRow? _paragraphRow;
  List<String> _paragraphs = const [];
  AnimationController? _motion;

  Iterable<String> _reasoningTexts(DshChatRow? row) sync* {
    for (final block in row?.content ?? const []) {
      if (block case {'kind': 'reasoning', 'text': final String text})
        yield text;
    }
  }

  List<String> _settledParagraphs(DshChatRow? row) {
    // Live fragments render their original blocks. Split a settled snapshot
    // once, then reuse those paragraphs when switching back to the original.
    if (!identical(_paragraphRow, row)) {
      _paragraphRow = row;
      _paragraphs = _reasoningTexts(
        row,
      ).expand(companionBubbles).toList(growable: false);
    }
    return _paragraphs;
  }

  bool get _showTranslateAction =>
      _expanded && widget.canTranslate && _translationKey != null;

  // Start once at expansion or the streaming-to-settled boundary. Live row
  // deltas and animation ticks must never translate or split the history.
  void _translateExpanded() {
    final key = _translationKey;
    if (key != _translatedWith) {
      _showTranslation = false;
      _translation = null;
      _translatedSource = null;
      _translationError = null;
    }
    if (_showTranslateAction && !_showTranslation)
      unawaited(_toggleTranslation());
  }

  Future<void> _toggleTranslation() async {
    if (_translating) return;
    if (_showTranslation) {
      setState(() => _showTranslation = false);
      return;
    }
    final key = _translationKey;
    final translate = widget.nodes?.translate;
    if (key == null || translate == null) return;
    if (!mounted || widget.reasoning == null || _translating) return;
    final row = widget.reasoning!;
    final source = _settledParagraphs(row.value);
    if (_translatedWith == key && listEquals(_translatedSource, source)) {
      setState(() => _showTranslation = true);
      return;
    }
    setState(() {
      _translating = true;
      _translationError = null;
    });
    try {
      final translation = await translate(source, AppLanguage.of(context).name);
      if (!mounted || widget.reasoning != row) return;
      if (key != _translationKey) {
        setState(() => _translating = false);
        if (_showTranslateAction) _translateExpanded();
        return;
      }
      setState(() {
        _translating = false;
        if (translation == null || translation.length != source.length) {
          _translationError = '翻译失败，点「翻译」重试';
          return;
        }
        if (!listEquals(source, _settledParagraphs(row.value))) return;
        _translatedWith = key;
        _translatedSource = source;
        _translation = translation;
        _showTranslation = true;
      });
    } on Exception catch (error) {
      if (!mounted || widget.reasoning != row) return;
      setState(() {
        _translating = false;
        _translationError = error is TimeoutException
            ? '翻译超时，点「翻译」重试'
            : '翻译失败，点「翻译」重试';
      });
    }
  }

  void _syncMotion() {
    if (widget.running && !context.reducedMotion) {
      final motion = _motion ??= AnimationController(
        vsync: this,
        duration: const Duration(seconds: 1),
      );
      if (!motion.isAnimating) motion.repeat();
    } else {
      _motion?.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
    final locale = AppLanguage.of(context);
    if (_language != locale) {
      _language = locale;
      if (_expanded &&
          widget.canTranslate &&
          _translatedWith != _translationKey)
        _translateExpanded();
    }
  }

  @override
  void didUpdateWidget(_ProcessEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reasoning != oldWidget.reasoning) {
      _translating = _showTranslation = false;
      _translationError = null;
      _translation = _translatedSource = null;
      _paragraphRow = null;
      _paragraphs = const [];
    }
    if (_expanded && !oldWidget.canTranslate && widget.canTranslate)
      _translateExpanded();
    if (widget.glyph != oldWidget.glyph) _motion?.reset();
    if (widget.glyph != oldWidget.glyph ||
        widget.running != oldWidget.running) {
      _syncMotion();
    }
  }

  @override
  void dispose() {
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final translate = _showTranslateAction;
    final preview = _expanded ? null : widget.preview;
    final title = Text(
      uiLabel(context, widget.title),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: _expanded ? context._processForeground : context._processMuted,
        fontSize: 14,
        fontWeight: _expanded ? FontWeight.w500 : FontWeight.w400,
      ),
    );
    return _ProcessRailRow(
      hasPrevious: widget.hasPrevious,
      hasNext: widget.hasNext && !(_expanded && widget.status != null),
      expanded: _expanded && widget.status == null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              Semantics(
                expanded: _expanded,
                value: widget.status?.label,
                child: InkWell(
                  splashFactory: NoSplash.splashFactory,
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                  onHover: (value) => setState(() => _hovered = value),
                  onFocusChange: (value) => setState(() => _focused = value),
                  onTap: () {
                    setState(() => _expanded = !_expanded);
                    if (_expanded && widget.canTranslate) _translateExpanded();
                    updateKeepAlive();
                  },
                  child: SizedBox(
                    height: _processRowHeight,
                    child: Row(
                      children: [
                        _ProcessStepIcon(
                          widget.glyph,
                          color: _hovered || _focused
                              ? context._processForeground
                              : context._processForeground.withValues(
                                  alpha: .8,
                                ),
                          motion: widget.running && !context.reducedMotion
                              ? _motion
                              : null,
                        ),
                        const SizedBox(width: _processRowGap),
                        if (preview == null)
                          Expanded(child: title)
                        else
                          Expanded(
                            child: Row(
                              children: [
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 116,
                                  ),
                                  child: title,
                                ),
                                Expanded(
                                  child: Text(
                                    ' · $preview',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: context._processMuted,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (widget.status case final status?
                            when status.showInRow)
                          ExcludeSemantics(
                            child: Text(
                              uiLabel(context, status.label),
                              maxLines: 1,
                              style: TextStyle(
                                color: context._processMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        if (translate) const SizedBox(width: 58),
                        SizedBox(
                          width: 28,
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: ExcludeSemantics(
                              child: AnimatedRotation(
                                duration: context.reducedMotion
                                    ? Duration.zero
                                    : const Duration(milliseconds: 220),
                                curve: const Cubic(.22, 1, .36, 1),
                                turns: _expanded ? .5 : 0,
                                child: RpIcon(
                                  'chev_down',
                                  color: context._processSubtle,
                                  size: 16,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (translate)
                PositionedDirectional(
                  end: 32,
                  top: 0,
                  bottom: 0,
                  child: Semantics(
                    label: uiLabel(
                      context,
                      _showTranslation ? '查看原文' : '翻译思考过程',
                    ),
                    button: true,
                    child: InkWell(
                      overlayColor: const WidgetStatePropertyAll(
                        Colors.transparent,
                      ),
                      splashFactory: NoSplash.splashFactory,
                      onTap: _translating ? null : _toggleTranslation,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Center(
                          child: Text(
                            uiLabel(
                              context,
                              _translating
                                  ? '翻译中'
                                  : _showTranslation
                                  ? '原文'
                                  : '翻译',
                            ),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w400,
                              color: _showTranslation
                                  ? context._processForeground
                                  : context._processSubtle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (_expanded)
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: widget.status == null
                    ? _processRailWidth + _processRowGap
                    : 0,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 14),
                child: widget.details?.call() ?? _reasoningDetails(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _reasoningDetails() => _ProcessDetailScroll(
    child: ValueListenableBuilder(
      valueListenable: widget.reasoning!,
      builder: (context, row, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          for (final paragraph
              in _showTranslation
                  ? _translation!
                  : widget.canTranslate
                  ? _settledParagraphs(row)
                  : _reasoningTexts(row))
            SelectableText(
              paragraph,
              style: TextStyle(
                fontSize: 13,
                color: context._processMuted,
                height: 1.68,
              ),
            ),
          if (_translationError case final error?)
            Text(
              uiLabel(context, error),
              style: TextStyle(fontSize: 12, color: context._processMuted),
            ),
        ],
      ),
    ),
  );
}

class _ProcessDetailScroll extends StatefulWidget {
  const _ProcessDetailScroll({required this.child});
  final Widget child;

  @override
  State<_ProcessDetailScroll> createState() => _ProcessDetailScrollState();
}

class _ProcessDetailScrollState extends State<_ProcessDetailScroll> {
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: math.min(168, MediaQuery.sizeOf(context).height * .38),
    ),
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: ScrollbarTheme(
        data: ScrollbarTheme.of(
          context,
        ).copyWith(thumbColor: WidgetStatePropertyAll(context._processScroll)),
        child: Scrollbar(
          controller: _scroll,
          thickness: 2.5,
          radius: const Radius.circular(999),
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            primary: false,
            padding: const EdgeInsetsDirectional.fromSTEB(0, 2, 4, 12),
            child: widget.child,
          ),
        ),
      ),
    ),
  );
}

class _ToolDetails extends StatefulWidget {
  const _ToolDetails(
    this.tool, {
    required this.name,
    required this.monospace,
    this.arguments,
  });

  final _ToolArguments? arguments;

  final DshJson tool;
  final String name;
  final bool monospace;

  @override
  State<_ToolDetails> createState() => _ToolDetailsState();
}

class _ToolDetailsState extends State<_ToolDetails> {
  late String _result = _formatResult();
  late final _toolArgs = _ToolArguments();
  bool _raw = false;
  bool _fullCommand = false;

  String _formatResult() => [
    for (final value in widget.tool['content'] as List? ?? const [])
      switch (value) {
        {'text': final String text} => text,
        {'type': final String type} => type,
        _ => const JsonEncoder.withIndent('  ').convert(value),
      },
  ].join('\n');

  @override
  void didUpdateWidget(_ToolDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.tool['content'], oldWidget.tool['content'])) {
      _result = _formatResult();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tool = widget.tool;
    final raw = _rawToolArgs(tool);
    final args = (widget.arguments ?? _toolArgs).read(raw);
    final error = (tool['error'] as DshJson?)?['reason'];
    final command = args?['cmd'] ?? args?['command'];
    final terminal =
        widget.monospace && command is String && command.isNotEmpty;
    final longCommand =
        terminal &&
        (command.length > 96 || '\n'.allMatches(command).length > 2);
    final running = tool['kind'] != 'tool-result';
    final sections = <(String, String)>[
      if (_raw) ...[
        if (widget.name.isNotEmpty) ('工具', widget.name),
        if (raw is String && raw.isNotEmpty) ('输入', raw),
      ] else if (terminal)
        ('命令', command)
      else if (args != null) ...[
        for (final item in args.entries)
          if (item.value != null && item.value != '')
            (_fieldLabels[item.key] ?? item.key, _displayValue(item.value)),
      ] else if (raw is String && raw.isNotEmpty)
        ('输入', raw),
      if (_result.isNotEmpty) ('结果', _result),
      if (error is String && error.isNotEmpty) ('错误', error),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (widget.name.isNotEmpty || sections.isNotEmpty || running)
          Container(
            margin: const EdgeInsets.only(top: 2, bottom: 10),
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
            decoration: BoxDecoration(
              color: context.dark
                  ? const Color(0xff262629)
                  : const Color(0xfff7f8fa),
              border: Border.all(color: context._processRail, width: .5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        uiLabel(context, running ? '调用中' : '调用结果'),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: context._processMuted,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => setState(() => _raw = !_raw),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 3,
                        ),
                        child: Text(
                          uiLabel(context, _raw ? '返回详情' : '查看原文'),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context._processMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                for (final (label, value) in sections)
                  if (label == '命令' && longCommand && !_raw)
                    _CommandText(
                      command,
                      full: _fullCommand,
                      onToggle: () =>
                          setState(() => _fullCommand = !_fullCommand),
                    )
                  else
                    _ToolValue(
                      label,
                      value,
                      monospace: widget.monospace || _raw,
                    ),
                if (sections.isEmpty && !running)
                  Text(
                    uiLabel(context, '无输出'),
                    style: TextStyle(
                      fontSize: 13,
                      color: context._processMuted,
                    ),
                  ),
              ],
            ),
          ),
        for (final call
            in (tool['subCalls'] as List?)?.whereType<DshJson>() ??
                const <DshJson>[])
          _ToolEntry(call, key: ValueKey(call['callId'])),
      ],
    );
  }
}

const _fieldLabels = {
  'code': '代码',
  'method': '操作',
  'params': '参数',
  'description': '描述',
  'query': '搜索内容',
  'type': '类型',
  'path': '路径',
  'file_path': '文件',
  'workdir': '工作目录',
  'cwd': '工作目录',
  'timeoutMs': '超时（毫秒）',
  'url': '地址',
  'model': '模型',
  'prompt': '提示词',
  'task': '任务',
  'message': '消息',
  'name': '名称',
  'agent_type': '智能体类型',
  'title': '标题',
  'input': '输入',
  'resourceId': '资源编号',
  'size': '尺寸',
  'label': '名称',
  'steps': '步数',
  'baseURL': '接口地址',
  'content': '内容',
};

String _displayValue(Object? value) =>
    value is String ? value : const JsonEncoder.withIndent('  ').convert(value);

VoidCallback? debugOnToolArgumentDecode;

class _ToolArguments {
  Object? _raw;
  DshJson? _decoded;
  // Output fragments may arrive while the input stays identical.
  DshJson? read(Object? raw) {
    if (raw == _raw) return _decoded;
    _raw = raw;
    _decoded = null;
    if (raw is String && raw.length <= 65536) {
      try {
        assert(() {
          debugOnToolArgumentDecode?.call();
          return true;
        }());
        final data = jsonDecode(raw);
        if (data is DshJson) _decoded = data;
      } on FormatException {
        return null;
      }
    }
    return _decoded;
  }
}

class _CommandText extends StatelessWidget {
  const _CommandText(
    this.command, {
    required this.full,
    required this.onToggle,
  });
  final String command;
  final bool full;
  final VoidCallback onToggle;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        uiLabel(context, '命令'),
        style: TextStyle(fontSize: 12, color: context._processMuted),
      ),
      const SizedBox(height: 4),
      if (full)
        _ProcessDetailScroll(
          child: SelectableText(command, style: _toolTextStyle(context, true)),
        )
      else
        Text(
          command,
          style: _toolTextStyle(context, true),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              uiLabel(context, full ? '收起命令' : '展开命令'),
              style: TextStyle(fontSize: 12.5, color: context._processMuted),
            ),
          ),
        ),
      ),
    ],
  );
}

TextStyle _toolTextStyle(BuildContext context, bool mono) => TextStyle(
  fontSize: mono ? 12.5 : 13.5,
  height: 1.5,
  letterSpacing: 0,
  color: context._processForeground,
  fontFamily: mono ? 'monospace' : null,
);

class _ToolValue extends StatelessWidget {
  const _ToolValue(this.label, this.value, {required this.monospace});

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 4,
    children: [
      Text(
        uiLabel(context, label),
        style: TextStyle(fontSize: 12, color: context._processMuted),
      ),
      if (value.length <= 80 && !value.contains('\n'))
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SelectableText(
            value,
            style: _toolTextStyle(context, monospace),
          ),
        )
      else
        _ProcessDetailScroll(
          child: SelectableText(
            value,
            style: _toolTextStyle(context, monospace),
          ),
        ),
    ],
  );
}
