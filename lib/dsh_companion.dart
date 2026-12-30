import 'dart:async';

import 'companion_reply.dart';
import 'dsh_chat.dart';
import 'rich_message.dart';
import 'sticker_message.dart';
import 'voice_output.dart' show voiceLine;

typedef DshCompanionBubble = ({String step, int index});
typedef DshCompanionParagraph = ({int index, String text});
typedef PreparedCompanionParagraph = ({
  DshCompanionParagraph paragraph,
  Object? media,
});

Future<void>? publishCompanionParagraphs(
  List<DshCompanionParagraph> paragraphs, {
  required bool Function() isActive,
  required FutureOr<Object?> Function(DshCompanionParagraph) prepare,
  required void Function(List<PreparedCompanionParagraph>) publish,
}) {
  final ready = <PreparedCompanionParagraph>[];
  final remaining = paragraphs.iterator;
  void flush() {
    if (ready.isNotEmpty && isActive()) publish(ready);
    ready.clear();
  }

  Future<void> finish(Future<Object?> pending) async {
    while (isActive()) {
      final paragraph = remaining.current;
      final media = await pending;
      if (!isActive()) return;
      ready.add((paragraph: paragraph, media: media));
      var waiting = false;
      while (remaining.moveNext()) {
        final next = prepare(remaining.current);
        if (next is Future<Object?>) {
          pending = next;
          waiting = true;
          break;
        }
        ready.add((paragraph: remaining.current, media: next));
      }
      flush();
      if (!waiting) return;
    }
  }

  // A plain-text batch stays synchronous. Only a completed paragraph with
  // pending media puts that paragraph and the following ones in the queue.
  while (isActive() && remaining.moveNext()) {
    final next = prepare(remaining.current);
    if (next is Future<Object?>) {
      flush();
      return finish(next);
    }
    ready.add((paragraph: remaining.current, media: next));
  }
  flush();
  return null;
}

Future<void> deliverDshCompanion({
  required DshChat chat,
  required int previousTurn,
  int? acceptedTurn,
  required CompanionPacing? pacing,
  required bool Function() isActive,
  required Future<void> Function() submit,
  required void Function(int) onTurn,
  required Future<void>? Function(DshChatRow, List<DshCompanionParagraph>, bool)
  onBubbles,
  required Future<void> Function() onClosed,
  required void Function(String) onNotice,
  bool synthesizesVoice = false,
  Iterable<DshCompanionBubble> restored = const [],
}) async {
  final nodes = chat.nodes;
  final after = acceptedTurn == null ? previousTurn : acceptedTurn - 1;
  final publishedSteps = <String>{};
  final sentBubbles = restored.toSet();
  final delivery = Object();
  var stagedDelivery = Future<void>.value();
  var staged = 0;
  Future<void>? pendingDelivery;
  DshChatRow? finalReply;
  int? turn;

  void markTurn() {
    if (turn != null) return;
    final latest = nodes.state.value['latestTurn'] as DshJson?;
    final candidate = acceptedTurn ?? latest?['id'] as int?;
    if (candidate == null || candidate <= after) return;
    turn = candidate;
    onTurn(candidate);
  }

  void publish(DshChatRow step, int start, List<String> bubbles, bool stage) {
    if (!isActive()) return;
    final additions = <DshCompanionParagraph>[];
    for (final (offset, bubble) in bubbles.indexed) {
      final index = start + offset;
      if (sentBubbles.add((step: step.key, index: index))) {
        additions.add((index: index, text: bubble));
      }
    }
    if (additions.isEmpty) return;
    // Complete paragraphs are published synchronously until one needs a
    // resource lookup. Later paragraphs keep their place behind that lookup.
    if (pendingDelivery case final pending?) {
      pendingDelivery = pending.then((_) async {
        if (isActive()) await onBubbles(step, additions, stage);
      });
    } else {
      pendingDelivery = onBubbles(step, additions, stage);
    }
  }

  Future<void> deliver(DshChatRow step, {bool stage = false}) async {
    if (pacing == null) {
      publish(step, 0, step.companionReplies, stage);
      return;
    }
    for (final (index, bubble) in step.companionReplies.indexed) {
      if (!isActive()) return;
      if (sentBubbles.contains((step: step.key, index: index))) continue;
      // Only an unpublished paragraph starts a timer. Deltas and layout never restart it.
      if ((!stage || index != 0) &&
          !(synthesizesVoice && voiceLine(bubble) != null)) {
        await pacing.wait(
          stickerSelection(bubble) == null && richCardSelection(bubble) == null
              ? bubble
              : '',
        );
      }
      publish(step, index, [bubble], stage);
      if (pendingDelivery case final pending?) await pending;
    }
  }

  bool belongs(DshChatRow row) =>
      row.turn != null &&
      row.turn! > after &&
      (acceptedTurn == null || row.turn == acceptedTurn);

  void readLive(DshChatRow row, int start, List<String> bubbles) {
    if (!belongs(row) || bubbles.isEmpty) return;
    markTurn();
    publish(row, start, bubbles, false);
  }

  void readStep(DshChatRow row) {
    if (!belongs(row) || !publishedSteps.add(row.key)) return;
    if (!row.content.any((block) => block['kind'] == 'tool-call')) {
      finalReply = row;
      return;
    }
    markTurn();
    if (row.companionReplies.isEmpty) return;
    if (pacing == null) {
      publish(row, 0, row.companionReplies, true);
    } else {
      staged++;
      stagedDelivery = stagedDelivery.then((_) async {
        await deliver(row, stage: true);
        staged--;
      });
    }
  }

  nodes.state.addListener(markTurn);
  nodes.onSettledStep = readStep;
  if (pacing == null) nodes.onLiveCompanionBubbles = readLive;
  try {
    if (acceptedTurn != null) {
      for (final key in nodes.order.value) {
        final row = nodes.row(key).value;
        if (row == null || row.kind != 'assistant-step' || !belongs(row)) {
          continue;
        }
        if (row.live) {
          if (pacing == null) readLive(row, 0, nodes.liveCompanionBubbles(row));
        } else if (row.hasMessageText) {
          readStep(row);
        }
      }
    }
    await submit();
    final completed = await chat.waitForTurn(
      previousTurn,
      acceptedTurn: acceptedTurn,
    );
    markTurn();
    final last = finalReply;
    final remaining =
        last != null &&
        last.companionReplies.isNotEmpty &&
        !sentBubbles.contains((
          step: last.key,
          index: last.companionReplies.length - 1,
        ));
    if (isActive() && (remaining || pendingDelivery != null || staged > 0)) {
      nodes.replyOutput.track(delivery, true);
    }
    await onClosed();
    await stagedDelivery;
    if (pendingDelivery case final pending?) await pending;
    final tail = completed['latestTurn'] as DshJson;
    if (tail['reason'] case {
      'kind': final String reason,
    } when reason != 'completed') {
      if (isActive() &&
          !const {'cancelled', 'aborted', 'interrupted'}.contains(reason))
        onNotice('DSH 结束了这次回复（$reason）');
      return;
    }
    if (finalReply case final step? when step.companionReplies.isNotEmpty) {
      await deliver(step);
      if (pendingDelivery case final pending?) await pending;
    } else if (isActive() && sentBubbles.isEmpty) {
      onNotice('AI 这次没有给出可显示的回复');
    }
  } finally {
    nodes.replyOutput.track(delivery, false);
    pacing?.cancel();
    nodes.onSettledStep = null;
    nodes.onLiveCompanionBubbles = null;
    nodes.state.removeListener(markTurn);
  }
}
