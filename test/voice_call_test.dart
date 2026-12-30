import 'dart:io';
import 'package:relink/dsh_remote.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/voice_account.dart';
import 'package:relink/voice_call.dart';
import 'package:relink/voice_output.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:relink/chat.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/main.dart';

class _Store extends PreviewStore {
  @override
  bool get canPickChatAttachments => true;
  @override
  Future<void> save(Map<String, Object?> changed) async {
    if (changed.containsKey('chats')) chatWrites++;
  }

  int chatWrites = 0;
}

class _CallRemote implements DshRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CallOutput extends VoiceOutput {
  _CallOutput() : super(null, (_) async {});
  final voices = <String>[];
  int plays = 0;

  @override
  Future<File> readAloud(
    DshRemote remote,
    VoiceOutputProfile? profile,
    String message,
    String text,
  ) async {
    voices.add(profile!.voice);
    return File('sample.wav');
  }

  @override
  Future<void> play(File file, {Object? owner, double rate = 1}) async {
    plays++;
  }
}

class _CallChat extends ChatState {
  _CallChat() : super(_Store());
  @override
  final dshConnection = _CallRemote();
  @override
  final _CallOutput voiceOutput = _CallOutput();
  @override
  String get activeRole => '小测';
  @override
  ChatRole role(String name) =>
      ChatRole(name, '', voiceOutput: 'deepseek-tts', accountVoice: choice);
  RoleVoiceSelection? choice;
  @override
  Conversation? get current => record;
  Conversation? record;
  @override
  bool send(String text, {bool Function()? hasDraft}) {
    record = Conversation('call', activeRole, [
      Message('input', text, user: true),
      const Message('reply', '你好', user: false),
    ]);
    return true;
  }
}

