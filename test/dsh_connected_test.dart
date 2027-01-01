import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:relink/chat_attachment.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/companion_reply.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_plan.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/search.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final _frameClock = Stopwatch()..start();

void main() {
  final link = Platform.environment['RELINK_TEST_DSH_LINK'];
  final actionsLink = Platform.environment['RELINK_TEST_DSH_ACTIONS_LINK'];
  final modelLink = Platform.environment['RELINK_TEST_DSH_MODEL_LINK'];
  final modelSwitchLink =
      Platform.environment['RELINK_TEST_DSH_MODEL_SWITCH_LINK'];
  final companionLink = Platform.environment['RELINK_TEST_DSH_COMPANION_LINK'];
  final instantLink = Platform.environment['RELINK_TEST_DSH_INSTANT_LINK'];
  if (link != null ||
      actionsLink != null ||
      modelLink != null ||
      modelSwitchLink != null ||
      companionLink != null ||
      instantLink != null)
    WidgetsFlutterBinding.ensureInitialized();

  for (final mode in ReplyMode.values) {
    test('tool retry keeps one message and reports once in $mode', () async {
      final chat = ChatState(_MemoryStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(link!);
      await chat.saveRole(const ChatRole('重试测试', ''));
      chat.newConversation('重试测试');
      chat.setRoleReplyMode('重试测试', mode);
      final name = 'retry-${mode.name}';
      chat.selectChatModel((
        provider: 'relink-test',
        model: name,
        effort: null,
      ));
      final notices = <String>[];
      final sub = chat.toolsDisabled.listen(notices.add);
      addTearDown(sub.cancel);
      expect(chat.send('TOOL_RETRY'), isTrue);
      await _until(
        () =>
            chat
                .officialChat(chat.current?.dshSession)
                ?.nodes
                .retryWithoutTools
                .value ==
            true,
      );
      final nodes = chat.officialChat(chat.current!.dshSession)!.nodes;
      await _until(() => chat.reply == null && notices.isNotEmpty);
      expect(nodes.retryWithoutTools.value, isFalse);
      expect(notices, [name]);
      final transcript = await chat.readTranscript(chat.current!);
      expect('TOOL_RETRY'.allMatches(transcript).length, 1);
      expect('重试成功'.allMatches(transcript).length, 1);
    }, skip: Platform.environment['RELINK_TEST_DSH_FIXTURE'] != 'connected');
  }
  test('live session goal controls preserve independent tasks', () async {
    final chat = ChatState(_MemoryStore());
    addTearDown(chat.dispose);
    await chat.connectDsh(link!);
    await chat.saveRole(const ChatRole('规划测试', ''));
    chat.newConversation('规划测试');
    chat.setRoleReplyMode('规划测试', ReplyMode.assistant);
    final remote = chat.dshConnection!;
    await remote.setToolGroup('planning', true, work: false, roleId: chat.roleIdFor('规划测试'));
    expect(chat.send('PLAN_DOCK'), isTrue);
    await _until(() => chat.officialChat(chat.current?.dshSession) != null);
    final source = chat.officialChat(chat.current!.dshSession)!;
    final id = source.sessionId;
    final plan = source.nodes.plan;
    await _until(() => plan.value.goal != null || chat.reply == null);
    expect(plan.value.tasks.completed, 1);
    expect(plan.value.tasks.current, '绘制界面');
    final original = plan.value.goal!;
    expect(original.objective, '完成预览');
    expect(original.armed, isTrue);
    await remote.changeGoal(id, original, GoalAction.pause);
    await _until(() => plan.value.goal?.phase == 'paused');
    final paused = plan.value.goal!;
    await remote.changeGoal(id, paused, GoalAction.edit, objective: '调整布局');
    await _until(() => plan.value.goal?.objective == '调整布局');
    await expectLater(remote.changeGoal(id, paused, GoalAction.clear), throwsA(isA<DshRemoteError>()));
    await remote.changeGoal(id, plan.value.goal!, GoalAction.resume);
    await _until(() => plan.value.goal?.armed == true);
    await remote.changeGoal(id, plan.value.goal!, GoalAction.clear);
    await _until(() => plan.value.goal == null && chat.reply == null);
    expect(plan.value.tasks.items.length, 2);
    final reopened = DshChat(remote, id)..start();
    addTearDown(reopened.dispose);
    await _until(() => reopened.nodes.plan.value.tasks.items.length == 2);
    expect(reopened.nodes.plan.value.goal, isNull);
  }, skip: link == null || Platform.environment['RELINK_TEST_DSH_FIXTURE'] != 'connected');

  for (final toolStep in [false, true]) {
    test(
      'direct steering stays in the active DSH turn (tool=$toolStep)',
      () async {
        final chat = ChatState(_MemoryStore());
        addTearDown(chat.dispose);
        await chat.connectDsh(link!);
        chat.setRoleReplyMode(chat.activeRole, ReplyMode.assistant);
        expect(
          chat.send(toolStep ? 'FIRST START_REPLY' : 'START_REPLY'),
          isTrue,
        );
        final active = chat.reply;
        await _until(() => _liveRows(chat).any((r) => r.hasMessageText));
        final source = chat.officialChat(chat.current!.dshSession)!;
        final nodes = source.nodes;
        final turn = (nodes.state.value['latestTurn'] as DshJson)['id'];
        expect(chat.send('  '), isFalse);
        expect(chat.send('补充甲'), isTrue);
        expect(chat.send('补充乙'), isTrue);
        expect(
          await chat.sendAttachments('补充丙', [
            ChatAttachment.picked(
              'extra.txt',
              Uint8List.fromList(utf8.encode('notes')),
            ),
          ]),
          isTrue,
        );
        expect(chat.reply, same(active));
        final client = HttpClient();
        addTearDown(client.close);
        final finish = await client.getUrl(
          Uri.parse(Platform.environment['RELINK_TEST_DSH_INSTANT_FINISH']!),
        );
        expect((await finish.close()).statusCode, 204);
        await _until(
          () => chat.reply == null,
          label: () =>
              'turn=${nodes.state.value["latestTurn"]} rows=${nodes.order.value.map((k) => nodes.row(k).value?.kind)}',
        );
        expect((nodes.state.value['latestTurn'] as DshJson)['id'], turn);
        final users = chat.current!.messages.where((m) => m.user).toList();
        expect(users, hasLength(4));
        final inserted = users
            .skip(1)
            .map((m) => nodes.userInput(m.id)!)
            .toList();
        expect(inserted.map((r) => r.kind), everyElement('steering'));
        expect(inserted.map((r) => r.text), ['补充甲', '补充乙', '补充丙']);
        expect(inserted.last.attachments.single.name, 'extra.txt');
        expect(source.timelineRowKey(inserted.last.key), 'attachment:${users.last.id}');
        expect(chat.current!.messages.last.replyText(nodes), contains('插话已收到'));
        await _until(
          () => chat.current!.messages
              .where((m) => m.user)
              .every((m) => m.inputPart == 0),
        );
        expect(chat.current!.failures, isEmpty);
      },
      skip:
          link == null ||
          Platform.environment['RELINK_TEST_DSH_FIXTURE'] != 'connected',
    );
  }

  test(
    'steering during session startup stays ordered and reloads once',
    () async {
      final chat = ChatState(_MemoryStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(link!);
      chat.setRoleReplyMode(chat.activeRole, ReplyMode.assistant);
      expect(chat.send('第一句'), isTrue);
      expect(chat.send('补充甲'), isTrue);
      expect(chat.send('补充乙'), isTrue);
      await _until(() => chat.reply == null);
      final source = chat.officialChat(chat.current!.dshSession)!;
      final reopened = DshChat(source.remote, source.sessionId)..start();
      addTearDown(reopened.dispose);
      await reopened.waitFor(
        (state) => (state['facts'] as DshJson?)?['openState'] == 'open',
      );
      final nodes = reopened.nodes;
      final users = nodes.order.value
          .map((k) => nodes.row(k).value)
          .whereType<DshChatRow>()
          .where((r) => r.kind == 'user' || r.kind == 'steering');
      expect(users.map((r) => r.text), ['第一句', '补充甲', '补充乙']);
      expect(chat.current!.failures, isEmpty);
    },
    skip:
        link == null ||
        Platform.environment['RELINK_TEST_DSH_FIXTURE'] != 'connected',
  );

  test('instant companion publishes before the model ends', () async {
    final store = _MemoryStore();
    final chat = ChatState(store);
    addTearDown(chat.dispose);
    await chat.connectDsh(instantLink!);
    await chat.saveRole(const ChatRole('测试角色', ''));
    chat.newConversation('测试角色');
    chat.setRoleReplyMode('测试角色', ReplyMode.companion);
    chat.previewRoleTypingSpeed('测试角色', CompanionTypingSpeed.instant);
    chat.commitRoleTypingSpeeds();
    expect(chat.send('STREAM_INSTANT'), isTrue);

    List<String> replies() => [
      for (final row in chat.current!.messages)
        if (row.companionBubble != null)
          if (row.replyText(chat.officialChat(chat.current!.dshSession)?.nodes)
              case final text?)
            text,
    ];
    await _until(() => replies().isNotEmpty);
    expect(replies(), ['先发']);
    final session = chat.officialChat(chat.current!.dshSession)!;
    expect(
      session.nodes.state.value['latestTurn'],
      containsPair('status', 'open'),
    );
    final client = HttpClient();
    addTearDown(client.close);
    final finish = await client.getUrl(
      Uri.parse(Platform.environment['RELINK_TEST_DSH_INSTANT_FINISH']!),
    );
    expect((await finish.close()).statusCode, 204);
    await _until(() => chat.reply == null && replies().length == 2);
    const expected = ['先发', '还在写\n普通换行'];
    expect(replies(), expected);
    expect(chat.notice, isNull);
    final record = chat.current!;
    final reopened = DshChat(session.remote, session.sessionId)..start();
    addTearDown(reopened.dispose);
    await reopened.waitFor(
      (state) => (state['facts'] as DshJson?)?['openState'] == 'open',
    );
    expect([
      for (final row in record.messages)
        if (row.companionBubble != null) row.replyText(reopened.nodes),
    ], expected);
    Future<String?> revise(
      ReplyAction action,
      String expected, {
      String? replacement,
    }) async {
      final live = chat.officialChat(chat.current!.dshSession)!;
      final bubble = chat.current!.messages.firstWhere(
        (row) => row.companionBubble != null,
      );
      return chat.reviseReply(
        action,
        conversation: chat.openId,
        source: live,
        input: live.nodes.userInput(bubble.batch!),
        message: bubble,
        expected: expected,
        replacement: replacement,
      );
    }

    final branch = await revise(ReplyAction.branch, '先发');
    final other = chat.conversations.firstWhere((c) => c.id == branch);
    expect(await chat.readTranscript(other), isNot(contains('还在写')));
    await revise(ReplyAction.edit, '先发', replacement: '改好了');
    expect(replies(), ['改好了', '还在写\n普通换行']);
    await revise(ReplyAction.delete, '改好了');
    expect(replies(), ['还在写\n普通换行']);
    expect(await chat.readTranscript(chat.current!), isNot(contains('改好了')));
  }, skip: instantLink == null ? '需要隔离的即时回复模型' : false);

  test(
    'stopping a live companion reply keeps queued bubbles without resending',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(instantLink!);
      chat.setRoleReplyMode(chat.activeRole, ReplyMode.companion);
      chat.previewRoleTypingSpeed(
        chat.activeRole,
        CompanionTypingSpeed.instant,
      );
      expect(chat.send('START_REPLY'), isTrue);
      await _until(
        () => chat.current!.messages.any((row) => row.companionBubble != null),
      );
      final official = chat.officialChat(chat.current!.dshSession)!;
      expect(
        official.nodes.state.value['latestTurn'],
        containsPair('status', 'open'),
      );

      expect(chat.send('QUEUED_AT_STOP'), isTrue);
      expect(chat.companionReplyQueuedFor(chat.current), isTrue);
      chat.stop();
      expect(chat.companionReplyQueuedFor(chat.current), isFalse);
      await _until(() => chat.reply == null);
      expect(chat.notice, isNull);
      await _until(() {
        final encoded = store.chats;
        if (encoded == null) return false;
        final users = decodeConversations(
          encoded,
        ).single.messages.where((row) => row.user);
        return users.length == 2 &&
            users.first.inputPart == 0 &&
            users.last.text == 'QUEUED_AT_STOP' &&
            users.every((row) => !row.pending);
      });

      final reopened = await ChatState.restore(_MemoryStore(), {
        'open': chat.openId,
        'chats': store.chats,
      });
      addTearDown(reopened.dispose);
      await reopened.connectDsh(instantLink);
      final restored = reopened.officialChat(official.sessionId)!;
      await restored.waitFor(
        (state) => (state['facts'] as DshJson?)?['openState'] == 'open',
      );
      expect(
        reopened.current!.messages
            .where((row) => row.user)
            .map((row) => row.replyText(restored.nodes)),
        ['START_REPLY', 'QUEUED_AT_STOP'],
      );
      expect(reopened.companionReplyQueuedFor(reopened.current), isFalse);
      expect(reopened.reply, isNull);
      expect(restored.nodes.state.value['latestTurn'], containsPair('id', 1));
    },
    skip: instantLink == null ? '需要隔离的即时回复模型' : false,
  );

  test(
    'switching chat models saves the DSH default after a key is removed',
    () async {
      final chat = ChatState(_MemoryStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(modelSwitchLink!);
      final remote = chat.dshConnection!;
      const primary = (
        provider: 'relink-primary',
        model: 'fixture-primary',
        effort: null,
      );
      const backup = (
        provider: 'relink-backup',
        model: 'fixture-backup',
        effort: null,
      );
      Future<void> send(String text) async {
        expect(chat.send(text), isTrue, reason: text);
        await _until(() => chat.reply == null);
        expect(chat.notice, isNull, reason: text);
        expect(_lastDshReply(chat), contains('isolated reply'), reason: text);
      }

      await send('Before deleting the key');
      final first = chat.current!.dshSession;
      await remote.removeCredential('RELINK_PROBE_PRIMARY');
      final withoutKey = await remote.modelCatalog();
      expect(DshModelSelectionJson.read(withoutKey['default']), primary);
      expect(
        (withoutKey['groups'] as List).map((group) => group['id']),
        isNot(contains(primary.provider)),
      );
      await chat.chooseChatModel(remote, backup);
      expect(chat.current!.dshSession, first);
      expect(chat.modelSelection, backup);
      expect(
        DshModelSelectionJson.read((await remote.modelCatalog())['default']),
        backup,
      );
      await send('Same chat after switching');

      chat.newConversation(chat.activeRole);
      expect(chat.modelSelection, isNull);
      await send('New chat inherits the selected model');
      expect(chat.current!.dshSession, isNot(first));

      await remote.putCredential(
        'RELINK_PROBE_PRIMARY',
        'local-fixture-primary',
      );
      chat.newConversation(chat.activeRole);
      await chat.chooseChatModel(remote, primary);
      expect(chat.openId, isEmpty);
      expect(chat.modelSelection, primary);
      await send('Draft selects its model before the first message');

      chat.newConversation(chat.activeRole);
      expect(chat.modelSelection, isNull);
      await send('Another new chat inherits the draft selection');
    },
    skip: modelSwitchLink == null ? '需要两个隔离的 DSH 测试模型' : false,
  );

  test(
    'companion batches text and waits for its last bubble before the next turn',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(companionLink!);
      await chat.saveRole(const ChatRole('测试角色', 'PERSONA_FROM_ROLE_PROFILE'));
      chat.newConversation('测试角色');
      chat.setRoleReplyMode('测试角色', ReplyMode.companion);
      await chat.dshConnection!.setToolGroup(
        'memory',
        true,
        work: false,
        roleId: chat.roleIdFor('测试角色'),
      );
      expect(chat.send('FIRST'), isTrue);
      expect(chat.current!.messages.last.text, 'FIRST');
      expect(chat.send('SECOND'), isTrue);
      expect(chat.current!.messages.last.text, 'SECOND');
      expect(chat.reply, isNull);
      expect(chat.companionReplyQueuedFor(chat.current), isTrue);

      String? replyText(Message row) =>
          row.replyText(chat.officialChat(chat.current!.dshSession)?.nodes);
      Iterable<String> visible() => chat.current!.messages
          .where((row) => row.id != 'role-opening')
          .map(replyText)
          .nonNulls;
      await _until(() => visible().contains('阶段回复'));
      await _until(
        () => chat.current!.messages
            .where((row) => row.user)
            .every((row) => row.inputPart != null && row.text.isEmpty),
      );
      expect(chat.reply?.isCompanion, isTrue);
      expect(chat.companionReplyQueuedFor(chat.current), isFalse);
      expect(chat.current!.inboxPreview?.text, '阶段回复');
      expect(visible(), ['FIRST', 'SECOND', '阶段回复']);
      final session = chat.officialChat(chat.current!.dshSession)!;
      expect(session.nodes.process(1)?.hasContent.value, isTrue);
      expect(chat.send('THIRD'), isTrue);
      expect(chat.companionReplyQueuedFor(chat.current), isTrue);
      expect(chat.current!.inboxPreview?.text, '阶段回复');
      expect(visible(), ['FIRST', 'SECOND', '阶段回复', 'THIRD']);

      await _until(
        () => switch (session.nodes.state.value['latestTurn']) {
          {'id': 1, 'status': 'closed'} => true,
          _ => false,
        },
      );
      final firstBubbleWait = Stopwatch()..start();
      final alreadyVisibleAtClose = visible().contains('第一条');
      await _until(() => visible().contains('第一条'));
      firstBubbleWait.stop();
      expect(visible(), isNot(contains('嗯')));
      expect(visible(), isNot(contains('第二条稍微长一点')));
      expect(chat.send('FOURTH'), isTrue);
      expect(visible().last, 'FOURTH');
      expect(session.nodes.state.value['latestTurn'], containsPair('id', 1));
      bool? lastBubbleVisibleAtNextTurn;
      void readNextTurn() {
        if ((session.nodes.state.value['latestTurn'] as DshJson?)?['id'] == 2) {
          lastBubbleVisibleAtNextTurn = visible().contains('第二条稍微长一点');
          session.nodes.state.removeListener(readNextTurn);
        }
      }

      session.nodes.state.addListener(readNextTurn);
      await _until(() => visible().contains('第二条稍微长一点'));
      DateTime bubbleTime(String text) => chat.current!.messages
          .firstWhere((row) => replyText(row) == text)
          .sentAt!;
      final shortGap = bubbleTime('嗯').difference(bubbleTime('第一条'));
      final longGap = bubbleTime('第二条稍微长一点').difference(bubbleTime('嗯'));
      debugPrint(
        'Companion display: first ${firstBubbleWait.elapsedMilliseconds} ms, '
        'next ${shortGap.inMilliseconds} ms and ${longGap.inMilliseconds} ms',
      );
      expect(alreadyVisibleAtClose, isFalse);
      expect(firstBubbleWait.elapsedMilliseconds, closeTo(650, 150));
      expect(shortGap.inMilliseconds, closeTo(350, 180));
      expect(longGap.inMilliseconds, closeTo(1400, 220));
      await _until(
        () => visible().contains('收到'),
        label: () =>
            '等待插话合并后的回复。当前消息 ${visible().toList()}，DSH 最新轮次 ${session.nodes.state.value['latestTurn']}，回复是否在运行 ${chat.reply != null}',
      );
      await _until(() => chat.reply == null && store.chats != null);
      expect(chat.companionReplyQueuedFor(chat.current), isFalse);
      expect(chat.notice, isNull);
      const expected = [
        'FIRST',
        'SECOND',
        '阶段回复',
        'THIRD',
        '第一条',
        'FOURTH',
        '嗯',
        '第二条稍微长一点',
        '收到',
      ];
      expect(visible(), expected);
      expect(lastBubbleVisibleAtNextTurn, isTrue);
      expect(session.nodes.state.value['latestTurn'], containsPair('id', 2));
      await _until(
        () =>
            decodeConversations(
              store.chats!,
            ).single.messages.lastOrNull?.replyText(session.nodes) ==
            '收到',
      );
      final restored = decodeConversations(store.chats!).single;
      expect(restored.inboxPreview, isNull);
      final saved = restored.messages;
      final references = saved.where((row) => row.companionBubble != null);
      expect(references.length, 5);
      final finalStep = references
          .firstWhere((row) => replyText(row) == '第一条')
          .companionBubble!
          .step;
      final paragraphs = session.nodes.row(finalStep).value!.companionReplies;
      for (var read = 0; read < 3; read++) {
        expect(
          session.nodes.row(finalStep).value!.companionReplies,
          same(paragraphs),
        );
      }
      expect(references.every((row) => row.text.isEmpty), isTrue);
      expect(
        chat.current!.messages
            .where((row) => row.companionBubble != null)
            .every((row) => row.text.isEmpty),
        isTrue,
      );
      expect(store.chats!, isNot(contains('第二条稍微长一点')));
      expect(store.chats!, isNot(contains('FIRST')));
      expect(store.chats!, isNot(contains('收到')));
      expect(saved.where((row) => row.user).map((row) => row.inputPart), [
        0,
        1,
        0,
        1,
      ]);
      final inputs = session.nodes.order.value
          .map((key) => session.nodes.row(key).value!)
          .where((row) => row.kind == 'user');
      expect(
        {for (final row in inputs) row.inputRequestId: row.processTurn},
        {
          for (final row in saved)
            if (row.processTurn case final turn?) row.batch: turn,
        },
      );
      expect(saved.map((row) => row.processTurn).nonNulls, [1, 2]);
      final reopened = DshChat(session.remote, session.sessionId)..start();
      addTearDown(reopened.dispose);
      await reopened.waitFor(
        (state) => (state['facts'] as DshJson?)?['openState'] == 'open',
      );
      expect(
        saved
            .where((row) => row.processTurn == null && row.id != 'role-opening')
            .map((row) => row.replyText(reopened.nodes)),
        expected,
      );
      expect(await chat.readTranscript(restored), contains('测试角色：第二条稍微长一点'));
      final coldStore = _MemoryStore();
      final cold = ChatState(
        coldStore,
        chats: [
          Conversation(
            restored.id,
            restored.role,
            restored.messages,
            dshOrigin: restored.dshOrigin,
            dshSession: restored.dshSession,
          ),
        ],
      );
      addTearDown(cold.dispose);
      await cold.connectDsh(companionLink);
      expect(cold.officialChat(restored.dshSession), isNull);
      final preview = cold.resolveInboxPreview(
        restored.id,
        restored.dshSession,
        restored.dshOrigin,
        restored.assistantPreview!,
      );
      expect(await preview, '收到');
      expect(coldStore.chats, isNull);
      final history = await cold.readHistory(restored);
      expect(history.messages.map((row) => row.text), expected);
      expect(
        history.messages.where((row) => row.user).map((row) => row.sentAt),
        saved.where((row) => row.user).map((row) => row.sentAt),
      );
      expect(searchHistory(([history], '第二条稍微')).single.snippet, '第二条稍微长一点');
      expect(searchHistory(([history], 'FOURTH')).single.id, restored.id);

      if (Platform.environment['RELINK_TEST_DSH_FIXTURE'] == 'connected') {
        final batch = references.first.batch!;
        Future<String?> reviseBatch(
          ReplyAction action,
          String expected, [
          String? text,
        ]) {
          final current = chat.current!;
          final live = chat.officialChat(current.dshSession)!;
          return chat.reviseReply(
            action,
            conversation: current.id,
            source: live,
            input: live.nodes.userInput(batch),
            message: current.messages.lastWhere(
              (m) => m.batch == batch && m.companionBubble != null,
            ),
            wholeReply: true,
            expected: expected,
            replacement: text,
          );
        }

        const original = '阶段回复\n\n第一条\n\n嗯\n\n第二条稍微长一点';
        const edited = '改好第一段\n\n改好第二段';
        await reviseBatch(ReplyAction.edit, original, edited);
        final updated = await chat.readTranscript(chat.current!);
        expect(updated, contains('改好第一段'));
        expect(updated, contains('改好第二段'));
        expect(updated, isNot(contains('阶段回复')));
        expect(updated, contains('FOURTH'));
        final id = await reviseBatch(ReplyAction.branch, edited);
        final fork = chat.conversations.firstWhere((c) => c.id == id);
        expect(await chat.readTranscript(fork), contains('改好第二段'));
        await reviseBatch(ReplyAction.delete, edited);
        final after = await chat.readTranscript(chat.current!);
        expect(after, isNot(contains('改好')));
        expect(after, contains('收到'));
      }

      chat.newConversation('测试角色');
      final route =
          Platform.environment['RELINK_TEST_DSH_FIXTURE'] == 'connected'
          ? ('relink-test', 'second')
          : ('deepseek-official', 'deepseek-flash');
      chat.selectChatModel((provider: route.$1, model: route.$2, effort: null));
      chat.saveChatModelParameters(
        route,
        // A leftover preference must not hide DSH tools from a companion turn.
        {'companionTools': false},
      );
      expect(chat.send('NO_TOOLS'), isTrue);
      const singleBubble = '收到\n待会儿见';
      await _until(() => visible().contains(singleBubble));
      expect(visible(), ['NO_TOOLS', singleBubble]);
      if (Platform.environment['RELINK_TEST_COMPANION_RECOVERY'] == '1') {
        await _until(() => chat.reply == null);
        expect(chat.send('EMPTY_REPLY'), isTrue);
        await _until(
          () =>
              chat.reply == null && !chat.companionReplyQueuedFor(chat.current),
        );
        expect(visible(), ['NO_TOOLS', singleBubble, 'EMPTY_REPLY']);
        expect(chat.notice, 'AI 这次没有给出可显示的回复');
      }
    },
    skip: companionLink == null ? '需要隔离的拟人回复模型' : false,
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'DSH sends files and replaces images when editing the original input',
    () async {
      final chat = ChatState(_MemoryStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      final original = ChatAttachment.picked(
        'original.jpg',
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGNUXfuSgRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBSnAHjZZ476wAAAABJRU5ErkJggg==',
        ),
        mediaType: 'image/jpeg',
      );
      expect(original.mediaType, 'image/png');
      final replacement = ChatAttachment.picked(
        'replacement.png',
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGN8sNiagRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBlGwHm/7NewAAAAABJRU5ErkJggg==',
        ),
        mediaType: 'image/png',
      );
      final file = ChatAttachment.picked(
        'notes.txt',
        Uint8List.fromList(utf8.encode('synthetic notes')),
      );
      var queued = false;
      final sending = chat.sendAttachments('Read the inputs', [
        original,
        file,
      ], onQueued: () => queued = true);
      expect(queued, isTrue);
      expect(chat.submittingAttachment, isTrue);
      final local = chat.attachmentInputFor(chat.current)!;
      expect(local.files, [original, file]);
      expect(await sending, isTrue, reason: chat.notice);
      expect(chat.submittingAttachment, isFalse);
      await _until(() => chat.reply == null);
      final first = chat.officialChat(chat.current!.dshSession)!;
      DshChatRow user(DshChat source) => source.nodes.order.value
          .map((key) => source.nodes.row(key).value)
          .whereType<DshChatRow>()
          .firstWhere((row) => row.kind == 'user');
      final input = user(first);
      expect(input.inputRequestId, local.input.id);
      expect(first.timelineRowKey(input.key), 'attachment:${local.input.id}');
      expect(input.attachments.map((file) => file.name), [
        'original.png',
        'notes.txt',
      ]);
      expect(
        await first.remote.attachmentImage(
          first.sessionId,
          input.attachments.first,
        ),
        isNotEmpty,
      );
      expect(chat.send('Later turn'), isTrue);
      await _until(() => chat.reply == null);
      var finished = false;
      final edit = chat
          .restartDsh(
            first,
            input,
            replacement: 'Edited earlier input',
            attachments: [input.attachments.last, replacement],
          )
          .whenComplete(() => finished = true);
      await _until(() => finished);
      await edit;
      expect(chat.notice, isNull);
      final next = chat.officialChat(chat.current!.dshSession)!;
      expect(next.sessionId, isNot(first.sessionId));
      expect(chat.attachmentInputFor(chat.current), isNull);
      expect(user(next).text, 'Edited earlier input');
      expect(user(next).attachments.map((file) => file.name), [
        'notes.txt',
        'replacement.png',
      ]);
      expect(
        chat.current!.messages
            .where((message) => message.user)
            .map((message) => message.replyText(next.nodes)),
        ['Edited earlier input'],
      );
    },
    skip: actionsLink == null ? '需要支持图片的隔离 DSH 测试模型' : false,
  );

  test(
    'model preferences reach the adapter before preparing the turn',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(modelLink!);

      Future<void> send(String text) async {
        expect(chat.send(text), isTrue);
        await _until(() => chat.reply == null);
        expect(chat.notice, isNull);
        expect(_lastDshReply(chat), contains('isolated reply'));
      }

      await send('Use configured effort');
      chat.selectChatModel((
        provider: 'relink-test',
        model: 'second',
        effort: 'high',
      ));
      const selectedRoute = ('relink-test', 'second');
      chat.saveChatModelParameters(selectedRoute, {
        'temperature': .45,
        'topP': .85,
        'maxTokens': 321,
        'contextWindow': 240000,
        'compactAt': 192000,
      });
      await send('Use selected route');
      final record = chat.current!;
      final source = chat.officialChat(record.dshSession!)!;
      final input = source.nodes.order.value
          .map((key) => source.nodes.row(key).value)
          .whereType<DshChatRow>()
          .lastWhere((row) => row.kind == 'user');
      var finished = false;
      final changed = chat
          .restartDsh(source, input, replacement: 'Use selected route again')
          .whenComplete(() => finished = true);
      await _until(() => finished);
      await changed;
      expect(chat.current!.id, record.id);
      expect(chat.current!.dshSession, isNot(record.dshSession));
      expect(_lastDshReply(chat), contains('isolated reply'));
      expect(chat.modelSelection, record.modelSelection);

      expect(chat.modelParametersFor(selectedRoute)['maxTokens'], 321);
      chat.saveChatModelParameters(selectedRoute, const {});
      await send('Use selected route without overrides');
      expect(chat.modelParametersFor(selectedRoute), isEmpty);
      chat.selectChatModel(null);
      await send('Use default again');
      expect(chat.current!.modelSelection, isNull);
    },
    skip: modelLink == null ? '需要隔离的推理档位测试模型' : false,
  );

  test(
    'stop before text then send again and delete only the stopped reply',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      chat.setRoleReplyMode(chat.activeRole, ReplyMode.assistant);
      expect(chat.send('STOP_BEFORE_TEXT'), isTrue);
      await _until(() => _liveRows(chat).isNotEmpty);
      chat.stop();
      await _until(() => chat.reply == null);
      final source = chat.officialChat(chat.current!.dshSession)!;
      final nodes = source.nodes;
      expect(
        nodes.order.value
            .map((key) => nodes.row(key).value!)
            .singleWhere((row) => row.kind == 'turn-tail')
            .stopped,
        isTrue,
      );
      expect(chat.send('继续'), isTrue);
      await _until(() => chat.reply == null);
      final input = nodes.userInput(
        chat.current!.messages.firstWhere((m) => m.user).id,
      )!;
      await chat.reviseReply(
        ReplyAction.delete,
        conversation: chat.openId,
        source: source,
        input: input,
        expected: '',
      );
      expect(_lastDshReply(chat), contains('isolated reply'));
      final saved = decodeConversations(store.chats!).single;
      expect(
        saved.messages.where((m) => m.stoppedReplyDeleted).single.id,
        input.inputRequestId,
      );
      expect(saved.messages.where((m) => m.user), hasLength(2));
      expect(saved.dshSession, source.sessionId);
      await expectLater(
        chat.reviseReply(
          ReplyAction.delete,
          conversation: chat.openId,
          source: source,
          input: input,
          expected: '',
        ),
        throwsA(isA<DshRemoteError>()),
      );
    },
    skip: Platform.environment['RELINK_TEST_DSH_FIXTURE'] != 'connected',
  );

  test(
    'stop after partial text then delete it and preserve the following reply',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      chat.setRoleReplyMode(chat.activeRole, ReplyMode.assistant);
      expect(chat.send('START_REPLY'), isTrue);
      await _until(() => _liveRows(chat).any((r) => r.hasMessageText));
      chat.stop();
      await _until(() => chat.reply == null);
      final source = chat.officialChat(chat.current!.dshSession)!;
      final partial = chat.current!.messages.last.replyText(source.nodes);
      expect(partial, contains('先发'));
      expect(chat.send('接着说'), isTrue);
      await _until(() => chat.reply == null);
      final input = source.nodes.userInput(
        chat.current!.messages.firstWhere((m) => m.user).id,
      )!;
      await chat.reviseReply(
        ReplyAction.delete,
        conversation: chat.openId,
        source: source,
        input: input,
        expected: partial!,
      );
      final saved = decodeConversations(store.chats!).single;
      expect(
        saved.messages.where((m) => m.stoppedReplyDeleted).single.id,
        input.inputRequestId,
      );
      final history = await chat.readTranscript(saved);
      expect(history, isNot(contains('先发')));
      expect(history, contains('接着说'));
      expect(history, contains('isolated reply'));
    },
    skip: Platform.environment['RELINK_TEST_DSH_FIXTURE'] != 'connected',
  );

  test(
    'the chat follows DSH text, stops the next turn, and keeps its session',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);

      await chat.connectDsh(link!);
      expect(chat.send('第一句'), isTrue);
      await _until(
        () => _liveRows(chat).any((row) => row.text == 'Relink synthetic'),
      );
      await _until(
        () => _liveRows(
          chat,
        ).any((row) => row.text == 'Relink synthetic streaming'),
      );
      await _until(() => chat.reply == null);
      expect(chat.notice, isNull);
      final session = chat.current!.dshSession;
      expect(session, isNotNull);
      expect(_lastDshReply(chat), 'Relink synthetic streaming reply.');

      expect(chat.send('第二句'), isTrue);
      await _until(
        () =>
            _liveRows(chat).any((row) => row.text.contains('Relink synthetic')),
      );
      chat.stop();
      await _until(() => chat.reply == null);
      expect(chat.notice, isNull);
      expect(chat.current!.dshSession, session);
      await _until(
        () =>
            store.chats != null &&
            decodeConversations(store.chats!).single.messages
                    .where(
                      (message) => message.user && message.inputPart != null,
                    )
                    .length ==
                2,
      );
      final saved = decodeConversations(store.chats!).single;
      expect(saved.dshSession, session);
      expect(store.chats, isNot(contains('第二句')));
      expect(store.chats, isNot(contains('Relink synthetic streaming reply.')));
      expect(await chat.readTranscript(saved), contains('第二句'));
      expect(
        searchHistory(([await chat.readHistory(saved)], 'synthetic')).single.id,
        saved.id,
      );
    },
    skip: link == null ? '需要隔离的 DSH 服务和测试模型' : false,
  );

  test(
    'assistant retry keeps the sent packet after the new input is accepted',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      chat.setRoleReplyMode(chat.activeRole, ReplyMode.assistant);
      if (Platform.environment['RELINK_TEST_DSH_FIXTURE'] == 'memory') {
        await chat.chooseChatModel(chat.dshConnection!, (
          provider: 'fixture',
          model: 'talk',
          effort: null,
        ));
      }
      const packet = RichMessage.card(
        id: 'abcdef123456',
        templateId: 'redpacket',
        name: '红包',
        title: '圣诞快乐',
        note: '',
        action: RichCardAction.redPacket,
        amount: '3.00',
      );
      expect(chat.sendInteractiveCard(packet, '[红包] 圣诞快乐'), isTrue);
      await _until(() => chat.reply == null);
      expect(chat.notice, isNull);
      final source = chat.officialChat(chat.current!.dshSession)!;
      final input = source.nodes.order.value
          .map((key) => source.nodes.row(key).value)
          .whereType<DshChatRow>()
          .singleWhere((r) => r.kind == 'user');
      final pending = chat.restartDsh(source, input);
      await _until(() => !chat.rewritingDsh && chat.reply == null);
      await pending;
      expect(chat.notice, isNull);
      final next = chat.officialChat(chat.current!.dshSession)!;
      expect(next.sessionId, isNot(source.sessionId));
      await _until(
        () =>
            store.chats != null &&
            decodeConversations(store.chats!).single.dshSession ==
                next.sessionId,
      );
      final saved = decodeConversations(store.chats!).single;
      final sent = saved.messages.where((m) => m.user).single;
      expect(sent.richMessage?.id, packet.id);
      expect(sent.richMessage?.amount, packet.amount);
      expect(next.nodes.userInput(sent.id)?.text, input.text);
      expect(sent.id, isNot(input.inputRequestId));
      expect(
        (await chat.readHistory(
          saved,
        )).messages.where((m) => m.richMessage != null).single.richMessage?.id,
        packet.id,
      );
    },
    skip: actionsLink == null ? '需要隔离的消息插件和测试模型' : false,
  );

  test(
    'sticker branch retains original file after deleting the source reply',
    () async {
      final chat = ChatState(_MemoryStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      await chat.saveRole(const ChatRole('表情测试', ''));
      chat.newConversation('表情测试');
      chat.setRoleReplyMode('表情测试', ReplyMode.assistant);
      final remote = chat.dshConnection!;
      final bytes = base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
      );
      final file = await remote.uploadSticker(
        chat.existingRoleId('表情测试')!,
        '委屈巴巴.gif',
        Stream.value(bytes),
        byteLength: bytes.length,
      );
      expect(chat.send('STICKER_ONLY'), isTrue);
      await _until(() => chat.reply == null);
      final source = chat.officialChat(chat.current!.dshSession)!;
      final message = chat.current!.messages.singleWhere(
        (m) => m.stickerId != null,
      );
      expect(message.stickerId, file['id']);
      Future<String?> apply(ReplyAction action) => chat.reviseReply(
        action,
        conversation: chat.openId,
        expected: '[表情包]',
        source: source,
        input: source.nodes.userInput(message.batch!),
        message: message,
      );
      final branch = await apply(ReplyAction.branch);
      await apply(ReplyAction.delete);
      expect(chat.current!.messages.where((m) => !m.user), isEmpty);
      final other = chat.conversations.singleWhere((c) => c.id == branch);
      expect(other.messages.last.stickerId, file['id']);
      expect(
        await remote
            .stickerChunks(message.stickerId!)
            .map((c) => c.bytes)
            .expand((b) => b)
            .toList(),
        bytes,
      );
    },
    skip: actionsLink == null ? '需要隔离的消息插件和测试模型' : false,
  );

  test(
    'file actions fork the completed turn and remove only the original card',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      await chat.saveRole(const ChatRole('文件测试', ''));
      chat.newConversation('文件测试');
      chat.setRoleReplyMode('文件测试', ReplyMode.assistant);
      await chat.dshConnection!.setToolGroup(
        'forms',
        true,
        work: false,
        roleId: chat.roleIdFor('文件测试'),
      );
      expect(chat.send('FILE_CARD_ACTIONS'), isTrue);
      await _until(() => chat.reply == null);
      final source = chat.officialChat(chat.current!.dshSession)!;
      final card = chat.current!.messages.last;
      expect(card.isPublication, isTrue);
      final file = card.richMessage!.file!;
      expect(file.preview, '# 行程\n\n- 港口');
      Future<String?> apply(ReplyAction action) => chat.reviseReply(
        action,
        conversation: chat.openId,
        expected: card.richMessage!.summary,
        source: source,
        input: source.nodes.userInput(card.batch!),
        message: card,
      );
      final branch = await apply(ReplyAction.branch);
      expect(branch, isNotNull);
      await apply(ReplyAction.delete);
      expect(chat.current!.messages.last.replyText(source.nodes), '保留前文');
      expect(chat.current!.dshSession, source.sessionId);
      final saved = decodeConversations(store.chats!);
      final original = saved.firstWhere((c) => c.id == chat.openId);
      expect(original.messages.any((m) => m.isPublication), isFalse);
      final other = saved.firstWhere((c) => c.id == branch);
      expect(other.dshSession, isNot(source.sessionId));
      expect(other.messages.last.richMessage!.file!.id, file.id);
      expect(
        await source.remote.deliveredBytes(file.id).transform(utf8.decoder).join(),
        file.preview,
      );
    },
    skip: actionsLink == null ? '需要隔离的消息插件和测试模型' : false,
  );

  test(
    'assistant choice actions keep adjacent text and target the card',
    () async {
      final chat = ChatState(_MemoryStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      await chat.saveRole(const ChatRole('选项测试', ''));
      chat.newConversation('选项测试');
      chat.setRoleReplyMode('选项测试', ReplyMode.assistant);
      DshChat session() => chat.officialChat(chat.current!.dshSession)!;
      Future<String?> apply(ReplyAction action) {
        final card = chat.current!.messages.last;
        expect(card.richMessage?.answerText, '去哪里？\n海边\n公园');
        return chat.reviseReply(
          action,
          conversation: chat.openId,
          expected: card.richMessage!.answerText!,
          replacement: action == ReplyAction.edit ? '去海边' : null,
          source: session(),
          input: session().nodes.userInput(card.batch!),
          message: card,
        );
      }

      expect(chat.send('QUICK_CARD_ACTIONS'), isTrue);
      await _until(() => chat.reply == null);
      final branch = await apply(ReplyAction.branch);
      expect(branch, isNotNull);
      await apply(ReplyAction.delete);
      expect(chat.current!.messages.last.replyText(session().nodes), '保留前文');
      chat.open(branch!);
      expect(chat.current!.messages.last.richMessage?.choices, isNotNull);
      await apply(ReplyAction.edit);
      final messages = chat.current!.messages;
      expect(messages.last.richMessage, isNull);
      expect(messages.last.replyText(session().nodes), '去海边');
      expect(messages[messages.length - 2].replyText(session().nodes), '保留前文');
    },
    skip: actionsLink == null ? '需要隔离的消息插件和测试模型' : false,
  );

  test(
    'installed message actions edit delete and branch independently',
    () async {
      final chat = ChatState(_MemoryStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      for (final prompt in ['reply alpha', 'reply beta']) {
        expect(chat.send(prompt), isTrue);
        await _until(() => chat.reply == null);
      }
      final original = chat.current!;
      DshChat session() => chat.officialChat(chat.current!.dshSession)!;
      DshChatRow firstInput() => session().nodes.order.value
          .map((key) => session().nodes.row(key).value!)
          .firstWhere((r) => r.kind == 'user');
      final text = original.messages[1].replyText(session().nodes)!;
      expect(text.trim(), '原来的回复');
      Future<String?> change(
        ReplyAction action,
        String expected, [
        String? next,
      ]) => chat.reviseReply(
        action,
        conversation: original.id,
        expected: expected,
        replacement: next,
        source: session(),
        input: firstInput(),
      );
      final branch = await change(ReplyAction.branch, text);
      expect(branch, isNotNull);
      expect(chat.conversations, hasLength(2));
      await change(ReplyAction.edit, text, '新版内容');
      final editedText = await chat.readTranscript(chat.current!);
      expect(editedText, contains('新版内容'));
      expect(editedText, contains('reply beta'));
      expect(editedText, isNot(contains(text)));
      expect(chat.send('CHECK_EDIT'), isTrue);
      await _until(() => chat.reply == null);
      expect(_lastDshReply(chat), 'EDIT_VISIBLE');
      await change(ReplyAction.delete, '新版内容');
      final after = await chat.readTranscript(chat.current!);
      expect(after, isNot(contains('新版内容')));
      expect(after, contains('reply beta'));
      expect(chat.send('CHECK_DELETE'), isTrue);
      await _until(() => chat.reply == null);
      expect(_lastDshReply(chat), 'DELETE_VISIBLE');
      await chat.restartDsh(session(), firstInput());
      expect(chat.notice, isNull);
      expect(chat.current!.id, original.id);
      expect(chat.conversations, hasLength(2));
      expect(chat.current!.messages, hasLength(2));
      final redone = await chat.readTranscript(chat.current!);
      expect(redone, contains('reply alpha'));
      expect(redone, isNot(contains('reply beta')));
      await chat.delete(original.id);
      chat.open(branch!);
      final fork = await chat.readTranscript(chat.current!);
      expect(fork, contains(text));
      expect(fork, isNot(contains('reply beta')));
      expect(chat.send('reply gamma'), isTrue);
      await _until(() => chat.reply == null);
      expect(chat.notice, isNull);
      expect(await chat.readTranscript(chat.current!), contains('reply gamma'));
      await chat.delete(branch);
    },
    skip: actionsLink == null ? '需要隔离的消息插件和测试模型' : false,
  );
  test(
    'installed message actions keep the chat record and reopen the accepted reply',
    () async {
      final store = _MemoryStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await chat.connectDsh(actionsLink!);
      expect(chat.send('原始输入'), isTrue);
      await _until(() => chat.reply == null);
      expect(chat.notice, isNull);
      final id = chat.current!.id;
      await _until(
        () =>
            store.chats != null &&
            decodeConversations(
              store.chats!,
            ).single.messages.any((row) => row.user && row.inputPart != null),
      );
      final originalRecord = decodeConversations(store.chats!).single;
      expect(store.chats, isNot(contains('原始输入')));
      expect(
        originalRecord.messages
            .where((row) => !row.user)
            .every((row) => row.text.isEmpty),
        isTrue,
      );
      expect(await chat.readTranscript(originalRecord), contains('我：原始输入'));
      final sourceHistory = await chat.readHistory(originalRecord);
      expect(searchHistory(([sourceHistory], '原始输入')).single.id, id);
      final sessions = <String>[];
      final firstReply = _lastDshReply(chat);

      Future<void> restart({String? text}) async {
        final original = chat.current!.dshSession!;
        sessions.add(original);
        final source = chat.officialChat(original)!;
        expect(source.messageActions.value, isTrue);
        final human = source.nodes.order.value
            .map((id) => source.nodes.row(id).value)
            .whereType<DshChatRow>()
            .lastWhere((row) => row.kind == 'user');
        final rowKey = source.timelineRowKey(human.key);
        final turnKey = source.timelineInputKey(human);
        DshChatRow? firstVisibleInput;
        void captureHandoff() {
          final next = chat.officialChat(chat.current!.dshSession);
          if (next == null || identical(next, source)) return;
          chat.removeListener(captureHandoff);
          firstVisibleInput = next.nodes.order.value
              .map((key) => next.nodes.row(key).value)
              .whereType<DshChatRow>()
              .lastWhere((row) => row.kind == 'user' && row.visible);
          expect(next.timelineRowKey(firstVisibleInput!.key), rowKey);
          expect(next.timelineInputKey(firstVisibleInput!), turnKey);
        }

        chat.addListener(captureHandoff);
        var completed = false;
        try {
          final pending = chat
              .restartDsh(source, human, replacement: text)
              .whenComplete(() => completed = true);
          expect(chat.retryingDshTurn(source), text == null ? turnKey : null);
          await _until(() => completed);
          await pending;
        } finally {
          chat.removeListener(captureHandoff);
        }
        expect(firstVisibleInput?.text, text ?? human.text);
        expect(chat.retryingDshTurn(source), isNull);
        expect(chat.notice, isNull);
        expect(chat.current!.id, id);
        expect(chat.current!.dshSession, isNot(original));
        await _until(
          () => store.chats?.contains(chat.current!.dshSession!) == true,
        );
      }

      final source = chat.officialChat(chat.current!.dshSession)!;
      final input = source.nodes.order.value
          .map((key) => source.nodes.row(key).value)
          .whereType<DshChatRow>()
          .lastWhere((row) => row.kind == 'user');
      final invalid = DshChatRow({
        'node': {
          ...input.node,
          'data': {...input.data, 'seq': 99999},
        },
      });
      final rejected = chat.restartDsh(source, invalid);
      expect(chat.retryingDshTurn(source), source.timelineInputKey(input));
      await rejected;
      expect(chat.retryingDshTurn(source), isNull);
      expect(chat.current!.dshSession, source.sessionId);
      expect(_lastDshReply(chat), firstReply);
      expect(chat.notice, isNotNull);

      await restart();
      expect(await chat.readTranscript(chat.current!), contains('原始输入'));
      expect(_lastDshReply(chat), isNot(firstReply));
      await restart();
      await restart(text: '编辑后的输入');
      expect(await chat.readTranscript(chat.current!), contains('编辑后的输入'));
      expect(store.chats, isNot(contains('编辑后的输入')));
      sessions.add(chat.current!.dshSession!);
      final remote = chat.dshConnection!;
      expect(sessions.toSet(), hasLength(4));
      await chat.delete(id);
      expect(chat.conversations, isEmpty);
      expect(decodeConversations(store.chats!), isEmpty);
      expect(store.saved['open'], '');
      expect(store.saved['preferredChatByRole'], '{}');
      for (final session in sessions) {
        expect(chat.officialChat(session), isNull);
        await expectLater(
          remote.readChat(session, null),
          throwsA(isA<DshRemoteError>()),
        );
      }
      expect(await remote.deleteConversation(sessions.last), [sessions.last]);
    },
    skip: actionsLink == null ? '需要隔离的消息插件和测试模型' : false,
  );
  test(
    'space SDK targets a different conversation without touching the draft',
    () async {
      final store = _MemoryStore();
      final owner = ChatState(store);
      addTearDown(owner.dispose);
      await owner.connectDsh(actionsLink!);
      await owner.saveRole(const ChatRole('主界面', ''));
      owner.newConversation('主界面');
      expect(owner.send('主界面测试'), true);
      await _until(() => owner.reply == null);
      final original = owner.current!;
      const draft = TextEditingValue(
        text: '草稿保留',
        selection: TextSelection(baseOffset: 1, extentOffset: 3),
      );
      owner.keepComposer(draft);
      final events = <DshJson>[];
      final api = SpaceApi(
        owner,
        approve: (_, _, _) async => true,
        emit: (e) => events.add(e['value'] as DshJson),
        isCurrent: () => true,
      );
      addTearDown(api.dispose);
      Future<DshJson> call(String method, DshJson args) async =>
          await api.dispatch(method, args) as DshJson;
      final role = await call('roles.create', {
        'name': '小屋',
        'description': '空间角色',
        'requestId': 'role',
      });
      final who = {'roleId': role['id']};
      final target = await call('chats.create', {
        ...who,
        'title': '独立对话',
        'requestId': 'new',
      });
      final where = {'chatId': target['id']};
      Future<List<DshJson>> history() async =>
          ((await call('chat.history', where))['items'] as List)
              .cast<DshJson>();
      final page = await call('chat.history', where);
      await api.dispatch('chat.watch', {
        ...where,
        'cursor': page['cursor'],
        'stream': 11,
      });
      final args = {...where, 'requestId': 'send1', 'text': '第一句'};
      final sent = await Future.wait([
        call('chat.send', args),
        call('chat.send', args),
      ]);
      expect(sent.first, sent.last);
      await _until(
        () => events.any((e) => e['kind'] == 'done'),
        label: () => events.toString(),
      );
      final partial = events
          .where((e) => ['append', 'replace'].contains(e['kind']))
          .toList();
      expect(partial, isNotEmpty, reason: events.toString());
      expect(partial.first['kind'], 'replace');
      expect(
        partial.where((e) => e['kind'] == 'append'),
        isNotEmpty,
        reason: events.toString(),
      );
      final rows = await history();
      expect(rows.map((m) => m['text']), [
        '第一句',
        'Relink synthetic streaming reply.',
      ]);
      final selected = {...where, 'messageId': rows.last['id']};
      final branch = await call('chat.branch', {
        ...selected,
        'requestId': 'branch',
      });
      expect(branch['id'], isNot(target['id']));
      await api.dispatch('chat.editReply', {
        ...selected,
        'text': '改过的回复',
        'requestId': 'edit',
      });
      expect((await history()).last['text'], '改过的回复');
      await api.dispatch('chat.deleteReply', {...selected, 'requestId': 'del'});
      expect((await history()).single['text'], '第一句');
      await call('chat.editInput', {
        ...where,
        'messageId': rows.first['id'],
        'text': '新消息',
        'requestId': 'editIn',
      });
      await _until(() => owner.reply == null);
      final edited = await history();
      expect(edited.first['text'], '新消息');
      await call('chat.retry', {
        ...where,
        'messageId': edited.first['id'],
        'requestId': 'retry',
      });
      await _until(() => owner.reply == null);
      expect((await history()).length, 2);
      events.clear();
      await call('chat.send', {...where, 'text': '第二句', 'requestId': 'slow'});
      await _until(
        () => events.any((e) => e['kind'] == 'replace'),
        label: () => events.toString(),
      );
      expect(
        await api.dispatch('chat.stop', {...where, 'requestId': 'wrong'}),
        false,
      );
      expect(
        await api.dispatch('chat.stop', {...where, 'requestId': 'slow'}),
        true,
      );
      await _until(
        () => events.any((e) => e['kind'] == 'stopped'),
        label: () => events.toString(),
      );
      await call('roles.setMode', {
        ...who,
        'mode': 'companion',
        'requestId': 'mode',
      });
      await call('chat.send', {
        ...where,
        'text': '拟人回复',
        'requestId': 'companion',
      });
      await _until(
        () => events.any(
          (e) => e['kind'] == 'done' && e['requestId'] == 'companion',
        ),
        label: () => events.toString(),
      );
      expect((await history()).last['sender'], 'assistant');
      expect(owner.openId, original.id);
      expect(owner.activeRole, '主界面');
      expect(owner.readComposer(), draft);
      expect(owner.current!.messages, same(original.messages));
      api.unsubscribe(11);
      final count = events.length;
      await api.dispatch('chats.delete', {...where, 'requestId': 'delete'});
      expect(events.length, count);
    },
    skip: actionsLink == null ? '需要隔离的聊天主机' : false,
  );
  test(
    'space media originals round-trip without changing the active chat',
    () async {
      final owner = ChatState(_MemoryStore());
      addTearDown(owner.dispose);
      await owner.connectDsh(actionsLink!);
      await owner.saveRole(const ChatRole('草稿角色', ''));
      owner.newConversation('草稿角色');
      const draft = TextEditingValue(
        text: '附件测试草稿',
        selection: TextSelection(baseOffset: 0, extentOffset: 2),
      );
      owner.keepComposer(draft);
      final events = <DshJson>[];
      final api = SpaceApi(
        owner,
        approve: (_, _, _) async => true,
        emit: (e) => events.add(e['value'] as DshJson),
        isCurrent: () => true,
      );
      addTearDown(api.dispose);
      Future<DshJson> call(String method, DshJson args) async =>
          await api.dispatch(method, args) as DshJson;
      final role = await call('roles.create', {
        'name': '图片语音视频',
        'requestId': 'role',
      });
      final c = await call('chats.create', {
        'roleId': role['id'],
        'requestId': 'create',
      });
      final where = {'chatId': c['id']};
      await api.dispatch('chat.watch', {...where, 'stream': 3});
      final files = [
        (
          'test.png',
          'image/png',
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGNUXfuSgRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBSnAHjZZ476wAAAABJRU5ErkJggg==',
          ),
        ),
        (
          'test.wav',
          'audio/wav',
          await File('test/fixtures/space/sample.wav').readAsBytes(),
        ),
        (
          'test.mp4',
          'video/mp4',
          await File('test/fixtures/space/sample.mp4').readAsBytes(),
        ),
        (
          'notes.txt',
          'text/plain',
          Uint8List.fromList(utf8.encode('a' * 209715)),
        ),
      ];
      Future<String> stage((String, String, Uint8List) f) async {
        String? id;
        for (int i = 0; i < f.$3.length; i += 96000) {
          final end = (i + 96000).clamp(0, f.$3.length);
          final res = await call('media.upload', {
            if (id == null) ...{'name': f.$1, 'mime': f.$2} else 'handle': id,
            'data': base64Encode(f.$3.sublist(i, end)),
            'last': end == f.$3.length,
          });
          id = res['handle'] as String;
        }
        return id!;
      }

      final handles = [for (final f in files) await stage(f)];
      final sent = await call('chat.send', {
        ...where,
        'attachments': handles,
        'requestId': 'send',
      });
      await _until(() => owner.reply == null);
      expect(
        events.any((e) => e['kind'] == 'done' && e['requestId'] == 'send'),
        true,
        reason: events.toString(),
      );
      Future<List> history() async =>
          (await call('chat.history', where))['items'] as List;
      final user = (await history()).first;
      expect(user['id'], sent['messageId']);
      expect((user['attachments'] as List).map((f) => f['kind']), [
        'image',
        'audio',
        'video',
        'file',
      ]);
      Future<Uint8List> read(String id, int index) async {
        final transfer = await call('media.read', {
          ...where,
          'messageId': id,
          'index': index,
        });
        final out = BytesBuilder(copy: false);
        while (true) {
          final next = await call('media.next', {'handle': transfer['handle']});
          if (next['done'] == true) break;
          out.add(base64Decode(next['data'] as String));
        }
        return out.takeBytes();
      }

      for (final (i, f) in files.indexed) {
        final bytes = await read(user['id'] as String, i);
        if (i == 0) {
          expect(bytes.take(4), [137, 80, 78, 71]);
        } else {
          expect(bytes, f.$3);
        }
      }
      await call('chat.editInput', {
        ...where,
        'messageId': user['id'],
        'attachments': [await stage(files[1])],
        'text': '替换附件',
        'requestId': 'edit',
      });
      await _until(() => owner.reply == null);
      final edited = (await history()).first;
      expect((edited['attachments'] as List).single['kind'], 'audio');
      expect(await read(edited['id'] as String, 0), files[1].$3);
      await call('chat.send', {
        ...where,
        'text': 'FILE_CARD_ACTIONS',
        'requestId': 'file',
      });
      await _until(() => owner.reply == null);
      final delivered = (await history()).firstWhere(
        (e) => e['kind'] == 'file',
      );
      expect(
        utf8.decode(await read(delivered['id'] as String, 0)),
        contains('港口'),
      );
      final archive = ChatState(
        _MemoryStore(),
        chats: [
          Conversation('archive', '角色', [
            for (final (i, kind) in ['image', 'speech', 'video'].indexed)
              Message(
                'result$i',
                '',
                user: false,
                richMessage: MessageChoices.read('abcdefghijkl', '媒体', kind, [
                  ('a' * 32) + '.' + files[i].$1.split('.').last,
                ], direct: true)!,
              ),
          ], dshOrigin: owner.dshOrigin),
        ],
      );
      addTearDown(archive.dispose);
      await archive.connectDsh(actionsLink);
      var approvals = 0;
      final viewer = SpaceApi(
        archive,
        approve: (_, _, _) async {
          approvals++;
          return true;
        },
        emit: (_) {},
        isCurrent: () => true,
      );
      addTearDown(viewer.dispose);
      final list =
          await viewer.dispatch('chat.history', {'chatId': 'archive'}) as Map;
      expect((list['items'] as List).length, 3);
      for (var i = 0; i < 3; i++) {
        final transfer =
            await viewer.dispatch('media.read', {
                  'chatId': 'archive',
                  'messageId': 'result$i',
                  'index': 0,
                })
                as Map;
        expect(transfer['mime'], files[i].$2);
        final args = {'handle': transfer['handle']};
        final chunk = await viewer.dispatch('media.next', args) as Map;
        expect(base64Decode(chunk['data'] as String), files[i].$3);
        expect(
          await viewer.dispatch('media.next', args),
          containsPair('done', true),
        );
      }
      expect(approvals, 2);
      expect(owner.activeRole, '草稿角色');
      expect(owner.readComposer(), draft);
    },
    skip: actionsLink == null ? '需要隔离的聊天主机' : false,
  );
}

