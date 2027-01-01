import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

import 'app_diagnostics.dart';
import 'reply_failure.dart';
import 'chat_attachment.dart';
import 'chat_display.dart';
import 'companion_reply.dart';
import 'dsh_plan.dart';
import 'dsh_remote.dart';
import 'ime_trace.dart';
import 'rich_message.dart' show richCardSelection, richCardTool;

part 'dsh_process.dart';

typedef DshJson = Map<String, Object?>;
typedef DshContextMeter = ({
  int used,
  int capacity,
  int? system,
  int? tools,
  int? messages,
});

DshContextMeter? _readMeter(Object? raw) {
  if (raw case {
    'used': final int used,
    'capacity': final int capacity,
  } when used >= 0 && capacity > 0) {
    final values = raw as Map;
    return (
      used: used,
      capacity: capacity,
      system: values['system'] as int?,
      tools: values['tools'] as int?,
      messages: values['messages'] as int?,
    );
  }
  return null;
}

typedef MessageReaction = ({String emoji, bool live});
typedef DshPendingInput = ({String id, String text, DateTime? time});
typedef DshAttachmentInput = ({
  DshPendingInput input,
  String conversationId,
  String? draftRole,
  List<ChatAttachment> files,
});

DateTime? _decodeMessageTime(Object? value) => switch (value) {
  final int time when time > 0 => DateTime.fromMillisecondsSinceEpoch(
    time,
    isUtc: true,
  ),
  _ => null,
};

/// The Host transmits the output of the official DSH Chat target. Name, order,
/// visibility, payload, grouping and process state come from that target.
class DshChatRow {
  DshChatRow(
    this.wire, {
    this.markdown = const {},
    this.timeOverride,
    this.firstLiveText = false,
    this.newMarkdownDocuments = const {},
  }) : node = wire['node'] as DshJson;

  final DshJson wire;
  final DshJson node;
  final Map<int, List<DshJson>> markdown;
  final DateTime? timeOverride;
  final bool firstLiveText;
  final Set<int> newMarkdownDocuments;
  String get key => node['key'] as String;
  String get kind => node['kind'] as String;
  bool get visible => node['visibility'] == 'visible';
  DshJson get data => node['data'] as DshJson;
  static final _failureTypes = Expando<ReplyFailure>();
  ReplyFailure get failureType => _failureTypes[this] ??= kind == 'turn-max-tokens'
      ? ReplyFailure.limit
      : ReplyFailure.parse("${data['code']} ${data['message']}");
  String? get inputRequestId =>
      (data['source'] as DshJson?)?['rpcId'] as String?;
  int? get turn => data['turn'] as int?;
  int? get processTurn => turn ?? turnLocation?['turn'] as int?;
  DshJson? get turnLocation =>
      (node['location'] as DshJson?)?['turn'] as DshJson?;
  bool get failed => switch (turnLocation?['end']) {
    {'data': {'reason': {'kind': 'error'}}} => true,
    _ => false,
  };
  bool get stopped => switch (turnLocation?['end']) {
    {'data': {'reason': {'kind': 'aborted' || 'interrupted'}}} => true,
    _ => false,
  };
  bool get live => data['status'] == 'running';
  DshJson? get processPresentation => wire['process'] as DshJson?;
  bool get showsAssistantSummary {
    final presentation = processPresentation;
    if (presentation?['turnClosed'] != true) return false;
    final spec = presentation?['spec'] as DshJson? ?? data;
    return presentation?['hasExternalProcess'] == true ||
        spec['inlineReasoning'] == true ||
        wire['processAlwaysOpen'] == true ||
        presentation?['hasInterleavedInput'] == true;
  }

  late final DateTime? messageTime =
      timeOverride ?? _decodeMessageTime(data['time']);

  Iterable<DshJson> get content => switch (data['blocks'] ?? data['content']) {
    final List items => items.whereType<DshJson>(),
    _ => const [],
  };

  late final bool hasMessageText = content.any(
    (block) =>
        (block['kind'] ?? block['type']) == 'text' &&
        block['text'] is String &&
        _nonWhitespace.hasMatch(block['text'] as String),
  );

  late final String text = [
    for (final block in content)
      if (block case {
        'text': final String text,
      } when (block['kind'] ?? block['type']) == 'text')
        text,
  ].join();

  late final List<String> _inputParts = [
    for (final block in content)
      if (block case {'type': 'text', 'text': final String text}) text,
  ];

  String? inputPart(int index) {
    final text = _inputParts.elementAtOrNull(index);
    return index > 0 && text?.startsWith('\n') == true
        ? text!.substring(1)
        : text;
  }

  // Delivery and history reuse the split from the settled step. Streaming
  // fragments never need to split paragraphs.
  List<String>? _companionParagraphs;
  List<String> get companionReplies =>
      _companionParagraphs ??= companionBubbles(text);

  late final List<ChatAttachment> attachments = [
    for (final part in content)
      if (part case {
        'type': 'file' || 'image',
        'attachment': final Map<String, Object?> reference,
      })
        ChatAttachment.saved(reference),
  ];

  late final ({bool hasReasoning, bool thinking}) processBlocks =
      _scanProcess();

  ({bool hasReasoning, bool thinking}) _scanProcess() {
    var hasReasoning = false;
    var thinking = false;
    for (final block in content) {
      final kind = block['kind'];
      if (kind == 'tool-call') thinking = false;
      if (kind != 'reasoning' && !(kind == 'text' && thinking)) continue;
      final text = block['text'];
      if (text is! String || !_nonWhitespace.hasMatch(text)) continue;
      thinking = kind == 'reasoning';
      hasReasoning |= thinking;
    }
    return (hasReasoning: hasReasoning, thinking: thinking);
  }
}

typedef DshFlowEntry = ({String key, bool group, String? part});

DshFlowEntry _readFlowEntry(DshJson entry) => (
  key: entry['key'] as String,
  group: entry['kind'] == 'group',
  part: entry['groupPart'] as String?,
);

