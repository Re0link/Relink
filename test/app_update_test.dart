import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/app_update.dart';
import 'package:relink/app_update_dialog.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/lobby.dart';
import 'package:relink/main.dart';

Map<String, Object?> release({String? notes}) => {
  'schemaVersion': 1,
  'platform': 'android',
  'channel': 'stable',
  'latest': {
    'versionCode': 2253,
    'version': '0.2.0',
    'size': 10485760,
    'sha256': 'ab' * 32,
    'notes': notes ?? '### 更新\n\n- 支持 **引用回复**。',
    'url': 'https://download.re0link.com/android/stable/relink-2253.apk',
  },
};

void main() {
  test(
    'manifest uses Android installed versionCode and rejects wrong scheme, path and digest',
    () {
      expect(AppRelease.parse({...release(), 'latest': null}, 2252), isNull);
      expect(AppRelease.parse(release(), 2253), isNull);
      expect(AppRelease.parse(release(), 2254), isNull);
      expect(AppRelease.parse(release(), 2252)!.version, '0.2.0');
      const asset =
          'https://github.com/Re0link/Relink/releases/download/v0.2.0/relink-2253.apk';
      final both = release();
      (both['latest'] as Map<String, Object>).addAll({
        'mirrorUrl': asset,
        'githubUrl': AppRelease.github,
      });
      expect(AppRelease.parse(both, 2252)!.mirror, asset);
      for (final field in [
        {'url': 'https://download.re0link.com/other.apk'},
        {'url': 'http://download.re0link.com/android/a.apk'},
        {'url': 'https://other.test/android/a.apk'},
        {'size': 0},
        {'sha256': 'not-a-digest'},
        {'mirrorUrl': 'file:///sdcard/a.apk'},
        {'mirrorUrl': asset.replaceFirst('Re0link', 'other')},
        {'mirrorUrl': asset.replaceFirst('v0.2.0', 'v0.2.1')},
        {'mirrorUrl': asset.replaceFirst('2253', '2254')},
        {'mirrorUrl': '$asset?redirect=1'},
        {'url': 'https://download.re0link.com/android/stable/../a.apk'},
        {'githubUrl': 'https://github.com/other/Relink'},
        {'githubUrl': 'https://github.com.bad.example/org/repo'},
      ]) {
        final change = release();
        (change['latest'] as Map).addAll(field);
        expect(() => AppRelease.parse(change, 2252), throwsFormatException);
      }
    },
  );

  test('progress publishes only changed values and whole percentages', () {
    final updates = AppUpdates()..offer(AppRelease.demo);
    var states = 0, meters = 0, badges = 0;
    updates.status.addListener(() => states++);
    updates.progress.addListener(() => meters++);
    updates.badge.addListener(() => badges++);
    void send(int n) =>
        updates.receive({'phase': 'downloading', 'bytes': n, 'speed': 512});
    for (var i = 0; i < 100; i++) {
      send(1);
    }
    expect((states, meters, badges), (1, 1, 0));
    send(2);
    send(2 * 1024 * 1024);
    expect((states, meters, badges), (1, 3, 1));
  });

  for (final dark in [false, true]) {
    testWidgets('release notes, picker, pause, retry and install dark=$dark', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(dark ? 320 : 390, dark ? 568 : 862);
      addTearDown(t.view.reset);
      final updates = AppUpdates()..offer(AppRelease.demo);
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AppUpdates.channel, (call) async {
        calls.add(call.method);
        if (call.method == 'start' || call.method == 'pause') {
          updates.receive({
            'phase': call.method == 'start' ? 'downloading' : 'paused',
            'mirror': call.arguments?['mirror'] ?? updates.status.value.mirror,
            'bytes': AppRelease.demo.size * 42 ~/ 100 + 1,
            'speed': 3276800,
          });
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(AppUpdates.channel, null),
      );
      await t.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  UpdateBadge(updates, () => showAppUpdate(context, updates)),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await t.tap(find.text(label).hitTestable().last);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      await tap('有新版本');
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.textContaining('**', findRichText: true), findsNothing);
      expect(find.textContaining('引用回复', findRichText: true), findsOneWidget);
      if (!dark)
        expect(
          t.getSize(find.byType(Dialog).first).width,
          greaterThanOrEqualTo(328),
        );
      await tap('下载线路');
      await tap('GitHub');
      await tap('完成');
      expect(find.text('GitHub'), findsOneWidget);
      await tap('立即更新');
      expect(updates.status.value.mirror, isTrue);
      expect(find.textContaining('42%', findRichText: true), findsWidgets);
      await tap('暂停下载');
      await tap('继续下载');
      await tap('后台下载');
      expect(find.byType(Dialog), findsNothing);
      await tap('下载中 42%');
      updates.receive({'phase': 'interrupted', 'error': '中断'});
      await t.pumpAndSettle();
      await tap('重试');
      updates.receive({'phase': 'checking', 'bytes': AppRelease.demo.size});
      await t.pumpAndSettle();
      expect(find.text('正在校验安装包'), findsOneWidget);
      updates.receive({'phase': 'ready', 'bytes': AppRelease.demo.size});
      await t.pumpAndSettle();
      await tap('稍后安装');
      expect(
        t.widget<Icon>(find.byIcon(Icons.check_rounded)).color,
        Color(dark ? 0xfff1f2f5 : 0xff1c1e24),
      );
      await tap('可安装更新');
      await tap('完成演示');
      expect(updates.release, isNull);
      expect(calls, ['start', 'pause', 'start', 'start', 'cancel']);
    });
  }

  testWidgets('long Markdown scrolls with fixed actions and no fake links', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 520);
    addTearDown(t.view.reset);
    final updates = AppUpdates()
      ..offer(
        AppRelease.parse(
          release(notes: '### 体验优化\n\n- **支持**新版本\n\n' * 45),
          2252,
        ),
      );
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    showAppUpdate(t.element(find.byType(Scaffold)), updates);
    await t.pumpAndSettle();
    expect(find.textContaining('GitHub'), findsNothing);
    final y = t.getCenter(find.text('立即更新')).dy;
    await t.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -320),
    );
    await t.pumpAndSettle();
    expect(t.getCenter(find.text('立即更新')).dy, y);
    expect(find.text('立即更新').hitTestable(), findsOneWidget);
    await t.tap(find.text('稍后再说'));
    await t.pumpAndSettle();
  });

  testWidgets(
    'sidebar restores download without rebuilding lobby or showing bottom UI',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final u = AppUpdates.instance..offer(AppRelease.demo);
      addTearDown(() => u.offer(null));
      final chat = ChatState(
        const PreviewStore(),
        chats: const [Conversation('current', '小测', [])],
      );
      addTearDown(chat.dispose);
      await t.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await t.pumpAndSettle();
      final lobby = t.element(find.byType(Lobby));
      expect(find.byType(UpdateBadge), findsNothing);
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
          u.receive({
            'phase': 'downloading',
            'bytes': (AppRelease.demo.size * n + 99) ~/ 100,
          });
          await t.pump(const Duration(milliseconds: 250));
        }
        expect((lobbyBuilds, layouts, paints), (0, 0, 0));
        expect(find.textContaining('下载中'), findsNothing);
        await t.tap(find.bySemanticsLabel('侧边栏').hitTestable());
        await t.pumpAndSettle();
        expect(find.text('下载中 40%'), findsOneWidget);
        await t.tap(find.text('下载中 40%'));
        await t.pumpAndSettle();
        expect(find.text('正在下载更新'), findsOneWidget);
        await t.tap(find.text('后台下载'));
        await t.pumpAndSettle();
        expect(find.byType(UpdateBadge), findsNothing);
      } finally {
        debugOnRebuildDirtyWidget = old;
        debugOnProfilePaint = originalPaint;
        debugPrint = originalPrint;
        debugPrintLayouts = originalLayout;
      }
    },
  );
}
