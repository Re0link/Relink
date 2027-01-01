import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:relink/lobby.dart' show Lobby;
import 'package:relink/glass_dock.dart' show GlassDock;
import 'package:relink/role_catalog.dart';
import 'package:relink/role_profile.dart';
import 'package:relink/spaces.dart';
import 'package:relink/portrait_actions.dart';
import 'package:relink/role_photo.dart';
import 'package:relink/controls.dart' show RoundAction;
import 'package:relink/user_profile.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_process_icons.dart';
import 'package:relink/reply_waiting.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/main.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/companion_chrome.dart';
import 'package:relink/settings.dart' show SettingsTopBar;
import 'package:relink/companion_document.dart';
import 'package:relink/timeline_viewport.dart';

class _Store extends PreviewStore {
  @override
  bool get canDictate => true;
  @override
  bool get canPickChatAttachments => true;
  @override
  Future<void> save(Map<String, Object?> changed) async {}
}

class _PhotoStore extends _Store {
  final saved = <String, Object?>{};
  int photoWrites = 0;
  @override
  Future<void> save(Map<String, Object?> changed) async {
    if (changed.containsKey('rolePhotos')) photoWrites++;
    saved.addAll(changed);
  }
}

class _PortraitChat extends ChatState {
  _PortraitChat({String? roles, List<Conversation>? rooms})
    : super(
        _Store(),
        saved: {
          'open': 'test',
          'customRoles':
              roles ?? '[{"name":"测试","description":"","motion":"dynamic"}]',
        },
        chats:
            rooms ??
            const [
              Conversation('test', '测试', [
                Message('a', '你好', user: true, pending: true, batch: 'a'),
              ], dshOrigin: 'test'),
            ],
      );
  bool _queued = false;
  ActiveReply? _active;
  @override
  ActiveReply? get reply => _active;
  void begin() {
    _active = ActiveReply('test', 'answer')
      ..companionInputs = current!.messages;
    queue(false);
  }

  void finish() {
    final previous = _active;
    _active = null;
    notifyListeners();
    previous?.text.dispose();
  }

  int version = 0;
  void step(
    String kind, {
    String? tool,
    String? text,
    String? pending,
    bool open = false,
    bool answer = false,
  }) {
    final row = <String, Object?>{
      'key': 'phase',
      'kind': kind,
      'visibility': 'visible',
      'anchorSeq': 2,
      'location': <String, Object?>{
        'kind': 'step',
        'turn': <String, Object?>{'turn': 1},
      },
      'data': <String, Object?>{
        'turn': 1,
        'status': 'running',
        if (tool != null)
          'root': <String, Object?>{
            'name': tool,
            if (pending != null) ...{
              'kind': 'tool-result',
              'content': [
                {
                  'type': 'text',
                  'text': jsonEncode({
                    'templateName': '红包',
                    'pendingStatus': pending,
                  }),
                },
              ],
            } else
              'phase': 'start',
            'callId': 'task',
            'argsRaw': '{}',
          },
        if (text != null)
          'blocks': [
            <String, Object?>{
              'kind': answer ? 'text' : 'reasoning',
              'text': text,
            },
          ],
      },
    };
    history.apply({
      'cursor': <String, Object?>{'epoch': 'a', 'version': ++version},
      'snapshot': <String, Object?>{
        'order': [
          if (open || pending != null) 'control',
          if (kind.isNotEmpty) 'phase',
        ],
        'nodes': [
          if (open || pending != null)
            <String, Object?>{
              'node': <String, Object?>{
                'key': 'control',
                'kind': 'turn-process',
                'visibility': 'visible',
                'anchorSeq': 1,
                'data': <String, Object?>{'turn': 1},
                'location': <String, Object?>{
                  'kind': 'turn',
                  'turn': <String, Object?>{
                    'turn': 1,
                    'status': 'open',
                    'start': <String, Object?>{'time': 1234},
                  },
                },
              },
            },
          if (kind.isNotEmpty) <String, Object?>{'node': row},
        ],
      },
    });
  }

  final history = DshChatNodes();
  @override
  DshChatNodes? coldHistory(String? session) =>
      session == 'other' ? null : history;
  @override
  bool companionReplyQueuedFor(Conversation? chat) =>
      _queued && chat?.id == 'test';
  void queue(bool next) {
    _queued = next;
    notifyListeners();
  }

  @override
  void dispose() {
    history.dispose();
    super.dispose();
  }
}

class _Players {
  final sources = <String>[];
  final endings = <int, Completer<void>>{};
  final ids = <int>[];
  final released = <int>[];
  final active = <int>{};
  int peak = 0;
  Completer<void>? delay;

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments as Map;
    final id = args['id'] as int;
    switch (call.method) {
      case 'open':
        final index = sources.length;
        sources.add(args['path'] as String);
        ids.add(id);
        active.add(index);
        if (active.length > peak) peak = active.length;
        final gate = delay;
        delay = null;
        if (gate != null) await gate.future;
        return {'texture': index, 'ratio': 1.0};
      case 'waitEnded':
        await (endings[id] = Completer<void>()).future;
        return null;
      case 'close':
        final index = ids.indexOf(id);
        active.remove(index);
        released.add(index);
        final end = endings.remove(id);
        if (end != null && !end.isCompleted) end.complete();
        return null;
      case 'visible':
        return null;
      default:
        throw MissingPluginException();
    }
  }
}

final _poster = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGNUXfuSgRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBSnAHjZZ476wAAAABJRU5ErkJggg==',
);

List<Object> _mockFrames(WidgetTester tester) {
  final calls = <Object>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('app.rp.preview/platform'),
    (call) async {
      if (call.method != 'resourceThumbnail') return null;
      calls.add(call.arguments as Object);
      return {'bytes': _poster};
    },
  );
  return calls;
}