/// The wire can close while paragraphs are still being shown. Only notify
/// on the first start and last finish, never per fragment or animation tick.
class ReplyOutput extends ChangeNotifier implements ValueListenable<bool> {
  final _pending = <Object>{};
  bool _scheduled = false;
  bool _disposed = false;

  @override
  bool get value => _pending.isNotEmpty;

  void track(Object owner, bool active) {
    if (_disposed) return;
    final before = value;
    if (active) {
      _pending.add(owner);
    } else {
      _pending.remove(owner);
    }
    if (before == value || _scheduled || !hasListeners) return;
    // A text block can start or unmount during build. Coalesce replacements.
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (!_disposed && before != value) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _pending.clear();
    super.dispose();
  }
}

class DshChatNodes {
  final review = ValueNotifier<DshJson?>(null);
  final runningSubagents = ValueNotifier(0);
  Future<List<String>?> Function(List<String>, String)? translate;
  Object? Function()? translationKey;
  // Ephemeral cues are only delivered to the visible portrait. A history
  // snapshot, reattachment or ordinary widget build must never replay them.
  final _reactions = StreamController<String>.broadcast(sync: true);
  final _badges = <String, ValueNotifier<MessageReaction?>>{};
  ValueListenable<MessageReaction?> messageReaction(String input) =>
      _badges.putIfAbsent(input, () => ValueNotifier(null));

  void _applyBadges(DshJson? patch, {required bool live}) {
    if (!live) {
      for (final entry in _badges.entries) {
        if (patch?.containsKey(entry.key) != true) entry.value.value = null;
      }
    }
    if (patch == null) return;
    for (final entry in patch.entries) {
      final value = entry.value as String?;
      final source = _badges.putIfAbsent(entry.key, () => ValueNotifier(null));
      if (source.value?.emoji == value) continue;
      source.value = value == null ? null : (emoji: value, live: live);
    }
  }

  Stream<String> get portraitReactions => _reactions.stream;
  StreamController<({DshChatRow row, String text, bool append})>? _visibleText;
  Stream<({DshChatRow row, String text, bool append})> get visibleText =>
      (_visibleText ??= StreamController.broadcast(sync: true)).stream;
  final order = ValueNotifier<List<String>>(const []);
  final assistantFlow = ValueNotifier<List<DshFlowEntry>?>(null);
  final _flowGroups = <String, ValueNotifier<DshJson?>>{};
  final state = ValueNotifier<DshJson>(const {});
  final contextMeter = ValueNotifier<DshContextMeter?>(null);
  final plan = PlanProjection();
  final retryWithoutTools = ValueNotifier(false);
  ValueNotifier<bool>? _hasMore;
  ValueListenable<bool> get hasMore => _hasMore ??= ValueNotifier(
    (state.value['facts'] as DshJson?)?['hasMore'] == true,
  );
  ValueNotifier<bool>? _turnOpen;
  ValueListenable<bool> get turnOpen =>
      _turnOpen ??= ValueNotifier(state.value['openTurn'] != null);
  final pendingInputs = ValueNotifier<List<DshPendingInput>>(const []);
  final firstReplyVisible = ValueNotifier(false);
  final _rows = <String, ValueNotifier<DshChatRow?>>{};
  final _userInputs = <String, DshChatRow>{};
  final _turnFailures = <int, DshChatRow>{};
  DshChatRow? turnFailure(int? turn) => _turnFailures[turn];
  final _runningCompactions = <String>{};
  final _attachmentRowKeys = <String, String>{};
  DshPendingInput? outgoingAttachment;
  final _assistantRows = <String, ValueNotifier<DshChatRow?>>{};
  final _assistantSurfaceVisibility = <String, ValueNotifier<bool>>{};
  final _messageClocks = <String, ValueNotifier<DateTime?>>{};
  final _messageTimes = <String, DateTime?>{};
  final _timeChanges = <String>{};
  final _timeIndices = <String, int>{};
  final _timeAnchors = <String>{};
  final _timeListeners = <String, ValueNotifier<bool>>{};
  final replyOutput = ReplyOutput();
  final liveProcess = ValueNotifier<DshTurnProcess?>(null);
  final organizing = ValueNotifier(false);
  final _processes = <int, DshTurnProcess>{};
  final _processChanges = <DshTurnProcess>{};
  void Function(DshChatRow)? onSettledStep;
  void Function(DshChatRow, int, List<String>)? onLiveCompanionBubbles;
  final _companionSteps =
      <({DshChatRow row, int start, List<String>? bubbles})>[];
  final _liveCompanion = <String, CompanionParagraphs>{};
  final _companionBubbles = <String, Map<int, ValueNotifier<String?>>>{};
  List<String>? _timeOrder;
  DshJson? _cursor;
  String? _historyAnchor;
  DateTime? _lastMessageTime;

  DshJson? get cursor => _cursor;
  void requestSnapshot() => _cursor = null;

  void seedHistory(DshJson shipment) {
    if (_cursor != null || state.value.isNotEmpty) return;
    final snapshot = shipment['snapshot'] as DshJson;
    apply({
      ...shipment,
      'snapshot': {
        ...snapshot,
        'facts': {...(snapshot['facts'] as DshJson), 'openState': 'idle'},
      },
    });
    requestSnapshot();
  }

  String? get historyAnchor => _historyAnchor;
  DateTime? get lastMessageTime => _lastMessageTime;
  ValueListenable<DshChatRow?> row(String key) =>
      _rows.putIfAbsent(key, () => ValueNotifier(null));

  DshChatRow? userInput(String requestId) => _userInputs[requestId];
  bool hasRow(String key) => _rows[key]?.value != null;

  String? settledReply(String key) {
    final row = _rows[key]?.value;
    return row == null || row.live || !row.visible || !row.hasMessageText
        ? null
        : row.text;
  }