String? _lastDshReply(ChatState state) {
  final record = state.current!;
  return record.assistantPreview?.replyText(
    state.officialChat(record.dshSession)?.nodes,
  );
}

Iterable<DshChatRow> _liveRows(ChatState state) {
  final chat = state.officialChat(state.current?.dshSession);
  if (chat == null) return const [];
  return chat.nodes.order.value
      .map((key) => chat.nodes.row(key).value)
      .whereType<DshChatRow>()
      .where((row) => row.live && row.kind == 'assistant-step');
}

Future<void> _until(bool Function() ready, {String Function()? label}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  final scheduler = SchedulerBinding.instance;
  while (!ready()) {
    if (DateTime.now().isAfter(deadline))
      fail(label?.call() ?? 'DSH 未在时限内完成操作');
    // flutter test's headless engine only progresses this real HTTP scenario
    // when the test pumps Flutter frames. Production waits for display vsync.
    if (scheduler.hasScheduledFrame || scheduler.transientCallbackCount > 0) {
      scheduler.handleBeginFrame(
        Duration(microseconds: _frameClock.elapsedMicroseconds),
      );
      scheduler.handleDrawFrame();
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

class _MemoryStore extends PreviewStore {
  final saved = <String, Object?>{};
  String? chats;

  @override
  Future<void> save(Map<String, Object?> changed) async {
    saved.addAll(changed);
    chats = changed['chats'] as String? ?? chats;
  }
}
