import 'dart:convert';
import 'package:relink/plugin_web_surface.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/space_bubble.dart';
import 'package:relink/space_library.dart';
import 'package:relink/space_icon.dart';
import 'package:relink/spaces.dart';

class _Remote implements DshRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends SpaceLibrary {
  _Library(Directory root) : super(root: () async => root);
  int reads = 0;
  @override
  Future<String> source(String id) async {
    reads++;
    return '<html>home</html>';
  }
}

void main() {
  testWidgets('space preview has no host navigation', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: SpacePage.preview('<html></html>')),
    );
    final page = tester.state<SpacePageState>(find.byType(SpacePage));
    expect(await page.request('ready', {}), containsPair('preview', true));
    expect(await page.request('save', {'value': 'sample'}), isNull);
    expect(await page.request('load', {}), 'sample');
    for (final action in ['exit', 'openSidebar', 'setNavigation']) {
      expect(await page.request(action, {'mode': 'custom'}), isFalse);
    }
    expect(find.byType(SpacePage), findsOneWidget);
    expect(find.bySemanticsLabel('侧边栏'), findsNothing);
    expect(find.bySemanticsLabel('返回'), findsNothing);
  });

  testWidgets('space safe area changes keep one Android document and port', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final loads = <String>[];
    final events = <Map<String, dynamic>>[];
    final channels = <MethodChannel>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final id = (call.arguments as Map)['id'];
        final channel = MethodChannel('plugin/page/$id');
        channels.add(channel);
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'load') loads.add(call.arguments as String);
          if (call.method == 'event')
            events.add(
              jsonDecode(call.arguments as String) as Map<String, dynamic>,
            );
          return null;
        });
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    final html = Future.value(
      '<html><body style="position:fixed;top:0;height:100vh">我的家</body></html>',
    );
    Widget page(double top) => MaterialApp(
      home: PluginWebSurface(
        safeArea: EdgeInsets.only(top: top, bottom: 20),
        document: html,
        sdkAsset: 'assets/spaces/sdk.js',
        onRequest: (_, _) async => null,
        onFailure: () => fail('surface failed'),
      ),
    );
    await tester.pumpWidget(page(0));
    await tester.pumpAndSettle();
    expect(loads.single, contains('--safe-area-inset-top:0.0px'));
    expect(loads.single, contains('--safe-area-inset-bottom:20.0px'));
    await messenger.handlePlatformMessage(
      channels.single.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('call', '{"method":"ready","id":1,"args":{}}'),
      ),
      null,
    );
    for (var i = 0; i < 6; i++) {
      await tester.pumpWidget(page(0));
    }
    expect(events, hasLength(1));
    await tester.pumpWidget(page(86));
    expect(events.last['safeArea'], [86, 0, 20, 0]);
    expect(events, hasLength(2));
    expect(loads, hasLength(1));
    expect(channels, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'space icon sheet supports swipes, tabs, arrows and original artwork',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const svg =
          '<svg viewBox="0 0 64 64"><circle cx="32" cy="32" r="28" fill="#673AB7"/></svg>';
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  result = await pickSpaceIcon(ctx, 'home', svg);
                },
                child: const Text('选择'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('选择'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('🌙').hitTestable(), findsOneWidget);
      await tester.drag(find.byType(TabBarView), const Offset(-280, 0));
      await tester.pumpAndSettle();
      expect(find.text('🐻').hitTestable(), findsOneWidget);
      await tap(find.bySemanticsLabel('下一页'));
      expect(find.text('🍕').hitTestable(), findsOneWidget);
      await tap(find.text('趣玩'));
      await tap(find.text('🎰').hitTestable());
      expect(result, '🎰');
      await tap(find.text('选择'));
      await tap(find.text('原图标'));
      expect(result, svg);
    },
  );
  test(
    'published space follows invitation and survives chat storage',
    () async {
      final row = DshChatRow({
        'node': <String, Object?>{
          'kind': 'assistant-step',
          'key': 'step',
          'visibility': 'visible',
          'data': <String, Object?>{
            'turn': 7,
            'status': 'settled',
            'blocks': [
              <String, Object?>{'kind': 'text', 'text': '家建好啦，进来看看。'},
            ],
          },
        },
      });
      final id = 'a' * 32;
      final entries = await assistantCardReply(
        _Remote(),
        'room',
        'batch',
        row,
        'reply',
        publications: [RichMessage.space(id, '我们的家')],
      );
      final saved = decodeConversations(
        encodeConversations([
          Conversation(
            'room',
            '小测',
            entries!,
            dshSession: 'room',
            dshOrigin: 'host',
          ),
        ]),
      ).single.messages;
      expect(saved, hasLength(3));
      expect(saved.first.processTurn, 7);
      expect(saved[1].companionBubble, (step: 'step', index: 0));
      expect(saved.last.companionGroup, saved[1].companionGroup);
      expect(saved.last.richMessage!.isTemplate, isFalse);
      expect(saved.last.richMessage!.id, id);
      expect(saved.last.replyText(null), '[空间] 我们的家');
    },
  );

  testWidgets(
    'one preview per space version despite rebuilds, rename and reopen',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('bubble-'),
      ))!;
      final library = _Library(root);
      final id = (await tester.runAsync(
        () => library.install('我们的家', '<html>home</html>', sourceKey: 'house'),
      ))!;
      const channel = MethodChannel('app.rp.preview/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      var captures = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'spacePreview');
        expect(call.arguments, contains('preview:true'));
        expect(call.arguments, contains('<html>home</html>'));
        captures++;
        return null;
      });
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await root.delete(recursive: true);
      });
      Widget view() => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 270,
            child: SpaceBubble(
              entry: RichMessage.space(id, '我们的家'),
              library: library,
            ),
          ),
        ),
      );
      for (int i = 0; i < 20; i++) {
        await tester.pumpWidget(view());
      }
      await tester.pumpAndSettle();
      expect(find.text('我们的家'), findsOneWidget);
      expect(find.byTooltip('管理空间'), findsNothing);
      await tester.longPress(find.text('我们的家'));
      await tester.pumpAndSettle();
      expect(find.text('移至侧边栏'), findsOneWidget);
      await tester.tapAt(const Offset(790, 580));
      await tester.pumpAndSettle();
      expect(captures, 1);
      expect(library.reads, 1);
      await tester.tap(find.text('我们的家'));
      await tester.pumpAndSettle();
      expect(find.byType(SpacePage), findsOneWidget);
      expect(find.bySemanticsLabel('空间菜单'), findsNothing);
      final page = tester.state<SpacePageState>(find.byType(SpacePage));
      expect(
        await page.request('ready', {}),
        containsPair('canOpenSidebar', false),
      );
      expect(await page.request('exit', {}), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(SpacePage), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view());
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await library.rename(id, '小窝');
        await library.install('另一个', '<html>other</html>');
      });
      await tester.pumpAndSettle();
      expect(find.text('小窝'), findsOneWidget);
      expect(captures, 1);
      await tester.runAsync(
        () => library.install('小窝', '<html>new</html>', sourceKey: 'house'),
      );
      await tester.pumpAndSettle();
      expect(captures, 2);
      expect(library.reads, 2);
      await tester.runAsync(() => library.remove(id));
      await tester.pumpAndSettle();
      expect(find.textContaining('空间已移除'), findsOneWidget);
      expect(captures, 2);
    },
  );
}
