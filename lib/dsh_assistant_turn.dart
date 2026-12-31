part of 'dsh_timeline.dart';

typedef _AssistantTurnLayout = ({
  String key,
  int turn,
  String? control,
  bool showsControl,
  List<DshFlowEntry> entries,
});

typedef _AssistantBubbleLayout = ({
  String key,
  List<_AssistantTurnLayout> parts,
  Set<ValueListenable<bool>> surfaces,
});

Iterable<String> _assistantGroupKeys(DshJson? group) =>
    (group?['members'] as List? ?? const []).cast<DshJson>().map(
      (member) => member['key'] as String,
    );

Map<String, _AssistantBubbleLayout> _groupAssistantFlow(
  DshChatNodes nodes,
  List<DshFlowEntry> flow,
  Map<int, String> companionTurns,
) {
  final byNode = <String, _AssistantBubbleLayout>{};
  final controls = <int, String>{};
  for (final entry in flow) {
    if (entry.group) continue;
    final row = nodes.row(entry.key).value;
    if (row?.kind == 'turn-process' && row?.processTurn != null) {
      controls[row!.processTurn!] = entry.key;
    }
  }
  final segmentCounts = <int, int>{};
  final entries = <DshFlowEntry>[];
  final keys = <String>{};
  int? active;
  _AssistantBubbleLayout? precedingBubble;
  DshFlowEntry? precedingTail;
  bool continuesBubble = false;
  void flush() {
    final turn = active;
    if (turn == null || keys.isEmpty) return;
    final segment = segmentCounts.update(
      turn,
      (count) => count + 1,
      ifAbsent: () => 0,
    );
    final control = controls[turn];
    final layout = (
      key: 'dsh-assistant-turn:$turn:$segment',
      turn: turn,
      control: control,
      showsControl: keys.contains(control),
      entries: List<DshFlowEntry>.of(entries),
    );
    final previous = continuesBubble ? precedingBubble : null;
    final bubble =
        previous ??
        (
          key: layout.key,
          parts: <_AssistantTurnLayout>[],
          surfaces: <ValueListenable<bool>>{},
        );
    if (precedingTail case final tail? when previous != null) {
      byNode[tail.key] = bubble;
      if (nodes.row(tail.key).value?.data['closing'] != null) {
        previous.parts.last.entries.add(tail);
      }
    }
    bubble.parts.add(layout);
    const visible = AlwaysStoppedAnimation(true);
    if (!bubble.surfaces.contains(visible)) {
      if (control != null && layout.showsControl) {
        bubble.surfaces.add(nodes.assistantSurfaceVisible(control));
        if (nodes.process(turn) case final process?) {
          bubble.surfaces.add(process.hasContent);
        }
      }
      // Resolve the surfaces on order/flow changes. A streamed text delta can
      // only change its node's visibility flag, and only when it has text.
      for (final entry in entries) {
        final row = entry.group ? null : nodes.row(entry.key).value;
        if (row?.kind == 'assistant-step') {
          bubble.surfaces.add(nodes.assistantSurfaceVisible(entry.key));
        } else if (entry.group ||
            row?.kind == 'turn-trigger' ||
            row?.data['root'] is DshJson) {
          bubble.surfaces
            ..clear()
            ..add(visible);
          break;
        }
      }
    }
    for (final key in keys) {
      byNode[key] = bubble;
    }
    entries.clear();
    keys.clear();
    active = null;
    precedingBubble = bubble;
    precedingTail = null;
    continuesBubble = false;
  }

  for (final entry in flow) {
    final group = entry.group ? nodes.flowGroup(entry.key).value : null;
    final row = entry.group ? null : nodes.row(entry.key).value;
    if (row?.kind == 'compaction') continue;
    if (group != null && group['members'] is List) {
      final members = _assistantGroupKeys(group);
      if (members.isNotEmpty &&
          members.every((key) => nodes.row(key).value?.kind == 'compaction')) {
        continue;
      }
    }
    final turn = entry.group
        ? ((group?['data'] as DshJson?)?['turn'] as int?)
        : row?.processTurn;
    // DSH puts a subagent wakeup in the current exchange's input group.
    // Keep that exchange together on structural updates; text deltas bypass it.
    final subagentWakeup =
        row?.kind == 'turn-trigger' &&
        row?.node['groupTree'] == 'input' &&
        (row?.data['source'] as DshJson?)?['kind'] == 'subagent-settled';
    final surface =
        entry.group ||
        (row?.visible == true &&
            switch (row!.kind) {
              'turn-process' || 'assistant-step' => true,
              'turn-trigger' => subagentWakeup,
              'user' || 'steering' => false,
              _ => !const {
                'exchange',
                'input',
                'turn',
              }.contains(row.node['groupTree']),
            });
    final belongsToAssistant =
        surface && turn != null && !companionTurns.containsKey(turn);
    if (!belongsToAssistant || active != turn) flush();
    if (!belongsToAssistant) {
      if (row?.kind == 'turn-tail' &&
          turn != null &&
          turn == precedingBubble?.parts.last.turn) {
        precedingTail = entry;
      } else if (row?.visible == true || entry.group) {
        precedingBubble = null;
        precedingTail = null;
      }
      continue;
    }
    if (active == null) {
      continuesBubble = subagentWakeup && precedingTail != null;
    }
    active = turn;
    if (row?.kind != 'turn-process') entries.add(entry);
    if (entry.group) {
      keys.addAll(_assistantGroupKeys(group));
    } else {
      keys.add(entry.key);
    }
  }
  flush();
  return byNode;
}

