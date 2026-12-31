import 'dart:async';

import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter_test/flutter_test.dart';
import 'package:relink/composer.dart';
import 'package:relink/chat_conversation_body.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/creator_review.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/chat_beauty.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/voice_output.dart';

class _Host implements DshRemote {
  final saved = <DshJson>[];
  final replies = <DshJson>[];
  int claims = 0;
  @override
  Future<String> claimCreator(String sessionId, String id) async {
    claims++;
    return 'one';
  }

  @override
  Future<void> finishCreator(
    String sessionId,
    String id,
    DshJson result, {
    String? token,
  }) async {
    expect(token, 'one');
    replies.add(result);
  }

  @override
  Stream<DshJson> watchMcpServers() async* {
    yield {'revision': 'v1', 'available': true, 'servers': []};
  }

  @override
  Future<void> saveMcpServer(
    DshJson draft,
    String revision, {
    String? id,
  }) async {
    expect(revision, 'v1');
    saved.add(draft);
  }

  @override
  Future<Object?> saveRichCardTemplate(DshJson draft) async {
    saved.add(draft);
    return {...draft, 'id': 'template-1', 'action': 'none'};
  }

  final choices = <(String, String, String)>[];
  @override
  Future<void> answerPhoneChoice(
    String sessionId,
    String id,
    String choice,
  ) async {
    choices.add((sessionId, id, choice));
  }

