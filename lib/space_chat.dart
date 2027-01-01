part of 'chat_state.dart';

extension _SpaceChat on ChatState {
  Conversation? _spaceRecord(String id) {
    if (_disposed) return null;
    final record = identical(_indexedHistory, conversations)
        ? _conversationById[id]
        : conversations.where((c) => c.id == id).firstOrNull;
    return record != null &&
            record.workId == null &&
            record.dshOrigin == dshOrigin
        ? record
        : null;
  }

  void _checkTarget(Conversation record) {
    if (_disposed ||
        _connecting ||
        _rewritingDsh ||
        _changingPermission ||
        _changingModel ||
        _deleting.contains(record.id) ||
        _deletingRole == record.role ||
        !identical(record, _spaceRecord(record.id))) {
      throw const SpaceError('会话已变化或正在处理其他操作');
    }
  }

  Future<Conversation> _createSpaceChat(String roleName, String? title) async {
    if (_disposed ||
        _deletingRole != null ||
        _roleWrite != null ||
        _rewritingDsh ||
        _connecting ||
        dshConnection == null) {
      throw const SpaceError('聊天服务暂不可用');
    }
    final record = Conversation(
      _id(),
      roleName,
      [if (roleOpening(role(roleName)) case final opening?) opening],
      label: title,
      dshOrigin: dshOrigin,
      updatedAt: DateTime.now().toUtc(),
    );
    await _saveRevision(record, null);
    return record;
  }

  String _submitSpaceMessage(Conversation record, String text) {
    _checkTarget(record);
    if (_reply != null || _companionQueues.isNotEmpty || _roleWrite != null) {
      throw const SpaceError('请等当前回复结束');
    }
    if (record.dshOrigin == null || dshConnection == null) {
      throw const SpaceError('聊天服务未连接');
    }
    final input = _id();
    _submitChat(
      record,
      text.trim(),
      replyModeForRole(record.role) == ReplyMode.companion,
      input,
    );
    return input;
  }

  String? _activeInput(String id) {
    if (_reply?.conversation == id) return _reply!.inputId;
    return _companionQueues[id]?.pending.firstOrNull;
  }

  bool _stopSpaceMessage(Conversation record, String input) {
    if (_activeInput(record.id) != input ||
        (_companionQueues[record.id]?.pending.length ?? 0) > 1 ||
        (_reply?.companionInputs?.length ?? 0) > 1 ||
        (_reply?._dsh?.steered.isNotEmpty ?? false) ||
        _reply != null &&
            (_reply!.conversation != record.id ||
                _companionQueues.containsKey(record.id)))
      return false;
    _stopConversation(record.id, record);
    return true;
  }

  Future<DshChat> _spaceSource(
    Conversation record,
    Iterable<Message> messages,
  ) async {
    _checkTarget(record);
    final session = record.dshSession;
    final remote = dshConnection;
    if (session == null || remote == null) throw const SpaceError('聊天服务未连接');
    final official = _watchDsh(remote, session);
    final nodes = official.nodes;
    await official
        .waitFor((s) => (s['facts'] as DshJson?)?['openState'] == 'open')
        .timeout(const Duration(seconds: 15));
    while (nodes.hasMore.value && !_spaceLoaded(nodes, messages)) {
      if (_spaceRecord(record.id)?.dshSession != session)
        throw const SpaceError('会话已变化');
      await official.older();
    }
    return official;
  }
}

bool _spaceLoaded(DshChatNodes nodes, Iterable<Message> messages) {
  bool missing(Message m) {
    // An unconfirmed input can still be queued locally. Paging backwards
    // cannot locate it and would load the entire transcript on send.
    if (m.user && m.inputPart != null)
      return nodes.userInput(m.batch ?? m.id) == null;
    final step = m.companionBubble?.step ?? m.dshReply;
    if (step != null) return !nodes.hasRow(step);
    return !m.user && m.batch != null && nodes.userInput(m.batch!) == null;
  }

  return !messages.any(missing);
}

class _SpaceSignal extends ChangeNotifier {
  bool get empty => !hasListeners;
  bool queued = false;
  void changed() {
    if (queued) return;
    queued = true;
    scheduleMicrotask(() {
      queued = false;
      if (hasListeners) notifyListeners();
    });
  }
}

String _spaceCursor(Conversation record, DshChatNodes? nodes) =>
    '${identityHashCode(record.messages)}:${nodes?.cursor?['epoch']}:${nodes?.cursor?['version']}';

class _SpaceWatch {
  _SpaceWatch(this.chat, Conversation record, String? cursor, this.deliver)
    : id = record.id,
      previous = record,
      signal = chat._spaceSignals.putIfAbsent(record.id, _SpaceSignal.new) {
    signal.addListener(_update);
    _bind();
    if (cursor != null &&
        cursor !=
            _spaceCursor(record, chat.officialChat(record.dshSession)?.nodes)) {
      send({'kind': 'refresh'});
    }
  }
  final ChatState chat;
  final String id;
  final void Function(SpaceMap, String?) deliver;
  void send(SpaceMap data) => deliver(data, input);
  final _SpaceSignal signal;
  Conversation previous;
  ActiveReply? active;
  String? input;
  DshChatNodes? nodes;
  StreamSubscription<({DshChatRow row, String text, bool append})>?
  subscription;
  String? step;
  bool stopped = false;
  bool disposed = false;
  void _bind() {
    final reply = chat.reply;
    active = reply?.conversation == id ? reply : null;
    input = chat._activeInput(id);
    final next = active?._dsh?.chat?.nodes;
    if (identical(nodes, next)) return;
    subscription?.cancel();
    nodes = next;
    step = null;
    if (next == null || active!.isCompanion) return;
    // The host already sends a suffix. No history, role or subscriber scan per token.
    subscription = next.visibleText.listen((update) {
      final turn = input == null ? null : next.userInput(input!)?.processTurn;
      if (disposed ||
          turn == null ||
          turn != update.row.processTurn ||
          !identical(chat.reply, active))
        return;
      final append = update.append && step == update.row.key;
      step = update.row.key;
      send({
        'kind': append ? 'append' : 'replace',
        'messageId': active!.message,
        'text': append ? update.text : update.row.text,
      });
    });
  }

  void _update() {
    if (disposed) return;
    final record = chat._spaceRecord(id);
    if (record == null) {
      send({'kind': 'removed'});
      dispose();
      return;
    }
    final old = input;
    final prior = active;
    final oldNodes = nodes;
    _bind();
    final changed = previous.messages != record.messages;
    previous = record;
    if (old != null && old != input) {
      final turn = oldNodes?.userInput(old)?.processTurn;
      final failed =
          record.failures[old] != null || oldNodes?.turnFailure(turn) != null;
      deliver({
        'kind': stopped || prior?._dsh?.stopping == true
            ? 'stopped'
            : failed
            ? 'failed'
            : 'done',
      }, old);
      stopped = false;
    } else if (changed &&
        (active == null || active!.isCompanion || old != input)) {
      send({'kind': 'refresh'});
    }
  }

  void dispose() {
    if (disposed) return;
    disposed = true;
    subscription?.cancel();
    signal.removeListener(_update);
    if (signal.empty) {
      chat._spaceSignals.remove(id);
    }
  }
}
