import 'app_language.dart';
import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, setEquals;
import 'package:flutter/rendering.dart'
    show
        OverflowBoxFit,
        RenderFlex,
        FlexParentData,
        RenderShiftedBox,
        BoxParentData,
        RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'chat_failure_ui.dart';
import 'reply_failure.dart';
import 'package:material_ui/material_ui.dart' hide MenuAnchor;

import 'chat_attachment.dart';
import 'file_bubble.dart';
import 'controls.dart';
import 'chat_display.dart';
import 'chat_state.dart' show ChatState, Message, ReplyMode;
import 'message_choices.dart';
import 'model_key_card.dart';
import 'prompt_form_card.dart';
import 'composer_attachments.dart';
import 'message_frame.dart';
import 'message_menu.dart';
import 'message_quote.dart';
import 'role_catalog.dart';
import 'role_photo.dart';
import 'dsh_chat.dart';
import 'dsh_markdown.dart';
import 'dsh_process_ui.dart';
import 'dsh_remote.dart';
import 'message_timeline.dart';
import 'reply_waiting.dart';
import 'streaming_reply_text.dart';
import 'chat_voice_bubble.dart';
import 'sticker_widgets.dart';
import 'rich_message.dart' show ChoiceKind, RichCardAction;
import 'space_bubble.dart';
import 'rich_message_html.dart' show prepareRichHtmlRenderer;
import 'rich_message_widgets.dart';
import 'voice_output.dart';
import 'companion_chrome.dart';
import 'voice_output_widgets.dart';

part 'dsh_assistant_turn.dart';

ReadMenuBuilder? _readingMenu(
  VoiceOutput? output,
  DshRemote? remote,
  String? session,
  ChatRole role,
  Object key,
) {
  if (output == null ||
      remote == null ||
      session == null ||
      !VoiceOutput.supportsPlayback) {
    return null;
  }
  return (context, text) => VoiceReadAloudButton(
    output,
    remote,
    role.voiceOutput,
    '$session:$key',
    text,
    selection: role.accountVoice,
    playbackRate: role.voicePlaybackRate,
  ).menuAction(context);
}

// Only copy diagnostic codes, never a provider's raw prompt, URL or API key.
String _failureDetails(DshChatRow row, ReplyFailure failure) {
  final code = row.data['code'];
  final status = RegExp(
    r'\b[45]\d{2}\b',
  ).firstMatch('${row.data['message']}')?.group(0);
  return [
    '错误类型 · ${failure.name}',
    if (code is String && RegExp(r'^[A-Za-z0-9_]{1,40}$').hasMatch(code))
      '错误代码 · $code',
    if (status != null) 'HTTP · $status',
    if (row.processTurn case final turn?) '对话轮次 · $turn',
  ].join('\n');
}

class DshTimeline extends StatefulWidget {
  const DshTimeline({
    super.key,
    required this.chat,
    this.coldHistory,
    this.initialInput,
    this.opening,
    this.openingMenu,
    this.attachmentInput,
    this.retryingTurn,
    this.showNewTurn = false,
    this.replyBusy = false,
    this.readingInset = 0,
    this.topGap = MessageTimeline.defaultTopGap,
    this.bottomUnderlay = 0,
    this.bottomGap = MessageTimeline.defaultBottomGap,
    this.onTailEnd,
    this.display = const ChatDisplay(),
    this.companionDisplay,
    this.layout,
    this.role = previewRole,
    this.choiceChat,
    this.onCloudSignIn,
    this.hasDraft,
    this.voiceOutput,
    this.rolePhoto,
    this.userText,
    this.onEdit,
    this.replyMenu,
    this.onRetry,
    this.turnFooter,
    this.companionMessages = const [],
    this.failures = const {},
    this.onDismissFailure,
    this.onResend,

    this.readCompanionHistory = false,
    this.onQuote,
    this.onDeleteVoice,
    this.companionDelivery,
    this.latestOnly = false,
  });

  final DshChat? chat;
  final DshChatNodes? coldHistory;
  final DshPendingInput? initialInput;
  final String? opening;
  final ReplyMenu? openingMenu;
  final DshAttachmentInput? attachmentInput;
  final String? retryingTurn;
  final bool showNewTurn, replyBusy;
  final double readingInset;
  final double topGap;
  final double bottomUnderlay;
  final double bottomGap;
  final ValueChanged<MessageTailEnd?>? onTailEnd;
  final ChatDisplay display;
  final ValueListenable<ChatDisplay>? companionDisplay;
  final ReplyMode? layout;
  final ChatRole role;
  final ChatState? choiceChat;
  final Future<bool?> Function(BuildContext, bool)? onCloudSignIn;
  final bool Function()? hasDraft;
  final VoiceOutput? voiceOutput;
  final ValueListenable<RolePhoto?>? rolePhoto;
  final String Function(String)? userText;
  final void Function(DshChatRow input, int? part)? onEdit;
  final ValueChanged<DshChatRow>? onRetry;
  final ReplyMenu Function(DshChatRow, Message?)? replyMenu;
  final Widget Function(int turn, String text)? turnFooter;
  final List<Message> companionMessages;
  final Map<String, ReplyFailure?> failures;
  final ValueChanged<String>? onDismissFailure, onResend;

  final bool readCompanionHistory;
  final ValueChanged<MessageQuote>? onQuote;
  final ValueChanged<Message>? onDeleteVoice;
  final ({String request, List<Message> bubbles})? companionDelivery;
  final bool latestOnly;

  @override
  State<DshTimeline> createState() => _DshTimelineState();
}

// Only later rows of this reply listen. Storage, streaming, other turns
// and the rest of the timeline never wait for a platform view.
class _CardArrival extends ValueNotifier<bool> {
  _CardArrival(this._remove) : super(false) {
    // A lazy sliver may never mount a distant card. Its summary is readable
    // even if the renderer never answers.
    _deadline = Timer(const Duration(seconds: 4), present);
  }
  final VoidCallback _remove;
  Timer? _deadline;

  void present() {
    if (_deadline == null) return;
    _deadline!.cancel();
    _deadline = null;
    _remove();
    value = true;
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _deadline = null;
    super.dispose();
  }
}

class _DshTimelineState extends State<DshTimeline> {
  static final _readings =
      Expando<({String key, double top, double scrollTop})>();

  late Listenable _structure = _listenToStructure();
  List<String>? _indexedOrder;
  List<DshFlowEntry>? _indexedAssistantFlow;
  List<Message>? _indexedMessages;
  ({String request, List<Message> bubbles})? _indexedDelivery;
  ({List<String> order, String? liveRequest, List<Message> messages})?
  _companionHistory;
  final _companionRows = <String, Message>{};
  final _traceTurns = <String, int>{};
  final _replyParts = <String, List<Message>>{};
  final _mediaEnds = <String, String>{};
  final _arrivingBubbles = <String>{};
  final _arrivingCards = <String, _CardArrival>{};
  final _afterCard = <String, ValueListenable<bool>>{};

  void _clearArrivals() {
    for (final card in _arrivingCards.values) {
      card.dispose();
    }
    _arrivingCards.clear();
  }

  @override
  void dispose() {
    _clearArrivals();
    super.dispose();
  }

  final _companionInputs = <String>{};
  final _userOutbox = <DshPendingInput>[];
  final _companionsWithTime = <String>{};
  final _companionsContinuing = <String>{};
  final _reactionTargets = <String>{};
  Map<String, int> _positions = const {};
  final _observedInputs = <String>{};
  final _afterProcess = <String>{};
  final _headedRows = <String>{};
  final _headingRows = <String, List<String>>{};
  final _headingSignals = <String, List<ValueListenable<bool>>>{};
  final _terminalHeadings = <String>{};
  final _items = <({String key, bool heading})>[];
  final _assistantBubbles = <String, _AssistantBubbleLayout>{};
  String? _latestInput;
  int? _latestGroupStart;
  String? _historyPivot;
  bool _placedHistory = false;
  String? _latestEditable, _lastTail;
  final _tailText = <String, String>{};
  final _inputsByTurn = <int, DshChatRow>{};
  final _failedProcesses = <int, String>{};
  final _inputsByTail = <String, DshChatRow>{};
  final _tailByInput = <String, String>{};

  ReplyMenu? _menuFor(DshChatRow input, Message? message) {
    final menu = widget.replyMenu?.call(input, message);
    if (menu == null) return null;
    // DSH already aggregates every step on the turn tail. Resolve only on
    // tap so media, split bubbles and historical replies use their own turn.
    return ReplyMenu(
      menu.apply,
      readUsage: () {
        final tail = _tailByInput[input.key];
        if (tail == null) return null;
        return _nodes?.row(tail).value?.data['tokenUsage'] as DshJson?;
      },
    );
  }

  final _replyTimes = <String, DateTime>{};
  final _failureTypes = Expando<ReplyFailure>();
  final _failures =
      <String, ({String request, ReplyFailure failure, DshChatRow? row})>{};

  bool get _busy =>
      widget.replyBusy || widget.showNewTurn || widget.retryingTurn != null;

  DshChatNodes? get _nodes => widget.chat?.nodes ?? widget.coldHistory;

  Listenable _listenToStructure() => Listenable.merge([
    _nodes?.order,
    _nodes?.hasMore,
    _nodes?.pendingInputs,
    _nodes?.firstReplyVisible,
    _nodes?.retryWithoutTools,
    _nodes?.assistantFlow,
    widget.chat?.messageActions,
  ]);