class _DshAssistantTrigger extends StatelessWidget {
  const _DshAssistantTrigger(this.row, {super.key, this.embedded = false});

  final DshChatRow row;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final trigger = row.wire['trigger'] as DshJson?;
    final title = trigger?['label'] as String?;
    if (title == null || title.isEmpty) return const SizedBox.shrink();
    final icon = switch (trigger?['icon']) {
      'subagent' || 'team' || 'agent' => Icons.group_outlined,
      'schedule' => Icons.schedule_outlined,
      _ => Icons.play_arrow_outlined,
    };
    final caption = Text(
      title,
      style: TextStyle(fontSize: 12.5, color: context.secondaryText),
    );
    final padding = EdgeInsets.only(bottom: embedded ? 0 : 8);
    if (trigger?['compact'] == true) {
      return Padding(padding: padding, child: caption);
    }
    return Padding(
      padding: padding,
      child: InkWell(
        onTap: () => showDshProcessSheet(
          context,
          (context) => ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              if (trigger?['explanation'] case final String explanation
                  when explanation.isNotEmpty)
                Text(
                  uiLabel(context, explanation),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: context.secondaryText,
                  ),
                ),
              if (row.hasMessageText)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableMessage(
                    child: Text(row.text, style: const TextStyle(fontSize: 13)),
                  ),
                ),
            ],
          ),
          title: title,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Row(
            spacing: 8,
            children: [
              Icon(icon, size: 15, color: context.secondaryText),
              Expanded(child: caption),
              Icon(Icons.chevron_right, size: 14, color: context.subtle),
            ],
          ),
        ),
      ),
    );
  }
}

class _DshAssistantTurn extends StatefulWidget {
  const _DshAssistantTurn({
    super.key,
    this.atTimelineEnd = false,
    this.companion = false,
    required this.turn,
    required this.nodes,
    required this.role,
    required this.display,
    this.rolePhoto,
    this.showHeading = false,
    this.embedded = false,
    this.continuations = const [],
    this.surfaces,
    this.voiceOutput,
    this.voiceRemote,
    this.voiceSession,
    this.onQuote,
    this.onRetry,
    this.replyMenu,
    this.failureToolbar = false,
  });