void main() {
  testWidgets('call reads only the current role voice once per reply', (
    tester,
  ) async {
    final chat = _CallChat();
    addTearDown(chat.dispose);
    final key = GlobalKey<VoiceCallHostState>();
    await tester.pumpWidget(
      MaterialApp(
        home: VoiceCallHost(
          key: key,
          chat: chat,
          child: Builder(
            builder: (context) {
              final scope = VoiceCallScope.of(context);
              return scope == null
                  ? const SizedBox()
                  : scope.full
                  ? scope.page(context)
                  : Center(child: scope.controls);
            },
          ),
        ),
      ),
    );
    key.currentState!.open();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('全屏通话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2200));
    Future<void> send() async {
      await tester.tap(find.bySemanticsLabel('打字'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.enterText(find.byType(TextField), '你好');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
    }

    await send();
    expect(chat.voiceOutput.voices, isEmpty);
    expect(find.text('请先选择音色'), findsOneWidget);
    for (final voice in ['tide', 'stella']) {
      chat.choice = RoleVoiceSelection('deepseek-tts', voice, voice);
      if (voice == 'tide') {
        await send();
      } else {
        await tester.tap(find.bySemanticsLabel('返回聊天'));
        await tester.pump();
        expect(
          key.currentState!.sendFromChat('你好', () => chat.send('你好')),
          isTrue,
        );
      }
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
    }
    expect(chat.voiceOutput.voices, ['tide', 'stella']);
    expect(chat.voiceOutput.plays, 2);
    await tester.tap(find.bySemanticsLabel('挂断'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'contact shortcuts open the latest chat, profile menu and call room',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(378, 812);
      addTearDown(tester.view.reset);
      final chat = ChatState(
        _Store(),
        chats: [
          Conversation(
            'first',
            '小测',
            const [],
            updatedAt: DateTime(2025),
            pinned: true,
          ),
          Conversation('other', '阿锦', const [], updatedAt: DateTime(2024)),
          Conversation('latest', '小测', const [], updatedAt: DateTime(2026)),
        ],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('联系人').first);
      await tester.pumpAndSettle();
      final latest = find.text('小测');
      expect(latest, findsOneWidget);
      await tester.tap(latest);
      await tester.pumpAndSettle();
      expect(chat.openId, 'latest');
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('阿锦的更多操作'), findsNothing);
      expect(find.bySemanticsLabel('与阿锦语音通话'), findsNothing);
      await tester.longPress(find.text('阿锦'));
      await tester.pumpAndSettle();
      expect(find.text('发消息'), findsOneWidget);
      expect(find.text('角色资料'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('阿锦'), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('角色资料'), findsOneWidget);
      expect(find.text('语音通话'), findsOneWidget);
      await tester.tap(find.text('语音通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump(const Duration(milliseconds: 600));
      expect(chat.activeRole, '阿锦');
      expect(find.bySemanticsLabel('全屏通话'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('挂断'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('call-wave')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'companion plus tray opens the same call and can hang up while ringing',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 730);
      addTearDown(tester.view.reset);
      final chat = ChatState(_Store());
      chat.setRoleReplyMode(chat.activeRole, ReplyMode.companion);
      final draft = TextEditingController();
      final focus = FocusNode();
      addTearDown(chat.dispose);
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ChatPage(chat: chat, draft: draft, focus: focus),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('composer-plus-icon-call')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('正在接通…'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('挂断'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('composer-plus-grid')), findsNothing);
      expect(find.byKey(const ValueKey('call-wave')), findsNothing);
      expect(chat.current, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('compact chat restores hidden portrait with reduced motion', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final chat = ChatState(_Store(), saved: const {'portraitSize': '0'});
    final draft = TextEditingController();
    final focus = FocusNode();
    addTearDown(chat.dispose);
    addTearDown(draft.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: ChatPage(chat: chat, draft: draft, focus: focus),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final disc = find.byKey(const ValueKey('living-portrait-disc'));
    expect(tester.getSize(disc).width, 0);
    await tester.tap(find.bySemanticsLabel('添加附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-plus-icon-call')));
    await tester.pump();
    await tester.pump();
    expect(tester.getSize(disc).width, 128);
    expect(
      tester.getRect(disc).right,
      lessThan(tester.getRect(find.bySemanticsLabel('静音')).left),
    );
    await tester.tap(find.bySemanticsLabel('挂断'));
    await tester.pump();
    await tester.pump();
    expect(tester.getSize(disc).width, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'voice call paints only the wave, keeps drafts and stops on hangup',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      final store = _Store();
      final chat = ChatState(
        store,
        chats: const [Conversation('current', '小测', [])],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();
      final input = find.byType(EditableText);
      final disc = find.byKey(const ValueKey('living-portrait-disc'));
      final avatar = tester.element(disc);
      final initial = tester.getSize(disc).width;
      await tester.enterText(input, '聊天草稿');
      expect(find.bySemanticsLabel('语音通话'), findsNothing);
      await tester.tap(find.bySemanticsLabel('添加附件'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('composer-plus-icon-photo')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('composer-plus-icon-call')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      final expanding = tester.getSize(disc).width;
      await tester.pump(const Duration(milliseconds: 450));
      final inline = tester.getSize(disc).width;
      expect(expanding, greaterThan(initial));
      expect(inline, greaterThan(expanding));
      expect(tester.element(disc), same(avatar));
      expect(find.text('聊天草稿'), findsOneWidget);
      expect(find.text('字幕开'), findsNothing);
      await tester.tap(find.bySemanticsLabel('全屏通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 610));
      expect(tester.element(disc), same(avatar));
      expect(tester.getSize(disc).width, greaterThan(inline));
      expect(find.text('呼叫中…'), findsOneWidget);
      final wave = tester.renderObject(find.byKey(const ValueKey('call-wave')));
      final label = tester.renderObject(find.text('呼叫中…'));
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint,
          oldLog = debugPrint,
          oldLayout = debugPrintLayouts;
      int builds = 0, layouts = 0, paints = 0, labels = 0;
      debugOnRebuildDirtyWidget = (_, _) => builds++;
      debugOnProfilePaint = (r) {
        if (r == wave) paints++;
        if (r == label) labels++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true) layouts++;
      };
      try {
        for (var i = 0; i < 10; i++)
          await tester.pump(const Duration(milliseconds: 32));
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrint = oldLog;
        debugPrintLayouts = oldLayout;
      }
      expect([builds, layouts, paints, labels], [0, 0, 10, 0]);
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('字幕开'));
      await tester.pump();
      expect(find.text('字幕关'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('切换立绘或柔焦'));
      await tester.pump();
      await tester.tap(find.text('打字'));
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 390);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getBottomLeft(find.text('挂断')).dy, lessThan(422));
      await tester.enterText(input.last, '电话草稿');
      tester.view.resetViewInsets();
      await tester.tap(find.bySemanticsLabel('返回聊天'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('聊天草稿'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('全屏通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('电话草稿'), findsOneWidget);
      await tester.tap(find.text('字幕关'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('发送').last);
      await tester.pump();
      expect(find.text('思考中…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('call-fullscreen')),
          matching: find.text(chat.current!.messages.last.text),
        ),
        findsOneWidget,
      );
      final before = chat.current;
      final writes = store.chatWrites;
      await tester.tap(find.bySemanticsLabel('挂断'));
      await tester.pumpAndSettle();
      expect(find.text('聊天草稿'), findsOneWidget);
      expect(find.bySemanticsLabel('全屏通话'), findsNothing);
      expect(tester.element(disc), same(avatar));
      expect(tester.getSize(disc).width, initial);
      expect(find.textContaining('语音通话 00:'), findsNothing);
      expect(chat.current, same(before));
      expect(store.chatWrites, writes);
      expect(
        encodeConversations(chat.conversations),
        isNot(contains('callDurations')),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
