part of 'dsh_chat.dart';

final _nonWhitespace = RegExp(r'\S');

int? _turnProcessId(DshChatRow row) => switch (row.kind) {
  'turn-process' || 'assistant-step' || 'tool-call' => row.processTurn,
  _ => null,
};

typedef DshProcessSummary = ({
  String? activeKey,
  String? activeTool,
  bool waiting,
  int? startedAt,
  int? stoppedAt,
  int steps,
  String? outcome,
});

typedef DshCompanionActivity = ({
  bool live,
  bool thinking,
  bool hasReply,
  String? tool,
  String? label,
});

typedef _ProcessMember = ({
  num anchor,
  bool tool,
  bool active,
  String? name,
  String? label,
});

String? richCardToolTitle(DshJson root) => _richCardToolStatus(root)?.name;

({String name, String? pending})? _richCardToolStatus(DshJson root) {
  if (root['kind'] != 'tool-result' ||
      root['name'] != richCardTool ||
      root['isError'] == true)
    return null;
  for (final part in (root['content'] as List? ?? const [])) {
    if (part case {
      'type': 'text',
      'text': final String text,
    } when text.length <= 512 && text.startsWith('{')) {
      try {
        final output = jsonDecode(text);
        if (output case {
          'templateName': final String name,
        } when name.isNotEmpty && name.length <= 32) {
          final pending = output['pendingStatus'];
          return (
            name: name,
            pending:
                pending is String && pending.isNotEmpty && pending.length <= 48
                ? pending
                : null,
          );
        }
      } on FormatException {
        continue;
      }
    }
  }
  return null;
}

class DshTurnProcess {
  DshTurnProcess(this.nodes, this.turn);

  final DshChatNodes nodes;
  final int turn;
  ValueListenable<DshChatRow?> row(String key) => nodes.row(key);
  final _summary = ValueNotifier<DshProcessSummary>((
    activeKey: null,
    activeTool: null,
    waiting: false,
    startedAt: null,
    stoppedAt: null,
    steps: 0,
    outcome: null,
  ));
  final _entries = ValueNotifier<List<String>>(const []);
  final _hasContent = ValueNotifier(false);
  final _companionActivity = ValueNotifier<DshCompanionActivity>((
    live: false,
    thinking: false,
    hasReply: false,
    tool: null,
    label: null,
  ));
  final _members = <String, _ProcessMember>{};
  final _active = <String, _ProcessMember>{};
  var _control = (
    closed: false,
    start: null as int?,
    end: null as int?,
    steps: 0,
    outcome: null as String?,
  );
  int? _pausedAt;
  var _tools = 0;
  var _replySteps = 0;
  var _streamingSteps = 0;
  var _orderDirty = false;

  bool get hasReplyText => _replySteps > 0;
  ValueListenable<DshProcessSummary> get summary => _summary;
  ValueListenable<List<String>> get entries => _entries;
  ValueListenable<bool> get hasContent => _hasContent;
  ValueListenable<DshCompanionActivity> get companionActivity =>
      _companionActivity;

  bool _update(DshChatRow? previous, DshChatRow? next) {
    final kind = (next ?? previous!).kind;
    if (kind == 'turn-process') {
      final location = next?.turnLocation;
      final end = location?['end'] as DshJson?;
      final reason =
          ((end?['data'] as DshJson?)?['reason'] as DshJson?)?['kind'];
      final control = (
        closed:
            location?['status'] == 'closed' ||
            (next?.wire['process'] as DshJson?)?['turnClosed'] == true,
        start: (location?['start'] as DshJson?)?['time'] as int?,
        end: end?['time'] as int?,
        steps:
            (next?.data['toolCallCount'] as int? ?? 0) +
            (next?.data['subagentCount'] as int? ?? 0),
        outcome: switch (reason) {
          'aborted' || 'interrupted' => '已停止',
          'error' => '处理中断',
          _ => null,
        },
      );
      if (control == _control) return false;
      _control = control;
      return true;
    }
    final key = (next ?? previous!).key;
    final old = _members[key];
    final member = _member(next);
    // Only the first visible text in a step changes the portrait. Reuse the
    // cached text flag and keep later fragments off the notification path.
    final hadReply =
        previous?.kind == 'assistant-step' &&
        previous!.visible &&
        previous.hasMessageText;
    final hasReply =
        next?.kind == 'assistant-step' && next!.visible && next.hasMessageText;
    if (hadReply != hasReply) _replySteps += hasReply ? 1 : -1;
    final wasStreaming = hadReply && previous.live;
    final streaming = hasReply && next.live;
    if (wasStreaming != streaming) _streamingSteps += streaming ? 1 : -1;
    if (old == member) {
      return !_control.closed &&
          (wasStreaming != streaming ||
              hadReply != hasReply && _control.start != null);
    }
    if (old?.tool == true) _tools--;
    if (member?.tool == true) _tools++;
    if (member == null) {
      _members.remove(key);
    } else {
      _members[key] = member;
    }
    if (member?.active == true) {
      _active[key] = member!;
    } else {
      _active.remove(key);
    }
    _orderDirty |= old?.anchor != member?.anchor;
    return true;
  }

