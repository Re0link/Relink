import 'package:relink/chat_display.dart';
import 'package:relink/design_widgets.dart';
import 'package:relink/message_frame.dart';
import 'package:relink/message_reaction.dart';
import 'package:relink/voice_output.dart';
import 'package:relink/voice_output_widgets.dart';
import 'package:relink/message_menu.dart';
import 'package:relink/message_quote.dart';
import 'package:relink/role_catalog.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageByteFormat, PointerDeviceKind;

import 'package:relink/chat_attachment.dart';
import 'package:relink/chat_conversation_body.dart' show chatMessageBottomGap;
import 'package:relink/chat_state.dart';
import 'package:relink/composer.dart';
import 'package:relink/composer_attachments.dart';
import 'package:relink/controls.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_markdown.dart';
import 'package:relink/dsh_process_icons.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/dsh_timeline.dart';
import 'package:relink/main.dart';
import 'package:relink/reply_pacing.dart';
import 'package:relink/reply_waiting.dart';
import 'package:relink/streaming_reply_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, debugPrint;
import 'package:flutter/rendering.dart'
    show
        RenderCustomPaint,
        RenderParagraph,
        RenderRepaintBoundary,
        OffsetLayer,
        RenderBox,
        debugOnProfilePaint,
        debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart' show SvgPicture;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

DshJson _replayNode(String key, String kind, DshJson data) => {
  'node': {'key': key, 'kind': kind, 'visibility': 'visible', 'data': data},
};
DshJson _replayUser(String key, String text) => _replayNode(key, 'user', {
  'source': {'kind': 'user', 'rpcId': key},
  'content': [
    {'type': 'text', 'text': text},
  ],
});
DshJson _replayReply(String key, String text, {required bool live}) =>
    _replayNode(key, 'assistant-step', {
      'turn': 1,
      'status': live ? 'running' : 'settled',
      'blocks': [
        {'kind': 'text', 'text': text},
      ],
    });

void _replaySnapshot(DshChat chat, List<String> order, List<DshJson> rows) {
  chat.nodes.apply({
    'cursor': {'epoch': chat.sessionId, 'version': 1},
    'snapshot': {
      'order': order,
      'nodes': rows,
      'flow': [
        for (final key in order) {'kind': 'node', 'key': key},
      ],
    },
  });
}

void _replayAppend(DshChat chat, String key, String text, {bool live = false}) {
  final version = (chat.nodes.cursor!['version'] as int) + 1;
  chat.nodes.apply({
    'cursor': {'epoch': chat.sessionId, 'version': version},
    'changes': [
      {
        'version': version,
        if (!chat.nodes.order.value.contains(key)) ...{
          'order': [...chat.nodes.order.value, key],
          'flow': [
            for (final key in [...chat.nodes.order.value, key])
              {'kind': 'node', 'key': key},
          ],
        },
        'removed': [],
        'upserts': [_replayReply(key, text, live: live)],
        if (live && text.isNotEmpty)
          'markdown': {
            key: [
              {
                'index': 0,
                'retain': 0,
                'blocks': [
                  {
                    'key': 0,
                    'type': 'paragraph',
                    'children': [
                      {'type': 'text', 'value': text},
                    ],
                  },
                ],
              },
            ],
          },
      },
    ],
  });
}

void _resumeSelectionTest(WidgetTester tester) {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final previousLifecycle = tester.binding.lifecycleState;
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  addTearDown(
    () => tester.binding.handleAppLifecycleStateChanged(
      previousLifecycle ?? AppLifecycleState.detached,
    ),
  );
}