  final decisions = <(String, String, bool)>[];
  @override
  Future<void> answerReview(String sessionId, String id, bool allow) async {
    decisions.add((sessionId, id, allow));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StreamingHost extends _Host {
  final _reset = Completer<void>();
  @override
  Future<void> get pollReset => _reset.future;
  final _end = Completer<DshJson>();
  var version = 0;
  @override
  Future<DshJson> readChat(
    String sessionId,
    DshJson? cursor, {
    bool prepareDraft = false,
    bool waitForChange = true,
  }) async {
    if (version == 602) return _end.future;
    final v = ++version;
    DshJson row(String key, String text) => {
      'node': {
        'key': key,
        'kind': key == 'answer' ? 'assistant-step' : 'user',
        'visibility': 'visible',
        'data': {
          'status': 'running',
          key == 'answer' ? 'blocks' : 'content': [
            {'kind': 'text', 'text': text},
          ],
        },
      },
    };
    return {
      'cursor': {'epoch': 'creator', 'version': v},
      if (v == 1 || v == 301) 'runningSubagents': 2,
      if (v == 602) 'runningSubagents': 0,
      if (v == 1 || v == 301)
        'review': {
          'id': 'review-1',
          'kind': 'approval',
          'tool': 'plugin_manager',
        },
      if (v == 602) 'review': null,
      if (v == 1)
        'snapshot': {
          'order': [for (var i = 0; i < 64; i++) 'history-$i', 'answer'],
          'nodes': [
            for (var i = 0; i < 64; i++) row('history-$i', '历史 $i'),
            row('answer', '开头'),
          ],
        }
      else
        'changes': [
          {
            'version': v,
            'removed': [],
            'upserts': [if (v != 602) row('answer', '开头${'一段文字' * (v - 1)}')],
          },
        ],
    };
  }
}

class _FontStore extends PreviewStore {
  @override
  Future<void> save(Map<String, Object?> changed) async {}
}

class _Local extends ChatState {
  _Local(this.host, {PreviewStore store = const PreviewStore()})
    : super(
        store,
        saved: const {'open': 'c', 'roleIds': '{"桃":"r"}'},
        chats: const [Conversation('c', '桃', [], workId: 'w', dshSession: 's')],
      );
  int stops = 0;
  @override
  void stop() => stops++;

  final _Host host;
  @override
  DshRemote? get localDshConnection => host;
}

void main() {
  test(
    'creator checks voice binding silently and only for the active work',
    () async {
      final host = _Host();
      final chat = _Local(host);
      final session = DshChat(host, 's');
      addTearDown(chat.dispose);
      addTearDown(session.dispose);
      final profile = VoiceOutputProfile(
        name: '配音',
        protocol: VoiceProtocol.minimax,
        base: VoiceProtocol.minimax.base,
        model: VoiceProtocol.minimax.model,
        voice: 'private',
      );
      chat.voiceOutput.settings.value = VoiceOutputSettings([
        profile,
      ], profile.id);
      final request = <String, Object?>{
        'kind': 'creator',
        'roleId': 'r',
        'workId': 'w',
        'tool': 'account.voices',
      };
      final data =
          (await chat.readCreator(session, request))['data'] as DshJson;
      final before = (data['accounts'] as List).single as DshJson;
      expect(
        before.keys,
        unorderedEquals(['id', 'label', 'baseURL', 'provider', 'model']),
      );
      expect(before['id'], profile.id);
      expect(
        (await chat.readCreator(session, {
          ...request,
          'workId': 'other',
        }))['status'],
        'unavailable',
      );
      request.addAll({'tool': 'account.voiceCurrent', 'before': before});
      expect((await chat.readCreator(session, request))['status'], 'applied');
      chat.voiceOutput.settings.value = const VoiceOutputSettings([], '');
      expect((await chat.readCreator(session, request))['status'], 'conflict');
      expect(host.claims, 0);
      expect(host.decisions, isEmpty);
    },
  );
  test(
    '600 streamed fragments leave review, history and order alone',
    () async {
      final host = _StreamingHost();
      final session = DshChat(host, 'creator');
      addTearDown(session.dispose);
      int reviews = 0, history = 0, order = 0, answer = 0;
      session.review.addListener(() => reviews++);
      final workers = <int>[];
      session.nodes.runningSubagents.addListener(
        () => workers.add(session.nodes.runningSubagents.value),
      );
      session.nodes.order.addListener(() => order++);
      session.nodes.row('history-63').addListener(() => history++);
      session.nodes.row('answer').addListener(() => answer++);
      session.start();
      await Future<void>.delayed(Duration.zero);
      expect(session.status.value, isNull);
      expect(host.version, 602);
      expect(workers, [2, 0]);
      expect([reviews, history, order, answer], [2, 1, 1, 601]);
      expect(host.claims, 0);
      expect(host.decisions, isEmpty);
    },
  );
  testWidgets('creator fonts require approval and a fresh selection', (
    tester,
  ) async {
    final host = _Host();
    final chat = _Local(host, store: _FontStore());
    final session = DshChat(host, 's');
    addTearDown(chat.dispose);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CreatorReview(session: session, chat: chat),
        ),
      ),
    );
    final request = <String, Object?>{
      'kind': 'creator',
      'roleId': 'r',
      'workId': 'w',
      'tool': 'font.list',
    };
    final before = (await chat.readCreator(session, request))['data'];
    expect(before, isNotNull);
    for (final decision in ['拒绝', '确认保存']) {
      session.review.value = {
        ...request,
        'id': decision,
        'tool': 'font.apply',
        'before': before,
        'draft': {
          'changes': {'ui': 'happy', 'chat': 'system', 'repliesOnly': true},
        },
      };
      await tester.pump();
      await tester.tap(find.text('核对字体设置'));
      await tester.pumpAndSettle();
      expect(find.textContaining('站酷快乐体'), findsOneWidget);
      expect(chat.fonts.ui.value, 'system');
      await tester.tap(find.text(decision));
      await tester.pumpAndSettle();
    }
    expect(host.claims, 1);
    expect(host.replies.single['status'], 'applied');
    expect(chat.fonts.ui.value, 'happy');
    expect(chat.fonts.chat.value, (id: 'system', repliesOnly: true));
    expect(
      (await chat.applyCreator(session, session.review.value!))['status'],
      'conflict',
    );
  });

  testWidgets(
    'creator beauty preview leaves live selection unchanged on rejection',
    (tester) async {
      final host = _Host();
      final chat = _Local(host);
      final session = DshChat(host, 's');
      addTearDown(chat.dispose);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CreatorReview(session: session, chat: chat),
          ),
        ),
      );
      session.review.value = {
        'id': 'look',
        'kind': 'creator',
        'tool': 'beauty.apply',
        'roleId': 'r',
        'workId': 'w',
        'draft': {
          'changes': {'userBubble': 'pink'},
        },
      };
      await tester.pump();
      await tester.tap(find.text('预览聊天美化'));
      await tester.pumpAndSettle();
      expect(find.textContaining('樱粉'), findsOneWidget);
      expect(chat.beauty.selected(BeautyPart.userBubble), isEmpty);
      await tester.tap(find.text('拒绝'));
      await tester.pumpAndSettle();
      expect(host.claims, 0);
      expect(chat.beauty.selected(BeautyPart.userBubble), isEmpty);
    },
  );
  testWidgets(
    'creator MCP draft uses official editable form and returns no credential',
    (tester) async {
      final host = _Host();
      final chat = _Local(host);
      final session = DshChat(host, 's');
      addTearDown(chat.dispose);
      addTearDown(session.dispose);
      session.review.value = {
        'kind': 'creator',
        'tool': 'mcp.add',
        'id': 'mcp',
        'roleId': 'r',
        'workId': 'w',
        'draft': {'url': 'https://example.invalid/mcp', 'name': 'weather'},
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CreatorReview(session: session, chat: chat),
          ),
        ),
      );
      await tester.tap(find.text('添加 MCP 服务器'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开连接器'));
      await tester.pumpAndSettle();
      expect(find.text('weather'), findsOneWidget);
      expect(find.text('https://example.invalid/mcp'), findsOneWidget);
      expect(host.saved, isEmpty);
      await tester.tap(find.text('Bearer 令牌'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'private-key');
      await tester.ensureVisible(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(host.saved.single['token'], 'private-key');
      expect(host.replies.single['status'], 'applied');
      expect(host.replies.single['tested'], false);
      expect(host.replies.toString(), isNot(contains('private-key')));
    },
  );

  testWidgets(
    'creator rejects a card without saving and claims only the next one',
    (tester) async {
      final host = _Host();
      final chat = _Local(host);
      final session = DshChat(host, 's');
      addTearDown(chat.dispose);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CreatorReview(session: session, chat: chat),
          ),
        ),
      );
      for (final decision in ['拒绝', '确认保存']) {
        session.review.value = {
          'kind': 'creator',
          'tool': 'card.save',
          'id': decision,
          'roleId': 'r',
          'workId': 'w',
          'draft': {
            'name': '雨天',
            'description': '约定',
            'html': '<html>雨天</html>',
          },
        };
        await tester.pump();
        await tester.tap(find.text('核对互动卡片'));
        await tester.pumpAndSettle();
        expect(host.saved, isEmpty);
        await tester.tap(find.text(decision));
        await tester.pumpAndSettle();
      }
      expect(host.claims, 1);
      expect(host.saved.single['name'], '雨天');
      expect(host.replies.single['id'], 'template-1');
    },
  );
  testWidgets(
    'phone choice resumes the live request once without sending a message',
    (tester) async {
      final host = _Host();
      final chat = DshChat(host, 'phone-session');
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CreatorReview(session: chat)),
        ),
      );
      chat.review.value = {
        'id': 'choose-1',
        'kind': 'phoneChoice',
        'title': '打开哪个应用？',
        'options': ['相册', '相册 分身'],
      };
      await tester.pump();
      expect(find.text('相册'), findsOneWidget);
      expect(find.text('查看权限请求'), findsNothing);
      await tester.tap(find.text('相册 分身'));
      await tester.pump();
      expect(host.choices, isEmpty);
      await tester.tap(find.text('确认'));
      await tester.tap(find.text('确认'));
      await tester.pump();
      expect(host.choices, [('phone-session', 'choose-1', '相册 分身')]);
      expect(host.decisions, isEmpty);
      chat.review.value = null;
      await tester.pump();
      expect(find.text('相册 分身'), findsNothing);
    },
  );

  testWidgets(
    'phone choice temporarily replaces the composer and keeps the editor',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);
      final host = _Host();
      final chat = _Local(host);
      final session = DshChat(host, 's');
      final focus = FocusNode();
      final draft = TextEditingController(text: '先留着这段草稿');
      addTearDown(chat.dispose);
      addTearDown(session.dispose);
      addTearDown(focus.dispose);
      addTearDown(draft.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: ChatConversationBody(
              color: Colors.black,
              composerFocus: focus,
              readingInset: 0,
              header: const SizedBox.shrink(),
              timeline: ListView.builder(
                reverse: true,
                itemCount: 1000,
                itemExtent: 50,
                itemBuilder: (_, i) => Text('消息 $i'),
              ),
              composer: CreatorReview(
                session: session,
                chat: chat,
                composer: Composer(
                  draft: draft,
                  focus: focus,
                  chat: chat,
                  generatingHere: true,
                  busy: false,
                  availableTextHeight: 436,
                ),
              ),
            ),
          ),
        ),
      );
      final editor = find.byType(EditableText);
      final original = tester.state<EditableTextState>(editor);
      focus.requestFocus();
      await tester.pump();
      draft.selection = const TextSelection(baseOffset: 1, extentOffset: 4);
      await tester.pump();
      final saved = draft.value;
      final editable = original.renderEditable;
      final element = tester.element(editor);
      session.review.value = {
        'id': '1',
        'kind': 'phoneChoice',
        'title': '打开哪个应用？',
        'options': ['相册', '相册 分身'],
      };
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
      expect(editor, findsNothing);
      expect(find.text('停止任务'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts;
      final log = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (identical(e, element)) builds++;
      };
      debugOnProfilePaint = (render) {
        if (identical(render, editable)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(editable.toStringShort()))
          layouts++;
      };
      try {
        for (var i = 0; i < 10; i++) {
          await tester.tap(find.text(i.isEven ? '相册' : '相册 分身'));
          await tester.pumpAndSettle();
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect([builds, layouts, paints], [0, 0, 0]);
      expect(host.choices, isEmpty);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      session.review.value = {...session.review.value!, 'id': '2'};
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(chat.stops, 1);
      expect(host.choices, isEmpty);
      session.review.value = null;
      await tester.pumpAndSettle();
      expect(tester.state<EditableTextState>(editor), same(original));
      expect(draft.value, saved);
      session.review.value = {
        'id': '3',
        'kind': 'phoneChoice',
        'title': '请在虚拟屏中选择要打开的应用',
        'options': ['已选好，继续'],
      };
      await tester.pumpAndSettle();
      expect(find.text('确认'), findsNothing);
      await tester.tap(find.text('已选好，继续'));
      expect(host.choices, [('s', '3', '已选好，继续')]);
      session.review.value = null;
      await tester.pumpAndSettle();
      expect(tester.state<EditableTextState>(editor), same(original));
      expect(draft.value, saved);
    },
  );

  testWidgets('approval binds one decision to the live request only', (
    tester,
  ) async {
    final host = _Host();
    final chat = DshChat(host, 'session');
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CreatorReview(session: chat)),
      ),
    );
    expect(find.text('查看权限请求'), findsNothing);
    Future<void> open(String id) async {
      chat.review.value = {
        'id': id,
        'kind': 'approval',
        'tool': 'plugin_manager',
        'reason': 'install_bundle demo',
      };
      await tester.pump();
      expect(find.text('请求批准'), findsOneWidget);
      expect(find.textContaining('插件变更影响'), findsOneWidget);
      expect(find.textContaining('install_bundle demo'), findsOneWidget);
    }

    await open('expired');
    final old = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '允许一次'))
        .onPressed!;
    chat.review.value = null;
    old();
    await tester.pump();
    expect(find.text('允许一次'), findsNothing);
    expect(host.decisions, isEmpty);
    await open('first');
    await tester.tap(find.text('拒绝'));
    await tester.tap(find.text('允许一次'));
    await tester.pumpAndSettle();
    await open('second');
    await tester.tap(find.text('允许一次'));
    await tester.pumpAndSettle();
    expect(host.decisions, [
      ('session', 'first', false),
      ('session', 'second', true),
    ]);
  });

  testWidgets(
    'inline approval preserves the focused draft and scrolls long commands',
    (tester) async {
      final session = DshChat(_Host(), 'narrow');
      final draft = TextEditingController(text: '保留草稿')
        ..selection = const TextSelection.collapsed(offset: 2);
      final focus = FocusNode();
      addTearDown(session.dispose);
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 580);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: CreatorReview(
              session: session,
              composer: TextField(controller: draft, focusNode: focus),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      final editor = tester.state(find.byType(EditableText));
      final saved = draft.value;
      final command = 'echo ${'abc ' * 400}';
      session.review.value = {
        'id': 'one',
        'kind': 'approval',
        'tool': 'shell_command',
        'reason': '运行命令',
        'command': command,
      };
      tester.view.viewInsets = const FakeViewPadding(bottom: 282);
      await tester.pumpAndSettle();
      expect(find.text(command), findsOneWidget);
      expect(find.text('允许一次').hitTestable(), findsOneWidget);
      expect(find.text('拒绝').hitTestable(), findsOneWidget);
      expect(focus.hasFocus, isTrue);
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -130),
      );
      await tester.pumpAndSettle();
      expect(find.text('允许一次').hitTestable(), findsOneWidget);
      session.review.value = null;
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(EditableText)), same(editor));
      expect(draft.value, saved);
      expect(focus.hasFocus, isTrue);
    },
  );
}