  // A card marker is only for delivery. Filter the requested text slot, never
  // rescan the transcript or change paragraph indices when a card is unavailable.
  static String? _bubbleText(List<String> bubbles, int index) {
    final text = bubbles.elementAtOrNull(index);
    return text != null && richCardSelection(text) == null ? text : null;
  }

  String? companionReply(String step, int index) {
    final row = _rows[step]?.value;
    if (row == null || row.kind != 'assistant-step') return null;
    final bubbles = row.live ? liveCompanionBubbles(row) : row.companionReplies;
    return _bubbleText(bubbles, index);
  }

  ValueListenable<String?> watchCompanionBubble(String step, int index) =>
      _companionBubbles
          .putIfAbsent(step, () => {})
          .putIfAbsent(index, () => ValueNotifier(companionReply(step, index)));

  List<String> liveCompanionBubbles(DshChatRow row) => _liveCompanion
      .putIfAbsent(row.key, () => _readCompanionParagraphs(row))
      .bubbles;

  DshTurnProcess? process(int? turn) => _processes[turn];

  ValueListenable<DshJson?> flowGroup(String key) =>
      _flowGroups.putIfAbsent(key, () => ValueNotifier(null));

  void _updateAssistantFlow(DshJson change, {bool snapshot = false}) {
    final upserts = (change['groups'] as List? ?? const []).cast<DshJson>();
    if (snapshot) {
      final kept = {for (final group in upserts) group['key']};
      for (final entry in _flowGroups.entries) {
        if (!kept.contains(entry.key)) entry.value.value = null;
      }
    } else {
      for (final key in (change['groupsRemoved'] as List? ?? const [])) {
        _flowGroups[key]?.value = null;
      }
    }
    for (final group in upserts) {
      final key = group['key'] as String;
      _flowGroups.putIfAbsent(key, () => ValueNotifier(null)).value = group;
    }
    if (snapshot || change.containsKey('flow')) {
      final entries = (change['flow'] as List?)
          ?.cast<DshJson>()
          .map(_readFlowEntry)
          .toList(growable: false);
      if (!listEquals(assistantFlow.value, entries))
        assistantFlow.value = entries;
    }
  }

  ValueListenable<DshChatRow?> timelineRow(String key) {
    final source = row(key);
    return source.value?.kind == 'assistant-step'
        ? _assistantRows.putIfAbsent(key, () => ValueNotifier(source.value))
        : source;
  }

  // Detached headings only need the timestamp, never the streamed text.
  ValueListenable<DateTime?> messageClock(String key) =>
      _messageClocks.putIfAbsent(key, () => ValueNotifier(_messageTimes[key]));

  ValueListenable<bool> timeAnchor(String key) => _timeListeners.putIfAbsent(
    key,
    () => ValueNotifier(_timeAnchors.contains(key)),
  );

  ValueListenable<bool> assistantSurfaceVisible(String key) =>
      _assistantSurfaceVisibility.putIfAbsent(
        key,
        () => ValueNotifier(_hasAssistantSurface(_rows[key]?.value)),
      );

  static bool _hasAssistantSurface(DshChatRow? row) =>
      row != null &&
      row.visible &&
      (row.kind == 'turn-process'
          ? row.showsAssistantSummary
          : row.hasMessageText);

  void apply(DshJson shipment) {
    _companionSteps.clear();
    final next = shipment['cursor'] as DshJson;
    DshJson? reaction;
    final snapshot = shipment['snapshot'] as DshJson?;
    if (snapshot != null) {
      final keys = (snapshot['order'] as List).cast<String>();
      final current = keys.toSet();
      for (final key in order.value) {
        if (!current.contains(key)) _removeRow(key);
      }
      // Full payload comparison is for a snapshot or recovery. Live deltas
      // already carry only changed nodes. See the official carrier-loss replay.
      _applyRows(
        snapshot['nodes'] as List,
        snapshot['markdown'] as DshJson?,
        compareRetained: true,
      );
      _applyBadges(snapshot['messageReactions'] as DshJson?, live: false);
      contextMeter.value = _readMeter(snapshot['contextMeter']);
      plan.update(snapshot, snapshot);
      retryWithoutTools.value = snapshot['retryWithoutTools'] == true;
      _updateState(snapshot);
      _updateAssistantFlow(snapshot, snapshot: true);
      _updateOrder(keys);
    } else {
      if (_cursor?['epoch'] != next['epoch'])
        throw const FormatException('Incorrect DSH snapshot epoch');
      var version = _cursor!['version'] as int;
      final changes = (shipment['changes'] as List).cast<DshJson>();
      // Validate continuity before notifying any row.
      for (final change in changes) {
        if (change['version'] != ++version)
          throw const FormatException('Incomplete DSH chat delta');
      }
      if (version != next['version'])
        throw const FormatException('Incomplete DSH chat cursor');
      // Only the last projection in a batch matters. Ordinary text deltas
      // neither parse the meter nor wake the composer or timeline.
      DshJson? measurement, goalPatch, tasksPatch;
      for (final change in changes) {
        if (change['retryWithoutTools'] case final bool retry) {
          retryWithoutTools.value = retry;
        }
        if (change.containsKey('contextMeter')) measurement = change;
        if (change.containsKey('goal')) goalPatch = change;
        if (change.containsKey('todos')) tasksPatch = change;
        for (final key in (change['removed'] as List).cast<String>()) {
          _removeRow(key);
        }
        _applyRows(
          change['upserts'] as List,
          change['markdown'] as DshJson?,
          compareRetained: false,
        );
        _applyBadges(change['messageReactions'] as DshJson?, live: true);
        _updateState(change);
        if (change['reaction'] case final DshJson cue) reaction = cue;
        _updateAssistantFlow(change);
        if (change['order'] case final List keys)
          _updateOrder(keys.cast<String>());
      }
      plan.update(goalPatch, tasksPatch);
      if (measurement != null)
        contextMeter.value = _readMeter(measurement['contextMeter']);
    }
    if (shipment['runningSubagents'] case final int count) {
      runningSubagents.value = count;
    } else if (snapshot != null) {
      runningSubagents.value = 0;
    }
    _updateTimeAnchors();
    for (final process in _processChanges) {
      process._publish();
      // A fragment which leaves the activity unchanged never wakes the header.
      if (process.companionActivity.value.live) {
        liveProcess.value = process;
      } else if (identical(process, liveProcess.value)) {
        liveProcess.value = null;
      }
    }
    _processChanges.clear();
    _cursor = next;
    if (reaction case {'turn': final int turn, 'emotion': final String name}) {
      final latest = state.value['latestTurn'] as DshJson?;
      if (latest?['id'] == turn) _reactions.add(name);
    }
    if (_companionSteps.isNotEmpty) {
      for (final (:row, :start, :bubbles) in _companionSteps) {
        if (bubbles == null) {
          onSettledStep?.call(row);
        } else {
          onLiveCompanionBubbles?.call(row, start, bubbles);
        }
      }
      _companionSteps.clear();
    }
  }