  @override
  void didUpdateWidget(DshTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.layout != oldWidget.layout ||
        widget.failures != oldWidget.failures) {
      _indexedOrder = null;
    }
    if (!identical(oldWidget.chat, widget.chat) ||
        !identical(oldWidget.coldHistory, widget.coldHistory)) {
      final previousNodes = oldWidget.chat?.nodes ?? oldWidget.coldHistory;
      if (!identical(previousNodes, _nodes)) {
        _indexedOrder = null;
        _companionHistory = null;
        _clearArrivals();
        _indexedMessages = null;
      }
      _structure = _listenToStructure();
    }
    if (oldWidget.latestOnly && !widget.latestOnly) unawaited(_older());
  }

  void _indexOrder(List<String> order) {
    // A streamed node update keeps the same order. Build this index only for
    // inserts, removal or a changed snapshot, including loaded older history.
    final messages = widget.companionMessages;
    final delivery = widget.companionDelivery;
    final flow = _nodes?.assistantFlow.value;
    if (identical(_indexedOrder, order) &&
        identical(_indexedMessages, messages) &&
        _indexedDelivery == delivery &&
        identical(_indexedAssistantFlow, flow))
      return;
    _indexedOrder = order;
    final arrivals =
        _indexedMessages != null && !identical(_indexedMessages, messages);
    _afterCard.clear();
    _indexedMessages = messages;
    _indexedDelivery = delivery;
    _indexedAssistantFlow = flow;
    _positions = {};
    _observedInputs.clear();
    _afterProcess.clear();
    _headedRows.clear();
    _headingRows.clear();
    _headingSignals.clear();
    _terminalHeadings.clear();
    _items.clear();
    _traceTurns.clear();
    _replyParts.clear();
    _mediaEnds.clear();
    _arrivingBubbles.clear();
    _assistantBubbles.clear();
    _latestInput = null;
    _latestGroupStart = null;
    _latestEditable = null;
    _lastTail = null;
    _tailText.clear();
    _inputsByTurn.clear();
    _failedProcesses.clear();
    _inputsByTail.clear();
    _tailByInput.clear();
    _replyTimes.clear();
    _failures.clear();
    _companionInputs.clear();
    _userOutbox.clear();
    _companionsWithTime.clear();
    _companionsContinuing.clear();
    final groups = <String, List<Message>>{};
    final turnGroups = <int, String>{};
    final inputGroups = <String, String>{};
    final lastBatchInputs = <String, Message>{};
    final markedBatches = <String>{};
    final turnsByBatch = <String, int>{};
    final nodes = _nodes;
    final companionHistory = widget.readCompanionHistory && nodes != null
        ? _readCompanionHistory(nodes, order, delivery?.request)
        : const <Message>[];
    final allMessages = widget.readCompanionHistory
        ? messages
              .followedBy(companionHistory)
              .followedBy(delivery?.bubbles ?? const <Message>[])
        : messages;
    // Resolve deletions alongside the existing structural index. Streaming
    // deltas never rescan messages or the turn history.
    Set<int>? deletedTurns;
    for (final message in allMessages) {
      if (message.stoppedReplyDeleted) {
        final input = nodes?.userInput(message.id);
        if (input?.processTurn case final int turn when input!.stopped) {
          (deletedTurns ??= {}).add(turn);
        }
      }
      if (message.voice?.hidden == true) continue;
      final group = message.presentationGroup;
      if (group == null) {
        if (message.user && message.pending && message.inputPart == null) {
          _userOutbox.add((
            id: message.id,
            text: message.text,
            time: message.sentAt,
          ));
        }
        continue;
      }
      if (message.user) {
        final request = message.batch ?? message.id;
        inputGroups[request] = group;
        _companionInputs.add(request);
        if (message.batch case final batch?
            when message.companionGroup != null) {
          lastBatchInputs[batch] = message;
        }
      }
      if (message.processTurn case final turn?) {
        turnGroups[turn] = group;
        if (message.batch case final batch?) {
          markedBatches.add(batch);
          turnsByBatch[batch] = turn;
        }
      }
      if (message.inputPart != null &&
          nodes?.userInput(message.batch ?? message.id) == null)
        continue;
      if (message.companionBubble case final bubble?
          when message.voice == null &&
              message.stickerId == null &&
              message.richMessage == null &&
              nodes?.hasRow(bubble.step) != true)
        continue;
      if (message.processTurn case final turn?
          when nodes?.process(turn) == null)
        continue;
      if (arrivals &&
          message.processTurn == null &&
          !_companionRows.containsKey(message.id))
        _arrivingBubbles.add(message.id);
      if (message.richMessage case final card?) {
        // Detect new cards on the existing index pass, never on a scroll
        // or IME frame. History already has its final presentation order.
        if (card.isTemplate &&
            arrivals &&
            !message.user &&
            !_companionRows.containsKey(message.id)) {
          final id = message.id;
          _arrivingCards.putIfAbsent(
            id,
            () => _CardArrival(() => _arrivingCards.remove(id)),
          );
        }
        if (card.isTemplate &&
            (card.action != RichCardAction.coDraw ||
                card.templateId != 'draw')) {
          prepareRichHtmlRenderer(context);
        }
      }
      (groups[group] ??= []).add(message);
    }
    _companionRows.clear();
    _reactionTargets.clear();
    final recoveredMarkers = <String, Message>{};
    for (final entry in lastBatchInputs.entries) {
      final batch = entry.key;
      if (markedBatches.contains(batch)) continue;
      final turn = nodes?.userInput(batch)?.processTurn;
      if (turn == null || turnGroups.containsKey(turn)) continue;
      final input = entry.value;
      final group = input.companionGroup!;
      turnGroups[turn] = group;
      turnsByBatch[batch] = turn;
      recoveredMarkers[input.id] = Message(
        'companion-process:$batch',
        '',
        user: false,
        companionGroup: group,
        processTurn: turn,
        batch: batch,
      );
    }

    // Resolve one failure per request on the structural pass. A local failure
    // may precede the server terminal row, even for a grouped companion turn.
    void addFailure(String request, [DshChatRow? row]) {
      final key = 'failure:$request';
      if (_failures.containsKey(key)) return;
      final local = widget.failures[request];
      if (local == null &&
          (row == null || widget.failures.containsKey(request)))
        return;
      final failure = row == null
          ? local!
          : _failureTypes[row] ??= row.kind == 'turn-max-tokens'
                ? ReplyFailure.limit
                : ReplyFailure.parse(
                    "${row.data['code']} ${row.data['message']}",
                  );
      _positions[key] = _items.length;
      _items.add((key: key, heading: false));
      _failures[key] = (request: request, failure: failure, row: row);
    }

    final assistantLayout = _historyUsesAssistantLayout;
    void addCompanionRow(Message row, Message? next) {
      _positions[row.id] = _items.length;
      if (row.user && row.richMessage != null && row.companionGroup == null) {
        _positions[_cardInputKey(row)] = _items.length;
      }
      if (row.processTurn case final turn?) {
        if (!assistantLayout) return;
        // Bind the marker to the first delivered body on the structural pass.
        // Tool updates then touch only the disclosure, never the history index.
        if (next != null &&
            !next.user &&
            next.processTurn == null &&
            next.batch == row.batch) {
          _traceTurns[next.id] = turn;
          return;
        }
      }
      _items.add((key: row.id, heading: false));
      _companionRows[row.id] = row;
      if (row.user &&
          (row.batch == null ||
              next?.user != true ||
              next?.batch != row.batch)) {
        _reactionTargets.add(row.id);
      }
    }

    final tracedTurns = <int>{};
    DateTime? previousTime;
    void showGroup(String group, {bool assistantReply = false}) {
      final rows = groups.remove(group);
      if (rows == null) return;
      // Decide toolbar ownership once per group, never by scanning history on scroll.
      if (assistantReply && rows.last.batch != null) {
        _mediaEnds[rows.last.batch!] = rows.last.id;
      }
      final start = _items.length;
      Message? preceding;
      int? markerTurn;
      ValueListenable<bool>? barrier;
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        final next = i + 1 < rows.length ? rows[i + 1] : null;
        if (row.user || row.batch != preceding?.batch) barrier = null;
        if (barrier != null) _afterCard[row.id] = barrier;
        if (row.richMessage != null) {
          barrier =
              _arrivingCards[row.id] ?? const AlwaysStoppedAnimation(true);
        }
        addCompanionRow(row, next);
        final batch = row.batch ?? (row.user ? row.id : null);
        // One companion group can span several inputs. Index the actual
        // reply once here so a token or a scroll never walks the transcript.
        if (assistantLayout &&
            !assistantReply &&
            !row.user &&
            row.companionBubble != null &&
            batch != null) {
          (_replyParts[batch] ??= []).add(row);
        }
        if (batch != null && next?.batch != batch) {
          final terminal = nodes?.turnFailure(turnsByBatch[batch]);
          if (terminal != null || widget.failures[batch] != null)
            addFailure(batch, terminal);
        }
        if (recoveredMarkers[row.id] case final marker?) {
          addCompanionRow(marker, next);
        }
        if (row.user) markerTurn = null;
        if (row.processTurn != null) {
          markerTurn = row.processTurn;
          continue;
        }
        // Assign the first text bubble during ordering. A new token or
        // process step never searches history or moves this turn's header.
        if (!assistantLayout &&
            !row.user &&
            row.richMessage == null &&
            row.stickerId == null &&
            row.voice == null &&
            (row.companionBubble != null ||
                row.dshReply != null ||
                row.text.isNotEmpty)) {
          final step = row.companionBubble?.step;
          final turn =
              (step == null ? null : nodes?.row(step).value?.processTurn) ??
              turnsByBatch[row.batch] ??
              (row.batch == null
                  ? null
                  : nodes?.userInput(row.batch!)?.processTurn) ??
              markerTurn;
          if (turn != null && tracedTurns.add(turn)) _traceTurns[row.id] = turn;
        }
        if (row.user) {
          _latestInput = row.id;
          _latestGroupStart = start;
        }
        if (!row.user &&
            preceding?.user == false &&
            preceding?.batch == row.batch) {
          _companionsContinuing.add(row.id);
        }
        if (row.sentAt case final time?) {
          if (startsMessageTimeGroup(time, previousTime))
            _companionsWithTime.add(row.id);
          previousTime = time;
        }
        preceding = row;
      }
      if (!assistantReply) {
        _latestEditable = null;
        _lastTail = null;
      }
    }

    final chat = widget.chat;
    final assistantByNode = flow == null || nodes == null
        ? const <String, _AssistantBubbleLayout>{}
        : _groupAssistantFlow(nodes, flow, turnGroups);
    int? processTurn;
    String? heading;
    DshChatRow? answerStep, actionInput;
    DateTime? replyTime;
    String? request;
    for (final key in order) {
      final row = nodes?.row(key).value;
      // DSH prefixes a regenerated branch with metadata. It has no UI and
      // must not move the opening across the sliver split on handoff.
      if (row?.kind == 'inherited-history') continue;
      final rowKey = chat?.timelineRowKey(key) ?? key;
      if (deletedTurns != null &&
          row != null &&
          row.kind != 'user' &&
          row.kind != 'steering' &&
          deletedTurns.contains(row.processTurn)) {
        if (row.kind == 'turn-tail' && heading != null)
          _terminalHeadings.add(heading);
        continue;
      }
      // Resolve once on structural changes. Token updates and menu builds never walk past turns.
      if (row?.kind == 'user') {
        actionInput = row!.data['seq'] is int ? row : null;
        replyTime = null;
      } else if (row?.kind == 'assistant-step') {
        replyTime = row!.messageTime ?? replyTime;
      } else if (row?.kind == 'turn-tail' && actionInput != null) {
        _inputsByTail[key] = actionInput;
        _tailByInput[actionInput.key] = key;
        if (replyTime != null) _replyTimes[key] = replyTime;
        final turn =
            row!.processTurn ??
            (row.data['closing'] as DshJson?)?['turn'] ??
            answerStep?.processTurn;
        if (turn is int) _inputsByTurn[turn] = actionInput;
      }
      if (row?.kind == 'compaction') continue;
      if (row?.kind == 'user' || row?.kind == 'turn-trigger') {
        if (request != null && widget.failures[request] != null)
          addFailure(request);
        request = row!.kind == 'user' ? row.inputRequestId ?? row.key : null;
      }
      if (row?.kind == 'turn-process' && row!.visible && request != null) {
        final turn = row.processTurn;
        if (turn != null &&
            (row.failed ||
                nodes?.turnFailure(turn) != null ||
                widget.failures[request] != null) &&
            nodes?.process(turn)?.hasReplyText == false) {
          if (widget.failures.containsKey(request) &&
              widget.failures[request] == null) {
            (deletedTurns ??= {}).add(turn);
            continue;
          }
          _failedProcesses[turn] = request;
          if (actionInput != null) _inputsByTurn[turn] = actionInput;
        }
      }
      if (row != null &&
          (row.kind == 'turn-error' || row.kind == 'turn-max-tokens')) {
        if (row.visible) {
          addFailure(request ?? 'node:${row.key}', row);
          if (heading != null) _terminalHeadings.add(heading);
        }
        continue;
      }
      final group =
          inputGroups[row?.inputRequestId] ??
          (row?.kind == 'user' ? null : turnGroups[row?.processTurn]);
      // Cards replace a row visually. Keep the original DSH input and end
      // sequence for retry, without searching the transcript during build.
      var cardInput = false;
      if (group != null) {
        final first = groups[group]?.first;
        final mediaReply = Message.isAssistantMediaGroup(group);
        if (first != null) {
          cardInput =
              row?.kind == 'user' && first.user && first.companionGroup == null;
          showGroup(group, assistantReply: mediaReply);
          _positions[rowKey] = _positions[first.id]!;
        }
        // Several batches can share one visual group. Keep the original
        // request and tail in this index pass, never scan history per bubble.
        if (!mediaReply && row?.kind == 'user') {
          _latestEditable = row!.data['seq'] is int ? key : null;
          _lastTail = null;
        } else if (!mediaReply && row?.kind == 'turn-tail') {
          _lastTail = key;
        }
        if (mediaReply && row?.kind == 'turn-tail') {
          // The media row owns its actions. Never expose the marker as text.
          _tailText[key] = '';
        } else if (!cardInput) {
          if (!mediaReply) heading = null;
          continue;
        }
      }
      if (heading != null && row?.kind == 'assistant-step') {
        (_headingRows[heading] ??= []).add(key);
        if (row!.visible) answerStep = row;
      }
      if (assistantByNode[key] case final assistant?) {
        if (!_assistantBubbles.containsKey(assistant.key)) {
          _assistantBubbles[assistant.key] = assistant;
          _positions[assistant.key] = _items.length;
          _items.add((key: assistant.key, heading: false));
          if (heading != null) {
            _headingSignals[heading]!.addAll(assistant.surfaces);
            _headedRows.add(assistant.key);
          }
        }
        _positions[rowKey] = _positions[assistant.key]!;

        if (row != null && row.visible && row.hasMessageText) {
          previousTime = row.messageTime ?? previousTime;
        }
        continue;
      }
      if (!cardInput) {
        _positions[rowKey] = _items.length;
        _items.add((key: key, heading: false));
      }
      if (row?.visible == true &&
          row?.messageTime != null &&
          (row!.kind == 'user' ||
              row.kind == 'steering' ||
              row.kind == 'assistant-step' && row.hasMessageText)) {
        previousTime = row.messageTime;
      }
      if (row?.visible == true &&
          (row!.kind == 'user' || row.kind == 'steering')) {
        final id = row.inputRequestId;
        if (id != null) _observedInputs.add(id);
        answerStep = null;
        _lastTail = null;
        _latestInput = chat?.timelineInputKey(row) ?? id ?? row.key;
        if (row.kind == 'user' || _latestGroupStart == null) {
          _latestGroupStart = _positions[rowKey];
        }
        _latestEditable = row.kind == 'user' && row.data['seq'] is int
            ? key
            : null;
        heading = row.kind == 'user' ? _latestInput : null;
        if (heading != null) {
          _positions['reply-heading:$heading'] = _items.length;
          _items.add((key: heading, heading: true));
          _headingSignals[heading] = [];
        }
        processTurn = null;
      } else if (row?.kind == 'turn-process' && row!.visible) {
        processTurn = row.processTurn;
        if (heading != null) {
          final process = nodes?.process(processTurn);
          if (process != null) {
            _headingSignals[heading]!.add(process.hasContent);
            _headedRows.add(key);
          }
        }
      } else if (row?.kind == 'assistant-step' &&
          processTurn != null &&
          processTurn == row!.processTurn) {
        _afterProcess.add(key);
      } else if (row?.kind == 'turn-tail') {
        _lastTail = key;
        // The closing event can still contain raw reaction directives. Use
        // the same projected text as the bubble for edit, copy and speech.
        if (!_tailText.containsKey(key) &&
            answerStep != null &&
            (row!.processTurn == null ||
                answerStep.processTurn == row.processTurn) &&
            !answerStep.live &&
            answerStep.hasMessageText) {
          _tailText[key] = answerStep.text;
        }
        answerStep = null;
      }
      if (heading != null && row?.kind == 'assistant-step') {
        _headingSignals[heading]!.add(nodes!.assistantSurfaceVisible(key));
        _headedRows.add(key);
      }
      if (heading != null && row?.visible == true && row!.kind == 'turn-tail') {
        _terminalHeadings.add(heading);
      }
    }
    if (request != null && widget.failures[request] != null)
      addFailure(request);
    for (final group in groups.keys.toList()) {
      showGroup(group, assistantReply: Message.isAssistantMediaGroup(group));
    }
    _arrivingCards.removeWhere((id, card) {
      if (_companionRows.containsKey(id)) return false;
      card.dispose();
      return true;
    });
  }

  List<Message> _readCompanionHistory(
    DshChatNodes nodes,
    List<String> order,
    String? liveRequest,
  ) {
    final cached = _companionHistory;
    if (cached != null &&
        identical(cached.order, order) &&
        cached.liveRequest == liveRequest) {
      return cached.messages;
    }
    // History changes with the transcript order. Live paragraphs reuse this index.
    final batches = <int, String>{};
    final messages = <Message>[];
    for (final key in order) {
      final row = nodes.row(key).value;
      if (row == null) continue;
      final turn = row.processTurn;
      final inputId = row.inputRequestId;
      if (row.kind == 'user' &&
          inputId != null &&
          inputId.startsWith(dshCompanionRequestPrefix)) {
        final request = inputId;
        if (turn != null) batches[turn] = request;
        messages.add(
          Message(
            request,
            row.text,
            user: true,
            sentAt: row.messageTime,
            companionGroup: request,
            batch: request,
          ),
        );
        if (turn != null) {
          messages.add(
            Message(
              'companion-process:$request',
              '',
              user: false,
              companionGroup: request,
              batch: request,
              processTurn: turn,
            ),
          );
        }
      } else if (row.kind == 'assistant-step' && !row.live && row.visible) {
        final request = batches[turn];
        if (request == null || request == liveRequest) continue;
        for (var index = 0; index < row.companionReplies.length; index++) {
          messages.add(
            Message(
              '$request:$key:$index',
              '',
              user: false,
              sentAt: row.messageTime,
              companionGroup: request,
              batch: request,
              companionBubble: (step: key, index: index),
            ),
          );
        }
      }
    }
    _companionHistory = (
      order: order,
      liveRequest: liveRequest,
      messages: messages,
    );
    return messages;
  }

  Future<void> _older() async {
    final chat = widget.chat;
    if (chat == null ||
        chat.olderRequest.value != null ||
        !chat.nodes.hasMore.value)
      return;
    try {
      await chat.older();
    } catch (error) {
      // Edge prefetch is automatic. Leave the reading position alone and
      // let the next pull retry if the session still has more history.
      if (mounted && identical(chat, widget.chat) && chat.nodes.hasMore.value) {
        debugPrint('Relink/history prefetch: ${error.runtimeType}');
      }
    }
  }

  @override
  Widget build(BuildContext context) => ReplyOutputScope(
    track: _nodes?.replyOutput.track,
    child: _timeline(context),
  );

  Widget _timeline(BuildContext context) => Stack(
    children: [
      ListenableBuilder(
        listenable: _structure,
        builder: (context, _) {
          final chat = widget.chat;
          final nodes = _nodes;
          final LoadAttachmentImage? loadImage = chat == null
              ? null
              : (file) => chat.remote.attachmentImage(chat.sessionId, file);
          final order = nodes?.order.value ?? const <String>[];
          final anchor = nodes?.historyAnchor;
          _indexOrder(order);
          final retryingTurn = widget.retryingTurn;
          final retryIndex = retryingTurn == null
              ? null
              : _positions['reply-heading:$retryingTurn'];
          final menuActions =
              widget.layout == ReplyMode.companion ||
              !widget.display.replyToolbar;
          final actions =
              chat?.messageActions.value == true && (!menuActions || !_busy);
          final latest = actions ? _latestEditable : null;
          final input = latest == null ? null : nodes?.row(latest).value;
          final tail = _lastTail == null ? null : nodes?.row(_lastTail!).value;
          final retry =
              input != null &&
                  widget.onRetry != null &&
                  retryingTurn == null &&
                  (tail?.data['seq'] as int? ?? -1) > (input.data['seq'] as int)
              ? () => widget.onRetry?.call(input)
              : null;
          VoidCallback? retryFor(DshChatRow? target) {
            if (!actions ||
                widget.onRetry == null ||
                target == null ||
                retryingTurn != null)
              return null;
            if (target.key == input?.key) return retry;
            return () async {
              if (await confirmHistoryRetry(context) &&
                  mounted &&
                  identical(widget.chat, chat))
                widget.onRetry?.call(target);
            };
          }

          ReplyMenu? processMenu(int? turn) {
            final request = _failedProcesses[turn];
            final dismiss = widget.onDismissFailure;
            if (request == null || dismiss == null) return null;
            return ReplyMenu.failure('处理中断', () => dismiss(request));
          }

          bool processToolbar(int? turn) {
            final request = _failedProcesses[turn];
            return request != null &&
                !menuActions &&
                !_failures.containsKey('failure:$request');
          }

          final inputId = input?.inputRequestId ?? input?.key;
          final emptyFailure =
              inputId != null &&
              (_failures.containsKey('failure:$inputId') ||
                  widget.failures.containsKey(inputId)) &&
              _tailText[_lastTail] == null &&
              tail?.data['closing'] == null;
          final initial = _latestInput == null ? widget.initialInput : null;
          final attachment = widget.attachmentInput;
          final queued = attachment?.input;
          final pending =
              nodes?.pendingInputs.value ?? const <DshPendingInput>[];
          final showTimes = widget.display.timeMode == MessageTimeMode.smart;
          final echoes = <({DshPendingInput input, bool showAnchor})>[];
          Widget failureBubble(
            String request,
            ReplyFailure failure,
            DshChatRow? row,
          ) {
            final pending = row == null && nodes?.userInput(request) == null;
            final latest = pending
                ? (echoes.lastOrNull?.input.id ??
                          _companionRows[_latestInput]?.batch ??
                          _latestInput) ==
                      request
                : echoes.isEmpty && inputId == request;
            final resend = widget.onResend;
            final dismiss = widget.onDismissFailure;
            return ReplyFailureBubble(
              key: ValueKey('failure:$request'),
              failure: failure,
              onSignIn: row?.data['code'] == 'ACCOUNT_SIGN_IN_REQUIRED'
                  ? widget.onCloudSignIn
                  : null,
              companion: widget.layout == ReplyMode.companion,
              display: widget.display,
              role: widget.role,
              details: row == null ? null : () => _failureDetails(row, failure),
              resend: pending,
              showToolbar:
                  nodes
                      ?.process(
                        row?.processTurn ??
                            nodes.userInput(request)?.processTurn,
                      )
                      ?.hasReplyText !=
                  true,
              onDelete: dismiss == null ? null : () => dismiss(request),
              onRetry: !latest
                  ? null
                  : !pending
                  ? retry
                  : resend == null
                  ? null
                  : () => resend(request),
            );
          }

          var previousTime = nodes?.lastMessageTime;
          for (final input in pending) {
            if (_observedInputs.contains(input.id) ||
                _companionInputs.contains(input.id))
              continue;
            final time = input.time;
            echoes.add((
              input: input,
              showAnchor:
                  showTimes &&
                  time != null &&
                  startsMessageTimeGroup(time, previousTime),
            ));
            previousTime = time;
          }
          for (final input in _userOutbox) {
            if (_observedInputs.contains(input.id) ||
                echoes.any((echo) => echo.input.id == input.id))
              continue;
            echoes.add((
              input: input,
              showAnchor:
                  showTimes &&
                  input.time != null &&
                  startsMessageTimeGroup(input.time!, previousTime),
            ));
            previousTime = input.time;
          }
          // New sessions start in this same viewport. Its one local bubble
          // stays until the first official echo or user row can paint.
          if (initial != null && echoes.isEmpty)
            echoes.add((input: initial, showAnchor: false));
          if (queued != null &&
              !_observedInputs.contains(queued.id) &&
              !echoes.any((echo) => echo.input.id == queued.id)) {
            echoes.add((
              input: queued,
              showAnchor:
                  showTimes &&
                  queued.time != null &&
                  startsMessageTimeGroup(queued.time!, previousTime),
            ));
          }
          final pendingTurn = echoes.lastOrNull?.input;
          final echoHeading = pendingTurn == null
              ? null
              : initial?.id ?? pendingTurn.id;
          final pendingHeading =
              retryIndex != null || echoHeading == _latestInput
              ? null
              : echoHeading;
          final itemCount = retryIndex == null ? _items.length : retryIndex + 1;
          // An unanswered input leaves a zero-height heading after the bubble.
          // Resolve the end once per timeline update without scanning history.
          final hiddenHeading =
              echoes.isEmpty && itemCount > 0 && _items[itemCount - 1].heading;
          final lastMessageIndex =
              widget.layout != ReplyMode.assistant ||
                  retryIndex != null ||
                  widget.showNewTurn &&
                      (hiddenHeading || pendingHeading != null)
              ? -1
              : itemCount + echoes.length - (hiddenHeading ? 2 : 1);
          final opening = widget.opening;
          final hasMore = nodes?.hasMore.value == true;
          final leading = opening == null || hasMore ? 0 : 1;
          int? indexOf(Key key, {bool forChild = false}) {
            if (key is! ValueKey<String>) return null;
            if (key.value == 'role-opening' && leading != 0) return 0;
            final index = _positions[key.value];
            if (index == null) {
              return pendingHeading != null &&
                      key.value == 'reply-heading:$pendingHeading'
                  ? leading + itemCount + echoes.length
                  : null;
            }
            if (index >= itemCount) return null;
            final itemKey = _items[index].key;
            // A merged turn's nodes can anchor scrolling at the bubble, but
            // only the bubble's key may move a sliver child to that position.
            if (forChild &&
                itemKey != key.value &&
                _assistantBubbles.containsKey(itemKey)) {
              return null;
            }
            return leading + index;
          }

          // Opening a long companion transcript from its first row forces
          // the forward sliver to build every row on its way to the bottom.
          // Keep a stable split at the last restored message across appends.
          final session = widget.latestOnly || retryIndex != null
              ? null
              : nodes;
          double? initialOffset;
          if (!_placedHistory && (itemCount > 0 || echoes.isNotEmpty)) {
            _placedHistory = true;
            final reading = session == null ? null : _readings[session];
            if (reading != null) {
              final index = indexOf(ValueKey(reading.key));
              if (index != null) {
                _historyPivot = reading.key;
                initialOffset = (index == 0 ? widget.topGap : 0) - reading.top;
              } else {
                initialOffset = reading.scrollTop;
              }
            } else if (session != null &&
                widget.showNewTurn &&
                initial == null &&
                echoes.isEmpty &&
                _latestGroupStart != null &&
                _latestGroupStart! > 0 &&
                _latestGroupStart! < itemCount) {
              // Start at the active input once. Repeated stream updates must
              // not walk through offscreen history or move this split.
              final input = _items[_latestGroupStart!].key;
              _historyPivot = chat?.timelineRowKey(input) ?? input;
            } else if (!widget.latestOnly &&
                retryIndex == null &&
                !widget.showNewTurn &&
                itemCount > 1 &&
                !_items[itemCount - 1].heading &&
                _companionRows.containsKey(_items[itemCount - 1].key) &&
                _arrivingCards.isEmpty &&
                !widget.readCompanionHistory) {
              _historyPivot = _items[itemCount - 1].key;
            }
          }
          final pivot = _historyPivot == null || widget.latestOnly
              ? null
              : indexOf(ValueKey(_historyPivot!));
          final turnStart = widget.latestOnly
              ? pendingTurn != null
                    ? leading + itemCount
                    : _latestGroupStart == null
                    ? 0
                    : leading + _latestGroupStart!
              : pivot ??
                    (anchor == null
                        ? 0
                        : indexOf(
                                ValueKey(
                                  chat?.timelineRowKey(anchor) ?? anchor,
                                ),
                              ) ??
                              0);
          final retryingTools = nodes?.retryWithoutTools.value == true;
          final rows = retryIndex == null
              ? leading +
                    itemCount +
                    echoes.length +
                    (pendingHeading == null ? 0 : 1)
              : leading + itemCount;
          return MessageTimeline(
            initialReadingOffset: initialOffset,
            onReadingPosition: session == null
                ? null
                : (reading) {
                    if (reading == null) {
                      _readings[session] = null;
                      return;
                    }
                    final index = reading.index - leading;
                    if (index >= itemCount) return;
                    final item = index < 0 ? null : _items[index];
                    final key = item == null
                        ? 'role-opening'
                        : item.heading
                        ? 'reply-heading:${item.key}'
                        : chat?.timelineRowKey(item.key) ?? item.key;
                    _readings[session] = (
                      key: key,
                      top: reading.top,
                      scrollTop: reading.scrollTop,
                    );
                  },
            splitHistory: pivot != null && pivot > 0,
            count: rows + (retryingTools ? 1 : 0),
            // Acknowledging the first input must not move the opening
            // into the reverse history sliver above the reading position.
            turnStart:
                !widget.latestOnly && pivot == null && turnStart == leading
                ? 0
                : turnStart,
            turnKey: initial?.id ?? echoes.lastOrNull?.input.id ?? _latestInput,
            // A queued companion input appears before generation starts. Use
            // its new turn key to pin the measured bubble while the draft shrinks.
            showNewTurn:
                widget.showNewTurn ||
                (_companionRows[_latestInput]?.pending == true &&
                    !widget.failures.containsKey(
                      _companionRows[_latestInput]?.batch,
                    )),
            followSubmittedTail: true,
            holdFirstInput: initial != null || attachment?.draftRole != null,
            followFirstReply: nodes?.firstReplyVisible.value == true,
            readingInset: widget.readingInset,
            topGap: widget.topGap,
            bottomUnderlay: widget.bottomUnderlay,
            bottomGap: widget.bottomGap,
            latestOnly: widget.latestOnly,
            onTailEnd: widget.onTailEnd,
            indexOf: (key) => indexOf(key, forChild: true),
            onOlder: !widget.latestOnly && chat != null && hasMore
                ? _older
                : null,
            olderRequest: chat?.olderRequest,
            itemBuilder: (context, index) {
              if (retryingTools && index == rows) {
                final companion = widget.layout == ReplyMode.companion;
                final bubble = ToolRetryBubble(
                  display: widget.display,
                  role: widget.role,
                  companion: companion,
                );
                return KeyedSubtree(
                  key: const ValueKey('tool-retry'),
                  child: companion ? companionWidth(bubble) : bubble,
                );
              }
              if (leading != 0 && index == 0) {
                return KeyedSubtree(
                  key: const ValueKey('role-opening'),
                  child: roleOpeningFrame(
                    context,
                    companion: widget.layout == ReplyMode.companion,
                    display: widget.display,
                    role: widget.role,
                    rolePhoto: widget.rolePhoto,
                    text: opening!,
                    menu: widget.openingMenu,
                    busy: _busy,
                    chat: widget.choiceChat,
                    onQuote: widget.onQuote,
                  ),
                );
              }
              index -= leading;
              final first = index == 0 && leading == 0;
              final lastMessage = index == lastMessageIndex;
              if (index >= itemCount) {
                if (index == itemCount + echoes.length) {
                  return _heading(pendingHeading!, waiting: widget.showNewTurn);
                }
                final (:input, :showAnchor) = echoes[index - itemCount];
                final isAttachment = input.id == queued?.id;
                final row = DshChatRow({
                  'node': <String, Object?>{
                    'key': input.id,
                    'kind': 'user',
                    'data': <String, Object?>{
                      'time': input.time?.millisecondsSinceEpoch,
                      'content': [
                        <String, Object?>{'type': 'text', 'text': input.text},
                      ],
                    },
                  },
                });
                Widget render(DshChatRow row, {Key? key}) => _DshRow(
                  row,
                  atTimelineEnd: lastMessage,
                  firstInTimeline: first,
                  companion: widget.layout == ReplyMode.companion,
                  key: key,
                  display: widget.display,
                  role: widget.role,
                  rolePhoto: widget.rolePhoto,
                  previewFiles: isAttachment ? attachment?.files : null,
                  userText: widget.userText,
                  timeAnchor: showAnchor
                      ? MessageTimeAnchor(
                          input.time!,
                          companion: widget.layout == ReplyMode.companion,
                        )
                      : null,
                );
                if (isAttachment) {
                  return ValueListenableBuilder<DshChatRow?>(
                    key: ValueKey('attachment:${input.id}'),
                    valueListenable: AlwaysStoppedAnimation(row),
                    builder: (_, value, _) => render(value!),
                  );
                }
                final echoId = index == itemCount
                    ? initial?.id ?? input.id
                    : input.id;
                final echoKey = ValueKey('echo:$echoId');
                if (widget.failures[input.id] case final failure?) {
                  return Column(
                    key: echoKey,
                    children: [
                      render(row),
                      failureBubble(input.id, failure, null),
                    ],
                  );
                }
                return render(row, key: echoKey);
              }
              final item = _items[index];
              final key = item.key;
              if (item.heading) {
                return _heading(
                  key,
                  waiting:
                      index == retryIndex ||
                      widget.showNewTurn &&
                          pendingHeading == null &&
                          key == _latestInput &&
                          !_terminalHeadings.contains(key),
                  retrying: index == retryIndex,
                );
              }
              if (_failures[key] case final entry?) {
                return failureBubble(entry.request, entry.failure, entry.row);
              }
              if (_companionRows[key] case final message?) {
                Widget buildMessage() => _companionMessage(
                  message,
                  first: first,
                  last: lastMessage,
                  retry: !message.user && message.batch != null
                      ? retryFor(nodes?.userInput(message.batch!))
                      : null,
                );
                final barrier = _afterCard[key];
                if (barrier == null) return buildMessage();
                return ValueListenableBuilder<bool>(
                  key: ValueKey(key),
                  valueListenable: barrier,
                  builder: (_, visible, _) =>
                      visible ? buildMessage() : const SizedBox.shrink(),
                );
              }
              if (_assistantBubbles[key] case final bubble?) {
                final turn = bubble.parts.last.turn;
                final target = _inputsByTurn[turn];
                final failure = processMenu(turn);
                final enableMenu =
                    actions &&
                    !_busy &&
                    target != null &&
                    (menuActions || target.stopped);
                return _DshAssistantTurn(
                  key: ValueKey(key),
                  turn: bubble.parts.first,
                  onQuote: MessageQuote.handler(
                    widget.onQuote,
                    widget.role.name,
                  ),
                  onRetry: enableMenu || failure != null && !_busy
                      ? retryFor(target)
                      : null,
                  replyMenu:
                      failure ?? (enableMenu ? _menuFor(target, null) : null),
                  failureToolbar: failure != null && processToolbar(turn),
                  atTimelineEnd: lastMessage,
                  companion: widget.layout == ReplyMode.companion,
                  continuations: bubble.parts.skip(1).toList(growable: false),
                  surfaces: bubble.surfaces,
                  nodes: nodes!,
                  role: widget.role,
                  rolePhoto: widget.rolePhoto,
                  display: widget.display,
                  voiceOutput: widget.voiceOutput,
                  voiceRemote: chat?.remote,
                  voiceSession: chat?.sessionId,
                  showHeading: !_headedRows.contains(key),
                );
              }
              final row = nodes!.row(key).value;
              final rowKey = ValueKey(chat?.timelineRowKey(key) ?? key);
              if (row?.kind == 'turn-trigger' && row!.visible) {
                return _DshAssistantTrigger(row, key: rowKey);
              }
              if (row?.kind == 'tool-call') {
                return SizedBox.shrink(key: rowKey);
              }
              final process = nodes.process(row?.processTurn);
              if (row?.kind == 'turn-process' &&
                  row!.visible &&
                  process != null) {
                return _ProcessRow(
                  key: rowKey,
                  companion: widget.layout == ReplyMode.companion,
                  process: process,
                  failure: processMenu(row.processTurn),
                  failureToolbar: processToolbar(row.processTurn),
                  retry: _failedProcesses.containsKey(row.processTurn) && !_busy
                      ? retryFor(_inputsByTurn[row.processTurn])
                      : null,
                  display: widget.display,
                  role: widget.role,
                  rolePhoto: widget.rolePhoto,
                  showHeading: !_headedRows.contains(key),
                );
              }
              // A hidden toolbar must not create a second set of reply actions.
              // Keep plugin footers in place even when the action row is off.
              if (menuActions &&
                  row?.kind == 'turn-tail' &&
                  widget.turnFooter == null) {
                return SizedBox.shrink(key: rowKey);
              }
              return ValueListenableBuilder(
                key: rowKey,
                valueListenable: nodes.timelineRow(key),
                builder: (context, row, _) => row == null || !row.visible
                    ? const SizedBox.shrink()
                    : _DshRow(
                        row,
                        busy: _busy,
                        reaction: row.kind == 'user' || row.kind == 'steering'
                            ? nodes.messageReaction(row.inputRequestId ?? key)
                            : null,
                        firstInTimeline: first,
                        companion: widget.layout == ReplyMode.companion,
                        display: widget.display,
                        role: widget.role,
                        voiceOutput: widget.voiceOutput,
                        voiceRemote: chat?.remote,
                        voiceSession: chat?.sessionId,
                        showHeading: !_headedRows.contains(key),
                        atTimelineEnd: row.kind == 'user'
                            ? lastMessage
                            : index == itemCount - 1 && echoes.isEmpty,
                        arrive:
                            index >=
                                (_positions['reply-heading:$_latestInput'] ??
                                    itemCount) &&
                            (row.firstLiveText ||
                                widget.showNewTurn &&
                                    chat?.replacedInput != null),
                        processHeading: _afterProcess.contains(key)
                            ? process?.hasContent
                            : null,
                        rolePhoto: widget.rolePhoto,
                        previewFiles:
                            queued != null &&
                                row.kind == 'user' &&
                                row.inputRequestId == queued.id
                            ? attachment?.files
                            : null,
                        loadAttachmentImage: loadImage,
                        timeAnchor: showTimes && row.messageTime != null
                            ? ValueListenableBuilder(
                                valueListenable: nodes.timeAnchor(key),
                                child: MessageTimeAnchor(
                                  row.messageTime!,
                                  companion:
                                      widget.layout == ReplyMode.companion,
                                ),
                                builder: (_, visible, child) =>
                                    visible ? child! : const SizedBox.shrink(),
                              )
                            : null,
                        userText: widget.userText,
                        tailText: row.kind == 'turn-tail'
                            ? _tailText[key]
                            : null,
                        onEdit:
                            actions &&
                                !_busy &&
                                widget.onEdit != null &&
                                row.kind == 'user' &&
                                row.data['seq'] is int
                            ? () => widget.onEdit?.call(row, null)
                            : null,
                        onQuote: widget.onQuote,
                        replyTime: _replyTimes[key],
                        replyMenu:
                            actions &&
                                widget.replyMenu != null &&
                                _inputsByTail[key] != null
                            ? _menuFor(_inputsByTail[key]!, null)
                            : actions &&
                                  row.kind == 'assistant-step' &&
                                  menuActions &&
                                  _inputsByTurn[row.processTurn] != null
                            ? _menuFor(_inputsByTurn[row.processTurn]!, null)
                            : null,
                        onRetry: row.kind == 'turn-tail'
                            ? (_mediaEnds.containsKey(
                                        _inputsByTail[key]?.inputRequestId,
                                      ) ||
                                      _lastTail == key && emptyFailure
                                  ? null
                                  : retryFor(_inputsByTail[key]))
                            : row.kind == 'assistant-step' && menuActions
                            ? retryFor(_inputsByTurn[row.processTurn])
                            : null,
                        turnFooter: widget.turnFooter,
                      ),
              );
            },
          );
        },
      ),
    ],
  );

  Widget _heading(String key, {required bool waiting, bool retrying = false}) =>
      _DshReplyHeading(
        key: ValueKey('reply-heading:$key'),
        clocks: !retrying && widget.display.timeMode == MessageTimeMode.inline
            ? [
                for (final row in _headingRows[key] ?? const <String>[])
                  _nodes!.messageClock(row),
              ]
            : const [],
        signals: retrying ? const [] : _headingSignals[key] ?? const [],
        companion: widget.layout == ReplyMode.companion,
        waiting: waiting,
        display: widget.display,
        role: widget.role,
        rolePhoto: widget.rolePhoto,
      );

  bool get _historyUsesAssistantLayout =>
      widget.layout == ReplyMode.assistant ||
      (widget.layout == null &&
          widget.readCompanionHistory &&
          widget.companionDisplay == null);

  // A regenerated turn gets a new request ID, but keeps the sent card.
  String _cardInputKey(Message message) =>
      'sent-card:${message.richMessage!.id}';

  Widget _companionMessage(
    Message message, {
    required bool first,
    required bool last,
    required VoidCallback? retry,
  }) {
    Widget bubbleFor(String text) {
      final bubble = _companionBubble(
        message,
        text,
        first: first,
        retry: retry,
      );
      if (!_historyUsesAssistantLayout) return bubble;
      return Padding(
        padding: EdgeInsets.only(bottom: last ? 0 : (message.user ? 16 : 8)),
        child: bubble,
      );
    }

    final key = ValueKey(
      message.user &&
              message.richMessage != null &&
              message.companionGroup == null
          ? _cardInputKey(message)
          : message.id,
    );
    if (message.stickerId != null || message.richMessage != null) {
      return KeyedSubtree(key: key, child: bubbleFor(message.replyText(null)!));
    }
    if (message.voice case final voice?) {
      return KeyedSubtree(key: key, child: bubbleFor(voice.transcript));
    }
    if (message.processTurn case final turn?) {
      final process = _nodes?.process(turn);
      if (process == null) return SizedBox.shrink(key: key);
      return ValueListenableBuilder(
        key: key,
        valueListenable: process.hasContent,
        builder: (_, visible, _) => visible
            ? MessageFrame(
                display: widget.display,
                role: widget.role,
                rolePhoto: widget.rolePhoto,
                user: false,
                hasBody: false,
                process: _groupDisclosure(process),
                body: const SizedBox.shrink(),
              )
            : const SizedBox.shrink(),
      );
    }
    if (message.companionBubble case final bubble?) {
      final nodes = _nodes;
      if (nodes == null) return SizedBox.shrink(key: key);
      return ValueListenableBuilder(
        key: key,
        valueListenable: nodes.watchCompanionBubble(bubble.step, bubble.index),
        builder: (_, text, _) =>
            text == null ? const SizedBox.shrink() : bubbleFor(text),
      );
    }
    final nodes = _nodes;
    final text =
        message.replyText(nodes) ??
        (message.user &&
                nodes?.userInput(message.id)?.attachments.isNotEmpty == true
            ? ''
            : null);
    return text == null
        ? SizedBox.shrink(key: key)
        : KeyedSubtree(key: key, child: bubbleFor(text));
  }

  Widget _companionBubble(
    Message message,
    String text, {
    required bool first,
    required VoidCallback? retry,
  }) {
    if (!message.user && message.voice == null)
      text = voiceLine(text)?.text ?? text;
    // Restored rows in an assistant-only timeline share the timeline's
    // display subscription. Don't subscribe once per historical bubble.
    if (widget.layout != null || _historyUsesAssistantLayout) {
      return _companionFrame(
        message,
        text,
        widget.display,
        first: first,
        retry: retry,
      );
    }
    final display = widget.companionDisplay;
    if (display == null) {
      return _companionFrame(
        message,
        text,
        ChatDisplay.companionDefault,
        first: first,
        retry: retry,
      );
    }
    return ValueListenableBuilder(
      valueListenable: display,
      builder: (_, profile, _) =>
          _companionFrame(message, text, profile, first: first, retry: retry),
    );
  }

  Widget _groupDisclosure(DshTurnProcess process, {bool flat = false}) =>
      DshAssistantProcessDisclosure(
        key: const ValueKey('dsh-assistant-process-disclosure'),
        process: process,
        inline: widget.display.bubbles && !flat,
        onTap: () => showDshTurnProcess(context, process),
      );

  Widget _companionFrame(
    Message message,
    String text,
    ChatDisplay display, {
    required bool first,
    required VoidCallback? retry,
  }) {
    final companion = !_historyUsesAssistantLayout;
    final endMedia = _mediaEnds[message.batch];
    final toolbar = !companion && display.replyToolbar;
    final parts = !toolbar || message.companionBubble == null
        ? null
        : _replyParts[message.batch];
    final ownsActions =
        toolbar &&
        (endMedia == null || endMedia == message.id) &&
        (parts == null || parts.last.id == message.id);
    final date = message.sentAt;
    final parsed = message.user ? splitMessageQuote(text) : null;
    final cardText =
        !companion &&
            !message.user &&
            Message.isAssistantMediaGroup(message.companionGroup)
        ? message.richMessage?.answerText
        : null;
    final bodyText = cardText ?? parsed?.body ?? text;
    final grouped = ownsActions && parts != null && parts.length > 1;
    final actionText = grouped ? Message.batchText(parts, _nodes) : bodyText;
    final input = message.user
        ? _nodes?.userInput(message.batch ?? message.id)
        : null;
    final files = message.inputPart == null || message.inputPart == 0
        ? input?.attachments ?? const <ChatAttachment>[]
        : const <ChatAttachment>[];
    final edit =
        input != null &&
            input.data['seq'] is int &&
            widget.onEdit != null &&
            widget.chat?.messageActions.value == true &&
            !_busy &&
            !message.pending &&
            message.richMessage == null &&
            message.stickerId == null &&
            message.voice == null &&
            (message.batch == null || message.inputPart != null)
        ? () => widget.onEdit?.call(input, message.inputPart)
        : null;
    final chat = widget.chat;
    final stickerId = message.stickerId;
    final copyImage = stickerId != null && chat != null
        ? () => copyStickerImage(context, chat.remote, stickerId)
        : null;
    final voice = message.voice;
    final target = message.batch == null
        ? null
        : _nodes?.userInput(message.batch!);
    final menu =
        target != null &&
            !message.user &&
            (!toolbar || ownsActions) &&
            (message.isPublication ||
                message.companionBubble != null &&
                    (grouped ||
                        voice == null &&
                            (message.richMessage == null || cardText != null))) &&
            !message.pending &&
            chat?.messageActions.value == true &&
            (toolbar || !_busy)
        ? _menuFor(target, message)
        : null;
    final trace = _nodes?.process(_traceTurns[message.id]);
    final output = widget.voiceOutput;
    MessageMenu? bubbleMenu(bool flat) =>
        stickerId != null ||
            message.richMessage?.isSpace == true ||
            (toolbar && message.richMessage?.file != null) ||
            (flat && voice != null) ||
            (message.richMessage?.isAnswerCard != true &&
                widget.onQuote == null &&
                retry == null &&
                edit == null &&
                menu == null)
        ? null
        : MessageMenu(
            () => bodyText,
            quote: MessageQuote.handler(
              widget.onQuote,
              message.user ? '自己' : widget.role.name,
            ),
            retry: toolbar ? null : retry,
            reply: toolbar ? null : menu,
            editable: !message.isPublication,
            readAloud: !companion && !toolbar && !message.user && voice == null
                ? _readingMenu(
                    output,
                    chat?.remote,
                    chat?.sessionId,
                    widget.role,
                    message.id,
                  )
                : null,
            edit: edit,
          );

    Widget buildFrame(
      Widget body, {
      bool flat = false,
      bool bodyHasTail = false,
    }) {
      Widget frame(Widget? process) => MessageFrame(
        display: display,
        companion: companion,
        process: process,
        firstInTimeline: first,
        role: widget.role,
        rolePhoto: widget.rolePhoto,
        user: message.user,
        actions:
            ownsActions &&
                (endMedia != null ||
                    parts != null ||
                    menu != null ||
                    copyImage != null ||
                    cardText != null)
            ? MessageReplyActions(
                busy: _busy,
                reply: menu,
                text: actionText,
                time: message.sentAt,
                retry: retry,
                isSticker: !grouped && stickerId != null,
                editable: !message.isPublication &&
                    (!grouped || parts.every((part) => part.plainReply)),
                voice:
                    cardText == null &&
                        (parts == null || !grouped && !message.plainReply)
                    ? null
                    : _replyVoice(
                        output,
                        chat?.remote,
                        chat?.sessionId,
                        widget.role,
                        message.id,
                        actionText,
                      ),
                copy: !grouped && stickerId != null
                    ? copyImage
                    : () => Clipboard.setData(ClipboardData(text: actionText)),
              )
            : null,
        reaction: _reactionTargets.contains(message.id)
            ? _nodes?.messageReaction(message.batch ?? message.id)
            : null,
        hasBody: bodyText.trim().isNotEmpty,
        quote: parsed?.quote,
        onTap: edit,
        menu: message.richMessage?.form == null ? bubbleMenu(flat) : null,
        bubblePadding: message.richMessage?.file != null
            ? const EdgeInsets.all(5)
            : message.richMessage?.modelKey == null
            ? null
            : const EdgeInsets.fromLTRB(9, 12, 9, 9),
        flatBody: flat,
        useBubbleWidth:
            message.richMessage?.isMedia == true &&
            message.richMessage?.choices?.kind == ChoiceKind.image,
        bodyHasTail: bodyHasTail,
        media: files.isEmpty
            ? null
            : MessageAttachments(
                files: files,
                loadImage: chat == null
                    ? null
                    : (file) =>
                          chat.remote.attachmentImage(chat.sessionId, file),
              ),
        showHeading: !_companionsContinuing.contains(message.id),
        time: date,
        timeAnchor:
            date == null ||
                !_companionsWithTime.contains(message.id) ||
                display.timeMode != MessageTimeMode.smart
            ? null
            : MessageTimeAnchor(date, companion: companion),
        body: !companion || flat || trace == null
            ? body
            : _TraceBubble(trace, body),
      );
      if (companion || trace == null) return frame(null);
      return ValueListenableBuilder(
        valueListenable: trace.hasContent,
        child: stickerId == null
            ? _groupDisclosure(trace, flat: flat)
            : Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _groupDisclosure(trace, flat: true),
              ),
        builder: (_, visible, disclosure) => frame(visible ? disclosure : null),
      );
    }

    Widget fallback() => buildFrame(
      Builder(
        builder: (context) {
          final style = messageTextStyle(
            context,
            display,
            user: message.user,
            companion: companion,
          );
          final transcript = Text(
            bodyText,
            style: style,
            textAlign: TextAlign.start,
          );
          return SelectableMessage(onTap: edit, child: transcript);
        },
      ),
    );
    final rich = message.richMessage;
    final arrival = _arrivingCards[message.id];
    final frame = rich?.file != null
        ? buildFrame(
            FileBubble(
              key: ValueKey(rich!.id),
              file: rich.file!,
              remote: chat?.remote,
            ),
          )
        : rich != null && rich.isSpace
        ? buildFrame(
            SpaceBubble(
              key: ValueKey(rich.id),
              entry: rich,
              library: widget.choiceChat?.spaces,
            ),
          )
        : rich?.modelKey != null
        ? buildFrame(
            ModelKeyCard(
              key: ValueKey(rich!.id),
              message: rich,
              remote: chat?.remote,
              output: output ?? widget.choiceChat?.voiceOutput,
              style: messageTextStyle(context, display, user: false),
            ),
          )
        : rich?.form != null
        ? buildFrame(
            PromptFormCard(
              menu: bubbleMenu(false),
              key: ValueKey(rich!.id),
              message: rich,
              chat: widget.choiceChat,
              hasDraft: widget.hasDraft,
              role: widget.role.name,
            ),
          )
        : rich?.choices != null
        ? buildFrame(
            SelectableMessage(
              child: ChoiceCard(
                key: ValueKey(rich!.id),
                message: rich,
                chat: widget.choiceChat,
                hasDraft: widget.hasDraft,
                remote: chat?.remote,
                role: widget.role.name,
              ),
            ),
            flat: rich.isMedia && rich.choices!.kind != ChoiceKind.speech,
          )
        : rich != null
        ? RichCardView(
            key: ValueKey(rich.id),
            message: rich,
            remote: chat?.remote,
            sessionId: chat?.sessionId,
            role: widget.role,
            rolePhoto: widget.rolePhoto,
            onPresented: arrival?.present,
            frame: (body) => buildFrame(body, flat: true),
          )
        : stickerId != null
        ? buildFrame(
            Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              child:
                  MessageMenu(
                    () => bodyText,
                    copyImage: copyImage,
                    quote: MessageQuote.handler(
                      widget.onQuote,
                      widget.role.name,
                    ),
                    reply: toolbar ? null : menu,
                    retry: toolbar ? null : retry,
                  ).wrap(
                    ClipRRect(
                      borderRadius: BorderRadius.circular(companion ? 0 : 12),
                      child: StickerImage(
                        remote: chat?.remote,
                        id: stickerId,
                        size: 120,
                      ),
                    ),
                  ),
            ),
            flat: true,
          )
        : voice?.clip == null || output == null || !VoiceOutput.supportsPlayback
        ? fallback()
        : ChatVoiceBubble(
            message: voice!,
            output: output,
            user: message.user,
            companion: companion,
            display: display,
            fallback: fallback(),
            playbackRate:
                output.settings.value
                        .forRole(widget.role.voiceOutput)
                        ?.usesPlaybackRate ==
                    true
                ? widget.role.voicePlaybackRate
                : 1,
            frame: (body, pointed) =>
                buildFrame(body, flat: true, bodyHasTail: pointed),
            onQuote: widget.onQuote == null
                ? null
                : (text, seconds) => widget.onQuote?.call(
                    MessageQuote(widget.role.name, '[语音 $seconds″] $text'),
                  ),
            onRetryTurn: retry,
            onRetry: chat == null
                ? null
                : (turn) async {
                    final role = widget.role;
                    final profile = output.settings.value.synthesis(
                      role.voiceOutput,
                      role.accountVoice,
                    );
                    if (profile == null) return false;
                    return output.regenerate(chat.remote, profile, voice, turn);
                  },
            onDelete: widget.onDeleteVoice == null
                ? null
                : () => widget.onDeleteVoice!(message),
          );
    if (!companion) return frame;
    return companionWidth(
      ReplyArrival(animate: _arrivingBubbles.remove(message.id), child: frame),
    );
  }
}

