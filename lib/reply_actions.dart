part of 'chat_state.dart';

enum ReplyAction { branch, edit, delete }

extension ReplyActions on ChatState {
  Future<String?> reviseOpening(
    ReplyAction action, {
    required String conversation,
    required String openingRole,
    required String expected,
    String? replacement,
  }) async {
    final record = current;
    final opening = record == null
        ? roleOpening(role(openingRole))
        : record.messages.firstOrNull;
    if (_disposed ||
        conversation != _openId ||
        activeRole != openingRole ||
        (record == null && conversation.isNotEmpty) ||
        opening == null ||
        opening.id != 'role-opening' ||
        opening.text != expected ||
        _reply != null ||
        _rewritingDsh ||
        _changingPermission ||
        _deletingRole == openingRole ||
        _deleting.contains(conversation) ||
        _companionQueues.containsKey(conversation)) {
      throw const DshRemoteError('message', '消息已变化，请重新选择');
    }
    final next = replacement?.trim();
    if (action == ReplyAction.edit &&
        (next == null || next.isEmpty || next == expected))
      return null;
    final branch = action == ReplyAction.branch;
    final messages = <Message>[
      if (branch) opening,
      if (action == ReplyAction.edit)
        Message(opening.id, next!, user: false, sentAt: opening.sentAt),
      if (!branch && record != null) ...record.messages.skip(1),
    ];
    final create = record == null || branch;
    final updated = create
        ? Conversation(
            _id(),
            openingRole,
            List.unmodifiable(messages),
            label: branch ? '分支 · $openingRole' : null,
            dshOrigin:
                record?.dshOrigin ??
                dshOrigin ??
                (localDshEnabled ? ChatState._localDshId : null),
            modelSelection: modelSelection,
            modelParameters: record?.modelParameters ?? _draftModelParameters,
            pendingPermission: branch ? null : _draftPermission,
            updatedAt: DateTime.now().toUtc(),
          )
        : record.withMessages(List.unmodifiable(messages));
    _setRevisingReply(true);
    try {
      await _saveRevision(updated, create ? null : record);
      return create ? updated.id : null;
    } finally {
      if (!_disposed) _setRevisingReply(false);
    }
  }

  Future<void> _saveRevision(
    Conversation revised,
    Conversation? previous,
  ) async {
    _replace(revised);
    final saved = Completer<void>();
    _pendingChatSaves.add(saved);
    _saveChats();
    try {
      await saved.future;
    } catch (_) {
      if (!_disposed) {
        if (previous == null) {
          _conversations.value = List.unmodifiable(
            conversations.where((c) => c.id != revised.id),
          );
        } else {
          _replace(previous);
        }
      }
      rethrow;
    }
  }