  void _applyRows(
    List values,
    DshJson? markdown, {
    required bool compareRetained,
  }) {
    if (ImeTrace.enabled) {
      ImeTrace.measure(
        'DSH node updates',
        () => _updateRows(values, markdown, compareRetained),
        count: values.length,
      );
    } else {
      _updateRows(values, markdown, compareRetained);
    }
  }

  void _updateRows(List values, DshJson? markdown, bool compareRetained) {
    for (final value in values.cast<DshJson>()) {
      final key = (value['node'] as DshJson)['key'] as String;
      final source = _rows.putIfAbsent(key, () => ValueNotifier(null));
      if (compareRetained &&
          source.value != null &&
          (markdown == null || !markdown.containsKey(key)) &&
          jsonEncode(source.value!.wire) == jsonEncode(value))
        continue;
      final old = compareRetained
          ? const <int, List<DshJson>>{}
          : source.value?.markdown ?? const <int, List<DshJson>>{};
      final patches = markdown?[key] as List?;
      final docs = switch (patches) {
        null => old,
        [] => <int, List<DshJson>>{},
        _ => Map<int, List<DshJson>>.of(old),
      };
      Set<int>? newMarkdownDocuments;
      // The host's official parser retains frozen blocks. Only append or
      // replace the affected text block's parsed tail, keeping prefix identity.
      for (final patch in (patches ?? const []).cast<DshJson>()) {
        final index = patch['index'] as int;
        final retained = patch['retain'] as int;
        final previous = old[index] ?? const <DshJson>[];
        if (retained < 0 || retained > previous.length) {
          throw const FormatException('Incomplete DSH Markdown delta');
        }
        final tail = (patch['blocks'] as List).cast<DshJson>();
        if (retained == 0 && tail.isEmpty) {
          docs.remove(index);
        } else {
          if (!compareRetained && previous.isEmpty) {
            (newMarkdownDocuments ??= {}).add(index);
          }
          final previousTail = {
            for (final block in previous.skip(retained)) block['key']: block,
          };
          docs[index] = [
            ...previous.take(retained),
            for (final block in tail)
              _restoreMarkdown(block, previousTail[block['key']]),
          ];
        }
      }
      final wire = compareRetained ? value : _restoreReply(value, source.value);
      final node = wire['node'] as DshJson;
      final timeOverride = switch (node['kind']) {
        'user' || 'steering' =>
          source.value?.timeOverride ?? _acceptedTime(node['data'] as DshJson),
        'assistant-step' => _messageTimes[key],
        _ => null,
      };
      final data = node['data'] as DshJson;
      final row = DshChatRow(
        wire,
        markdown: docs,
        newMarkdownDocuments: newMarkdownDocuments ?? const {},
        timeOverride: timeOverride,
        firstLiveText:
            !compareRetained &&
            node['kind'] == 'assistant-step' &&
            data['status'] == 'running' &&
            source.value?.hasMessageText != true,
      );
      if (outgoingAttachment case final sent?
          when (row.kind == 'user' || row.kind == 'steering') &&
              row.inputRequestId == sent.id) {
        _attachmentRowKeys[row.key] = 'attachment:${sent.id}';
      }
      _updateProcess(source.value, row);
      final previous = source.value;
      _forgetIndexedRow(previous);
      // A companion group can contain several turns. Index terminal rows
      // once so each batch can show its error without a second history scan.
      if (row.kind == 'turn-error' || row.kind == 'turn-max-tokens') {
        if (row.processTurn case final turn? when row.visible) {
          _turnFailures[turn] = row;
          if (!compareRetained && previous?.kind != row.kind) {
            AppDiagnostics.record('reply', row.failureType.name);
          }
        }
      }
      if (row.kind == 'compaction') {
        if (row.live) {
          _runningCompactions.add(key);
        } else {
          _runningCompactions.remove(key);
        }
        organizing.value = _runningCompactions.isNotEmpty;
      }
      if (row.inputRequestId case final request?
          when row.visible && (row.kind == 'user' || row.kind == 'steering')) {
        _userInputs[request] = row;
      }
      source.value = row;
      if (row.kind == 'assistant-step') {
        _updateCompanionBubbles(row, value, previous);
        // A space receives only the changed visible text. Ignore reasoning and
        // avoid joining the full prefix for each token (space delta test).
        final output = _visibleText;
        if (output != null && output.hasListener && row.visible &&
            (row.live || previous?.live == true)) {
          final parts = previous == null || compareRetained ||
              previous.data['blocks'] is! List || row.data['blocks'] is! List
              ? null : _companionTextSuffix(value, previous);
          if (parts == null) {
            if (row.text != (previous?.text ?? '') && (row.live || !compareRetained)) {
              output.add((row:row,text:row.text,append:false));
            }
          } else if (parts.isNotEmpty) {
            output.add((row:row,text:parts.join(),append:true));
          }
        }
      }
      if (_assistantSurfaceVisibility[key] case final visibility?) {
        visibility.value = _hasAssistantSurface(row);
      }
      if (_assistantRows[key] case final assistant?) {
        // The panel reads the node above. Reasoning fragments do not change
        // the transcript unless the reply text, visibility, or chrome changes.
        final old = assistant.value;
        if (old == null ||
            old.visible != row.visible ||
            old.live != row.live ||
            old.messageTime != row.messageTime ||
            !identical(old.markdown, row.markdown) ||
            old.text != row.text) {
          assistant.value = row;
        }
      }
      _updateMessageTime(key, row);
      if (!firstReplyVisible.value &&
          row.visible &&
          row.kind == 'assistant-step' &&
          row.hasMessageText) {
        firstReplyVisible.value = true;
      }
    }
  }

