import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/companion_document.dart';
import 'package:relink/workspace_location.dart';
import 'package:relink/workspace_files.dart';

void main() {
  testWidgets('workspace browses a single level and reads Markdown and JSONL', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('relink-files-');
    addTearDown(() => root.deleteSync(recursive: true));
    final month = Directory('${root.path}/memory/2026/12')
      ..createSync(recursive: true);
    File('${month.path}/19.md').writeAsStringSync('# 临时测试\n\n今日记录');
    File('${root.path}/photo.png').writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    const log = '{"seq":1}\n{"seq":2}';
    File('${root.path}/session.jsonl').writeAsStringSync(log);
    File('${root.path}/.hidden').writeAsStringSync('hidden');
    Directory('${root.path}/.relink-keys').createSync();
    final chat = ChatState(
      const PreviewStore(),
      saved: const {
        'roleIds': '{"测试":"workspace-fixture"}',
        'customRoles': '[{"name":"测试","description":"角色正文"}]',
      },
    );
    addTearDown(chat.dispose);
    tester.view.physicalSize = const Size(340, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final platform = tester.binding.defaultBinaryMessenger;
    platform.setMockMethodCallHandler(workspaceChannel, (call) async {
      expect(call.method, 'systemFilesPath');
      return root.path;
    });
    addTearDown(
      () => platform.setMockMethodCallHandler(workspaceChannel, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () => openSystemFiles(ctx),
                  child: const Text('浏览文件'),
                ),
                TextButton(
                  onPressed: () =>
                      openCompanionDocument(ctx, chat, chat.role('测试')),
                  child: const Text('编辑人设'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder target, {Finder? until}) async {
      await tester.tap(target);
      await tester.pump();
      if (until != null) {
        for (int i = 0; i < 100; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (until.evaluate().isNotEmpty) break;
        }
      }
      await tester.pumpAndSettle();
    }

    await tap(find.text('浏览文件'), until: find.text('memory'));
    expect(find.text('.hidden'), findsOneWidget);
    expect(find.text('.relink-keys'), findsNothing);
    expect(find.text('memory'), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).image, isA<ResizeImage>());
    await tap(find.text('photo.png'), until: find.byType(InteractiveViewer));
    final viewer = find.byType(InteractiveViewer);
    expect(tester.getSize(viewer), const Size(340, 700));
    expect(find.byTooltip('关闭'), findsOneWidget);
    expect(find.byTooltip('下载'), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    final transform = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    for (final scale in [3.0, 1.0]) {
      await tester.tap(viewer);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(viewer);
      await tester.pumpAndSettle();
      expect(transform.value.getMaxScaleOnAxis(), scale);
    }
    await tap(find.byTooltip('关闭'));
    File('${root.path}/later.md').writeAsStringSync('later');
    await tap(find.bySemanticsLabel('显示与排序'));
    await tap(find.text('以网格显示'));
    expect(find.byType(GridView), findsOneWidget);
    expect(find.bySemanticsLabel('反转顺序'), findsNothing);
    expect(find.text('名称'), findsNothing);
    await tap(find.bySemanticsLabel('显示与排序'));
    await tap(find.text('按上次打开时间排序'));
    expect(find.text('later.md'), findsNothing);
    for (final (name, next) in [
      ('memory', '2026'),
      ('2026', '12'),
      ('12', '19.md'),
    ]) {
      await tap(find.text(name), until: find.text(next));
    }
    await tap(find.text('19.md'), until: find.bySemanticsLabel('更多操作'));
    expect(find.text('今日记录', findRichText: true), findsWidgets);
    for (int i = 0; i < 4; i++) {
      await tap(find.bySemanticsLabel('返回'));
    }
    await tap(find.text('session.jsonl'), until: find.bySemanticsLabel('更多操作'));
    expect(find.text(log, findRichText: true), findsWidgets);
    expect(find.bySemanticsLabel('编辑文件'), findsNothing);
    await tap(find.bySemanticsLabel('更多操作'));
    expect(find.text('清空文件'), findsNothing);
    expect(find.text('复制'), findsOneWidget);
    await tester.tapAt(const Offset(16, 480));
    await tester.pumpAndSettle();
    await tap(find.bySemanticsLabel('返回'));
    await tap(find.bySemanticsLabel('显示与排序'));
    expect(find.text('系统文件'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(find.bySemanticsLabel('返回'));
    await tap(find.text('编辑人设'));
    expect(find.text('人设', findRichText: true), findsOneWidget);
    expect(find.text('角色正文', findRichText: true), findsOneWidget);
    expect(find.bySemanticsLabel('编辑文件'), findsOneWidget);
    await tap(find.bySemanticsLabel('编辑文件'));
    await tester.enterText(find.byType(TextField), '不保留');
    await tap(find.text('取消'));
    expect(chat.role('测试').description, '角色正文');
    await tap(find.bySemanticsLabel('返回'));
    expect(find.text('IDENTITY.md'), findsNothing);
  });
}
