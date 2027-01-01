part of 'chat_state.dart';

typedef SpaceConsent =
    Future<bool> Function(String action, String details, bool destructive);

class SpaceApi extends SpaceHost with _SpaceMedia {
  SpaceApi(
    this.chat, {
    required this.approve,
    required this.emit,
    required this.isCurrent,
  });
  final ChatState chat;
  final SpaceConsent approve;
  final void Function(SpaceMap) emit;
  final bool Function() isCurrent;
  final _grants = <String>{};
  final _requests = <String, ({String fingerprint, Future<Object?> result})>{};
  final _sent = <String, ({String input, String request})>{};
  final _watches = <int, _SpaceWatch>{};
  bool _disposed = false, _confirming = false;
  int _pending = 0;

  void dispose() {
    _disposed = true;
    _disposeMedia();
    for (final watch in _watches.values) {
      watch.dispose();
    }
    _watches.clear();
    _requests.clear();
    _grants.clear();
    _sent.clear();
  }

  bool unsubscribe(int stream) {
    _watches.remove(stream)?.dispose();
    return true;
  }

  void _check() {
    if (_disposed || chat._disposed || !isCurrent())
      throw const SpaceError('空间已关闭或已更新');
  }

  @override
  FutureOr<Object?> invoke(
    String method,
    SpaceMap args,
    FutureOr<Object?> Function(SpaceMap) run,
  ) {
    _check();
    final key = args['requestId'] as String?;
    if (key == null || method == 'chat.stop')
      return _execute(method, args, run, false);
    final fingerprint = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              method,
              Map.fromEntries(
                args.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
              ),
            ]),
          ),
        )
        .toString();
    final prior = _requests[key];
    if (prior != null) {
      if (prior.fingerprint != fingerprint)
        throw const SpaceError('请求编号已用于另一项操作');
      return prior.result;
    }
    if (_requests.length >= 512) throw const SpaceError('请重新打开空间后继续');
    final task = _execute(method, args, run, true);
    _requests[key] = (fingerprint: fingerprint, result: task);
    return task;
  }

  Future<Object?> _execute(
    String method,
    SpaceMap args,
    FutureOr<Object?> Function(SpaceMap) run,
    bool write,
  ) async {
    if (_pending >= 12) throw const SpaceError('空间请求过多');
    _pending++;
    try {
      final target = args.containsKey('chatId') ? _record(args) : null;
      final role = args.containsKey('roleId') ? _role(args) : null;
      final scope = switch (method) {
        'roles.list' || 'roles.groups' => 'roles',
        'media.read' => 'originals:${target!.id}',
        'roles.get' || 'roles.image' => '$method:${args['roleId']}',
        'chats.list' => 'chats:${args['roleId']}',
        'chats.get' => 'info:${target!.id}',
        'chat.history' || 'chat.watch' || 'chat.status' => 'read:${target!.id}',
        _ => null,
      };
      final files = args.containsKey('attachments')
          ? _files(args)
          : const <ChatAttachment>[];
      if (method == 'chat.send' &&
          files.isEmpty &&
          (args['text'] as String? ?? '').trim().isEmpty)
        throw const SpaceError('请填写文字或添加附件');
      if (!const {
            'chat.stop',
            'media.next',
            'media.release',
            'media.upload',
            'media.preview',
          }.contains(method) &&
          (write || scope == null || !_grants.contains(scope))) {
        if (_confirming) throw const SpaceError('请先处理上一个授权请求');
        final label = spaceActions[method]!;
        final guidance = switch (method) {
          'roles.list' || 'roles.groups' => '允许本页读取角色名称、分组和回复模式。',
          'roles.get' => '允许本页读取该角色的人设和开场白。',
          'roles.image' => '允许本页获取该角色的头像和封面。',
          'roles.deleteGroup' => '取消该分组下所有角色的分组，保留角色。',
          'roles.delete' => '将同时删除关联的对话、记忆和表情包，无法撤销。',
          'chats.list' => '允许本页读取该角色的普通聊天标题。',
          'chats.delete' => '将删除这段对话的全部记录，无法撤销。',
          'chat.history' ||
          'chat.status' ||
          'chat.watch' => '允许本页读取这段聊天的历史消息和新回复。',
          'media.read' => '允许本页读取这段聊天里的图片、语音、视频和文件原件。',
          'media.pick' => '允许本页读取你接下来选择的附件。',
          'media.save' => '将选中的原件保存到你指定的位置。',
          'chat.send' => '使用该角色的模型和工具发送以下内容，可能产生费用。',
          'chat.editInput' || 'chat.retry' => '从该输入重新生成，后续消息将被移除，可能产生费用。',
          'chat.deleteReply' => '删除这条回复，无法撤销。',
          _ => label,
        };
        final detail = [
          if (role != null) '角色「${role.name}」',
          if (target != null) '${target.role} · ${target.title}',
          guidance,
          for (final field in const {
            'name': '名称',
            'category': '分组',
            'group': '原分组',
            'target': '目标位置',
            'description': '人设',
            'opening': '开场白',
            'mode': '模式',
            'title': '标题',
            'pinned': '置顶',
            'text': '内容',
          }.entries)
            if (args.containsKey(field.key))
              '${field.value}　${args[field.key]}',
          for (final file in files) '附件　${file.name}（${file.bytes!.length} 字节）',
          if (method == 'chat.editInput' &&
              args.containsKey('attachments') &&
              files.isEmpty)
            '移除原附件',
          if (args['messageId'] != null) _describeMessage(target!, args),
        ].join('\n');
        _confirming = true;
        try {
          if (!await approve(
            label,
            detail,
            method.contains('delete') ||
                method == 'chat.retry' ||
                method == 'chat.editInput',
          )) {
            throw const SpaceError('用户未授权');
          }
        } finally {
          _confirming = false;
        }
        _check();
        if (target != null &&
            !identical(target, _record(args)) &&
            (write || target.role != _record(args).role))
          throw const SpaceError('对话已变化');
        if (role != null && _role(args).name != role.name)
          throw const SpaceError('角色已变化');
        if (scope != null) _grants.add(scope);
      }
      final result = await run(args);
      _check();
      return result;
    } finally {
      _pending--;
    }
  }

  String _roleId(String name) => chat.existingRoleId(name) ?? 'name:$name';
  ChatRole _role(SpaceMap args) {
    final id = args['roleId'] as String;
    final name = id.startsWith('name:')
        ? id.substring(5)
        : chat._roleIds.entries.where((e) => e.value == id).firstOrNull?.key;
    if (name == null || name.isEmpty) throw const SpaceError('角色不存在');
    if (!_sameHost(name)) throw const SpaceError('角色属于其他主机');
    final role =
        chat.savedRole(name) ??
        (chat.conversations.any(
              (c) =>
                  c.role == name &&
                  c.workId == null &&
                  c.dshOrigin == chat.dshOrigin,
            )
            ? chat.role(name)
            : null);
    if (role == null || chat._deletingRole == name)
      throw const SpaceError('角色不可用');
    return role;
  }

  SpaceMap _summary(ChatRole r) => {
    'id': _roleId(r.name),
    'name': r.name,
    'category': r.category,
    'mode': chat.replyModeForRole(r.name).name,
    'builtIn': r.isBuiltInAssistant,
  };
  Conversation _record(SpaceMap args) =>
      chat._spaceRecord(args['chatId'] as String) ??
      (throw const SpaceError('会话不可用'));
  SpaceMap _info(Conversation c) => {
    'id': c.id,
    'title': c.title,
    'roleId': _roleId(c.role),
    'pinned': c.pinned,
  };
  SpaceMap _page<T>(
    SpaceMap args,
    Iterable<T> values,
    String Function(T) id,
    SpaceMap Function(T) project,
  ) {
    final before = args['before'];
    final limit = args['limit'] as int? ?? 30;
    final rows = <SpaceMap>[];
    var start = before == null;
    for (final v in values) {
      if (!start) {
        start = id(v) == before;
        continue;
      }
      if (rows.length == limit) return {'items': rows, 'next': rows.last['id']};
      rows.add(project(v));
    }
    if (!start) throw const SpaceError('列表已变化，请重新读取');
    return {'items': rows};
  }

  bool _sameHost(String name) {
    final origin = chat._roleOrigins[chat.existingRoleId(name)];
    return origin == null || origin == chat.dshOrigin;
  }

  Iterable<ChatRole> _availableRoles() sync* {
    final names = <String>{};
    for (final role in chat._customRoles.value) {
      if (_sameHost(role.name) && names.add(role.name)) yield role;
    }
    for (final c in chat.conversations) {
      if (c.workId == null &&
          c.dshOrigin == chat.dshOrigin &&
          names.add(c.role) &&
          _sameHost(c.role))
        yield chat.role(c.role);
    }
  }

  @override
  SpaceMap rolesList(SpaceMap args) =>
      _page(args, _availableRoles(), (r) => _roleId(r.name), _summary);
  @override
  List<String> rolesGroups(SpaceMap args) => chat.roleGroups.value;
  String _group(Object? value) {
    final name = (value as String).trim();
    if (!chat.roleGroups.value.contains(name)) throw const SpaceError('分组已变化');
    return name;
  }

  bool _saveGroup(SpaceMap args, {String? previous}) {
    _canChangeRole(null);
    final error = chat.saveRoleGroup(
      args['name'] as String,
      previous: previous,
    );
    if (error != null) throw SpaceError(error);
    return true;
  }

  @override
  bool rolesCreateGroup(SpaceMap args) => _saveGroup(args);
  @override
  bool rolesRenameGroup(SpaceMap args) =>
      _saveGroup(args, previous: _group(args['group']));
  @override
  bool rolesMoveGroup(SpaceMap args) {
    _canChangeRole(null);
    chat.moveRoleGroup(_group(args['group']), _group(args['target']));
    return true;
  }

  @override
  bool rolesDeleteGroup(SpaceMap args) {
    _canChangeRole(null);
    chat.deleteRoleGroup(_group(args['group']));
    return true;
  }

  @override
  SpaceMap rolesGet(SpaceMap args) {
    final role = _role(args);
    return {
      'role': _summary(role),
      'description': role.description,
      'opening': role.opening,
    };
  }

  @override
  Future<SpaceMap> rolesImage(SpaceMap args) async {
    final role = _role(args);
    final avatar = args['kind'] == 'avatar';
    final photo =
        (avatar ? chat.rolePhoto(role.name) : chat.roleCover(role.name)).value;
    var bytes = photo?.bytes;
    if (bytes == null && avatar && role.isBuiltInAssistant) {
      bytes = (await rootBundle.load(
        'assets/characters/relink.png',
      )).buffer.asUint8List();
    }
    if (bytes == null) return {};
    final mime = bytes.firstOrNull == 0xff
        ? 'jpeg'
        : bytes.firstOrNull == 0x52
        ? 'webp'
        : 'png';
    return {
      'dataUrl':
          'data:image/$mime;base64,${photo?.encoded ?? base64Encode(bytes)}',
    };
  }

  void _canChangeRole(ChatRole? role) {
    if (chat._reply != null ||
        chat._companionQueues.isNotEmpty ||
        chat._roleWrite != null ||
        chat._deletingRole != null ||
        chat._rewritingDsh ||
        chat.cloudParent != null ||
        (role != null && chat.savedRole(role.name) == null))
      throw const SpaceError('当前无法修改角色');
  }

  Future<SpaceMap> _saveRole(SpaceMap args, ChatRole? original) async {
    _canChangeRole(original);
    final name = (args['name'] as String?)?.trim();
    if (original != null && args.length == 2)
      throw const SpaceError('没有要修改的字段');
    if (original?.isBuiltInAssistant == true &&
        name != null &&
        name != original!.name)
      throw const SpaceError('不能重命名内置助手');
    final draft = (original ?? ChatRole(name!, '')).copyWith(
      name: name,
      description: args['description'] as String?,
      category: args['category'] as String?,
      opening: args['opening'] as String?,
    );
    final error = await chat.saveRole(
      draft,
      previousName: original?.name,
      preserveDescription: args['description'] == null,
    );
    if (error != null) throw SpaceError(error);
    return _summary(chat.role(draft.name));
  }

  @override
  Future<SpaceMap> rolesCreate(SpaceMap args) => _saveRole(args, null);
  @override
  Future<SpaceMap> rolesUpdate(SpaceMap args) => _saveRole(args, _role(args));
  @override
  SpaceMap rolesSetMode(SpaceMap args) {
    final role = _role(args);
    _canChangeRole(role);
    chat.setRoleReplyMode(role.name, ReplyMode.read(args['mode'])!);
    return _summary(role);
  }

  @override
  Future<bool> rolesDelete(SpaceMap args) async {
    final role = _role(args);
    _canChangeRole(role);
    if (role.isBuiltInAssistant ||
        chat.conversations.any(
          (c) => c.role == role.name && c.workId != null,
        ) ||
        chat._workDrafts.values.any((d) => d.record.role == role.name))
      throw const SpaceError('该角色不能从空间删除');
    await chat.deleteRole(role.name);
    return true;
  }

  @override
  SpaceMap chatsList(SpaceMap args) {
    final role = _role(args);
    return _page(
      args,
      chat.conversations.where(
        (c) =>
            c.role == role.name &&
            c.workId == null &&
            c.dshOrigin == chat.dshOrigin,
      ),
      (c) => c.id,
      _info,
    );
  }

  @override
  SpaceMap chatsGet(SpaceMap args) => _info(_record(args));
  @override
  Future<SpaceMap> chatsCreate(SpaceMap args) async {
    final created = await chat._createSpaceChat(
      _role(args).name,
      (args['title'] as String?)?.trim(),
    );
    return _info(created);
  }

  Conversation _editable(SpaceMap args) {
    final c = _record(args);
    chat._checkTarget(c);
    if (chat.reply?.conversation == c.id ||
        chat._companionQueues.containsKey(c.id))
      throw const SpaceError('请等当前回复结束');
    return c;
  }

  @override
  SpaceMap chatsRename(SpaceMap args) {
    chat.rename(_editable(args).id, args['title'] as String);
    return chatsGet(args);
  }

  @override
  SpaceMap chatsPin(SpaceMap args) {
    final c = _editable(args);
    if (c.pinned != args['pinned']) chat.togglePin(c.id);
    return chatsGet(args);
  }

  @override
  Future<bool> chatsDelete(SpaceMap args) async {
    await chat.delete(_editable(args).id);
    return true;
  }

  String? _requestFor(String id) {
    final sent = _sent[id];
    return sent != null && sent.input == chat._activeInput(id)
        ? sent.request
        : null;
  }

  @override
  SpaceMap chatStatus(SpaceMap args) {
    final c = _record(args);
    return {
      'busy': chat._activeInput(c.id) != null,
      'online': chat.dshConnection != null,
      'requestId': ?_requestFor(c.id),
    };
  }

  @override
  Future<SpaceMap> chatHistory(SpaceMap args) async {
    final c = _record(args);
    final list = c.messages;
    final before = args['before'];
    final end = before == null
        ? list.length
        : list.lastIndexWhere((m) => m.id == before);
    if (end < 0) throw const SpaceError('分页位置已变化');
    final limit = args['limit'] as int? ?? 30;
    final items = <Message>[];
    var i = end;
    while (i > 0 && items.length < limit) {
      final m = list[--i];
      if (m.processTurn == null &&
          m.voice?.hidden != true &&
          m.id != chat.reply?.message)
        items.add(m);
    }
    if (c.dshSession == null) return _history(args, c, items, i, null);
    return chat._readDshHistory(
      c.dshSession,
      c.dshOrigin,
      (nodes) => _spaceLoaded(nodes, items),
      (nodes) => _history(args, c, items, i, nodes),
    );
  }

  SpaceMap _history(
    SpaceMap args,
    Conversation c,
    List<Message> items,
    int i,
    DshChatNodes? nodes,
  ) {
    if (_record(args).dshSession != c.dshSession)
      throw const SpaceError('聊天已更新，请重新读取');
    final busy = chat._activeInput(c.id) != null;
    String? live;
    if (busy && nodes != null && chat.reply?.isCompanion == false) {
      final turn = nodes.userInput(chat._activeInput(c.id)!)?.processTurn;
      if (turn != null) {
        for (final key in nodes.order.value.reversed) {
          final row = nodes.row(key).value;
          if (row?.kind == 'user') break;
          if (row != null &&
              row.visible &&
              row.kind == 'assistant-step' &&
              row.live &&
              row.processTurn == turn) {
            live = row.text;
            break;
          }
        }
      }
    }
    final rows = <SpaceMap>[];
    for (final m in items.reversed) {
      final text = m.replyText(nodes);
      final parts = _parts(c, m, nodes);
      if (text == null && parts.isEmpty) continue;
      rows.add({
        if (parts.isNotEmpty)
          'attachments': [
            for (final (index, part) in parts.indexed) part.info(index),
          ],
        'id': m.id,
        'sender': m.user ? 'user' : 'assistant',
        'text': text ?? '',
        'kind':
            m.richMessage?.templateId ??
            (m.stickerId != null
                ? 'sticker'
                : m.voice != null
                ? 'voice'
                : parts.isNotEmpty
                ? 'attachment'
                : 'text'),
        'time': ?m.sentAt?.toIso8601String(),
        'pending': m.pending,
      });
    }
    return {
      'items': rows,
      if (i > 0) 'next': items.last.id,
      'busy': busy,
      'live': ?live,
      'cursor': _spaceCursor(c, nodes),
    };
  }

  @override
  bool chatWatch(SpaceMap args) {
    final stream = args['stream'] as int;
    if (_watches.length >= 8 || _watches.containsKey(stream))
      throw const SpaceError('订阅数量超限或重复');
    final c = _record(args);
    _watches[stream] = _SpaceWatch(chat, c, args['cursor'] as String?, (
      data,
      input,
    ) {
      if (_disposed || !isCurrent()) return;
      final value = <String, Object?>{
        'chatId': c.id,
        if (input != null && input == _sent[c.id]?.input)
          'requestId': _sent[c.id]!.request,
        ...data,
      };
      if (data['kind'] == 'removed') _watches.remove(stream);
      if (validEvent('chat.watch', value))
        emit({'stream': stream, 'value': value});
    });
    return true;
  }

  SpaceMap _receipt(Conversation c, SpaceMap args, String input) {
    final key = args['requestId'] as String;
    _sent[c.id] = (input: input, request: key);
    return {'requestId': key, 'messageId': input};
  }

  @override
  Future<SpaceMap> chatSend(SpaceMap args) async {
    final c = _record(args);
    final text = args['text'] as String? ?? '';
    final files = _files(args);
    if (files.isEmpty)
      return _receipt(c, args, chat._submitSpaceMessage(c, text));
    chat._checkTarget(c);
    if (chat.reply != null ||
        chat._companionQueues.isNotEmpty ||
        chat._roleWrite != null)
      throw const SpaceError('请等当前回复结束');
    final id = chat._id();
    final sent = await chat._sendAttachments(
      text,
      files,
      target: c,
      spaceInput: id,
      valid: () => !_disposed && isCurrent(),
    );
    if (!sent) throw const SpaceError('附件未发送，请重试');
    _consumeFiles(args);
    return _receipt(c, args, id);
  }

  @override
  bool chatStop(SpaceMap args) {
    final c = _record(args);
    if (_requestFor(c.id) != args['requestId']) return false;
    final ok = chat._stopSpaceMessage(c, _sent[c.id]!.input);
    if (ok) {
      for (final watch in _watches.values) {
        if (watch.id == c.id) watch.stopped = true;
      }
    }
    return ok;
  }

  Message _message(Conversation c, SpaceMap args) =>
      c.messages
          .where(
            (m) =>
                m.id == args['messageId'] &&
                m.processTurn == null &&
                m.voice?.hidden != true,
          )
          .firstOrNull ??
      (throw const SpaceError('消息不存在'));
  String _describeMessage(Conversation c, SpaceMap args) {
    final m = _message(c, args);
    final text = m.replyText(chat.officialChat(c.dshSession)?.nodes);
    return '所选消息　${text ?? m.sentAt?.toLocal() ?? m.id}';
  }

  Future<SpaceMap> _restart(SpaceMap args) async {
    final c = _editable(args);
    final m = _message(c, args);
    if (!m.user || chat.reply != null) throw const SpaceError('需要一条已发送的用户消息');
    final source = await chat._spaceSource(c, [m]);
    _check();
    chat._checkTarget(c);
    final input = source.nodes.userInput(m.batch ?? m.id);
    if (input == null) throw const SpaceError('无法重新发送');
    final accepted = Completer<String?>();
    final replacement = args['text'] as String?;
    unawaited(
      chat
          ._restartDsh(
            source,
            input,
            target: c,
            attachments: args.containsKey('attachments') ? _files(args) : null,
            replacement: replacement,
            replacementPart: replacement != null && m.companionGroup != null
                ? m.inputPart
                : null,
            onAccepted: () => accepted.complete(chat._activeInput(c.id)),
          )
          .whenComplete(() {
            if (!accepted.isCompleted) accepted.complete(null);
          }),
    );
    final id = await accepted.future;
    if (id == null) throw const SpaceError('重新发送未被接受');
    _consumeFiles(args);
    return _receipt(c, args, id);
  }

  @override
  Future<SpaceMap> chatRetry(SpaceMap args) => _restart(args);
  @override
  Future<SpaceMap> chatEditInput(SpaceMap args) => _restart(args);

  Future<String?> _revise(SpaceMap args, ReplyAction action) async {
    final c = _editable(args);
    final m = _message(c, args);
    if (m.user || m.id == 'role-opening' || m.pending || m.voice != null)
      throw const SpaceError('请选择已完成的回复');
    final index = c.messages.indexOf(m);
    final user = c.messages.lastIndexWhere((u) => u.user, index);
    if (user < 0) throw const SpaceError('没有对应的输入');
    final prior = c.messages[user];
    final source = await chat._spaceSource(c, [prior, m]);
    _check();
    chat._checkTarget(c);
    final input = source.nodes.userInput(m.batch ?? prior.batch ?? prior.id);
    final expected = m.richMessage?.answerText ?? m.replyText(source.nodes);
    if (input == null || expected == null) throw const SpaceError('消息不可用');
    return chat.reviseReply(
      action,
      conversation: c.id,
      source: source,
      input: input,
      message: m,
      targetRecord: c,
      expected: expected,
      replacement: args['text'] as String?,
    );
  }

  @override
  Future<bool> chatEditReply(SpaceMap args) async {
    await _revise(args, ReplyAction.edit);
    return true;
  }

  @override
  Future<bool> chatDeleteReply(SpaceMap args) async {
    await _revise(args, ReplyAction.delete);
    return true;
  }

  @override
  Future<SpaceMap> chatBranch(SpaceMap args) async {
    final id = await _revise(args, ReplyAction.branch);
    if (id == null) throw const SpaceError('无法创建分支');
    return _info(chat._spaceRecord(id)!);
  }
}