  void _forgetIndexedRow(DshChatRow? row) {
    if (row != null &&
        (row.kind == 'turn-error' || row.kind == 'turn-max-tokens') &&
        identical(_turnFailures[row.processTurn], row)) {
      _turnFailures.remove(row.processTurn);
    }
    if (row?.inputRequestId case final request?) {
      if (identical(_userInputs[request], row)) _userInputs.remove(request);
    }
  }

  DateTime? _acceptedTime(DshJson data) {
    final requestId = (data['source'] as DshJson?)?['rpcId'];
    if (requestId == null) return null;
    if (requestId == outgoingAttachment?.id) return outgoingAttachment?.time;
    return pendingInputs.value
        .where((input) => input.id == requestId)
        .firstOrNull
        ?.time;
  }

  void _removeRow(String key) {
    final source = _rows[key];
    if (_runningCompactions.remove(key))
      organizing.value = _runningCompactions.isNotEmpty;
    _updateProcess(source?.value, null);
    _forgetIndexedRow(source?.value);
    source?.value = null;
    _assistantRows[key]?.value = null;
    _assistantSurfaceVisibility[key]?.value = false;
    _liveCompanion.remove(key);
    if (_companionBubbles[key] case final bubbles?) {
      for (final bubble in bubbles.values) {
        bubble.value = null;
      }
    }
    _updateMessageTime(key, null);
  }

  void _updateCompanionBubbles(
    DshChatRow row,
    DshJson raw,
    DshChatRow? previous,
  ) {
    final step = row.key;
    final watchers = _companionBubbles[step];
    if (!row.live) {
      final parser = _liveCompanion.remove(step);
      if (parser != null && previous != null) {
        final suffix = _companionTextSuffix(raw, previous);
        if (suffix != null) {
          suffix.forEach(parser.add);
          parser.finish();
          row._companionParagraphs = parser.bubbles;
        }
      }
      if (watchers != null) {
        for (final entry in watchers.entries) {
          entry.value.value = _bubbleText(row.companionReplies, entry.key);
        }
      }
      if (onSettledStep != null && row.hasMessageText) {
        _companionSteps.add((row: row, start: 0, bubbles: null));
      }
      return;
    }
    final existing = _liveCompanion[step];
    if (onLiveCompanionBubbles == null && watchers == null && existing == null)
      return;
    final fragments = existing == null || previous == null
        ? null
        : _companionTextSuffix(raw, previous);
    if (fragments?.isEmpty == true) return;
    final start = fragments == null ? 0 : existing!.bubbles.length;
    final parser = fragments == null
        ? _readCompanionParagraphs(row)
        : existing!;
    if (fragments != null) fragments.forEach(parser.add);
    _liveCompanion[step] = parser;
    if (watchers != null) {
      if (fragments != null) {
        for (var index = start; index < parser.bubbles.length; index++) {
          watchers[index]?.value = _bubbleText(parser.bubbles, index);
        }
      } else {
        for (final entry in watchers.entries) {
          entry.value.value = _bubbleText(parser.bubbles, entry.key);
        }
      }
    }
    if (onLiveCompanionBubbles != null && start < parser.bubbles.length) {
      _companionSteps.add((
        row: row,
        start: start,
        bubbles: parser.bubbles.sublist(start),
      ));
    }
  }

  void _updateProcess(DshChatRow? before, DshChatRow? after) {
    final oldTurn = before == null ? null : _turnProcessId(before);
    final newTurn = after == null ? null : _turnProcessId(after);
    if (oldTurn != null && oldTurn != newTurn) {
      final process = _processes[oldTurn]!;
      if (process._update(before!, null)) _processChanges.add(process);
    }
    if (newTurn != null) {
      final process = _processes.putIfAbsent(
        newTurn,
        () => DshTurnProcess(this, newTurn),
      );
      if (process._update(oldTurn == newTurn ? before : null, after)) {
        _processChanges.add(process);
      }
    }
  }

  void _updateMessageTime(String key, DshChatRow? row) {
    final isMessage =
        row != null &&
        row.visible &&
        switch (row.kind) {
          'user' ||
          'steering' => row.hasMessageText || row.attachments.isNotEmpty,
          'assistant-step' => row.hasMessageText,
          _ => false,
        };
    final wasMessage = _messageTimes.containsKey(key);
    final time = isMessage ? row.messageTime : null;
    if (wasMessage == isMessage && _messageTimes[key] == time) return;
    if (isMessage) {
      _messageTimes[key] = time;
    } else {
      _messageTimes.remove(key);
    }
    _messageClocks[key]?.value = time;
    _timeChanges.add(key);
  }

  void _setTimeAnchor(String key, DateTime? time, DateTime? previous) {
    final show = time != null && startsMessageTimeGroup(time, previous);
    if (show) {
      if (_timeAnchors.add(key)) _timeListeners[key]?.value = true;
    } else {
      if (_timeAnchors.remove(key)) _timeListeners[key]?.value = false;
    }
  }

