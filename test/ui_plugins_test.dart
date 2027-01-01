import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:relink/chat_conversation_body.dart';
import 'package:relink/model_providers.dart';
import 'package:relink/chat_mist.dart'
    show ChatEdgeHaze, messageHorizontalInset;
import 'package:relink/chat_display.dart';
import 'package:relink/chat_model_picker.dart';
import 'package:relink/chat_screen_provider.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/workspace_location.dart';
import 'package:relink/composer.dart';
import 'package:relink/composer_geometry.dart' show ComposerKeyboard;
import 'package:relink/companion_reply.dart';
import 'package:relink/model_identity.dart';
import 'package:relink/controls.dart'
    show RoundAction, RpIcon, RelinkToggle, accent;
import 'package:relink/dsh_remote.dart';
import 'package:relink/interactive_cards.dart';
import 'package:relink/plugins.dart';
import 'package:relink/display_settings.dart';
import 'package:relink/design_widgets.dart' show RoleAvatar;
import 'package:relink/main.dart';
import 'package:relink/message_frame.dart';
import 'package:relink/reply_mode_segment.dart';
import 'package:relink/reply_waiting.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/state_providers.dart';
import 'package:relink/timeline_viewport.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart'
    show
        OffsetLayer,
        RenderRepaintBoundary,
        RenderBackdropFilter,
        RenderViewport,
        debugDisableShadows,
        debugOnProfilePaint,
        debugPrintLayouts;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'credential_input_checks.dart';