  final _AssistantTurnLayout turn;
  final DshChatNodes nodes;
  final ChatRole role;
  final ValueListenable<RolePhoto?>? rolePhoto;
  final ChatDisplay display;
  final bool showHeading, embedded, companion, atTimelineEnd;
  final List<_AssistantTurnLayout> continuations;
  final Set<ValueListenable<bool>>? surfaces;
  final VoiceOutput? voiceOutput;
  final DshRemote? voiceRemote;
  final String? voiceSession;
  final ValueChanged<String>? onQuote;
  final VoidCallback? onRetry;
  final ReplyMenu? replyMenu;
  final bool failureToolbar;

  @override
  State<_DshAssistantTurn> createState() => _DshAssistantTurnState();
}

class _DshAssistantTurnState extends State<_DshAssistantTurn> {
  late Widget _content = _subscribe();
  GlobalKey? _liveBody;
  bool _wasOpen = false;
  ({double start, double end})? _collapse;

  // Only on the open-to-closed transition. Read the existing line positions
  // before removing the prefix, without remeasuring Markdown as it streams.
  ({double start, double end})? _prepareFold(int answer, num processStart) {
    final body = _liveBody?.currentContext;
    if (body == null) return null;
    final column = body.widget as Column;
    final render = body.findRenderObject() as RenderFlex;
    if (!render.hasSize || column.children.length < 2) return null;
    var child = render.firstChild;
    for (final piece in column.children) {
      if (child == null || piece is! _AssistantResponse) return null;
      if (piece.source.value?.data['step'] == answer) {
        final height = (child.parentData! as FlexParentData).offset.dy;
        if (height <= 0 || !child.hasSize || child.size.isEmpty) return null;
        final viewport = RenderAbstractViewport.of(render);
        final top = child.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (top - height >= viewport.paintBounds.bottom) return null;
        final moved = top < viewport.paintBounds.bottom
            ? MessageTimeline.prepareReplyFold(body, height)
            : 0.0;
        if (moved >= height || context.reducedMotion) return null;
        return (start: moved, end: height);
      }
      final seq = piece.source.value?.node['anchorSeq'] as num?;
      if (seq == null || seq < processStart) return null;
      child = render.childAfter(child);
    }
    return null;
  }

  void _finishFold() {
    setState(() {
      _collapse = null;
      _content = _subscribe();
    });
  }

  bool _sameLayout(_AssistantTurnLayout a, _AssistantTurnLayout b) =>
      a.key == b.key &&
      a.control == b.control &&
      a.showsControl == b.showsControl &&
      listEquals(a.entries, b.entries);

