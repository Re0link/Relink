import 'dart:async';

import 'package:relink/chat_state.dart';
import 'package:relink/co_draw.dart';
import 'package:relink/co_draw_data.dart';
import 'package:relink/composer_card_actions.dart';
import 'package:relink/controls.dart' as relink;
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/interactive_cards.dart';
import 'package:relink/library_search.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:relink/dsh_timeline.dart';
import 'package:relink/message_frame.dart';
import 'package:relink/message_timeline.dart';
import 'package:relink/message_menu.dart';
import 'package:relink/sticker_widgets.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/rich_floor_viewport.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/rich_message_html.dart';
import 'package:relink/rich_message_widgets.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

const _gift = RichMessage.card(
  id: '123456789abc',
  templateId: 'gift',
  name: '礼物',
  title: '一束山茶花',
  note: '路上看见它，觉得你会喜欢。',
  reveal: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final preferences = _DrawingPreferences();
  SharedPreferencesAsyncPlatform.instance = preferences;
  test(
    'assistant resolves numbered stickers once per settled selection',
    () async {
      final remote = _RichTestRemote();
      final row = DshChatRow({
        'node': <String, Object?>{
          'kind': 'assistant-step',
          'key': 'step',
          'visibility': 'visible',
          'data': <String, Object?>{
            'turn': 7,
            'status': 'settled',
            'blocks': [
              <String, Object?>{
                'kind': 'text',
                'text': '好呀\n\n【表情包:42】\n\n【表情包:42】',
              },
            ],
          },
        },
      });
      final result = await assistantCardReply(
        remote,
        'room',
        'input',
        row,
        'reply',
      );
      expect(remote.numbers, [42]);
      expect(result!.last.stickerId, '0123456789abcdef0123456789abcdef');
    },
  );

  test('assistant card delivery resolves once and survives a reopen', () async {
    final remote = _RichTestRemote();
    final row = DshChatRow({
      'node': <String, Object?>{
        'kind': 'assistant-step',
        'key': 'step',
        'visibility': 'visible',
        'data': <String, Object?>{
          'turn': 7,
          'status': 'settled',
          'blocks': [
            <String, Object?>{
              'kind': 'text',
              'text':
                  '前文\n\n【富消息:123456789abc】\n\n【富消息:123456789abc】\n\n后文\n\n【表情包:0123456789abcdef0123456789abcdef:abcdefghijklmnopqrstuv】',
            },
          ],
        },
      },
    });
    final result = await assistantCardReply(
      remote,
      'room',
      'input',
      row,
      'reply',
    );
    expect(remote.resolves, 1);
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    final marker = nodes.watchCompanionBubble('step', 1);
    var changes = 0;
    marker.addListener(() => changes++);
    nodes.apply({
      'cursor': {'epoch': 'card', 'version': 1},
      'snapshot': {
        'order': ['step'],
        'nodes': [row.wire],
      },
    });
    expect(nodes.companionReply('step', 0), '前文');
    expect(marker.value, isNull);
    expect(changes, 0);
    expect(nodes.watchCompanionBubble('step', 2).value, isNull);
    expect(nodes.companionReply('step', 3), '后文');
    final saved = decodeConversations(
      encodeConversations([
        Conversation(
          'chat',
          '小测',
          result!,
          dshSession: 'room',
          dshOrigin: 'host',
        ),
      ]),
    ).single.messages;
    expect(saved.first.processTurn, 7);
    expect(saved[2].replyText(nodes), _gift.summary);
    expect(
      saved.where((m) => m.richMessage != null).single.richMessage?.id,
      _gift.id,
    );
    expect(saved.skip(1).map((e) => e.companionBubble?.index), [0, 1, 3, 4]);
    expect(saved.last.stickerId, '0123456789abcdef0123456789abcdef');
  });
  test(
    'the composer uses active card templates and keeps a sent card after confirmation',
    () async {
      final host = _RichTestRemote()
        ..templates = [
          _RichTestRemote.draw,
          {..._RichTestRemote.draw, 'id': '0123456789abcdef', 'active': false},
        ];
      expect(await composerCardTemplates(host), isEmpty);
      host.richMessagesEnabled = true;
      final cards = await composerCardTemplates(host);
      expect(cards.map((card) => card.id), ['draw']);
      for (final mode in ReplyMode.values) {
        final chat = _CardComposerChat(host);
        addTearDown(chat.dispose);
        chat.setRoleReplyMode(chat.activeRole, mode);
        expect(
          sendComposerCard(chat, cards.single, '邀请你一起画画', '快来添一笔', null),
          isTrue,
        );
        final sent = chat.current!.messages.lastWhere(
          (message) => message.user,
        );
        expect(sent.user, isTrue);
        expect(sent.text, '[一起画画] 邀请你一起画画 · 快来添一笔');
        final confirmed = sent.withDelivery(
          mode == ReplyMode.companion ? sent.id : null,
          pending: false,
          confirmedPart: 0,
        );
        final restored = Message.fromJson(confirmed.toJson());
        expect(restored.inputPart, 0);
        expect(restored.richMessage?.drawing?.note, '快来添一笔');
        expect(restored.richMessage?.id, sent.richMessage?.id);
      }
    },
  );

  test(
    'claimed default packets use the v5 palette and keep the sent amount',
    () {
      const packet = RichMessage.card(
        id: '123456789abc',
        templateId: 'redpacket',
        name: '红包',
        title: '拿去花，别省着',
        note: '',
        action: RichCardAction.redPacket,
        amount: '88.00',
      );
      final opened = richCardDocument(
        defaultRedPacketStyle,
        packet,
        opened: true,
        dark: true,
      );
      expect(opened, contains('"amount":"88.00"'));
      expect(opened, contains("dataset.relinkTheme = 'dark'"));
      expect(opened, contains('background: #f6cfa1'));
      expect(opened, contains('background: #8b6947'));
      expect(
        opened,
        isNot(contains('[data-relink-theme="dark"] .packet-footer')),
      );
      expect(opened, contains('padding: 0 14px; background: #fff;'));
      expect(opened, contains('background: #d97e73; opacity: .85'));
      expect(richCardStyleWidth(defaultRedPacketStyle), 242);
      expect(richCardStyleWidth((html: '<div>玩家的样式</div>')), richCardWidth);
      final closed = richCardDocument(
        defaultRedPacketStyle,
        packet,
        opened: false,
      );
      expect(closed, contains('"amount":""'));
    },
  );

  testWidgets('a fresh card library never offers unadded cards', (
    tester,
  ) async {
    final host = _RichTestRemote()..richMessagesEnabled = true;
    final chat = _RichTestChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: InteractiveCardsDestination(chat: chat)),
      ),
    );
    expect(find.byKey(const ValueKey('redpacket')), findsNothing);
    expect(find.byKey(const ValueKey('gift')), findsNothing);
    await tester.pumpAndSettle();
    final empty = find.text('还没安装互动卡片，去「模板」挑一张吧');
    final top = tester.getBottomLeft(find.byType(LibrarySearchHeader)).dy;
    final page = tester.getRect(find.byType(Scaffold));
    expect(
      tester.getCenter(empty),
      Offset(page.center.dx, (top + page.bottom) / 2),
    );
    expect(await composerCardTemplates(host), isEmpty);
  });

  testWidgets(
    'v6 keeps paused cards in use and adds a template from the plaza once',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final host = _RichTestRemote()
        ..templates = [
          {
            'id': 'redpacket',
            'name': '红包',
            'description': '安慰对方',
            'action': 'red-packet',
          },
          {
            'id': 'gift',
            'name': '礼物',
            'description': '赠送礼物',
            'action': 'reveal',
          },
        ];
      final chat = _RichTestChat(host);
      addTearDown(chat.dispose);
      Widget library(Key key) => ProviderScope(
        child: MaterialApp(
          home: InteractiveCardsDestination(key: key, chat: chat),
        ),
      );
      await tester.pumpWidget(library(const ValueKey(1)));
      await tester.pumpAndSettle();
      expect(find.text('已安装'), findsOneWidget);
      expect(
        tester.getCenter(find.text('模板')).dx,
        lessThan(tester.getCenter(find.text('已安装')).dx),
      );
      expect(find.text('使用中'), findsNothing);
      final menuButton = find.bySemanticsLabel('红包的选项');
      final menuAnchor = tester.getRect(menuButton);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem), findsNothing);
      final menu = tester.getRect(find.byType(BackdropFilter).last);
      expect(menu.width, 186);
      expect(menu.right, closeTo(menuAnchor.right - 6, 1));
      expect(menu.top, closeTo(menuAnchor.bottom, 1));
      expect(find.text('编辑模板'), findsOneWidget);
      expect(find.text('导出分享'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      await tester.tapAt(const Offset(16, 100));
      await tester.pumpAndSettle();
      expect(find.text('编辑模板'), findsNothing);
      final otherCard = find.byKey(const ValueKey('gift'));
      final unaffected = tester.widget(otherCard);
      final unchangedElement = tester.element(otherCard);
      await tester.tap(find.bySemanticsLabel('开关 红包'));
      await tester.pumpAndSettle();
      expect(find.text('未启用'), findsNothing);
      expect(find.bySemanticsLabel('开关 红包'), findsOneWidget);
      expect(host.toggles, [('redpacket', false)]);
      expect(tester.widget(otherCard), same(unaffected));
      expect(tester.element(otherCard), same(unchangedElement));
      expect(find.byType(AndroidView), findsNothing);
      await tester.pumpWidget(library(const ValueKey(2)));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('开关 红包'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('开关 红包'));
      await tester.pumpAndSettle();
      expect(find.text('未启用'), findsNothing);
      expect(host.toggles, [('redpacket', false), ('redpacket', true)]);
      await tester.tap(find.text('模板'));
      await tester.pumpAndSettle();
      expect(find.text('已添加'), findsOneWidget);
      final add = find.text('添加');
      await tester.scrollUntilVisible(add, 220);
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(host.templates.where((row) => row['id'] == 'draw'), hasLength(1));
      expect(add, findsNothing);
      await tester.tap(find.text('已安装'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.bySemanticsLabel('开关 一起画画'), 220);
      expect(find.bySemanticsLabel('开关 一起画画'), findsOneWidget);
    },
  );

  testWidgets(
    'the first rendered frame reveals the whole card and its declared action works',
    (tester) async {
      final remote = _RichTestRemote();
      final messenger = tester.binding.defaultBinaryMessenger;
      const codec = StandardMethodCodec();
      const message = RichMessage.card(
        id: 'action-receipt',
        templateId: '0123456789abcdef',
        name: '奶茶券',
        title: '买杯奶茶',
        note: '',
        action: RichCardAction.redPacket,
        amount: '18.50',
      );
      int? viewId;
      var resizes = 0;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          viewId = (call.arguments as Map)['id'] as int;
          return viewId! + 1;
        }
        if (call.method == 'resize') {
          resizes++;
          return call.arguments;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RichCardView(
              message: message,
              remote: remote,
              frame: (body) => Row(children: [const Text('角色头像'), body]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final channel = MethodChannel('$richHtmlViewType/$viewId');
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> event(String name, [int? height]) =>
          messenger.handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(MethodCall(name, height)),
            null,
          );
      expect(find.text('角色头像').hitTestable(), findsNothing);
      expect(find.text('角色头像'), findsOneWidget);
      expect(find.text(message.summary), findsOneWidget);
      expect(find.text('TA 在准备奶茶券'), findsNothing);
      expect(find.text('TA 送了奶茶券'), findsNothing);
      await event('ready');
      await tester.pumpAndSettle();
      expect(find.text(message.summary), findsOneWidget);
      final surface = find.byType(AndroidView);
      final mounted = tester.element(surface);
      await event('height', 93);
      await tester.pumpAndSettle();
      expect(tester.getSize(surface).height, 93);
      final initial = resizes;
      final render = tester.renderObject(surface);
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts;
      final oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element == mounted || element.widget is RichCardView) builds++;
      };
      debugOnProfilePaint = (object) {
        if (object == render) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (line, {wrapWidth}) {
        if (line != null &&
            line.startsWith('Laying out') &&
            line.contains(render.toStringShort()))
          layouts++;
      };
      try {
        for (var i = 0; i < 6; i++) {
          await event('height', 93);
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
      }
      expect([builds, layouts, paints, resizes - initial], [0, 0, 0, 0]);
      for (final h in [286, 57]) {
        await event('height', h);
        await tester.pumpAndSettle();
        expect(tester.getSize(surface).height, h);
        expect(tester.element(surface), same(mounted));
      }
      expect(resizes, initial + 2);
      expect(find.text(message.summary), findsNothing);
      expect(find.text('角色头像'), findsOneWidget);
      expect(find.text('TA 在准备奶茶券'), findsNothing);
      expect(find.text('TA 送了奶茶券'), findsNothing);
      unawaited(event('open'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('拆开红包'), findsOneWidget);
      expect(await RichCardActions.receivedAt(message.id), isNull);
      await tester.tap(find.bySemanticsLabel('关闭红包'));
      await tester.pumpAndSettle();
      expect(await RichCardActions.receivedAt(message.id), isNull);
      unawaited(event('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('拆开红包'));
      await tester.pumpAndSettle();
      expect(find.text('红包详情'), findsOneWidget);
      expect(find.text('18.50元'), findsOneWidget);
      expect(await RichCardActions.receivedAt(message.id), isNotNull);
    },
  );

  test('a saved rich card stores content and its template identity', () {
    const message = Message('card', '', user: false, richMessage: _gift);
    final reopened = Message.fromJson(message.toJson());
    expect(reopened.richMessage?.templateId, 'gift');
    expect(reopened.replyText(null), '[礼物] 一束山茶花');
    expect(reopened.richMessage?.reveal, true);
    expect(richCardSelection('【富消息:123456789abc】'), _gift.id);
    expect(richCardSelection('正文【富消息:123456789abc】'), isNull);
  });

  testWidgets(
    'the chat drawing card autosaves strokes and notes only on a changed exit',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.reset);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      const card = RichMessage.card(
        id: 'drawing-test',
        templateId: 'draw',
        name: '一起画画',
        title: '你来添几笔',
        note: '你来添几笔',
        action: RichCardAction.coDraw,
        drawing: coDrawSample,
      );
      final host = _RichTestRemote()
        ..templateSources = {'draw': _RichTestRemote.draw};
      Widget page(int key) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: RichCardView(
              key: ValueKey(key),
              message: card,
              remote: host,
              sessionId: 'room',
            ),
          ),
        ),
      );
      await tester.pumpWidget(page(1));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(CoDrawCard)).width, 262);
      expect(find.byType(AndroidView), findsNothing);
      await tester.tap(find.text('加入'));
      await tester.pumpAndSettle();
      final paper = find.bySemanticsLabel('画纸');
      expect(find.text('发回'), findsNothing);
      expect(find.bySemanticsLabel('你的头像'), findsOneWidget);
      expect(find.bySemanticsLabel('TA的头像'), findsNothing);
      final fixedHeader = tester.element(find.text('轮到你落笔'));
      final fixedTools = tester.element(find.bySemanticsLabel('橡皮擦'));
      final gesture = await tester.startGesture(tester.getCenter(paper));
      for (var i = 0; i < 12; i++) {
        await gesture.moveBy(const Offset(4, 2));
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.element(find.text('轮到你落笔')), same(fixedHeader));
        expect(tester.element(find.bySemanticsLabel('橡皮擦')), same(fixedTools));
      }
      await gesture.up();
      await tester.tap(find.bySemanticsLabel('撤销'));
      await tester.pumpAndSettle();
      await tester.drag(paper, const Offset(60, 42));
      expect(preferences.drawingWrites, 0);
      final replyGate = host.drawingReplyGate = Completer<void>();
      await tester.tap(find.text('让 TA 续画'));
      await tester.pump();
      expect(find.bySemanticsLabel('TA的头像'), findsOneWidget);
      expect(find.bySemanticsLabel('你的头像'), findsNothing);
      replyGate.complete();
      await tester.pumpAndSettle();
      expect(host.drawingRequests, 1);
      expect(host.drawingCapabilityChecks, 1);
      expect(host.lastDrawingPreview, isNull);
      expect(
        host.lastDrawing!.where((stroke) => stroke['mine'] == true),
        hasLength(1),
      );
      expect(find.text('“我添了颗星星”'), findsOneWidget);
      expect(find.bySemanticsLabel('你的头像'), findsOneWidget);
      await tester.tap(find.text('“我添了颗星星”'));
      await tester.pumpAndSettle();
      expect(find.text('画板留言'), findsOneWidget);
      expect(find.text('我添了颗星星'), findsOneWidget);
      expect(find.text(coDrawSample.note), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('画纸'), findsOneWidget);
      expect(preferences.drawingWrites, 0);
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(find.text('继续画'), findsOneWidget);
      expect(preferences.drawingWrites, 1);
      final saved = await CoDrawStore.read(card.id);
      expect(saved?.strokes.length, coDrawSample.strokes.length + 2);
      expect(saved?.strokes.last.tool, CoDrawTool.pen);
      expect(saved?.note, '我添了颗星星');
      expect(saved?.previousNotes, [coDrawSample.note]);
      await tester.pumpWidget(page(2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续画'));
      await tester.pumpAndSettle();
      expect(find.text('“我添了颗星星”'), findsOneWidget);
      await tester.tap(find.text('“我添了颗星星”'));
      await tester.pumpAndSettle();
      expect(find.text(coDrawSample.note), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('继续画'), findsOneWidget);
      expect(preferences.drawingWrites, 1);
      await tester.tap(find.text('继续画'));
      await tester.pumpAndSettle();
      expect(host.templateReads, 1);
      expect(host.drawingRequests, 1);
      host.drawingVision = true;
      await tester.runAsync(() async {
        final request = host.drawingRequestStarted = Completer<void>();
        await tester.tapAt(tester.getCenter(find.text('让 TA 续画')));
        await request.future.timeout(const Duration(seconds: 4));
      });
      await tester.pumpAndSettle();
      final png = host.lastDrawingPreview!;
      expect(png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final header = ByteData.sublistView(png);
      expect(header.getUint32(20), 512);
      expect(header.getUint32(16), lessThan(512));
      expect(host.drawingRequests, 2);
      expect(preferences.drawingWrites, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('继续画'), findsOneWidget);
      expect(preferences.drawingWrites, 2);
      expect(
        (await CoDrawStore.read(card.id))?.strokes,
        hasLength(coDrawSample.strokes.length + 3),
      );
    },
  );

  testWidgets(
    'back saves the full accepted drawing even during stroke playback',
    (tester) async {
      final persisted = <CoDrawBoard>[];
      var attempts = 0;
      var cancelled = false;
      const reply = CoDrawBoard('给它画两根胡须', [
        CoDrawStroke(CoDrawTool.pen, Color(0xff222222), 3, [
          Offset(.25, .4),
          Offset(.5, .38),
        ]),
        CoDrawStroke(CoDrawTool.pen, Color(0xff222222), 3, [
          Offset(.25, .45),
          Offset(.5, .48),
        ]),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCoDrawRoom(
                  context,
                  board: coDrawSample,
                  partnerName: 'TA',
                  partner: (size) => SizedBox.square(dimension: size),
                  mine: (size) => SizedBox.square(dimension: size),
                  relay: (_, cancel, _) async {
                    unawaited(cancel.then((_) => cancelled = true));
                    return reply;
                  },
                  save: (board) async {
                    attempts++;
                    if (attempts == 1) throw const FormatException();
                    persisted.add(board);
                  },
                ),
                child: const Text('打开画板'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开画板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('让 TA 续画'));
      await tester.pump();
      expect(find.text('TA正在添几笔…'), findsOneWidget);
      expect(find.text('“${reply.note}”'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(attempts, 1);
      expect(persisted, isEmpty);
      expect(cancelled, false);
      expect(find.bySemanticsLabel('画纸'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(persisted.single.strokes, [
        ...coDrawSample.strokes,
        ...reply.strokes,
      ]);
      expect(persisted.single.note, reply.note);
      expect(persisted.single.previousNotes, [coDrawSample.note]);
      expect(cancelled, true);
      expect(find.text('打开画板'), findsOneWidget);
    },
  );

  test(
    'retired actions cannot be loaded as templates or interactive messages',
    () {
      const old = {
        'type': 'html-card',
        'id': '123456abcdef',
        'name': '旧卡片',
        'title': '旧消息',
        'description': '',
        'note': '',
        'templateId': 'listen',
        'action': 'listen-together',
      };
      expect(RichTemplate.read(old), isNull);
      expect(RichMessage.read({...old, 'action': 'reveal'}), isNull);
      expect(
        RichMessage.read({...old, 'templateId': '0123456789abcdef'}),
        isNull,
      );
    },
  );

  test('HTML opens in an isolated document and escapes message fields', () {
    const template = (
      html: '<div data-state="{{state}}">{{title}} {{status}}</div>',
    );
    const message = RichMessage.card(
      id: '123456789abc',
      templateId: 'gift',
      name: '礼物',
      title: '<b>文字</b>',
      note: '',
    );
    final html = richCardDocument(template, message, opened: true);
    expect(html, contains("default-src 'none'"));
    expect(html, contains("script-src 'unsafe-inline'"));
    expect(html, contains(r'\u003cb\u003e文字\u003c/b\u003e'));
    expect(html, isNot(contains('<b>文字</b>')));
    expect(html, contains('已拆开'));
    expect(html, contains('"opened":true'));
  });

  testWidgets(
    'the viewport caps live HTML floors and preserves visible views',
    (tester) async {
      final host = _RichTestRemote();
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final live = <int>{};
      var creates = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        final int id = (call.arguments as Map)['id'] as int;
        if (call.method == 'create') {
          creates++;
          live.add(id);
          final channel = MethodChannel('$richHtmlViewType/$id');
          messenger.setMockMethodCallHandler(channel, (method) async {
            if (method.method == 'watchReady') {
              await messenger.handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('height', 96),
                ),
                null,
              );
              return 'ready';
            }
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          return id + 1;
        }
        if (call.method == 'resize') return call.arguments;
        if (call.method == 'dispose') live.remove(id);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView.builder(
              controller: scroll,
              itemCount: 40,
              itemBuilder: (_, index) => Align(
                alignment: Alignment.centerLeft,
                child: RichCardView(
                  message: RichMessage.card(
                    id: 'card-$index',
                    templateId: 'gift',
                    name: '卡片',
                    title: '楼层 $index',
                    note: '',
                  ),
                  remote: host,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(RichFloorLimit.value.value, 5);
      expect(live, hasLength(5));
      expect(host.templateReads, 1);
      final firstViews = live.toSet();
      final firstCreates = creates;
      scroll.jumpTo(2);
      await tester.pumpAndSettle();
      expect(live, firstViews);
      expect(creates, firstCreates);
      await RichFloorLimit.save(2);
      await tester.pumpAndSettle();
      expect(live, hasLength(2));
      expect(firstViews.containsAll(live), true);
      scroll.jumpTo(2800);
      await tester.pumpAndSettle();
      expect(live, hasLength(2));
      expect(live.intersection(firstViews), isEmpty);
      expect(host.templateReads, 1);

      await RichFloorLimit.save(12);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      final firstFloor = find.byWidgetPredicate(
        (widget) =>
            widget is AndroidView &&
            (widget.creationParams as String).contains('楼层 0'),
        skipOffstage: false,
      );
      final retainedView = tester.element(firstFloor);
      scroll.jumpTo(100);
      await tester.pumpAndSettle();
      expect(tester.element(firstFloor), same(retainedView));
      final createsAtEdge = creates;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.element(firstFloor), same(retainedView));
      expect(creates, createsAtEdge);
      scroll.jumpTo(196);
      await tester.pumpAndSettle();
      expect(firstFloor, findsNothing);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(firstFloor, findsOneWidget);
      scroll.jumpTo(100);
      await tester.pumpAndSettle();
      await RichFloorLimit.save(2);
      await tester.pumpAndSettle();
      expect(firstFloor, findsNothing);
      expect(live, hasLength(2));
      expect(host.templateReads, 1);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(live, isEmpty);
      await RichFloorLimit.save(5);
    },
  );

  testWidgets('the header popup keeps the same HTML view mounted', (
    tester,
  ) async {
    final host = _RichTestRemote();
    final navigator = GlobalKey<NavigatorState>();
    final live = <int>{};
    var creates = 0;
    var disposals = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      final id = (call.arguments as Map)['id'] as int;
      if (call.method == 'create') {
        creates++;
        live.add(id);
        return id + 1;
      }
      if (call.method == 'dispose') {
        disposals++;
        live.remove(id);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          appBar: AppBar(
            actions: [
              relink.MenuAnchor(
                header: true,
                actions: [relink.MenuAction('pencil', '编辑角色', () {})],
                builder: (_, _, open) => IconButton(
                  tooltip: '更多',
                  onPressed: open,
                  icon: const Icon(Icons.more_vert),
                ),
              ),
            ],
          ),
          body: ListView(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: RichCardView(message: _gift, remote: host),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final original = live.single;
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('编辑角色'), findsOneWidget);
    expect(live, {original});
    expect([creates, disposals, host.templateReads], [1, 0, 1]);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(live, {original});
    expect([creates, disposals, host.templateReads], [1, 0, 1]);

    navigator.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('完整页面'))),
    );
    await tester.pumpAndSettle();
    expect(live, isEmpty);
    expect([creates, disposals], [1, 1]);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(live, hasLength(1));
    expect([creates, disposals, host.templateReads], [2, 1, 1]);
  });

  testWidgets('single HTML floor reuses geometry until it crosses an edge', (
    tester,
  ) async {
    final views = _RichViews(tester);
    final remote = _RichTestRemote();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: [
              const SizedBox(height: 160),
              Align(
                child: RichCardView(message: _gift, remote: remote),
              ),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final viewport = RichFloorViewport.of(scroll.position);
    final initial = viewport.geometryPasses;
    for (var step = 1; step <= 12; step++) {
      scroll.jumpTo(step * 8.0);
      await tester.pump();
    }
    expect(viewport.geometryPasses, initial);
    expect(views.created, 1);
    scroll.jumpTo(370);
    await tester.pumpAndSettle();
    expect(viewport.geometryPasses, greaterThan(initial));
    expect(find.byType(AndroidView, skipOffstage: false), findsNothing);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(views.created, 2);
    expect(remote.templateReads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'measured cards keep both companion gaps while growing and shrinking',
    (tester) async {
      final remote = _RichTestRemote();
      remote.templateSources = {
        'redpacket': {
          'id': 'redpacket',
          'name': '红包',
          'action': 'red-packet',
          'description': '',
        },
      };
      final chat = DshChat(remote, 'card-gap');
      addTearDown(chat.dispose);
      final views = _RichViews(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: chat,
              companionMessages: const [
                Message(
                  'before',
                  '红包发你了',
                  user: false,
                  companionGroup: 'group',
                  batch: 'one',
                ),
                Message(
                  'card',
                  '',
                  user: false,
                  companionGroup: 'group',
                  batch: 'one',
                  richMessage: RichMessage.card(
                    id: '123456789abc',
                    templateId: 'redpacket',
                    name: '红包',
                    title: '拿去花吧',
                    note: '',
                  ),
                ),
                Message(
                  'after',
                  '够不够',
                  user: false,
                  companionGroup: 'group',
                  batch: 'one',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bubbles = find.byKey(const ValueKey('message-bubble-content'));
      final surface = find.byType(AndroidView);
      final original = tester.element(surface);
      await views.event('height', 93);
      await views.event('ready');
      await tester.pumpAndSettle();
      for (final height in [93, 146, 286, 57]) {
        await views.event('height', height);
        await tester.pumpAndSettle();
        final bounds = tester.getRect(surface);
        expect(bounds.height, height);
        expect(bounds.top - tester.getRect(bubbles.first).bottom, 11);
        expect(tester.getRect(bubbles.last).top - bounds.bottom, 11);
        expect(tester.element(surface), same(original));
      }
      expect(views.created, 1);
      expect(remote.templateReads, 1);
    },
  );

  testWidgets(
    'new HTML floors release only their own reply after presentation',
    (tester) async {
      final remote = _RichTestRemote();
      final chat = DshChat(remote, 'card-order');
      addTearDown(chat.dispose);
      final views = _RichViews(tester);
      const first = Message(
        'first',
        '',
        user: false,
        companionGroup: 'group',
        batch: 'one',
        richMessage: _gift,
      );
      const second = Message(
        'second',
        '',
        user: false,
        companionGroup: 'group',
        batch: 'one',
        richMessage: RichMessage.card(
          id: '123456789abd',
          templateId: '0123456789abcdef',
          name: '自定义',
          title: '第二张',
          note: '',
        ),
      );
      const reply = Message(
        'reply',
        '后续正文',
        user: false,
        companionGroup: 'group',
        batch: 'one',
      );
      const other = Message(
        'other',
        '别的轮次',
        user: false,
        companionGroup: 'group',
        batch: 'two',
      );
      Widget scene(List<Message> messages) => MaterialApp(
        home: Scaffold(
          body: DshTimeline(chat: chat, companionMessages: messages),
        ),
      );
      await tester.pumpWidget(scene([]));
      await tester.pumpAndSettle();
      await tester.pumpWidget(scene([first, second, reply, other]));
      await tester.pumpAndSettle();
      expect(find.text(_gift.summary), findsOneWidget);
      expect(find.text('后续正文'), findsNothing);
      expect(find.text('别的轮次'), findsOneWidget);
      expect(views.created, 1);
      await views.event('height', 96);
      await views.event('ready');
      await tester.pump();
      expect(find.text('后续正文'), findsNothing);
      await tester.pumpAndSettle();
      expect(views.created, 2);
      expect(find.text('TA 在准备'), findsNothing);
      expect(find.text('后续正文'), findsNothing);
      await views.event('failed');
      await tester.pumpAndSettle();
      expect(find.text(second.richMessage!.summary), findsOneWidget);
      expect(find.text('后续正文'), findsOneWidget);
      expect(views.created, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(scene([first, reply]));
      expect(find.text(_gift.summary), findsOneWidget);
      expect(find.text('后续正文'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(views.created, 3);
      expect(remote.templateReads, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'an unresponsive HTML floor cannot hold later text indefinitely',
    (tester) async {
      final remote = _RichTestRemote();
      final chat = DshChat(remote, 'card-timeout');
      addTearDown(chat.dispose);
      final views = _RichViews(tester);
      Widget scene(List<Message> messages) => MaterialApp(
        home: Scaffold(
          body: DshTimeline(chat: chat, companionMessages: messages),
        ),
      );
      await tester.pumpWidget(scene([]));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        scene(const [
          Message(
            'first',
            '',
            user: false,
            companionGroup: 'one',
            richMessage: _gift,
          ),
          Message('reply', '后续正文', user: false, companionGroup: 'one'),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('后续正文'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('后续正文'), findsOneWidget);
      await views.event('height', 96);
      await views.event('ready');
      await tester.pumpAndSettle();
      expect(find.text('后续正文'), findsOneWidget);
      expect(views.created, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final (lead, tail) in [
    ('', ''),
    ('给你看看\n\n', ''),
    ('', '\n\n这样呢？'),
    ('给你看看\n\n', '\n\n第一段\n\n第二段'),
  ]) {
    testWidgets(
      'one sticker toolbar with lead=${lead.isNotEmpty}, tail=${tail.isNotEmpty}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(410, 1150));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final remote = _RichTestRemote();
        final chat = DshChat(remote, 'room');
        addTearDown(chat.dispose);
        chat.messageActions.value = true;
        DshJson node(String key, String kind, DshJson data) => {
          'node': {
            'key': key,
            'kind': kind,
            'visibility': 'visible',
            'data': {'turn': 7, ...data},
          },
        };
        final reply = <String, Object?>{
          'turn': 7,
          'status': 'settled',
          'blocks': [
            {'kind': 'text', 'text': '${lead}【表情包:42】$tail'},
          ],
        };
        chat.nodes.apply({
          'cursor': {'epoch': 'sticker', 'version': 1},
          'snapshot': {
            'order': ['in', 'out', 'tail'],
            'nodes': [
              node('in', 'user', {
                'seq': 11,
                'source': {'kind': 'user', 'rpcId': 'input'},
                'content': [
                  {'type': 'text', 'text': '发个表情包'},
                ],
              }),
              node('out', 'assistant-step', reply),
              node('tail', 'turn-tail', {'seq': 18, 'closing': reply}),
            ],
          },
        });
        final messages = (await assistantCardReply(
          remote,
          'room',
          'input',
          chat.nodes.row('out').value!,
          'answer',
        ))!;
        final applied = <ReplyAction>[];
        final quotes = <String>[];
        var rows = messages;
        Widget page(bool toolbar, {ReplyMode mode = ReplyMode.assistant}) =>
            MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: chat,
                  layout: mode,
                  display: ChatDisplay(replyToolbar: toolbar),
                  onQuote: (quote) => quotes.add(quote.text),
                  companionMessages: rows,
                  onRetry: (_) {},
                  replyMenu: (_, message) => ReplyMenu((action, text, _) async {
                    expect(message?.stickerId, messages.last.stickerId);
                    expect(
                      text,
                      tail.isEmpty ? '[表情包]' : tail.trim().split('\n\n').last,
                    );
                    applied.add(action);
                  }),
                ),
              ),
            );
        await tester.pumpWidget(page(true));
        await tester.pumpAndSettle();
        expect(find.byType(StickerImage), findsOneWidget);
        expect(find.bySemanticsLabel('保存图片'), findsNothing);
        for (final label in [
          tail.isEmpty ? '复制图片' : '复制回复',
          '重新生成',
          '更多消息操作',
        ]) {
          expect(find.bySemanticsLabel(label), findsOneWidget);
        }
        expect(find.byType(MessageReplyActions), findsOneWidget);
        expect(
          find.bySemanticsLabel(tail.isEmpty ? '复制回复' : '复制图片'),
          findsNothing,
        );
        final image = find.byType(StickerImage);
        final actions = find.byType(MessageReplyActions);
        expect(
          tester.getTopLeft(actions).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(image).dy),
        );
        await tester.longPress(image);
        await tester.pumpAndSettle();
        final copy = find.text('复制图片');
        final quote = find.text('引用');
        expect(copy, findsOneWidget);
        expect(quote, findsOneWidget);
        final center =
            (tester.getCenter(copy).dx + tester.getCenter(quote).dx) / 2;
        expect(center, closeTo(tester.getCenter(image).dx, 24));
        expect(find.text('保存图片'), findsNothing);
        await tester.tap(quote);
        await tester.pumpAndSettle();
        expect(quotes, ['[表情包]']);
        await tester.tap(find.bySemanticsLabel('更多消息操作'));
        await tester.pumpAndSettle();
        expect(find.text('编辑消息'), tail.isEmpty ? findsNothing : findsOneWidget);
        expect(find.text('删除消息'), findsOneWidget);
        await tester.tap(find.text('在新聊天中创建分支'));
        await tester.pumpAndSettle();
        expect(applied, [ReplyAction.branch]);
        await tester.pumpWidget(page(true, mode: ReplyMode.companion));
        await tester.pumpAndSettle();
        expect(actions, findsNothing);
        rows = messages.map((m) => Message.fromJson(m.toJson())).toList();
        await tester.pumpWidget(page(true));
        await tester.pumpAndSettle();
        expect(actions, findsOneWidget);
        expect(
          tester.getTopLeft(actions).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(image).dy),
        );
        await tester.pumpWidget(page(false));
        await tester.pumpAndSettle();
        expect(find.byType(MessageReplyActions), findsNothing);
        await tester.longPress(find.byType(StickerImage));
        await tester.pumpAndSettle();
        expect(find.text('保存图片'), findsNothing);
        for (final label in ['复制图片', '引用', '重新生成', '创建分支', '删除']) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('编辑'), findsNothing);
        expect(find.text('复制文字'), findsNothing);
        expect(remote.numbers, [42]);
      },
    );
  }

  for (final packet in [true, false]) {
    for (final result in ['stopped', 'error', 'partial', 'completed']) {
      testWidgets(
        'assistant retries $result reply after ${packet ? "a red packet" : "text"}',
        (tester) async {
          final chat = DshChat(_RichTestRemote(), 'room');
          addTearDown(chat.dispose);
          _RichViews(tester);
          chat.messageActions.value = true;
          DshJson node(String key, String kind, DshJson data) => {
            'node': {
              'key': key,
              'kind': kind,
              'visibility': 'visible',
              'data': {'turn': 7, ...data},
              if (result == 'stopped')
                'location': {
                  'turn': {
                    'turn': 7,
                    'status': 'closed',
                    'end': {
                      'data': {
                        'reason': {'kind': 'aborted'},
                      },
                    },
                  },
                },
            },
          };
          final hasText = result == 'completed' || result == 'partial';
          final reply = <String, Object?>{
            'turn': 7,
            'status': 'settled',
            'blocks': [
              {'kind': 'reasoning', 'text': 'private'},
              if (hasText) {'kind': 'text', 'text': '收到啦'},
            ],
          };
          chat.nodes.apply({
            'cursor': {'epoch': 'card', 'version': 1},
            'snapshot': {
              'order': [
                'in',
                if (hasText) 'out',
                if (result == 'error') 'err',
                'tail',
              ],
              'nodes': [
                node('in', 'user', {
                  'seq': 11,
                  'source': {'kind': 'user', 'rpcId': 'input'},
                  'content': [
                    {'type': 'text', 'text': packet ? '[红包] 圣诞快乐' : '圣诞快乐'},
                  ],
                }),
                if (hasText) node('out', 'assistant-step', reply),
                if (result == 'error')
                  node('err', 'turn-error', {'message': '模型请求失败'}),
                node('tail', 'turn-tail', {
                  'seq': 18,
                  'closing': result == 'completed' ? reply : null,
                }),
              ],
            },
          });
          const messages = [
            Message(
              'input',
              '',
              user: true,
              inputPart: 0,
              richMessage: RichMessage.card(
                id: 'abcdef123456',
                templateId: 'redpacket',
                name: '红包',
                title: '圣诞快乐',
                note: '',
                action: RichCardAction.redPacket,
                amount: '3.00',
              ),
            ),
          ];
          final retried = <DshChatRow>[];
          Widget page({bool busy = false, String? retrying}) => MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                layout: ReplyMode.assistant,
                companionMessages: packet ? messages : const [],
                showNewTurn: busy,
                retryingTurn: retrying,
                onRetry: retried.add,
              ),
            ),
          );
          await tester.pumpWidget(page(busy: true));
          await tester.pump();
          final retry = find.byWidgetPredicate(
            (widget) => widget is relink.RoundAction && widget.label == '重新生成',
          );
          final hasToolbar = hasText || result == 'stopped';
          expect(retry, hasToolbar ? findsOneWidget : findsNothing);
          if (hasToolbar)
            expect(tester.widget<relink.RoundAction>(retry).onTap, isNull);
          await tester.pumpWidget(page());
          await tester.pumpAndSettle();
          final sent = packet ? find.byType(RichCardView) : find.text('圣诞快乐');
          expect(sent, findsOneWidget);
          final original = tester.element(sent);
          expect(
            find.bySemanticsLabel('复制回复'),
            hasToolbar ? findsOneWidget : findsNothing,
          );
          if (result == 'stopped') {
            final copy = find.byWidgetPredicate(
              (widget) =>
                  widget is relink.RoundAction && widget.label == '复制回复',
            );
            expect(tester.widget<relink.RoundAction>(copy).onTap, isNull);
          }
          if (result == 'error') {
            expect(retry, findsNothing);
            await tester.tap(find.text('模型请求失败'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('重新生成'));
            await tester.pumpAndSettle();
          } else {
            expect(retry, findsOneWidget);
            await tester.tap(retry);
            await tester.pumpAndSettle();
          }
          expect(retried.single, same(chat.nodes.userInput('input')));
          await tester.pumpWidget(page(retrying: 'input'));
          await tester.pump();
          expect(tester.element(sent), same(original));
          expect(retry, findsNothing);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets('assistant card history keeps both cards across layout changes', (
    tester,
  ) async {
    final remote = _RichTestRemote();
    final chat = DshChat(remote, 'room');
    addTearDown(chat.dispose);
    _RichViews(tester);
    const marker = '【富消息:123456789abc】';
    chat.nodes.apply({
      'cursor': {'epoch': 'cards', 'version': 1},
      'snapshot': {
        'order': ['in', 'out'],
        'nodes': [
          {
            'node': {
              'key': 'in',
              'kind': 'user',
              'visibility': 'visible',
              'data': {
                'turn': 7,
                'source': {'kind': 'user', 'rpcId': 'input'},
                'content': [
                  {'type': 'text', 'text': '送卡片'},
                ],
              },
            },
          },
          {
            'node': {
              'key': 'out',
              'kind': 'assistant-step',
              'visibility': 'visible',
              'data': {
                'turn': 7,
                'status': 'settled',
                'blocks': [
                  {'kind': 'text', 'text': '前文\n\n$marker\n\n后文'},
                ],
              },
            },
          },
        ],
      },
    });
    final messages = [
      const Message(
        'input',
        '',
        user: true,
        inputPart: 0,
        richMessage: RichMessage.card(
          id: 'abcdef123456',
          templateId: 'gift',
          name: '礼物',
          title: '回礼',
          note: '',
        ),
      ),
      ...(await assistantCardReply(
        remote,
        'room',
        'input',
        chat.nodes.row('out').value!,
        'answer',
      ))!,
    ];
    for (final mode in [
      ReplyMode.assistant,
      ReplyMode.companion,
      ReplyMode.assistant,
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: chat,
              layout: mode,
              companionMessages: messages,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RichCardView), findsNWidgets(2));
      expect(find.text('前文'), findsOneWidget);
      expect(find.text('后文'), findsOneWidget);
      expect(find.textContaining(marker), findsNothing);
      expect(find.text('送卡片'), findsNothing);
    }
    expect(remote.resolves, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dense HTML history survives a fling, reversal and disposal', (
    tester,
  ) async {
    final host = _RichTestRemote();
    final chat = DshChat(host, 'dense');
    addTearDown(chat.dispose);
    final views = _RichViews(tester);
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    final rows = [
      for (var i = 0; i < 320; i++)
        Message(
          'dense-$i',
          i >= 300 ? '消息 $i' : '',
          user: false,
          batch: 'turn-$i',
          companionGroup: 'dense',
          richMessage: i >= 300
              ? null
              : RichMessage.card(
                  id: 'dense-card-$i',
                  templateId: 'gift',
                  name: '礼物',
                  title: '礼物 $i',
                  note: '',
                ),
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: chat,
            readingInset: 60,
            companionMessages: rows,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = find.byType(CustomScrollView);
    final pos = tester.widget<CustomScrollView>(list).controller!.position;
    final loading = find.byType(HistoryProgress);
    for (var pass = 0; pass < 3; pass++) {
      await tester.fling(list, const Offset(0, 200), 8500);
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.byType(AndroidView, skipOffstage: false).evaluate().length,
          lessThanOrEqualTo(5),
        );
      }
      expect(loading, findsOneWidget);
      final count = views.created;
      final at = pos.pixels;
      final viewport = RichFloorViewport.of(pos);
      final passes = viewport.geometryPasses;
      final prior = debugOnRebuildDirtyWidget;
      var builds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is MessageFrame || element.widget is RichCardView)
          builds++;
      };
      try {
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = prior;
      }
      expect(builds, 0);
      expect(viewport.geometryPasses, passes);
      expect(views.created, count);
      if (pass == 2) break;
      await tester.fling(list, const Offset(0, -200), 7000);
      await tester.pumpAndSettle();
      expect(pos.pixels, greaterThan(at));
      expect(loading, findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    expect(host.templateReads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long fast history waits for real HTML and recovers from errors',
    (tester) async {
      final host = _RichTestRemote();
      final chat = DshChat(host, 'long-html');
      addTearDown(chat.dispose);
      final views = _RichViews(tester);
      final rows = [
        for (var i = 0; i < 600; i++)
          Message(
            'row-$i',
            i % 20 == 1 ? '' : '消息 $i',
            user: i.isEven,
            batch: 'turn-${i ~/ 2}',
            companionGroup: 'chat',
            richMessage: i % 20 == 1
                ? RichMessage.card(
                    id: 'history-$i',
                    templateId: 'gift',
                    name: '礼物',
                    title: '礼物 $i',
                    note: '',
                  )
                : null,
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: chat,
              readingInset: 60,
              companionMessages: rows,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      final list = find.byType(CustomScrollView);
      final pos = tester.widget<CustomScrollView>(list).controller!.position;
      final loading = find.byType(HistoryProgress);
      expect(views.created, 0);
      for (var pass = 0; pass < 6; pass++) {
        await tester.fling(list, const Offset(0, 180), 5200);
        for (var frame = 0; frame < 50 && views.created == pass; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final started = tester.binding.clock.now();
        await tester.pump(const Duration(milliseconds: 64));
        await tester.pump();
        expect(
          views.created,
          pass + 1,
          reason: 'pass $pass, offset ${pos.pixels}',
        );
        expect(loading, findsOneWidget);
        expect(find.textContaining('礼物 '), findsNothing);
        final stop = pos.pixels;
        expect(tester.getCenter(loading).dy, inInclusiveRange(60, 185));
        for (var attempt = 0; attempt < 3; attempt++) {
          await tester.fling(list, const Offset(0, 120), 4200);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 64));
          await tester.pump();
          expect(loading, findsOneWidget);
          expect(views.created, pass + 1);
          expect(pos.pixels, closeTo(stop, 1));
        }
        if (pass == 1) {
          await views.event('failed');
        } else if (pass == 2) {
          final original = tester.element(find.byType(AndroidView));
          final elapsed = tester.binding.clock.now().difference(started);
          await tester.pump(const Duration(milliseconds: 1800) - elapsed);
          expect(loading, findsOneWidget);
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
          expect(loading, findsNothing);
          expect(tester.element(find.byType(AndroidView)), same(original));
          expect(find.textContaining('礼物 '), findsOneWidget);
          await views.event('height', 136);
          await views.event('ready');
          await tester.pump();
          expect(tester.element(find.byType(AndroidView)), same(original));
          expect(views.created, pass + 1);
        } else if (pass == 4) {
          await tester.pump(const Duration(seconds: 2));
        } else if (pass == 3) {
          await views.event('ready');
          await tester.pump();
          expect(loading, findsOneWidget);
          await views.event('height', 242);
        } else {
          await views.event('height', 136);
          await tester.pump();
          expect(loading, findsOneWidget);
          await views.event('ready');
        }
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(loading, findsNothing);
        expect(pos.pixels, closeTo(stop, 1));
        expect(
          find.textContaining('礼物 '),
          pass == 1 || pass == 4 ? findsOneWidget : findsNothing,
        );
      }
      expect(host.templateReads, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('reopening long companion history only builds the tail', (
    tester,
  ) async {
    final messages = [
      for (int i = 0; i < 160; i++)
        Message(
          'row-$i',
          '消息 $i',
          user: i.isEven,
          batch: 'turn-${i ~/ 2}',
          companionGroup: 'chat',
        ),
    ];
    Widget scene(List<Message> rows) => MaterialApp(
      home: Scaffold(
        body: DshTimeline(
          chat: null,
          readingInset: 60,
          companionMessages: rows,
        ),
      ),
    );
    int builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is MessageFrame) builds++;
    };
    try {
      await tester.pumpWidget(scene(messages));
      await tester.pumpAndSettle();
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    expect(builds, lessThan(24));
    final passiveRows = find.byType(MessageFrame);
    expect(
      find.descendant(of: passiveRows, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.text('消息 159'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    final controller = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    final position = controller.position;
    expect(position.pixels, closeTo(position.maxScrollExtent, .1));
    expect(
      tester.getBottomLeft(find.text('消息 159')).dy,
      inInclusiveRange(545, 595),
    );
    addTearDown(tester.view.resetViewInsets);
    int rebuiltRows = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is MessageFrame) rebuiltRows++;
    };
    try {
      for (var cycle = 0; cycle < 3; cycle++) {
        tester.view.viewInsets = FakeViewPadding(
          bottom: 180 * tester.view.devicePixelRatio,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getBottomLeft(find.text('消息 159')).dy,
          inInclusiveRange(365, 415),
        );
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(
          tester.getBottomLeft(find.text('消息 159')).dy,
          inInclusiveRange(545, 595),
        );
      }
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    expect(rebuiltRows, 0);
    final after = [
      ...messages,
      const Message(
        'extra',
        '再来一条',
        user: false,
        companionGroup: 'chat',
        batch: 'turn-79',
      ),
    ];
    await tester.pumpWidget(scene(after));
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('再来一条')).dy,
      inInclusiveRange(545, 595),
    );
    controller.jumpTo(position.maxScrollExtent - 350);
    await tester.pumpAndSettle();
    final before = position.pixels;
    await tester.pumpWidget(
      scene([
        ...after,
        const Message(
          'new',
          '继续',
          user: false,
          companionGroup: 'chat',
          batch: 'turn-79',
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(before, .1));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(scene(messages.take(2).toList()));
    await tester.pumpAndSettle();
    final first = find.ancestor(
      of: find.text('消息 0'),
      matching: find.byType(MessageFrame),
    );
    expect(tester.widget<MessageFrame>(first).firstInTimeline, isTrue);
    expect(tester.getTopLeft(first).dy, 60 + 12);
    expect(
      tester.getTopLeft(find.text('消息 0')).dy,
      inInclusiveRange(60 + 12, 60 + 12 + 20),
    );
  });

  testWidgets('a reopened rich card occupies a flat message row', (
    tester,
  ) async {
    const message = Message(
      'card',
      '',
      user: false,
      companionGroup: 'turn',
      richMessage: RichMessage.card(
        id: '123456789abc',
        templateId: 'gift',
        name: '礼物',
        title: '一束山茶花',
        note: '路上看见它。',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: null,
            companionMessages: [Message.fromJson(message.toJson())],
          ),
        ),
      ),
    );
    final frame = tester.widget<MessageFrame>(find.byType(MessageFrame));
    expect(frame.flatBody, true);
    expect(
      find.ancestor(
        of: find.byType(MessageFrame),
        matching: find.byType(RichCardView),
      ),
      findsOneWidget,
    );
    expect(find.text('[礼物] 一束山茶花'), findsOneWidget);
  });

  testWidgets('a player previews and saves custom HTML as its own template', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var views = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      return call.method == 'create' ? ++views : null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    final host = _RichTestRemote();
    final chat = _RichTestChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: InteractiveCardsDestination(chat: chat)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('添加模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自己新建'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(find.text('新建模板'), findsOneWidget);
    expect(find.text('打开动作'), findsNothing);
    expect(find.byType(DropdownButton<RichCardAction>), findsNothing);
    expect(find.text('查看与修改源码'), findsNothing);
    expect(tester.getSize(fields.at(3)).width, 360);
    expect(tester.getSize(fields.at(3)).height, greaterThan(450));
    await tester.enterText(fields.at(0), '旅行卡');
    await tester.enterText(fields.at(1), '出发时');
    await tester.enterText(fields.at(2), '正在准备旅行卡');
    await tester.pumpAndSettle();
    const html = '<main style="background:plum"><h1>{{title}}</h1></main>';
    final codeField = tester.widget<TextField>(fields.at(3));
    expect(codeField.keyboardType, TextInputType.multiline);
    expect(codeField.enableSuggestions, true);
    expect(codeField.autocorrect, false);
    expect(codeField.obscureText, false);
    final editor = tester.element(fields.at(3));
    for (var i = 0; i < 3; i++) {
      await tester.enterText(fields.at(3), '$html$i');
      await tester.pump(const Duration(milliseconds: 350));
    }
    await tester.enterText(fields.at(3), html);
    const selection = TextSelection(baseOffset: 2, extentOffset: 9);
    codeField.controller!.selection = selection;
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.element(fields.at(3)), same(editor));
    expect(codeField.controller!.selection, selection);
    expect(tester.getSize(fields.at(3)).height, greaterThan(200));
    tester.view.viewInsets = const FakeViewPadding(bottom: 550);
    await tester.pumpAndSettle();
    expect(tester.getSize(fields.at(3)).height, greaterThan(200));
    expect(tester.element(fields.at(3)), same(editor));
    expect(codeField.controller!.selection, selection);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(views, 0);
    await tester.tap(find.text('实时预览'));
    await tester.pumpAndSettle();
    expect(views, 1);
    final preview = tester.widget<AndroidView>(find.byType(AndroidView));
    expect(preview.creationParams, contains('background:plum'));
    expect(preview.creationParams, contains('卡片标题'));
    expect(preview.viewType, richHtmlViewType);
    expect(
      tester.widgetList<Text>(find.text('正在准备旅行卡')).last.style?.fontSize,
      12,
    );
    expect(host.saved, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(host.saved?['html'], html);
    expect(host.saved?['name'], '旅行卡');
    expect(host.saved, isNot(contains('action')));
    expect(host.saved?['description'], '出发时');
    expect(host.saved?['example'], isNull);
    expect(find.text('旅行卡'), findsWidgets);
  });

  testWidgets(
    'the saved built-in design is used when previewed from its list',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (call) async => call.method == 'create' ? 1 : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      final host = _RichTestRemote();
      final chat = _RichTestChat(host);
      addTearDown(chat.dispose);
      const receipt = <String, Object?>{
        'id': 'redpacket',
        'name': '红包',
        'description': '安慰对方时送',
        'example': '买杯热奶茶',
        'action': 'reveal',
      };
      host.templates = [receipt];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: InteractiveCardsDestination(chat: chat)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('红包的选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑模板'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(4));
      expect(find.text('默认祝福语'), findsNothing);
      final fields = find.byType(TextField);
      await tester.ensureVisible(fields.at(2));
      await tester.enterText(fields.at(2), '在包红包');
      await tester.pumpAndSettle();
      expect(find.text('在包红包'), findsOneWidget);
      expect(find.text('准备时显示'), findsOneWidget);
      expect(find.text('发出后显示'), findsNothing);
      expect(find.text('预览中'), findsNothing);
      expect(find.text('打开动作'), findsNothing);
      expect(find.byType(DropdownButton<RichCardAction>), findsNothing);
      const html = '<p class="edited-packet">{{title}}</p>';
      final code = find.byType(TextField).at(3);
      await tester.ensureVisible(code);
      await tester.enterText(code, html);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(host.saved?['id'], 'redpacket');
      expect(host.saved, isNot(contains('action')));
      expect(host.saved?['pendingStatus'], '在包红包');
      expect(host.saved, isNot(contains('doneStatus')));
      expect(host.saved, isNot(contains('height')));
      expect(find.text('领取红包'), findsNothing);
      expect(find.byType(AndroidView), findsNothing);
      await tester.tap(find.text('红包').first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<AndroidView>(find.byType(AndroidView)).creationParams,
        contains('edited-packet'),
      );
    },
  );

  testWidgets('opening a gift updates the same live HTML floor', (
    tester,
  ) async {
    final remote = _RichTestRemote();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const codec = StandardMethodCodec();
    const message = RichMessage.card(
      id: 'test-reveal',
      templateId: 'gift',
      name: '礼物',
      title: '山茶花',
      note: '',
      reveal: true,
    );
    int? viewId;
    var created = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method != 'create') return null;
      viewId = (call.arguments as Map)['id'] as int;
      created++;
      return viewId! + 1;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RichCardView(message: message, remote: remote),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final floor = MethodChannel('$richHtmlViewType/$viewId');
    final commands = <String>[];
    messenger.setMockMethodCallHandler(floor, (call) async {
      commands.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(floor, null));
    await messenger.handlePlatformMessage(
      floor.name,
      codec.encodeMethodCall(const MethodCall('open')),
      null,
    );
    await tester.pumpAndSettle();
    expect(await RichCardActions.opened(message.id), true);
    expect(commands, ['opened']);
    expect(created, 1);
  });
}

class _RichTestChat extends ChatState {
  _RichTestChat(this.dshConnection) : super(const PreviewStore());
  @override
  final DshRemote dshConnection;
}

class _RichViews {
  _RichViews(WidgetTester tester)
    : messenger = tester.binding.defaultBinaryMessenger {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'resize') return call.arguments;
      if (call.method != 'create') return null;
      final id = (call.arguments as Map)['id'] as int;
      channel = MethodChannel('$richHtmlViewType/$id');
      final createdChannel = channel;
      created++;
      messenger.setMockMethodCallHandler(createdChannel, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(createdChannel, null),
      );
      return id + 1;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
  }

  final TestDefaultBinaryMessenger messenger;
  late MethodChannel channel;
  final calls = <String>[];
  int created = 0;

  Future<void> event(String method, [int? height]) =>
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, height),
        ),
        null,
      );
}

class _CardComposerChat extends ChatState {
  _CardComposerChat(this.dshConnection) : super(const PreviewStore());

  @override
  final DshRemote dshConnection;
}

final class _DrawingPreferences extends InMemorySharedPreferencesAsync {
  _DrawingPreferences() : super.empty();

  int drawingWrites = 0;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) {
    if (key == 'co-draw.board.drawing-test') drawingWrites++;
    return super.setString(key, value, options);
  }
}

class _RichTestRemote implements DshRemote {
  @override
  ({String url, Map<String, String> headers}) stickerImage(String id) =>
      (url: 'http://localhost/stickers/$id', headers: const {});

  final numbers = <int>[];
  @override
  Future<String?> resolveListedSticker(
    String sessionId,
    String requestId,
    int number,
  ) async {
    expect((sessionId, requestId), ('room', 'input'));
    numbers.add(number);
    return '0123456789abcdef0123456789abcdef';
  }

  int resolves = 0;
  @override
  Future<bool> resolveSticker(
    String sessionId,
    String requestId,
    String id,
    String proof,
  ) async =>
      sessionId == 'room' &&
      requestId == 'input' &&
      proof == 'abcdefghijklmnopqrstuv';
  @override
  Future<Object?> resolveRichMessage(
    String sessionId,
    String requestId,
    String id,
  ) async {
    expect((sessionId, requestId, id), ('room', 'input', _gift.id));
    resolves++;
    return _gift.toJson();
  }

  bool richMessagesEnabled = false;
  Map<String, Object?>? saved;
  Map<String, Map<String, Object?>> templateSources = const {};
  List<Map<String, Object?>> templates = const [];
  int templateReads = 0;
  final toggles = <(String, bool)>[];
  int drawingRequests = 0;
  int drawingCapabilityChecks = 0;
  bool drawingVision = false;
  Uint8List? lastDrawingPreview;
  Completer<void>? drawingRequestStarted;
  Completer<void>? drawingReplyGate;
  List<Map<String, Object?>>? lastDrawing;

  @override
  Future<bool> canSeeDrawing(String sessionId, Future<void> cancelled) async {
    drawingCapabilityChecks++;
    return drawingVision;
  }

  static const draw = {
    'id': 'draw',
    'name': '一起画画',
    'description': '一起涂鸦',
    'action': 'co-draw',
  };

  @override
  Future<Object?> addRichCardTemplate(String id) async {
    if (id != 'draw') return null;
    templates = [...templates, draw];
    return draw;
  }

  @override
  Future<Map<String, Object?>> relayDrawing({
    required String sessionId,
    required String role,
    required String description,
    required String note,
    required List<Map<String, Object?>> strokes,
    Uint8List? previewPng,
    Future<void>? cancelled,
  }) async {
    drawingRequests++;
    lastDrawing = strokes;
    lastDrawingPreview = previewPng;
    drawingRequestStarted?.complete();
    await drawingReplyGate?.future;
    return {
      'note': '我添了颗星星',
      'strokes': [
        {
          'tool': 'pen',
          'color': 0xe86b5b,
          'width': 3,
          'points': [
            [.1, .1],
            [.3, .2],
            [.2, .4],
          ],
        },
      ],
    };
  }

  @override
  Future<void> setRichCardTemplateActive(
    String id,
    bool active, {
    String? expectedRevision,
  }) async {
    toggles.add((id, active));
    templates = [
      for (final template in templates)
        if (template['id'] == id) {...template, 'active': active} else template,
    ];
  }

  @override
  Future<Object?> richCardTemplate(String id) async {
    templateReads++;
    return templateSources[id] ??
        {
          'id': id,
          'name': '卡片',
          'description': '',
          'html': '<p>{{title}}</p>',
          'action': 'none',
        };
  }

  @override
  Future<Map<String, Object?>> richMessageSettings() async => {
    'enabled': richMessagesEnabled,
    'templates': templates,
  };

  @override
  Future<Object?> saveRichCardTemplate(Map<String, Object?> template) async {
    saved = template;
    return {
      'id': '0123456789abcdef',
      'action':
          templates
              .where((item) => item['id'] == template['id'])
              .firstOrNull?['action'] ??
          'none',
      ...template,
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