  void _updateTimeAnchors() {
    final keys = order.value;
    if (identical(_timeOrder, keys) && _timeChanges.isEmpty) return;
    if (!identical(_timeOrder, keys)) {
      _timeOrder = keys;
      _timeIndices.clear();
      DateTime? previous;
      for (final (index, key) in keys.indexed) {
        _timeIndices[key] = index;
        if (!_messageTimes.containsKey(key)) continue;
        final time = _messageTimes[key];
        _setTimeAnchor(key, time, previous);
        previous = time;
      }
      _lastMessageTime = previous;
      for (final key in _timeChanges) {
        if (!_messageTimes.containsKey(key)) _setTimeAnchor(key, null, null);
      }
    } else {
      for (final key in _timeChanges) {
        final index = _timeIndices[key];
        if (index == null) continue;
        var previous = index - 1;
        while (previous >= 0 && !_messageTimes.containsKey(keys[previous])) {
          previous--;
        }
        final time = _messageTimes[key];
        final earlierTime = previous < 0 ? null : _messageTimes[keys[previous]];
        _setTimeAnchor(key, time, earlierTime);
        var next = index + 1;
        while (next < keys.length && !_messageTimes.containsKey(keys[next])) {
          next++;
        }
        final last = _messageTimes.containsKey(key) ? time : earlierTime;
        if (next < keys.length) {
          _setTimeAnchor(keys[next], _messageTimes[keys[next]], last);
        } else {
          _lastMessageTime = last;
        }
      }
    }
    _timeChanges.clear();
  }

  void _updateOrder(List<String> next) {
    if (listEquals(order.value, next)) return;
    // An internal turn node can arrive before the user's durable message.
    // It occupies no space and must not become the origin of both slivers:
    // the user's bubble would then be inserted into the backwards sliver.
    if (!next.contains(_historyAnchor)) {
      _historyAnchor = next.where((key) {
        final row = _rows[key]?.value;
        return row != null &&
            row.visible &&
            (row.kind == 'user' ||
                row.kind == 'steering' ||
                row.kind == 'assistant-step' && row.hasMessageText);
      }).firstOrNull;
    }
    order.value = List.unmodifiable(next);
  }

  void _updateState(DshJson patch) {
    const fields = ['facts', 'openTurn', 'latestTurn'];
    if (!fields.any(patch.containsKey)) return;
    state.value = {
      ...state.value,
      for (final field in fields)
        if (patch.containsKey(field)) field: patch[field],
    };
    if (patch.containsKey('facts')) {
      _hasMore?.value = (patch['facts'] as DshJson?)?['hasMore'] == true;
    }
    if (patch.containsKey('openTurn'))
      _turnOpen?.value = patch['openTurn'] != null;
    if (patch['facts'] case {'pendingSubmissions': final List submissions}) {
      // Session facts can also change during live output. Only an actual echo
      // enters the timeline's structural update path.
      if (submissions.isEmpty && pendingInputs.value.isEmpty) return;
      final visible = [
        for (final submission in submissions)
          if (submission case {
            'requestId': final String id,
            'text': final String text,
            'placement': 'transcript' || 'steering',
          })
            (
              id: id,
              text: text,
              time: _decodeMessageTime((submission as DshJson)['time']),
            ),
      ];
      if (!listEquals(pendingInputs.value, visible))
        pendingInputs.value = visible;
    } else if (patch.containsKey('facts') && pendingInputs.value.isNotEmpty) {
      pendingInputs.value = const [];
    }
  }

  void dispose() {
    _reactions.close();
    _visibleText?.close();
    for (final source in _badges.values) {
      source.dispose();
    }
    order.dispose();
    contextMeter.dispose();
    plan.dispose();
    retryWithoutTools.dispose();
    _hasMore?.dispose();
    state.dispose();
    _turnOpen?.dispose();
    pendingInputs.dispose();
    firstReplyVisible.dispose();
    assistantFlow.dispose();
    for (final group in _flowGroups.values) {
      group.dispose();
    }
    for (final listener in _timeListeners.values) {
      listener.dispose();
    }
    for (final value in _rows.values) {
      value.dispose();
    }
    for (final value in _assistantRows.values) {
      value.dispose();
    }
    for (final value in _assistantSurfaceVisibility.values) {
      value.dispose();
    }
    for (final step in _companionBubbles.values) {
      for (final value in step.values) {
        value.dispose();
      }
    }
    replyOutput.dispose();
    review.dispose();
    runningSubagents.dispose();
    liveProcess.dispose();
    organizing.dispose();
    for (final process in _processes.values) {
      process._dispose();
    }
  }
}

CompanionParagraphs _readCompanionParagraphs(DshChatRow row) {
  final parser = CompanionParagraphs();
  for (final block in row.content) {
    if (block case {
      'text': final String text,
    } when (block['kind'] ?? block['type']) == 'text') {
      parser.add(text);
    }
  }
  return parser;
}

List<String>? _companionTextSuffix(DshJson raw, DshChatRow previous) {
  final node = raw['node'] as DshJson;
  final wire = (node['data'] as DshJson)['blocks'] as List;
  final before = previous.data['blocks'] as List;
  List<String>? appended;
  for (var index = 0; index < wire.length || index < before.length; index++) {
    final old = index < before.length ? before[index] as DshJson : null;
    final next = index < wire.length ? wire[index] as DshJson : null;
    final prior = (old?['kind'] ?? old?['type']) == 'text'
        ? old!['text'] as String? ?? ''
        : '';
    final value = (next?['kind'] ?? next?['type']) == 'text'
        ? next!['text'] ?? ''
        : '';
    if (prior.isNotEmpty && appended != null) return null;
    if (value case {'append': final String suffix}) {
      if (suffix.isNotEmpty) (appended ??= []).add(suffix);
    } else if (value is String && value != prior) {
      if (prior.isNotEmpty) return null;
      if (value.isNotEmpty) (appended ??= []).add(value);
    }
  }
  return appended ?? const [];
}