  @override
  void didUpdateWidget(_DshAssistantTurn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nodes != oldWidget.nodes ||
        widget.turn.key != oldWidget.turn.key) {
      _wasOpen = false;
      _collapse = null;
      _liveBody = null;
    }
    if (widget.nodes != oldWidget.nodes ||
        widget.display != oldWidget.display ||
        widget.companion != oldWidget.companion ||
        widget.role != oldWidget.role ||
        widget.rolePhoto != oldWidget.rolePhoto ||
        widget.voiceOutput != oldWidget.voiceOutput ||
        widget.voiceRemote != oldWidget.voiceRemote ||
        widget.voiceSession != oldWidget.voiceSession ||
        (widget.onQuote == null) != (oldWidget.onQuote == null) ||
        (widget.onRetry == null) != (oldWidget.onRetry == null) ||
        (widget.replyMenu == null) != (oldWidget.replyMenu == null) ||
        widget.showHeading != oldWidget.showHeading ||
        widget.embedded != oldWidget.embedded ||
        widget.atTimelineEnd != oldWidget.atTimelineEnd ||
        !setEquals(widget.surfaces, oldWidget.surfaces) ||
        !_sameLayout(widget.turn, oldWidget.turn) ||
        widget.continuations.length != oldWidget.continuations.length ||
        widget.continuations.indexed.any(
          (part) => !_sameLayout(part.$2, oldWidget.continuations[part.$1]),
        )) {
      _content = _subscribe();
    }
  }

  @override
  Widget build(BuildContext context) => _content;

  Widget _subscribe() {
    final key = widget.turn.control;
    final following = [
      for (final part in widget.continuations)
        _DshAssistantTurn(
          key: ValueKey((part.key, 'continuation')),
          turn: part,
          companion: widget.companion,
          nodes: widget.nodes,
          role: widget.role,
          display: widget.display,
          voiceOutput: widget.voiceOutput,
          voiceRemote: widget.voiceRemote,
          voiceSession: widget.voiceSession,
          embedded: true,
        ),
    ];
    final control = key == null ? null : widget.nodes.row(key);
    final signals = <Listenable>{
      ?control,
      ...?widget.surfaces,
      if (widget.nodes.process(widget.turn.turn) case final process?)
        process.hasContent,
      for (final entry in widget.turn.entries)
        if (!entry.group &&
            widget.nodes.row(entry.key).value?.kind == 'assistant-step')
          widget.nodes.assistantSurfaceVisible(entry.key),
    };
    return ListenableBuilder(
      listenable: Listenable.merge(signals),
      builder: (context, _) {
        final surfaces = widget.surfaces;
        if (surfaces != null && !surfaces.any((s) => s.value)) {
          return const SizedBox.shrink();
        }
        return _buildTurn(context, control?.value, following);
      },
    );
  }

  Widget _buildTurn(
    BuildContext context,
    DshChatRow? control,
    List<Widget> following,
  ) {
    final presentation = control?.processPresentation;
    final spec = presentation?['spec'] as DshJson? ?? control?.data;
    final closed = presentation?['turnClosed'] == true;
    final interleaved = presentation?['hasInterleavedInput'] == true;
    final answer = spec?['answerStep'] as int? ?? 0;
    final alwaysOpen =
        control?.wire['processAlwaysOpen'] == true || interleaved;
    final nodes = widget.nodes;
    final process = nodes.process(widget.turn.turn);
    final showSummary =
        widget.turn.showsControl &&
        process != null &&
        (control?.showsAssistantSummary == true ||
            process.hasContent.value ||
            widget.turn.entries.any((entry) => entry.group));
    final canFold =
        closed &&
        !alwaysOpen &&
        answer > 0 &&
        showSummary &&
        widget.turn.entries.reversed.any((entry) {
          if (entry.group || entry.part == 'reasoning') return false;
          final row = nodes.row(entry.key).value;
          return row != null &&
              row.kind == 'assistant-step' &&
              row.data['step'] == answer &&
              row.visible &&
              row.hasMessageText;
        });
    if (!canFold) {
      _collapse = null;
    } else if (_wasOpen) {
      _collapse = _prepareFold(answer, spec?['processStartSeq'] as num? ?? 0);
    }
    _wasOpen = !closed && control != null;
    if (_wasOpen) _liveBody ??= GlobalKey();
    final details = <DshFlowEntry>[];
    final pieces = <Widget>[];
    var wakeupIndex = 0;
    DateTime? time;
    Widget? timeAnchor;
    for (final entry in widget.turn.entries) {
      if (entry.group) {
        if (showSummary) {
          details.add(entry);
        } else {
          pieces.add(
            DshInlineProcessGroup(
              key: ValueKey(entry.key),
              group: nodes.flowGroup(entry.key),
              onTap: () => showDshAssistantProcess(context, nodes, [entry]),
            ),
          );
        }
        continue;
      }
      final row = widget.nodes.row(entry.key).value;
      if (row == null) continue;
      if (row.kind == 'model-retry') {
        details.add(entry);
        continue;
      }
      if (row.kind == 'turn-trigger') {
        pieces.insert(
          wakeupIndex++,
          _DshAssistantTrigger(row, key: ValueKey(entry.key), embedded: true),
        );
        continue;
      }
      if (row.kind == 'turn-tail') {
        if (widget.companion) continue;
        pieces.add(
          _DshRow(
            row,
            companion: widget.companion,
            key: ValueKey(entry.key),
            display: widget.display,
            role: widget.role,
            voiceOutput: widget.voiceOutput,
            voiceRemote: widget.voiceRemote,
            voiceSession: widget.voiceSession,
            embedded: true,
          ),
        );
        continue;
      }
      final response = row.kind == 'assistant-step';
      final isAnswer =
          response && row.data['step'] == answer && entry.part != 'reasoning';
      final anchor = row.node['anchorSeq'] as num?;
      final processMember =
          !const {
            'exchange',
            'input',
            'turn',
          }.contains(row.node['groupTree']) &&
          anchor != null &&
          anchor >= (spec?['processStartSeq'] as num? ?? 0) &&
          (anchor < (spec?['answerAnchorSeq'] as num? ?? double.infinity) ||
              (entry.part == 'reasoning' && row.data['step'] == answer));
      if (showSummary && !isAnswer) {
        if (response && entry.part != 'reasoning') {
          if (canFold && processMember && row.hasMessageText) {
            details.add((key: entry.key, group: false, part: 'response'));
            if (_collapse == null) continue;
          }
        } else if (entry.part == 'reasoning' ||
            row.kind == 'tool-call' ||
            (canFold && processMember)) {
          details.add(entry);
          continue;
        }
      }
      if (!response) {
        if (widget.companion && showSummary) {
          details.add(entry);
          continue;
        }
        pieces.add(
          DshInlineProcessMember(
            nodes: widget.nodes,
            key: ValueKey(entry.key),
            row: widget.nodes.row(entry.key),
          ),
        );
        continue;
      }
      if (!widget.embedded &&
          row.messageTime != null &&
          (time == null || isAnswer)) {
        time = row.messageTime;
        if (widget.display.timeMode == MessageTimeMode.smart) {
          timeAnchor = ValueListenableBuilder(
            valueListenable: widget.nodes.timeAnchor(entry.key),
            child: MessageTimeAnchor(time!, companion: widget.companion),
            builder: (_, visible, child) =>
                visible ? child! : const SizedBox.shrink(),
          );
        }
      }
      if (!row.hasMessageText || entry.part == 'reasoning') continue;
      pieces.add(
        _AssistantResponse(
          key: ValueKey(entry.key),
          companion: widget.companion,
          source: widget.nodes.timelineRow(entry.key),
          display: widget.display,
          role: widget.role,
        ),
      );
    }
    // History can contain native assistant turns even after a mode change.
    // Keep the same process and body, selecting chrome from the current mode.
    final disclosure = showSummary && !widget.companion
        ? DshAssistantProcessDisclosure(
            key: const ValueKey('dsh-assistant-process-disclosure'),
            process: process,
            inline: widget.display.bubbles,
            onTap: () {
              if (!closed || details.isEmpty) {
                showDshTurnProcess(context, process);
                return;
              }
              final role = widget.role;
              final display = widget.display.copyWith(
                fontSize: 13.8,
                lineHeight: 1.66,
                bubbles: false,
              );
              showDshAssistantProcess(
                context,
                nodes,
                details,
                process: process,
                response: (row, text) => _DshRow(
                  row,
                  embedded: true,
                  stageText: text,
                  display: display,
                  role: role,
                ),
              );
            },
          )
        : null;
    if (widget.embedded && disclosure != null) {
      pieces.insert(wakeupIndex, disclosure);
    }
    pieces.addAll(following);
    if (pieces.isEmpty &&
        disclosure == null &&
        !(widget.companion && showSummary && process.hasContent.value)) {
      return const SizedBox.shrink();
    }
    Widget body = Column(
      key: _liveBody,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: pieces,
    );
    if (_collapse case final collapse?) {
      body = TweenAnimationBuilder<double>(
        tween: Tween(begin: collapse.start, end: collapse.end),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOutCubic,
        onEnd: _finishFold,
        child: body,
        builder: (_, removed, child) => ClipRect(
          child: _FoldPrefix(removed: removed, child: child!),
        ),
      );
    }
    if (widget.companion && showSummary) body = _TraceBubble(process, body);
    if (widget.embedded) return body;
    // Resolve visible text only on long press. Token updates stay inside
    // each _AssistantResponse, including when several steps share a bubble.
    String readText() => [
      for (final piece in pieces.whereType<_AssistantResponse>())
        if (piece.source.value case final row? when row.visible) row.text,
      for (final part in widget.continuations)
        for (final entry in part.entries)
          if (!entry.group && entry.part != 'reasoning')
            if (widget.nodes.timelineRow(entry.key).value case final row?
                when row.visible &&
                    row.kind == 'assistant-step' &&
                    row.hasMessageText)
              row.text,
    ].join('\n\n');
    final frame = MessageFrame(
      menu:
          widget.onQuote == null &&
              widget.onRetry == null &&
              widget.replyMenu == null &&
              widget.display.replyToolbar
          ? null
          : MessageMenu(
              readText,
              quote: widget.onQuote == null
                  ? null
                  : (text) => widget.onQuote?.call(text),
              reply: widget.replyMenu,
              readAloud: !widget.companion && !widget.display.replyToolbar
                  ? _readingMenu(
                      widget.voiceOutput,
                      widget.voiceRemote,
                      widget.voiceSession,
                      widget.role,
                      widget.continuations.lastOrNull?.turn ?? widget.turn.turn,
                    )
                  : null,
              retry: widget.onRetry == null
                  ? null
                  : () => widget.onRetry?.call(),
            ),
      companion: widget.companion,
      display: widget.display,
      role: widget.role,
      rolePhoto: widget.rolePhoto,
      user: false,
      showHeading: widget.showHeading,
      time: time,
      timeAnchor: timeAnchor,
      actions: widget.failureToolbar
          ? MessageReplyActions(reply: widget.replyMenu, retry: widget.onRetry)
          : null,
      process: disclosure,
      hasBody: pieces.isNotEmpty || (widget.companion && showSummary),
      body: body,
    );
    if (widget.companion) return companionWidth(frame);
    return Padding(
      padding: EdgeInsets.only(bottom: widget.atTimelineEnd ? 0 : 4),
      child: frame,
    );
  }
}