void main() {
  void reduceMotion(WidgetTester tester) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  testWidgets('inbox menu pins, hides and restores via contact chat', (
    tester,
  ) async {
    reduceMotion(tester);
    final store = _PhotoStore();
    final chat = await ChatState.restore(store, {
      'customRoles': jsonEncode([const ChatRole('海风', '', opening: '早上好')]),
    });
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('Relink'));
    final other = find.byKey(const ValueKey('海风'));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> menu(String action) async {
      await tester.longPress(other);
      await tester.pumpAndSettle();
      expect(find.text('隐藏会话'), findsOneWidget);
      await tap(find.text(action));
    }

    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(other).dy));
    final cloud = find.byKey(const ValueKey('assistant-cloud'));
    final portrait = tester.element(cloud);
    final list = find.byKey(const PageStorageKey('lobby-messages'));
    final top = tester.getTopLeft(list).dy;
    expect(tester.getTopLeft(first).dy, top);
    expect(tester.getTopLeft(cloud).dy, top + 10);
    final rowHeight = tester.getSize(first).height;
    await menu('置顶');
    expect(chat.inboxPinned('海风'), isTrue);
    final fill = find
        .descendant(of: other, matching: find.byType(ColoredBox))
        .first;
    expect(tester.getTopLeft(fill).dy, top);
    expect(tester.getTopLeft(first).dy, top + rowHeight);
    expect(tester.widget<ColoredBox>(fill).color, const Color(0xfff5f6f8));
    expect(tester.element(cloud), same(portrait));
    expect(find.bySemanticsLabel(RegExp('已置顶')), findsOneWidget);
    expect(tester.getTopLeft(other).dy, lessThan(tester.getTopLeft(first).dy));
    await menu('取消置顶');
    expect(tester.getTopLeft(first).dy, top);
    expect(tester.getTopLeft(cloud).dy, top + 10);
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(other).dy));
    await menu('隐藏会话');
    expect(other, findsNothing);
    expect(tester.element(cloud), same(portrait));
    expect(chat.conversations, isEmpty);
    Finder tab(String name) => find.descendant(
      of: find.byType(GlassDock),
      matching: find.bySemanticsLabel(name),
    );
    await tap(tab('联系人'));
    await tap(find.bySemanticsLabel('海风的资料'));
    expect(chat.inboxMarks.value.values, [InboxMark.hidden]);
    await tap(find.bySemanticsLabel('发消息'));
    expect(chat.inboxMarks.value, isEmpty);
    expect(find.text('早上好', findRichText: true), findsOneWidget);
    await tap(find.bySemanticsLabel('返回'));
    await tap(find.bySemanticsLabel('关闭角色页'));
    await tap(tab('消息'));
    expect(other, findsOneWidget);
    expect(chat.conversations, isEmpty);
  });

  test(
    'inbox marks survive restart and rename without changing chat history',
    () async {
      final store = _PhotoStore();
      store.saved.addAll({
        'customRoles': jsonEncode([const ChatRole('海风', '', category: '')]),
        'chats': encodeConversations(const [
          Conversation('a', '海风', [Message('1', '第一条', user: false)]),
          Conversation('b', '海风', [Message('2', '第二条', user: false)]),
        ]),
        'open': 'a',
      });
      final chat = await ChatState.restore(store, store.saved);
      final original = chat.conversations;
      chat.toggleInboxPin('海风');
      chat.hideInboxEntry('海风');
      await Future<void>.delayed(Duration.zero);
      expect(chat.roleEntries, isEmpty);
      expect(chat.conversations, same(original));
      chat.dispose();
      final again = await ChatState.restore(store, store.saved);
      addTearDown(again.dispose);
      expect(again.roleEntries, isEmpty);
      expect(again.conversations, hasLength(2));
      again.open('b');
      expect(again.inboxPinned('海风'), isTrue);
      expect(again.roleEntries.single.id, 'b');
      await again.saveRole(
        again.role('海风').copyWith(name: '北风'),
        previousName: '海风',
      );
      expect(again.inboxPinned('北风'), isTrue);
      await again.deleteRole('北风');
      expect(again.inboxMarks.value, isEmpty);
      expect(store.saved['inboxMarks'], '{}');
    },
  );

  testWidgets('Relink starts in messages and contacts with a moving cloud', (
    tester,
  ) async {
    final store = _PhotoStore();
    final chat = await ChatState.restore(store, store.saved);
    addTearDown(chat.dispose);
    expect(chat.activeRole, 'Relink');
    expect(chat.replyModeForRole('Relink'), ReplyMode.assistant);
    expect(chat.galleryRoles.value.single.name, 'Relink');
    expect(store.saved, isEmpty);
    final players = _Players();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('relink/portrait'),
      players.handle,
    );
    final frames = _mockFrames(tester);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    const opening = '你好，我是 Relink。今天想一起做点什么？';
    expect(find.text(opening), findsOneWidget);
    final row = find.byKey(const ValueKey('Relink'));
    final cloud = find.byKey(const ValueKey('assistant-cloud'));
    final image = find.descendant(of: row, matching: cloud);
    expect(tester.getSize(image), const Size.square(50));
    final original = tester.element(image);
    final surface = tester.renderObject(image);
    final summary = tester.renderObject(find.text(opening));
    final oldBuild = debugOnRebuildDirtyWidget, oldPaint = debugOnProfilePaint;
    final oldLayout = debugPrintLayouts, log = debugPrint;
    int builds = 0, layouts = 0, paints = 0, cloudPaints = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is Lobby || e.widget.key == const ValueKey('Relink'))
        builds++;
    };
    debugOnProfilePaint = (r) {
      if (r == surface) cloudPaints++;
      if (r == summary) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.startsWith('Laying out') &&
          (message.contains(surface.toStringShort()) ||
              message.contains(summary.toStringShort())))
        layouts++;
    };
    try {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrintLayouts = oldLayout;
      debugPrint = log;
    }
    expect([builds, layouts, paints, cloudPaints], [0, 0, 0, 12]);
    reduceMotion(tester);
    await tester.pumpAndSettle();
    expect(tester.element(image), same(original));
    expect(players.sources, isEmpty);
    expect(frames, isEmpty);
    expect(chat.conversations, isEmpty);
    await tester.tap(find.text(opening));
    await tester.pumpAndSettle();
    expect(cloud, findsOneWidget);
    expect(find.bySemanticsLabel('返回'), findsOneWidget);
    expect(find.text(opening, findRichText: true), findsOneWidget);
    expect(find.bySemanticsLabel('复制回复'), findsOneWidget);
    final retry = find.byWidgetPredicate(
      (w) => w is RoundAction && w.label == '重新生成',
    );
    expect(tester.widget<RoundAction>(retry).onTap, isNull);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('更多消息操作'));
    await tester.pumpAndSettle();
    for (final action in ['编辑消息', '删除消息', '在新聊天中创建分支']) {
      expect(find.text(action), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chat.conversations, isEmpty);
    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(GlassDock),
        matching: find.bySemanticsLabel('联系人'),
      ),
    );
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(tester.getSize(image), const Size.square(44));
    await tester.tap(find.bySemanticsLabel('画廊视图'));
    await tester.pumpAndSettle();
    final card = tester.getSize(row);
    expect(card.aspectRatio, closeTo(.75, .001));
    expect(tester.getSize(image), card);
    await chat.deleteRole('Relink');
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    final again = await ChatState.restore(store, store.saved);
    addTearDown(again.dispose);
    expect(again.roles, isEmpty);
    expect(again.activeRole, isNot('Relink'));
  });

  testWidgets('opening menu works before and after a local DSH chat exists', (
    tester,
  ) async {
    reduceMotion(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('app.rp.preview/keyboard'),
      (_) async => null,
    );
    final store = _PhotoStore();
    final chat = await ChatState.restore(store, {}, localDshEnabled: true);
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    Future<void> tap(Finder button) async {
      await tester.tap(button);
      await tester.pumpAndSettle();
      for (var i = 0; chat.rewritingDsh && i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }
      expect(chat.rewritingDsh, isFalse);
    }

    final more = find.bySemanticsLabel('更多消息操作');
    await tap(find.text(relinkAssistant.opening));
    await tap(more);
    await tap(find.text('编辑消息'));
    await tester.enterText(find.byType(EditableText).last, '仅当前对话');
    await tester.pumpAndSettle();
    await tap(find.text('保存'));
    expect(chat.current?.messages.single.text, '仅当前对话');
    expect(find.text('仅当前对话'), findsOneWidget);
    expect(chat.role('Relink').opening, relinkAssistant.opening);
    expect(find.bySemanticsLabel('重新生成'), findsOneWidget);
    await tap(more);
    await tap(find.text('在新聊天中创建分支'));
    expect(chat.conversations, hasLength(2));
    expect(chat.current?.label, '分支 · Relink');
    await tap(more);
    await tap(find.text('删除消息'));
    await tap(find.text('删除'));
    expect(chat.current?.messages, isEmpty);
    expect(find.text('仅当前对话'), findsNothing);
    expect(chat.conversations.last.messages.single.text, '仅当前对话');
  });

  test(
    'opening actions stay local and preserve later replies and sessions',
    () async {
      final store = _PhotoStore();
      final chat = await ChatState.restore(store, {}, localDshEnabled: true);
      addTearDown(chat.dispose);
      final created = await chat.reviseOpening(
        ReplyAction.edit,
        conversation: '',
        openingRole: 'Relink',
        expected: relinkAssistant.opening,
        replacement: '当前开场白',
      );
      chat.open(created!);
      expect(chat.current!.messages.single.text, '当前开场白');
      expect(chat.current!.dshOrigin, 'relink:dsh-local');
      expect(chat.role('Relink').opening, relinkAssistant.opening);
      final history = chat.current!.withSession('session').withMessages(const [
        Message('role-opening', '当前开场白', user: false),
        Message('question', '提问', user: true),
        Message('reply', '回答', user: false),
      ]);
      final existing = ChatState(
        store,
        saved: {'open': history.id},
        chats: [history],
      );
      addTearDown(existing.dispose);
      Future<String?> run(ReplyAction action) => existing.reviseOpening(
        action,
        conversation: history.id,
        openingRole: 'Relink',
        expected: '当前开场白',
      );
      final id = await run(ReplyAction.branch);
      final branch = existing.conversations.singleWhere((c) => c.id == id);
      expect(branch.messages.single.text, '当前开场白');
      expect(branch.dshSession, isNull);
      expect(existing.current, same(history));
      await run(ReplyAction.delete);
      expect(existing.current!.dshSession, 'session');
      expect(existing.current!.messages.map((m) => m.text), ['提问', '回答']);
      await expectLater(run(ReplyAction.delete), throwsA(isA<Exception>()));
    },
  );

  testWidgets('Relink keeps one entry after first chat and restart', (
    tester,
  ) async {
    reduceMotion(tester);
    final chat = (await tester.runAsync(
      () => ChatState.restore(_Store(), {
        'chats': encodeConversations(const [
          Conversation('first', 'Relink', [Message('m', '实际回复', user: false)]),
        ]),
      }),
    ))!;
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    expect(chat.galleryRoles.value.single.isBuiltInAssistant, isTrue);
    expect(find.byKey(const ValueKey('Relink')), findsOneWidget);
    expect(find.text('实际回复'), findsOneWidget);
    expect(find.text(relinkAssistant.opening), findsNothing);
  });

  test(
    'Relink respects user roles, rename and deletion across restarts',
    () async {
      final store = _PhotoStore();
      final custom = await ChatState.restore(store, {
        'customRoles': jsonEncode([const ChatRole('Relink', '自己的角色')]),
      });
      addTearDown(custom.dispose);
      expect(custom.roles.single.description, '自己的角色');
      expect(custom.roles.single.isBuiltInAssistant, isFalse);
      final chat = await ChatState.restore(store, store.saved);
      addTearDown(chat.dispose);
      await chat.saveRole(
        relinkAssistant.copyWith(name: 'R'),
        previousName: 'Relink',
      );
      final again = await ChatState.restore(store, store.saved);
      addTearDown(again.dispose);
      expect(again.roles.single.name, 'R');
      await again.deleteRole('R');
      final removed = await ChatState.restore(store, store.saved);
      addTearDown(removed.dispose);
      expect(removed.roles, isEmpty);
    },
  );

  testWidgets('inbox openings follow each role until a reply exists', (
    tester,
  ) async {
    final chat = ChatState(
      _PhotoStore(),
      saved: {
        'customRoles': jsonEncode([
          const ChatRole('桃', '', opening: '你好，{{user}}，我是{{char}}'),
          const ChatRole('竹', '', opening: '竹的开场白'),
          const ChatRole('松', '', opening: '松的开场白'),
          const ChatRole('梅', ''),
        ]),
      },
      chats: const [
        Conversation('1', '桃', []),
        Conversation('2', '竹', [Message('m', '新回复', user: false)]),
        Conversation('3', '梅', []),
      ],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    expect(find.text('你好，User，我是桃'), findsOneWidget);
    expect(find.text('竹的开场白'), findsNothing);
    expect(find.text('新回复'), findsOneWidget);
    expect(find.text('松的开场白'), findsOneWidget);
    expect(find.byKey(const ValueKey('梅')), findsOneWidget);
    final other = tester.widget(find.text('新回复'));
    await chat.saveProfile(const UserProfile(fullName: '小明'));
    await tester.pumpAndSettle();
    expect(find.text('你好，小明，我是桃'), findsOneWidget);
    expect(tester.widget(find.text('新回复')), same(other));
    await chat.saveRole(
      chat.role('松').copyWith(opening: '改过了'),
      previousName: '松',
    );
    await tester.pumpAndSettle();
    expect(find.text('改过了'), findsOneWidget);
    expect(tester.widget(find.text('新回复')), same(other));
    expect(chat.conversations, hasLength(3));
  });

  testWidgets(
    'cold inbox portrait uses the synced static photo on first paint',
    (tester) async {
      final frames = _mockFrames(tester);
      final store = _PhotoStore();
      store.saved['customRoles'] = jsonEncode([
        const ChatRole(
          '测试',
          '',
          motion: 'dynamic',
          clips: {'working': 'work.mp4'},
        ).toJson(),
        const ChatRole('屏外', '', clips: {'idle': 'other.mp4'}).toJson(),
      ]);
      ChatState open() => ChatState(
        store,
        saved: store.saved,
        chats: const [
          Conversation('test', '测试', [Message('m', '完成', user: false)]),
          Conversation('second', '屏外', [Message('n', '更多', user: false)]),
        ],
      );
      final old = (await tester.runAsync(() async {
        final state = open();
        await state.prepareInbox(1);
        return state;
      }))!;
      expect(old.rolePhoto('测试').value?.automatic, isTrue);
      expect(store.photoWrites, 1);
      expect(frames, ['work.mp4']);
      old.dispose();
      PaintingBinding.instance.imageCache.clear();
      final chat = open();
      addTearDown(chat.dispose);
      await tester.runAsync(() async => await chat.prepareInbox(1));
      expect(chat.rolePhoto('测试').value?.automatic, isTrue);
      expect(frames, ['work.mp4']);
      expect(store.photoWrites, 1);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      final raw = find.descendant(
        of: find.byKey(const ValueKey('测试')),
        matching: find.byType(RawImage),
      );
      expect(tester.widget<RawImage>(raw).image, isNotNull);
      expect(frames.where((path) => path == 'work.mp4'), hasLength(1));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('automatic photo follows the clip until a manual replacement', (
    tester,
  ) async {
    final frames = _mockFrames(tester);
    final store = _PhotoStore();
    final chat = ChatState(store, saved: const {}, chats: const []);
    addTearDown(chat.dispose);
    const role = ChatRole(
      '测试',
      '',
      motion: 'dynamic',
      clips: {'idle': 'first.mp4'},
    );
    await chat.saveRole(role);
    final automatic = chat.rolePhoto('测试').value;
    expect(automatic?.automatic, isTrue);
    await chat.saveRole(role.copyWith(description: '新描述'), previousName: '测试');
    expect(chat.rolePhoto('测试').value, same(automatic));
    expect(store.photoWrites, 1);
    await chat.saveRole(
      role.copyWith(clips: const {'idle': 'second.mp4'}),
      previousName: '测试',
    );
    expect(chat.rolePhoto('测试').value, isNot(same(automatic)));
    expect(frames, ['first.mp4', 'second.mp4']);
    await chat.saveRole(role.copyWith(clips: const {}), previousName: '测试');
    expect(chat.rolePhoto('测试').value, isNull);
    expect(store.saved['rolePhotos'], '{}');
    final manual = RolePhoto(_poster);
    await chat.saveRole(role, previousName: '测试', photo: manual);
    await chat.saveRole(
      role.copyWith(clips: const {'idle': 'third.mp4'}),
      previousName: '测试',
    );
    await chat.saveRole(role.copyWith(clips: const {}), previousName: '测试');
    expect(chat.rolePhoto('测试').value, same(manual));
    expect(frames, ['first.mp4', 'second.mp4']);
    await chat.deleteRole('测试');
    expect(store.saved['rolePhotos'], '{}');
  });

  testWidgets('dock returns to the inbox portrait on the very first frame', (
    tester,
  ) async {
    final players = _Players();
    final frames = _mockFrames(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('relink/portrait'),
      players.handle,
    );
    final chat = (await tester.runAsync(() async {
      final state = _PortraitChat(
        roles: jsonEncode([
          const ChatRole(
            '测试',
            '',
            motion: 'dynamic',
            clips: {'idle': 'idle.mp4'},
          ).toJson(),
        ]),
        rooms: const [
          Conversation('test', '测试', [Message('m', '完成', user: false)]),
        ],
      );
      await state.prepareInbox(1);
      return state;
    }))!;
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('测试'));
    final picture = find.descendant(of: row, matching: find.byType(Image));
    final raw = find.descendant(of: row, matching: find.byType(RawImage));
    final image = tester.widget<Image>(picture).image;
    await tester.runAsync(() => precacheImage(image, tester.element(picture)));
    await tester.pump();
    expect(tester.widget<RawImage>(raw).image, isNotNull);
    Finder tab(String label) => find.descendant(
      of: find.byType(GlassDock),
      matching: find.bySemanticsLabel(label),
    );
    var ready = 0;
    for (var i = 0; i < 5; i++) {
      await tester.tap(tab('联系人'));
      await tester.pumpAndSettle();
      expect(find.text('完成'), findsNothing);
      await tester.tap(tab('消息'));
      await tester.pump();
      expect(find.text('完成'), findsOneWidget);
      if (tester.widgetList<RawImage>(raw).singleOrNull?.image != null) ready++;
      await tester.pumpAndSettle();
    }
    expect((ready, frames.length, players.sources.length), (5, 1, 0));
    await tester.runAsync(
      () => chat.saveRole(
        chat
            .role('测试')
            .copyWith(
              clipCrops: const {
                'idle': (x: .1, y: 0.0, zoom: 1.2, startMs: 350, endMs: null),
              },
            ),
        previousName: '测试',
      ),
    );
    await tester.pumpAndSettle();
    expect(frames, [
      'idle.mp4',
      {'path': 'idle.mp4', 'startMs': 350},
    ]);
  });

  testWidgets(
    'chat shows the inbox portrait on every first frame before video opens',
    (tester) async {
      final players = _Players();
      final frames = _mockFrames(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('relink/portrait'),
        players.handle,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      final chat = (await tester.runAsync(() async {
        final state = _PortraitChat(
          roles: jsonEncode([
            const ChatRole(
              '测试',
              '',
              motion: 'dynamic',
              clips: {'idle': 'idle.mp4'},
              clipCrops: {
                'idle': (x: .3, y: 0.0, zoom: 1.3, startMs: 450, endMs: null),
              },
            ).toJson(),
          ]),
          rooms: const [
            Conversation('test', '测试', [Message('m', '完成', user: false)]),
          ],
        );
        await state.prepareInbox(1);
        return state;
      }))!;
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image).first).image;
      await tester.runAsync(
        () => precacheImage(image, tester.element(find.byType(Image).first)),
      );
      await tester.pump();
      final header = find.byKey(const ValueKey('shared-avatar'));
      final poster = find.descendant(
        of: header,
        matching: find.byType(RawImage),
      );
      for (var i = 0; i < 3; i++) {
        final gate = players.delay = Completer<void>();
        await tester.tap(find.text('测试'));
        for (var n = 0; n < 10 && header.evaluate().isEmpty; n++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(header, findsOneWidget);
        for (var j = 0; j < 6; j++) {
          expect(
            find.descendant(of: header, matching: find.text('测')),
            findsNothing,
          );
          expect(poster, findsOneWidget);
          expect(tester.widget<RawImage>(poster).image, isNotNull);
          await tester.pump(const Duration(milliseconds: 16));
        }
        gate.complete();
        await tester.pumpAndSettle();
        expect(poster, findsNothing);
        expect(find.byType(Texture), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('返回'));
        await tester.pumpAndSettle();
        expect(players.active, isEmpty);
      }
      expect(players.sources, List.filled(3, 'idle.mp4'));
      expect(frames, [
        {'path': 'idle.mp4', 'startMs': 450},
      ]);
    },
  );

  testWidgets('inline call keeps one portrait player through fullscreen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(380, 812);
    addTearDown(tester.view.reset);
    final players = _Players();
    _mockFrames(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('relink/portrait'),
      players.handle,
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('app.rp.preview/keyboard'),
      (_) async => null,
    );
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final chat = _PortraitChat(
      roles: jsonEncode([
        const ChatRole(
          '测试',
          '',
          motion: 'dynamic',
          clips: {'idle': 'idle.mp4'},
        ).toJson(),
      ]),
      rooms: const [
        Conversation('test', '测试', [Message('m', '完成', user: false)]),
      ],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final video = tester.element(find.byType(Texture));
    final input = tester.element(find.byType(EditableText));
    await tester.tap(find.bySemanticsLabel('添加附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-plus-icon-call')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
    final initial = players.sources.length;
    for (final label in ['全屏通话', '返回聊天', '全屏通话', '返回聊天', '挂断']) {
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 490));
      expect(tester.element(find.byType(Texture)), same(video));
      expect(tester.element(find.byType(EditableText)), same(input));
      expect(players.sources, ['idle.mp4']);
      expect(players.released, isEmpty);
    }
    expect(initial, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(players.active, isEmpty);
  });

  testWidgets('eight inbox portraits share a playback budget', (tester) async {
    tester.view.physicalSize = const Size(380, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final players = _Players();
    final frames = _mockFrames(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('relink/portrait'),
      players.handle,
    );
    final names = [for (var i = 0; i < 7; i++) '角色$i', '测试'];
    final chat = _PortraitChat(
      roles: jsonEncode([
        for (final name in names)
          ChatRole(
            name,
            '',
            motion: 'dynamic',
            clips: {'idle': '$name.mp4', 'working': 'work-$name.mp4'},
          ).toJson(),
      ]),
      rooms: [
        for (final name in names)
          Conversation(
            name == '测试' ? 'test' : name,
            name,
            const [Message('m', '完成', user: false)],
            dshSession: name == '测试' ? 'main' : 'other',
            updatedAt: DateTime(2026, 1, 8 - names.indexOf(name)),
          ),
      ],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ProviderScope(child: child!),
        home: Lobby(
          chat: chat,
          version: 'test',
          onOpenChat: (_, {id, role, prompt}) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('完成'), findsNWidgets(8));
    expect(players.active, isEmpty);
    expect(frames, hasLength(8));
    expect(find.byType(Image), findsNWidgets(8));
    chat.begin();
    await tester.pumpAndSettle();
    expect(players.active, hasLength(1));
    expect(players.sources, ['work-测试.mp4']);
    expect(players.peak, 1);
    chat.finish();
    await tester.pumpAndSettle();
    expect(players.active, isEmpty);
    expect(frames, hasLength(8));
    expect(find.byType(Image), findsNWidgets(8));
    await chat.saveRole(
      chat
          .role('测试')
          .copyWith(clips: const {'idle': 'new.mp4', 'working': 'work-测试.mp4'}),
      previousName: '测试',
      photo: RolePhoto(_poster),
    );
    await tester.pumpAndSettle();
    expect(frames, hasLength(8));
    expect(players.active, isEmpty);
    chat.begin();
    await tester.pumpAndSettle();
    expect(players.active, hasLength(1));
    chat.finish();
    await tester.pumpAndSettle();
    expect(frames, hasLength(8));
    expect(players.active, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(players.active, isEmpty);
  });

  testWidgets(
    'inbox portrait follows the active room without replaying on fragments',
    (tester) async {
      final players = _Players();
      final frames = _mockFrames(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('relink/portrait'),
        players.handle,
      );
      final chat = _PortraitChat(
        roles: jsonEncode([
          const ChatRole(
            '测试',
            '',
            motion: 'dynamic',
            clips: {
              'idle': 'idle.mp4',
              'working': 'working.mp4',
              'search': 'search.mp4',
            },
            portraitBindings: {'tool:web_search': 'search'},
          ).toJson(),
          const ChatRole(
            '其他',
            '',
            motion: 'static',
            clips: {'idle': 'hidden.mp4'},
          ).toJson(),
        ]),
        rooms: const [
          Conversation(
            'test',
            '测试',
            [Message('m', '上条消息', user: false)],
            dshSession: 'main',
            workId: 'work',
          ),
          Conversation('two', '其他', [
            Message('b', '另一行', user: false),
          ], dshSession: 'other'),
        ],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ProviderScope(child: child!),
          home: Lobby(
            chat: chat,
            version: 'test',
            onOpenChat: (_, {id, role, prompt}) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(players.sources, isEmpty);
      expect(find.byType(Image), findsNWidgets(2));
      expect(frames, contains('idle.mp4'));
      expect(find.text('上条消息'), findsOneWidget);
      final other = tester.widget(find.text('另一行'));
      chat.begin();
      await tester.pumpAndSettle();
      expect(find.text('正在思考'), findsOneWidget);
      expect(find.text('上条消息'), findsNothing);
      expect(players.sources, ['working.mp4']);
      chat.step('assistant-step', text: '开头');
      await tester.pumpAndSettle();
      final surface = tester.renderObject(find.byType(Texture));
      final otherText = tester.renderObject(find.text('另一行'));
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint,
          oldLayout = debugPrintLayouts,
          log = debugPrint;
      int builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget is Lobby ||
            e.widget is Texture ||
            identical(e.widget, other) ||
            e.widget.key == const ValueKey('测试') ||
            e.widget.key == const ValueKey('其他'))
          builds++;
      };
      debugOnProfilePaint = (r) {
        if (identical(r, surface) || identical(r, otherText)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null &&
            message.startsWith('Laying out') &&
            (message.contains(surface.toStringShort()) ||
                message.contains(otherText.toStringShort())))
          layouts++;
      };
      try {
        for (var i = 0; i < 12; i++) {
          chat.step('assistant-step', text: '开头$i');
          chat.reply!.text.value = '片段$i';
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect([builds, layouts, paints], [0, 0, 0]);
      expect(players.sources, ['working.mp4']);
      chat.step('tool-call', tool: 'web_search');
      await tester.pumpAndSettle();
      expect(find.text('正在查找资料'), findsOneWidget);
      expect(players.sources.last, 'search.mp4');
      chat.step('assistant-step', text: '答案', answer: true);
      await tester.pumpAndSettle();
      expect(find.text('正在回复'), findsOneWidget);
      expect(players.sources.last, 'working.mp4');
      chat.step('');
      chat.finish();
      await tester.pumpAndSettle();
      expect(find.text('上条消息'), findsOneWidget);
      expect(tester.widget(find.text('另一行')), same(other));
      expect(players.active, isEmpty);
      expect(frames.where((e) => e == 'idle.mp4'), hasLength(1));
      await chat.saveRole(
        chat.role('测试').copyWith(clips: const {'working': 'only.mp4'}),
        previousName: '测试',
      );
      await tester.pumpAndSettle();
      expect(frames.last, 'only.mp4');
      expect(players.active, isEmpty);
      expect(tester.widget(find.text('另一行')), same(other));
      await chat.saveRole(
        chat.role('测试').copyWith(motion: 'static'),
        previousName: '测试',
      );
      await tester.pumpAndSettle();
      expect(players.active, isEmpty);
      expect(find.text('测'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(players.active, isEmpty);
    },
  );

  testWidgets(
    'hidden portrait aligns three borderless surfaces and keeps tap targets',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final chat = ChatState(
        _Store(),
        saved: const {'open': 'test', 'portraitSize': '0'},
        chats: const [Conversation('test', '凛', [])],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final buttons = [
        '返回',
        '角色资料',
        '聊天记录',
      ].map((label) => find.bySemanticsLabel(label)).toList();
      for (final theme in [Appearance.light, Appearance.dark]) {
        chat.setAppearance(theme);
        await tester.pumpAndSettle();
        final center = tester.getCenter(buttons.first).dy;
        for (final button in buttons) {
          final surface = find
              .descendant(of: button, matching: find.byType(DecoratedBox))
              .first;
          final rect = tester.getRect(surface);
          final decoration =
              tester.widget<DecoratedBox>(surface).decoration as BoxDecoration;
          expect(decoration.border, isNull);
          expect(
            decoration.boxShadow,
            CompanionColors(tester.element(button)).pill,
          );
          expect(rect.height, 40);
          expect(rect.center.dy, center);
          expect(tester.getSize(button).height, 48);
          if (button == buttons[1]) {
            expect(rect.center.dx, 160);
            expect(rect.width, 64);
          } else {
            expect(rect.width, 40);
            expect(tester.getSize(button).width, 48);
          }
        }
      }
      await tester.tap(buttons[1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.bySemanticsLabel('关闭角色页'));
      await tester.pumpAndSettle();
      expect(tester.getSize(buttons[1]), const Size(64, 48));
      chat.setPortraitSize(68);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.bySemanticsLabel('打开角色页')),
        const Size.square(68),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final mode in ['', 'dynamic']) {
    testWidgets('empty portrait slots never start a player (mode "$mode")', (
      tester,
    ) async {
      final players = _Players();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('relink/portrait'),
        players.handle,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final chat = _PortraitChat(
        roles: jsonEncode([ChatRole('测试', '', motion: mode).toJson()]),
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      final avatar = find.descendant(
        of: find.byKey(const ValueKey('shared-avatar')),
        matching: find.text('测'),
      );
      for (var i = 0; i < 20; i++) {
        if (i == 10) chat.setAppearance(Appearance.dark);
        chat.queue(i.isOdd);
        await tester.pump(const Duration(milliseconds: 60));
        expect(avatar, findsOneWidget);
      }
      expect(players.sources, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'live portrait reaction plays once and returns to the current base',
    (tester) async {
      final players = _Players();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('relink/portrait'),
        players.handle,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final chat = _PortraitChat(
        roles: jsonEncode([
          const ChatRole(
            '测试',
            '',
            motion: 'dynamic',
            clips: {
              'idle': 'idle.mp4',
              'working': 'working.mp4',
              'shy': 'shy.mp4',
            },
          ).toJson(),
        ]),
      );
      chat.setRoleReplyMode('测试', ReplyMode.companion);
      addTearDown(chat.dispose);
      final role = chat.role('测试');
      expect(portraitEmotionNames(role), '害羞');
      expect(portraitEmotionNames(role.copyWith(motion: 'static')), isNull);
      expect(
        portraitEmotionNames(role.copyWith(clips: {'idle': 'idle.mp4'})),
        isNull,
      );
      var version = 0;
      void change([String? emotion]) {
        chat.history.apply({
          'cursor': <String, Object?>{'epoch': 'a', 'version': ++version},
          if (version == 1)
            'snapshot': <String, Object?>{
              'order': [],
              'nodes': [],
              'latestTurn': <String, Object?>{'id': 1},
              'reaction': <String, Object?>{'turn': 1, 'emotion': '害羞'},
            }
          else
            'changes': [
              <String, Object?>{
                'version': version,
                'upserts': [],
                'removed': [],
                if (emotion != null)
                  'reaction': <String, Object?>{'turn': 1, 'emotion': emotion},
              },
            ],
        });
      }

      Future<void> advance() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 350));
      }

      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await advance();
      change();
      change('开心');
      await advance();
      expect(players.sources, ['idle.mp4']);
      chat.queue(true);
      await advance();
      change('害羞');
      await advance();
      expect(players.sources, ['idle.mp4', 'working.mp4', 'shy.mp4']);
      final first = players.endings.values.single;
      for (var i = 0; i < 12; i++) {
        change();
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(players.sources.length, 3);
      first.complete();
      await advance();
      await advance();
      expect(players.sources.last, 'working.mp4');
      change('害羞');
      await advance();
      chat.queue(false);
      await advance();
      expect(players.sources.last, 'shy.mp4');
      players.endings.values.single.complete();
      await advance();
      await advance();
      expect(players.sources.last, 'idle.mp4');
      expect(players.peak, lessThanOrEqualTo(2));
      await tester.pumpWidget(const SizedBox());
      expect(players.active, isEmpty);
    },
  );

  testWidgets(
    'role profile keeps the live chat caption through opening, tool changes and completion',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final chat = _PortraitChat();
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      chat.begin();
      chat.step('tool-call', tool: 'web_search', open: true);
      await tester.pump();
      final search = find.text('正在查找资料');
      final caption = tester.element(search);
      await tester.tap(find.bySemanticsLabel('打开角色页'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 490));
      expect(find.bySemanticsLabel('关闭角色页'), findsOneWidget);
      expect(tester.element(search), same(caption));
      expect(find.text('在线'), findsNothing);
      final body = tester.element(find.text('开场白').first);
      final bodyRender = body.renderObject!;
      final bodyId = bodyRender.toStringShort();
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts, log = debugPrint;
      var rebuilds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element == caption || element == body) rebuilds++;
      };
      debugOnProfilePaint = (render) {
        if (identical(render, bodyRender)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(bodyId)) {
          layouts++;
        }
      };
      try {
        for (var i = 0; i < 12; i++) {
          chat.step('tool-call', tool: 'web_search', open: true);
          await tester.pump(const Duration(milliseconds: 12));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect(tester.element(search), same(caption));
      expect(tester.element(find.text('开场白').first), same(body));
      expect((rebuilds, layouts, paints), (0, 0, 0));
      chat.step('tool-call', tool: 'memory_read', open: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 560));
      expect(find.text('正在查阅记忆'), findsOneWidget);
      chat.history.review.value = {'kind': 'approval', 'id': 'check'};
      await tester.pump();
      expect(find.text('等待批准'), findsOneWidget);
      chat.history.review.value = null;
      chat.step('assistant-step', text: '回复', open: true, answer: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1050));
      expect(find.text('正在回复'), findsOneWidget);
      chat.step('');
      chat.finish();
      chat.history.runningSubagents.value = 1;
      await tester.pump();
      expect(find.text('1 个子智能体工作中'), findsOneWidget);
      chat.history.runningSubagents.value = 0;
      await tester.pump();
      expect(find.text('在线'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('关闭角色页'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('在线'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('standalone role profile follows only its own conversation', (
    tester,
  ) async {
    final chat = _PortraitChat(
      roles: '[{"name":"测试","description":""},{"name":"另一位","description":""}]',
    );
    addTearDown(chat.dispose);
    Future<void> open(String name) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RoleProfile(chat, key: ValueKey(name), role: chat.role(name)),
        ),
      );
      await tester.pump();
    }

    chat.begin();
    chat.step('tool-call', tool: 'web_search', open: true);
    await open('另一位');
    expect(find.text('在线'), findsOneWidget);
    expect(find.text('正在查找资料'), findsNothing);
    await open('测试');
    expect(find.text('正在查找资料'), findsOneWidget);
    chat.step('');
    chat.finish();
    await tester.pump();
    expect(find.text('在线'), findsOneWidget);
    chat.queue(true);
    await tester.pump();
    expect(find.text('正在思考'), findsOneWidget);
    chat.queue(false);
    await tester.pump();
    expect(find.text('在线'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'idle portrait tracks delegation and immediately prioritizes approval',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final chat = _PortraitChat();
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final nodes = chat.history;
      chat.begin();
      chat.step('tool-call', tool: 'subagent', open: true);
      await tester.pump();
      nodes.runningSubagents.value = 2;
      chat.finish();
      nodes.apply({
        'cursor': {'epoch': 'a', 'version': 2},
        'runningSubagents': 2,
        'snapshot': {'order': [], 'nodes': []},
      });
      await tester.pumpAndSettle();
      expect(find.text('2 个子智能体工作中'), findsOneWidget);
      final label = find.text('2 个子智能体工作中');
      final element = tester.element(label);
      final render = tester.renderObject(label);
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts, log = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (identical(e, element)) builds++;
      };
      debugOnProfilePaint = (r) {
        if (identical(r, render)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(render.toStringShort()))
          layouts++;
      };
      try {
        for (var version = 3; version <= 12; version++) {
          nodes.apply({
            'cursor': {'epoch': 'a', 'version': version},
            if (version.isEven) 'runningSubagents': 2,
            'changes': [
              {'version': version, 'removed': [], 'upserts': []},
            ],
          });
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect(tester.element(label), same(element));
      expect((builds, layouts, paints), (0, 0, 0));
      nodes.review.value = {'kind': 'approval', 'id': 'check'};
      await tester.pump();
      expect(find.text('等待批准'), findsOneWidget);
      expect(find.text('2 个子智能体工作中'), findsNothing);
      nodes.runningSubagents.value = 1;
      nodes.review.value = {'kind': 'phoneChoice'};
      await tester.pump();
      expect(find.text('等待批准'), findsNothing);
      expect(find.text('1 个子智能体工作中'), findsOneWidget);
      nodes.review.value = null;
      nodes.apply({
        'cursor': {'epoch': 'a', 'version': 13},
        'runningSubagents': 0,
        'changes': [
          {'version': 13, 'removed': [], 'upserts': []},
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('1 个子智能体工作中'), findsNothing);
    },
  );

  testWidgets(
    'reply dots repaint without rebuilding or laying out the caption',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final chat = _PortraitChat();
      addTearDown(chat.dispose);
      chat.setRoleReplyMode('测试', ReplyMode.companion);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      chat.history.replyOutput.track(Object(), true);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      final typing = find.byKey(const ValueKey('portrait-typing'));
      final label = find.text('正在回复');
      final row = find.ancestor(of: label, matching: find.byType(Row)).first;
      final caption = tester.element(row);
      final layout = tester.renderObject(row).toStringShort();
      final text = tester.renderObject(label);
      final icon = tester.renderObject(typing);
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts;
      final log = debugPrint;
      var builds = 0, layouts = 0, textPaints = 0, iconPaints = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (identical(element, caption)) builds++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null && message.startsWith('Laying out (')) {
          if (message.contains(layout)) layouts++;
        } else {
          log(message, wrapWidth: wrapWidth);
        }
      };
      debugOnProfilePaint = (render) {
        if (identical(render, text)) textPaints++;
        if (identical(render, icon)) iconPaints++;
      };
      Future<void> tick() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      try {
        await tick();
        expect((builds, layouts, textPaints, iconPaints), (0, 0, 0, 6));
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.renderObject(typing), same(icon));
        iconPaints = 0;
        await tick();
        expect(iconPaints, 0);
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      for (final appearance in [Appearance.light, Appearance.dark]) {
        chat.setAppearance(appearance);
        await tester.pumpAndSettle();
        final color = tester.widget<Text>(label).style!.color!;
        expect(color.r, color.g);
        expect(color.g, color.b);
        final background = CompanionColors(tester.element(typing)).chatControl;
        expect(
          typing,
          paints
            ..path(color: color)
            ..circle(color: background)
            ..circle(color: background)
            ..circle(color: background),
        );
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('profile, document pair and settings share a single thin rim', (
    tester,
  ) async {
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  companionButton(context, 'close', '关闭角色页', () {}),
                  companionPair(
                    context,
                    companionButton(
                      context,
                      'back',
                      '返回',
                      () {},
                      circle: false,
                    ),
                    companionButton(
                      context,
                      'ellipsis',
                      '更多操作',
                      () {},
                      circle: false,
                    ),
                  ),
                  const SettingsTopBar('设置'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rims = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .where((box) => box.border != null);
      expect(rims, hasLength(3));
      for (final rim in rims) {
        expect(rim.color, dark ? const Color(0xff343638) : Colors.white);
        expect(
          rim.border,
          Border.all(color: Color(dark ? 0xff343638 : 0xffe9eaeb)),
        );
        expect(rim.boxShadow ?? [], isEmpty);
      }
    }
  });

  testWidgets(
    'space stays full screen without a portrait and reuses its document',
    (tester) async {
      final players = _Players();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('relink/portrait'),
        players.handle,
      );
      final chat = _PortraitChat(
        roles: jsonEncode([
          const ChatRole(
            '测试',
            '',
            motion: 'dynamic',
            clips: {'idle': 'idle.mp4'},
          ).toJson(),
        ]),
      );
      addTearDown(chat.dispose);
      var opens = 0;
      Widget view() => MaterialApp(
        home: SpaceScreen(
          id: 'test',
          library: chat.spaces,
          onDrawer: () => opens++,
          onExit: () {},
        ),
      );
      tester.view.viewPadding = const FakeViewPadding(top: 30);
      addTearDown(tester.view.resetViewPadding);
      await tester.pumpWidget(view());
      await tester.pumpAndSettle();
      expect(find.text('测试'), findsNothing);
      expect(find.byType(Texture), findsNothing);
      final page = find.byType(SpacePage);
      final drawer = find.bySemanticsLabel('侧边栏');
      expect(tester.getRect(page), tester.getRect(find.byType(SpaceScreen)));
      expect(
        tester.getTopLeft(drawer).dy,
        30 / tester.view.devicePixelRatio + 14,
      );
      final surface = tester.state<SpacePageState>(page);
      expect(
        await surface.request('ready', {}),
        containsPair('canOpenSidebar', true),
      );
      expect(
        await surface.request('setNavigation', {'mode': 'custom'}),
        isTrue,
      );
      await tester.pump();
      expect(drawer, findsNothing);
      expect(await surface.request('openSidebar', {}), isTrue);
      expect(opens, 1);
      final content = tester.renderObject(find.byType(SpacePage));
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts;
      final log = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is SpacePage) builds++;
      };
      debugOnProfilePaint = (render) {
        if (identical(render, content)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (line, {wrapWidth}) {
        if (line?.startsWith('Laying out') == true &&
            line!.contains(content.toStringShort()))
          layouts++;
      };
      try {
        for (var i = 0; i < 6; i++) {
          await surface.request('setNavigation', {'mode': 'custom'});
          await tester.pumpWidget(view());
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect([builds, layouts, paints], [0, 0, 0]);
      expect(tester.state(page), same(surface));
      expect(drawer, findsNothing);
      await expectLater(
        surface.request('setNavigation', {'mode': 'other'}),
        throwsArgumentError,
      );
      await surface.request('setNavigation', {'mode': 'default'});
      await tester.pump();
      expect(drawer, findsOneWidget);
      await surface.request('setNavigation', {'mode': 'custom'});
      await tester.pump();
      expect(drawer, findsNothing);
      (chat.spaces.version('test') as ValueNotifier<int>).value++;
      await tester.pump();
      expect(tester.state(page), isNot(same(surface)));
      expect(drawer, findsOneWidget);
      expect(players.sources, isEmpty);
      expect(players.released, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'portrait keeps one working track from queue through tool handoffs and fades back',
    (tester) async {
      final players = _Players();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('relink/portrait'),
        players.handle,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final chat = _PortraitChat(
        roles: jsonEncode([
          const ChatRole(
            '测试',
            '',
            motion: 'dynamic',
            clips: {'idle': 'idle.mp4', 'working': 'working.mp4'},
          ).toJson(),
        ]),
      );
      chat.setRoleReplyMode('测试', ReplyMode.companion);
      addTearDown(chat.dispose);
      _mockFrames(tester);
      final initialFrame = players.delay = Completer<void>();
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      Future<void> advance([int ms = 320]) async {
        await tester.pump();
        await tester.pump();
        await tester.pump(Duration(milliseconds: ms));
        await tester.pump();
      }

      await advance(50);
      final poster = find.descendant(
        of: find.byKey(const ValueKey('shared-avatar')),
        matching: find.byType(Image),
      );
      expect(poster, findsOneWidget);
      final bounds = tester.getRect(poster);
      initialFrame.complete();
      await advance(50);
      expect(poster, findsNothing);
      expect(tester.getRect(find.byType(Texture)), bounds);
      Finder clip(String name) =>
          find.byKey(ValueKey(('portrait-fade', '$name.mp4')));
      final idle = clip('idle');
      final working = clip('working');
      double opacity(String clip) => tester
          .widget<FadeTransition>(
            find.byKey(ValueKey(('portrait-fade', '$clip.mp4'))),
          )
          .opacity
          .value;
      expect(players.sources, ['idle.mp4']);
      expect(idle, findsOneWidget);
      final first = players.delay = Completer<void>();
      chat.queue(true);
      await tester.pump();
      final sent = tester.binding.clock.now();
      final status = tester.widget(find.text('正在思考'));
      expect(find.text('正在思考').hitTestable(), findsOneWidget);
      ProcessGlyphPainter iconFor(String label) {
        final row = find
            .ancestor(of: find.text(label), matching: find.byType(Row))
            .first;
        final icon = find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is ProcessGlyphPainter,
          ),
        );
        return tester.widget<CustomPaint>(icon).painter as ProcessGlyphPainter;
      }

      final bulb = iconFor('正在思考');
      expect(bulb.glyph, ProcessGlyph.thought);
      await advance(100);
      expect(find.text('努力工作中'), findsNothing);
      expect(players.sources.last, 'working.mp4');
      expect(players.active, {0, 1});
      expect(working, findsNothing);
      expect(opacity('idle'), 1);
      first.complete();
      await tester.pump();
      await advance(120);
      expect(working, findsOneWidget);
      expect(idle, findsOneWidget);
      expect(opacity('working'), inExclusiveRange(0, 1));
      await advance(200);
      expect(idle, findsNothing);
      expect(players.released, [0]);
      expect(players.active, {1});
      final active = tester.element(working);
      chat.begin();
      await advance();
      expect(find.byType(ReplyWaiting), findsOneWidget);
      expect(tester.element(working), same(active));
      final step = chat.step;

      step('assistant-step', text: '一');
      await tester.pump();
      expect(tester.widget(find.text('正在思考')), same(status));
      final video = tester.element(working);
      final surface = tester.renderObject(find.byType(Texture));
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts;
      final log = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (identical(element, video)) builds++;
      };
      debugOnProfilePaint = (render) {
        if (identical(render, surface)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(surface.toStringShort()))
          layouts++;
      };
      try {
        for (var i = 0; i < 6; i++) {
          step('assistant-step', text: '一$i');
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.widget(find.text('正在思考')), same(status));
          expect(iconFor('正在思考'), same(bulb));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect([builds, layouts, paints], [0, 0, 0]);
      step('tool-call', tool: 'web_search');
      await advance(60);
      step('tool-call', tool: 'memory_write');
      await advance(
        999 - tester.binding.clock.now().difference(sent).inMilliseconds,
      );
      expect(tester.widget(find.text('正在思考')), same(status));
      expect(find.text('正在查找资料'), findsNothing);
      expect(find.text('正在更新记忆'), findsNothing);
      expect(iconFor('正在思考'), same(bulb));
      await advance(1);
      expect(find.text('正在更新记忆'), findsOneWidget);
      expect(iconFor('正在更新记忆').glyph, ProcessGlyph.memory);
      expect(find.text('正在思考'), findsNothing);
      expect(tester.element(working), same(active));
      step('tool-call', tool: 'web_search');
      await advance(1000);
      expect(find.text('正在查找资料'), findsOneWidget);
      expect(iconFor('正在查找资料').glyph, ProcessGlyph.webSearch);
      step('tool-call', tool: 'functions.read_file');
      await advance(1000);
      expect(iconFor('读取文件').glyph, ProcessGlyph.file);
      step('tool-call', tool: 'submit_compaction');
      await advance(1000);
      expect(iconFor('正在整理记忆').glyph, ProcessGlyph.book);
      step('tool-call', tool: 'relink_rich_card', open: true);
      await advance(90);
      expect(find.text('正在准备卡片'), findsNothing);
      step('tool-call', tool: 'relink_rich_card', pending: '正在包红包');
      await advance(910);
      expect(find.text('正在包红包'), findsOneWidget);
      expect(tester.element(working), same(active));
      step('assistant-step', text: '答复', answer: true, open: true);
      await tester.pump();
      expect(find.text('正在包红包'), findsOneWidget);
      await advance(1000);
      expect(find.text('正在包红包'), findsNothing);
      expect(find.text('正在组织回复'), findsNothing);
      final replying = tester.widget(find.text('正在回复'));
      final typing = find.byKey(const ValueKey('portrait-typing'));
      final bubble = tester.widget<CustomPaint>(typing).painter;
      expect(tester.getSize(typing), const Size(15, 14));
      expect(
        find.ancestor(of: typing, matching: find.byType(ShaderMask)),
        findsNothing,
      );
      final process = chat.history.liveProcess.value!;
      var activityChanges = 0;
      process.companionActivity.addListener(() => activityChanges++);
      for (var i = 0; i < 6; i++) {
        step('assistant-step', text: '答复$i', answer: true, open: true);
        await advance(100);
        expect(tester.widget(find.text('正在回复')), same(replying));
        expect(tester.widget<CustomPaint>(typing).painter, same(bubble));
      }
      expect(activityChanges, 0);
      expect(find.text('正在思考'), findsNothing);
      expect(tester.element(working), same(active));
      final paragraph = Object();
      chat.history.replyOutput.track(paragraph, true);
      step('');
      await tester.pump();
      expect(tester.widget(find.text('正在回复')), same(replying));
      chat.history.replyOutput.track(paragraph, false);
      await advance(16);
      expect(find.text('正在回复'), findsNothing);
      expect(find.text('正在思考'), findsNothing);
      step('assistant-step', text: '直接回复', answer: true);
      await tester.pump();
      expect(find.text('正在回复'), findsOneWidget);
      step('');
      await tester.pump();
      expect(find.text('正在回复'), findsNothing);
      step('assistant-step', text: '短暂思考', open: true);
      await advance(150);
      step('assistant-step', text: '已回复', answer: true, open: true);
      await advance(849);
      expect(find.text('正在思考'), findsOneWidget);
      await advance(1);
      expect(find.text('正在思考'), findsNothing);
      expect(find.text('正在回复'), findsOneWidget);
      step('tool-call', tool: 'web_search');
      await advance(1000);
      expect(find.text('正在查找资料'), findsOneWidget);
      step('tool-call', tool: 'memory_write');
      await advance(20);
      step('');
      await tester.pump();
      expect(find.text('正在查找资料'), findsNothing);
      expect(players.sources, hasLength(2));
      expect(players.active, {1});
      chat.finish();
      await advance(80);
      expect(find.text('努力工作中'), findsNothing);
      final returning = opacity('idle');
      expect(returning, inExclusiveRange(0, 1));
      chat.queue(true);
      await advance(40);
      expect(opacity('idle'), lessThan(returning));
      await advance();
      expect(tester.element(working), same(active));
      chat.queue(false);
      await advance(320);
      expect(find.text('努力工作中'), findsNothing);
      expect(idle, findsOneWidget);
      expect(working, findsNothing);
      expect(players.sources, hasLength(4));
      expect(players.active, {3});
      expect(find.text('正在更新记忆'), findsNothing);
      expect(players.released, [0, 2, 1]);

      // A late first frame after stop must not displace the existing idle track.
      final late = players.delay = Completer<void>();
      chat.queue(true);
      await advance(60);
      chat.queue(false);
      await advance(60);
      expect(players.active, {3});
      late.complete();
      await advance();
      expect(working, findsNothing);
      expect(idle, findsOneWidget);

      final slow = players.delay = Completer<void>();
      chat.queue(true);
      await advance(1501);
      expect(players.active, {3});
      slow.complete();
      await advance();
      expect(working, findsNothing);
      chat.queue(false);
      await advance();

      final beforeTheme = players.sources.length;
      chat.setAppearance(Appearance.dark);
      await advance();
      await advance();
      await advance();
      expect(players.sources, hasLength(beforeTheme));
      expect(idle, findsOneWidget);
      expect(players.active, {3});
      await tester.longPress(find.bySemanticsLabel('打开角色页'));
      await advance();
      expect(find.text('唤醒'), findsNothing);
      await tester.tap(find.text('运行中'));
      await advance();
      await advance();
      await advance();
      expect(players.sources.last, 'working.mp4');
      chat.queue(true);
      await advance();
      await advance();
      expect(
        find.byKey(const ValueKey(('portrait-fade', 'working.mp4'))),
        findsOneWidget,
      );
      chat.queue(false);
      await advance();
      await advance();
      expect(
        find.byKey(const ValueKey(('portrait-fade', 'idle.mp4'))),
        findsOneWidget,
      );
      expect(players.sources, hasLength(beforeTheme + 2));
      await tester.pumpWidget(const SizedBox());
      await advance();
      expect(idle, findsNothing);
      expect(players.active, isEmpty);
      expect(players.peak, 2);
      expect(players.released, unorderedEquals(players.sources.asMap().keys));
    },
  );

  test('portrait trigger bindings are role scoped and resolve by activity', () {
    const source = ChatRole(
      '测试',
      '',
      clips: {'读书': 'book.mp4', '沉思': 'think.mp4', '画图': 'draw.mp4'},
      portraitBindings: {
        'memory': '读书',
        'thinking': '沉思',
        'tool:draw': '画图',
        'tools': '沉思',
      },
    );
    final role = ChatRole.restore(jsonEncode([source.toJson()])).single;
    expect(role.hasSameDetails(source), isTrue);
    expect(role.copyWith(portraitBindings: {}).hasSameDetails(role), isFalse);
    String choose(
      String? name, {
      bool organizing = false,
      bool thinking = false,
    }) {
      final id = name == null ? null : portraitToolId(name);
      return runningPortraitClip(
        role,
        memory: organizing || isMemoryActivity(id),
        thinking: thinking,
        replying: true,
        tool: id,
      );
    }

    for (final tool in [
      'memory_read',
      'functions.memory_write',
      'submit_compaction',
    ]) {
      expect(choose(tool), '读书');
    }
    expect(choose('draw', organizing: true), '读书');
    expect(choose(null, thinking: true), '沉思');
    expect(choose('functions.draw'), '画图');
    expect(choose('unknown'), '沉思');
    expect(choose(null), 'working');
  });

  testWidgets(
    'unconfigured slots show the avatar and a plugin resumes after a reply',
    (tester) async {
      final players = _Players();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('relink/portrait'),
        players.handle,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.binding.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      final chat = _PortraitChat(
        roles: jsonEncode([
          const ChatRole(
            '测试',
            '',
            motion: 'dynamic',
            clips: {'摇晃': 'song.mp4', '翻书': 'book.mp4'},
            portraitBindings: {'plugin:player:playing': '摇晃', 'memory': '翻书'},
          ).toJson(),
        ]),
      );
      addTearDown(chat.dispose);
      final music = chat.portraitSignals.register(
        'player',
        'playing',
        '播放器 · 播放中',
      );
      Future<void> advance() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 350));
      }

      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await advance();
      expect(players.sources, isEmpty);
      chat.queue(false);
      await advance();
      expect(players.sources, isEmpty);
      music.setActive('other', true);
      await advance();
      expect(players.sources, isEmpty);
      music.setActive('test', true);
      await advance();
      expect(players.sources.last, 'song.mp4');
      for (var n = 0; n < 20; n++) {
        music.setActive('test', true);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(players.sources, ['song.mp4']);
      chat.queue(true);
      await advance();
      expect(players.active, isEmpty);
      expect(players.sources, ['song.mp4']);
      chat.history.organizing.value = true;
      await advance();
      expect(players.sources.last, 'book.mp4');
      chat.queue(false);
      await advance();
      expect(players.sources, ['song.mp4', 'book.mp4']);
      chat.history.organizing.value = false;
      await advance();
      expect(players.sources.last, 'song.mp4');
      music.dispose();
      await advance();
      expect(players.sources, ['song.mp4', 'book.mp4', 'song.mp4']);
      expect(players.active, isEmpty);
      expect(players.peak, 2);
      await tester.pumpWidget(const SizedBox());
      expect(players.active, isEmpty);
    },
  );

  test('memory pages round trip without moving entries between sections', () {
    final rows = [
      {'section': '关于你', 'text': '喜欢雨天'},
      {'section': '关于我', 'page': 2, 'text': '会弹琴'},
      {'section': '关于我', 'page': 2, 'text': '会唱歌'},
    ];
    expect(memoryMarkdown([]), '## 关于我\n\n## 关于你');
    expect(memoryPages(memoryMarkdown([])), isEmpty);
    expect(memoryMarkdown([rows.first]), '## 关于我\n\n## 关于你\n\n喜欢雨天');
    expect(memoryPages(memoryMarkdown(rows)), [
      {'section': '关于我', 'page': 2, 'text': '会弹琴\n会唱歌'},
      {'section': '关于你', 'page': 0, 'text': '喜欢雨天'},
    ]);
    expect(memoryPages(''), isEmpty);
  });
  testWidgets(
    'companion stage preserves the editor, opens the role sticker tab and moves the foreground',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(378, 812);
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 22);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 22);
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (call) async => null,
      );
      final events = <int>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        companionPlatform,
        (call) async {
          if (call.method == 'companionHaptic')
            events.add(call.arguments as int);
          return null;
        },
      );
      final chat = ChatState(
        _Store(),
        saved: const {
          'open': 'one',
          'customRoles': '[{"name":"小雨","description":"记得你喜欢下雨天，出门前总会提醒你带伞。"}]',
        },
        chats: const [
          Conversation('one', '小雨', [
            Message('a', '午休随便点了碗拌面，你今天在忙什么呢？', user: true),
            Message(
              'b',
              '把你之前随口提过的那首雨天歌单整理好了，顺便顺手理了下这周的小事。热汤面记得趁热吃，别一边刷手机一边放到坨掉。',
              user: false,
            ),
            Message('c', '你好你好你好，今天外面又下雨了。', user: true),
            Message('d', '叫魂似的，叫一声我就听见了。今天记得带伞了吗？', user: false),
            Message('e', '带了带了，这次真乖乖塞包里了。', user: true),
            Message('f', '算你长记性。傍晚降温，下班前提前把外套拉链拉好。', user: false),
          ]),
        ],
      );
      chat.setRoleReplyMode('小雨', ReplyMode.companion);
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('侧边栏'));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(350, 340));
      await tester.pumpAndSettle();
      await tester.tap(find.text('小雨'));
      await tester.pumpAndSettle();

      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      final avatar = find.byKey(const ValueKey('shared-avatar'));
      final head = tester.element(avatar);
      expect(find.bySemanticsLabel('语音通话'), findsNothing);
      final face = find.bySemanticsLabel('打开角色页');
      for (final size in const [
        Size(320, 700),
        Size(412, 920),
        Size(378, 812),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final rect = tester.getRect(face);
        final input = tester.getRect(
          find.byKey(const ValueKey('composer-input')),
        );
        expect(
          tester.getBottomLeft(find.byType(TimelineViewport)).dy,
          input.top,
        );
        expect(input.height, 52);
        expect(size.height - input.bottom, 28);
        final back = tester.getRect(find.bySemanticsLabel('返回'));
        final menu = tester.getRect(find.bySemanticsLabel('聊天记录'));
        expect(rect.center.dx, size.width / 2);
        expect(rect.top, 58);
        expect(rect.top, back.top);
        expect(menu.size, back.size);
        expect(menu.center.dy, back.center.dy);
        expect(size.width - menu.right, back.left);
        expect(menu.left, greaterThan(rect.right));
        final c = CompanionColors(tester.element(face));
        expect(c.ring().boxShadow, isEmpty);
        expect(c.pill, hasLength(1));
        expect(c.pill.single.blurRadius, 6);
      }
      await tester.tap(face);
      Future<void> settle() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 470));
        await tester.pump(const Duration(milliseconds: 370));
      }

      await settle();

      expect(tester.element(avatar), same(head));
      await tester.tap(find.text('人设'));
      await settle();
      expect(find.text('人设'), findsOneWidget);
      expect(tester.getCenter(find.text('人设')).dx, closeTo(189, .5));
      await tester.tap(find.bySemanticsLabel('更多操作'));
      await settle();

      expect(find.text('清空文件'), findsOneWidget);
      await tester.tapAt(const Offset(30, 400));
      await settle();
      final reader = ModalRoute.of(tester.element(find.text('人设')));
      await tester.tap(find.bySemanticsLabel('编辑文件'));
      await settle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(ModalRoute.of(tester.element(find.text('保存'))), same(reader));
      await tester.enterText(find.byType(EditableText).last, '新的人设');
      expect(chat.role('小雨').description, isNot('新的人设'));
      expect(tester.getCenter(find.text('人设')).dx, closeTo(189, .5));
      expect(tester.getCenter(find.text('取消')).dx, lessThan(189));
      expect(tester.getCenter(find.text('保存')).dx, greaterThan(189));
      final beforeBuild = debugOnRebuildDirtyWidget;
      var timelineBuilds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is TimelineViewport) timelineBuilds++;
      };
      try {
        await tester.tap(find.text('保存'));
        await settle();
      } finally {
        debugOnRebuildDirtyWidget = beforeBuild;
      }
      expect(timelineBuilds, 0);
      expect(ModalRoute.of(tester.element(find.text('人设'))), same(reader));
      expect(find.bySemanticsLabel('编辑文件'), findsOneWidget);
      expect(chat.role('小雨').description, '新的人设');
      await tester.binding.handlePopRoute();
      await settle();
      await tester.tap(find.text('人设'));
      await settle();
      await tester.tap(find.bySemanticsLabel('编辑文件'));
      await settle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .controller
            .text,
        '新的人设',
      );
      await tester.binding.handlePopRoute();
      await settle();
      await tester.binding.handlePopRoute();
      await settle();
      await tester.tap(find.bySemanticsLabel('表情包'));
      await settle();
      expect(find.text('表情包库暂不可用'), findsOneWidget);
      expect(find.text('人设'), findsNothing);
      expect(find.text('暂无动态'), findsNothing);
      await tester.tap(find.bySemanticsLabel('关闭角色页'));
      await settle();
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editor),
      );
      await tester.showKeyboard(find.byType(EditableText));
      await tester.pumpAndSettle();
      editor.widget.focusNode.unfocus();
      await tester.pumpAndSettle();
      events.clear();
      await tester.dragFrom(const Offset(15, 400), const Offset(240, 0));
      await tester.pumpAndSettle();
      expect(events, [23, 13]);
      expect(tester.getTopLeft(avatar).dx, 288);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(avatar).dx, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