DshJson _restoreText(DshJson incoming, String field, DshJson? previous) {
  if (incoming[field] case {
    'retain': final int retained,
    'append': final String suffix,
  }) {
    final prefix = previous?[field];
    if (prefix is! String || prefix.length != retained) {
      throw const FormatException('Incorrect DSH text delta base');
    }
    return {...incoming, field: suffix.isEmpty ? prefix : '$prefix$suffix'};
  }
  return incoming;
}

DshJson _restoreReply(DshJson wire, DshChatRow? previous) {
  final node = wire['node'] as DshJson;
  if (node['kind'] != 'assistant-step') return wire;
  final data = node['data'] as DshJson;
  final blocks = (data['blocks'] as List).cast<DshJson>();
  final old = previous?.data['blocks'] as List? ?? const [];
  List<DshJson>? restored;
  for (final (index, block) in blocks.indexed) {
    if (block['text'] is! Map) continue;
    (restored ??= blocks.toList())[index] = _restoreText(
      block,
      'text',
      index < old.length ? old[index] as DshJson : null,
    );
  }
  if (restored == null) return wire;
  return {
    ...wire,
    'node': {
      ...node,
      'data': {...data, 'blocks': restored},
    },
  };
}

DshJson _restoreMarkdown(DshJson block, DshJson? previous) {
  final restored = _restoreText(block, 'value', previous);
  if (block['children'] case final List values) {
    final children = values.cast<DshJson>();
    final old = previous?['children'] as List? ?? const [];
    List<DshJson>? patched;
    for (final (index, child) in children.indexed) {
      final decoded = _restoreMarkdown(
        child,
        index < old.length ? old[index] as DshJson : null,
      );
      if (!identical(child, decoded))
        (patched ??= children.toList())[index] = decoded;
    }
    if (patched != null) return {...restored, 'children': patched};
  }
  return restored;
}

class DshChat {
  static const reconnecting = 'DSH 正在重连…';
  DshChat(
    this.remote,
    this.sessionId, {
    DshChatNodes? history,
    this.hostGeneration,
  }) : nodes = history ?? DshChatNodes() {
    nodes.translationKey = () => remote.translationKey;
    nodes.translate = (parts, locale) =>
        remote.translateReasoning(sessionId, parts, locale);
  }

  final DshRemote remote;
  final ValueListenable<int>? hostGeneration;
  final String sessionId;
  final DshChatNodes nodes;
  final status = ValueNotifier<String?>(null);
  final messageActions = ValueNotifier(false);
  ValueNotifier<DshJson?> get review => nodes.review;
  Future<DshJson> Function(DshChat, DshJson)? readCreator;
  final _inputIdentities = <String, ({String row, String turn})>{};
  String? replacedInput;
  bool _disposed = false;
  bool _started = false;
  Object? _failure;
  final _closed = Completer<void>();

  void start({bool prepareDraft = false}) {
    if (_started || _disposed) return;
    _started = true;
    unawaited(_follow(prepareDraft));
  }

  Future<void> _follow(bool prepareDraft) async {
    var retries = 0;
    var generation = remote.pollReset;
    while (!_disposed) {
      final reset = remote.pollReset;
      final resumed = !identical(generation, reset);
      generation = reset;
      if (resumed) retries = 0;
      final cursor = nodes.cursor;
      try {
        final pending = remote.readChat(
          sessionId,
          cursor,
          prepareDraft: prepareDraft,
          waitForChange: !resumed && retries == 0,
        );
        final draftRead = prepareDraft;
        prepareDraft = false;
        final update = await pending;
        if (_disposed) return;
        if (!identical(reset, remote.pollReset)) continue;
        messageActions.value = update['messageActions'] == true;
        if (update.containsKey('review')) {
          final pending = update['review'] as DshJson?;
          if (pending != null &&
              pending['kind'] == 'creator' &&
              pending['read'] == true) {
            review.value = null;
            final result =
                await readCreator?.call(this, pending) ??
                {'status': 'unavailable'};
            if (_disposed) return;
            try {
              await remote.finishCreator(
                sessionId,
                pending['id'] as String,
                result,
              );
            } on DshRemoteError catch (error) {
              if (error.code != 'relink/stale-review') rethrow;
            }
          } else if (review.value?['id'] != pending?['id']) {
            review.value = pending;
          }
        }
        if (traceDsh) {
          developer.Timeline.timeSync(
            'Relink/DSH apply',
            () => nodes.apply(update),
          );
        } else {
          nodes.apply(update);
        }
        if (traceDsh && draftRead) {
          developer.Timeline.instantSync('Relink/DSH draft follow ready');
        }
        status.value = null;
        if (traceDsh && resumed) {
          debugPrintSynchronously('Relink/DSH_RESUME chat ready');
        }
        retries = 0;
      } catch (error) {
        if (_disposed) return;
        if (!identical(reset, remote.pollReset)) continue;
        if (error is FormatException && cursor != null) {
          nodes.requestSnapshot();
          continue;
        }
        final retry = isDshTransportError(error);
        if (!retry) _failure = error;
        status.value = retry
            ? reconnecting
            : (error is DshRemoteError ? error.message : 'DSH 会话同步失败');
        if (!retry) return;
        await Future.any([_closed.future, waitForDshRetry(reset, retries++)]);
      }
    }
  }