class _AssistantResponse extends StatelessWidget {
  const _AssistantResponse({
    super.key,
    this.companion = false,
    required this.source,
    required this.display,
    required this.role,
  });

  final ValueListenable<DshChatRow?> source;
  final bool companion;
  final ChatDisplay display;
  final ChatRole role;

  // A text delta repaints its own reply, including when several replies
  // share one bubble. Keep the boundary when that reply settles.
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ValueListenableBuilder(
      valueListenable: source,
      builder: (_, row, _) => row == null || !row.visible
          ? const SizedBox.shrink()
          : _DshRow(
              row,
              display: display,
              role: role,
              embedded: true,
              companion: companion,
            ),
    ),
  );
}

// When the list cannot compensate, clip only the outgoing prefix. The same
// reply stays mounted and its lines are not measured on each animation tick.
class _FoldPrefix extends SingleChildRenderObjectWidget {
  const _FoldPrefix({required this.removed, required super.child});
  final double removed;

  @override
  _RenderFoldPrefix createRenderObject(BuildContext context) =>
      _RenderFoldPrefix(removed);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFoldPrefix renderObject,
  ) {
    renderObject.removed = removed;
  }
}

class _RenderFoldPrefix extends RenderShiftedBox {
  _RenderFoldPrefix(this._removed) : super(null);

  double _removed;
  set removed(double value) {
    if (_removed == value) return;
    _removed = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final box = child!..layout(constraints, parentUsesSize: true);
    size = constraints.constrain(
      Size(box.size.width, box.size.height - _removed),
    );
    (box.parentData! as BoxParentData).offset = Offset(0, -_removed);
  }
}
