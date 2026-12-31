import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/controls.dart';
import 'package:relink/lobby.dart';
import 'package:relink/main.dart';
import 'package:relink/settings.dart';

const channel = MethodChannel('app.rp.preview/platform');

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late ChatState chat;
  late List<String> attempts;
  late String error;
  late Completer<void> pending;
  late List<MethodCall> exports;
  setUp(() {
    attempts = [];
    exports = [];
    error = 'dsh_start';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'startDsh') {
        attempts.add(call.arguments['action'] as String);
        await pending.future;
        if (error == 'bad') return 'not-an-address';
        throw PlatformException(code: error);
      }
      if (call.method == 'exportDshDiagnostics' ||
          call.method == 'openAndroidSettings' ||
          call.method == 'dshClientResult') {
        exports.add(call);
        return true;
      }
      throw MissingPluginException();
    });
    chat = ChatState(
      const PreviewStore(),
      localDshEnabled: true,
      chats: const [Conversation('one', '小测', [])],
    );
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    chat.dispose();
  });

  testWidgets(
    'slow startup isolates progress and duplicate retries from lobby',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 780);
      addTearDown(t.view.reset);
      pending = Completer();
      final start = chat.startLocalDsh();
      await t.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await t.pump(const Duration(milliseconds: 2999));
      expect(find.textContaining('本机服务正在启动'), findsNothing);
      await t.pump(const Duration(milliseconds: 1));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('本机服务正在启动'), findsOneWidget);
      final lobby = t.element(find.byType(Lobby));
      final old = debugOnRebuildDirtyWidget;
      final render = t.renderObject(find.byType(Lobby));
      final name = '${render.toStringShort()} ';
      final originalPrint = debugPrint;
      final originalLayout = debugPrintLayouts;
      final originalPaint = debugOnProfilePaint;
      var lobbyBuilds = 0, layouts = 0, paints = 0;
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out (') ?? false) {
          if (message!.contains(name)) layouts++;
          return;
        }
        originalPrint(message, wrapWidth: wrapWidth);
      };
      debugOnProfilePaint = (object) {
        if (identical(object, render)) paints++;
      };
      debugOnRebuildDirtyWidget = (e, built) {
        if (identical(e, lobby)) lobbyBuilds++;
      };
      try {
        for (var n = 1; n <= 40; n++) {
          await chat.startLocalDsh();
          await t.pump(const Duration(milliseconds: 25));
        }
        expect((lobbyBuilds, layouts, paints), (0, 0, 0));
      } finally {
        debugOnRebuildDirtyWidget = old;
        debugOnProfilePaint = originalPaint;
        debugPrint = originalPrint;
        debugPrintLayouts = originalLayout;
      }

      expect(attempts, ['start']);
      pending.complete();
      await t.pumpAndSettle();
      await start;
      expect(find.text('本机服务启动失败'), findsOneWidget);
      await t.tap(find.text('重试'));
      await t.pumpAndSettle();
      expect(find.textContaining('重连失败'), findsOneWidget);
      await t.tap(find.text('去处理'));
      await t.pumpAndSettle();
      await t.tap(find.text('重启服务'));
      await t.pumpAndSettle();
      expect(find.text('重启失败'), findsOneWidget);
      await t.tap(find.text('修复服务'));
      await t.pumpAndSettle();
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(attempts, ['start', 'retry', 'restart']);
      await t.tap(find.text('修复服务'));
      await t.pumpAndSettle();
      await t.tap(find.text('修复'));
      await t.pumpAndSettle();
      expect(attempts.last, 'repair');
      expect(find.text('修复失败'), findsOneWidget);
      await t.tap(find.text('导出诊断日志'));
      await t.pumpAndSettle();
      expect(exports, isEmpty);
      await t.tap(find.text('导出'));
      await t.pumpAndSettle();
      expect(exports.single.method, 'exportDshDiagnostics');
      expect(exports.single.arguments['phase'], 'repairFailed');
    },
  );

  testWidgets('keep-alive sheet separates permission from task protection', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.reset);
    var allowed = false, enabled = false, reads = 0, opens = 0;
    final writes = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'androidSettingsStatus':
          expect(call.arguments, 'keepAlive');
          reads++;
        case 'openAndroidSettings':
          expect(call.arguments, 'overlay');
          opens++;
          return true;
        case 'setEnhancedKeepAlive':
          enabled = call.arguments as bool;
          writes.add(enabled);
        default:
          throw MissingPluginException();
      }
      return {'enabled': enabled, 'overlay': allowed};
    });
    await t.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await t.pumpAndSettle();
    Navigator.of(t.element(find.byType(Lobby))).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(chat: chat, version: 'test'),
      ),
    );
    await t.pumpAndSettle();
    const title = '增强后台保活';
    await t.ensureVisible(find.text(title));
    await t.pumpAndSettle();
    expect(find.byType(RelinkToggle), findsNothing);
    expect(find.text('已关闭'), findsOneWidget);
    expect(
      t.getTopLeft(find.text(title)).dx,
      t.getTopLeft(find.text('本机服务')).dx,
    );
    await t.tap(find.text(title));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('悬浮窗权限')).dy, greaterThan(550));
    expect(find.text('未授权'), findsOneWidget);
    expect(reads, 1);
    Future<void> resume() async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
    }

    Future<void> toggle() async {
      await t.tap(find.byType(RelinkToggle));
      await t.pumpAndSettle();
    }

    await toggle();
    await resume();
    expect(writes, isEmpty);
    expect(t.widget<RelinkToggle>(find.byType(RelinkToggle)).value, isFalse);
    await toggle();
    allowed = true;
    await resume();
    expect(writes, [true]);
    expect(find.text('已授权'), findsOneWidget);
    expect(opens, 2);
    await resume();
    expect(reads, 4);
    expect(writes, [true]);
    allowed = false;
    await resume();
    expect(find.text('未授权'), findsWidgets);
    await toggle();
    expect(writes, [true, false]);
    await t.tap(find.text('悬浮窗权限'));
    await t.pumpAndSettle();
    allowed = true;
    await resume();
    expect(opens, 3);
    expect(writes, [true, false]);
    await toggle();
    expect(writes, [true, false, true]);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(RelinkToggle), findsNothing);
    expect(find.text('已开启'), findsOneWidget);
  });

  testWidgets(
    'settings always exposes storage recovery and device information',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      pending = Completer()..complete();
      error = 'dsh_storage';
      await chat.startLocalDsh();
      await t.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await t.pumpAndSettle();
      final context = t.element(find.byType(Lobby));
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsPage(chat: chat, version: 'test'),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('本机服务'));
      expect(find.text('空间不足'), findsOneWidget);
      await t.tap(find.text('本机服务'));
      await t.pumpAndSettle();
      await t.tap(find.text('管理存储空间'));
      await t.pumpAndSettle();
      expect(exports.single.arguments, 'storage');
      error = 'dsh_abi';
      chat.pauseDshPolling();
      await chat.resumeDshPolling();
      await t.pumpAndSettle();
      await t.tap(find.text('查看设备信息'));
      await t.pumpAndSettle();
      expect(exports.last.arguments, 'device');
      expect(attempts, ['start', 'retry']);
    },
  );
  test('native failures distinguish files, package, ABI and timeout', () async {
    pending = Completer()..complete();
    for (final entry in const {
      'dsh_files': LocalService.files,
      'dsh_package': LocalService.package,
      'dsh_abi': LocalService.unsupported,
      'dsh_timeout': LocalService.timeout,
    }.entries) {
      error = entry.key;
      await chat.startLocalDsh();
      expect(chat.localService.value, entry.value);
      expect(chat.dshStatus.value, DshHostStatus.failed);
    }
  });
  test('handshake diagnostic omits invitation and error text', () async {
    pending = Completer()..complete();
    error = 'bad';
    await chat.startLocalDsh();
    expect(exports.single.arguments['stage'], 'handshake');
    expect(exports.single.arguments['code'], 'connection');
    expect(
      exports.single.arguments.toString(),
      isNot(contains('not-an-address')),
    );
  });
}