  Future<void> send(
    String text, {
    Map<String, String>? roleContext,
    bool work = false,
    List<String> receipts = const [],
    String? requestId,
    DshModelSelection? modelSelection,
    DshChatModelParameters modelParameters = const {},
  }) => remote.sendChat(
    sessionId,
    text,
    roleContext: roleContext,
    work: work,
    receipts: receipts,
    requestId: requestId,
    modelSelection: modelSelection,
    modelParameters: modelParameters,
  );
  Future<
    ({DshChat chat, DshChatRow input, int previousTurn, int? previousInputs})?
  >
  restartInput(
    DshChatRow input, {
    Map<String, String>? roleContext,
    Map<String, Object>? companion,
    required bool Function() isCurrent,
    String? replacement,
    bool work = false,
    List<Object>? attachments,
    DshModelSelection? modelSelection,
    DshChatModelParameters modelParameters = const {},
  }) async {
    final seq = input.data['seq'];
    if (input.kind != 'user' || seq is! int || !isCurrent()) return null;
    final changed = await remote.restartMessage(
      sessionId,
      seq,
      replacement,
      roleContext: roleContext,
      companion: companion,
      work: work,
      attachments: attachments,
      modelSelection: modelSelection,
      modelParameters: modelParameters,
    );
    if (!isCurrent()) return null;
    final next = DshChat(
      remote,
      changed.sessionId,
      hostGeneration: hostGeneration,
    )..start();
    var handedOff = false;
    try {
      final accepted = await next.waitForInput(changed.requestId);
      if (!isCurrent()) return null;
      next.retainInputIdentity(accepted, this, input);
      handedOff = true;
      return (
        chat: next,
        input: accepted,
        previousTurn: changed.previousTurn,
        previousInputs: changed.previousInputs,
      );
    } finally {
      if (!handedOff) next.dispose();
    }
  }

  Future<void> stop() => remote.stopChat(sessionId);
  final olderRequest = ValueNotifier<Future<void>?>(null);

  Future<void> older() {
    final pending = olderRequest.value;
    if (pending != null) return pending;
    if (!nodes.hasMore.value) return Future.value();
    final request = _loadOlder().whenComplete(() {
      if (!_disposed) olderRequest.value = null;
    });
    olderRequest.value = request;
    return request;
  }

  Future<void> _loadOlder() async {
    const timeout = Duration(seconds: 15);
    final first = nodes.order.value.firstOrNull;
    final previousFacts = nodes.state.value['facts'];
    final clock = Stopwatch()..start();
    await remote.loadOlderChat(sessionId).timeout(timeout);
    // The RPC can finish before the read stream publishes the page. A new
    // reply at the tail must not release the in-flight history request.
    final result = await _waitFor(
      (state) =>
          nodes.order.value.firstOrNull != first ||
          (state['facts'] as DshJson?)?['hasMore'] != true ||
          !identical(previousFacts, state['facts']) &&
              (state['facts'] as DshJson?)?['historyLoadStatus'] == 'error',
      also: nodes.order,
      timeout: timeout - clock.elapsed,
    );
    if (result['facts'] case {'hasMore': true, 'historyLoadStatus': 'error'}) {
      throw const DshRemoteError('history', '暂时无法读取完整对话');
    }
  }

  String timelineRowKey(String key) =>
      _inputIdentities[key]?.row ?? nodes._attachmentRowKeys[key] ?? key;

  String timelineInputKey(DshChatRow row) =>
      _inputIdentities[row.key]?.turn ?? row.inputRequestId ?? row.key;

  void retainInputIdentity(DshChatRow input, DshChat source, DshChatRow prior) {
    replacedInput = prior.key;
    _inputIdentities.addAll(source._inputIdentities);
    _inputIdentities.remove(prior.key);
    _inputIdentities[input.key] = (
      row: source.timelineRowKey(prior.key),
      turn: source.timelineInputKey(prior),
    );
  }

  Future<DshChatRow> waitForInput(String requestId) async {
    DshChatRow? input;
    await waitFor((state) {
      if ((state['facts'] as DshJson?)?['openState'] != 'open') return false;
      input = nodes.userInput(requestId);
      return input != null;
    }, also: nodes.order);
    return input!;
  }

  // A turn may run for many minutes. The existing state subscription and
  // reconnect loop own its lifetime, without a timer per progress update.
  Future<DshJson> waitForTurn(int previous, {int? acceptedTurn}) => _waitFor(
    (state) => switch (state['latestTurn']) {
      {'id': final int turn, 'status': 'closed'} =>
        acceptedTurn == null ? turn > previous : turn == acceptedTurn,
      _ => false,
    },
  );

  Future<DshJson> waitFor(bool Function(DshJson) test, {Listenable? also}) =>
      _waitFor(test, also: also, timeout: const Duration(seconds: 120));

  Future<DshJson> _waitFor(
    bool Function(DshJson) test, {
    Listenable? also,
    Duration? timeout,
  }) async {
    final ready = Completer<DshJson>();
    void interrupted() {
      if (!ready.isCompleted) {
        ready.completeError(
          const DshRemoteError('host-exited', '本机服务已退出，本次生成中断'),
        );
      }
    }

    void check() {
      if (ready.isCompleted) return;
      final current = nodes.state.value;
      if (_failure case final failure?) {
        ready.completeError(failure);
      } else if (current['facts'] case {
        'openError': {
          'code': final String code,
          'message': final String message,
        },
      }) {
        ready.completeError(DshRemoteError(code, message));
      } else if (test(current)) {
        ready.complete(current);
      }
    }

    if (_disposed) throw const DshRemoteError('connection', 'DSH 会话已关闭');
    nodes.state.addListener(check);
    hostGeneration?.addListener(interrupted);
    status.addListener(check);
    also?.addListener(check);
    check();
    try {
      final result = Future.any([
        ready.future,
        _closed.future.then<DshJson>(
          (_) => throw const DshRemoteError('connection', 'DSH 会话已关闭'),
        ),
      ]);
      return await (timeout == null ? result : result.timeout(timeout));
    } finally {
      nodes.state.removeListener(check);
      hostGeneration?.removeListener(interrupted);
      status.removeListener(check);
      also?.removeListener(check);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _closed.complete();
    status.dispose();
    olderRequest.dispose();
    messageActions.dispose();
    nodes.dispose();
  }
}