void main() {
  test(
    'quoted replies preserve the source without claiming normal Markdown',
    () {
      const markdown = '> 别人写的引用\n\n正文';
      expect(splitMessageQuote(markdown), (quote: null, body: markdown));
      final voice = MessageQuote('小鱼', '[语音 69″] 原始语音转写');
      final sent = splitMessageQuote(withMessageQuote('答复', voice));
      expect(sent.quote!.preview, '语音 1:09');
      expect(sent.quote!.text, voice.text);
      expect(sent.body, '答复');
    },
  );

  testWidgets(
    'message reaction lands once on the last input and restores silently',
    (tester) async {
      _resumeSelectionTest(tester);
      final chat = DshChat(_UnusedRemote(), 'badge');
      addTearDown(chat.dispose);
      var taps = 0, updates = 0, otherUpdates = 0;
      const platform = MethodChannel('app.rp.preview/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'companionHaptic') taps++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
      final input = _replayNode('u', 'user', {
        'turn': 1,
        'source': {'kind': 'user', 'rpcId': 'r'},
        'content': [
          {'type': 'text', 'text': '第一句'},
          {'type': 'text', 'text': '好'},
        ],
      });
      _replaySnapshot(chat, ['u'], [input]);
      final messages = [
        for (var i = 0; i < 2; i++)
          Message(
            'm$i',
            '',
            user: true,
            companionGroup: 'g',
            batch: 'r',
            inputPart: i,
          ),
        Message('ai', '固定的回复', user: false, companionGroup: 'g', batch: 'r'),
      ];
      Future<void> show(bool dark, {bool assistant = false}) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: dark ? ThemeData.dark() : ThemeData.light(),
              home: Scaffold(
                body: DshTimeline(
                  chat: chat,
                  layout: assistant ? ReplyMode.assistant : ReplyMode.companion,
                  companionMessages: assistant ? const [] : messages,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(false);
      final marker = find.byKey(const ValueKey('message-reaction'));
      expect(marker, findsNothing);
      chat.nodes.messageReaction('r').addListener(() => updates++);
      chat.nodes.messageReaction('other').addListener(() => otherUpdates++);
      void delta(int version, String? emoji) => chat.nodes.apply({
        'cursor': {'epoch': 'badge', 'version': version},
        'changes': [
          {
            'version': version,
            'removed': [],
            'upserts': [],
            'messageReactions': {'r': emoji},
          },
        ],
      });
      final frames = find.byType(MessageFrame);
      List<Rect> positions() => [
        for (var i = 0; i < 3; i++) tester.getRect(frames.at(i)),
      ];
      expect(frames, findsNWidgets(3));
      final before = positions();
      delta(2, '🎄');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(positions(), before);
      final elements = {
        ...frames.evaluate(),
        tester.element(find.byType(CustomScrollView)),
        tester.element(find.byType(DshTimeline)),
      };
      final sparks = tester.renderObject<RenderCustomPaint>(
        find
            .descendant(
              of: find.byType(MessageReactionAnchor),
              matching: find.byWidgetPredicate(
                (widget) => widget is CustomPaint && widget.painter != null,
              ),
            )
            .last,
      );
      final renders = elements.map((e) => e.renderObject!).toSet();
      final ids = renders.map((r) => r.toStringShort().split(' ').first);
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint,
          oldLayout = debugPrintLayouts,
          oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0, sparkPaints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (elements.contains(e)) builds++;
      };
      debugOnProfilePaint = (r) {
        if (renders.contains(r)) paints++;
        if (identical(r, sparks)) {
          sparkPaints++;
        }
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null &&
            message.startsWith('Laying out') &&
            ids.any(message.contains)) {
          layouts++;
        }
      };
      try {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 32));
          expect(positions(), before);
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = oldPrint;
      }
      expect(sparkPaints, 8);
      expect((builds, layouts, paints), (0, 0, 0));
      await tester.pumpAndSettle();
      expect(marker, findsOneWidget);
      expect(find.text('🎄'), findsOneWidget);
      final box = tester.getRect(
        find.descendant(
          of: find.byType(MessageReactionAnchor),
          matching: find.byKey(const ValueKey('message-bubble-content')),
        ),
      );
      final badge = tester.getRect(marker);
      expect(badge.right, closeTo(box.right - 6, 0.1));
      expect(badge.top, closeTo(box.bottom - 11, 0.1));
      Color? fill() =>
          (tester.widget<DecoratedBox>(marker).decoration as BoxDecoration)
              .color;
      expect(fill(), const Color(0xffe9eaec));
      for (var version = 3; version < 23; version++) {
        delta(version, '🎄');
      }
      expect((updates, otherUpdates, taps), (1, 0, 1));
      await show(true);
      expect(fill(), const Color(0xff1f1f21));
      await show(true, assistant: true);
      expect(marker, findsOneWidget);
      final prior = tester.getRect(frames.first);
      delta(23, null);
      await tester.pumpAndSettle();
      expect(tester.getRect(frames.first), prior);
      expect(marker, findsNothing);
      chat.nodes.apply({
        'cursor': {'epoch': 'badge', 'version': 24},
        'snapshot': {
          'order': ['u'],
          'nodes': [input],
          'messageReactions': {'r': '🫶🏻'},
        },
      });
      await tester.pumpAndSettle();
      expect(find.text('🫶🏻'), findsOneWidget);
      expect(taps, 1);
    },
  );

  testWidgets('quote preview compacts blank lines in both dark surfaces', (
    tester,
  ) async {
    const original = '嘿嘿，让我数数看～🎵\r\n\r\n**能做的：**\n\n- **陪你聊天**\t日常闲聊\n- 上网查资料';
    const expected = '嘿嘿，让我数数看～🎵 能做的： • 陪你聊天 日常闲聊 • 上网查资料';
    final source = MessageQuote('小鱼', original);
    final sent = splitMessageQuote(withMessageQuote('哇', source)).quote!;
    expect(sent.text, original);
    final long = MessageQuote('小鱼', '🎵' * 10000);
    final excerpt = long.preview;
    expect(excerpt, '${'🎵' * 320}…');
    for (var i = 0; i < 5; i++) {
      expect(long.preview, same(excerpt));
    }
    for (final wallpaper in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 280,
              child: Column(
                children: [
                  MessageQuoteStrip(source, () {}),
                  SentMessageQuote(
                    sent,
                    wallpaper: wallpaper,
                    corners: BorderRadius.circular(16),
                    child: const SizedBox(width: 45, height: 42),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('小鱼：$expected', findRichText: true), findsOneWidget);
      final line = tester.widget<Text>(find.text(expected));
      expect(line.maxLines, 2);
      expect(line.overflow, TextOverflow.ellipsis);
      expect(
        find.byType(SentMessageQuote),
        paints
          ..save()
          ..translate()
          ..path(
            color: RelinkDarkColors.surface.withAlpha(wallpaper ? 230 : 255),
          ),
      );
    }
  });

  testWidgets(
    'sent quote cuts out only the overlapping reply and reuses the path',
    (tester) async {
      final quote = MessageQuote('小鱼', '长引用的文字会自动截断。' * 8);
      const replyKey = ValueKey('short-reply');
      Future<void> show(double radius) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 250,
                child: SentMessageQuote(
                  quote,
                  wallpaper: true,
                  corners: BorderRadius.circular(radius),
                  child: SizedBox(
                    key: replyKey,
                    width: 64,
                    height: 42,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x9999ccff),
                        borderRadius: BorderRadius.circular(radius),
                      ),
                      child: const Center(child: Text('就笑')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await show(16);
      await tester.pumpAndSettle();
      final pair = find.byType(SentMessageQuote);
      final box = tester.getRect(find.byKey(const ValueKey('sent-quote')));
      final reply = tester.getRect(find.byKey(replyKey));
      expect(find.text('你回复了小鱼'), findsOneWidget);
      expect(box.right, reply.right);
      expect(reply.width, 64);
      expect(box.width, greaterThan(reply.width));
      final point = reply.topLeft - tester.getTopLeft(pair);
      Path outline() {
        late Path result;
        expect(
          pair,
          paints
            ..save()
            ..translate()
            ..something((method, args) {
              if (method != #drawPath) return false;
              result = args.first as Path;
              return true;
            }),
        );
        return result;
      }

      final first = outline();
      expect(first.contains(point + const Offset(-12, 10)), isTrue);
      expect(first.contains(point + const Offset(-12, 12)), isFalse);
      expect(first.contains(point + const Offset(2, 2)), isTrue);
      expect(first.contains(point + const Offset(30, 5)), isFalse);
      for (var i = 0; i < 5; i++) {
        expect(outline(), same(first));
      }
      await show(0);
      expect(outline().contains(point + const Offset(2, 2)), isFalse);
    },
  );

  testWidgets(
    'reply editor keeps long drafts and selection above the keyboard',
    (tester) async {
      _resumeSelectionTest(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.reset);
      final source = List.filled(140, '雨停了，等会儿一起回家。').join('\n');
      final writes = <String?>[];
      final menu = ReplyMenu((action, original, draft) async {
        expect(original, source);
        writes.add(draft);
        if (writes.length == 1) throw StateError('offline');
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => menu.run(context, ReplyAction.edit, source),
                child: const Text('编辑'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      final field = find.byType(TextField);
      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      final input = tester.widget<TextField>(field);
      expect(
        input.scrollController!.position.maxScrollExtent,
        greaterThan(1000),
      );
      final save = tester.getCenter(find.text('保存'));
      final style = tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .style!;
      expect(style.foregroundColor!.resolve({}), accent);
      expect(style.backgroundColor!.resolve({}), Colors.transparent);
      final controller = input.controller!;
      final saveButton = tester.widget(
        find.ancestor(of: find.text('保存'), matching: find.byType(TextButton)),
      );
      for (var i = 0; i < 5; i++) {
        await tester.enterText(field, '$source$i');
        await tester.pump();
      }
      expect(
        tester.widget(
          find.ancestor(of: find.text('保存'), matching: find.byType(TextButton)),
        ),
        same(saveButton),
      );
      const range = TextSelection(baseOffset: 3, extentOffset: 9);
      controller.selection = range;
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(field).dy, lessThanOrEqualTo(460));
      expect(tester.getSize(field).height, greaterThan(330));
      expect(tester.getCenter(find.text('保存')), save);
      expect(controller.selection, range);
      expect(input.focusNode!.hasFocus, isTrue);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editor),
      );
      expect(controller.selection, range);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        controller.text,
        '$source'
        '4',
      );
      expect(writes, hasLength(1));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(writes.last, writes.first);
      expect(field, findsNothing);
    },
  );

  testWidgets(
    'message menu only reads on press and sent quotes compact line breaks',
    (tester) async {
      _resumeSelectionTest(tester);
      var reads = 0;
      final menu = MessageMenu(() {
        reads++;
        return '这段话';
      });
      final sent = splitMessageQuote(
        withMessageQuote('答复内容可以拖动选中', MessageQuote('小鱼', '前句\n后句')),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SentMessageQuote(
                  sent.quote!,
                  wallpaper: false,
                  corners: BorderRadius.circular(16),
                  child: menu.wrap(SelectableMessage(child: Text(sent.body))),
                ),
              ),
            ),
          ),
        );
      }
      expect(reads, 0);
      expect(sent.quote!.text, '前句\n后句');
      expect(find.text('前句 后句'), findsOneWidget);
      final original = tester.element(find.text('答复内容可以拖动选中'));
      final area = tester.state<SelectionAreaState>(find.byType(SelectionArea));
      await tester.longPress(find.text('答复内容可以拖动选中'));
      await tester.pumpAndSettle();
      expect(reads, 1);
      await tester.tap(find.text('选择文字'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.element(find.text('答复内容可以拖动选中')), same(original));
      expect(area.selectableRegion.selectionEndpoints, hasLength(2));
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
      final reply = find.text('答复内容可以拖动选中');
      final end = area.selectableRegion.selectionEndpoints.last.point.dx;
      await tester.dragFrom(
        tester.getBottomRight(reply) + const Offset(5, 8),
        const Offset(-65, 0),
      );
      await tester.pumpAndSettle();
      expect(
        area.selectableRegion.selectionEndpoints.last.point.dx,
        lessThan(end),
      );
      await tester.tapAt(const Offset(30, 510));
      await tester.pumpAndSettle();
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(reads, 1);
    },
  );

  testWidgets(
    'shared menu quotes one segment and confirms retry for an older batch',
    (tester) async {
      _resumeSelectionTest(tester);
      final output = VoiceOutput(null, (_) async {});
      addTearDown(output.dispose);
      final chat = DshChat(_UnusedRemote(), 'companion-menu')
        ..messageActions.value = true;
      addTearDown(chat.dispose);
      final nodes = <DshJson>[
        for (var turn = 1; turn <= 2; turn++) ...[
          _replayNode('u$turn', 'user', {
            'seq': turn * 10,
            'turn': turn,
            'source': {'kind': 'user', 'rpcId': 'r$turn'},
            'content': [
              {
                'type': 'text',
                'text': turn == 1
                    ? withMessageQuote('提问1', MessageQuote('小鱼', '被引用的消息'))
                    : '提问$turn',
              },
              {'type': 'text', 'text': '\n补充$turn'},
            ],
          }),
          _replayNode('a$turn', 'assistant-step', {
            'seq': turn * 10 + 1,
            'turn': turn,
            'status': 'completed',
            'blocks': [
              {'kind': 'text', 'text': '第一段$turn\n\n第二段$turn'},
            ],
          }),
          _replayNode('t$turn', 'turn-tail', {
            'seq': turn * 10 + 2,
            'turn': turn,
            'tokenUsage': {'totalTokens': turn * 1100, 'outputTokens': 100},
          }),
        ],
      ];
      chat.nodes.apply({
        'cursor': {'epoch': 'menu', 'version': 1},
        'snapshot': {
          'order': [for (final n in nodes) (n['node'] as DshJson)['key']],
          'nodes': nodes,
        },
      });
      final messages = [
        for (var turn = 1; turn <= 2; turn++) ...[
          Message(
            'r$turn',
            '',
            user: true,
            companionGroup: 'same',
            batch: 'r$turn',
            inputPart: 0,
          ),
          Message(
            's$turn',
            '',
            user: true,
            companionGroup: 'same',
            batch: 'r$turn',
            inputPart: 1,
          ),
          for (var i = 0; i < 2; i++)
            Message(
              'reply$turn-$i',
              '',
              user: false,
              companionGroup: 'same',
              batch: 'r$turn',
              companionBubble: (step: 'a$turn', index: i),
            ),
        ],
      ];
      String? quote;
      final retries = <DshChatRow>[];
      final changes = <(ReplyAction, String, String?)>[];
      final edits = <String>[];
      Future<void> show(ReplyMode mode, {bool busy = false}) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: chat,
                  layout: mode,
                  voiceOutput: output,
                  showNewTurn: busy,
                  companionMessages: messages,
                  onQuote: (value) => quote = value.text,
                  onEdit: (row, part) => edits.add(row.inputPart(part!)!),
                  onRetry: retries.add,
                  replyMenu: (_, _) =>
                      ReplyMenu((action, original, text) async {
                        changes.add((action, original, text));
                      }),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(ReplyMode.companion);
      expect(find.text('你回复了小鱼'), findsOneWidget);
      expect(find.text('被引用的消息'), findsOneWidget);
      Future<void> open(String text) async {
        await tester.longPress(find.text(text));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('chat-message-menu')), findsOneWidget);
      }

      expect(find.byType(MessageReplyActions), findsNothing);
      for (final (part, total) in [
        ('第二段1', '1,100 tok'),
        ('第一段2', '2,200 tok'),
      ]) {
        await open(part);
        await tester.tap(find.text('用量'));
        await tester.pumpAndSettle();
        expect(find.text(total), findsOneWidget);
        expect(find.text('缓存命中'), findsNothing);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(changes, isEmpty);
      }
      await open('第一段2');
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '改好的第一段');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(changes.single, (ReplyAction.edit, '第一段2', '改好的第一段'));
      await open('第二段1');
      await tester.tap(find.text('创建分支'));
      await tester.pumpAndSettle();
      expect(changes.last, (ReplyAction.branch, '第二段1', null));
      await open('第二段2');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(changes, hasLength(2));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(Dialog), findsOneWidget);
      final card = find.descendant(
        of: find.byType(Dialog),
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      expect(tester.getCenter(card), tester.getCenter(find.byType(Scaffold)));
      expect(tester.widget<Text>(find.text('第二段2').last).maxLines, 2);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(changes.last, (ReplyAction.delete, '第二段2', null));
      await open('第一段2');
      await tester.tap(find.text('选择文字'));
      await tester.pumpAndSettle();
      final area = tester.state<SelectionAreaState>(
        find.ancestor(
          of: find.text('第一段2'),
          matching: find.byType(SelectionArea),
        ),
      );
      expect(area.selectableRegion.selectionEndpoints, hasLength(2));
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
      await tester.tapAt(const Offset(760, 550));
      await tester.pumpAndSettle();
      await open('第一段2');
      expect(find.text('重新生成'), findsOneWidget);
      await tester.tap(find.text('引用'));
      await tester.pumpAndSettle();
      expect(quote, '第一段2');
      await open('第二段2');
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      expect(retries.single.inputRequestId, 'r2');
      expect(retries.single.text, '提问2\n补充2');
      await open('第二段1');
      expect(find.text('重新生成'), findsOneWidget);
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      expect(find.text('从这里重新生成？'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(retries, hasLength(1));
      await open('第二段1');
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      expect(retries.last.inputRequestId, 'r1');
      await open('第二段1');
      await tester.tap(find.text('引用'));
      await tester.pumpAndSettle();
      expect(quote, '第二段1');
      await tester.tap(find.text('补充2'));
      await tester.pumpAndSettle();
      expect(edits, ['补充2']);
      await show(ReplyMode.assistant);
      final bars = tester
          .widgetList<MessageReplyActions>(find.byType(MessageReplyActions))
          .toList();
      expect(
        bars.map((bar) => bar.text),
        unorderedEquals(['第一段1\n\n第二段1', '第一段2\n\n第二段2']),
      );
      final second = bars.singleWhere((bar) => bar.text.startsWith('第一段2'));
      expect((second.voice! as VoiceReadAloudButton).text, '第一段2\n\n第二段2');
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      try {
        second.copy!();
        await tester.pump();
        expect(copied, '第一段2\n\n第二段2');
      } finally {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      }
      await second.reply!.apply(ReplyAction.edit, second.text, '改好');
      expect(changes.last, (ReplyAction.edit, '第一段2\n\n第二段2', '改好'));
      expect(
        tester.getTopLeft(find.byWidget(second)).dy,
        greaterThan(tester.getTopLeft(find.text('第二段2')).dy),
      );
      expect(find.text('你回复了小鱼'), findsOneWidget);
      expect(find.text('被引用的消息'), findsOneWidget);
      await tester.tap(find.text('提问2'));
      await tester.pumpAndSettle();
      expect(edits, ['补充2', '提问2']);
      await open('补充2');
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(edits, ['补充2', '提问2', '补充2']);
      await show(ReplyMode.companion, busy: true);
      await tester.tap(find.text('补充2'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await open('补充2');
      expect(find.text('编辑'), findsNothing);
      expect(edits, hasLength(3));
      await tester.tap(find.text('引用'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'manual memory adds no row between batches of one companion group',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'manual-between');
      addTearDown(chat.dispose);
      DshJson node(String key, String kind, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'data': data,
        },
      };
      DshJson input(String id) => node(id, 'user', {
        'source': {'kind': 'user', 'rpcId': id},
        'content': [
          {'type': 'text', 'text': id},
        ],
      });
      void snapshot(int version, bool submitted) => chat.nodes.apply({
        'cursor': {'epoch': 'manual-between', 'version': version},
        'snapshot': {
          'order': ['a', 'manual', if (submitted) 'b'],
          'nodes': [
            input('a'),
            node('manual', 'compaction', {'kind': 'compaction', 'seq': 7}),
            if (submitted) input('b'),
          ],
        },
      });
      Widget page(ReplyMode mode, bool submitted) => ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: chat,
              layout: mode,
              companionMessages: [
                const Message(
                  'a',
                  '一起画',
                  user: true,
                  companionGroup: 'same',
                  batch: 'a',
                ),
                const Message(
                  'a1',
                  '剩下的你自己补。',
                  user: false,
                  companionGroup: 'same',
                  batch: 'a',
                ),
                Message(
                  'b',
                  '亲亲我',
                  user: true,
                  companionGroup: 'same',
                  batch: submitted ? 'b' : null,
                  pending: !submitted,
                ),
                if (submitted)
                  const Message(
                    'b1',
                    '就一下。',
                    user: false,
                    companionGroup: 'same',
                    batch: 'b',
                  ),
              ],
            ),
          ),
        ),
      );
      Future<void> verify(ReplyMode mode, bool submitted) async {
        await tester.pumpWidget(page(mode, submitted));
        await tester.pumpAndSettle();
        expect(find.text('已整理记忆'), findsNothing);
        final y = tester.getCenter(find.text('亲亲我')).dy;
        expect(find.textContaining('语音通话'), findsNothing);
        expect(tester.getCenter(find.text('剩下的你自己补。')).dy, lessThan(y));
        if (submitted)
          expect(tester.getCenter(find.text('就一下。')).dy, greaterThan(y));
      }

      snapshot(1, false);
      await verify(ReplyMode.companion, false);
      snapshot(2, true);
      await verify(ReplyMode.companion, true);
      await tester.pumpWidget(const SizedBox());
      await verify(ReplyMode.assistant, true);
    },
  );

  for (final mode in ReplyMode.values) {
    testWidgets('memory status stays out of the transcript in ${mode.name}', (
      tester,
    ) async {
      final chat = DshChat(_UnusedRemote(), 'light');
      addTearDown(chat.dispose);
      final nodes = chat.nodes;
      DshJson entry(String key, String kind, DshJson data, {String? memory}) =>
          {
            if (memory != null) 'memory': memory,
            'node': {
              'key': key,
              'kind': kind,
              'visibility': 'visible',
              'location': {
                'turn': {'turn': 1},
              },
              'data': data,
            },
          };
      final request = entry('input', 'user', {
        'seq': 2,
        'source': {'kind': 'user', 'rpcId': 'request'},
        'content': [
          {'type': 'text', 'text': '想听雨'},
        ],
      });
      final progress = entry('memory', 'compaction', {
        'kind': 'compaction-progress',
        'status': 'running',
      });
      final answer = entry('answer', 'assistant-step', {
        'turn': 1,
        'step': 1,
        'status': 'settled',
        'blocks': [
          {'kind': 'text', 'text': '看一看'},
        ],
      });
      nodes.apply({
        'cursor': {'epoch': 'light', 'version': 1},
        'snapshot': {
          'order': ['input', 'memory', 'answer'],
          'nodes': [request, progress, answer],
          'flow': [
            {'kind': 'node', 'key': 'input'},
            {'kind': 'group', 'key': 'work'},
            {'kind': 'node', 'key': 'answer', 'groupPart': 'response'},
          ],
          'groups': [
            {
              'key': 'work',
              'members': [
                {'key': 'memory'},
              ],
              'data': {'turn': 1},
            },
          ],
        },
      });
      expect(nodes.organizing.value, isTrue);
      const messages = [
        Message(
          'request',
          '想听雨',
          user: true,
          companionGroup: 'group',
          batch: 'request',
        ),
        Message(
          'marker',
          '',
          user: false,
          companionGroup: 'group',
          batch: 'request',
          processTurn: 1,
        ),
        Message(
          'reply',
          '看一看',
          user: false,
          companionGroup: 'group',
          batch: 'request',
        ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                layout: mode,
                companionMessages: mode == ReplyMode.companion
                    ? messages
                    : const [],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('正在整理记忆…'), findsNothing);
      final y = tester.getCenter(find.text('看一看')).dy;
      expect(tester.getCenter(find.text('想听雨')).dy, lessThan(y));
      final oldText = tester.renderObject(find.text('想听雨'));
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint,
          oldLayout = debugPrintLayouts,
          log = debugPrint;
      int builds = 0, layouts = 0, paints = 0, history = 0;
      debugOnRebuildDirtyWidget = (_, _) => builds++;
      debugOnProfilePaint = (render) {
        paints++;
        if (render == oldText) history++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true) layouts++;
      };
      try {
        for (int i = 0; i < 10; i++)
          await tester.pump(const Duration(milliseconds: 370));
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect([builds, layouts, paints, history], [0, 0, 0, 0]);
      void update(int version, DshJson step) => nodes.apply({
        'cursor': {'epoch': 'light', 'version': version},
        'changes': [
          {
            'version': version,
            'upserts': [step],
            'removed': [],
          },
        ],
      });
      update(
        2,
        entry('memory', 'compaction', {
          'kind': 'compaction',
          'seq': 5,
        }, memory: 'memory'),
      );
      await tester.pumpAndSettle();
      expect(nodes.organizing.value, isFalse);
      expect(tester.getCenter(find.text('看一看')).dy, y);
      expect(find.text('已整理记忆'), findsNothing);
      update(
        3,
        entry('memory', 'compaction', {
          'kind': 'compaction-progress',
          'status': 'ended',
          'error': 'cancelled',
        }),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('看一看')).dy, y);
    });
  }
  testWidgets('mini phone limits DSH preview to the latest input group', (
    tester,
  ) async {
    final chat = DshChat(_UnusedRemote(), 'preview');
    addTearDown(chat.dispose);
    // RPC request IDs and immediate timeline row keys are separate identities.
    chat.nodes.apply({
      'cursor': {'epoch': 'preview', 'version': 1},
      'snapshot': {
        'order': ['older-node', 'latest-node'],
        'nodes': [
          for (final (id, text) in [('older', '较早的问题'), ('latest', '最新的问题')])
            {
              'node': {
                'key': '$id-node',
                'kind': 'user',
                'visibility': 'visible',
                'data': {
                  'source': {'kind': 'user', 'rpcId': '$id-request'},
                  'content': [
                    {'type': 'text', 'text': text},
                  ],
                },
              },
            },
        ],
      },
    });
    Widget host({required bool latestOnly}) => ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: DshTimeline(chat: chat, latestOnly: latestOnly),
        ),
      ),
    );
    await tester.pumpWidget(host(latestOnly: true));
    expect(find.text('最新的问题'), findsOneWidget);
    expect(find.text('较早的问题'), findsNothing);
    await tester.pumpWidget(host(latestOnly: false));
    expect(find.text('较早的问题'), findsOneWidget);
    expect(find.text('最新的问题'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'saved companion bubbles keep the DSH text blocks and original times',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'saved-companion');
      final companionDisplay = ValueNotifier(ChatDisplay.companionDefault);
      addTearDown(chat.dispose);
      addTearDown(companionDisplay.dispose);
      final first = DateTime.utc(2026, 12, 11, 9, 10);
      final second = first.add(const Duration(milliseconds: 340));
      const firstText = '一条消息的首段\n\n还是同一条消息';
      const secondText = '第二个气泡';
      final records = decodeConversations(
        encodeConversations([
          Conversation(
            'record',
            '小测',
            [
              Message(
                'request',
                '',
                user: true,
                sentAt: first,
                companionGroup: 'group',
                batch: 'request',
                inputPart: 0,
              ),
              Message(
                'next',
                '',
                user: true,
                sentAt: second,
                companionGroup: 'group',
                batch: 'request',
                inputPart: 1,
              ),
            ],
            dshOrigin: 'fixture',
            dshSession: chat.sessionId,
          ),
        ]),
      ).single.messages;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                companionMessages: records,
                companionDisplay: companionDisplay,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(MessageFrame), findsNothing);
      chat.nodes.apply({
        'cursor': {'epoch': 'saved', 'version': 1},
        'snapshot': {
          'order': ['user-node', 'assistant-node'],
          'nodes': [
            {
              'node': {
                'key': 'user-node',
                'kind': 'user',
                'visibility': 'visible',
                'data': {
                  'source': {'kind': 'user', 'rpcId': 'request'},
                  'content': [
                    {'type': 'text', 'text': firstText},
                    {'type': 'text', 'text': '\n$secondText'},
                  ],
                },
              },
            },
            {
              'node': {
                'key': 'assistant-node',
                'kind': 'assistant-step',
                'visibility': 'visible',
                'data': {
                  'status': 'settled',
                  'blocks': [
                    {'kind': 'text', 'text': '普通助手回复'},
                  ],
                },
              },
            },
          ],
        },
      });
      await tester.pumpAndSettle();
      expect(find.text(firstText), findsOneWidget);
      expect(find.text(secondText), findsOneWidget);
      Iterable<MessageFrame> frames() =>
          tester.widgetList<MessageFrame>(find.byType(MessageFrame));
      expect(
        frames().where((frame) => frame.companion).map((frame) => frame.time),
        [first, second],
      );
      final assistant = frames().singleWhere((frame) => !frame.companion);
      companionDisplay.value = companionDisplay.value.copyWith(
        names: true,
        avatarSize: 44,
      );
      await tester.pumpAndSettle();
      expect(
        frames().singleWhere((frame) => !frame.companion),
        same(assistant),
      );
      expect(
        frames()
            .where((frame) => frame.companion)
            .map((frame) => frame.display.avatarSize),
        [44, 44],
      );
      final state = tester.state(find.byType(DshTimeline));
      final order = chat.nodes.order.value;
      for (final mode in [
        ReplyMode.assistant,
        ReplyMode.companion,
        ReplyMode.assistant,
      ]) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: chat,
                  companionMessages: records,
                  layout: mode,
                  display: mode == ReplyMode.companion
                      ? companionDisplay.value
                      : const ChatDisplay(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(DshTimeline)), same(state));
        expect(chat.nodes.order.value, same(order));
        expect(frames(), hasLength(3));
        expect(
          frames().every(
            (frame) => frame.companion == (mode == ReplyMode.companion),
          ),
          isTrue,
        );
        expect(find.text(firstText), findsOneWidget);
        expect(find.text(secondText), findsOneWidget);
        expect(find.text('普通助手回复'), findsOneWidget);
      }
    },
  );

  test(
    'reply pacing spreads a burst across frames and drains its deadline',
    () {
      final pacing = ReplyPacing(100);
      expect(pacing.active, isFalse);
      pacing.append(180);
      pacing.advance(.016);
      expect(pacing.visible, inInclusiveRange(101, 108));
      expect(pacing.front, 100);
      for (var i = 0; i < 28; i++) {
        final before = pacing.visible;
        final front = pacing.front;
        if (i == 5) pacing.append(220);
        pacing.advance(.016);
        expect(pacing.visible, greaterThanOrEqualTo(before));
        expect(
          pacing.front,
          inInclusiveRange(front, pacing.visible.toDouble()),
        );
      }
      expect(pacing.visible, inInclusiveRange(180, 220));
      for (var i = 0; i < 18; i++) {
        pacing.advance(.016);
      }
      expect(pacing.visible, 220);
      expect(pacing.front, 220);
      expect(pacing.active, isFalse);
    },
  );

  testWidgets(
    'one reveal crosses paragraphs in order and drains the last paragraph',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      DshJson paragraph(int key, String text) => {
        'key': key,
        'type': 'paragraph',
        'children': [
          {'type': 'text', 'value': text},
        ],
      };
      const start = '窗外天色渐暗。';
      const first = '$start 街灯一盏接一盏亮了起来，脚步声在巷子里轻轻响了一阵。';
      const second = '桌上的杯子还剩半杯温水，喝起来已经不怎么烫了。';
      const third = '房间里安静下来，楼下的便利店却还亮着门灯。';
      final chat = DshChat(_UnusedRemote(), 'paragraph-reveal');
      addTearDown(chat.dispose);
      DshJson reply(List<String> parts, {required bool live}) => {
        'node': {
          'key': 'reply',
          'kind': 'assistant-step',
          'visibility': 'visible',
          'data': {
            'status': live ? 'running' : 'settled',
            'blocks': [
              for (final part in parts) {'kind': 'text', 'text': part},
            ],
          },
        },
      };
      DshJson doc(int index, List<DshJson> blocks) => {
        'index': index,
        'retain': 0,
        'blocks': blocks,
      };
      chat.nodes.apply({
        'cursor': {'epoch': 'paragraphs', 'version': 1},
        'snapshot': {
          'order': ['reply'],
          'nodes': [
            reply([start], live: true),
          ],
          'markdown': {
            'reply': [
              doc(0, [paragraph(0, start)]),
            ],
          },
        },
      });
      void update(int version, {required bool live}) => chat.nodes.apply({
        'cursor': {'epoch': 'paragraphs', 'version': version},
        'changes': [
          {
            'version': version,
            'removed': [],
            'upserts': [
              reply(['$first\n\n$second', third], live: live),
            ],
            'markdown': {
              'reply': [
                doc(0, [paragraph(0, first), paragraph(28, second)]),
                doc(1, [paragraph(0, third)]),
              ],
            },
          },
        ],
      });
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: DshTimeline(chat: chat)),
          ),
        ),
      );
      final output = chat.nodes.replyOutput;
      final changes = <bool>[];
      output.addListener(() => changes.add(output.value));
      update(2, live: true);
      await tester.pump();
      final surfaces = find.byType(StreamingReplyText);
      Finder text(String data) => find.text(data, findRichText: true);
      double height(String data) {
        final surface = find.ancestor(of: text(data), matching: surfaces);
        return tester
            .getSize(surface.evaluate().isEmpty ? text(data) : surface.first)
            .height;
      }

      double full(String data) => tester.getSize(text(data)).height;
      expect(surfaces, findsNWidgets(3));
      expect(height(first), greaterThan(0));
      expect([height(second), height(third)], [0, 0]);
      update(3, live: false);
      await tester.pump();
      expect(output.value, isTrue);
      expect([height(second), height(third)], [0, 0]);
      var sawSecond = false;
      var sawThird = false;
      for (var i = 0; i < 46; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (height(second) > 0) {
          sawSecond = true;
          expect(height(first), full(first));
        }
        if (height(third) > 0) {
          sawThird = true;
          expect(height(second), full(second));
        }
      }
      expect(sawSecond && sawThird, isTrue);
      await tester.pumpAndSettle();
      expect(changes, [true, false]);
      expect(surfaces, findsNothing);
      for (final data in [first, second, third]) {
        expect(text(data), findsOneWidget);
      }
    },
  );

  testWidgets(
    'sent image previews keep their size and identity on DSH confirmation',
    (tester) async {
      final official = DshChat(_EditFixtureRemote(), 'media');
      addTearDown(official.dispose);
      final file = ChatAttachment.picked(
        '图片.png',
        _fixtureImage,
        mediaType: 'image/png',
        width: 24,
        height: 20,
      );
      final document = ChatAttachment.picked(
        '角色设定与世界观手册完整记录第十二章更新版.Pdf',
        Uint8List(2),
      );
      final now = DateTime.now();
      final input = (id: 'send-image', text: '带图发出', time: now);
      official.nodes.outgoingAttachment = input;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: official,
                attachmentInput: (
                  input: input,
                  conversationId: 'chat',
                  draftRole: null,
                  files: [file, document],
                ),
                showNewTurn: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      final media = find.byType(MessageAttachments);
      final label = find.text('带图发出');
      expect(
        find.descendant(of: find.byType(MessageFrame), matching: media),
        findsOneWidget,
      );
      expect(find.byType(AttachmentStrip), findsNothing);
      expect(find.descendant(of: media, matching: label), findsNothing);
      final picture = find.descendant(of: media, matching: find.byType(Image));
      final bounds = tester.getRect(picture);
      expect(bounds.width, greaterThan(150));
      expect(bounds.width / bounds.height, closeTo(24 / 20, .001));
      expect(tester.getTopLeft(label).dy, greaterThan(bounds.bottom));
      final image = tester.element(picture);
      final name = find.text(document.name);
      final nameBounds = tester.getRect(name);
      expect(tester.widget<Text>(name).maxLines, 1);
      expect(tester.widget<Text>(name).overflow, TextOverflow.ellipsis);
      expect(nameBounds.width, lessThanOrEqualTo(175));
      final badge = find.text('PDF').last;
      final badgeBounds = tester.getRect(badge);
      expect(badgeBounds.left, greaterThan(nameBounds.right));
      expect(badgeBounds.center.dy, closeTo(nameBounds.center.dy, 1));
      expect(tester.getTopLeft(label).dy, greaterThan(badgeBounds.bottom));

      official.nodes.apply({
        'cursor': {'epoch': 'media', 'version': 1},
        'snapshot': {
          'order': ['confirmed'],
          'nodes': [
            {
              'node': {
                'key': 'confirmed',
                'kind': 'user',
                'visibility': 'visible',
                'data': {
                  'source': {'kind': 'user', 'rpcId': input.id},
                  'time': now
                      .add(const Duration(seconds: 3))
                      .millisecondsSinceEpoch,
                  'content': [
                    {
                      'type': 'image',
                      'attachment': {
                        'attachmentId': 'durable',
                        'name': file.name,
                        'mediaType': 'image/png',
                        'width': 24,
                        'height': 20,
                      },
                    },
                    {
                      'type': 'file',
                      'attachment': {
                        'attachmentId': 'file',
                        'name': document.name,
                      },
                    },
                    {'type': 'text', 'text': input.text},
                  ],
                },
              },
            },
          ],
        },
      });
      await tester.pump(const Duration(milliseconds: 200));
      expect(label, findsOneWidget);
      expect(picture, findsOneWidget);
      expect(tester.element(picture), same(image));
      expect(tester.getRect(picture), bounds);
      expect(tester.getRect(name), nameBounds);
      expect(tester.getRect(badge), badgeBounds);
      expect(official.nodes.row('confirmed').value?.messageTime, now);
    },
  );

  for (final companion in [false, true]) {
    testWidgets(
      'a ${companion ? 'companion' : 'assistant'} reply can keep the next attachment in its draft',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final official = DshChat(_EditFixtureRemote(), 'session');
        final state = _EditFixtureState()..attach(official);
        final reply = ActiveReply('chat', 'running');
        if (companion) reply.companionInputs = const [];
        state.setSimulatedReply(reply);
        addTearDown(reply.text.dispose);
        addTearDown(official.dispose);
        addTearDown(state.dispose);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpWidget(
          RelinkApp(chat: state, version: 'test', embedded: true),
        );
        final field = find.byType(EditableText);
        await tester.enterText(field, '下一条草稿');
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        final editor = tester.state<EditableTextState>(field);
        await tester.tap(find.bySemanticsLabel('添加附件'));
        tester.view.resetViewInsets();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        await tester.tap(find.text('照片'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();

        expect(state.reply, same(reply));
        expect(find.byTooltip('移除 新图.png'), findsOneWidget);
        expect(find.bySemanticsLabel('停止回复'), findsOneWidget);
        expect(find.bySemanticsLabel('发送消息'), findsNothing);
        expect(editor.widget.focusNode.hasFocus, isTrue);
        expect(tester.state<EditableTextState>(field), same(editor));
        expect(editor.widget.controller.text, '下一条草稿');
        expect(editor.widget.readOnly, isFalse);
        expect(state.attachmentSendStarted, isFalse);
        state.setSimulatedReply(null);
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('发送消息'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Android composer select all keeps the keyboard and input connection',
    (tester) async {
      _resumeSelectionTest(tester);
      final state = _EditFixtureState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        RelinkApp(chat: state, version: 'test', embedded: true),
      );
      final field = find.byType(EditableText);
      const text = 'alpha beta-gamma';
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(field);
      final controller = editor.widget.controller;
      final input = tester.testTextInput;
      final local = MaterialLocalizations.of(editor.context);
      expect(input.isVisible, isTrue);
      input.log.clear();
      await tester.longPressAt(tester.getTopLeft(field) + const Offset(18, 10));
      await tester.pumpAndSettle();
      expect(controller.selection.textInside(text), 'alpha');
      final selectAll = find.text(local.selectAllButtonLabel);
      if (selectAll.evaluate().isEmpty) {
        await tester.tap(find.byTooltip(local.moreButtonTooltip));
        await tester.pumpAndSettle();
      }
      await tester.tap(selectAll);
      await tester.pumpAndSettle();
      expect(editor.widget.focusNode.hasFocus, isTrue);
      expect(input.isVisible, isTrue);
      expect(controller.selection.textInside(text), text);
      expect(tester.state<EditableTextState>(field), same(editor));
      expect(
        input.log.where((call) => const {
          'TextInput.hide',
          'TextInput.clearClient',
          'TextInput.setClient',
        }.contains(call.method)),
        isEmpty,
      );
      input.enterText('replacement');
      await tester.pumpAndSettle();
      expect(controller.text, 'replacement');
      await tester.tapAt(const Offset(200, 210));
      await tester.pumpAndSettle();
      expect(editor.widget.focusNode.hasFocus, isFalse);
      expect(input.isVisible, isFalse);
    },
  );

  testWidgets(
    'Android dismisses an outside tap and closing plus leaves a hidden keyboard closed',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final state = _EditFixtureState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        RelinkApp(chat: state, version: 'test', embedded: true),
      );
      final field = find.byType(EditableText);
      await tester.enterText(field, '  ');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(field);
      final focus = editor.widget.focusNode;
      expect(focus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.tapAt(
        Offset(
          tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
          210,
        ),
      );
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);

      await tester.showKeyboard(field);
      tester.testTextInput.hide();
      expect(focus.hasFocus, isTrue);
      await tester.tap(find.bySemanticsLabel('添加附件'));
      await tester.pumpAndSettle();
      expect(find.text('照片'), findsOneWidget);
      expect(find.text('添加到对话'), findsNothing);
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.label == '关闭附件菜单',
        ),
      );
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(editor.widget.controller.text, '  ');
      expect(tester.state<EditableTextState>(field), same(editor));
    },
  );

  testWidgets(
    'tapping a user input edits its attachments in the same composer',
    (tester) async {
      final remote = _EditFixtureRemote();
      final official = DshChat(remote, 'session');
      final state = _EditFixtureState()..attach(official);
      addTearDown(official.dispose);
      addTearDown(state.dispose);
      official.messageActions.value = true;
      official.nodes.apply({
        'cursor': {'epoch': 'edit', 'version': 1},
        'snapshot': {
          'order': ['input'],
          'nodes': [
            {
              'node': {
                'key': 'input',
                'kind': 'user',
                'visibility': 'visible',
                'data': {
                  'seq': 2,
                  'content': [
                    {
                      'type': 'image',
                      'attachment': {
                        'attachmentId': 'image',
                        'name': '原图.png',
                        'mediaType': 'image/png',
                      },
                    },
                    {'type': 'text', 'text': '原输入'},
                  ],
                },
              },
            },
          ],
        },
      });
      await tester.pumpWidget(
        RelinkApp(chat: state, version: 'test', embedded: true),
      );
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      final editor = tester.element(field);
      final composer = find.byType(Composer);
      final panel = find.byKey(const ValueKey('composer-input'));
      void expectAttachmentAtStart(String name) {
        final thumbnail = find.descendant(
          of: find.descendant(
            of: composer,
            matching: find.byType(AttachmentStrip),
          ),
          matching: find.byWidgetPredicate(
            (widget) => widget is Image && widget.semanticLabel == name,
          ),
        );
        expect(
          tester.getTopLeft(thumbnail).dx,
          closeTo(tester.getTopLeft(panel).dx + 12, .01),
        );
      }

      final restingWidth = tester.getSize(panel).width;
      addTearDown(tester.view.resetViewInsets);
      await tester.showKeyboard(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      final expandedWidth = tester.getSize(panel).width;
      expect(expandedWidth, restingWidth);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.enterText(field, '未发送草稿');
      await tester.tap(find.text('原输入'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getSize(panel).width, equals(restingWidth));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).width, expandedWidth);
      expect(find.text('修改输入'), findsOneWidget);
      final titleDecoration =
          tester
                  .widget<DecoratedBox>(
                    find
                        .ancestor(
                          of: find.text('修改输入'),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      final titleRadius = titleDecoration.borderRadius! as BorderRadius;
      expect(titleRadius.topLeft.x, greaterThan(titleRadius.bottomLeft.x));
      expect(titleDecoration.color!.a, lessThan(.07));
      final editClose = find.byTooltip('取消修改输入');
      final closeDisc =
          tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: editClose,
                          matching: find.byType(DecoratedBox),
                        )
                        .last,
                  )
                  .decoration
              as BoxDecoration;
      expect(closeDisc.shape, BoxShape.circle);
      expect(tester.widget<EditableText>(field).controller.text, '原输入');
      expect(tester.element(field), same(editor));
      expect(find.byTooltip('移除 原图.png'), findsOneWidget);
      expectAttachmentAtStart('原图.png');
      await tester.tap(editClose);
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).width, restingWidth);
      expect(tester.widget<EditableText>(field).controller.text, '未发送草稿');
      expect(state.savedEdit, isNull);

      await tester.tap(find.text('原输入'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移除 原图.png'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加附件'));
      await tester.pumpAndSettle();
      expect(find.text('拍摄'), findsOneWidget);
      expect(find.text('文件'), findsOneWidget);
      expect(find.text('录制视频'), findsNothing);
      await tester.tap(find.text('照片'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('移除 新图.png'), findsOneWidget);
      expectAttachmentAtStart('新图.png');
      await tester.enterText(field, '修改后的输入');
      await tester.tap(find.bySemanticsLabel('发送修改'));
      await tester.pumpAndSettle();
      expect(state.savedEdit?.$1, '修改后的输入');
      expect(state.savedEdit?.$2, ['新图.png']);
      expect(find.text('修改输入'), findsNothing);
      expect(tester.element(field), same(editor));
      expect(tester.widget<EditableText>(field).controller.text, '未发送草稿');
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse);

      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('发送消息'), findsNothing);
      await tester.tap(find.bySemanticsLabel('添加附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('照片'));
      await tester.pumpAndSettle();
      expect(find.text('修改输入'), findsNothing);
      expect(tester.getSize(panel).width, expandedWidth);
      expectAttachmentAtStart('新图.png');
      expect(find.bySemanticsLabel('发送消息'), findsOneWidget);
      await tester.enterText(field, '未发送的带图文字');
      await tester.longPress(find.text('原输入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('引用'));
      await tester.pumpAndSettle();
      expect(tester.element(field), same(editor));
      expect(tester.widget<EditableText>(field).controller.text, '未发送的带图文字');
      expect(find.byTooltip('取消引用'), findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.byType(MessageQuoteStrip)),
        findsOneWidget,
      );
      expect(find.text('自己：原输入', findRichText: true), findsOneWidget);
      expect(tester.getSize(find.byType(MessageQuoteStrip)).height, 41);
      await tester.tap(find.bySemanticsLabel('发送消息'));
      await tester.pumpAndSettle();
      expect(tester.element(field), same(editor));
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse);
      expect(find.byTooltip('移除 新图.png'), findsNothing);
      expect(state.sentText, '> 回复「自己」：原输入\n\n未发送的带图文字');
      expect(find.byTooltip('取消引用'), findsNothing);
      state.attachmentSend.complete(false);
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).controller.text, '未发送的带图文字');
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expectAttachmentAtStart('新图.png');
      await tester.tap(find.byTooltip('取消引用'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('取消引用'), findsNothing);
      await tester.tap(find.byTooltip('移除 新图.png'));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).width, restingWidth);
    },
  );

  test('message times use local calendar days and a five minute threshold', () {
    final now = DateTime(2026, 12, 10, 21);
    expect(
      formatMessageTime(DateTime(2026, 12, 10, 9, 3, 9), now: now),
      '09:03',
    );
    expect(
      formatMessageTime(DateTime(2026, 12, 9, 21, 7), now: now),
      '12月9日 21:07',
    );
    expect(
      formatMessageTime(DateTime(2026, 12, 8, 12, 20), now: now),
      '12月8日 12:20',
    );
    expect(
      formatMessageTime(DateTime(2026, 11, 28, 12, 20), now: now),
      '11月28日 12:20',
    );
    expect(
      formatMessageTime(DateTime(2025, 11, 28, 12, 20), now: now),
      '2025年11月28日 12:20',
    );
    final first = DateTime(2026, 12, 9, 23, 57);
    expect(
      formatMessageTime(DateTime(2025, 12, 31, 23, 57), now: DateTime(2026)),
      '2025年12月31日 23:57',
    );
    expect(startsMessageTimeGroup(first, null), isFalse);
    expect(
      startsMessageTimeGroup(
        first.add(const Duration(minutes: 2, seconds: 59)),
        first,
      ),
      isFalse,
    );
    expect(
      startsMessageTimeGroup(first.add(const Duration(minutes: 3)), first),
      isTrue,
    );
    final morning = DateTime(2026, 12, 10, 9);
    expect(
      startsMessageTimeGroup(
        morning.add(const Duration(minutes: 4, seconds: 59)),
        morning,
      ),
      isFalse,
    );
    expect(
      startsMessageTimeGroup(morning.add(const Duration(minutes: 5)), morning),
      isTrue,
    );
    for (final mode in MessageTimeMode.values) {
      final display = ChatDisplay(timeMode: mode);
      expect(ChatDisplay.restore(display.encode()), display);
    }
  });

  testWidgets('smart time stays in the timeline when tapping message bubbles', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(382, 812);
    addTearDown(tester.view.reset);
    final chat = DshChat(_UnusedRemote(), 'timed');
    chat.messageActions.value = true;
    final mode = ValueNotifier(MessageTimeMode.smart);
    addTearDown(chat.dispose);
    addTearDown(mode.dispose);

    final date = DateTime.now();
    final day = DateTime(date.year, date.month, date.day, 9, 10);
    DshJson row(
      String id,
      String text,
      int minute, {
      bool assistant = false,
      bool live = false,
    }) => {
      'node': {
        'key': id,
        'kind': assistant ? 'assistant-step' : 'user',
        'visibility': 'visible',
        'data': {
          'time': day.add(Duration(minutes: minute)).millisecondsSinceEpoch,
          if (assistant) 'status': live ? 'running' : 'settled',
          if (!assistant) 'seq': minute,
          (assistant ? 'blocks' : 'content'): [
            {'type': 'text', 'text': text},
          ],
        },
      },
    };
    chat.nodes.apply({
      'cursor': {'epoch': 'timed', 'version': 1},
      'snapshot': {
        'order': ['one', 'reply', 'two', 'live'],
        'facts': <String, Object?>{},
        'nodes': [
          row('one', '第一条消息', 0),
          row('reply', '两分钟内的回复', 2, assistant: true),
          row('two', '后来的一条', 8),
          row('live', '流式 0', 13, assistant: true, live: true),
        ],
      },
    });
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: mode,
              builder: (_, value, _) => DshTimeline(
                chat: chat,
                display: ChatDisplay(timeMode: value),
                onEdit: (_, _) {},
              ),
            ),
          ),
        ),
      ),
    );
    final anchors = find.byKey(const ValueKey('message-time-anchor'));
    final exact = find.byKey(const ValueKey('message-time-exact'));
    final inline = find.byKey(const ValueKey('message-time-heading'));
    final history = tester.element(find.text('第一条消息'));
    final active = tester.element(find.byType(DshTimeline));
    expect(anchors, findsNWidgets(2));
    expect(exact, findsNothing);
    expect(inline, findsNothing);
    expect(tester.getCenter(anchors.first).dx, 191);
    final anchorPosition = tester.getTopLeft(anchors.first);

    var anchorChanges = 0;
    chat.nodes.timeAnchor('one').addListener(() => anchorChanges++);
    chat.nodes.timeAnchor('reply').addListener(() => anchorChanges++);
    chat.nodes.timeAnchor('two').addListener(() => anchorChanges++);
    chat.nodes.timeAnchor('live').addListener(() => anchorChanges++);
    var clockChanges = 0;
    chat.nodes.messageClock('live').addListener(() => clockChanges++);
    for (var n = 1; n <= 6; n++) {
      chat.nodes.apply({
        'cursor': {'epoch': 'timed', 'version': n + 1},
        'changes': [
          {
            'version': n + 1,
            'removed': [],
            'upserts': [row('live', '流式 $n', 13, assistant: true, live: true)],
          },
        ],
      });
      await tester.pump();
    }
    expect(anchorChanges, 0);
    expect(tester.element(find.text('第一条消息')), same(history));

    var rebuilds = 0;
    final oldDebug = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      oldDebug?.call(element, builtOnce);
      if (identical(element, active) || element.widget is MessageFrame)
        rebuilds++;
    };
    try {
      for (final text in ['后来的一条', '第一条消息', '两分钟内的回复']) {
        final bubble = find.text(text);
        final position = tester.getTopLeft(bubble);
        await tester.tap(bubble);
        await tester.pumpAndSettle();
        expect(exact, findsNothing);
        expect(anchors, findsNWidgets(2));
        expect(tester.getTopLeft(anchors.first), anchorPosition);
        expect(tester.getTopLeft(bubble), position);
      }
    } finally {
      debugOnRebuildDirtyWidget = oldDebug;
    }
    expect(rebuilds, 0);

    await tester.longPress(find.text('后来的一条'));
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsOneWidget);
    expect(exact, findsNothing);
    await tester.tapAt(const Offset(8, 4));
    await tester.pumpAndSettle();

    final streamedBody = tester.element(
      find
          .ancestor(of: find.text('流式 6'), matching: find.byType(Builder))
          .first,
    );
    chat.nodes.apply({
      'cursor': {'epoch': 'timed', 'version': 8},
      'changes': [
        {
          'version': 8,
          'removed': [],
          'upserts': [row('live', '完成', 21, assistant: true)],
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(anchors, findsNWidgets(2));
    expect(anchorChanges, 0);
    expect(
      chat.nodes.row('live').value!.messageTime,
      day.add(const Duration(minutes: 13)).toUtc(),
    );
    expect(
      tester.element(
        find
            .ancestor(of: find.text('完成'), matching: find.byType(Builder))
            .first,
      ),
      same(streamedBody),
    );

    expect(clockChanges, 0);
    mode.value = MessageTimeMode.inline;
    await tester.pumpAndSettle();
    expect(anchors, findsNothing);
    for (final minutes in [0, 2, 8, 13]) {
      expect(
        find.text(formatAssistantTime(day.add(Duration(minutes: minutes)))),
        findsOneWidget,
      );
    }
    expect(inline, findsNWidgets(4));
    mode.value = MessageTimeMode.off;
    await tester.pumpAndSettle();
    expect(anchors, findsNothing);
    expect(exact, findsNothing);
    expect(inline, findsNothing);
  });

  testWidgets(
    'assistant and user bubbles share a width limit with or without portraits',
    (tester) async {
      for (final portraits in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: Column(
                  children: [
                    for (final user in [true, false])
                      MessageFrame(
                        key: ValueKey(user),
                        display: ChatDisplay(showAvatars: portraits),
                        role: previewRole,
                        user: user,
                        process: user ? null : const Text('已思考 1.0s'),
                        body: Text('这是一条需要换行的消息。' * 4),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        for (final user in [true, false]) {
          final frame = find.byKey(ValueKey(user));
          final bounds = tester.getRect(frame);
          final bubble = tester.getRect(
            find.descendant(
              of: frame,
              matching: find.byKey(const ValueKey('message-bubble-content')),
            ),
          );
          expect(bubble.width, closeTo(bounds.width * .84, .01));
          expect(
            user ? bounds.right - bubble.right : bubble.left - bounds.left,
            closeTo(0, .01),
          );
        }
      }
    },
  );

  testWidgets(
    'social bubbles reserve the opposite avatar gutter at both sizes',
    (tester) async {
      final display = ValueNotifier(
        const ChatDisplay(social: true, showAvatars: true),
      );
      addTearDown(display.dispose);
      const text = '一条足够长的消息，用来验证两个方向的气泡都不会占到对侧头像列。';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 320,
                child: ValueListenableBuilder(
                  valueListenable: display,
                  builder: (_, value, _) => Column(
                    children: [
                      for (final user in [true, false])
                        MessageFrame(
                          key: ValueKey(user),
                          display: value,
                          role: previewRole,
                          user: user,
                          body: Text(text * 4),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (final avatarSize in [28.0, 52.0]) {
        display.value = display.value.copyWith(avatarSize: avatarSize);
        await tester.pump();
        for (final user in [true, false]) {
          final frame = find.byKey(ValueKey(user));
          final avatar = find.descendant(
            of: frame,
            matching: find.byType(RoleAvatar),
          );
          final bubble = find.descendant(
            of: frame,
            matching: find.byType(InkWell),
          );
          final bounds = tester.getRect(frame);
          final content = tester.getRect(bubble);
          final art = tester.getRect(avatar);
          expect(tester.widget<RoleAvatar>(avatar).showBorder, isFalse);
          expect(content.top, art.top);
          if (user) {
            expect(content.left - bounds.left, closeTo(avatarSize + 8, .01));
            expect(art.left - content.right, closeTo(8, .01));
          } else {
            expect(bounds.right - content.right, closeTo(avatarSize + 8, .01));
            expect(content.left - art.right, closeTo(8, .01));
          }
        }
      }
    },
  );

  testWidgets(
    'regenerating the first turn keeps the greeting and input fixed',
    (tester) async {
      const greeting = '你好，我是 Relink。今天想一起做点什么？';
      const text = '你好';
      DshChatRow? retried;
      DshJson user(String key) => _replayNode(key, 'user', {
        'turn': 1,
        'seq': 1,
        'source': {'kind': 'user', 'rpcId': key},
        'content': [
          {'type': 'text', 'text': text},
        ],
      });
      void complete(DshChat chat, String key, String answer) {
        chat.messageActions.value = true;
        final inherited = chat.replacedInput != null;
        _replaySnapshot(
          chat,
          [if (inherited) 'history', key, 'process', 'answer', 'tail'],
          [
            if (inherited) _replayNode('history', 'inherited-history', {}),
            user(key),
            _replayNode('process', 'turn-process', {'turn': 1}),
            _replayReply('answer', answer, live: false),
            {
              'node': {
                'key': 'tail',
                'kind': 'turn-tail',
                'visibility': 'visible',
                'groupTree': 'turn',
                'data': {'turn': 1, 'seq': 4},
              },
            },
          ],
        );
      }

      Widget frame(DshChat chat, {bool active = false, String? retry}) =>
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: chat,
                  layout: ReplyMode.assistant,
                  opening: greeting,
                  onRetry: (row) => retried = row,
                  readingInset: 140,
                  showNewTurn: active,
                  retryingTurn: retry,
                ),
              ),
            ),
          );

      var chat = DshChat(_UnusedRemote(), 'original');
      addTearDown(chat.dispose);
      complete(chat, 'input', '第一轮回答');
      await tester.pumpWidget(frame(chat));
      await tester.pumpAndSettle();
      final opening = find.byKey(const ValueKey('role-opening'));
      final input = find.text(text);
      final coords = (tester.getRect(opening), tester.getRect(input));
      final elements = (tester.element(opening), tester.element(input));
      void fixed() {
        expect((tester.getRect(opening), tester.getRect(input)), coords);
        expect((tester.element(opening), tester.element(input)), elements);
      }

      var key = 'input';
      for (var i = 0; i < 2; i++) {
        retried = null;
        final retry = find.byWidgetPredicate(
          (w) => w is RoundAction && w.label == '重新生成' && w.onTap != null,
        );
        expect(retry, findsOneWidget);
        await tester.tap(retry);
        await tester.pump();
        expect(retried?.key, key);
        await tester.pumpWidget(
          frame(chat, retry: chat.timelineInputKey(retried!)),
        );
        expect(find.byType(ReplyWaiting), findsOneWidget);
        fixed();
        final next = DshChat(_UnusedRemote(), 'branch-$i');
        addTearDown(next.dispose);
        final updated = 'replacement-$i';
        _replaySnapshot(
          next,
          ['history', updated, 'process'],
          [
            _replayNode('history', 'inherited-history', {}),
            user(updated),
            _replayNode('process', 'turn-process', {'turn': 1}),
          ],
        );
        next.retainInputIdentity(
          next.nodes.row(updated).value!,
          chat,
          chat.nodes.row(key).value!,
        );
        await tester.pumpWidget(frame(next, active: true));
        fixed();
        for (var tick = 0; tick < 6; tick++) {
          await tester.pump(const Duration(milliseconds: 16));
          fixed();
        }
        _replayAppend(next, 'answer', '重新生成$i', live: true);
        await tester.pump();
        fixed();
        complete(next, updated, '重新生成$i');
        await tester.pumpWidget(frame(next));
        await tester.pumpAndSettle();
        fixed();
        chat = next;
        key = updated;
      }
    },
  );

  testWidgets(
    'regeneration keeps the input mounted through the branch handoff',
    (tester) async {
      final original = DshChat(_UnusedRemote(), 'original');
      final branch = DshChat(_UnusedRemote(), 'branch');
      addTearDown(original.dispose);
      addTearDown(branch.dispose);
      const text = 'Keep this input';
      DshJson user(String key, String request) => {
        'node': {
          'key': key,
          'kind': 'user',
          'visibility': 'visible',
          'data': {
            'source': {'kind': 'user', 'rpcId': request},
            'content': [
              {'type': 'text', 'text': text},
            ],
          },
        },
      };

      original.nodes.apply({
        'cursor': {'epoch': 'original', 'version': 1},
        'snapshot': {
          'order': ['original-user'],
          'nodes': [user('original-user', 'original-request')],
        },
      });
      Widget frame(DshChat chat) => ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DshTimeline(chat: chat, showNewTurn: chat == branch),
          ),
        ),
      );
      await tester.pumpWidget(frame(original));
      final bubble = find.text(text);
      final before = tester.getTopLeft(bubble);
      final element = tester.element(bubble);

      final accepted = branch.waitForInput('retry-request');
      var ready = false;
      final observed = accepted.whenComplete(() => ready = true);
      branch.nodes.apply({
        'cursor': {'epoch': 'branch', 'version': 1},
        'snapshot': {
          'order': ['older-user'],
          'nodes': [user('older-user', 'earlier-request')],
          'facts': {
            'openState': 'open',
            'pendingSubmissions': [
              {
                'requestId': 'retry-request',
                'text': text,
                'placement': 'transcript',
              },
            ],
          },
        },
      });
      for (var frameNumber = 0; frameNumber < 4; frameNumber++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(ready, isFalse);
        expect(bubble, findsOneWidget);
        expect(tester.element(bubble), same(element));
        expect(tester.getTopLeft(bubble), before);
      }
      branch.nodes.apply({
        'cursor': {'epoch': 'branch', 'version': 2},
        'changes': [
          {
            'version': 2,
            'order': ['branch-user'],
            'removed': ['older-user'],
            'upserts': [user('branch-user', 'retry-request')],
            'facts': {'openState': 'open'},
          },
        ],
      });
      branch.retainInputIdentity(
        await observed,
        original,
        original.nodes.row('original-user').value!,
      );
      await tester.pumpWidget(frame(branch));
      expect(bubble, findsOneWidget);
      expect(tester.element(bubble), same(element));
      expect(tester.getTopLeft(bubble), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final social in [false, true]) {
    testWidgets(
      'waiting replaces the whole reply and hands off to live text (social $social)',
      (tester) async {
        final original = DshChat(_UnusedRemote(), 'before');
        final branch = DshChat(_UnusedRemote(), 'after');
        addTearDown(original.dispose);
        addTearDown(branch.dispose);
        Widget frame(
          DshChat chat, {
          required bool generating,
          String? retryingTurn,
        }) => ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                showNewTurn: generating,
                retryingTurn: retryingTurn,
                display: ChatDisplay(
                  social: social,
                  names: true,
                  showAvatars: true,
                ),
              ),
            ),
          ),
        );
        _replaySnapshot(original, ['input'], [_replayUser('input', '原始输入')]);
        await tester.pumpWidget(frame(original, generating: true));
        final dots = find.byType(ReplyWaiting);
        final name = find.text(previewRole.name);
        final avatar = find.descendant(
          of: find.byKey(const ValueKey('reply-heading:input')),
          matching: find.byType(RoleAvatar),
        );
        expect(dots, findsOneWidget);
        expect(name, findsNothing);
        expect(avatar, findsNothing);
        final inputPosition = tester.getTopLeft(find.text('原始输入'));
        final paint = find.descendant(
          of: dots,
          matching: find.byType(CustomPaint),
        );
        final painter = tester.widget<CustomPaint>(paint).painter;
        final dotsElement = tester.element(dots);
        final dotPosition = tester.getCenter(paint);
        await tester.pump(const Duration(milliseconds: 110));
        expect(tester.widget<CustomPaint>(paint).painter, same(painter));
        original.nodes.apply({
          'cursor': {'epoch': original.sessionId, 'version': 2},
          'changes': [
            {
              'version': 2,
              'order': ['input', 'process'],
              'flow': [
                {'kind': 'node', 'key': 'input'},
                {'kind': 'node', 'key': 'process'},
              ],
              'removed': [],
              'upserts': [
                _replayNode('process', 'turn-process', {'turn': 1}),
              ],
            },
          ],
        });
        await tester.pump();
        final bubble = find.byKey(const ValueKey('dsh-assistant-turn:1:0'));
        expect(tester.getSize(bubble).height, 0);
        expect(tester.element(dots), same(dotsElement));
        expect(avatar, findsNothing);
        expect(name, findsNothing);
        _replayAppend(original, 'previous', '', live: true);
        await tester.pump();
        expect(tester.getSize(bubble).height, 0);
        expect(tester.element(dots), same(dotsElement));
        expect(avatar, findsNothing);
        expect(name, findsNothing);
        _replayAppend(original, 'previous', '原回复');
        await tester.pump();
        expect(dots, findsNothing);
        expect(name, findsOneWidget);
        expect(tester.getSize(bubble).height, greaterThan(0));
        await tester.pumpWidget(frame(original, generating: false));
        final avatarPosition = tester.getTopLeft(avatar);
        expect(tester.getCenter(avatar).dy, closeTo(dotPosition.dy, .01));
        expect(avatarPosition.dx, closeTo(dotPosition.dx - 13.5, .01));
        expect(find.text('原回复'), findsOneWidget);
        final originalElement = tester.element(find.text('原始输入'));
        final old = find.text('原回复');

        await tester.pumpWidget(
          frame(original, generating: false, retryingTurn: 'input'),
        );
        expect(old, findsNothing);
        expect(name, findsNothing);
        expect(avatar, findsNothing);
        expect(dots, findsOneWidget);
        expect(tester.getCenter(paint), dotPosition);
        expect(tester.element(find.text('原始输入')), same(originalElement));

        await tester.pumpWidget(frame(original, generating: false));
        expect(old, findsOneWidget);
        expect(dots, findsNothing);

        await tester.pumpWidget(
          frame(original, generating: false, retryingTurn: 'input'),
        );
        final waitingElement = tester.element(dots);
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(old, findsNothing);
          expect(tester.element(dots), same(waitingElement));
        }

        final revised = social ? '原始输入' : '修改输入';
        _replaySnapshot(branch, ['edited'], [_replayUser('edited', revised)]);
        branch.retainInputIdentity(
          branch.nodes.row('edited').value!,
          original,
          original.nodes.row('input').value!,
        );
        if (social) {
          _replayAppend(branch, 'replacement', '新回', live: true);
          _replayAppend(branch, 'replacement', '新回复', live: true);
        }
        await tester.pumpWidget(frame(branch, generating: true));
        expect(old, findsNothing);
        expect(tester.getTopLeft(find.text(revised)), inputPosition);
        expect(tester.element(find.text(revised)), same(originalElement));
        if (!social) {
          expect(tester.element(dots), same(waitingElement));
          expect(avatar, findsNothing);
          expect(name, findsNothing);
          expect(tester.getCenter(paint), dotPosition);
          _replayAppend(branch, 'replacement', '新回复', live: true);
          await tester.pump();
        }
        final stream = find.byType(StreamingReplyText);
        expect(dots, findsNothing);
        expect(tester.getSize(stream).height, social ? greaterThan(0) : 0);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final streamElement = tester.element(stream);
        expect(tester.getSize(stream).height, greaterThan(0));
        expect(branch.nodes.row('replacement').value!.live, isTrue);
        expect(dots, findsNothing);
        expect(find.text('原回复'), findsNothing);
        expect(find.text('新回复', findRichText: true), findsOneWidget);
        expect(name, findsOneWidget);
        expect(tester.getTopLeft(avatar), avatarPosition);
        await tester.pump(const Duration(seconds: 2));
        expect(tester.getSize(stream).height, greaterThan(0));
        _replayAppend(branch, 'replacement', '新回复分批出现', live: true);
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.element(stream), same(streamElement));
        expect(find.text('新回复分批出现', findRichText: true), findsOneWidget);
        _replayAppend(branch, 'replacement', '新回复分批出现');
        await tester.pumpWidget(frame(branch, generating: false));
        await tester.pumpAndSettle();
      },
    );
  }

  for (final history in [1, 12, 48]) {
    testWidgets('reenter a running DSH reply after $history inputs', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final chat = DshChat(_UnusedRemote(), 'running');
      addTearDown(chat.dispose);
      final keys = [for (var i = 0; i < history; i++) 'user-$i'];
      final route = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(navigatorKey: route, home: const SizedBox()),
        ),
      );
      void enter() => route.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: DshTimeline(
              key: PageStorageKey(chat.sessionId),
              chat: chat,
              layout: ReplyMode.assistant,
              readingInset: 134,
              showNewTurn: true,
              bottomGap: chatMessageBottomGap,
            ),
          ),
        ),
      );
      String text(int lines) =>
          List.generate(lines, (i) => '第 $i 行，窗外一直下着雨。').join('\n');

      _replaySnapshot(chat, keys, [
        for (final (i, key) in keys.indexed)
          _replayUser(key, i < 12 ? '写一篇长文 $i' : text(i % 7 == 0 ? 28 : 3)),
      ]);
      void send(int n) => _replayAppend(chat, 'reply', text(n), live: true);
      enter();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      send(1);
      await tester.pump();
      send(35);
      await tester.pump(const Duration(milliseconds: 200));
      route.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.byType(DshTimeline), findsNothing);
      send(120);
      var builtMessages = 0;
      final previousBuild = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is MessageFrame) builtMessages++;
      };
      try {
        enter();
        await tester.pump();
      } finally {
        debugOnRebuildDirtyWidget = previousBuild;
      }
      expect(
        builtMessages,
        lessThan(12),
        reason: 'Only build near the active turn',
      );
      final position = tester
          .widget<CustomScrollView>(
            find.byType(CustomScrollView, skipOffstage: false),
          )
          .controller!
          .position;
      final landing = position.pixels;
      expect(position.extentAfter, lessThanOrEqualTo(.5));
      for (final ms in [16, 400, 16, 16]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(position.pixels, closeTo(landing, .5));
        expect(position.extentAfter, lessThanOrEqualTo(.5));
        expect(find.byType(StreamingReplyText), findsOneWidget);
      }
      final scroll = find.byType(CustomScrollView);
      final initialView = tester.widget(scroll);
      for (final lines in [123, 126, 129]) {
        send(lines);
        await tester.pump(const Duration(milliseconds: 16));
        expect(position.extentAfter, lessThanOrEqualTo(.5));
        expect(tester.widget(scroll), same(initialView));
      }
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(landing));
      expect(position.extentAfter, lessThanOrEqualTo(.5));
      position.jumpTo(position.pixels - 360);
      await tester.pumpAndSettle();
      final reading = position.pixels;
      send(135);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(reading, .5));
      final reply = find.byType(StreamingReplyText);
      final top = tester.getTopLeft(reply).dy;
      route.currentState!.pop();
      await tester.pumpAndSettle();
      send(150);
      enter();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(reply).dy, closeTo(top, .5));
      send(156);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(reply).dy, closeTo(top, .5));
      final restored = tester.widget<CustomScrollView>(scroll).controller!;
      restored.jumpTo(restored.position.maxScrollExtent - 20);
      await tester.pumpAndSettle();
      route.currentState!.pop();
      await tester.pumpAndSettle();
      send(160);
      enter();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CustomScrollView>(scroll)
            .controller!
            .position
            .extentAfter,
        lessThanOrEqualTo(.5),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'a DSH history with uneven message heights is at the tail on its first paint',
    (tester) async {
      final official = DshChat(_UnusedRemote(), 'variable-history');
      addTearDown(official.dispose);

      final keys = [for (var i = 0; i < 48; i++) 'message-$i'];
      official.nodes.apply({
        'cursor': {'epoch': 'variable', 'version': 1},
        'snapshot': {
          'order': keys,
          'nodes': [
            for (final (i, key) in keys.indexed)
              {
                'node': {
                  'key': key,
                  'kind': 'user',
                  'visibility': 'visible',
                  'data': {
                    'content': [
                      {
                        'type': 'text',
                        'text': i == keys.length - 1
                            ? 'End of transcript'
                            : i < 12
                            ? 'Short record $i'
                            : List.filled(
                                i % 7 == 0 ? 28 : 3,
                                'Record $i',
                              ).join('\n'),
                      },
                    ],
                  },
                },
              },
          ],
        },
      });
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: DshTimeline(chat: official, readingInset: 72)),
          ),
        ),
      );
      final end = find.text('End of transcript').hitTestable();
      expect(end, findsOneWidget);
      final position = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!
          .position;
      expect(position.pixels, closeTo(position.maxScrollExtent, .5));
      final initial = tester.getTopLeft(end);
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getTopLeft(end), initial);
        expect(position.pixels, closeTo(position.maxScrollExtent, .5));
      }
      for (final mode in ReplyMode.values) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: official,
                  layout: mode,
                  readingInset: 72,
                  bottomGap: chatMessageBottomGap,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final last = find.ancestor(
          of: end,
          matching: find.byType(MessageFrame),
        );
        expect(
          tester.getBottomLeft(find.byType(CustomScrollView)).dy -
              tester.getBottomLeft(last).dy,
          26,
          reason: mode.name,
        );
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'opening a DSH conversation never paints its plain-text summary as history',
    (tester) async {
      const raw = '## 已排版的标题\n\n`inline code`';
      final state = _ConnectingChatState(raw);
      final official = DshChat(_UnusedRemote(), 'session');
      addTearDown(state.dispose);
      addTearDown(official.dispose);
      await tester.pumpWidget(RelinkApp(chat: state, version: 'test'));
      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();

      final timeline = find.byType(DshTimeline);
      final viewport = tester.state(timeline);
      expect(find.text(raw), findsNothing);
      expect(find.byType(DshMarkdown), findsNothing);

      state.attach(official);
      await tester.pump();
      expect(tester.state(timeline), same(viewport));
      expect(find.text(raw), findsNothing);

      official.nodes.apply({
        'cursor': {'epoch': 'session', 'version': 1},
        'snapshot': {
          'order': ['answer'],
          'nodes': [
            {
              'node': {
                'key': 'answer',
                'kind': 'assistant-step',
                'visibility': 'visible',
                'data': {
                  'status': 'complete',
                  'blocks': [
                    {'kind': 'text', 'text': raw},
                  ],
                },
              },
            },
          ],
          'markdown': {
            'answer': [
              {
                'index': 0,
                'retain': 0,
                'blocks': [
                  {
                    'key': 0,
                    'type': 'heading',
                    'depth': 2,
                    'children': [
                      {'type': 'text', 'value': '已排版的标题'},
                    ],
                  },
                  {
                    'key': 8,
                    'type': 'paragraph',
                    'children': [
                      {'type': 'inlineCode', 'value': 'inline code'},
                    ],
                  },
                ],
              },
            ],
          },
        },
      });
      await tester.pumpAndSettle();
      expect(tester.state(timeline), same(viewport));
      expect(find.byType(DshMarkdown), findsOneWidget);
      expect(find.text('已排版的标题', findRichText: true), findsOneWidget);
      expect(find.text(raw), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('rapid steering keeps separate pending bubbles during startup', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: null,
              initialInput: (id: 'start', text: '第一句', time: null),
              showNewTurn: true,
              companionMessages: [
                Message('start', '第一句', user: true, pending: true),
                Message('next', '第二句', user: true, pending: true),
                Message('last', '第三句', user: true, pending: true),
              ],
            ),
          ),
        ),
      ),
    );
    for (final id in ['start', 'next', 'last']) {
      expect(find.byKey(ValueKey('echo:$id')), findsOneWidget);
    }
    for (final text in ['第一句', '第二句', '第三句']) {
      expect(find.text(text), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final greeting in [null, '你好，我是 Relink。']) {
    testWidgets(
      'a new DSH input stays in one viewport while its session opens $greeting',
      (tester) async {
        final chat = DshChat(_UnusedRemote(), 'new');
        addTearDown(chat.dispose);
        final first = (
          id: 'local',
          text: '新会话第一条',
          time: DateTime(2026, 12, 9, 10),
        );
        final time = first.time.millisecondsSinceEpoch;

        Widget frame(DshChat? official) => ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: official,
                opening: greeting,
                initialInput: first,
                showNewTurn: true,
                readingInset: 72,
                display: const ChatDisplay(social: true, showAvatars: true),
              ),
            ),
          ),
        );

        await tester.pumpWidget(frame(null));
        final bubble = find.text(first.text);
        Offset position() => tester.getTopLeft(bubble);
        ScrollPosition scroll() => tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!
            .position;
        final avatar = find.descendant(
          of: find.byWidgetPredicate(
            (widget) => widget is MessageFrame && widget.user,
          ),
          matching: find.byType(RoleAvatar),
        );
        final anchors = find.byKey(const ValueKey('message-time-anchor'));
        final opening = find.byKey(const ValueKey('role-opening'));
        final top = greeting == null ? null : tester.getTopLeft(opening);
        final before = position();
        final avatarBefore = tester.getTopLeft(avatar);
        final viewport = scroll();
        await tester.pumpWidget(frame(chat));
        expect(scroll(), same(viewport));
        expect(position(), before);
        expect(tester.getTopLeft(avatar), avatarBefore);
        expect(anchors, findsNothing);

        chat.nodes.apply({
          'cursor': {'epoch': 'new', 'version': 1},
          'snapshot': {
            'order': ['process'],
            'nodes': [
              {
                'node': {
                  'key': 'process',
                  'kind': 'turn-process',
                  'visibility': 'visible',
                  'data': <String, Object?>{},
                },
              },
            ],
            'facts': {
              'pendingSubmissions': [
                {
                  'requestId': 'host',
                  'text': first.text,
                  'time': time,
                  'placement': 'transcript',
                },
              ],
            },
          },
        });
        await tester.pump();
        expect(bubble, findsOneWidget);
        expect(position(), before);
        expect(tester.getTopLeft(avatar), avatarBefore);
        expect(anchors, findsNothing);
        chat.nodes.apply({
          'cursor': {'epoch': 'new', 'version': 2},
          'changes': [
            {
              'version': 2,
              'order': ['saved', 'process'],
              'removed': [],
              'upserts': [
                {
                  'node': {
                    'key': 'saved',
                    'kind': 'user',
                    'visibility': 'visible',
                    'data': {
                      'source': {'kind': 'user', 'rpcId': 'host'},
                      'time': time,
                      'content': [
                        {'type': 'text', 'text': first.text},
                      ],
                    },
                  },
                },
              ],
            },
          ],
        });
        await tester.pump();
        expect(bubble, findsOneWidget);
        expect(scroll(), same(viewport));
        expect(position(), before);
        expect(tester.getTopLeft(avatar), avatarBefore);
        expect(anchors, findsNothing);

        expect(chat.nodes.historyAnchor, 'saved');
        if (top != null) expect(tester.getTopLeft(opening), top);
        final answer = {
          'key': 'answer',
          'kind': 'assistant-step',
          'visibility': 'visible',
        };
        chat.nodes.apply({
          'cursor': {'epoch': 'new', 'version': 3},
          'changes': [
            {
              'version': 3,
              'order': ['saved', 'process', 'answer'],
              'removed': [],
              'upserts': [
                {
                  'node': {
                    ...answer,
                    'data': {
                      'status': 'running',
                      'blocks': [
                        {'kind': 'reasoning', 'text': '模型正在推理'},
                      ],
                    },
                  },
                },
              ],
            },
          ],
        });
        await tester.pump(const Duration(milliseconds: 200));
        expect(chat.nodes.firstReplyVisible.value, isFalse);
        expect(position(), before);
        expect(tester.getTopLeft(avatar), avatarBefore);
        expect(anchors, findsNothing);

        final paragraph = List.filled(80, '后续正文逐段出现').join('\n');
        chat.nodes.apply({
          'cursor': {'epoch': 'new', 'version': 4},
          'changes': [
            {
              'version': 4,
              'removed': [],
              'upserts': [
                {
                  'node': {
                    ...answer,
                    'data': {
                      'status': 'running',
                      'blocks': [
                        {'kind': 'text', 'text': paragraph},
                      ],
                    },
                  },
                },
              ],
            },
          ],
        });
        await tester.pumpAndSettle();
        expect(chat.nodes.firstReplyVisible.value, isTrue);
        expect(scroll().pixels, greaterThan(0));
        expect(scroll().pixels, scroll().maxScrollExtent);
        expect(find.bySemanticsLabel('跳到最新消息'), findsNothing);
      },
    );
  }

  testWidgets(
    'stopped toolbar survives cold attach, next stream and long press',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'stop');
      addTearDown(chat.dispose);
      final spec = {'turn': 1, 'inlineReasoning': true};
      DshJson stopped(String key, String kind, String tree, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'data': data,
          'groupTree': tree,
          'location': {
            'turn': {
              'turn': 1,
              'status': 'closed',
              'start': {'time': 1000},
              'end': {
                'time': 1600,
                'data': {
                  'reason': {'kind': 'aborted'},
                },
              },
            },
          },
        },
        if (kind == 'turn-process')
          'process': {'spec': spec, 'turnClosed': true},
      };
      final rows = [
        stopped('u', 'user', 'exchange', {
          'seq': 1,
          'source': {'kind': 'user', 'rpcId': 'u'},
          'content': [
            {'type': 'text', 'text': '你好'},
          ],
        }),
        stopped('process', 'turn-process', 'turn', spec),
        stopped('tail', 'turn-tail', 'turn', {'turn': 1, 'seq': 4}),
      ];
      _replaySnapshot(chat, ['u', 'process', 'tail'], rows);
      final calls = <String>[];
      Future<void> show({
        bool cold = false,
        bool busy = false,
        bool deleted = false,
      }) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: cold ? null : chat,
                  coldHistory: cold ? chat.nodes : null,
                  layout: ReplyMode.assistant,
                  replyBusy: busy,
                  companionMessages: [
                    Message(
                      'u',
                      '',
                      user: true,
                      inputPart: 0,
                      stoppedReplyDeleted: deleted,
                    ),
                  ],
                  onRetry: (input) => calls.add('retry:${input.key}'),
                  replyMenu: (input, _) => ReplyMenu((action, text, _) async {
                    calls.add('${action.name}:${input.key}:$text');
                  }),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final buttons = find.descendant(
        of: find.byType(MessageReplyActions),
        matching: find.byType(RoundAction),
      );
      List<bool> enabled() => tester
          .widgetList<RoundAction>(buttons)
          .map((b) => b.onTap != null)
          .toList();
      await show(cold: true);
      expect(enabled(), [false, false, false]);
      final positions = buttons
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget)))
          .toList();
      chat.messageActions.value = true;
      await show();
      expect(enabled(), [false, true, true]);
      expect(
        buttons.evaluate().map((e) => tester.getRect(find.byWidget(e.widget))),
        positions,
      );
      final summary = find.byKey(
        const ValueKey('dsh-assistant-process-disclosure'),
      );
      await tester.tap(buttons.at(1));
      await tester.pumpAndSettle();
      expect(calls, ['retry:u']);
      await tester.tap(buttons.last);
      await tester.pumpAndSettle();
      expect(find.text('编辑消息'), findsNothing);
      await tester.tap(find.text('删除消息'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(calls, ['retry:u']);
      DshJson live(int i) => _replayNode('a2', 'assistant-step', {
        'turn': 2,
        'step': 1,
        'status': 'running',
        'blocks': [
          {'kind': 'text', 'text': '正在回复$i'},
        ],
      });
      final order = ['u', 'process', 'tail', 'u2', 'a2'];
      chat.nodes.apply({
        'cursor': {'epoch': 'stop', 'version': 2},
        'changes': [
          {
            'version': 2,
            'upserts': [_replayUser('u2', '有了'), live(0)],
            'removed': [],
            'order': order,
            'flow': [
              for (final key in order) {'kind': 'node', 'key': key},
            ],
          },
        ],
      });
      await show(busy: true);
      expect(enabled(), [false, false, true]);
      final bar = tester.element(find.byType(MessageReplyActions));
      final render = bar.renderObject!;
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint,
          oldLayout = debugPrintLayouts,
          oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      final id = render.toStringShort().split(' ').first;
      debugOnRebuildDirtyWidget = (e, _) {
        if (identical(e, bar)) builds++;
      };
      debugOnProfilePaint = (r) {
        if (identical(r, render)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null &&
            message.startsWith('Laying out') &&
            message.contains(id))
          layouts++;
      };
      try {
        for (var i = 1; i <= 20; i++) {
          chat.nodes.apply({
            'cursor': {'epoch': 'stop', 'version': i + 2},
            'changes': [
              {
                'version': i + 2,
                'upserts': [live(i)],
                'removed': [],
              },
            ],
          });
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = oldPrint;
      }
      expect(chat.nodes.row('a2').value!.text, '正在回复20');
      expect(tester.element(find.byType(MessageReplyActions)), same(bar));
      expect([builds, layouts, paints], [0, 0, 0]);
      await show();
      expect(enabled(), [false, true, true]);
      await tester.longPress(summary);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(calls, ['retry:u', 'delete:u:']);
      await show(deleted: true);
      expect(summary, findsNothing);
      expect(buttons, findsNothing);
      expect(find.text('你好'), findsOneWidget);
      expect(find.text('有了'), findsOneWidget);
    },
  );

  testWidgets(
    'DSH renders parsed reply blocks, closing actions and no internal cards',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'test');
      addTearDown(chat.dispose);
      final heading = {
        'key': 0,
        'type': 'heading',
        'depth': 2,
        'children': [
          {'type': 'text', 'value': '场景'},
        ],
      };
      final code = {
        'key': 6,
        'type': 'paragraph',
        'children': [
          {'type': 'inlineCode', 'value': 'workspace'},
        ],
      };
      final response = {
        'status': 'running',
        'blocks': [
          {'kind': 'text', 'text': '## 场景\n\n`workspace`'},
          {'kind': 'reasoning', 'text': 'private work'},
        ],
      };
      final input = {
        'seq': 11,
        'content': [
          {'type': 'text', 'text': '开始一段故事\n接着写第二段。'},
        ],
      };
      DshJson row(String key, String kind, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'data': data,
        },
        'process': null,
      };
      chat.nodes.apply({
        'cursor': {'epoch': 'test', 'version': 1},
        'snapshot': {
          'order': ['input', 'answer', 'context', 'process', 'tail'],
          'nodes': [
            row('input', 'user', input),
            row('answer', 'assistant-step', response),
            row('context', 'context', {}),
            row('process', 'turn-process', {}),
            row('tail', 'turn-tail', {'seq': 18, 'closing': response}),
          ],
          'markdown': {
            'answer': [
              {
                'index': 0,
                'retain': 0,
                'blocks': [heading, code],
              },
            ],
          },
        },
      });
      DshChatRow? retried, edited;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                onRetry: (input) => retried = input,
                onEdit: (input, _) => edited = input,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DshMarkdown), findsOneWidget);
      expect(find.text('场景', findRichText: true), findsOneWidget);
      expect(find.text('workspace', findRichText: true), findsOneWidget);
      expect(find.bySemanticsLabel('复制回复'), findsOneWidget);
      final copy = find.descendant(
        of: find.bySemanticsLabel('复制回复'),
        matching: find.byType(RpIcon),
      );
      final body = find.text('workspace', findRichText: true);
      final disc = find
          .ancestor(of: copy, matching: find.byType(AnimatedContainer))
          .first;
      expect(tester.getCenter(copy), tester.getCenter(disc));
      expect(tester.getTopLeft(body).dx - tester.getTopLeft(copy).dx, 9);
      expect(tester.getTopLeft(copy).dy - tester.getBottomLeft(body).dy, 18);
      expect(
        tester.getSize(
          find.ancestor(of: copy, matching: find.byType(InkWell)).first,
        ),
        const Size.square(34),
      );
      final retry = find.bySemanticsLabel('重新生成');
      final more = find.bySemanticsLabel('更多消息操作');
      final positions = [tester.getRect(retry), tester.getRect(more)];
      chat.messageActions.value = true;
      await tester.pump();
      expect([tester.getRect(retry), tester.getRect(more)], positions);
      await tester.tap(find.bySemanticsLabel('重新生成'));
      await tester.pumpAndSettle();
      expect(retried?.data['seq'], 11);
      final inputText = find.text('开始一段故事\n接着写第二段。');
      expect(tester.widget<Text>(inputText).textAlign, TextAlign.start);
      final inputFrame = find.ancestor(
        of: inputText,
        matching: find.byType(MessageFrame),
      );
      expect(tester.widget<MessageFrame>(inputFrame).user, isTrue);
      await tester.longPress(inputText);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(edited?.data['seq'], 11);
      for (final label in [
        'context',
        '本轮过程',
        '回复过程',
        '轮次详情',
        'private work',
        '`workspace`',
      ]) {
        expect(find.text(label, findRichText: true), findsNothing);
      }
      final retained = chat.nodes.row('answer').value!.markdown[0]!.first;
      chat.nodes.apply({
        'cursor': {'epoch': 'test', 'version': 2},
        'changes': [
          {
            'version': 2,
            'removed': [],
            'upserts': [row('answer', 'assistant-step', response)],
            'markdown': {
              'answer': [
                {
                  'index': 0,
                  'retain': 1,
                  'blocks': [code],
                },
              ],
            },
          },
        ],
      });
      expect(
        chat.nodes.row('answer').value!.markdown[0]!.first,
        same(retained),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'chat selection clears on outside taps and leaves toolbar actions reachable',
    (tester) async {
      _resumeSelectionTest(tester);
      final clipboard = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final chat = DshChat(_UnusedRemote(), 'message-selection');
      addTearDown(chat.dispose);
      chat.nodes.apply({
        'cursor': {'epoch': 'selection', 'version': 1},
        'snapshot': {
          'order': ['one', 'two'],
          'nodes': [
            for (final (id, text) in [('one', 'selected'), ('two', 'another')])
              {
                'node': {
                  'key': id,
                  'kind': 'user',
                  'visibility': 'visible',
                  'data': {
                    'content': [
                      {'type': 'text', 'text': text},
                    ],
                  },
                },
              },
          ],
        },
      });
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: DshTimeline(chat: chat, topGap: 120)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final selected = find.text('selected');
      final area = find.ancestor(
        of: selected,
        matching: find.byType(SelectionArea),
      );
      final mountedArea = tester.state<SelectionAreaState>(area);
      final toolbar = find.byType(AdaptiveTextSelectionToolbar);
      await tester.longPress(selected);
      await tester.pumpAndSettle();
      expect(toolbar, findsOneWidget);
      await tester.tapAt(const Offset(20, 440));
      await tester.pumpAndSettle();
      expect(toolbar, findsNothing);
      expect(tester.state<SelectionAreaState>(area), same(mountedArea));
      await tester.longPress(selected);
      await tester.pumpAndSettle();
      expect(toolbar, findsOneWidget);
      await tester.tap(find.text('another'));
      await tester.pumpAndSettle();
      expect(toolbar, findsNothing);
      await tester.longPress(selected);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(clipboard, ['selected']);
    },
  );

  testWidgets('DSH code card wraps and copies the source text', (tester) async {
    final clipboard = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final code = 'const value = "${'长代码' * 40}";\n\n';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: DshMarkdown(
                [
                  {
                    'key': 0,
                    'type': 'code',
                    'lang': 'typescript',
                    'value': code,
                  },
                ],
                style: const TextStyle(fontSize: 16),
                live: true,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('typescript'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsNothing);
    await tester.tap(find.byTooltip('关闭自动换行'));
    await tester.pump();
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    final copy = find.bySemanticsLabel('复制代码');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(copy));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('复制代码'), findsNothing);
    expect(clipboard, isEmpty);
    await mouse.removePointer();
    await tester.tap(copy);
    await tester.pump();
    expect(clipboard, [code]);
    expect(find.bySemanticsLabel('已复制'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(copy, findsOneWidget);
  });

  testWidgets('DSH accepts an input echo and keeps it in reading order', (
    tester,
  ) async {
    final chat = DshChat(_UnusedRemote(), 'test');
    addTearDown(chat.dispose);
    final firstTime = DateTime(2026, 12, 9, 9, 10);
    final echoTime = firstTime.add(const Duration(minutes: 5));
    DshJson user(String key, String text, DateTime time, [String? requestId]) =>
        {
          'node': {
            'key': key,
            'kind': 'user',
            'visibility': 'visible',
            'data': {
              'content': [
                {'type': 'text', 'text': text},
              ],
              'source': {'kind': 'user', 'rpcId': ?requestId},
              'time': time.millisecondsSinceEpoch,
            },
          },
        };
    chat.nodes.apply({
      'cursor': {'epoch': 'echo', 'version': 1},
      'snapshot': {
        'order': ['old'],
        'nodes': [user('old', '上一条', firstTime)],
      },
    });
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: chat,
              showNewTurn: true,
              readingInset: 72,
              display: const ChatDisplay(social: true, showAvatars: true),
            ),
          ),
        ),
      ),
    );
    final older = tester.getTopLeft(find.text('上一条'));
    final accepted = {
      'pendingSubmissions': [
        {
          'requestId': 'request-2',
          'text': '刚发的',
          'placement': 'transcript',
          'time': echoTime.millisecondsSinceEpoch,
        },
      ],
    };
    void update(int version, DshJson change) => chat.nodes.apply({
      'cursor': {'epoch': 'echo', 'version': version},
      'changes': [
        {'version': version, 'removed': [], 'upserts': [], ...change},
      ],
    });
    update(2, {'facts': accepted});
    await tester.pump();
    final echo = find.text('刚发的');
    expect(echo, findsOneWidget);
    expect(tester.getTopLeft(find.text('上一条')), older);
    final message = find.ancestor(
      of: echo,
      matching: find.byType(MessageFrame),
    );
    final avatar = find.descendant(
      of: message,
      matching: find.byType(RoleAvatar),
    );
    final timeAnchor = find.byKey(const ValueKey('message-time-anchor'));
    expect(tester.widget<Text>(timeAnchor).data, formatMessageTime(echoTime));
    final inputPosition = tester.getTopLeft(echo);
    final avatarPosition = tester.getTopLeft(avatar);
    expect(inputPosition.dy, greaterThan(older.dy));
    update(3, {
      'upserts': [
        user(
          'saved',
          '刚发的',
          echoTime.subtract(const Duration(milliseconds: 1)),
          'request-2',
        ),
      ],
      'order': ['old', 'saved'],
    });
    await tester.pump();
    expect(echo, findsOneWidget);
    expect(tester.getTopLeft(echo), inputPosition);
    expect(tester.getTopLeft(avatar), avatarPosition);
    expect(tester.widget<Text>(timeAnchor).data, formatMessageTime(echoTime));
  });

  testWidgets('official replay paints partial reply before the turn closes', (
    tester,
  ) async {
    final chat = DshChat(_UnusedRemote(), 'test');
    addTearDown(chat.dispose);
    final fixture =
        jsonDecode(
              File('test/fixtures/dsh-chat-replay.json').readAsStringSync(),
            )
            as DshJson;
    final actions = (fixture['actions'] as List).cast<DshJson>();
    chat.nodes.apply(actions.first['carrier'] as DshJson);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: DshTimeline(chat: chat)),
        ),
      ),
    );
    final history = tester.element(find.text('旧正文'));
    for (final (index, text) in ['第一段', '第一段，继续', '第一段，继续。'].indexed) {
      chat.nodes.apply(actions[index + 1]['carrier'] as DshJson);
      await tester.pump();
      expect(find.text(text, findRichText: true), findsOneWidget);
      expect(tester.element(find.text('旧正文')), same(history));
      if (index < 2) expect(find.bySemanticsLabel('复制回复'), findsNothing);
    }
    expect(find.bySemanticsLabel('复制回复'), findsOneWidget);
  });

  for (final outcome in [
    'completed',
    'short',
    'shortLong',
    'reading',
    'long',
    'aborted',
    'error',
    'interleaved',
  ]) {
    testWidgets(
      'the assistant inbox streams a single reply and follows DSH folding for $outcome',
      (tester) async {
        final longHistory = const {
          'completed',
          'long',
          'reading',
        }.contains(outcome);
        final prompt = longHistory ? '开始创作\n' * 32 + '开始创作' : '开始创作';
        final atStart = outcome == 'short' || outcome == 'shortLong';
        final stageText = outcome == 'long' || outcome == 'shortLong'
            ? '正在整理文件\n' * 38 + '先看看工作区'
            : outcome == 'completed'
            ? '\n\n先看看工作区'
            : '先看看工作区';
        final chat = DshChat(_UnusedRemote(), 'session');
        final state = _ConnectingChatState('开始写作');
        addTearDown(chat.dispose);
        addTearDown(state.dispose);
        DshJson reference(String key, [String? part]) => {
          'kind': 'node',
          'key': key,
          if (part != null) 'groupPart': part,
        };
        DshJson wire(
          String key,
          String kind,
          int seq,
          DshJson data, {
          String? tree,
          bool visible = true,
        }) => {
          'node': {
            'kind': kind,
            'key': key,
            'anchorSeq': seq,
            'visibility': visible ? 'visible' : 'hidden',
            if (tree != null) 'groupTree': tree,
            'data': data,
          },
        };
        DshJson assistant(
          String key,
          int step,
          String text, {
          bool running = false,
        }) => wire(key, 'assistant-step', step == 1 ? 4 : 8, {
          'turn': 1,
          'step': step,
          'status': running ? 'running' : 'settled',
          'blocks': [
            {'kind': 'text', 'text': text},
            if (step == 1 && !running) {'kind': 'tool-call', 'id': 'call'},
          ],
        });
        DshJson control(bool closed) {
          final spec = {
            'turn': 1,
            'processStartSeq': 2,
            'answerAnchorSeq': closed ? 8 : null,
            'answerStep': closed ? 2 : null,
            'toolCallCount': closed ? 1 : 0,
          };
          final row = wire('process', 'turn-process', 3, spec, tree: 'turn');
          final node = row['node'] as DshJson;
          node['location'] = {
            'turn': {
              'status': closed ? 'closed' : 'open',
              'start': {'time': 1000},
              if (closed)
                'end': {
                  'time': 5500,
                  'data': {
                    'reason': {
                      'kind': const {'aborted', 'error'}.contains(outcome)
                          ? outcome
                          : 'completed',
                    },
                  },
                },
            },
          };
          return {
            ...row,
            'processAlwaysOpen':
                !closed || outcome == 'aborted' || outcome == 'error',
            'process': {
              'spec': spec,
              'turnStarted': true,
              'turnClosed': closed,
              'hasExternalProcess': closed,
              'hasInterleavedInput': outcome == 'interleaved',
            },
          };
        }

        final input = wire('input', 'user', 1, {
          'seq': 1,
          'content': [
            {'type': 'text', 'text': prompt},
          ],
        }, tree: 'exchange');
        final tool = wire('tool', 'tool-call', 5, {
          'turn': 1,
          'root': {
            'kind': 'tool-result',
            'name': 'read_file',
            'callId': 'call',
          },
        });
        final hidden = wire('hidden', 'tool-call', 6, {
          'turn': 1,
          'root': {'kind': 'tool-result', 'name': 'write_file'},
        }, visible: false);
        const group = {
          'key': 'process-group',
          'members': [
            {'kind': 'node', 'key': 'tool'},
            {'kind': 'node', 'key': 'hidden'},
          ],
          'activity': 'read',
          'label': '查阅了文件',
          'data': {'turn': 1, 'closed': true},
        };
        final groups = [
          {'kind': 'group', 'key': 'process-group'},
        ];
        final order = [
          'input',
          'process',
          'progress',
          'tool',
          'hidden',
          'retry',
          'answer',
        ];
        final flow = [
          reference('input'),
          reference('process'),
          reference('progress', 'response'),
          ...groups,
          reference('retry'),
          reference('answer', 'response'),
        ];
        var version = 1;
        chat.nodes.apply({
          'cursor': {'epoch': 'assistant', 'version': version},
          'snapshot': {
            'order': order.take(3).toList(),
            'flow': flow.take(3).toList(),
            'nodes': [
              input,
              control(false),
              assistant('progress', 1, stageText, running: true),
            ],
            'facts': {'openState': 'open'},
          },
        });
        void change({required List<DshJson> rows, bool structure = false}) {
          final next = ++version;
          chat.nodes.apply({
            'cursor': {'epoch': 'assistant', 'version': next},
            'changes': [
              {
                'version': next,
                'upserts': rows,
                'removed': [],
                if (structure) ...{
                  'flow': flow,
                  'order': order,
                  'groups': [group],
                },
              },
            ],
          });
        }

        if (outcome == 'completed') {
          state.withColdHistory(chat.nodes);
        } else {
          state.attach(chat);
        }
        // During a live reply the avatar caption keeps animating. Allow page
        // and sheet transitions to finish, then check settling after control(true).
        Future<void> advanceWhileWorking() async {
          await tester.pump();
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await tester.pumpWidget(RelinkApp(chat: state, version: 'test'));
        await tester.tap(find.text('小测'));
        await advanceWhileWorking();
        final bubble = find.byKey(const ValueKey('dsh-assistant-turn:1:0'));
        final firstElement = tester.element(bubble);
        final progress = find.text(stageText, findRichText: true);
        expect(progress, findsOneWidget);
        final history = find.text(prompt).evaluate().firstOrNull;
        if (outcome == 'completed') {
          state.attach(chat);
          await tester.pump();
          expect(tester.element(bubble), same(firstElement));
          expect(tester.element(find.text(prompt)), same(history));
        }

        if (outcome == 'short') {
          change(
            rows: [
              assistant('progress', 1, ''),
              tool,
              hidden,
              wire('retry', 'model-retry', 7, {'turn': 1}),
              assistant('answer', 2, '', running: true),
            ],
            structure: true,
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey('dsh-process-pill')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: bubble,
              matching: find.byKey(const ValueKey('message-bubble-content')),
            ),
            findsOneWidget,
          );
        }
        change(
          rows: [
            assistant('progress', 1, stageText),
            tool,
            hidden,
            wire('retry', 'model-retry', 7, {'turn': 1}),
            assistant('answer', 2, '已经写', running: true),
          ],
          structure: true,
        );
        await tester.pump();
        final disclosure = find.byKey(
          const ValueKey('dsh-assistant-process-disclosure'),
        );
        final face = find.descendant(
          of: disclosure,
          matching: find.byKey(const ValueKey('dsh-process-pill')),
        );
        final body = find.descendant(
          of: bubble,
          matching: find.byKey(const ValueKey('message-bubble-content')),
        );
        final position = Scrollable.of(tester.element(bubble)).position;
        expect(find.text('查阅了文件'), findsNothing);
        expect(find.text('重试模型请求'), findsNothing);
        void checkTightCaption() {
          final label = find
              .descendant(of: face, matching: find.byType(RichText))
              .last;
          final arrow = find.descendant(
            of: face,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is CustomPaint &&
                  w.painter is ProcessGlyphPainter &&
                  (w.painter! as ProcessGlyphPainter).glyph ==
                      ProcessGlyph.chevron,
            ),
          );
          final leading = find.descendant(
            of: face,
            matching: find.byType(SvgPicture),
          );
          if (leading.evaluate().isNotEmpty) {
            expect(arrow, findsNothing);
            expect(tester.getSize(leading), const Size.square(10.5));
            expect(
              tester.getTopLeft(label).dx - tester.getTopRight(leading).dx,
              closeTo(3.5, .01),
            );
            expect(tester.getRect(face).right, tester.getRect(label).right);
            return;
          }
          final width = tester
              .renderObject<RenderParagraph>(label)
              .getMaxIntrinsicWidth(double.infinity);
          expect(
            tester.getTopLeft(arrow).dx - tester.getTopLeft(label).dx - width,
            closeTo(6, .01),
          );
          expect(
            tester.getRect(face).right,
            closeTo(tester.getRect(arrow).right, .01),
          );
        }

        checkTightCaption();
        expect(find.descendant(of: body, matching: face), findsOneWidget);
        expect(
          tester.getRect(face).bottom,
          lessThan(tester.getRect(progress).top),
        );
        final finalReply = find.byKey(const ValueKey('answer'));
        expect(find.text('已经写', findRichText: true), findsOneWidget);
        expect(
          tester.getTopLeft(progress).dy,
          lessThan(tester.getTopLeft(finalReply).dy),
        );
        expect(tester.element(bubble), same(firstElement));
        expect(
          find.descendant(of: bubble, matching: finalReply),
          findsOneWidget,
        );

        final sheet = find.byKey(const ValueKey('dsh-process-sheet'));
        final groupLabel = find.descendant(
          of: sheet,
          matching: find.text('查阅了文件'),
        );
        final status = find.descendant(
          of: sheet,
          matching: find.textContaining('已完成，用时'),
        );
        final readStep = find.descendant(
          of: sheet,
          matching: find.text('读取文件'),
        );
        Future<void> expandSteps() async {
          expect(status, findsNothing);
          expect(
            find.descendant(of: sheet, matching: find.text('进行中')),
            findsNothing,
          );
          expect(find.bySemanticsLabel('关闭思考与工具调用'), findsNothing);
          await tester.scrollUntilVisible(
            groupLabel,
            220,
            scrollable: find
                .descendant(of: sheet, matching: find.byType(Scrollable))
                .first,
          );
          await advanceWhileWorking();
          expect(groupLabel, findsOneWidget);
          expect(readStep, findsNothing);
          await tester.tap(groupLabel);
          await advanceWhileWorking();
        }

        await tester.ensureVisible(face);
        await advanceWhileWorking();
        await tester.tap(face);
        await advanceWhileWorking();
        expect(sheet, findsOneWidget);
        if (outcome == 'completed') {
          expect(
            find.descendant(of: sheet, matching: find.text('重试模型请求')),
            findsOneWidget,
          );
        }
        await expandSteps();
        expect(readStep, findsOneWidget);
        expect(
          find.descendant(of: bubble, matching: find.text('读取文件')),
          findsNothing,
        );
        await tester.binding.handlePopRoute();
        await advanceWhileWorking();
        expect(sheet, findsNothing);

        position.jumpTo(position.maxScrollExtent);
        await advanceWhileWorking();
        final finalElement = tester.element(finalReply);
        final progressElement = tester.element(
          find.byKey(const ValueKey('progress')),
        );
        final headingElement = find
            .byKey(const ValueKey('reply-heading:input'))
            .evaluate()
            .firstOrNull;
        final previousBuild = debugOnRebuildDirtyWidget;
        final stableFlow = chat.nodes.assistantFlow.value;
        final stableGroup = chat.nodes.flowGroup('process-group').value;
        final previousLayout = debugPrintLayouts;
        final previousPrint = debugPrint;
        final previousPaint = debugOnProfilePaint;
        final progressRender = tester.renderObject(progress);
        final progressRenderId = progressRender.toStringShort();
        var unrelatedBuilds = 0;
        var progressLayouts = 0;
        var progressPaints = 0;
        debugPrintLayouts = true;
        debugPrint = (message, {wrapWidth}) {
          if (message?.startsWith('Laying out') == true) {
            if (message!.contains(progressRenderId)) progressLayouts++;
          } else {
            previousPrint(message, wrapWidth: wrapWidth);
          }
        };
        debugOnProfilePaint = (render) {
          previousPaint?.call(render);
          if (identical(render, progressRender)) progressPaints++;
        };
        debugOnRebuildDirtyWidget = (element, alreadyBuilt) {
          previousBuild?.call(element, alreadyBuilt);
          if (element == firstElement ||
              element == headingElement ||
              element == history ||
              element == progressElement) {
            unrelatedBuilds++;
          }
        };
        try {
          if (outcome == 'completed') {
            final bounds = tester.getRect(body);
            final pillOrigin = tester.getTopLeft(face);
            for (var i = 0; i < 12; i++) {
              change(
                rows: [
                  wire('tool', 'tool-call', 5, {
                    'turn': 1,
                    'root': {
                      'kind': 'tool-call',
                      'name': i.isEven ? 'read_file' : 'write_file',
                      'callId': 'call',
                    },
                  }),
                ],
              );
              await tester.pump(const Duration(milliseconds: 30));
              checkTightCaption();
              expect(tester.getTopLeft(face), pillOrigin);
              expect(tester.getRect(body).topLeft, bounds.topLeft);
              expect(tester.getRect(body).height, bounds.height);
              expect(
                chat.nodes.process(1)!.summary.value.activeTool,
                i.isEven ? 'read_file' : 'write_file',
              );
            }
            change(rows: [tool]);
            await advanceWhileWorking();
            expect(
              find.descendant(of: face, matching: find.textContaining('· 1 步')),
              findsOneWidget,
            );
            checkTightCaption();
            expect(tester.getTopLeft(face), pillOrigin);
          }
          for (var i = 1; i <= 12; i++) {
            change(
              rows: [
                assistant(
                  'answer',
                  2,
                  '已经写${List.filled(i, '好').join()}',
                  running: true,
                ),
              ],
            );
            await tester.pump();
          }
        } finally {
          debugOnRebuildDirtyWidget = previousBuild;
          debugPrintLayouts = previousLayout;
          debugPrint = previousPrint;
          debugOnProfilePaint = previousPaint;
        }
        expect((unrelatedBuilds, progressLayouts, progressPaints), (0, 0, 0));
        expect(chat.nodes.assistantFlow.value, same(stableFlow));
        expect(chat.nodes.flowGroup('process-group').value, same(stableGroup));

        if (outcome == 'reading') {
          position.jumpTo(position.maxScrollExtent - 44);
          await advanceWhileWorking();
        }
        final before = tester.getTopLeft(finalReply).dy;
        change(rows: [control(true), assistant('answer', 2, '已经写好了')]);
        await tester.pump();
        expect(tester.getTopLeft(finalReply).dy, closeTo(before, .5));
        if (atStart) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.getTopLeft(finalReply).dy, lessThan(before));
        }
        await tester.pumpAndSettle();
        expect(tester.element(bubble), same(firstElement));
        expect(tester.element(finalReply), same(finalElement));
        expect(find.text('已经写好了', findRichText: true), findsOneWidget);
        expect(
          tester.getTopLeft(finalReply).dy,
          atStart ? lessThan(before) : closeTo(before, .5),
        );
        expect(tester.getSize(face).height, 28);
        expect(find.descendant(of: body, matching: face), findsOneWidget);
        expect(
          tester.getRect(face).bottom,
          lessThan(tester.getRect(finalReply).top),
        );
        expect(
          (tester.widget<AnimatedContainer>(face).decoration as BoxDecoration)
              .color,
          Colors.transparent,
        );
        if (outcome == 'long') {
          expect(progress, findsNothing);
          return;
        }
        if (atStart || outcome == 'reading') {
          expect(progress, findsNothing);
          return;
        }
        if (outcome == 'completed') {
          expect(find.text('思考 4.5s · 1 步'), findsOneWidget);
          expect(
            find.descendant(of: face, matching: find.byType(SvgPicture)),
            findsOneWidget,
          );
          checkTightCaption();
          expect(progress, findsNothing);
          final hairline = find.byKey(
            const ValueKey('dsh-assistant-process-hairline'),
          );
          expect(hairline, findsNothing);
          final answerPosition = tester.getRect(finalReply);
          expect(
            tester.getSize(body).width,
            lessThan(tester.getSize(bubble).width),
          );
          await tester.tap(face);
          await tester.pumpAndSettle();
          expect(sheet, findsOneWidget);
          await expandSteps();
          final readable = find.descendant(
            of: sheet,
            matching: find.text('先看看工作区', findRichText: true),
          );
          expect(readable, findsOneWidget);
          expect(find.descendant(of: sheet, matching: progress), findsNothing);
          expect(readStep, findsOneWidget);
          Finder glyph(ProcessGlyph wanted) => find.descendant(
            of: sheet,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  widget.painter is ProcessGlyphPainter &&
                  (widget.painter! as ProcessGlyphPainter).glyph == wanted,
            ),
          );
          expect(glyph(ProcessGlyph.file), findsOneWidget);
          expect(glyph(ProcessGlyph.write), findsNothing);
          expect(
            tester.getTopLeft(readable).dy,
            lessThan(tester.getTopLeft(groupLabel).dy),
          );
          final size = tester.getSize(sheet);
          expect(status, findsNothing);
          await tester.tap(groupLabel);
          await tester.pumpAndSettle();
          expect(readable, findsOneWidget);
          expect(groupLabel, findsOneWidget);
          expect(readStep, findsNothing);
          expect(tester.getSize(sheet), size);
          await tester.tap(groupLabel);
          await tester.pumpAndSettle();
          expect(readStep, findsOneWidget);
          expect(find.descendant(of: bubble, matching: progress), findsNothing);
          expect(tester.getRect(finalReply), answerPosition);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(sheet, findsNothing);
          expect(progress, findsNothing);
          expect(tester.element(finalReply), same(finalElement));
          state.setAppearance(Appearance.dark);
          await tester.pumpAndSettle();
          expect(
            (tester.widget<AnimatedContainer>(face).decoration as BoxDecoration)
                .color,
            Colors.transparent,
          );
          state.setDisplay(const ChatDisplay(bubbles: false), persist: false);
          await tester.pumpAndSettle();
          expect(hairline, findsNothing);
          expect(tester.getSize(face).height, 34);
          expect(
            (tester.widget<AnimatedContainer>(face).decoration as BoxDecoration)
                .color,
            const Color(0xff1c1d22),
          );
        } else {
          expect(progress, findsOneWidget);
          expect(disclosure, findsOneWidget);
        }
      },
    );
  }

  testWidgets(
    'subagent wakeup keeps streaming inside the same assistant bubble',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 754);
      addTearDown(tester.view.reset);
      final official = DshChat(_UnusedRemote(), 'session');
      final state = _ConnectingChatState('通知测试');
      addTearDown(state.dispose);
      addTearDown(official.dispose);
      const title = '子智能体已完成任务';
      const explanation = '这条通知触发了本轮回复。';
      final details = List.generate(80, (i) => '工作区检查第 $i 项。').join('\n');
      DshJson row(String key, String kind, String? tree, DshJson data) => {
        'key': key,
        'kind': kind,
        'visibility': 'visible',
        if (tree != null) 'groupTree': tree,
        'data': data,
      };
      DshJson reply(String key, int turn, String text, {bool live = false}) => {
        'node': row(key, 'assistant-step', null, {
          'turn': turn,
          'step': 1,
          'status': live ? 'running' : 'settled',
          'blocks': [
            {'kind': 'text', 'text': text},
          ],
        }),
      };
      DshJson user(String key, String text) => {
        'node': row(key, 'user', 'exchange', {
          'content': [
            {'type': 'text', 'text': text},
          ],
        }),
      };
      final trigger = {
        'trigger': {
          'icon': 'subagent',
          'label': title,
          'explanation': explanation,
        },
        'node': {
          ...row('trigger', 'turn-trigger', 'input', {
            'source': {'kind': 'subagent-settled', 'stopReason': 'completed'},
            'content': [
              {'type': 'text', 'text': details},
            ],
          }),
          'location': {
            'turn': {'turn': 2},
          },
        },
      };
      final spec = {'turn': 1, 'toolCallCount': 1, 'inlineReasoning': true};
      final initial = <DshJson>[
        user('input', '开始'),
        {
          'node': {
            ...row('control', 'turn-process', 'turn', spec),
            'location': {
              'turn': {
                'status': 'closed',
                'start': {'time': 1000},
                'end': {
                  'time': 2000,
                  'data': {
                    'reason': {
                      'kind': 'aborted',
                      'reason': {'kind': 'user'},
                    },
                  },
                },
              },
            },
          },
          'process': {'spec': spec, 'turnClosed': true},
          'processAlwaysOpen': true,
        },
        reply('before-wakeup', 1, '正在检查'),
        {
          'node': row('first-tail', 'turn-tail', 'turn', {'turn': 1}),
        },
      ];
      final order = <String>[];
      final flow = <DshJson>[];
      void extend(List<DshJson> rows) {
        for (final wire in rows) {
          final node = wire['node'] as DshJson;
          final key = node['key'] as String;
          order.add(key);
          flow.add({
            'kind': 'node',
            'key': key,
            if (node['kind'] == 'assistant-step') 'groupPart': 'response',
          });
        }
      }

      var version = 1;
      extend(initial);
      official.nodes.apply({
        'cursor': {'epoch': 'notice', 'version': version},
        'snapshot': {
          'facts': {'openState': 'open'},
          'order': order.toList(),
          'flow': flow.toList(),
          'nodes': initial,
        },
      });
      void apply(List<DshJson> rows, {bool inserts = false}) {
        if (inserts) extend(rows);
        version++;
        official.nodes.apply({
          'cursor': {'epoch': 'notice', 'version': version},
          'changes': [
            {
              'version': version,
              'upserts': rows,
              'removed': [],
              if (inserts) ...{'order': order.toList(), 'flow': flow.toList()},
            },
          ],
        });
      }

      state.attach(official);
      await tester.pumpWidget(RelinkApp(chat: state, version: 'test'));
      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();
      final bubble = find.byKey(const ValueKey('dsh-assistant-turn:1:0'));
      final oldBubble = tester.element(bubble);
      final oldReply = tester.element(
        find.byKey(const ValueKey('before-wakeup')),
      );
      final notice = find.text(title);
      apply([trigger, reply('answer', 2, '继续', live: true)], inserts: true);
      await tester.pump();
      expect(tester.element(bubble), same(oldBubble));
      expect(
        tester.element(find.byKey(const ValueKey('before-wakeup'))),
        same(oldReply),
      );
      expect(
        find.byKey(const ValueKey('dsh-assistant-turn:2:0')),
        findsNothing,
      );
      for (final text in ['已停止 1.0s · 1 步', title, '继续']) {
        expect(
          find.descendant(
            of: bubble,
            matching: find.text(text, findRichText: true),
          ),
          findsOneWidget,
        );
      }
      final answer = find.byKey(const ValueKey('answer'));
      final liveAnswer = tester.element(answer);
      final noticeElement = tester.element(
        find.byKey(const ValueKey('trigger')),
      );
      final earlierText = tester.renderObject(
        find.text('正在检查', findRichText: true),
      );
      final previousBuild = debugOnRebuildDirtyWidget;
      final previousPaint = debugOnProfilePaint;
      final previousLayout = debugPrintLayouts;
      final previousPrint = debugPrint;
      final earlierTextId = earlierText.toStringShort();
      var unrelatedBuilds = 0;
      var earlierLayouts = 0;
      var earlierPaints = 0;
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true) {
          if (message!.contains(earlierTextId)) earlierLayouts++;
        } else {
          previousPrint(message, wrapWidth: wrapWidth);
        }
      };
      debugOnProfilePaint = (render) {
        previousPaint?.call(render);
        if (identical(render, earlierText)) earlierPaints++;
      };
      debugOnRebuildDirtyWidget = (element, alreadyBuilt) {
        previousBuild?.call(element, alreadyBuilt);
        if (element == oldBubble ||
            element == oldReply ||
            element == noticeElement) {
          unrelatedBuilds++;
        }
      };
      try {
        for (var i = 0; i < 12; i++) {
          apply([reply('answer', 2, '继续${'写' * i}', live: true)]);
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = previousBuild;
        debugPrintLayouts = previousLayout;
        debugPrint = previousPrint;
        debugOnProfilePaint = previousPaint;
      }
      expect((unrelatedBuilds, earlierLayouts, earlierPaints), (0, 0, 0));
      apply([reply('answer', 2, '已完成')]);
      await tester.pumpAndSettle();
      expect(tester.element(answer), same(liveAnswer));
      expect(
        find.descendant(
          of: bubble,
          matching: find.text('已完成', findRichText: true),
        ),
        findsOneWidget,
      );
      final bounds = tester.getRect(bubble);
      final sheet = find.byKey(const ValueKey('dsh-process-sheet'));
      for (var i = 0; i < 3; i++) {
        expect(notice.hitTestable(), findsOneWidget);
        await tester.tap(notice);
        await tester.pumpAndSettle();
        expect(sheet, findsOneWidget);
        expect(
          find.descendant(of: sheet, matching: find.text(explanation)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text(details)),
          findsOneWidget,
        );
        expect(tester.getRect(bubble), bounds);
        expect(tester.takeException(), isNull);
        await tester.tap(find.bySemanticsLabel('关闭$title'));
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(find.text(explanation), findsNothing);
        expect(tester.getRect(bubble), bounds);
      }
      apply([
        {
          'node': row('second-tail', 'turn-tail', 'turn', {'turn': 2}),
        },
        user('another-input', '继续问'),
        {
          ...trigger,
          'node': {
            ...trigger['node']!,
            'key': 'another-trigger',
            'location': {
              'turn': {'turn': 3},
            },
          },
        },
        reply('another-answer', 3, '下一条回复'),
      ], inserts: true);
      await tester.pumpAndSettle();
      final anotherBubble = find.byKey(
        const ValueKey('dsh-assistant-turn:3:0'),
      );
      expect(
        find.descendant(
          of: anotherBubble,
          matching: find.text('下一条回复', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: bubble,
          matching: find.text('下一条回复', findRichText: true),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'DSH reveal advances without rebuilding or laying out the transcript',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      final chat = DshChat(_UnusedRemote(), 'reveal');
      final reduced = ValueNotifier(false);
      addTearDown(chat.dispose);
      addTearDown(reduced.dispose);
      const frozen = 'First paragraph.';
      const initial = 'The road was quiet';
      const appended = '$initial after the rain came down.';
      DshJson block(int key, String text) => {
        'key': key,
        'type': 'paragraph',
        'children': [
          {'type': 'text', 'value': text},
        ],
      };
      DshJson row(String key, String text, {bool? live}) => {
        'node': {
          'key': key,
          'kind': live == null ? 'user' : 'assistant-step',
          'visibility': 'visible',
          'data': {
            if (live != null) 'status': live ? 'running' : 'settled',
            (live == null ? 'content' : 'blocks'): [
              {'kind': 'text', 'text': text},
            ],
          },
        },
      };
      DshJson patch(int retain, List<DshJson> blocks) => {
        'answer': [
          {'index': 0, 'retain': retain, 'blocks': blocks},
        ],
      };
      var version = 1;
      chat.nodes.apply({
        'cursor': {'epoch': 'reveal', 'version': version},
        'snapshot': {
          'order': [for (var i = 0; i < 64; i++) 'history-$i', 'answer'],
          'nodes': [
            for (var i = 0; i < 64; i++) row('history-$i', 'History $i'),
            row('answer', '$frozen\n\n$initial', live: true),
          ],
          'markdown': patch(0, [block(0, frozen), block(18, initial)]),
        },
      });
      void update(String tail, {bool live = true, bool markdown = true}) {
        version++;
        chat.nodes.apply({
          'cursor': {'epoch': 'reveal', 'version': version},
          'changes': [
            {
              'version': version,
              'removed': [],
              'upserts': [row('answer', '$frozen\n\n$tail', live: live)],
              if (markdown) 'markdown': patch(1, [block(18, tail)]),
            },
          ],
        });
      }

      const captureKey = ValueKey('transcript-capture');
      await tester.pumpWidget(
        MaterialApp(
          home: ProviderScope(
            child: ValueListenableBuilder(
              valueListenable: reduced,
              builder: (context, value, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: value),
                child: child!,
              ),
              child: Scaffold(
                body: RepaintBoundary(
                  key: captureKey,
                  child: DshTimeline(chat: chat),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final viewport = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(captureKey),
      );
      final fixed = find.text(frozen, findRichText: true);
      final history = tester.renderObject(find.text('History 63'));
      final frozenParagraph = tester.renderObject(fixed);
      final oldText = find.text(initial, findRichText: true);
      final paragraph = tester.renderObject<RenderParagraph>(oldText);
      final height = paragraph.size.height;
      final surface = tester.renderObject(
        find
            .ancestor(of: oldText, matching: find.byType(StreamingReplyText))
            .first,
      );
      update(appended);
      await tester.pump();
      final newText = find.text(appended, findRichText: true);
      expect(tester.renderObject(newText), same(paragraph));
      expect(paragraph.size.height, greaterThan(height));
      expect(tester.renderObject(fixed), same(frozenParagraph));
      expect(surface.isRepaintBoundary, isTrue);
      final reveal = surface as RenderBox;
      expect(reveal.size.height, lessThan(paragraph.size.height));
      for (
        var frame = 0;
        frame < 30 && reveal.size.height < paragraph.size.height;
        frame++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(reveal.size.height, paragraph.size.height);
      final fixedRect = tester.getRect(fixed);
      final replyRect = tester.getRect(newText);
      Future<({int fixed, int live})> pixelTotals() async =>
          (await tester.runAsync(() async {
            final image = await viewport.toImage();
            final bytes = (await image.toByteData(
              format: ImageByteFormat.rawRgba,
            ))!;
            int total(Rect rect) {
              var value = 0;
              for (
                var y = math.max(0, rect.top.ceil());
                y < math.min(rect.bottom.floor(), image.height);
                y++
              ) {
                for (
                  var x = math.max(0, rect.left.ceil());
                  x < math.min(rect.right.floor(), image.width);
                  x++
                ) {
                  value += bytes.getUint8((y * image.width + x) * 4);
                }
              }
              return value;
            }

            final result = (fixed: total(fixedRect), live: total(replyRect));
            image.dispose();
            return result;
          }))!;

      final early = await pixelTotals();
      var builds = 0,
          layouts = 0,
          tailFrames = 0,
          tailPaints = 0,
          oldPaints = 0;
      final layer = surface.debugLayer! as OffsetLayer;
      var picture = layer.firstChild;
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final printLayouts = debugPrintLayouts;
      final print = debugPrint;
      debugOnRebuildDirtyWidget = (_, _) => builds++;
      debugOnProfilePaint = (render) {
        if (identical(render, paragraph)) tailPaints++;
        if (identical(render, history) || identical(render, frozenParagraph))
          oldPaints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true) layouts++;
      };
      try {
        for (var frame = 0; frame < 6; frame++) {
          update(appended, markdown: false);
          await tester.pump(const Duration(milliseconds: 16));
          expect(surface.debugLayer, same(layer));
          final updated = layer.firstChild;
          if (updated != picture) tailFrames++;
          picture = updated;
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = printLayouts;
        debugPrint = print;
      }
      expect(
        [builds, layouts, tailFrames, tailPaints, oldPaints],
        [0, 0, 6, 6, 0],
      );
      final middle = await pixelTotals();
      expect(middle.live, lessThan(early.live));
      expect(middle.fixed, early.fixed);
      expect(tester.getRect(newText), replyRect);
      await tester.pumpAndSettle();
      expect(surface.isRepaintBoundary, isFalse);

      const last = '$appended A car went by and stopped just down the street.';
      update(last);
      await tester.pump();
      expect(surface.isRepaintBoundary, isTrue);
      update(last, live: false);
      await tester.pump();
      expect(
        tester.renderObject(find.text(last, findRichText: true)),
        same(paragraph),
      );
      expect(surface.isRepaintBoundary, isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(StreamingReplyText), findsNothing);

      reduced.value = true;
      await tester.pump();
      const whole = '$last The sky cleared.';
      update(whole);
      await tester.pump();
      final staticSurface = tester.renderObject(
        find
            .ancestor(
              of: find.text(whole, findRichText: true),
              matching: find.byType(StreamingReplyText),
            )
            .first,
      );
      expect(staticSurface.isRepaintBoundary, isFalse);
      update(whole, live: false);
      await tester.pumpAndSettle();
      expect(find.text(whole, findRichText: true), findsOneWidget);
      expect(find.byType(StreamingReplyText), findsNothing);
      expect(find.byType(SelectionArea), findsWidgets);
    },
  );

  test(
    'Flutter consumes the official DSH snapshots and deltas across a carrier loss',
    () {
      final fixture =
          jsonDecode(
                File('test/fixtures/dsh-chat-replay.json').readAsStringSync(),
              )
              as DshJson;
      final nodes = DshChatNodes();
      addTearDown(nodes.dispose);

      final actions = (fixture['actions'] as List).cast<DshJson>();
      expect(actions.map((action) => action['stage']), [
        'snapshot',
        'live',
        'reconnected',
        'committed',
      ]);
      String? historyKey;
      String? assistantKey;
      Object? assistantSource;
      var historyUpdates = 0;
      for (final action in actions) {
        final stage = action['stage'] as String;
        nodes.apply(action['carrier'] as DshJson);
        final expected = action['expected'] as DshJson;
        final keys = nodes.order.value;
        expect(keys, expected['order'], reason: stage);
        expect(
          [for (final key in keys) nodes.row(key).value!.wire],
          expected['rows'],
          reason: stage,
        );
        if (historyKey == null) {
          historyKey = keys.single;
          nodes.row(historyKey).addListener(() => historyUpdates++);
          continue;
        }
        final key = keys.singleWhere(
          (key) => nodes.row(key).value?.kind == 'assistant-step',
        );
        assistantKey ??= key;
        assistantSource ??= nodes.row(key);
        expect(key, assistantKey);
        expect(nodes.row(key), same(assistantSource));
        expect(nodes.row(key).value!.text, switch (stage) {
          'live' => '第一段',
          'reconnected' => '第一段，继续',
          _ => '第一段，继续。',
        });
        if (stage == 'live') expect(historyUpdates, 0);
      }
      expect((nodes.state.value['latestTurn'] as DshJson)['status'], 'closed');
    },
  );
}

class _UnusedRemote implements DshRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConnectingChatState extends ChatState {
  _ConnectingChatState(
    String summary, {
    PreviewStore store = const PreviewStore(),
  }) : super(
         store,
         saved: const {'open': 'chat'},
         chats: [
           Conversation(
             'chat',
             '小测',
             [Message('summary', summary, user: false)],
             dshOrigin: 'relink:dsh-local',
             dshSession: 'session',
           ),
         ],
       );

  DshChat? _official;
  DshChatNodes? _cold;

  void withColdHistory(DshChatNodes nodes) => _cold = nodes;

  @override
  DshChatNodes? coldHistory(String? session) =>
      session == 'session' ? _cold : null;

  void attach(DshChat official) {
    _official = official;
    _cold = null;
    notifyListeners();
  }

  @override
  DshChat? officialChat(String? session) =>
      session == 'session' ? _official : null;
}

final _fixtureImage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGNUXfuSgRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBSnAHjZZ476wAAAABJRU5ErkJggg==',
);

class _EditFixtureRemote extends _UnusedRemote {
  @override
  Future<Uint8List> attachmentImage(
    String sessionId,
    ChatAttachment file,
  ) async => _fixtureImage;
}

class _EditFixtureStore extends PreviewStore {
  @override
  bool get canPickChatAttachments => true;

  @override
  Future<ChatAttachment?> pickChatAttachment(String source) async {
    expect(source, 'photos');
    return ChatAttachment.picked(
      '新图.png',
      _fixtureImage,
      mediaType: 'image/png',
    );
  }
}

class _EditFixtureState extends _ConnectingChatState {
  _EditFixtureState() : super('', store: _EditFixtureStore());

  (String?, List<String>)? savedEdit;
  final attachmentSend = Completer<bool>();
  String? sentText;
  bool attachmentSendStarted = false;
  ActiveReply? _simulatedReply;

  @override
  ActiveReply? get reply => _simulatedReply;

  void setSimulatedReply(ActiveReply? value) {
    _simulatedReply = value;
    notifyListeners();
  }

  @override
  Future<bool> sendAttachments(
    String text,
    List<ChatAttachment> files, {
    VoidCallback? onQueued,
  }) {
    sentText = text;
    attachmentSendStarted = true;
    onQueued?.call();
    return attachmentSend.future;
  }

  @override
  Future<void> restartDsh(
    DshChat source,
    DshChatRow input, {
    String? replacement,
    int? replacementPart,
    List<ChatAttachment>? attachments,
    VoidCallback? onAccepted,
  }) async {
    savedEdit = (replacement, attachments!.map((file) => file.name).toList());
    onAccepted?.call();
  }
}