Widget companionWidth(Widget frame) => LayoutBuilder(
  builder: (_, constraints) {
    final width = constraints.maxWidth + 2 * MessageTimeline.horizontalInset;
    return OverflowBox(
      alignment: Alignment.topCenter,
      fit: OverflowBoxFit.deferToChild,
      minWidth: width,
      maxWidth: width,
      child: frame,
    );
  },
);

class _TraceBubble extends StatelessWidget {
  const _TraceBubble(this.process, this.body);
  final DshTurnProcess process;
  final Widget body;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // New steps update the detail sheet. Only the first or last step
      // changes whether the bubble needs a label.
      ValueListenableBuilder(
        valueListenable: process.hasContent,
        builder: (context, visible, _) {
          if (!visible) return const SizedBox.shrink();
          final muted = CompanionColors(context).muted;
          return CompanionPress(
            label: uiLabel(context, '查看本轮思考与工具调用'),
            scale: .98,
            tap: () => showDshTurnProcess(context, process),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Transform.translate(
                offset: const Offset(0, -1),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 3.5,
                  children: [
                    companionIcon(
                      'chevR',
                      10.5,
                      muted.withValues(alpha: muted.a * .72),
                    ),
                    Flexible(
                      child: Text(
                        uiLabel(context, '思考'),
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w500,
                          color: muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      body,
    ],
  );
}

class _DshReplyHeading extends StatefulWidget {
  const _DshReplyHeading({
    required this.companion,
    super.key,
    required this.signals,
    required this.clocks,
    required this.waiting,
    required this.display,
    required this.role,
    required this.rolePhoto,
  });

  final List<ValueListenable<bool>> signals;
  final bool companion;
  final List<ValueListenable<DateTime?>> clocks;
  final bool waiting;
  final ChatDisplay display;
  final ChatRole role;
  final ValueListenable<RolePhoto?>? rolePhoto;

  @override
  State<_DshReplyHeading> createState() => _DshReplyHeadingState();
}

class _DshReplyHeadingState extends State<_DshReplyHeading> {
  Listenable _listen() =>
      Listenable.merge([...widget.signals, ...widget.clocks]);
  late Listenable _content = _listen();

  @override
  void didUpdateWidget(_DshReplyHeading oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.signals, widget.signals) ||
        !listEquals(oldWidget.clocks, widget.clocks)) {
      _content = _listen();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _content,
    builder: (context, _) {
      if (!widget.signals.any((signal) => signal.value)) {
        return widget.waiting
            ? ReplyWaiting(height: messageAvatarSize(widget.display))
            : const SizedBox.shrink();
      }
      if (widget.companion) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.only(bottom: widget.display.social ? 0 : 7),
        child: MessageFrame(
          display: widget.display,
          role: widget.role,
          rolePhoto: widget.rolePhoto,
          user: false,
          flatBody: true,
          detachedHeading: true,
          time: widget.clocks
              .map((clock) => clock.value)
              .whereType<DateTime>()
              .firstOrNull,
          hasBody: false,
          body: const SizedBox.shrink(),
        ),
      );
    },
  );
}

class _ProcessRow extends StatelessWidget {
  const _ProcessRow({
    super.key,
    this.failure,
    this.retry,
    this.failureToolbar = false,
    required this.companion,
    required this.process,
    required this.display,
    required this.role,
    this.rolePhoto,
    this.showHeading = true,
  });

  final DshTurnProcess process;
  final bool companion;
  final ChatDisplay display;
  final ChatRole role;
  final ValueListenable<RolePhoto?>? rolePhoto;
  final bool showHeading;
  final ReplyMenu? failure;
  final VoidCallback? retry;
  final bool failureToolbar;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: process.hasContent,
    builder: (context, hasContent, _) => hasContent
        ? companion
              ? const SizedBox.shrink()
              : _processFrame(
                  menu: failure == null
                      ? null
                      : MessageMenu(() => '', reply: failure, retry: retry),
                  actions: failureToolbar && failure != null
                      ? MessageReplyActions(reply: failure, retry: retry)
                      : null,
                  display: display,
                  role: role,
                  rolePhoto: rolePhoto,
                  showHeading: showHeading,
                  child: DshProcessCapsule(process),
                )
        : const SizedBox.shrink(),
  );
}

Widget _processFrame({
  MessageMenu? menu,
  Widget? actions,
  required ChatDisplay display,
  required ChatRole role,
  ValueListenable<RolePhoto?>? rolePhoto,
  required bool showHeading,
  required Widget child,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 3),
  child: MessageFrame(
    display: display,
    role: role,
    rolePhoto: rolePhoto,
    user: false,
    flatBody: true,
    menu: menu,
    actions: actions,
    showHeading: showHeading,
    body: Align(alignment: AlignmentDirectional.centerStart, child: child),
  ),
);

Widget roleOpeningFrame(
  BuildContext context, {
  bool busy = false,
  required String text,
  required ChatRole role,
  required ValueListenable<RolePhoto?>? rolePhoto,
  required ChatDisplay display,
  required bool companion,
  required ReplyMenu? menu,
  required ValueChanged<MessageQuote>? onQuote,
  required ChatState? chat,
}) {
  final toolbar = !companion && display.replyToolbar;
  final session = 'opening:${chat?.openId}:${role.name}';
  return MessageFrame(
    companion: companion,
    firstInTimeline: true,
    display: display,
    role: role,
    rolePhoto: rolePhoto,
    user: false,
    body: SelectableMessage(
      child: Text(
        text,
        style: messageTextStyle(
          context,
          display,
          user: false,
          companion: companion,
        ),
      ),
    ),
    actions: toolbar
        ? MessageReplyActions(
            opening: true,
            busy: busy,
            text: text,
            copy: () => Clipboard.setData(ClipboardData(text: text)),
            reply: menu,
            voice: _replyVoice(
              chat?.voiceOutput,
              chat?.dshConnection,
              session,
              role,
              'role-opening',
              text,
            ),
          )
        : null,
    menu: chat == null
        ? null
        : MessageMenu(
            () => text,
            quote: MessageQuote.handler(onQuote, role.name),
            reply: toolbar ? null : menu,
            readAloud: toolbar
                ? null
                : _readingMenu(
                    chat.voiceOutput,
                    chat.dshConnection,
                    session,
                    role,
                    'role-opening',
                  ),
          ),
  );
}

Widget? _replyVoice(
  VoiceOutput? output,
  DshRemote? remote,
  String? session,
  ChatRole role,
  Object id,
  String body,
) =>
    output != null &&
        remote != null &&
        session != null &&
        VoiceOutput.supportsPlayback &&
        body.trim().isNotEmpty
    ? VoiceReadAloudButton(
        output,
        remote,
        role.voiceOutput,
        '$session:$id',
        body,
        selection: role.accountVoice,
        playbackRate: role.voicePlaybackRate,
      )
    : null;

class _DshRow extends StatelessWidget {
  const _DshRow(
    this.row, {
    this.stageText,
    this.reaction,
    this.companion = false,
    this.firstInTimeline = false,
    super.key,
    required this.display,
    required this.role,
    this.rolePhoto,
    this.userText,
    this.loadAttachmentImage,
    this.previewFiles,
    this.timeAnchor,
    this.processHeading,
    this.showHeading = true,
    this.arrive = false,
    this.embedded = false,
    this.atTimelineEnd = false,
    this.onQuote,
    this.onEdit,
    this.onRetry,
    this.turnFooter,
    this.voiceOutput,
    this.voiceRemote,
    this.voiceSession,
    this.tailText,
    this.replyMenu,
    this.replyTime,
    this.busy = false,
  });
  final bool busy;
  final ReplyMenu? replyMenu;
  final DateTime? replyTime;

  final DshChatRow row;
  final ValueListenable<MessageReaction?>? reaction;
  final String? tailText;
  final String? stageText;
  final bool companion;
  final bool firstInTimeline;
  final ChatDisplay display;
  final ChatRole role;
  final ValueListenable<RolePhoto?>? rolePhoto;
  final String Function(String)? userText;
  final LoadAttachmentImage? loadAttachmentImage;
  final List<ChatAttachment>? previewFiles;
  final ValueChanged<MessageQuote>? onQuote;
  final VoidCallback? onEdit, onRetry;
  final Widget Function(int turn, String text)? turnFooter;
  final VoiceOutput? voiceOutput;
  final DshRemote? voiceRemote;
  final String? voiceSession;
  final Widget? timeAnchor;
  final ValueListenable<bool>? processHeading;
  final bool showHeading, arrive, embedded, atTimelineEnd;

  @override
  Widget build(BuildContext context) {
    final user = row.kind == 'user' || row.kind == 'steering';
    final assistant = row.kind == 'assistant-step';
    if (row.kind == 'turn-tail') {
      final toolbar = !companion && display.replyToolbar;
      if (!toolbar && turnFooter == null) return const SizedBox.shrink();
      // DSH puts reply actions at the closing turn node. It has no visible
      // details card. The closing blocks also identify the exact copy source.
      final closing = row.data['closing'] as DshJson?;
      final body =
          tailText ??
          (closing?['blocks'] as List? ?? const [])
              .cast<DshJson>()
              .where((block) => block['kind'] == 'text')
              .map((block) => block['text'])
              .join();
      final output = voiceOutput;
      final remote = voiceRemote;
      final session = voiceSession;
      final turn = closing?['turn'];
      final footer = turn is int ? turnFooter?.call(turn, body) : null;
      if (!toolbar) return footer ?? const SizedBox.shrink();
      final empty = body.trim().isEmpty;
      if (empty && (!row.stopped || tailText == '')) {
        return footer ?? const SizedBox.shrink();
      }
      final actions = MessageReplyActions(
        busy: busy,
        copy: empty
            ? null
            : () => unawaited(Clipboard.setData(ClipboardData(text: body))),
        retry: onRetry,
        reply: replyMenu,
        text: empty ? '' : body,
        time: replyTime ?? row.messageTime,
        voice: _replyVoice(
          output,
          remote,
          session,
          role,
          row.processTurn ?? row.key,
          body,
        ),
      );
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: embedded
              ? EdgeInsets.zero
              : EdgeInsetsDirectional.only(
                  start: display.social && display.showAvatars
                      ? messageAvatarSize(display) + messageAvatarGap - 6
                      : 0,
                  bottom: atTimelineEnd ? 0 : 12,
                ),
          child: footer == null
              ? actions
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [footer, actions],
                ),
        ),
      );
    }
    if (!user && !assistant) return const SizedBox.shrink();
    final parsed = user
        ? splitMessageQuote(userText?.call(row.text) ?? row.text)
        : null;
    final body = stageText ?? parsed?.body ?? row.text;
    final attachments = user
        ? previewFiles ?? row.attachments
        : const <ChatAttachment>[];
    final hasBody = stageText != null || body.trim().isNotEmpty;
    if (!hasBody && attachments.isEmpty) return const SizedBox.shrink();
    if (traceDsh && assistant) {
      developer.Timeline.instantSync(
        'Relink/DSH body',
        arguments: {'length': body.length, 'live': row.live},
      );
    }
    final style = messageTextStyle(
      context,
      display,
      user: user,
      companion: companion,
    );
    final content = Builder(
      builder: (bodyContext) {
        final revealBackground = assistant && display.bubbles
            ? replyRevealColor(bodyContext)
            : null;
        if (assistant && row.markdown.isNotEmpty) {
          return StreamingReply(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                for (final entry in row.markdown.entries)
                  DshMarkdown(
                    entry.value,
                    key: ValueKey(entry.key),
                    style: style,
                    live: row.live,
                    revealBackground: revealBackground,
                    animateFirstText:
                        arrive ||
                        row.firstLiveText ||
                        row.newMarkdownDocuments.contains(entry.key),
                  ),
              ],
            ),
          );
        }
        final text = Text(body, style: style, textAlign: TextAlign.start);
        if (user) return SelectableMessage(onTap: onEdit, child: text);
        if (assistant && row.live) {
          return StreamingReplyText(
            background: revealBackground,
            animateFirstText: arrive || row.firstLiveText,
            child: text,
          );
        }
        return row.live ? text : SelectableMessage(child: text);
      },
    );
    if (embedded) return content;
    Widget frame(Widget child, {bool? showHeading}) => MessageFrame(
      companion: companion,
      firstInTimeline: firstInTimeline,
      display: display,
      role: role,
      rolePhoto: rolePhoto,
      user: user,
      body: child,
      quote: parsed?.quote,
      reaction: reaction,
      hasBody: hasBody,
      media: attachments.isEmpty
          ? null
          : MessageAttachments(
              files: attachments,
              loadImage: loadAttachmentImage,
            ),
      showHeading: showHeading ?? this.showHeading,
      onTap: onEdit,
      menu:
          !row.live &&
              (onQuote != null ||
                  onEdit != null ||
                  onRetry != null ||
                  replyMenu != null ||
                  (assistant && !display.replyToolbar))
          ? MessageMenu(
              () => body,
              quote: MessageQuote.handler(onQuote, user ? '自己' : role.name),
              edit: onEdit,
              reply: replyMenu,
              retry: onRetry,
              readAloud: assistant && !companion && !display.replyToolbar
                  ? _readingMenu(
                      voiceOutput,
                      voiceRemote,
                      voiceSession,
                      role,
                      row.processTurn ?? row.key,
                    )
                  : null,
            )
          : null,
      time: row.messageTime,
      timeAnchor: timeAnchor,
    );
    final result = Padding(
      padding: EdgeInsets.only(
        bottom: user && !companion && !atTimelineEnd ? 16 : 0,
      ),
      child: processHeading == null || !showHeading
          ? assistant && !showHeading
                ? ReplyArrival(animate: arrive, child: frame(content))
                : frame(content)
          : ValueListenableBuilder(
              valueListenable: processHeading!,
              child: content,
              builder: (_, hasHeading, body) =>
                  frame(body!, showHeading: !hasHeading),
            ),
    );
    return companion ? companionWidth(result) : result;
  }
}
