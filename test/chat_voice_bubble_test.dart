import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:relink/chat_beauty.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/chat_state.dart'
    show ChatState, Message, PreviewStore, ReplyMode;
import 'package:relink/chat_voice_bubble.dart';
import 'package:relink/composer.dart';
import 'package:relink/dsh_timeline.dart';
import 'package:relink/dsh_chat.dart' show DshChat, DshJson;
import 'package:relink/controls.dart' show conversationPageRoute, RpIcon;
import 'package:relink/message_frame.dart' show MessageReplyActions;
import 'package:relink/message_menu.dart' show ReplyMenu;
import 'package:relink/dsh_remote.dart';
import 'package:relink/voice_output.dart';
import 'package:relink/voice_account.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/voice_output_widgets.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('only a matching role voice authorizes speech', () {
    final output = _ConversationVoiceOutput(File('clip.mp3'));
    addTearDown(output.dispose);
    final settings = output.settings.value;
    final choice = output.choice;
    expect(settings.synthesis('', null), isNull);
    expect(settings.synthesis(choice.provider, null), isNull);
    expect(settings.synthesis('', choice), isNull);
    expect(settings.synthesis('deepseek-tts', choice), isNull);
    expect(settings.synthesis('deepseek-tts', null), isNull);
    expect(settings.synthesis(choice.provider, choice)?.voice, 'personal');
  });

  testWidgets('voice transcript menu keeps a hidden keyboard closed', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const keyboard = MethodChannel('app.rp.preview/keyboard');
    messenger.setMockMethodCallHandler(keyboard, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(keyboard, null));
    final output = _VoiceOutput();
    final chat = ChatState(const PreviewStore());
    final draft = TextEditingController(text: '保留草稿');
    final focus = FocusNode();
    addTearDown(output.dispose);
    addTearDown(chat.dispose);
    addTearDown(draft.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: Center(
                  child: ChatVoiceBubble(
                    message: const VoiceMessage('短语音', clip: 'clip'),
                    output: output,
                    fallback: const Text('未加载'),
                    user: false,
                  ),
                ),
              ),
              Composer(
                draft: draft,
                focus: focus,
                chat: chat,
                generatingHere: false,
                busy: false,
                availableTextHeight: 300,
                onAttach: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.showKeyboard(find.byType(TextField));
    draft.selection = const TextSelection.collapsed(offset: 2);
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    final input = tester.testTextInput;
    input.hide();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    input.log.clear();
    expect(focus.hasFocus, isTrue);
    final value = draft.value;
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    final panel = find.byKey(const ValueKey('composer-input'));
    final bounds = tester.getRect(panel);
    for (final show in [true, false]) {
      await tester.longPress(find.byKey(const ValueKey('chat-voice-bar')));
      await tester.pumpAndSettle();
      expect(input.log.where((c) => c.method == 'TextInput.show'), isEmpty);
      await tester.tap(find.text(show ? '转文字' : '取消转文字'));
      await tester.pumpAndSettle();
      expect(find.text('短语音'), show ? findsOneWidget : findsNothing);
      expect(input.log.where((c) => c.method == 'TextInput.show'), isEmpty);
      expect(input.isVisible, isFalse);
      expect(draft.value, value);
      expect(tester.getRect(panel), bounds);
      expect(tester.state(find.byType(EditableText)), same(editor));
    }
    expect(output.loads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('companion synthesis occupies no space until audio is ready', (
    tester,
  ) async {
    final first = Completer<VoiceClip?>();
    final second = Completer<VoiceClip?>();
    final output = _VoiceOutput({
      'first': first.future,
      'second': second.future,
    });
    addTearDown(output.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (final id in ['first', 'second'])
                ChatVoiceBubble(
                  key: ValueKey(id),
                  message: VoiceMessage('语音台词 $id', clip: id),
                  output: output,
                  fallback: Text('语音台词 $id'),
                  user: false,
                  frame: (body, _) =>
                      Padding(padding: const EdgeInsets.all(20), child: body),
                ),
              const Text('接着发的文字'),
            ],
          ),
        ),
      ),
    );
    final text = find.text('接着发的文字');
    final bar = find.byKey(const ValueKey('chat-voice-bar'));
    final initialPosition = tester.getTopLeft(text);
    expect(tester.getSize(find.byKey(const ValueKey('first'))).height, 0);
    expect(tester.getSize(find.byKey(const ValueKey('second'))).height, 0);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(tester.getTopLeft(text), initialPosition);
    expect(bar, findsNothing);
    expect(find.textContaining('生成语音'), findsNothing);
    expect(find.textContaining('语音台词'), findsNothing);
    expect(output.loads, 2);

    second.complete(
      VoiceClip(File('ready.mp3'), const Duration(seconds: 9), unread: true),
    );
    await tester.idle();
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(find.text('0:09'), findsOneWidget);
    expect(tester.getRect(bar).bottom, lessThan(tester.getRect(text).top));
    final ready = tester.element(bar);
    first.complete(null);
    await tester.idle();
    await tester.pumpAndSettle();
    expect(find.text('语音台词 first'), findsOneWidget);
    expect(find.text('语音台词 second'), findsNothing);
    expect(tester.element(bar), same(ready));
    expect(output.loads, 2);
    expect(output.plays, 0);
  });

  testWidgets(
    'the v1 voice bar anchors the social icon grid and keeps the transcript separate',
    (tester) async {
      final output = _VoiceOutput();
      addTearDown(output.dispose);
      const transcript = '刚热好温牛奶放在桌上了。';
      ({String text, int seconds})? quote;
      var retries = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ChatVoiceBubble(
                message: const VoiceMessage(transcript, clip: 'clip'),
                output: output,
                fallback: const Text(transcript),
                user: false,
                onQuote: (text, seconds) =>
                    quote = (text: text, seconds: seconds),
                onRetryTurn: () => retries++,
                onRetry: (_) async => true,
                onDelete: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('chat-voice-bar'));
      final menu = find.byKey(const ValueKey('chat-message-menu'));
      expect(tester.getSize(bar), const Size(173, 38));
      expect(find.text('0:09'), findsOneWidget);
      expect(find.text(transcript), findsNothing);

      final hold = await tester.startGesture(tester.getCenter(bar));
      await tester.pump(const Duration(milliseconds: 299));
      expect(menu, findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await hold.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(menu).width, 300);
      expect(tester.getRect(menu).bottom, lessThan(tester.getRect(bar).top));
      expect(
        tester.getCenter(find.text('转文字')).dy,
        tester.getCenter(find.text('复制文字')).dy,
      );
      expect(
        tester.getCenter(find.text('重新生成')).dy,
        greaterThan(tester.getCenter(find.text('复制文字')).dy),
      );
      expect(find.text('听筒播放'), findsOneWidget);
      expect(find.text('重新配音'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      await tester.tap(find.text('转文字'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text(transcript)).dy,
        greaterThan(tester.getBottomLeft(bar).dy),
      );
      expect(output.loads, 1);

      await tester.longPress(bar);
      await tester.pumpAndSettle();
      expect(find.text('取消转文字'), findsOneWidget);
      await tester.tap(find.text('引用'));
      await tester.pumpAndSettle();
      expect(quote, (text: transcript, seconds: 9));
      await tester.longPress(find.text(transcript));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      expect(retries, 1);
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(output.plays, 1);
      expect(output.loads, 1);
    },
  );

  testWidgets('voice and text share both sides of the chat bubble style', (
    tester,
  ) async {
    final output = _VoiceOutput();
    addTearDown(output.dispose);
    for (final shape in BubbleShape.companionOptions) {
      final timeline = DshTimeline(
        chat: null,
        voiceOutput: output,
        layout: ReplyMode.companion,
        display: ChatDisplay.companionDefault.copyWith(
          bubbleShape: shape,
          avatarSize: 44,
          showAvatars: true,
        ),
        companionMessages: [
          for (final user in [false, true]) ...[
            Message('text-$user', '文字', user: user, companionGroup: 'styles'),
            Message(
              'voice-$user',
              '语音',
              user: user,
              companionGroup: 'styles',
              voice: VoiceMessage('语音', clip: 'clip-$user'),
            ),
          ],
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ChatBeautyScope(
                styles: {
                  BeautyPart.userBubble: BeautyStyle('我'),
                  BeautyPart.replyBubble: BeautyStyle(
                    'TA',
                    surface: (light: Colors.green, dark: Colors.teal),
                    opacity: .7,
                  ),
                },
                child: timeline,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final user in [false, true]) {
        final row = find.byKey(ValueKey('voice-$user'));
        final bar = find.descendant(
          of: row,
          matching: find.byKey(const ValueKey('chat-voice-bar')),
        );
        final voiceBox = tester.widget<AnimatedContainer>(bar).decoration;
        final text = find.descendant(
          of: find.byKey(ValueKey('text-$user')),
          matching: find.byKey(const ValueKey('message-bubble-content')),
        );
        final textBox = tester
            .widget<DecoratedBox>(
              find
                  .ancestor(of: text, matching: find.byType(DecoratedBox))
                  .first,
            )
            .decoration;
        expect(voiceBox, textBox);
        expect(tester.getSize(bar).height, 44);
        final avatar = tester.getRect(
          find.descendant(of: row, matching: find.byType(BeautyAvatar)),
        );
        final rect = tester.getRect(bar);
        expect(
          user ? avatar.left - rect.right : rect.left - avatar.right,
          shape == BubbleShape.tail ? 6 : 8,
        );
        final tail = find.ancestor(
          of: bar,
          matching: find.byWidgetPredicate(
            (w) => w is ClipPath && w.clipper is BubbleTailClipper,
          ),
        );
        expect(tail, shape == BubbleShape.tail ? findsOneWidget : findsNothing);
      }
      expect(output.loads, 2);
    }
  });

  testWidgets('voice bar follows theme without reloading the clip', (
    tester,
  ) async {
    final output = _VoiceOutput();
    addTearDown(output.dispose);
    final bar = find.byKey(const ValueKey('chat-voice-bar'));
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: ChatVoiceBubble(
              message: const VoiceMessage('测试语音', clip: 'clip'),
              output: output,
              fallback: const SizedBox(),
              user: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box =
          tester.widget<AnimatedContainer>(bar).decoration as BoxDecoration;
      expect(
        box.color,
        dark ? const Color(0xff1c1d22) : const Color(0xfff3f5f8),
      );
      final play = find.byKey(const ValueKey('voice-play'));
      expect(tester.getSize(play), const Size.square(14));
      expect(
        tester.getSize(find.byKey(const ValueKey('voice-control'))),
        const Size.square(24),
      );
      expect(output.loads, 1);
    }
  });

  testWidgets(
    'leaving a conversation stops its voice during the exit animation',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'relink-voice-exit-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final output = _ConversationVoiceOutput(
        File('${directory.path}/fixture.mp3'),
      );
      addTearDown(output.dispose);
      final calls = <MethodCall>[];
      final playing = Completer<void>();
      _mockPlayback(tester, (call) async {
        calls.add(call);
        if (call.method == 'play') await playing.future;
        if (call.method == 'stop') playing.complete();
        return null;
      });
      await _openConversation(
        tester,
        output,
        ChatVoiceBubble(
          message: const VoiceMessage('测试语音', clip: 'clip'),
          output: output,
          fallback: const Text('测试语音'),
          user: false,
          playbackRate: 1.25,
        ),
      );
      final voice = find.byKey(const ValueKey('chat-voice-bar'));
      await tester.tap(voice);
      await tester.pump();
      expect(calls.map((call) => call.method), ['play']);
      final request = calls.single.arguments['request'] as int;
      expect(calls.single.arguments, {
        'path': output.file.path,
        'rate': 1.25,
        'request': request,
      });
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
      final wave = tester.renderObject(
        find.byKey(const ValueKey('chat-voice-waveform')),
      );
      final label = tester.renderObject(find.text('0:09'));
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
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 32));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrint = oldLog;
        debugPrintLayouts = oldLayout;
      }
      expect([builds, layouts, paints, labels], [0, 0, 10, 0]);
      expect(calls, hasLength(1));

      await tester.tap(find.text('返回对话列表'));
      await tester.pump();
      expect(voice, findsOneWidget);
      expect(calls.map((call) => call.method), ['play', 'stop']);
      expect(calls.last.arguments, request);
      await tester.pumpAndSettle();
      expect(voice, findsNothing);
      expect(calls, hasLength(2));
    },
  );

  testWidgets(
    'rapid restart, clip switch and late completion keep only the latest bar active',
    (tester) async {
      final output = _ConversationVoiceOutput(File('first.mp3'));
      addTearDown(output.dispose);
      final plays = <int, Completer<void>>{};
      final stops = <int>[];
      final firstStop = Completer<void>();
      _mockPlayback(tester, (call) async {
        if (call.method == 'play') {
          final id = call.arguments['request'] as int;
          final playback = plays[id] = Completer<void>();
          await playback.future;
        } else if (call.method == 'stop') {
          stops.add(call.arguments as int);
          if (stops.length == 1) await firstStop.future;
        }
        return null;
      });
      final generation = ValueNotifier(0);
      addTearDown(generation.dispose);
      await _openConversation(
        tester,
        output,
        ValueListenableBuilder(
          valueListenable: generation,
          builder: (_, version, _) => Column(
            children: [
              for (final id in ['first', 'second'])
                ChatVoiceBubble(
                  key: ValueKey((id, version)),
                  message: VoiceMessage('语音', clip: id),
                  output: output,
                  fallback: const SizedBox(),
                  user: false,
                ),
            ],
          ),
        ),
      );
      final bars = find.byKey(const ValueKey('chat-voice-bar'));
      Future<void> tap(int i) async {
        await tester.tap(bars.at(i));
        await tester.pump();
      }

      void active(int i) {
        expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
        expect(
          find.descendant(
            of: bars.at(i),
            matching: find.byIcon(Icons.stop_rounded),
          ),
          findsOneWidget,
        );
      }

      await tap(0);
      active(0);
      await tap(0);
      expect(stops, [plays.keys.first]);
      expect(find.byKey(const ValueKey('voice-play')), findsNWidgets(2));
      await tap(0);
      expect(plays, hasLength(2));
      firstStop.complete();
      plays.values.first.complete();
      await tester.pump();
      active(0);
      generation.value++;
      await tester.pump();
      await tester.pump();
      active(0);
      await tap(1);
      active(1);
      await tap(0);
      active(0);
      expect(plays, hasLength(4));
      plays.values.elementAt(1).complete();
      plays.values.elementAt(2).complete();
      await tester.pump();
      active(0);
      plays.values.last.complete();
      await tester.pump();
      expect(find.byKey(const ValueKey('voice-play')), findsNWidgets(2));
      await tap(0);
      active(0);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(stops, [plays.keys.first, plays.keys.last]);
      plays.values.last.complete();
      await tester.pumpAndSettle();
      expect(bars, findsNothing);
    },
  );

  testWidgets(
    'hidden assistant toolbar moves actions and voice to long press',
    (tester) async {
      final output = _ConversationVoiceOutput(File('reading.mp3'));
      addTearDown(output.dispose);
      final chat = DshChat(_UnusedVoiceRemote(), 'menu');
      addTearDown(chat.dispose);
      chat.messageActions.value = true;
      DshJson row(String key, String kind, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'data': {'turn': 1, ...data},
        },
        'process': null,
      };
      chat.nodes.apply({
        'cursor': {'epoch': 'toolbar', 'version': 1},
        'snapshot': {
          'order': ['input', 'answer', 'tail'],
          'nodes': [
            row('input', 'user', {
              'seq': 1,
              'content': [
                {'type': 'text', 'text': '你好'},
              ],
            }),
            row('answer', 'assistant-step', {
              'status': 'completed',
              'blocks': [
                {'kind': 'text', 'text': '聊聊今天吧'},
              ],
            }),
            row('tail', 'turn-tail', {
              'seq': 5,
              'closing': {
                'turn': 1,
                'blocks': [
                  {'kind': 'text', 'text': '[[反应:😺]]聊聊今天吧'},
                ],
              },
            }),
          ],
        },
      });
      int retries = 0;
      final show = ValueNotifier(true);
      addTearDown(show.dispose);
      await _openConversation(
        tester,
        output,
        Expanded(
          child: ProviderScope(
            child: ValueListenableBuilder(
              valueListenable: show,
              builder: (_, visible, _) => DshTimeline(
                chat: chat,
                layout: ReplyMode.assistant,
                display: ChatDisplay(replyToolbar: visible, bubbles: false),
                onQuote: (_) {},
                onRetry: (_) => retries++,
                replyMenu: (_, _) => ReplyMenu((_, _, _) async {}),
                voiceOutput: output,
                role: ChatRole('小测','', voiceOutput: output.settings.value.profiles.single.id, accountVoice: output.choice),
              ),
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<MessageReplyActions>(find.byType(MessageReplyActions))
            .text,
        '聊聊今天吧',
      );
      show.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(MessageReplyActions), findsNothing);
      Future<void> open() async {
        await tester.longPress(find.text('聊聊今天吧'));
        await tester.pumpAndSettle();
      }

      await open();
      for (final label in [
        '复制文字',
        '选择文字',
        '引用',
        '朗读',
        '重新生成',
        '编辑',
        '删除',
        '创建分支',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await tester.tap(find.text('朗读'));
      await tester.pumpAndSettle();
      expect(output.reads, 1);
      await open();
      await tester.tap(find.text('停止朗读'));
      await tester.pumpAndSettle();
      output.reading.complete(output.file);
      await open();
      expect(find.text('朗读'), findsOneWidget);
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      expect(retries, 1);
      show.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(MessageReplyActions), findsOneWidget);
    },
  );

  testWidgets(
    'assistant toolbar aligns and can cancel or stop the current reading',
    (tester) async {
      final output = _ConversationVoiceOutput(File('reading.mp3'));
      addTearDown(output.dispose);
      final remote = _UnusedVoiceRemote();
      final calls = <MethodCall>[];
      final playing = Completer<void>();
      _mockPlayback(tester, (call) async {
        calls.add(call);
        if (call.method == 'play') await playing.future;
        if (call.method == 'stop') playing.complete();
        return null;
      });
      await _openConversation(
        tester,
        output,
        MessageReplyActions(
          copy: () {},
          retry: () {},
          reply: ReplyMenu((_, _, _) async {}),
          voice: VoiceReadAloudButton(output, remote, output.choice.provider, 'reply', '朗读测试', selection: output.choice),
        ),
      );
      final icons = find.descendant(
        of: find.byType(MessageReplyActions),
        matching: find.byType(RpIcon),
      );
      expect(icons, findsNWidgets(4));
      final a = tester.getCenter(icons.at(0)),
          b = tester.getCenter(icons.at(1)),
          c = tester.getCenter(icons.at(2));
      expect(tester.widgetList<RpIcon>(icons).map((w) => (w.name, w.size)), [
        ('reply_copy', 16.0),
        ('reply_retry', 16.5),
        ('reply_read_aloud', 17.0),
        ('reply_more', 16.0),
      ]);
      expect(b - a, const Offset(34, 0));
      expect(tester.getCenter(icons.at(3)) - c, b - a);
      expect(c - b, b - a);
      expect(c.dy, a.dy);
      Future<void> tap(String label) async {
        await tester.tap(find.bySemanticsLabel(label));
        await tester.pump();
      }

      await tap('朗读回复');
      expect(tester.getCenter(find.byType(CircularProgressIndicator)), c);
      await tap('取消朗读');
      output.reading.complete(output.file);
      await tester.pump();
      expect(calls, isEmpty);
      await tap('朗读回复');
      await tester.pump();
      expect(calls.single.method, 'play');
      expect(tester.getCenter(icons.at(2)), c);
      await tap('停止朗读');
      expect(calls.last.method, 'stop');
      expect(calls.last.arguments, calls.first.arguments['request']);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('朗读回复'), findsOneWidget);
    },
  );

  testWidgets('DSH WAV playback errors do not blame account sign-in', (tester) async {
    final output = _ConversationVoiceOutput(File('reading-test.wav'));
    addTearDown(output.dispose);
    final remote = _UnusedVoiceRemote();
    var plays = 0;
    _mockPlayback(tester, (call) async {
      if (call.method == 'play') {
        plays++;
        expect(call.arguments['path'], endsWith('.wav'));
        throw PlatformException(code: 'voice_playback');
      }
      return null;
    });
    await _openConversation(tester, output,
        VoiceReadAloudButton(output, remote, 'deepseek-tts', 'reply', '朗读测试',
          selection: const RoleVoiceSelection('deepseek-tts','tide','tide')));
    await tester.tap(find.bySemanticsLabel('朗读回复'));
    output.reading.complete(output.file);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(plays, 1);
    expect(output.played?.voice, 'tide');
    expect(find.text('音频播放失败，请重试'), findsOneWidget);
    expect(find.textContaining('账号'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('voice switches rooms and hides without replaying on resume', (
    tester,
  ) async {
    final output = _ConversationVoiceOutput(File('clip.mp3'));
    addTearDown(output.dispose);
    final plays = <int, Completer<void>>{};
    final stops = <int>[];
    _mockPlayback(tester, (call) async {
      if (call.method == 'play') {
        final id = call.arguments['request'] as int;
        final play = plays[id] = Completer<void>();
        await play.future;
      } else if (call.method == 'stop') {
        final id = call.arguments as int;
        stops.add(id);
        plays[id]!.complete();
      }
      return null;
    });
    final room = ValueNotifier('a');
    addTearDown(room.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: room,
            builder: (_, id, child) => ConversationVoiceScope(
              output: output,
              conversation: id,
              child: child!,
            ),
            child: ChatVoiceBubble(
              message: const VoiceMessage('语音', clip: 'clip'),
              output: output,
              fallback: const SizedBox(),
              user: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey('chat-voice-bar'));
    await tester.tap(bar);
    await tester.pump();
    room.value = 'b';
    await tester.pumpAndSettle();
    expect(stops, [plays.keys.first]);
    expect(find.byKey(const ValueKey('voice-play')), findsOneWidget);
    await tester.tap(bar);
    await tester.pump();
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(plays, hasLength(2));
    expect(stops, plays.keys.toList());
    expect(find.byKey(const ValueKey('voice-play')), findsOneWidget);
  });

  testWidgets(
    'a reply still being synthesized stays silent after system back',
    (tester) async {
      final output = _ConversationVoiceOutput(File('fixture.mp3'));
      addTearDown(output.dispose);
      final calls = <MethodCall>[];
      _mockPlayback(tester, (call) async {
        calls.add(call);
        return null;
      });
      final remote = _UnusedVoiceRemote();
      await _openConversation(
        tester,
        output,
        VoiceReadAloudButton(output, remote, output.choice.provider, 'reply', '测试朗读', selection: output.choice),
      );
      await tester.tap(find.bySemanticsLabel('朗读回复'));
      expect(output.reads, 1);
      expect(output.played?.voice, 'personal');
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(VoiceReadAloudButton), findsOneWidget);
      output.reading.complete(output.file);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.byType(VoiceReadAloudButton), findsNothing);
    },
  );
}

Future<void> _openConversation(
  WidgetTester tester,
  VoiceOutput output,
  Widget child,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              conversationPageRoute<void>(
                context,
                (context) => ConversationVoiceScope(
                  output: output,
                  conversation: 'test',
                  child: Scaffold(
                    body: Column(
                      children: [
                        TextButton(
                          onPressed: () => Navigator.maybePop(context),
                          child: const Text('返回对话列表'),
                        ),
                        child,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('打开对话'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开对话'));
  await tester.pumpAndSettle();
}

void _mockPlayback(
  WidgetTester tester,
  Future<Object?> Function(MethodCall) handle,
) {
  const channel = MethodChannel('app.rp.preview/voice_output');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, handle);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

class _ConversationVoiceOutput extends VoiceOutput {
  _ConversationVoiceOutput(this.file) : super(null, (_) async {}) {
    final profile = VoiceOutputProfile(
      name: 'test',
      protocol: VoiceProtocol.elevenlabs,
      base: VoiceProtocol.elevenlabs.base,
      model: VoiceProtocol.elevenlabs.model,
      voice: 'test-voice',
    );
    settings.value = VoiceOutputSettings([profile], profile.id);
  }

  RoleVoiceSelection get choice => RoleVoiceSelection(settings.value.profiles.single.id, 'personal', 'My voice');
  VoiceOutputProfile? played;
  final File file;
  final reading = Completer<File>();
  int reads = 0;

  final clips = <String, VoiceClip>{};
  @override
  Future<VoiceClip?> clipDetails(String id) async => clips.putIfAbsent(
    id,
    () => VoiceClip(
      id == 'second' ? File('second.mp3') : file,
      const Duration(seconds: 9),
      unread: false,
    ),
  );

  @override
  Future<File> readAloud(
    DshRemote remote,
    VoiceOutputProfile? profile,
    String message,
    String text,
  ) {
    reads++;
    played = profile;
    return reading.future;
  }
}

class _UnusedVoiceRemote implements DshRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VoiceOutput extends VoiceOutput {
  _VoiceOutput([this.pending = const {}]) : super(null, (_) async {});
  final Map<String, Future<VoiceClip?>> pending;
  int loads = 0, plays = 0;

  @override
  Future<VoiceClip?> clipDetails(String id) async {
    loads++;
    if (pending[id] case final clip?) return clip;
    return VoiceClip(
      File('fixture.mp3'),
      const Duration(seconds: 9),
      unread: true,
    );
  }

  @override
  Future<void> playClip(
    String id,
    VoiceClip clip, {
    Object? owner,
    double rate = 1,
  }) async => plays++;
}