  _ProcessMember? _member(DshChatRow? row) {
    if (row == null || !row.visible) return null;
    final anchor = row.node['anchorSeq'] as num? ?? 0;
    if (row.data['root'] case final DshJson root when row.kind == 'tool-call') {
      final call = root['call'] as DshJson?;
      final name = root['name'] as String? ?? call?['name'] as String? ?? '';
      final status = _richCardToolStatus(root);
      return (
        anchor: anchor,
        tool: true,
        active: root['kind'] != 'tool-result',
        name: name,
        label: status?.pending,
      );
    }
    if (row.kind == 'assistant-step' && row.processBlocks.hasReasoning) {
      return (
        anchor: anchor,
        tool: false,
        active: row.live && row.processBlocks.thinking,
        name: null,
        label: null,
      );
    }
    return null;
  }

  void _publish() {
    // Fragments keep their entry order and update the open panel's row.
    // Only entry insertion, removal, or a changed anchor requires sorting.
    if (_orderDirty) {
      final ordered = _members.keys.toList()
        ..sort((a, b) => _members[a]!.anchor.compareTo(_members[b]!.anchor));
      if (!listEquals(ordered, _entries.value)) {
        _entries.value = List.unmodifiable(ordered);
      }
      _orderDirty = false;
    }
    MapEntry<String, _ProcessMember>? current;
    if (!_control.closed) {
      for (final entry in _active.entries) {
        if (current == null ||
            entry.value.tool && !current.value.tool ||
            entry.value.tool == current.value.tool &&
                entry.value.anchor >= current.value.anchor) {
          current = entry;
        }
      }
    }
    final open = _control.start != null && !_control.closed;
    final streaming = !_control.closed && _streamingSteps > 0;
    // A finished tool can leave a long gap before the next model chunk.
    // Use the turn boundary and cached counts, never scan past messages.
    final waiting =
        open && current == null && _members.isNotEmpty && !hasReplyText;
    if (current != null || waiting) {
      _pausedAt = null;
    } else if (_summary.value.activeKey != null || _summary.value.waiting) {
      _pausedAt = DateTime.now().millisecondsSinceEpoch;
    }
    _summary.value = (
      waiting: waiting,
      activeKey: current?.key,
      activeTool: current?.value.name,
      startedAt: _control.start,
      stoppedAt: _control.end ?? _pausedAt,
      steps: _tools > _control.steps ? _tools : _control.steps,
      outcome: _control.outcome,
    );
    // The same call also lists templates. Until it returns an actual card
    // caption it contributes nothing to the portrait's normal turn state.
    final portrait = current?.value.name == richCardTool ? null : current;
    // The latest card result supplies the portrait label only while the turn
    // is open. Reading the ordered tail avoids scanning history on each step.
    final pending =
        open && !streaming && current == null && _entries.value.isNotEmpty
        ? _members[_entries.value.last]?.label
        : null;
    _companionActivity.value = (
      live: open || portrait != null || streaming,
      thinking: portrait?.value.tool == false,
      hasReply: hasReplyText,
      tool: pending != null ? richCardTool : portrait?.value.name,
      label: pending,
    );
    _hasContent.value = _members.isNotEmpty;
  }

  void _dispose() {
    _summary.dispose();
    _hasContent.dispose();
    _companionActivity.dispose();
    _entries.dispose();
  }
}