  Future<String?> reviseReply(
    ReplyAction action, {
    required String conversation,
    required String expected,
    String? replacement,
    DshChat? source,
    DshChatRow? input,
    Message? message,
    bool wholeReply = false,
    Conversation? targetRecord,
  }) async {
    Conversation? selected() => targetRecord == null ? current : _spaceRecord(conversation);
    final record = selected();
    if (targetRecord != null && !identical(record, targetRecord)) {
      throw const DshRemoteError('message', '消息已变化，请重新选择');
    }
    const stale = DshRemoteError('message', '消息已变化，请重新选择');
    if (record == null ||
        conversation != record.id ||
        _disposed ||
        _reply != null ||
        _rewritingDsh ||
        _connecting ||
        _changingPermission ||
        _deleting.contains(record.id) ||
        _companionQueues.containsKey(record.id) ||
        record.dshSession != source?.sessionId ||
        source != null &&
            (!source.messageActions.value ||
                !identical(source.remote, _remote) ||
                !identical(officialChat(record.dshSession), source)))
      throw stale;
    final branch = action == ReplyAction.branch;
    final deleting = action == ReplyAction.delete;
    final next = replacement?.trim();
    if (action == ReplyAction.edit &&
        (next == null || next.isEmpty || next == expected))
      return null;
    final messages = record.messages;
    final request = input?.inputRequestId;
    final position = message != null
        ? messages.indexWhere((m) => m.id == message.id)
        : messages.indexWhere((m) => m.user && m.id == request);
    if (position < 0) throw stale;
    final index = message == null ? position + 1 : position;
    final target = request == null ? null : source?.nodes.userInput(request);
    final deleteStopped =
        deleting &&
        message == null &&
        target != null &&
        target.stopped &&
        target.data['seq'] == input?.data['seq'] &&
        !messages[position].stoppedReplyDeleted;
    Message markDeleted() => Message.fromJson(
      messages[position].toJson()..['stoppedReplyDeleted'] = true,
    );
    // Stopping during reasoning leaves no assistant message to revise in DSH.
    // Keep the dismissal on its input so retries and branches follow that input.
    if (deleteStopped && expected.isEmpty) {
      if ((index < messages.length && !messages[index].user) ||
          source!.nodes.process(target.processTurn)?.hasReplyText != false) {
        throw stale;
      }
      final revised = record.withMessages(
        [...messages]..[position] = markDeleted(),
      );
      _setRevisingReply(true);
      try {
        await _saveRevision(revised, record);
      } finally {
        if (!_disposed) _setRevisingReply(false);
      }
      return null;
    }
    if (index >= messages.length || messages[index].user) throw stale;
    final original = messages[index];
    final ref = original.companionBubble;
    final stepKey = ref?.step ?? original.dshReply;
    final row = stepKey == null ? null : source?.nodes.row(stepKey).value;
    final card = original.richMessage;
    final batch = wholeReply && request != null
        ? messages
              .where(
                (m) =>
                    !m.user && m.batch == request && m.companionBubble != null,
              )
              .toList()
        : const <Message>[];
    final grouped =
        batch.length > 1 || batch.length == 1 && original.plainReply;
    final earlier = <DshJson>[];
    if (wholeReply && (batch.isEmpty || batch.last.id != original.id))
      throw stale;
    final publication = original.isPublication;
    if (publication) {
      if (source == null ||
          request == null ||
          target == null ||
          target.data['seq'] != input?.data['seq'] ||
          target.data['seq'] is! int ||
          original.batch != request ||
          (expected != card!.summary && expected != card.answerText) ||
          !(branch || deleting))
        throw stale;
    } else if (grouped) {
      if (row == null ||
          source == null ||
          ref == null ||
          Message.batchText(batch, source.nodes) != expected ||
          action == ReplyAction.edit && !batch.every((m) => m.plainReply)) {
        throw stale;
      }
      final seen = <String>{ref.step};
      for (final part in batch) {
        final key = part.companionBubble!.step;
        if (!seen.add(key)) continue;
        final prior = source.nodes.row(key).value;
        if (prior == null ||
            prior.live ||
            prior.processTurn != row.processTurn ||
            prior.data['step'] is! int)
          throw stale;
        earlier.add({'step': prior.data['step'], 'expected': prior.text});
      }
    } else if ((card?.answerText ?? original.replyText(source?.nodes)) !=
            expected ||
        expected.trim().isEmpty ||
        original.voice != null ||
        (card != null &&
            (!card.isAnswerCard ||
                !Message.isAssistantMediaGroup(original.companionGroup) ||
                ref == null ||
                row == null ||
                richCardSelection(
                      row.companionReplies.elementAtOrNull(ref.index) ?? '',
                    ) !=
                    card.id)) ||
        (original.stickerId != null &&
            (action == ReplyAction.edit ||
                ref == null ||
                row == null ||
                stickerSelection(
                      row.companionReplies.elementAtOrNull(ref.index) ?? '',
                    ) ==
                    null)))
      throw stale;
    String? changed = branch || deleting ? null : next;
    if (!grouped && ref != null) {
      if (row == null || original.batch != request) throw stale;
      final parts = [...row.companionReplies];
      if (branch) {
        parts.length = ref.index + 1;
      } else if (deleting) {
        parts.removeAt(ref.index);
      } else {
        if (companionBubbles(next!).length != 1)
          throw const DshRemoteError('message', '单个气泡内请勿插入空行');
        parts[ref.index] = next;
      }
      changed = parts.join('\n\n');
    }
    final replaceBatch = grouped && !branch;
    final count = replaceBatch && !deleting
        ? companionBubbles(next!).length
        : 0;
    final result = <Message>[
      for (final prior in messages.take(deleteStopped ? position : index))
        if (!replaceBatch ||
            prior.user ||
            prior.batch != request ||
            !deleting && prior.processTurn != null)
          prior,
      if (deleteStopped) markDeleted(),
      if (replaceBatch)
        for (var i = 0; i < count; i++)
          Message(
            i < batch.length ? batch[i].id : _id(),
            '',
            user: false,
            sentAt: batch.elementAtOrNull(i)?.sentAt ?? original.sentAt,
            batch: request,
            companionGroup: original.companionGroup,
            companionBubble: (step: ref!.step, index: i),
          )
      else if (!deleting)
        if (source == null && !branch)
          Message(original.id, next!, user: false, sentAt: original.sentAt)
        else if (card != null && action == ReplyAction.edit)
          Message.fromJson(original.toJson()..remove('rich'))
        else
          original,
      if (!branch)
        for (final later in messages.skip(index + 1))
          if (deleting &&
              ref != null &&
              later.companionBubble?.step == ref.step &&
              later.companionBubble!.index > ref.index)
            Message.fromJson({
              ...later.toJson(),
              'bubble': later.companionBubble!.index - 1,
            })
          else
            later,
    ];
    if (deleting &&
        (original.stickerId != null || card != null) &&
        Message.isAssistantMediaGroup(original.companionGroup) &&
        !result.any(
          (m) =>
              m.companionGroup == original.companionGroup &&
              m.processTurn == null,
        )) {
      result.removeWhere((m) => m.companionGroup == original.companionGroup);
    }
    String? session;
    _setRevisingReply(true);
    try {
      if (publication && deleting) {
        // The delivered card lives in the conversation. Keep the tool result and
        // immutable file intact for the model and for existing branches.
        final last = result.lastOrNull;
        final preview = last?.replyText(source!.nodes);
        await _saveRevision(
          record.withMessages(
            result,
            inboxPreview: last == null || preview == null
                ? null
                : (messageId: last.id, text: companionInboxPreview(preview)),
          ),
          record,
        );
        return null;
      }
      if (source != null) {
        final seq = input?.data['seq'];
        if (seq is! int ||
            request == null ||
            !publication &&
                (row == null ||
                    row.live ||
                    row.processTurn != input!.processTurn))
          throw stale;
        session = await source.remote.changeReply(
          source.sessionId,
          seq,
          request,
          publication ? 'branchTurn' : action.name,
          publication ? expected : row!.text,
          step: row?.data['step'] as int?,
          earlier: earlier,
          text: changed,
        );
        if (_disposed ||
            selected()?.id != record.id ||
            selected()?.dshSession != source.sessionId ||
            !identical(_remote, source.remote))
          throw stale;
        final loaded = _watchDsh(source.remote, session);
        await loaded.waitFor(
          (state) => (state['facts'] as DshJson?)?['openState'] == 'open',
        );
        if (_disposed ||
            selected()?.id != record.id ||
            selected()?.dshSession != source.sessionId ||
            !identical(_remote, source.remote))
          throw stale;
      }
      final id = branch ? _id() : record.id;
      final last = result.lastOrNull;
      final preview = last?.replyText(
        session == null ? null : officialChat(session)?.nodes,
      );
      final revised = Conversation(
        id,
        record.role,
        List.unmodifiable(result),
        dshOrigin: record.dshOrigin,
        dshSession: session,
        workId: record.workId,
        dshWorkspace: record.dshWorkspace,
        label: branch ? '分支 · ${record.title}' : record.label,
        dshTitle: record.dshTitle,
        modelSelection: record.modelSelection,
        modelParameters: record.modelParameters,
        pinned: !branch && record.pinned,
        updatedAt: DateTime.now().toUtc(),
        pendingPermission: branch ? null : record.pendingPermission,
        failures: branch
            ? {
                for (final m in result)
                  if (m.user && record.failures.containsKey(m.batch ?? m.id))
                    m.batch ?? m.id: record.failures[m.batch ?? m.id],
              }
            : record.failures,
        inboxPreview: preview == null || last == null
            ? null
            : (messageId: last.id, text: companionInboxPreview(preview)),
      );
      await _saveRevision(revised, branch ? null : record);
      if (!branch &&
          source != null &&
          !_disposed &&
          identical(_dshChats[source.sessionId], source)) {
        _dshChats.remove(source.sessionId);
        SchedulerBinding.instance.addPostFrameCallback((_) => source.dispose());
      }
      return branch ? id : null;
    } catch (_) {
      if (!_disposed &&
          session != null &&
          !conversations.any((item) => item.dshSession == session)) {
        final unused = _dshChats.remove(session);
        if (unused != null) {
          SchedulerBinding.instance.addPostFrameCallback(
            (_) => unused.dispose(),
          );
        }
      }
      rethrow;
    } finally {
      if (!_disposed) {
        _setRevisingReply(false);
      }
    }
  }
}
