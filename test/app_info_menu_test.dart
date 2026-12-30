import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:relink/app_info_menu.dart';
import 'package:relink/app_update.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/settings.dart';

class _Checks extends AppUpdates {
  final pending = Completer<bool>();
  int calls = 0;
  @override
  Future<bool> check() {
    calls++;
    return pending.future;
  }
}

void main() {
  Future<void> open(
    WidgetTester t,
    AppUpdates updates, {
    bool dark = false,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(dark ? 320 : 390, dark ? 568 : 862);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Scaffold(
          body: Column(
            children: [
              SettingsTopBar(
                '设置',
                trailing: AppInfoMenu('0.1.0 (2253)', updates: updates),
              ),
            ],
          ),
        ),
      ),
    );
    final button = find.bySemanticsLabel('应用信息');
    final bounds = t.getRect(button);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(t.getRect(find.text('开源许可')).top, greaterThan(bounds.bottom));
    expect(find.text('Relink Android 版'), findsOneWidget);
    expect(find.text('0.1.0 (2253)'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  }

  test('uses installed package version and build number', () async {
    PackageInfo.setMockInitialValues(
      appName: 'Relink',
      packageName: 'app.rp.preview.flutterdev',
      version: '1.2.3',
      buildNumber: '2345',
      buildSignature: '',
    );
    expect(await const PreviewStore().version(), '1.2.3 (2345)');
  });

  for (final ok in [true, false]) {
    testWidgets('opening only shows info and checks on request, success=$ok', (
      t,
    ) async {
      final source = _Checks();
      await open(t, source, dark: !ok);
      expect(source.calls, 0);
      await t.tap(find.text('检查更新'));
      await t.pump();
      expect(find.text('正在检查更新'), findsOneWidget);
      await t.tap(find.text('正在检查更新'));
      expect(source.calls, 1);
      source.pending.complete(ok);
      await t.pumpAndSettle();
      expect(find.text(ok ? '已是最新版本' : '检查失败，点按重试'), findsOneWidget);
      expect(find.text('0.1.0 (2253)'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await t.tapAt(const Offset(25, 435));
      await t.pumpAndSettle();
      expect(find.text('开源许可'), findsNothing);
    });
  }

  testWidgets('copy installed version without closing the menu', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    String? value;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        value = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await open(t, _Checks());
    await t.tap(find.text('0.1.0 (2253)'));
    await t.pumpAndSettle();
    expect(value, 'Relink Android 版 0.1.0 (2253)');
    expect(find.text('检查更新'), findsOneWidget);
  });

  testWidgets('dismiss during check does not reopen a dialog', (t) async {
    final source = _Checks();
    await open(t, source);
    await t.tap(find.text('检查更新'));
    await t.pump();
    await t.tapAt(const Offset(24, 440));
    await t.pumpAndSettle();
    source.offer(AppRelease.demo);
    source.pending.complete(true);
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('existing release opens only from its row', (t) async {
    final source = _Checks()..offer(AppRelease.demo);
    await open(t, source);
    expect(find.byType(Dialog), findsNothing);
    await t.tap(find.text('查看新版本'));
    await t.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('开源许可'), findsNothing);
    expect(source.calls, 0);
    await t.tap(find.text('稍后再说'));
    await t.pumpAndSettle();
  });
}