void main() {
  testWidgets(
    'the sidebar opens clean libraries and returns to the same drawer',
    (tester) async {
      tester.view.physicalSize = const Size(374, 818);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.reset);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final chat = ChatState(MemoryStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('侧边栏'));
      await tester.pumpAndSettle();
      final drawer = find.byKey(const ValueKey('lobby-sidebar'));
      final element = tester.element(drawer);
      await tester.tap(find.text('连接器'));
      await tester.pumpAndSettle();
      expect(find.text('请先连接 DSH'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.element(drawer), same(element));
      expect(find.text('表情包'), findsNothing);
      await tester.tap(find.text('互动卡片'));
      await tester.pumpAndSettle();
      expect(find.text('还没安装互动卡片，去「模板」挑一张吧'), findsOneWidget);
      expect(find.text('买杯热奶茶，别冻着'), findsNothing);
      expect(find.byKey(const ValueKey('draw')), findsNothing);
      await tester.tap(find.text('模板'));
      await tester.pumpAndSettle();
      expect(find.text('已添加'), findsNothing);
      expect(find.byKey(const ValueKey('listen')), findsNothing);
      expect(find.text('买杯热奶茶，别冻着'), findsOneWidget);
      expect(find.byKey(const ValueKey('draw')), findsOneWidget);
      expect(find.bySemanticsLabel('开关 互动卡片'), findsNothing);
      expect(find.byType(AndroidView), findsNothing);
      await tester.tap(find.bySemanticsLabel('搜索模板'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '一起画画');
      await tester.pumpAndSettle();
      expect(find.text('买杯热奶茶，别冻着'), findsNothing);
      expect(find.byKey(const ValueKey('draw')), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加模板'));
      await tester.pumpAndSettle();
      expect(find.text('导入模板').hitTestable(), findsOneWidget);
      expect(find.text('自己新建').hitTestable(), findsOneWidget);
      expect(find.text('试玩'), findsNothing);
      await tester.tapAt(const Offset(16, 100));
      await tester.pumpAndSettle();
      await tester.tap(find.text('领取红包'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('拆开红包'));
      await tester.pumpAndSettle();
      expect(find.text('红包详情'), findsOneWidget);
      expect(find.text('Relink的红包'), findsOneWidget);
      expect(find.text('已存入零钱'), findsOneWidget);
      expect(find.text('已领取 1/1 个'), findsOneWidget);
      expect(find.text('52.00元'), findsOneWidget);
      final receiptClock = find.textContaining(RegExp(r'^\d{2}:\d{2}$'));
      final receiptTime = tester.widget<Text>(receiptClock).data;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('已领取'), findsOneWidget);
      await tester.tap(find.text('已领取'));
      await tester.pumpAndSettle();
      expect(find.text('红包详情'), findsOneWidget);
      expect(tester.widget<Text>(receiptClock).data, receiptTime);
      expect(find.bySemanticsLabel('拆开红包'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.element(drawer), same(element));
    },
  );

  testWidgets(
    'the sidebar opens installed plugins and downloads only on demand',
    (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 818);
      addTearDown(tester.view.reset);
      final chat = ChatState(MemoryStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('插件').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('离线翻译'), findsNothing);
      final stickerRow = tester.getCenter(find.text('表情包'));
      final cardsRow = tester.getCenter(find.text('互动卡片'));
      expect(stickerRow.dx, cardsRow.dx);
      expect(cardsRow.dy - stickerRow.dy, closeTo(48, 1));
      expect(find.bySemanticsLabel('开关 表情包'), findsNothing);
      expect(find.bySemanticsLabel('开关 互动卡片'), findsNothing);
      expect(find.text('内置功能'), findsOneWidget);
      expect(find.text('扩展插件'), findsOneWidget);
      expect(find.text('添加 MCP 服务器'), findsNothing);
      expect(find.text('创作工作室'), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      expect(find.text('离线翻译'), findsNothing);
      expect(find.text('思考过程机器翻译'), findsOneWidget);
      expect(find.text('语音朗读'), findsOneWidget);
    },
  );

  for (final cards in [true, false]) {
    testWidgets(
      '${cards ? 'card' : 'plugin'} search replaces the header without moving the list',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final chat = ChatState(MemoryStore());
        addTearDown(chat.dispose);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData(
                brightness: cards ? Brightness.light : Brightness.dark,
              ),
              home: cards
                  ? InteractiveCardsDestination(chat: chat)
                  : PluginsPage(chat: chat),
            ),
          ),
        );
        await tester.pump();
        if (cards) {
          await tester.tap(find.text('模板'));
          await tester.pump();
        }
        final search = find.bySemanticsLabel(cards ? '搜索模板' : '搜索');
        final list = find.byType(ListView);
        final closedTop = tester.getTopLeft(list).dy;
        final listWidget = tester.widget(list);
        final field = find.byType(TextField);
        await tester.tap(search);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.testTextInput.isVisible, isTrue);
        expect(tester.getTopLeft(list).dy, closedTop);
        expect(tester.widget(list), same(listWidget));
        final surface = find.byKey(const ValueKey('library-search-field'));
        expect(tester.getSize(surface).height, 40);
        expect(tester.getTopLeft(surface).dx, 16);
        expect(
          tester.getCenter(surface).dy,
          closeTo(tester.getCenter(find.text('取消')).dy, 1),
        );
        final editor = tester.state(find.byType(EditableText));
        await tester.enterText(field, cards ? '一起画画' : 'zzzz');
        await tester.pump();
        expect(find.text(cards ? '买杯热奶茶，别冻着' : '安装扩展插件'), findsNothing);
        expect(tester.state(find.byType(EditableText)), same(editor));
        await tester.tap(find.text('取消'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(field, findsNothing);
        expect(tester.getTopLeft(list).dy, closedTop);
        expect(find.text(cards ? '买杯热奶茶，别冻着' : '安装扩展插件'), findsOneWidget);
      },
    );
  }

  testWidgets('chat phone action follows the connected role only', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final host = _PluginCatalogRemote()..phoneEnabled = true;
    addTearDown(() => unawaited(host._serverChanges.close()));
    final chat = _PreviewChat(host);
    addTearDown(chat.dispose);
    final id = chat.roleIdFor('小雨');
    host.grants.add(id);
    const channel = MethodChannel('relink/phone');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    var step = 'connect';
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return {'step': step};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> push(String next) async {
      step = next;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('state', {'step': step})),
        (_) {},
      );
      await tester.pump();
    }

    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小雨'));
    await tester.pumpAndSettle();
    final phone = find.bySemanticsLabel('查看虚拟屏');
    final history = find.bySemanticsLabel('聊天记录');
    final menu = tester.getRect(history);
    final pill = find.byKey(const ValueKey('chat-phone-pill'));
    expect(pill, findsNothing);
    expect(phone, findsNothing);
    expect(host.roleReads, isEmpty);
    await push('ready');
    expect(phone, findsNothing);
    await push('connect');
    host.phoneConnected = true;
    await push('ready');
    await tester.pump(const Duration(milliseconds: 90));
    expect(phone, findsOneWidget);
    expect(tester.getRect(history), menu);
    final opening = tester.getRect(pill);
    expect(opening.right, menu.right);
    expect(opening.width, greaterThan(menu.width));
    await tester.pumpAndSettle();
    final connected = tester.getRect(pill);
    expect(connected.width, greaterThan(opening.width));
    expect(connected, tester.getRect(phone).expandToInclude(menu));
    final shell = tester.widget<DecoratedBox>(pill).decoration as BoxDecoration;
    expect(shell.borderRadius, BorderRadius.circular(99));
    expect(shell.border, isNull);
    for (final icon in [phone, history]) {
      expect(
        find.descendant(of: icon, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
    }
    final action = tester.element(phone);
    final editor = tester.element(find.byType(EditableText));
    expect(tester.getRect(phone).right, lessThan(menu.left));
    expect(tester.getSize(phone), menu.size);
    expect(
      tester.getRect(phone).left,
      greaterThan(tester.getRect(find.bySemanticsLabel('打开角色页')).right),
    );
    final oldPaint = debugOnProfilePaint;
    final oldBuild = debugOnRebuildDirtyWidget;
    final button = tester.renderObject(phone);
    var builds = 0;
    var paints = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element == action || element == editor) builds++;
    };
    debugOnProfilePaint = (object) {
      if (identical(object, button)) paints++;
    };
    try {
      for (var i = 0; i < 8; i++) {
        await push('ready');
      }
    } finally {
      debugOnProfilePaint = oldPaint;
      debugOnRebuildDirtyWidget = oldBuild;
    }
    expect([builds, paints], [0, 0]);
    expect(tester.element(phone), same(action));
    expect(tester.element(find.byType(EditableText)), same(editor));
    expect(host.roleReads, [id, id]);
    expect(calls, ['status']);
    await tester.showKeyboard(find.byType(EditableText));
    await tester.pumpAndSettle();
    final input = tester.widget<EditableText>(find.byType(EditableText));
    input.controller.value = const TextEditingValue(
      text: '边看边写',
      selection: TextSelection(baseOffset: 1, extentOffset: 3),
    );
    await tester.pumpAndSettle();
    await tester.tap(phone);
    await tester.pumpAndSettle();
    expect(calls, ['status', 'preview']);
    expect(input.focusNode.hasFocus, isTrue);
    expect(
      input.controller.selection,
      const TextSelection(baseOffset: 1, extentOffset: 3),
    );
    expect(tester.element(find.byType(EditableText)), same(editor));
    await push('start');
    expect(calls.last, 'hidePreview');
    input.focusNode.unfocus();
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(phone, findsNothing);
    expect(tester.getRect(history), menu);
    host.grants.clear();
    await push('ready');
    await tester.pumpAndSettle();
    expect(phone, findsNothing);
    await tester.tap(find.bySemanticsLabel('打开角色页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.bySemanticsLabel('专属设备'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('开关 允许该角色操控手机'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('关闭角色页'));
    await tester.pumpAndSettle();
    expect(phone, findsOneWidget);
    tester.view.physicalSize = const Size(320, 700);
    chat.setPortraitSize(0);
    chat.setAppearance(Appearance.dark);
    await tester.pumpAndSettle();
    final compact = tester.getRect(pill);
    expect(compact.height, 40);
    expect(
      (tester.widget<DecoratedBox>(pill).decoration as BoxDecoration).border,
      isNull,
    );
    expect(compact.contains(tester.getCenter(phone)), isTrue);
    expect(compact.contains(tester.getCenter(history)), isTrue);
    expect(
      tester.getRect(find.text('小雨').last).right,
      lessThan(tester.getRect(phone).left),
    );
    await tester.tap(phone);
    await tester.pumpAndSettle();
    expect(calls.last, 'preview');
    await tester.pumpWidget(const SizedBox());
    expect(calls.last, 'hidePreview');
  });

  testWidgets(
    'phone control grants are local to the viewed role and survive a tab reopen',
    (tester) async {
      final host = _PluginCatalogRemote()..phoneEnabled = true;
      addTearDown(() => unawaited(host._serverChanges.close()));
      final chat = _PluginCatalogChat(host, local: true);
      addTearDown(chat.dispose);
      const channel = MethodChannel('relink/phone');
      final messenger = tester.binding.defaultBinaryMessenger;
      final actions = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        actions.add(call.method);
        return {'step': 'ready'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> open(String name) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RolePhoneSettings(chat: chat, name: name),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final toggle = find.bySemanticsLabel('开关 允许该角色操控手机');
      await open('纸鸢');
      expect(find.text('查看虚拟屏'), findsNothing);
      final first = chat.roleIdFor('纸鸢');
      await open('纸鸢');
      expect(host.roleReads, [first]);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(host.grants, {first});
      expect(find.text('查看虚拟屏'), findsOneWidget);
      await tester.tap(find.text('查看虚拟屏'));
      await tester.pumpAndSettle();
      expect(actions.where((m) => m == 'preview'), hasLength(1));
      await open('白鸢');
      expect(find.text('查看虚拟屏'), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await open('纸鸢');
      expect(find.text('查看虚拟屏'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(host.grants, {chat.roleIdFor('白鸢')});
      expect(host.phoneChanges, isEmpty);
      expect(host.roleReads, [first, chat.roleIdFor('白鸢'), first]);
    },
  );

  testWidgets(
    'plugin skeleton waits only for inventory and keeps data on refresh',
    (tester) async {
      final host = _PluginCatalogRemote()..bundlesGate = Completer<void>();
      addTearDown(() => unawaited(host._serverChanges.close()));
      final chat = _PluginCatalogChat(host);
      addTearDown(chat.dispose);
      await tester.pumpWidget(MaterialApp(home: PluginsPage(chat: chat)));
      final skeleton = find.byKey(const ValueKey('catalog-skeleton'));
      await tester.pumpAndSettle();
      expect(skeleton, findsOneWidget);
      expect(find.text('表情包'), findsNothing);
      expect(find.text('模板一'), findsNothing);
      expect(find.byType(RelinkToggle), findsNothing);
      final placeholder = tester.widget(skeleton);
      await tester.tap(find.bySemanticsLabel('搜索'));
      await tester.pumpAndSettle();
      for (final query in ['模', '模板', '模板一', '模板']) {
        await tester.enterText(find.byType(TextField), query);
        await tester.pump();
        expect(tester.widget(skeleton), same(placeholder));
      }
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      host.bundlesGate!.complete();
      await tester.pumpAndSettle();
      expect(skeleton, findsNothing);
      expect(find.text('模板一'), findsOneWidget);
      expect(find.text('表情包'), findsOneWidget);
      expect(host.calls, ['list']);
      expect((host.cardReads, host.stickerReads), (1, 1));
      host.bundlesGate = Completer<void>();
      await tester.tap(find.bySemanticsLabel('刷新插件'));
      await tester.pump();
      expect(find.text('模板一'), findsOneWidget);
      expect(skeleton, findsNothing);
      host.bundlesGate!.complete();
      await tester.pumpAndSettle();
      expect(host.calls, ['list', 'list']);
      expect((host.cardReads, host.stickerReads), (2, 2));
    },
  );

  testWidgets('reader edits only the active DeepSeek role without changing service defaults', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.reset);
    final host = _BuiltinHost();
    addTearDown(() => unawaited(host._serverChanges.close()));
    final chat = _ReaderChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: PluginsPage(chat: chat))));
    await tester.pumpAndSettle();
    Future<void> tap(String name) async {
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }
    await tap('更多');
    await tap('语音朗读');
    expect(find.text('停用插件'), findsNothing);
    await tap('tide');
    await tap('stella');
    await tap('保存');
    expect(chat.savedRole('甲')!.accountVoice?.id, 'stella');
    expect(chat.savedRole('乙')!.accountVoice?.id, 'tide');
    expect(host.writes, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap('语音朗读');
    expect(find.text('stella'), findsOneWidget);
    expect(host.reads, 2);
  });

  testWidgets('plugin switches share state and read once across search and more', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.reset);
    final host = _PluginCatalogRemote();
    addTearDown(() => unawaited(host._serverChanges.close()));
    final chat = _PluginCatalogChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(MaterialApp(home: PluginsPage(chat: chat)));
    await tester.pumpAndSettle();
    Finder toggle(String name) => find.byWidgetPredicate(
      (w) => w is RelinkToggle && w.label == '开关 $name',
    );
    RelinkToggle read(String name) => tester.widget<RelinkToggle>(toggle(name));
    final other = read('互动卡片');
    await tester.tap(toggle('表情包'));
    await tester.pumpAndSettle();
    expect(read('表情包').value, isFalse);
    expect(read('互动卡片'), same(other));
    expect(host.stickerChanges, [false]);
    await tester.tap(find.bySemanticsLabel('搜索'));
    await tester.pumpAndSettle();
    for (final query in ['卡', '表', '表情', '表情包']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pump();
    }
    expect(read('表情包').value, isFalse);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更多'));
    await tester.pumpAndSettle();
    expect(read('表情包').value, isFalse);
    for (final title in ['语音朗读','网页搜索与获取','子智能体','Agent 循环','终端','会话标题']) {
      final fixed = read(title);
      expect(fixed.value, isTrue);
      expect(fixed.onTap, isNull);
      expect(fixed.muted, isTrue);
      expect(tester.getTopLeft(toggle(title)).dy,
        greaterThan(tester.getTopLeft(toggle('思考过程机器翻译')).dy));
    }
    await tester.tap(toggle('网页搜索与获取'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('内置功能'), findsOneWidget);
    await tester.tap(find.text('表情包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用插件'));
    await tester.pumpAndSettle();
    for (var i=0;i<2;i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(read('表情包').value,isTrue);
    }
    expect((host.cardReads, host.stickerReads), (1, 1));
    expect(host.stickerChanges, [false, true]);
    expect(host.calls, ['list']);
  });

  testWidgets('plugin skeleton snapshot never replaces edits after scrolling', (
    tester,
  ) async {
    final host = _PluginCatalogRemote();
    for (var i = 0; i < 40; i++) {
      host.entries['extra$i'] = _PluginCatalogRemote._entry('extra$i', '扩展 $i');
    }
    addTearDown(() => unawaited(host._serverChanges.close()));
    final chat = _PluginCatalogChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(MaterialApp(home: PluginsPage(chat: chat)));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('开关 表情包'), findsOneWidget);
    Future<void> change(String label)async{
      await tester.tap(find.text('表情包'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await change('停用插件');
    final position = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    position.jumpTo(1600);
    await tester.pumpAndSettle();
    expect(find.text('表情包').hitTestable(), findsNothing);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(host.stickerReads,1);
    await change('启用插件');
    expect(host.stickerChanges,[false,true]);
    expect((host.cardReads,host.stickerReads),(1,1));
  });

  testWidgets('plugin detail retries only its own status', (tester)async{
    final host = _PluginCatalogRemote()..cardsGate = Completer<void>();
    addTearDown(() => unawaited(host._serverChanges.close()));
    final chat = _PluginCatalogChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(MaterialApp(home: PluginsPage(chat: chat)));
    await tester.pumpAndSettle();
    expect(host.cardReads,1);
    expect(find.bySemanticsLabel('开关 互动卡片'), findsNothing);
    host.cardsGate!.completeError(Exception('unavailable'));
    await tester.pumpAndSettle();
    final retry = find.byTooltip('重试');
    expect(retry, findsOneWidget);
    host.cardsGate = null;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect((host.cardReads, host.stickerReads), (2, 1));
    expect(host.calls, ['list']);
  });

  for (final slow in ['servers', 'bundles']) {
    testWidgets('connector skeleton waits for $slow without resubscribing', (
      tester,
    ) async {
      final host = _PluginCatalogRemote();
      final gate = Completer<void>();
      if (slow == 'servers') {
        host.serversGate = gate;
      } else {
        host.bundlesGate = gate;
      }
      addTearDown(() => unawaited(host._serverChanges.close()));
      final chat = _PluginCatalogChat(host);
      addTearDown(chat.dispose);
      await tester.pumpWidget(MaterialApp(home: ConnectorsPage(chat: chat)));
      await tester.pumpAndSettle();
      final skeleton = find.byKey(const ValueKey('catalog-skeleton'));
      expect(skeleton, findsOneWidget);
      expect(find.text('测试连接器'), findsNothing);
      expect(find.text('添加 MCP 服务器'), findsNothing);
      expect(host.calls, unorderedEquals(['list', 'watchServers']));
      gate.complete();
      await tester.pumpAndSettle();
      expect(skeleton, findsNothing);
      expect(find.text('测试连接器'), findsOneWidget);
      expect(find.text('添加 MCP 服务器'), findsOneWidget);
      expect(host.calls, unorderedEquals(['list', 'watchServers']));
    });
  }

  testWidgets('connector reentry paints the last list before either response', (
    tester,
  ) async {
    final host = _PluginCatalogRemote();
    final other = _PluginCatalogRemote();
    final chat = _PluginCatalogChat(host);
    final second = _PluginCatalogChat(other);
    for (final remote in [host, other]) {
      addTearDown(() => unawaited(remote._serverChanges.close()));
    }
    addTearDown(chat.dispose);
    addTearDown(second.dispose);
    final skeleton = find.byKey(const ValueKey('catalog-skeleton'));
    Future<void> open(ChatState state) =>
        tester.pumpWidget(MaterialApp(home: ConnectorsPage(chat: state)));
    await open(chat);
    expect(skeleton, findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('添加 MCP 服务器'), findsOneWidget);
    for (final populated in [false, true]) {
      if (populated) {
        await host.saveMcpServer({
          'name': 'weather',
          'transport': 'streamable-http',
          'url': 'https://example.test/mcp',
        }, '0');
        await tester.pumpAndSettle();
        expect(find.text('weather'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      expect(host._serverChanges.hasListener, isFalse);
      host.serversGate = Completer<void>();
      host.bundlesGate = Completer<void>();
      await open(chat);
      expect(skeleton, findsNothing);
      expect(find.text('测试连接器'), findsOneWidget);
      expect(find.text('添加 MCP 服务器'), findsOneWidget);
      expect(find.text('weather'), populated ? findsOneWidget : findsNothing);
      final add = tester.widget(find.text('添加 MCP 服务器'));
      host.bundlesGate!.complete();
      await tester.pumpAndSettle();
      expect(skeleton, findsNothing);
      host.serversGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.widget(find.text('添加 MCP 服务器')), same(add));
      expect(host._serverChanges.hasListener, isTrue);
    }
    expect(host.calls.where((c) => c == 'list'), hasLength(3));
    expect(host.calls.where((c) => c == 'watchServers'), hasLength(3));
    host._servers['weather']!.addAll({'state': 'failed', 'error': '服务已断开'});
    host._serverChanges.add(host._snapshot());
    await tester.pumpAndSettle();
    expect(find.text('服务已断开'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await host.removeMcpServer('weather', '1');
    host.bundlesGate = Completer<void>();
    await open(chat);
    expect(find.text('weather'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(skeleton, findsNothing);
    expect(find.text('测试连接器'), findsOneWidget);
    expect(find.text('weather'), findsNothing);
    host.bundlesGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('weather'), findsNothing);
    await open(second);
    expect(skeleton, findsOneWidget);
    expect(find.text('测试连接器'), findsNothing);
    await tester.pumpAndSettle();
    expect(host._serverChanges.hasListener, isFalse);
    expect(other._serverChanges.hasListener, isTrue);
  });

  testWidgets('phone control toggle only updates its local plugin row', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 860);
    addTearDown(tester.view.reset);
    final host = _PluginCatalogRemote();
    addTearDown(() => unawaited(host._serverChanges.close()));
    final chat = _PluginCatalogChat(host, local: true);
    addTearDown(chat.dispose);
    const native = MethodChannel('relink/phone');
    final messenger = tester.binding.defaultBinaryMessenger;
    var step = 'install';
    final actions = <String>[];
    messenger.setMockMethodCallHandler(native, (call) async {
      actions.add(call.method);
      if (call.method == 'authorize') step = 'denied';
      return {'step': step};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));
    Future<void> resume(String state) async {
      step = state;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(MaterialApp(home: PluginsPage(chat: chat)));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('开关 自动手机操作'),findsOneWidget);
    expect(host.phoneChanges,[null]);
    final stickers = tester.widget(find.text('表情包'));
    await tester.tap(find.text('自动手机操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用插件'));
    await tester.pumpAndSettle();
    expect(find.text('去官网下载'), findsOneWidget);
    expect(find.textContaining('adb shell'), findsNothing);
    await resume('start');
    expect(find.text('打开 Shizuku'), findsOneWidget);
    await tester.tap(find.text('打开 Shizuku'));
    await tester.pumpAndSettle();
    await resume('permission');
    await tester.tap(find.text('请求授权'));
    await tester.pumpAndSettle();
    expect(find.text('打开 Shizuku'), findsOneWidget);
    await resume('connect');
    await resume('ready');
    expect(find.text('显示虚拟屏'), findsOneWidget);
    expect(find.text('选择应用'), findsNothing);
    await resume('start');
    await resume('ready');
    expect(find.text('显示虚拟屏'), findsOneWidget);
    expect(actions.where((a) => a == 'authorize').length, 1);
    expect(actions.where((a) => a == 'apps' || a == 'select'), isEmpty);
    await tester.tap(find.text('显示虚拟屏'));
    await tester.pumpAndSettle();
    expect(actions.where((a) => a == 'preview').length, 1);
    expect(tester.widget(find.text('表情包')),same(stickers));
    await tester.tap(find.text('自动手机操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('停用插件'));
    await tester.pumpAndSettle();
    expect(host.phoneChanges,[null,true,false]);
    expect(host.stickerReads,1);
    expect(host.calls.where((call) => call == 'list').length, 1);
  });

  testWidgets('built-in pages read on demand and save only changed settings', (tester) async {
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(360,760);
    addTearDown(tester.view.reset);
    final host=_BuiltinHost();
    addTearDown(()=>unawaited(host._serverChanges.close()));
    final chat=_PluginCatalogChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(ProviderScope(child:MaterialApp(home:PluginsPage(chat:chat))));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target=find.text(label).last;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(host.reads,0);
    await tap('更多');
    await tap('网页搜索与获取');
    expect(host.reads,1);
    await tap('自动选择');
    await tap('DeepSeek Search API');
    await tap('本机直接获取');
    await tap('DeepSeek Fetch API');
    expect(host.reads,1);
    await tap('保存');
    expect(host.writes,['web.searchProvider','web.fetchProvider']);
    await back();
    await tap('网页搜索与获取');
    expect(find.text('DeepSeek Fetch API'),findsOneWidget);
    await tap('DeepSeek Search API');
    await tap('自动选择');
    await tap('保存');
    expect(host.docs['web']!.containsKey('searchProvider'),false);
    await back();
    await tap('子智能体');
    final depth=find.byKey(const ValueKey('maxDepth'));
    await tester.enterText(depth,'-1');
    await tap('保存');
    expect(host.writes.length,3);
    await tester.enterText(depth,'3');
    await tap('与父 Agent 相同');
    await tap('示例 · 本机');
    await tap('允许 Agent 为子智能体选择模型');
    await tap('示例 · 本机');
    await tap('保存');
    expect(host.docs['subagent']!['maxDepth'],3);
    final selection=host.docs['subagent-model-selection-settings']!;
    expect(selection['enabled'],true);
    expect(selection['allowedModels'],[selection['defaultModel']]);
    await back();
    for(final (title,field) in [('Agent 循环','并行工具调用数'),('终端','最大输出（字节）'),('会话标题','用模型生成会话标题')]){
      await tap(title);
      expect(find.text(field),findsOneWidget);
      await back();
    }
    expect(host.reads,6);
    expect(host.providers,2);
    expect(host.catalogs,2);
    expect(find.bySemanticsLabel('开关 角色记忆'), findsOneWidget);
    await tap('角色记忆');
    await tap('停用插件');
    expect(host.flags['memory'],false);
    expect(find.text('选择角色'),findsNothing);
    await back();
    await tap('思考过程机器翻译');
    await tap('Bing');
    expect(find.text('Google'),findsOneWidget);
    await tap('所选模型');
    await tester.enterText(find.byType(TextFormField),'ja');
    expect(find.text('默认（Off）'),findsOneWidget);
    await tap('默认（Off）');
    expect(find.text('极高'),findsNothing);
    await tap('中');
    expect(host.docs['auxiliary-model-translation']!['reasoningEffort'],'medium');
    expect(host.docs['cot-translation']!['provider'],'bing');
    await tap('使用辅助模型');
    await tap('普通 · 本机');
    expect(host.docs['auxiliary-model-translation']!.containsKey('reasoningEffort'),isFalse);
    final unavailable=find.ancestor(of:find.text('默认'),matching:find.byType(ListTile));
    expect(tester.widget<ListTile>(unavailable).enabled,false);
    await tap('普通 · 本机');
    await tap('使用主模型');
    await tap('使用主模型');
    await tap('示例 · 本机');
    await tap('默认（Off）');
    await tap('中');
    expect(host.docs['auxiliary-model-translation']!['reasoningEffort'],'medium');
    expect(host.docs['cot-translation']!['targetLanguage'],'auto');
    await tap('保存');
    expect(host.docs['cot-translation'],{'provider':'llm','targetLanguage':'ja'});
    expect(host.docs['auxiliary-model-translation'],{'model':{'provider':'local','model':'sample'},'reasoningEffort':'medium'});
    await back();
    await tap('语音朗读');
    await tap('stella');
    await tap('tide');
    await tap('保存');
    expect(host.docs['text-to-speech']!['voice'],'tide');
    expect(host.reads,8);
    expect(host.catalogs,3);
  });

  testWidgets(
    'incompatible plugin is blocked and looks up one compatible upgrade per detail',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      final host = _PluginCatalogRemote();
      addTearDown(() => unawaited(host._serverChanges.close()));
      final chat = _PluginCatalogChat(host);
      addTearDown(chat.dispose);
      host.entries['one']!['error'] = const {
        'code': 'incompatible-version',
        'incompatible': [
          {
            'name': 'one',
            'version': '1.0.0',
            'runtimeVersion': '0.4.0-rc.2',
            'requirements': {'engines.dsh': '^0.2.0-rc.1'},
          },
          {
            'name': 'component',
            'version': '1.0.1',
            'runtimeVersion': '0.4.0-rc.2',
            'requirements': {'@deepseek-ai/dsh-core': '^0.2.0'},
          },
        ],
      };
      host.versionList = const {
        'status': 'listed',
        'registry': 'https://registry.example/',
        'versions': [
          {'version': '3.0.0', 'bundle': true, 'incompatible': {}},
          {'version': '2.2.0', 'bundle': true, 'deprecated': 'retired'},
          {'version': '2.1.0-rc.1', 'bundle': true, 'prerelease': true},
          {'version': '2.0.0', 'bundle': false},
          {'version': '1.5.6', 'bundle': true},
          {'version': '1.5.5', 'bundle': true},
        ],
      };
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: PluginsPage(chat: chat)),
        ),
      );
      await tester.pumpAndSettle();
      expect(host.calls, ['list']);
      final other = tester.widget(find.text('模板二'));
      expect(find.bySemanticsLabel('开关 模板一'), findsNothing);
      await tester.tap(find.text('异常'));
      await tester.pumpAndSettle();
      expect(find.text('插件与当前 DSH 版本不兼容'), findsOneWidget);
      expect(find.text('启用插件'), findsNothing);
      expect(find.text('停用插件'), findsNothing);
      expect(find.textContaining('engines.dsh'), findsNothing);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('查看详情'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'one@1.0.0\nDSH 0.4.0-rc.2\nengines.dsh ^0.2.0-rc.1',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('@deepseek-ai/dsh-core ^0.2.0'),
          findsOneWidget,
        );
        await tester.tap(find.text('收起详情'));
        await tester.pumpAndSettle();
      }
      expect(host.calls, ['list', 'versions:one']);
      expect(host.entries['one']!['enabled'], isTrue);
      await tester.tap(find.text('更新至 v1.5.6'));
      await tester.pumpAndSettle();
      expect(host.calls, ['list', 'versions:one', 'update:one:1.5.6', 'list']);
      expect(host.updateRegistry, 'https://registry.example/');
      expect(find.text('异常'), findsNothing);
      expect(find.bySemanticsLabel('开关 模板一'), findsOneWidget);
      expect(tester.widget(find.text('模板二')), same(other));
    },
  );

  testWidgets(
    'incompatible plugin without an upgrade can be retried or removed',
    (tester) async {
      final host = _PluginCatalogRemote();
      addTearDown(() => unawaited(host._serverChanges.close()));
      final chat = _PluginCatalogChat(host);
      addTearDown(chat.dispose);
      host.entries['one']!['error'] = const {'code': 'incompatible-version'};
      host.entries['two']!['error'] = const {'code': 'operation-error'};
      host.versionList = const {'status': 'refused', 'problem': 'network'};
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: PluginsPage(chat: chat)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('异常'), findsOneWidget);
      await tester.tap(find.text('模板一'));
      await tester.pumpAndSettle();
      expect(find.text('无法检查更新'), findsOneWidget);
      host.versionList = const {
        'status': 'listed',
        'versions': [
          {'version': '2.0.0', 'bundle': true, 'incompatible': {}},
        ],
      };
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('暂无兼容的新版本'), findsOneWidget);
      await tester.tap(find.text('卸载插件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(host.calls, ['list', 'versions:one', 'versions:one']);
      await tester.tap(find.text('卸载插件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卸载'));
      await tester.pumpAndSettle();
      expect(host.calls.last, 'list');
      expect(find.text('模板一'), findsNothing);
      expect(find.text('模板二'), findsOneWidget);
    },
  );

  testWidgets(
    'incompatible connector has no account, toggle or registry lookup',
    (tester) async {
      final host = _PluginCatalogRemote();
      addTearDown(() => unawaited(host._serverChanges.close()));
      final chat = _PluginCatalogChat(host);
      addTearDown(chat.dispose);
      host.entries['official']!
        ..remove('update')
        ..['error'] = const {'code': 'incompatible-version'};
      await tester.pumpWidget(MaterialApp(home: ConnectorsPage(chat: chat)));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('开关 测试连接器'), findsNothing);
      await tester.tap(find.text('异常'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已停止加载此插件'), findsOneWidget);
      expect(find.text('检查更新'), findsNothing);
      expect(find.text('卸载插件'), findsOneWidget);
      expect(
        host.calls.where(
          (c) => c.startsWith('versions:') || c.startsWith('enable:'),
        ),
        isEmpty,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('plugins and experimental connectors use the DSH lifecycle', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 860);
    addTearDown(tester.view.reset);
    final host = _PluginCatalogRemote();
    addTearDown(() => unawaited(host._serverChanges.close()));
    final chat = _PluginCatalogChat(host);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp(home: PluginsPage(chat: chat))),
    );
    await tester.pumpAndSettle();
    expect(host.calls, ['list']);
    expect(find.text('自动手机操作'), findsNothing);
    expect(find.text('模板一'), findsOneWidget);
    expect(find.text('模板四'), findsOneWidget);
    expect(find.text('MCP'), findsNothing);
    expect(find.text('连接器服务'), findsNothing);
    expect(find.text('测试连接器'), findsNothing);
    expect(find.text('全部'), findsNothing);
    expect(find.text('插件'), findsOneWidget);
    final other = find.text('模板二');
    final otherWidget = tester.widget(other);

    expect(find.bySemanticsLabel('开关 模板一'),findsOneWidget);
    await tester.tap(find.text('模板一'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('停用插件'));
    await tester.pumpAndSettle();
    expect(host.calls, ['list', 'enable:one:false', 'list']);
    await tester.tap(find.text('启用插件'));
    await tester.pumpAndSettle();
    expect(host.calls.skip(host.calls.length - 2), ['enable:one:true', 'list']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget(other), same(otherWidget));

    await tester.ensureVisible(find.text('安装'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    for (final label in ['DSH 默认', 'npm 官方源', '国内镜像源']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('安装源'));
    await tester.pumpAndSettle();
    final field = tester.widget(find.byType(TextField));
    await tester.tap(find.text('npm 官方源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('国内镜像源'));
    await tester.pumpAndSettle();
    expect(tester.widget(find.byType(TextField)), same(field));
    final source = tester.widget(find.text('国内镜像源'));
    await tester.enterText(find.byType(TextField), 'probe');
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'probe@1.0.0');
    await tester.pump();
    expect(tester.widget(find.text('国内镜像源')), same(source));
    await tester.tap(find.text('安装').hitTestable().last);
    await tester.pumpAndSettle();
    expect(host.calls.skip(host.calls.length - 2), [
      'install:probe@1.0.0:https://registry.npmmirror.com/',
      'list',
    ]);
    expect(find.text('测试插件'), findsOneWidget);

    await tester.ensureVisible(find.text('测试插件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试插件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新至 v1.1.0'));
    await tester.pumpAndSettle();
    expect(host.calls.skip(host.calls.length - 3), [
      'versions:probe',
      'update:probe:1.1.0',
      'list',
    ]);
    await tester.tap(find.text('测试插件'));
    await tester.pumpAndSettle();
    expect(host.mediaReads, 0);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(PluginsPage, skipOffstage: false)),
      listen: false,
    );
    final catalog = mediaCatalogProvider(host);
    final subscription = container.listen(catalog, (_, _) {});
    await tester.pumpAndSettle();
    expect(container.read(catalog).requireValue['platforms'], isNotEmpty);
    await tester.tap(find.text('卸载插件'));
    await tester.pumpAndSettle();
    expect(host.mediaReads, 1);
    await tester.tap(find.text('卸载'));
    await tester.pumpAndSettle();
    expect(host.mediaReads, 2);
    expect(container.read(catalog).requireValue['platforms'], isEmpty);
    subscription.close();
    expect(host.calls.skip(host.calls.length - 2), ['remove:probe', 'list']);
    expect(find.text('测试插件'), findsNothing);

    expect(find.text('粘贴 JSON'), findsNothing);
    expect(host.calls, isNot(contains('watchServers')));
    await tester.pumpWidget(MaterialApp(home: ConnectorsPage(chat: chat)));
    await tester.pumpAndSettle();
    expect(find.text('测试连接器'), findsOneWidget);
    expect(find.text('模板一'), findsNothing);
    expect(find.text('内置功能'), findsNothing);
    expect(host.calls.where((call) => call == 'watchServers'), hasLength(1));
    expect(find.bySemanticsLabel('开关 连接器服务'), findsNothing);
    expect(find.text('连接器服务'), findsNothing);
    expect(host._serverChanges.hasListener, isTrue);
    await tester.tap(find.text('添加 MCP 服务器'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'weather');
    await tester.enterText(fields.at(1), 'https://example.test/mcp');
    await tester.ensureVisible(find.text('Bearer 令牌'));
    await tester.tap(find.text('Bearer 令牌'));
    await tester.pumpAndSettle();
    await tester.enterText(fields.at(2), 'test-token');
    await tester.pump();
    expectOrdinaryKeyInput(tester, fields.at(2), 'test-token');
    await tester.enterText(fields.at(2), '');
    await tester.tap(find.text('无认证'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('添加请求头'));
    await tester.tap(find.text('添加请求头'));
    await tester.pumpAndSettle();
    final toggle = find.bySemanticsLabel('密钥');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.enterText(fields.last, 'test-header');
    await tester.pump();
    expectOrdinaryKeyInput(tester, fields.last, 'test-header');
    await tester.tap(find.bySemanticsLabel('移除'));
    await tester.pumpAndSettle();
    expect(fields, findsNWidgets(2));
    await tester.ensureVisible(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(host.calls, contains('save:weather:streamable-http:0'));
    expect(find.text('weather'), findsOneWidget);
    final watches = host.calls.where((call) => call == 'watchServers').length;
    await tester.tap(find.bySemanticsLabel('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'wea');
    await tester.pumpAndSettle();
    expect(find.text('测试连接器'), findsNothing);
    expect(find.text('weather'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      host.calls.where((call) => call == 'watchServers'),
      hasLength(watches),
    );
    await tester.tap(find.bySemanticsLabel('开关 weather'));
    await tester.pumpAndSettle();
    expect(host.calls, contains('mcp-enable:weather:false:1'));
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    expect(find.text('Claude Code'), findsOneWidget);
    expect(find.text('from-claude'), findsOneWidget);
    await tester.tap(find.text('导入').hitTestable().last);
    await tester.pumpAndSettle();
    expect(host.calls, contains('import:from-claude:host-digest'));
    expect(find.text('粘贴 JSON'), findsNothing);
    await tester.tap(find.text('weather'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).readOnly,
      isTrue,
    );
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').hitTestable().last);
    await tester.pumpAndSettle();
    expect(host.calls, contains('mcp-remove:weather:2'));
    expect(find.text('weather'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(host._serverChanges.hasListener, isFalse);
  });

  testWidgets('multiline companion sends stay above the focused composer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final chat = _ReplyModeChat(
      MemoryStore(),
      _ModelCatalogRemote(),
      chats: [
        Conversation('old', '小测', [
          for (var i = 0; i < 64; i++)
            Message(
              'history-$i',
              '之前的对话第$i条',
              user: i.isEven,
              companionGroup: 'group',
            ),
        ], dshOrigin: 'fixture:reply-mode'),
      ],
      open: 'old',
    );
    addTearDown(chat.dispose);
    chat.setRoleReplyMode('小测', ReplyMode.companion);
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final field = find.byType(EditableText);
    final editor = tester.state<EditableTextState>(field);
    await tester.showKeyboard(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 282);
    await tester.pumpAndSettle();
    final view = find.byType(TimelineViewport);
    final scroll = tester
        .widget<CustomScrollView>(
          find.descendant(of: view, matching: find.byType(CustomScrollView)),
        )
        .controller!;
    void expectTail() {
      final row = find.byKey(ValueKey(chat.current!.messages.last.id));
      expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, .5));
      final gap = tester.getBottomLeft(view).dy - tester.getBottomLeft(row).dy;
      expect(gap, closeTo(chatMessageBottomGap, .5));
      expect(tester.state<EditableTextState>(field), same(editor));
      expect(editor.widget.focusNode.hasFocus, isTrue);
      expect(editor.widget.controller.text, isEmpty);
    }

    for (final text in [
      '这条消息有四行，\n我还要说第二行\n第三行也应该看得见\n最后一行',
      '这是下一条自然换行的长消息。' * 5,
      '最后一条\n第二行\n第三行',
    ]) {
      await tester.enterText(field, text);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      await tester.tap(find.bySemanticsLabel('发送消息'));
      await tester.pump();
      expect(chat.current!.messages.last.text, text);
      expectTail();
      for (final ms in [16, 48, 96]) {
        await tester.pump(Duration(milliseconds: ms));
        expectTail();
      }
    }
    scroll.jumpTo(scroll.offset - 160);
    await tester.pump();
    final reading = scroll.offset;
    chat.stop();
    await tester.pump(const Duration(milliseconds: 100));
    expect(scroll.offset, closeTo(reading, .5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stopping a queued companion reply keeps its bubbles on reopen', (
    tester,
  ) async {
    final chat = _ReplyModeChat(MemoryStore(), _ModelCatalogRemote());
    addTearDown(chat.dispose);
    chat.setRoleReplyMode('小测', ReplyMode.companion);
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final field = find.byType(EditableText);
    final editor = tester.state<EditableTextState>(field);
    final send = find.bySemanticsLabel('发送消息');
    final stop = find.bySemanticsLabel('停止回复');
    final composer = find.byType(Composer);

    await tester.enterText(field, '第一条');
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pump();
    expect(find.text('第一条'), findsOneWidget);
    expect(chat.reply, isNull);
    final thinking = tester.widget(find.text('正在思考'));
    expect(stop, findsOneWidget);
    final action = find.byWidgetPredicate(
      (widget) => widget is RoundAction && widget.icon == 'stop',
    );
    expect(tester.widget<RoundAction>(action).tint, accent);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.stop_rounded)).color,
      Colors.white,
    );
    final fade = find.ancestor(
      of: action,
      matching: find.byType(FadeTransition),
    );
    expect(tester.widget<FadeTransition>(fade.first).opacity.value, 1);
    expect(tester.state<EditableTextState>(field), same(editor));
    expect(editor.widget.focusNode.hasFocus, isTrue);

    final waitingComposer = tester.widget(composer);
    expect(find.text('努力工作中'), findsNothing);
    await tester.enterText(field, '第二条');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(send, findsOneWidget);
    await tester.tap(send);
    await tester.pump();
    expect(find.text('第二条'), findsOneWidget);
    expect(tester.widget(find.text('正在思考')), same(thinking));
    expect(stop, findsOneWidget);
    expect(tester.widget(composer), same(waitingComposer));
    expect(chat.current!.messages.where((row) => row.pending), hasLength(2));
    expect(chat.reply, isNull);

    await tester.tap(stop);
    await tester.pumpAndSettle();
    expect(find.text('努力工作中'), findsNothing);
    expect(find.text('正在思考'), findsNothing);
    expect(stop, findsNothing);
    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsOneWidget);
    expect(chat.current!.messages.where((row) => row.pending), isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(chat.reply, isNull);
    expect(stop, findsNothing);

    final saved = decodeConversations(encodeConversations(chat.conversations));
    final reopened = _ReplyModeChat(
      MemoryStore(),
      _ModelCatalogRemote(),
      chats: saved,
      open: chat.openId,
    );
    addTearDown(reopened.dispose);
    expect(saved.single.messages.where((row) => row.pending), isEmpty);
    expect(saved.single.messages.where((row) => row.batch != null), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(RelinkApp(chat: reopened, version: 'test'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsOneWidget);
    expect(reopened.reply, isNull);
    expect(stop, findsNothing);
  });

  testWidgets(
    'the chat view tracks reply controls but ignores another record',
    (tester) async {
      final chat = ChatState(
        MemoryStore(),
        saved: const {'open': 'active'},
        chats: const [
          Conversation('active', '小测', [], label: '当前对话'),
          Conversation('other', '许愿', [], label: '另一段对话'),
        ],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();

      final body = find.byType(ChatConversationBody);
      final container = ProviderScope.containerOf(tester.element(body));
      final provider = chatScreenProvider(chat);
      expect(container.read(provider.exists), isTrue);
      final composer = find.byType(Composer);
      final field = find.byWidgetPredicate(
        (widget) => widget is EditableText && !widget.readOnly,
      );
      final editor = tester.state<EditableTextState>(field);
      final initialBody = tester.widget(body);
      final initialComposer = tester.widget(composer);
      chat.rename('other', '另一段已改名');
      await tester.pump();
      expect(tester.widget(body), same(initialBody));
      expect(tester.widget(composer), same(initialComposer));
      chat.togglePin('other');
      await tester.pump();
      expect(tester.widget(body), same(initialBody));
      expect(tester.widget(composer), same(initialComposer));

      await tester.enterText(field, '本地回放');
      await tester.pumpAndSettle();
      final stop = find.bySemanticsLabel('停止回复');
      await tester.tap(find.bySemanticsLabel('发送消息'));
      await tester.pump();
      expect(find.text('正在思考'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      expect(stop, findsOneWidget);
      final activeBody = tester.widget(body);
      final activeComposer = tester.widget(composer);
      final reply = chat.reply!;
      await tester.pump(const Duration(milliseconds: 350));
      for (var piece = 0; piece < 4; piece++) {
        await tester.pump(const Duration(milliseconds: 28));
      }
      expect(reply.text.value, isNotEmpty);
      expect(tester.widget(body), same(activeBody));
      expect(tester.widget(composer), same(activeComposer));

      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(stop, findsNothing);
      final retry = find.bySemanticsLabel('重新生成');
      expect(retry, findsOneWidget);
      await tester.tap(find.bySemanticsLabel('更多消息操作'));
      await tester.pumpAndSettle();
      expect(find.text('在新聊天中创建分支'), findsOneWidget);
      expect(find.text('编辑消息'), findsOneWidget);
      expect(find.text('删除消息'), findsOneWidget);
      expect(find.text('重新生成'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(chat.reply, isNotNull);
      expect(chat.reply, isNot(same(reply)));
      expect(stop, findsOneWidget);
      expect(tester.state<EditableTextState>(field), same(editor));
      chat.stop();
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(body, findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(container.read(provider.exists), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('composer uses model brands and short unknown labels', (
    tester,
  ) async {
    final catalog = Future.value(
      ChatModelCatalog({
        'default': {'provider': 'relay', 'model': 'MiniMax-M2.7'},
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            ChatModelBadge(catalog, null),
            const ChatModelBadge(null, (
              provider: 'custom',
              model: 'UnbrandedModelWithALongName',
              effort: null,
            )),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('默认模型'), findsNothing);
    expect(find.text('Unbrande…'), findsOneWidget);
    expect(find.byTooltip('MiniMax-M2.7'), findsOneWidget);
    expect(tester.getSize(find.byType(SvgPicture)), const Size.square(26));
    expect(
      ModelIdentityIcon.assetFor('relay', model: 'tencent/hunyuan-large'),
      'hunyuan',
    );
    expect(
      ModelIdentityIcon.assetFor('meta', model: 'meta-llama/muse-spark'),
      'muse',
    );
    expect(
      ModelIdentityIcon.assetFor('moonshot', model: 'moonshotai/kimi-k3'),
      'kimi',
    );
    expect(
      ModelIdentityIcon.assetFor('custom', providerName: 'opencode-go'),
      'opencode',
    );
  });

  testWidgets('every bundled model logo decodes', (tester) async {
    await tester.runAsync(() async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final logos = manifest
          .listAssets()
          .where(
            (asset) =>
                asset.startsWith('assets/model-icons/') &&
                asset.endsWith('.svg'),
          )
          .toList();
      expect(logos.length, greaterThan(60));
      for (final asset in logos) {
        final decoded = await vg.loadPicture(SvgAssetLoader(asset), null);
        expect(decoded.size.shortestSide, greaterThan(0), reason: asset);
        decoded.picture.dispose();
      }
    });
  });

  for (final dailyOnly in [false, true])
    testWidgets(
      'organize command saves once without an overlay and opens the archive dailyOnly=$dailyOnly',
      (tester) async {
        final remote = _MemoryRemote()..dailyOnly = dailyOnly;
        final chat = _ReplyModeChat(
          _AttachmentStore(),
          remote,
          open: 'room',
          chats: const [
            Conversation(
              'room',
              '小测',
              [Message('latest', '一起去散步', user: true)],
              dshSession: 's',
              dshOrigin: 'fixture:reply-mode',
            ),
          ],
        );
        chat.setRoleReplyMode('小测', ReplyMode.companion);
        addTearDown(chat.dispose);
        tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
        addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 720);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
        await tester.pumpAndSettle();
        Future<void> tap(Finder f) async {
          await tester.tap(f.hitTestable().first);
          await tester.pumpAndSettle();
        }

        await tap(find.bySemanticsLabel('添加附件'));
        for (final label in ['指令', '整理记忆', '开始整理']) {
          await tap(find.text(label));
        }
        expect(remote.requests, [('s', 'latest')]);
        expect(remote.organizedNames, ('小测', 'User'));
        expect(remote.organizedRole, chat.roleIdFor('小测'));
        expect(find.text('取消整理'), findsNothing);
        expect(find.bySemanticsLabel('添加附件').hitTestable(), findsOneWidget);
        remote.finish.complete();
        await tester.pumpAndSettle();
        if (dailyOnly) {
          expect(find.text('归档 1 条日常点滴'), findsOneWidget);
          await tap(find.text('查看'));
          expect(remote.archiveReads, ['2026/12/19.md']);
          expect(find.text('一起去散步', findRichText: true), findsWidgets);
          await tap(find.bySemanticsLabel('返回'));
          await tester.longPress(
            find.bySemanticsLabel('聊天记录').hitTestable().first,
          );
          await tester.pumpAndSettle();
          await tap(find.text('对话记忆'));
          await tap(find.text('MEMORY.md'));
          expect(find.text('关于我', findRichText: true), findsWidgets);
          expect(find.text('关于你', findRichText: true), findsWidgets);
          expect(find.text('一起去散步', findRichText: true), findsNothing);
          expect(remote.archiveReads, ['2026/12/19.md']);
          expect(find.bySemanticsLabel('编辑文件'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
          return;
        }
        expect(find.text('更新 1 段认知，归档 1 条日常点滴'), findsOneWidget);
        await tap(find.text('查看'));
        expect(find.text('MEMORY.md'), findsOneWidget);
        await tap(find.bySemanticsLabel('显示与排序'));
        expect(find.text('系统文件'), findsNothing);
        expect(find.text('记忆设置'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('MEMORY.md'));
        expect(find.text('关于我', findRichText: true), findsWidgets);
        expect(find.text('关于你', findRichText: true), findsWidgets);
        expect(find.text('喜欢草莓', findRichText: true), findsWidgets);
        await tap(find.bySemanticsLabel('返回'));
        expect(remote.archiveReads, isEmpty);
        await tap(find.text('日常点滴'));
        await tap(find.bySemanticsLabel('显示与排序'));
        await tap(find.text('以网格显示'));
        expect(find.bySemanticsLabel('反转顺序'), findsNothing);
        expect(find.text('名称'), findsNothing);
        await tap(find.bySemanticsLabel('显示与排序'));
        await tap(find.text('按上次打开时间排序'));
        expect(remote.archiveReads, ['']);
        for (final label in ['2026 年', '12 月', '19日.md']) {
          await tap(find.text(label));
        }
        expect(find.text('一起去散步', findRichText: true), findsWidgets);
        expect(remote.archiveReads, ['', '2026', '2026/12', '2026/12/19.md']);
        expect(find.bySemanticsLabel('编辑文件'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

  testWidgets(
    'chat commands and memory open from the header and tray without changing the draft',
    (tester) async {
      final remote = _ModelCatalogRemote();
      final chat = _ReplyModeChat(_AttachmentStore(), remote);
      chat.setRoleReplyMode('小测', ReplyMode.companion);
      addTearDown(chat.dispose);
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.tap(f.hitTestable().first);
        await tester.pumpAndSettle();
      }

      await tester.longPress(find.bySemanticsLabel('聊天记录'));
      await tester.pumpAndSettle();
      await tap(find.text('对话记忆'));
      expect(find.text('MEMORY.md'), findsWidgets);
      await tap(find.bySemanticsLabel('返回'));
      final editor = find.byType(EditableText);
      final original = tester.state<EditableTextState>(editor);
      for (final (label, mode) in [
        ('模型', ReplyMode.companion),
        ('权限', ReplyMode.companion),
        ('整理记忆', ReplyMode.companion),
        ('整理记忆', ReplyMode.assistant),
      ]) {
        if (chat.replyModeForRole('小测') != mode) {
          chat.setRoleReplyMode('小测', mode);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.bySemanticsLabel('添加附件'));
        await tester.pumpAndSettle();
        expect(
          tester.getCenter(find.text('指令')).dx,
          lessThan(tester.getCenter(find.text('照片')).dx),
        );
        await tap(find.text('指令'));
        expect(find.bySemanticsLabel('关闭指令'), findsNothing);
        expect(find.text('/compact'), findsOneWidget);
        await tap(find.text(label));
        if (label != '整理记忆') {
          expect(
            find.text(label == '模型' ? 'First model' : '测试预设').hitTestable(),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        expect(tester.state<EditableTextState>(editor), same(original));
        expect(original.widget.controller.text, isEmpty);
      }
    },
  );

  testWidgets('download logs targets the active DSH session only on tap', (t) async {
    final remote = _ExportRemote();
    final chat = _ReplyModeChat(
      _AttachmentStore(),
      remote,
      open: 'room',
      chats: const [
        Conversation('room', '小测', [], dshOrigin: 'fixture:reply-mode', dshSession: 'host-id'),
        Conversation('other', '小测', [], dshOrigin: 'fixture:reply-mode', dshSession: 'other-id'),
      ],
    );
    addTearDown(chat.dispose);
    t.platformDispatcher.defaultRouteNameTestValue = '/chat';
    addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 720);
    addTearDown(t.view.reset);
    final calls = <MethodCall>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(workspaceChannel, (call) async {
      if (call.method != 'exportResource') return null;
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(workspaceChannel, null));
    await t.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await t.pumpAndSettle();
    final editor = t.state<EditableTextState>(find.byType(EditableText));
    await t.enterText(find.byType(EditableText), '保留草稿');
    final selection = editor.widget.controller.selection;
    Future<void> tap(Finder f) async {
      await t.tap(f.hitTestable().first);
      await t.pumpAndSettle();
    }

    for (var i = 0; i < 3; i++) {
      await tap(find.bySemanticsLabel('添加附件'));
      await tap(find.text('指令'));
      expect(find.text('/export'), findsOneWidget);
      expect(remote.exports, isEmpty);
      if (i < 2) {
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
    }
    await tap(find.text('下载日志'));
    expect(remote.exports, ['host-id']);
    expect(calls.single.arguments, {
      'path': 'dsh-session-host-id.zip',
      'name': 'dsh-session-host-id.zip',
      'mime': 'application/zip',
    });
    expect(find.text('/export'), findsNothing);
    expect(find.text('会话日志已保存'), findsOneWidget);
    expect(t.state<EditableTextState>(find.byType(EditableText)), same(editor));
    expect(editor.widget.controller.text, '保留草稿');
    expect(editor.widget.controller.selection, selection);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();

    remote.wait = Completer<void>();
    await tap(find.bySemanticsLabel('添加附件'));
    await tap(find.text('指令'));
    await tap(find.text('下载日志'));
    expect(remote.exports, ['host-id', 'host-id']);
    chat.open('other');
    await t.pumpAndSettle();
    remote.wait!.complete();
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(calls, hasLength(1));

    chat.newConversation('小测');
    await t.pumpAndSettle();
    await tap(find.bySemanticsLabel('添加附件'));
    await tap(find.text('指令'));
    await tap(find.text('下载日志'));
    expect(find.text('当前对话还没有可下载的日志'), findsOneWidget);
    expect(remote.exports, hasLength(2));
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
  });

  Future<void> verifyModeMenu(WidgetTester tester, bool work) async {
    final directory = WorkspaceLocation.external(
      'content://test.documents/tree/project',
      '测试',
    );
    final chat = _ReplyModeChat(
      MemoryStore(),
      _ModelCatalogRemote(),
      open: 'room',
      chats: [
        Conversation(
          'room',
          '小测',
          [
            for (var i = 0; i < 60; i++)
              Message(
                'row-$i',
                '这是第 $i 条聊天消息',
                user: i.isEven,
                batch: 'b${i ~/ 2}',
                companionGroup: 'chat',
              ),
          ],
          dshOrigin: 'fixture:reply-mode',
          dshSession: 'room',
          workId: work ? 'project' : null,
          dshWorkspace: work ? directory.encode() : null,
        ),
      ],
    );
    if (work) {
      chat.workFolders.value = [
        WorkFolder('project', chat.roleIdFor('小测'), directory),
      ];
      expect(chat.workMode, isTrue);
    }
    addTearDown(chat.dispose);
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '保留草稿');
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    for (var i = 0; i < 7; i++) {
      await tester.showKeyboard(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('选择模型和推理强度').hitTestable(),
        findsOneWidget,
        reason: 'open $i',
      );
      await tester.tap(find.bySemanticsLabel('选择模型和推理强度').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('回复模式'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(ReplyModeSegment),
          matching: find.text(i.isEven ? '拟人' : '助手'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ReplyModeSegment), findsNothing);
      final frames = tester.widgetList<MessageFrame>(find.byType(MessageFrame));
      expect(frames, isNotEmpty);
      expect(
        frames.every((frame) => frame.companion == i.isEven),
        isTrue,
        reason: 'mode $i work $work',
      );
      expect(
        chat.replyModeForRole('小测'),
        i.isEven ? ReplyMode.companion : ReplyMode.assistant,
      );
    }
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('保留草稿'), findsOneWidget);
    final pos = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!
        .position;
    final before = pos.pixels;
    await tester.dragFrom(const Offset(164, 300), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(pos.pixels, lessThan(before - 100));
  }

  for (final work in [false, true]) {
    testWidgets(
      'role mode menu leaves ${work ? "work" : "chat"} draggable after three round trips',
      (tester) => verifyModeMenu(tester, work),
    );
  }

  testWidgets(
    'reply mode uses the model submenu and moves only the selection thumb',
    (tester) async {
      final remote = _ModelCatalogRemote();
      final store = MemoryStore();
      final chat = _ReplyModeChat(store, remote);
      addTearDown(chat.dispose);
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final editor = find.byType(EditableText);
      await tester.enterText(editor, '保留草稿');
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      final editorState = tester.state<EditableTextState>(editor);
      final modelButton = find.bySemanticsLabel('选择模型和推理强度').hitTestable();
      await tester.tap(modelButton);
      await tester.pumpAndSettle();

      final replyMode = find.text('回复模式');
      expect(replyMode, findsOneWidget);
      final menu = find.ancestor(
        of: replyMode,
        matching: find.byType(CompositedTransformFollower),
      );
      final modeOptions = find.byType(ReplyModeSegment);
      final assistant = find.descendant(of: menu, matching: find.text('助手'));
      expect(assistant, findsOneWidget);
      expect(modeOptions, findsNothing);
      final rowY = tester.getCenter(replyMode).dy;
      expect(tester.getCenter(find.text('参数')).dy, lessThan(rowY));
      expect(tester.getCenter(find.text('权限')).dy, greaterThan(rowY));
      await tester.tap(replyMode);
      await tester.pumpAndSettle();
      expect(modeOptions, findsOneWidget);
      expect(find.text('参数'), findsNothing);
      expect(find.text('仅小测'), findsOneWidget);
      expect(find.text('打字速度'), findsNothing);

      final composer = tester.widget<Composer>(find.byType(Composer));
      final providers = ProviderScope.containerOf(tester.element(modeOptions));
      var otherUpdates = 0;
      final other = providers.listen(roleReplyModeProvider((chat, '许愿')), (
        _,
        _,
      ) {
        otherUpdates++;
      });
      addTearDown(other.close);
      final thumb = find.byKey(const ValueKey('reply-mode-thumb'));
      final thumbRender = tester.renderObject(thumb);
      final thumbSurface = find.descendant(
        of: thumb,
        matching: find.byType(DecoratedBox),
      );
      final face =
          tester.widget<DecoratedBox>(thumbSurface).decoration as BoxDecoration;
      expect(face.color, const Color(0xfff1f2f4));
      expect(face.borderRadius, BorderRadius.circular(99));
      expect(face.boxShadow, isNull);
      expect(tester.getSize(thumbSurface).height, 34);
      final thumbLayoutName = '${thumbRender.toStringShort()} ';
      final companion = find.descendant(
        of: modeOptions,
        matching: find.text('拟人'),
      );
      final companionRender = tester.renderObject(companion);
      final start = tester.getTopLeft(thumbSurface).dx;
      await tester.tap(companion);
      await tester.pump();
      final previousPrint = debugPrint;
      final previousLayouts = debugPrintLayouts;
      final previousPaint = debugOnProfilePaint;
      var thumbLayouts = 0;
      var labelPaints = 0;
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out (') ?? false) {
          if (message!.contains(thumbLayoutName)) thumbLayouts++;
          return;
        }
        previousPrint(message, wrapWidth: wrapWidth);
      };
      debugOnProfilePaint = (render) {
        previousPaint?.call(render);
        if (identical(render, companionRender)) labelPaints++;
      };
      try {
        await tester.pump(const Duration(milliseconds: 32));
        final moving = tester.getTopLeft(thumbSurface).dx;
        await tester.pump(const Duration(milliseconds: 46));
        await tester.pump(const Duration(milliseconds: 54));
        await tester.pump(const Duration(milliseconds: 108));
        expect(
          moving,
          inExclusiveRange(tester.getTopLeft(thumbSurface).dx, start),
        );
      } finally {
        debugPrint = previousPrint;
        debugPrintLayouts = previousLayouts;
        debugOnProfilePaint = previousPaint;
      }
      expect((thumbLayouts, labelPaints), (0, 0));
      expect(otherUpdates, 0);
      expect(tester.widget<Composer>(find.byType(Composer)), same(composer));
      expect(tester.state<EditableTextState>(editor), same(editorState));
      expect(remote.reads, 1);
      expect(chat.roleReplyModes.value, {'小测': ReplyMode.companion});
      expect(chat.defaultReplyMode.value, ReplyMode.assistant);
      expect(store.values['roleReplyModes'], '{"小测":"companion"}');

      final segmentTaps = find.descendant(
        of: modeOptions,
        matching: find.byType(InkWell),
      );
      for (final control in tester.widgetList<InkWell>(segmentTaps)) {
        expect(control.splashFactory, same(NoSplash.splashFactory));
        for (final state in [
          WidgetState.hovered,
          WidgetState.focused,
          WidgetState.pressed,
        ]) {
          expect(control.overlayColor!.resolve({state}), Colors.transparent);
        }
      }
      expect(find.text('3 · 自然'), findsOneWidget);
      final speed = find.byType(Slider);
      expect(tester.widget<Slider>(speed).divisions, 5);
      final style = SliderTheme.of(tester.element(speed));
      expect(style.activeTrackColor, accent);
      expect(style.trackHeight, 4);
      expect(
        (style.thumbShape! as RoundSliderThumbShape).enabledThumbRadius,
        9,
      );
      final track = tester.getRect(speed);
      final feedback = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate')
          feedback.add(call.arguments);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      Offset position(double fraction) => Offset(
        track.left + 15 + (track.width - 30) * fraction,
        track.center.dy,
      );
      final drag = await tester.startGesture(position(.6));
      await tester.pump();
      expect(feedback, isEmpty);
      await drag.moveTo(position(.4));
      await tester.pump();
      expect(find.text('2 · 偏快'), findsOneWidget);
      expect(feedback, ['HapticFeedbackType.selectionClick']);
      await drag.moveTo(position(.43));
      await tester.pump();
      expect(feedback, hasLength(1));
      await drag.moveTo(position(0));
      await tester.pump();
      expect(find.text('0 · 即时'), findsOneWidget);
      expect(feedback, List.filled(2, 'HapticFeedbackType.selectionClick'));
      expect(store.values['roleTypingSpeeds'], isNull);
      await drag.up();
      await tester.pumpAndSettle();
      expect(feedback, hasLength(2));
      expect(store.values['roleTypingSpeeds'], '{"小测":0}');
      expect(chat.roleTypingSpeed('许愿').value, CompanionTypingSpeed.natural);
      final restarted = ChatState(MemoryStore(), saved: store.values);
      addTearDown(restarted.dispose);
      expect(
        restarted.roleTypingSpeed('小测').value,
        CompanionTypingSpeed.instant,
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(modeOptions, findsNothing);
      expect(
        find.descendant(of: menu, matching: find.text('拟人')),
        findsOneWidget,
      );
      await tester.tap(replyMode);
      await tester.pumpAndSettle();
      expect(modeOptions, findsOneWidget);
      await tester.tap(replyMode);
      await tester.pumpAndSettle();
      expect(modeOptions, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(replyMode, findsNothing);
      expect(editorState.widget.controller.text, '保留草稿');
      expect(editorState.widget.focusNode.hasFocus, isTrue);
    },
  );

  testWidgets(
    'display settings preview, edit and reset each reply mode independently',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryStore();
      final chat = ChatState(
        store,
        saved: {
          'chatDisplayCompanion': ChatDisplay.companionDefault
              .copyWith(bubbles: false)
              .encode(),
        },
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => openDisplaySettings(
                  context,
                  chat,
                  role: const ChatRole('小星', ''),
                ),
                child: const Text('打开显示设置'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开显示设置'));
      await tester.pumpAndSettle();
      final frames = find.byType(MessageFrame);
      expect(
        tester
            .widgetList<MessageFrame>(frames)
            .every((frame) => !frame.companion),
        isTrue,
      );
      expect(find.text('气泡轮廓'), findsOneWidget);
      expect(find.text('小圆角'), findsNothing);
      expect(find.text('带尖角'), findsNothing);
      await tester.tap(find.text('全圆角'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<MessageFrame>(frames)
            .every((frame) => frame.display.bubbleShape == BubbleShape.rounded),
        isTrue,
      );
      final toolbar = find.bySemanticsLabel('回复功能栏').hitTestable();
      expect(chat.display.value.replyToolbar, isTrue);
      await tester.tap(toolbar);
      await tester.pumpAndSettle();
      expect(chat.display.value.replyToolbar, isFalse);
      expect(tester.widgetList<MessageFrame>(frames).last.actions, isNull);
      final nicknames = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == '显示昵称' &&
            widget.properties.toggled != null,
      );
      expect(find.text('小星'), findsNothing);
      await tester.tap(nicknames);
      await tester.pumpAndSettle();
      expect(find.text('小星'), findsOneWidget);
      expect(find.text('林'), findsNothing);
      Finder previewFrame({required bool user}) => find.byWidgetPredicate(
        (widget) =>
            widget is MessageFrame && widget.mini && widget.user == user,
      );
      Finder bubble({required bool user}) => find.descendant(
        of: previewFrame(user: user),
        matching: find.byKey(const ValueKey('message-bubble-content')),
      );
      expect(bubble(user: true), findsOneWidget);
      expect(bubble(user: false), findsOneWidget);
      expect(find.text('内嵌'), findsNothing);
      await tester.tap(find.text('昵称下'));
      await tester.pumpAndSettle();
      final headingTime = find.byKey(const ValueKey('message-time-heading'));
      expect(headingTime, findsNWidgets(2));
      final replyTime = tester.getRect(headingTime.last);
      final nameRect = tester.getRect(find.text('小星'));
      expect(replyTime.left, nameRect.left);
      expect(replyTime.top, greaterThanOrEqualTo(nameRect.bottom));
      expect(
        replyTime.bottom,
        lessThan(tester.getRect(bubble(user: false)).top),
      );
      await tester.tap(find.bySemanticsLabel('AI 消息气泡').hitTestable());
      await tester.pumpAndSettle();
      expect(bubble(user: true), findsOneWidget);
      expect(bubble(user: false), findsNothing);

      await tester.tap(nicknames);
      await tester.pumpAndSettle();
      expect(chat.display.value.names, isFalse);
      expect(headingTime, findsNWidgets(2));

      final avatarToggle = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == '显示头像' &&
            widget.properties.toggled != null,
      );
      final previewAvatars = find.descendant(
        of: frames,
        matching: find.byType(RoleAvatar),
      );
      expect(previewAvatars, findsNothing);
      await tester.ensureVisible(avatarToggle);
      await tester.pumpAndSettle();
      await tester.tap(avatarToggle);
      await tester.pumpAndSettle();
      expect(previewAvatars, findsNWidgets(2));
      await tester.ensureVisible(avatarToggle);
      await tester.pumpAndSettle();
      await tester.tap(avatarToggle);
      await tester.pumpAndSettle();
      expect(previewAvatars, findsNothing);
      expect(headingTime, findsNWidgets(2));
      await tester.ensureVisible(find.text('拟人'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拟人'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<MessageFrame>(frames)
            .every((frame) => frame.companion),
        isTrue,
      );
      expect(find.text('全圆角'), findsNothing);
      expect(find.text('带尖角'), findsOneWidget);
      await tester.tap(find.text('小圆角'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<MessageFrame>(frames)
            .every((frame) => frame.display.bubbleShape == BubbleShape.small),
        isTrue,
      );
      expect(find.text('在呀，慢慢说。'), findsOneWidget);
      expect(headingTime, findsNothing);
      expect(previewAvatars, findsNothing);
      await tester.ensureVisible(avatarToggle);
      await tester.pumpAndSettle();
      await tester.tap(avatarToggle);
      await tester.pumpAndSettle();
      expect(previewAvatars, findsNWidgets(2));
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      await tester.tap(find.text('外侧'));
      await tester.pumpAndSettle();
      for (final user in [true, false]) {
        final clock = find.descendant(
          of: previewFrame(user: user),
          matching: find.byKey(const ValueKey('message-time-outer')),
        );
        final stamp = tester.getRect(clock);
        final box = tester.getRect(bubble(user: user));
        expect(
          user ? box.left - stamp.right : stamp.left - box.right,
          closeTo(6, .01),
        );
        expect(box.bottom - stamp.bottom, closeTo(2, .01));
      }
      expect(find.text('AI 消息气泡'), findsNothing);
      expect(find.text('回复功能栏'), findsNothing);
      expect(bubble(user: true), findsOneWidget);
      expect(bubble(user: false), findsOneWidget);
      expect(find.text('小星'), findsNothing);
      await tester.tap(nicknames);
      await tester.pumpAndSettle();
      expect(find.text('小星'), findsOneWidget);
      final roleFace = find.descendant(
        of: previewFrame(user: false),
        matching: find.byType(RoleAvatar),
      );
      final replyBox = tester.getRect(bubble(user: false));
      final faceBox = tester.getRect(roleFace);
      expect(tester.getBottomLeft(find.text('小星')).dy, lessThan(replyBox.top));
      expect(replyBox.top, faceBox.top);
      expect(replyBox.bottom, greaterThan(faceBox.bottom));
      final larger = find.bySemanticsLabel('增加大小');
      await tester.ensureVisible(larger);
      await tester.pumpAndSettle();
      await tester.tap(larger);
      await tester.pumpAndSettle();
      expect(chat.displayFor(ReplyMode.companion).value.avatarSize, 40);
      expect(chat.display.value.avatarSize, 38);
      final restored = ChatState(MemoryStore(), saved: store.values);
      addTearDown(restored.dispose);
      expect(restored.display.value.bubbleShape, BubbleShape.rounded);
      expect(restored.display.value.replyToolbar, isFalse);
      expect(
        restored.displayFor(ReplyMode.companion).value.bubbleShape,
        BubbleShape.small,
      );
      expect(restored.display.value.names, isFalse);
      expect(restored.displayFor(ReplyMode.companion).value.names, isTrue);
      expect(restored.displayFor(ReplyMode.companion).value.avatarSize, 40);

      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(previewAvatars, findsNothing);
      expect(find.text('小星'), findsNothing);
      expect(
        chat.displayFor(ReplyMode.companion).value,
        ChatDisplay.companionDefault,
      );
      expect(chat.display.value.bubbleShape, BubbleShape.rounded);
      expect(chat.display.value.names, isFalse);
    },
  );

  testWidgets(
    'Android settings groups, channels and battery state follow the system',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const channel = MethodChannel('app.rp.preview/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      final reads = <String>[];
      final opened = <String>[];
      var enabled = false;
      var exempt = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'androidSettingsStatus') {
          reads.add(call.arguments as String);
          return call.arguments == 'notifications'
              ? {'notifications': enabled, 'reply': enabled, 'approvals': enabled}
              : {'background': true, 'battery': exempt};
        }
        if (call.method == 'openAndroidSettings') {
          opened.add(call.arguments as String);
          return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final chat = ChatState(MemoryStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('设置').hitTestable());
      await tester.pumpAndSettle();
      expect(reads, isEmpty);
      Rect row(String title) => tester.getRect(
        find
            .ancestor(of: find.text(title), matching: find.byType(InkWell))
            .first,
      );
      expect(row('个人资料').height, 56);
      expect(row('外观').top - row('个人资料').bottom, 2);
      expect(row('虚拟形象').top - row('外观').bottom, 24);
      expect(
        tester.getTopLeft(find.text('个人资料')).dx,
        tester.getTopLeft(find.text('外观')).dx,
      );
      expect(
        tester.getSize(find.byType(RoleAvatar).hitTestable()),
        const Size.square(36),
      );
      expect(
        tester.getSize(
          find.byWidgetPredicate(
            (w) => w is RpIcon && w.name == 'settings_bell',
          ),
        ),
        const Size.square(24),
      );
      await tester.tap(find.text('通知'));
      await tester.pumpAndSettle();
      expect(reads, ['notifications']);
      expect(opened, isEmpty);
      expect(find.text('已关闭'), findsNWidgets(3));
      await tester.tap(find.text('允许通知'));
      await tester.pumpAndSettle();
      enabled = true;
      Future<void> resume() async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
      }

      await resume();
      expect(find.text('已开启'), findsNWidgets(3));
      expect(find.text('已关闭'), findsNothing);
      expect(find.text('AI 任务'), findsNothing);
      await tester.tap(find.text('角色回复'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('请求批准'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('权限'));
      await tester.pumpAndSettle();
      expect(find.text('未限制'), findsOneWidget);
      expect(find.text('未开启'), findsOneWidget);
      for (final title in ['后台活动', '电池优化豁免']) {
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
      }
      await resume();
      expect(find.text('未开启'), findsOneWidget);
      await tester.tap(find.text('电池优化豁免'));
      await tester.pumpAndSettle();
      expect(find.text('未开启'), findsOneWidget);
      exempt = true;
      await resume();
      expect(find.text('已开启'), findsOneWidget);
      expect(find.text('未开启'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await resume();
      expect(reads, [
        'notifications',
        'notifications',
        'permissions',
        'permissions',
        'permissions',
      ]);
      expect(opened, [
        'notifications',
        'reply',
        'approvals',
        'background',
        'battery',
        'battery',
      ]);
    },
  );

  testWidgets(
    'settings keeps previews in detail pages and reply defaults apply only to new roles',
    (tester) async {
      final store = MemoryStore();
      final chat = ChatState(
        store,
        saved: {
          'chatDisplay': const ChatDisplay(social: true, fontSize: 19).encode(),
        },
        chats: const [Conversation('existing', '小测', [])],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('设置').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('对话'), findsNothing);
      expect(find.text('颜色模式'), findsNothing);
      expect(find.text('个性化'), findsNothing);
      expect(find.text('聊天显示'), findsOneWidget);

      await tester.tap(find.text('虚拟形象'));
      await tester.pumpAndSettle();
      expect(find.text('尺寸'), findsOneWidget);
      await tester.tap(find.text('小'));
      await tester.pumpAndSettle();
      expect(chat.portraitSize.value, 44);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      expect(find.text('颜色模式'), findsOneWidget);
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('颜色模式'))).brightness,
        Brightness.dark,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('颜色模式'), findsNothing);

      await tester.tap(find.text('聊天显示'));
      await tester.pumpAndSettle();
      expect(find.text('对话布局'), findsNothing);
      expect(chat.display.value.fontSize, 19);
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(chat.display.value, const ChatDisplay(social: true));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.text('回复偏好'));
      await tester.pumpAndSettle();
      expect(find.text('新角色默认回复模式'), findsOneWidget);
      await tester.tap(find.text('拟人'));
      await tester.pumpAndSettle();
      expect(chat.defaultReplyMode.value, ReplyMode.companion);
      expect(chat.roleReplyModes.value, isEmpty);
      expect(chat.replyModeForRole('小测'), ReplyMode.assistant);
      expect(await chat.saveRole(const ChatRole('新角色', '')), isNull);
      expect(chat.roleReplyModes.value, {'新角色': ReplyMode.companion});
      expect(
        await chat.saveRole(const ChatRole('新名字', ''), previousName: '新角色'),
        isNull,
      );
      expect(chat.roleReplyModes.value, {'新名字': ReplyMode.companion});

      final restored = ChatState(MemoryStore(), saved: store.values);
      addTearDown(restored.dispose);
      expect(restored.defaultReplyMode.value, ReplyMode.companion);
      expect(restored.roleReplyModes.value, {'新名字': ReplyMode.companion});
      await chat.deleteRole('新名字');
      expect(chat.roleReplyModes.value, isEmpty);
      expect(store.values['roleReplyModes'], '{}');
    },
  );

  testWidgets(
    'the anchored model menu applies only the chosen route and a supported effort',
    (tester) async {
      final remote = _ModelCatalogRemote()..apiKeyConfigured = true;
      final catalog = ChatModelCatalog.load(remote);
      DshModelSelection? selection;
      final modelWrite = Completer<void>();
      var modelWrites = 0;
      final parameters = <ModelRoute, Map<String, Object?>>{};
      var permissionReads = 0;
      final permissionWrites = <String>[];
      final permissionRead = Completer<void>();
      final permissionWrite = Completer<void>();
      final catalogReload = Completer<void>();
      var catalogReloads = 0;
      final link = LayerLink();
      final target = GlobalKey();
      final inputFocus = FocusNode();
      final modelAlignment = ValueNotifier(0.38);
      final keyboard = ComposerKeyboard();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      keyboard.useView(tester.view);
      addTearDown(tester.view.reset);
      addTearDown(keyboard.dispose);
      addTearDown(modelAlignment.dispose);
      addTearDown(inputFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: 0,
                  child: Focus(
                    focusNode: inputFocus,
                    child: const SizedBox.shrink(),
                  ),
                ),
                ValueListenableBuilder(
                  valueListenable: modelAlignment,
                  builder: (context, alignment, button) =>
                      Align(alignment: Alignment(alignment, 1), child: button),
                  child: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showChatModelPicker(
                        (
                          context: context,
                          target: target.currentContext!,
                          link: link,
                          keyboard: keyboard,
                        ),
                        remote,
                        catalog,
                        selection,
                        (value) async {
                          modelWrites++;
                          if (modelWrites == 1) await modelWrite.future;
                          selection = value;
                        },
                        reloadCatalog: () async {
                          catalogReloads++;
                          await catalogReload.future;
                          return ChatModelCatalog.load(remote);
                        },
                        readParameters: (route) =>
                            parameters[route] ?? const {},
                        saveParameters: (route, value) =>
                            parameters[route] = value,
                        readPermissions: () async {
                          permissionReads++;
                          await permissionRead.future;
                          return (
                            current:
                                permissionWrites.lastOrNull ??
                                'workspace-write',
                            options: const [
                              (id: 'read-only', name: 'read-only'),
                              (id: 'workspace-write', name: 'workspace-write'),
                              (
                                id: 'danger-full-access',
                                name: 'danger-full-access',
                              ),
                              (id: 'auto', name: 'auto'),
                            ],
                          );
                        },
                        savePermission: (id) async {
                          permissionWrites.add(id);
                          await permissionWrite.future;
                        },
                      ),
                      child: const Text('打开'),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Center(
                    child: CompositedTransformTarget(
                      key: target,
                      link: link,
                      child: const SizedBox.square(dimension: 1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final menuSurface = find
          .descendant(
            of: find.byType(CompositedTransformFollower),
            matching: find.byType(Material),
          )
          .first;
      Future<void> open() async {
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.text('启用智能体团队协作'), findsNothing);
      expect(find.text('参数'), findsOneWidget);
      expect(
        tester.getCenter(find.text('权限')).dy,
        greaterThan(tester.getCenter(find.text('参数')).dy),
      );
      final parameterRow = tester.widget(find.text('参数'));
      final firstMenuBottom = tester.getBottomLeft(find.text('参数')).dy;
      final firstAnchorTop = tester.getTopLeft(find.text('打开')).dy;
      expect(firstMenuBottom, lessThan(firstAnchorTop));
      final position = tester.getRect(menuSurface);
      expect(position.right, closeTo(348, .01));
      expect(position.center.dx, greaterThan(200));
      modelAlignment.value = .52;
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      keyboard.metricsChanged();
      await tester.pump();
      expect(
        tester.getBottomLeft(find.text('参数')).dy - firstMenuBottom,
        closeTo(20, .01),
      );

      expect(tester.getRect(menuSurface).left, closeTo(position.left, .01));
      expect(tester.widget(find.text('参数')), same(parameterRow));
      expect(remote.reads, 1);
      remote.apiKeyConfigured = false;
      final beforeReload = tester.getRect(menuSurface);
      await tester.tap(find.text('模型'));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(menuSurface), beforeReload);
      expect(find.text('参数'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('模型'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(menuSurface), beforeReload);
      expect(catalogReloads, 1);
      catalogReload.complete();
      await tester.pumpAndSettle();
      expect(find.text('默认模型'), findsNothing);
      expect(find.text('自定义提供商'), findsOneWidget);
      expect(find.text('First model'), findsOneWidget);
      expect(find.text('API provider'), findsNothing);
      expect(find.byType(ModelIdentityIcon), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('模型'));
      await tester.pumpAndSettle();
      expect(remote.reads, 2);
      expect(catalogReloads, 1);
      await tester.enterText(find.byType(TextField), 'scnd');
      await tester.pumpAndSettle();
      expect(find.text('First model'), findsNothing);
      await tester.tap(find.text('Second model'));
      await tester.pump();
      await tester.tap(find.text('Second model'));
      await tester.pump();
      expect(modelWrites, 1);
      expect(selection, isNull);
      modelWrite.completeError(
        const DshRemoteError('session/model-unavailable', '模型已不可用'),
      );
      await tester.pumpAndSettle();
      expect(find.text('模型已不可用'), findsOneWidget);
      await tester.tap(find.text('Second model'));
      await tester.pumpAndSettle();
      expect(modelWrites, 2);
      expect(find.text('参数'), findsNothing);
      expect(selection, (provider: 'custom', model: 'second', effort: null));

      await open();
      await tester.tap(find.text('推理等级'));
      await tester.pumpAndSettle();
      expect(find.text('Low'), findsNothing);
      expect(find.text('参数'), findsNothing);
      expect(find.text('模型'), findsNothing);
      await tester.tap(find.text('High'));
      await tester.pumpAndSettle();
      expect(selection, (provider: 'custom', model: 'second', effort: 'high'));

      await open();
      await tester.tap(find.text('参数'));
      await tester.pumpAndSettle();
      expect(find.text('模型'), findsNothing);
      expect(find.text('推理等级'), findsNothing);
      expect(find.text('参数'), findsNothing);
      expect(find.text('上下文窗口'), findsOneWidget);
      expect(find.text('自动压缩阈值'), findsOneWidget);
      expect(find.text('0.4'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '0.6');
      await tester.pump();
      final save = find.widgetWithText(FilledButton, '保存');
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(parameters[('custom', 'second')], {'temperature': .6});
      expect(find.text('自动压缩阈值'), findsNothing);
      expect(find.text('推理等级'), findsOneWidget);

      expect(permissionReads, 0);
      final parentMenu = tester.getRect(menuSurface);
      await tester.tap(find.text('权限'));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(menuSurface), parentMenu);
      await tester.tap(find.text('权限'));
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.getRect(menuSurface), parentMenu);
      expect(permissionReads, 1);
      permissionRead.complete();
      await tester.pumpAndSettle();
      expect(find.text('参数'), findsNothing);
      expect(find.text('工作区内修改'), findsOneWidget);
      for (final icon in [
        'permission_read_only',
        'permission_workspace_write',
        'permission_full_access',
        'permission_auto_review',
      ]) {
        expect(
          find.byWidgetPredicate(
            (widget) => widget is RpIcon && widget.name == icon,
          ),
          findsOneWidget,
        );
      }
      inputFocus.requestFocus();
      await tester.pump();
      await tester.tap(find.text('完全权限'));
      await tester.pumpAndSettle();
      expect(inputFocus.hasPrimaryFocus, isTrue);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(permissionWrites, isEmpty);
      final permissionMenu = tester.getRect(menuSurface);
      await tester.tap(find.text('仅可查看'));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(menuSurface), permissionMenu);
      expect(find.text('工作区内修改'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.getRect(menuSurface), permissionMenu);
      permissionWrite.complete();
      await tester.pumpAndSettle();
      expect(permissionWrites, ['read-only']);
      expect(find.text('权限'), findsNothing);
      expect(permissionReads, 1);
      await open();

      for (var i = 0; i < 2; i++) {
        tester.view.viewInsets = const FakeViewPadding();
        keyboard.metricsChanged();
        await tester.pumpAndSettle();
        expect(find.text('参数'), findsNothing);
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        keyboard.metricsChanged();
        await tester.pump();
        await open();
      }
      expect(remote.reads, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'draft replaces voice with circular send without replacing the editor',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final chat = ChatState(_DictationStore(), localDshEnabled: false);
      addTearDown(chat.dispose);
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final send = find.byWidgetPredicate(
        (widget) => widget is RoundAction && widget.label == '发送消息',
      );
      final mic = find.bySemanticsLabel('语音输入');
      final editor = find.byType(EditableText);
      final editorElement = tester.element(editor);
      final emptyMic = tester.getCenter(mic).dx;
      final emptyWidth = tester.getSize(editor).width;
      expect(send, findsNothing);
      await tester.enterText(editor, '  ');
      await tester.pumpAndSettle();
      expect(send, findsNothing);
      expect(tester.getCenter(mic).dx, emptyMic);

      await tester.enterText(editor, '字');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 55));
      expect(mic, findsNothing);
      expect(find.bySemanticsLabel('添加附件'), findsOneWidget);
      expect(tester.getSize(editor).width, greaterThan(emptyWidth));
      expect(send, findsOneWidget);
      final disc = find.byKey(const ValueKey('mist-submit'));
      expect(tester.getSize(send), const Size.square(36));
      expect(tester.getSize(disc), const Size.square(34));
      final decoration =
          tester.widget<Container>(disc).decoration as BoxDecoration;
      expect(decoration.color, accent);
      expect(decoration.shape, BoxShape.circle);
      expect(tester.getCenter(send), tester.getCenter(disc));
      final arrow = find.descendant(
        of: disc,
        matching: find.byIcon(Icons.arrow_upward_rounded),
      );
      final glyph = tester.widget<Icon>(arrow);
      expect(glyph.color, Colors.white);
      expect(tester.getCenter(arrow), tester.getCenter(disc));
      await tester.enterText(editor, '第二个字');
      await tester.pumpAndSettle();
      expect(send, findsOneWidget);
      expect(tester.widget<Icon>(arrow), same(glyph));
      chat.setAppearance(Appearance.dark);
      await tester.pumpAndSettle();
      final darkDisc =
          tester.widget<Container>(disc).decoration as BoxDecoration;
      expect(darkDisc.color, const Color(0xff497eff));
      expect(tester.widget<Icon>(arrow), same(glyph));
      await tester.enterText(editor, '');
      await tester.pumpAndSettle();
      expect(send, findsNothing);
      expect(tester.getCenter(mic).dx, emptyMic);
      expect(tester.getSize(editor).width, greaterThan(emptyWidth));
      expect(tester.element(editor), same(editorElement));
      expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final dshEnabled in [false, true]) {
    testWidgets(
      'sending ${dshEnabled ? 'rejects and retains' : 'accepts and closes'} the keyboard',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final chat = ChatState(_DictationStore(), localDshEnabled: dshEnabled);
        if (!dshEnabled) chat.setAppearance(Appearance.dark);
        tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
        await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
        await tester.pumpAndSettle();
        final send = find.byWidgetPredicate(
          (widget) => widget is RoundAction && widget.label == '发送消息',
        );
        expect(send, findsNothing);
        expect(find.bySemanticsLabel('语音发送'), findsNothing);
        expect(find.bySemanticsLabel('语音输入'), findsOneWidget);
        final editor = find.byType(EditableText);
        await tester.enterText(editor, '待发送');
        await tester.pumpAndSettle();
        final input = tester.widget<EditableText>(editor);
        expect(input.focusNode.hasFocus, isTrue);
        expect(tester.widget<RoundAction>(send).onTap, isNotNull);
        await tester.tap(find.bySemanticsLabel('发送消息'));
        await tester.pump();
        expect(input.focusNode.hasFocus, dshEnabled);
        expect(input.controller.text, dshEnabled ? '待发送' : '');
        expect(chat.reply != null, !dshEnabled);
        if (!dshEnabled) {
          final stopDisc = find.descendant(
            of: find.byKey(const ValueKey('stop')),
            matching: find.byKey(const ValueKey('mist-submit')),
          );
          final fill =
              tester.widget<Container>(stopDisc).decoration as BoxDecoration;
          expect(fill.color, const Color(0xff497eff));
          expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
        }
        chat.stop();
        await tester.pumpWidget(const SizedBox());
        chat.dispose();
      },
    );
  }

  testWidgets(
    'streaming and the scroll threshold leave history and the app shell mounted',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final historical = DateTime.now().subtract(const Duration(hours: 1));
      final chat = ChatState(
        MemoryStore(),
        saved: const {'open': 'history', 'showChatAvatars': 'true'},
        chats: [
          Conversation('history', '小测', [
            for (var index = 0; index < 64; index++)
              Message(
                'row-$index',
                'History $index',
                user: index.isEven,
                sentAt: historical,
              ),
          ]),
        ],
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final shell = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(chat.send('Next'), isTrue);
      await tester.pump();
      final history = find.byType(CustomScrollView).first;
      final list = tester.widget<CustomScrollView>(history);
      final bubble = find.text('Next');
      final readingLine = tester.getTopLeft(bubble).dy;
      final timelineTop = tester.getTopLeft(find.byType(TimelineViewport)).dy;
      final anchor = find.byKey(const ValueKey('message-time-anchor'));
      expect(anchor, findsOneWidget);
      expect(
        readingLine - timelineTop - tester.getSize(anchor).height - 24,
        inInclusiveRange(179, 182),
      );
      var published = 0;
      chat.reply!.text.addListener(() => published++);
      for (var index = 0; index < 16; index++) {
        await tester.pump(const Duration(milliseconds: 28));
      }
      expect(published, greaterThan(2));
      expect(tester.getTopLeft(bubble).dy, readingLine);

      final scroll = list.controller!;
      scroll.jumpTo(-650);
      await tester.pump();
      final jump = find.bySemanticsLabel('跳到最新消息');
      expect(jump, findsOneWidget);
      final disc = find.descendant(
        of: jump,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      final inputPanel = find.descendant(
        of: find.byType(Composer),
        matching: find.byKey(const ValueKey('composer-input')),
      );
      expect(tester.getRect(inputPanel).top - tester.getRect(disc).bottom, 22);
      expect(
        tester.getRect(history).bottom - tester.getRect(inputPanel).top,
        chatComposerUnderlay,
      );
      expect(tester.widget<CustomScrollView>(history), same(list));
      final older = find.byWidgetPredicate(
        (widget) => widget is Text && widget.data == 'History 61',
      );
      final olderContent = tester.widget(older);
      final offset = scroll.offset;
      final before = published;
      for (var index = 0; index < 4; index++) {
        await tester.pump(const Duration(milliseconds: 28));
      }
      expect(published, greaterThan(before));
      expect(scroll.offset, offset);
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)), same(shell));
      expect(tester.widget<CustomScrollView>(history), same(list));
      expect(tester.widget(older), same(olderContent));
      scroll.jumpTo(0);
      await tester.pump();
      expect(find.bySemanticsLabel('跳到最新消息'), findsNothing);
      expect(tester.widget<CustomScrollView>(history), same(list));

      await tester.pumpWidget(const SizedBox());
      chat.dispose();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'keyboard insets move the composer without rebuilding the chat scaffold',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        keyboardChannel.name,
        (_) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
      );
      addTearDown(
        () => messenger.setMockMessageHandler(keyboardChannel.name, null),
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final chat = ChatState(
        MemoryStore(),
        saved: const {'open': 'history'},
        chats: [
          Conversation('history', '小测', [
            for (var index = 0; index < 64; index++)
              Message('row-$index', 'History $index', user: index.isEven),
          ]),
        ],
      );
      addTearDown(chat.dispose);
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final scaffold = tester.element(find.byType(Scaffold).first);
      final editor = find.byWidgetPredicate(
        (w) => w is EditableText && !w.readOnly,
      );
      await tester.showKeyboard(editor);
      await tester.pumpAndSettle();
      final initialBottom = tester.getBottomLeft(editor).dy;
      final haze = tester.element(
        find.byWidgetPredicate((w) => w is ChatEdgeHaze && w.bottom),
      );
      final hazeBox = haze.renderObject!;
      final hazeId = hazeBox.toStringShort();
      var hazeBuilds = 0, hazeLayouts = 0, hazePaints = 0;
      var scaffoldBuilds = 0;
      var historyBuilds = 0;
      final previousCallback = debugOnRebuildDirtyWidget;
      addTearDown(() => debugOnRebuildDirtyWidget = previousCallback);
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        previousCallback?.call(element, builtOnce);
        if (identical(element, haze)) hazeBuilds++;
        if (identical(element, scaffold)) scaffoldBuilds++;
        final widget = element.widget;
        if (builtOnce && widget is EditableText && widget.readOnly) {
          historyBuilds++;
        }
      };

      var filterPaints = 0, viewportLayouts = 0, viewportPaints = 0;
      final paint = debugOnProfilePaint;
      final log = debugPrint;
      final layouts = debugPrintLayouts;
      debugOnProfilePaint = (render) {
        if (render is RenderBackdropFilter) filterPaints++;
        if (identical(render, hazeBox)) hazePaints++;
        if (render is RenderViewport) viewportPaints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message == null || !message.startsWith('Laying out')) return;
        if (message.contains(' RenderViewport#')) viewportLayouts++;
        if (message.contains(hazeId)) hazeLayouts++;
      };
      expect(find.byType(BackdropFilter), findsNothing);
      try {
        for (final bottom in [
          40.0,
          100.0,
          140.0,
          160.0,
          180.0,
          130.0,
          90.0,
          40.0,
          0.0,
        ]) {
          await messenger.handlePlatformMessage(
            keyboardChannel.name,
            const StandardMethodCodec().encodeSuccessEnvelope([
              bottom,
              0.0,
              180.0,
              bottom != 0 && bottom != 180,
              0,
            ]),
            (_) {},
          );
          tester.view.viewInsets = FakeViewPadding(bottom: bottom);
          await tester.pump(const Duration(milliseconds: 11));
          if (bottom == 180) {
            expect(
              tester.getBottomLeft(editor).dy,
              lessThan(initialBottom - 100),
            );
          }
        }
      } finally {
        debugOnProfilePaint = paint;
        debugPrint = log;
        debugPrintLayouts = layouts;
      }
      expect((filterPaints, viewportLayouts, viewportPaints), (0, 2, 2));
      expect(tester.getBottomLeft(editor).dy, initialBottom);
      expect((scaffoldBuilds, historyBuilds), (0, 0));
      expect((hazeBuilds, hazeLayouts, hazePaints), (0, 0, 0));

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Android keyboard reserves the next frame only while moving', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.resetViewInsets);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      keyboardChannel.name,
      (_) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
    );
    addTearDown(
      () => messenger.setMockMessageHandler(keyboardChannel.name, null),
    );
    final chat = ChatState(MemoryStore());
    addTearDown(chat.dispose);
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    final editor = find.byType(EditableText);
    await tester.pumpAndSettle();

    Future<void> keyboard(double bottom, {required bool moving}) =>
        messenger.handlePlatformMessage(
          keyboardChannel.name,
          const StandardMethodCodec().encodeSuccessEnvelope([
            bottom,
            0.0,
            240.0,
            moving,
            0,
          ]),
          (_) {},
        );

    final nextFrame = tester.binding;
    final resting = tester.getRect(editor);
    await keyboard(80, moving: true);
    tester.view.viewInsets = const FakeViewPadding(bottom: 80);
    await tester.pump(const Duration(milliseconds: 11));
    expect(nextFrame.transientCallbackCount, 0);
    expect(tester.getRect(editor), resting);
    await keyboard(0, moving: false);
    tester.view.resetViewInsets();
    await tester.showKeyboard(editor);
    await tester.pumpAndSettle();
    expect(nextFrame.hasScheduledFrame, isFalse);
    await keyboard(80, moving: true);
    tester.view.viewInsets = const FakeViewPadding(bottom: 80);
    await tester.pump(const Duration(milliseconds: 11));
    final position = tester.getBottomRight(editor);
    expect(nextFrame.transientCallbackCount, 1);
    await keyboard(160, moving: true);
    await tester.pump(const Duration(milliseconds: 11));
    expect(nextFrame.transientCallbackCount, 1);
    expect(tester.getBottomRight(editor), position);

    tester.view.viewInsets = const FakeViewPadding(bottom: 155);
    await tester.pump(const Duration(milliseconds: 11));
    final shifted = tester.getBottomRight(editor);
    expect(shifted.dy, lessThan(position.dy));
    // The pill follows the IME on both axes. Its editor does not rewrap.
    expect(
      shifted.dx - position.dx,
      closeTo(-36 * (155 - 80) / (240 * tester.view.devicePixelRatio), .01),
    );

    await keyboard(240, moving: false);
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    expect(nextFrame.transientCallbackCount, 0);
    expect(tester.getBottomRight(editor).dy, lessThan(shifted.dy));

    await keyboard(160, moving: true);
    await tester.pump(const Duration(milliseconds: 11));
    expect(nextFrame.transientCallbackCount, 1);
    await tester.pumpWidget(const SizedBox());
    expect(nextFrame.transientCallbackCount, 0);
  });

  for (final opening in ['', '今天想一起做点什么？']) {
    testWidgets('draft first send stays opaque with greeting "$opening"', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final chat = ChatState(MemoryStore());
      await chat.saveRole(ChatRole('小测', '', opening: opening));
      chat.newConversation('小测');
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      expect(chat.current, isNull);
      if (opening.isNotEmpty) expect(find.text(opening), findsOneWidget);
      final editor = find.byType(EditableText);
      await tester.enterText(editor, '你好');
      await tester.pumpAndSettle();
      final field = tester.element(editor);
      await tester.tap(find.bySemanticsLabel('发送消息'));
      await tester.pump();
      expect(chat.current, isNotNull);
      final layer = find
          .descendant(
            of: find.byType(ChatTranscriptTransition),
            matching: find.byType(Opacity),
          )
          .first;
      final opacity = tester.element(layer);
      final render = opacity.renderObject!;
      final id = render.toStringShort().split(' ').first;
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPrint = debugPrint,
          oldLayout = debugPrintLayouts,
          oldPaint = debugOnProfilePaint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (identical(element, opacity)) builds++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null &&
            message.startsWith('Laying out') &&
            message.contains(id)) {
          layouts++;
        }
      };
      debugOnProfilePaint = (object) {
        if (identical(object, render)) paints++;
      };
      try {
        for (var i = 0; i < 14; i++) {
          expect(
            tester.widget<Opacity>(layer).opacity,
            1.0,
            reason: '发送后第 $i 帧',
          );
          expect(tester.element(layer), same(opacity));
          expect(tester.element(editor), same(field));
          if (opening.isNotEmpty) expect(find.text(opening), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = oldPrint;
      }
      expect(builds, 0);
      expect(layouts, lessThanOrEqualTo(1));
      expect(paints, lessThanOrEqualTo(1));
      chat.stop();
      await tester.pumpWidget(const SizedBox());
      chat.dispose();
    });
  }

  testWidgets('first local send keeps the role opening above the input', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chat = ChatState(
      MemoryStore(),
      saved: const {'open': 'first'},
      chats: [
        Conversation('first', '小测', const [
          Message('role-opening', 'Hello from role', user: false),
        ]),
      ],
    );
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final greeting = find.text('Hello from role');
    final before = tester.getRect(greeting);
    expect(chat.send('First question'), isTrue);
    await tester.pump();
    expect(tester.getRect(greeting), before);
    expect(
      tester.getTopLeft(find.text('First question')).dy,
      greaterThan(before.bottom),
    );
    chat.stop();
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
  });

  testWidgets(
    'opening a short transcript places its first message at the top',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.padding = const FakeViewPadding(top: 28);
      tester.view.viewPadding = const FakeViewPadding(top: 28);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      final chat = ChatState(
        MemoryStore(),
        saved: const {'open': 'short', 'showChatAvatars': 'true'},
        chats: [
          Conversation('short', '小测', const [
            Message('question', 'Short question', user: true),
            Message('answer', 'Short reply', user: false),
          ]),
        ],
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final timelineTop = tester.getTopLeft(find.byType(TimelineViewport)).dy;
      final transcript = find.byType(CustomScrollView);
      expect(timelineTop, 0);
      final question = tester
          .getTopLeft(
            find.descendant(
              of: transcript,
              matching: find.text('Short question'),
            ),
          )
          .dy;
      final answer = tester.getTopLeft(find.text('Short reply')).dy;
      expect(find.text('Short question'), findsOneWidget);
      expect(find.bySemanticsLabel('语音通话'), findsNothing);
      expect(find.bySemanticsLabel('聊天记录'), findsOneWidget);
      final firstAvatar = find
          .descendant(of: transcript, matching: find.byType(RoleAvatar))
          .first;
      final headerBottom =
          tester.getTopLeft(find.byKey(const ValueKey('shared-avatar'))).dy +
          68 +
          32;
      expect(
        tester.getTopLeft(firstAvatar).dy - headerBottom,
        closeTo(12, .001),
      );
      expect(
        question - tester.getBottomLeft(firstAvatar).dy,
        closeTo(8 + 10, .001),
      );
      expect(answer, greaterThan(question));
      final composerTop = tester.getTopLeft(find.byType(TextField)).dy;
      expect(
        tester.getBottomLeft(transcript).dy - chatComposerUnderlay,
        lessThan(composerTop),
      );
      expect(
        tester.getBottomLeft(find.text('Short reply')).dy,
        lessThan(composerTop),
      );

      await tester.pumpWidget(const SizedBox());
      chat.dispose();
    },
  );

  testWidgets(
    'the model composer keeps the editor and selection during keyboard motion',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        keyboardChannel.name,
        (_) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
      );
      addTearDown(
        () => messenger.setMockMessageHandler(keyboardChannel.name, null),
      );
      final chat = ChatState(
        MemoryStore(),
        localDshEnabled: true,
      )..selectChatModel((provider: 'custom', model: 'second', effort: 'high'));
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final editor = find.byType(EditableText);
      final element = tester.element(editor);
      chat.selectChatModel((
        provider: 'custom',
        model: 'third',
        effort: 'high',
      ));
      await tester.pump();
      expect(
        tester
            .widget<Composer>(find.byType(Composer))
            .readModelSelection!()
            ?.model,
        'third',
      );
      expect(tester.element(editor), same(element));
      chat.selectChatModel((
        provider: 'custom',
        model: 'second',
        effort: 'high',
      ));
      await tester.pump();
      final field = tester.widget<EditableText>(editor);
      await tester.enterText(editor, '同一个输入框');
      field.controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 2,
      );
      await tester.pumpAndSettle();
      final panel = find.descendant(
        of: find.byType(Composer),
        matching: find.byKey(const ValueKey('composer-input')),
      );
      final model = find.byTooltip('second').hitTestable();
      expect(tester.getRect(panel).height, 52);
      final editorWidget = tester.widget<TextField>(find.byType(TextField));
      final panelElement = tester.element(panel);
      final compactWidth = tester.getSize(editor).width;
      double? editingWidth;
      var sameWidgets = true;
      const stroke = [
        30.0,
        80.0,
        140.0,
        200.0,
        240.0,
        200.0,
        140.0,
        80.0,
        30.0,
        0.0,
      ];
      for (final bottom in [...stroke, ...stroke]) {
        await messenger.handlePlatformMessage(
          keyboardChannel.name,
          const StandardMethodCodec().encodeSuccessEnvelope([
            bottom,
            0.0,
            240.0,
            bottom > 0,
            0,
          ]),
          (_) {},
        );
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump(const Duration(milliseconds: 11));
        expect(tester.element(editor), same(element));
        expect(
          tester.getRect(panel).height,
          closeTo(52 + 39 * bottom / 240, .01),
        );
        if (bottom > 0) {
          editingWidth ??= tester.getSize(editor).width;
          expect(tester.getSize(editor).width, editingWidth);
          expect(editingWidth, greaterThan(compactWidth));
        } else {
          expect(tester.getSize(editor).width, compactWidth);
        }
        sameWidgets =
            sameWidgets &&
            identical(
              tester.widget<TextField>(find.byType(TextField)),
              editorWidget,
            ) &&
            identical(tester.element(panel), panelElement);
        expect(model.evaluate().isNotEmpty, bottom >= 216);
        expect(field.focusNode.hasFocus, isTrue);
        expect(
          field.controller.selection,
          const TextSelection(baseOffset: 0, extentOffset: 2),
        );
      }
      expect(sameWidgets, isTrue);
      // Reverse an unfinished dismissal. There must be no trailing tween.
      for (final bottom in [240.0, 120.0, 200.0, 60.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump(const Duration(milliseconds: 11));
        expect(
          tester.getSize(panel).height,
          closeTo(52 + 39 * bottom / 240, .01),
        );
        expect(tester.element(editor), same(element));
      }
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, 52);
      expect(find.bySemanticsLabel('选择模型和推理强度'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      chat.dispose();
    },
  );

  testWidgets('chat composer has 26dp corners and no rim in either theme', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 3.5;
    tester.view.physicalSize = const Size(1260, 2800);
    addTearDown(tester.view.reset);
    final previousShadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = previousShadows);
    final chat = ChatState(
      _AttachmentStore(),
      chats: [Conversation('offline', '小测', const [])],
      localDshEnabled: true,
    )..selectChatModel((provider: 'custom', model: 'second', effort: 'high'));
    chat.newConversation('小测');
    const screen = ValueKey('composer-glass-screen');
    final panel = find.descendant(
      of: find.byType(Composer),
      matching: find.byKey(const ValueKey('composer-input')),
    );
    BoxDecoration decoration() =>
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: panel,
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;

    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: RelinkApp(chat: chat, version: 'test'),
      ),
    );
    final viewportHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final viewportWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;

    Future<({int near, int far, int background})> lightShadowGrays() async {
      final rect = tester.getRect(panel);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(screen),
      );
      final strip = Rect.fromLTWH(rect.center.dx - 1, rect.top - 46, 2, 46);
      return (await tester.runAsync(() async {
        const scale = 3.5;
        final layer = boundary.debugLayer! as OffsetLayer;
        final image = await layer.toImage(strip, pixelRatio: scale);
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int grayAt(double distance) {
            final y = ((strip.height - distance) * scale).floor();
            return data.getUint8((y * image.width + image.width ~/ 2) * 4);
          }

          return (near: grayAt(2), far: grayAt(16), background: grayAt(44));
        } finally {
          image.dispose();
        }
      }))!;
    }

    for (final appearance in [Appearance.light, Appearance.dark]) {
      chat.setAppearance(appearance);
      await tester.pumpAndSettle();
      final rect = tester.getRect(panel);
      final chatPage = find.ancestor(
        of: panel,
        matching: find.byType(Scaffold),
      );
      expect(
        tester.widget<Scaffold>(chatPage.first).backgroundColor,
        appearance == Appearance.light
            ? const Color(0xfffcfcfc)
            : const Color(0xff050505),
      );
      expect(rect.left, 14);
      expect(viewportWidth - rect.right, 14);
      expect(viewportHeight - rect.bottom, 28);
      final box = decoration();
      expect(box.borderRadius, BorderRadius.circular(26));
      expect(box.boxShadow, isEmpty);
      expect(box.border, isNull);
      for (final label in ['添加附件', '语音输入']) {
        final action = find.byWidgetPredicate(
          (widget) => widget is RoundAction && widget.label == label,
        );
        final faces = find.descendant(
          of: action,
          matching: find.byType(AnimatedContainer),
        );
        expect(faces, findsWidgets);
        for (final face in tester.widgetList<AnimatedContainer>(faces)) {
          expect((face.decoration as BoxDecoration).color, Colors.transparent);
        }
      }
      final layer =
          tester
                  .renderObject<RenderRepaintBoundary>(find.byKey(screen))
                  .debugLayer!
              as OffsetLayer;
      final pixels = await tester.runAsync(() async {
        const scale = 3.0;
        final image = await layer.toImage(rect, pixelRatio: scale);
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int gray(int x, int y) => data.getUint8((y * image.width + x) * 4);
          final center = image.width ~/ 2;
          final shift = ((image.height / 2) * math.tan(20 * math.pi / 180))
              .round();
          return (
            interior: gray(center, 15),
            upperLeft: gray(center - shift, 1),
            upperRight: gray(center + shift, 1),
            lowerLeft: gray(center - shift, image.height - 2),
            lowerRight: gray(center + shift, image.height - 2),
          );
        } finally {
          image.dispose();
        }
      });
      expect(pixels!.upperLeft, closeTo(pixels.upperRight, 2));
      expect(pixels.lowerLeft, closeTo(pixels.lowerRight, 2));
      if (appearance == Appearance.light) {
        final editor = find.byType(EditableText);
        final compact = await lightShadowGrays();
        expect(compact.background, 0xfc);
        expect(compact.near, compact.background);
        expect(compact.background - compact.near, lessThan(12));
        expect(compact.far, closeTo(compact.background, 1));
        await tester.showKeyboard(editor);
        tester.view.viewInsets = const FakeViewPadding(bottom: 805);
        await tester.pumpAndSettle();
        final expandedRect = tester.getRect(panel);
        expect(expandedRect.height, greaterThan(rect.height));
        expect(viewportHeight - expandedRect.bottom - 230, 6);
        tester.widget<EditableText>(editor).focusNode.unfocus();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(tester.getRect(panel), rect);
      }
      await tester.tap(find.bySemanticsLabel('添加附件'));
      await tester.pumpAndSettle();
      final tray = find.byKey(const ValueKey('composer-tray-background'));
      expect(
        tester.widget<ColoredBox>(tray).color,
        tester.widget<Scaffold>(chatPage.first).backgroundColor,
      );
      await tester.tap(find.bySemanticsLabel('关闭附件菜单'));
      await tester.pumpAndSettle();
    }

    chat.open('offline');
    expect(chat.send('测试对齐'), isTrue);
    await tester.pump();
    final dots = find.descendant(
      of: find.byType(ReplyWaiting),
      matching: find.byType(CustomPaint),
    );
    expect(tester.getTopLeft(dots).dx, messageHorizontalInset);
    chat.stop();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
  });
}

class _PreviewChat extends ChatState {
  _PreviewChat(this.localDshConnection)
    : super(
        MemoryStore(),
        saved: const {'customRoles': '[{"name":"小雨","description":""}]'},
        chats: const [
          Conversation('one', '小雨', [Message('a', '你好', user: true)]),
        ],
      );

  @override
  final DshRemote localDshConnection;
}

class _ReaderChat extends ChatState {
  _ReaderChat(this.dshConnection) : super(MemoryStore(), saved: const {
    'customRoles': '[{"name":"甲","description":"","voiceOutput":"deepseek-tts","accountVoice":{"provider":"deepseek-tts","id":"tide","name":"tide"}},{"name":"乙","description":"","voiceOutput":"deepseek-tts","accountVoice":{"provider":"deepseek-tts","id":"tide","name":"tide"}}]',
  });
  @override
  final DshRemote dshConnection;
  @override
  String get activeRole => '甲';
}

class _PluginCatalogChat extends ChatState {
  _PluginCatalogChat(this.dshConnection, {this.local = false})
    : super(const PreviewStore());
  final bool local;

  @override
  DshRemote? get localDshConnection => local ? dshConnection : null;

  @override
  final DshRemote dshConnection;
}

class _BuiltinHost extends _PluginCatalogRemote {
  int reads=0,providers=0,catalogs=0,modelWrites=0;
  final writes=<String>[];
  final docs=<String,Map<String,Object?>>{
    'web':{'fetchProvider':'http'},
    'subagent':{'maxDepth':1,'maxActiveSubagents':8},
    'subagent-model-selection-settings':{'enabled':false,'allowedModels':[]},
    'agent-loop':{'maxParallelToolCalls':10},
    'bash-sandbox':{'timeoutMs':60000,'maxOutputBytes':64000},
    'relink-session-title':{'enabled':false},
    'auxiliary-model-session-title':{},
    'cot-translation':{'provider':'bing','targetLanguage':'auto'},
    'auxiliary-model-translation':{},
    'text-to-speech':{},
  };
  @override
  Future<Map<String,Object?>> describeSettings() async {
    reads++;
    return {'namespaces':[for(final key in docs.keys)<String,Object?>{'ns':key,'revision':3,'value':docs[key]}]};
  }
  @override
  Future<Map<String,Object?>> modelCatalog() async {
    catalogs++;
    return {
      'default':{'provider':'local','model':'sample'},'auxiliaryAutomatic':'primary',
      'groups':[<String,Object?>{'id':'local','name':'本机','models':[
        <String,Object?>{'id':'sample','name':'示例','reasoning':{'efforts':[{'id':'off','name':'Off'},{'id':'medium','name':'中'}]}},
        <String,Object?>{'id':'plain','name':'普通'}
      ]}]};
  }
  @override
  Future<Map<String,Object?>> webProviders() async {
    providers++;
    return {'search':[{'id':'deepseek-search-api'}],'fetch':[{'id':'http'},{'id':'deepseek-fetch-api'}]};
  }
  @override
  Future<Map<String,Object?>> mutateSettings(String namespace,int revision,List<Map<String,Object?>> operations) async {
    expect(revision,namespace=='auxiliary-model-translation'?3+modelWrites++:3);
    for(final op in operations){
      final key=(op['path'] as List).single as String;
      writes.add('$namespace.$key');
      if(op['op']=='unset'){docs[namespace]!.remove(key);}else{docs[namespace]![key]=op['value'];}
    }
    return {'value':docs[namespace],'revision':revision+1};
  }
}

class _PluginCatalogRemote implements DshRemote {
  final flags={'memory':true,'readAloud':true,'translation':false};
  @override
  Future<Map<String,Object?>> featureStatus(String key,{bool? enabled}) async{
    if(enabled!=null)flags[key]=enabled;
    return {'enabled':flags[key],if(key=='readAloud')'provider':{'voices':['stella','tide'],'voice':'stella'}};
  }
  int mediaReads = 0;

  @override
  Future<Map<String, Object?>> mediaCatalog() async {
    mediaReads++;
    return {
      'platforms': [
        if (entries.containsKey('probe')) {'provider': 'plugin:probe:novelai:image'},
      ],
    };
  }

  Completer<void>? bundlesGate, cardsGate, serversGate;
  int cardReads = 0, stickerReads = 0;
  final phoneChanges = <bool?>[];
  final grants = <String>{};
  final roleReads = <String>[];
  bool phoneEnabled = false;
  bool phoneConnected = false;

  @override
  Future<Map<String, Object?>> phoneControl({
    bool? enabled,
    String? roleId,
  }) async {
    if (roleId == null) {
      phoneChanges.add(enabled);
      if (enabled != null) phoneEnabled = enabled;
    } else if (enabled == null) {
      roleReads.add(roleId);
    } else if (enabled) {
      grants.add(roleId);
    } else {
      grants.remove(roleId);
    }
    return {
      'enabled': phoneEnabled,
      'connected': phoneConnected,
      'allowed': grants.contains(roleId),
    };
  }

  static const _connectors = '@deepseek-ai/dsh-client-ui-connectors';
  final calls = <String>[];
  final _serverChanges = StreamController<Map<String, Object?>>.broadcast();
  final _servers = <String, Map<String, Object?>>{};
  var _serverRevision = 0;
  final entries = <String, Map<String, Object?>>{
    for (final (name, title) in const [
      ('one', '模板一'),
      ('two', '模板二'),
      ('three', '模板三'),
      ('four', '模板四'),
    ])
      name: _entry(name, title),
    'official': _entry('official', '测试连接器'),
    _connectors: {
      'name': _connectors,
      'enabled': true,
      'optional': true,
      'availability': 'installation',
    },
  };

  static Map<String, Object?> _entry(String name, String title) => {
    'name': name,
    'meta': {'title': title},
    'enabled': true,
    'installed': true,
    'removable': true,
    'update': 'registry',
    'availability': 'profile',
    'version': '1.0.0',
  };

  static const applied = {'application': 'applied', 'changed': true};

  @override
  Future<List<Map<String, Object?>>> pluginBundles() async {
    calls.add('list');
    if (bundlesGate case final gate?) await gate.future;
    return [for (final row in entries.values) Map.of(row)];
  }

  @override
  Future<void> setStickersEnabled(bool value) async {
    stickerChanges.add(value);
  }

  final stickerChanges = <bool>[];
  @override
  Future<Map<String, Object?>> stickerSettings() async {
    stickerReads++;
    return {'enabled': stickerChanges.lastOrNull??true};
  }

  @override
  Future<Map<String, Object?>> richMessageSettings() async {
    cardReads++;
    if (cardsGate case final gate?) await gate.future;
    return const {'enabled': true};
  }

  @override
  Future<Map<String, Object?>> setPluginBundleEnabled(
    String name,
    bool enabled,
  ) async {
    calls.add('enable:$name:$enabled');
    entries[name]!['enabled'] = enabled;
    return applied;
  }

  @override
  Future<Map<String, Object?>> installPluginBundle(
    String spec, {
    required String requestId,
    String? registry,
    List<String>? approvedBuilds,
  }) async {
    calls.add('install:$spec:$registry');
    entries['probe'] = _entry('probe', '测试插件');
    return applied;
  }

  Map<String, Object?>? versionList;
  String? updateRegistry;
  @override
  Future<Map<String, Object?>> pluginBundleVersions(String name) async {
    calls.add('versions:$name');
    return versionList ?? const {
      'status': 'listed',
      'versions': [
        {'version': '1.1.0', 'bundle': true},
      ],
    };
  }

  @override
  Future<Map<String, Object?>> updatePluginBundle(
    String name,
    String version, {
    String? registry,
  }) async {
    calls.add('update:$name:$version');
    updateRegistry = registry;
    entries[name]!.remove('error');
    entries[name]!['version'] = version;
    return applied;
  }

  @override
  Future<Map<String, Object?>> removePluginBundle(String name) async {
    calls.add('remove:$name');
    entries.remove(name);
    return applied;
  }

  Map<String, Object?> _snapshot() => {
    'available': true,
    'revision': _serverRevision.toString(),
    'servers': [for (final row in _servers.values) Map.of(row)],
  };

  void _changed() {
    _serverRevision++;
    _serverChanges.add(_snapshot());
  }

  @override
  Future<Set<String>> officialConnectorNames() async => const {'official'};

  @override
  Stream<Map<String, Object?>> watchMcpServers() async* {
    calls.add('watchServers');
    if (serversGate case final gate?) await gate.future;
    yield _snapshot();
    yield* _serverChanges.stream;
  }

  @override
  Stream<Map<String, Object?>> watchConnectorAccounts() => const Stream.empty();

  @override
  Future<void> saveMcpServer(
    Map<String, Object?> draft,
    String revision, {
    String? id,
  }) async {
    final name = draft['name'] as String;
    calls.add(['save', name, draft['transport'], revision].join(':'));
    _servers[name] = {
      'id': name,
      'name': name,
      'state': 'on',
      'raw': {
        'serverName': name,
        'transport': draft['transport'],
        'url': draft['url'],
        'headers': <String, Object?>{},
      },
      'inherited': false,
    };
    _changed();
  }

  @override
  Future<void> setMcpServerEnabled(
    String id,
    bool enabled,
    String revision,
  ) async {
    calls.add('mcp-enable:$id:$enabled:$revision');
    _servers[id]!['state'] = enabled ? 'on' : 'off';
    _changed();
  }

  @override
  Future<void> removeMcpServer(String id, String revision) async {
    calls.add('mcp-remove:$id:$revision');
    _servers.remove(id);
    _changed();
  }

  @override
  Future<List<Map<String, Object?>>> scanMcpImports() async => const [
    {'kind': 'codex', 'state': 'missing', 'path': 'config.toml'},
    {
      'kind': 'claude-code',
      'state': 'read',
      'path': '.claude.json',
      'servers': [
        {
          'id': 'from-claude',
          'name': 'from-claude',
          'digest': 'host-digest',
          'disabled': false,
        },
      ],
    },
  ];

  @override
  Future<List<Map<String, Object?>>> importMcpServers(
    List<Map<String, String>> picks,
  ) async {
    for (final pick in picks) {
      calls.add(['import', pick['id'], pick['digest']].join(':'));
    }
    return [
      {'id': picks.single['id'], 'status': 'imported'},
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryRemote extends _ModelCatalogRemote {
  final finish = Completer<void>();
  bool dailyOnly = false;
  final requests = <(String, String?)>[];
  String? organizedRole;
  (String, String)? organizedNames;
  final archiveReads = <String>[];
  @override
  Future<Map<String, Object?>> memorySettings(String roleId, {DshModelSelection? modelSelection}) async => {};
  @override
  Future<Map<String, Object?>> organizeMemory(
    String sessionId,
    String requestId,
    String? latestInput,
    String roleId, {
    required String roleName,
    required String userName,
  }) async {
    organizedRole = roleId;
    organizedNames = (roleName, userName);
    requests.add((sessionId, latestInput));
    await finish.future;
    return {
      'organized': true,
      'changes': dailyOnly ? 0 : 1,
      'moments': 1,
      'day': '2026/12/19.md',
    };
  }

  @override
  Future<Map<String, Object?>> memoryCore(String roleId) async => {
    'revision': 1,
    'entries': [
      if (!dailyOnly) {'section': '关于你', 'text': '喜欢草莓'},
    ],
  };
  @override
  Future<Map<String, Object?>> memoryArchive(String roleId, String path) async {
    expect(roleId, isNot('s'));
    if (organizedRole != null) expect(roleId, organizedRole);
    archiveReads.add(path);
    return switch (path) {
      '' => {
        'names': ['2026'],
      },
      '2026' => {
        'names': ['12'],
      },
      '2026/12' => {
        'names': ['19.md'],
      },
      '2026/12/19.md' => {'text': '# 2026-12-19\n\n一起去散步'},
      _ => throw StateError(path),
    };
  }
}

class _ExportRemote extends _ModelCatalogRemote {
  final exports = <String>[];
  Completer<void>? wait;

  @override
  Future<bool> exportSessionLog(
    String sessionId,
    Future<bool> Function(File) save,
  ) async {
    exports.add(sessionId);
    if (wait != null) await wait!.future;
    return save(File('dsh-session-$sessionId.zip'));
  }
}

class _ModelCatalogRemote implements DshRemote {
  @override
  Future<Map<String, Object?>> richMessageSettings() async => {};
  @override
  Future<DshPermissionCatalog> permissionCatalog() async =>
      (defaultId: 'test', options: [(id: 'test', name: '测试预设')]);
  int reads = 0;
  bool apiKeyConfigured = false;

  @override
  Future<Map<String, Object?>> describeSettings() async => const {
    'namespaces': [
      {
        'ns': 'relink-model-preferences',
        'value': {
          'providers': {
            'custom': {
              'parameters': {
                'second': {'temperature': 0.4},
              },
            },
          },
        },
      },
    ],
  };

  @override
  Future<Map<String, Object?>> modelCatalog() async {
    reads++;
    return {
      'default': const {'provider': 'custom', 'model': 'first'},
      'groups': [
        const {
          'id': 'custom',
          'name': '自定义提供商',
          'models': [
            {
              'id': 'first',
              'name': 'First model',
              'reasoning': {
                'efforts': [
                  {'id': 'low'},
                ],
              },
            },
            {
              'id': 'second',
              'name': 'Second model',
              'reasoning': {
                'efforts': [
                  {'id': 'high'},
                ],
              },
            },
          ],
        },
        if (apiKeyConfigured)
          const {
            'id': 'secured-models',
            'name': 'API provider',
            'models': [
              {'id': 'test', 'name': 'API model'},
            ],
          },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryStore extends PreviewStore {
  final values = <String, Object?>{};

  @override
  Future<void> save(Map<String, Object?> changed) async =>
      values.addAll(changed);
}

class _ReplyModeChat extends ChatState {
  _ReplyModeChat(
    PreviewStore store,
    this.dshConnection, {
    List<Conversation> chats = const [],
    String open = '',
  }) : super(store, chats: chats, saved: {'draftRole': '小测', 'open': open});

  @override
  final DshRemote dshConnection;

  @override
  String get dshOrigin => 'fixture:reply-mode';

  @override
  Future<DshChatPermissions> readChatPermissions(DshRemote remote) async {
    final catalog = await remote.permissionCatalog();
    return (current: catalog.defaultId, options: catalog.options);
  }
}

class _DictationStore extends MemoryStore {
  @override
  bool get canDictate => true;
}

class _AttachmentStore extends _DictationStore {
  @override
  bool get canPickChatAttachments => true;
}
