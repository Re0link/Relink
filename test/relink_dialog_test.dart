import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/controls.dart';
import 'package:relink/relink_dialog.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('shared dialog keeps message geometry and colors dark=$dark', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: const Scaffold(body: SizedBox()),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      Future<bool> open() => confirmRelink(
        context,
        title: '删除这段对话？',
        detail: '这段对话和其中的消息将从本机移除。',
        action: '删除',
        destructive: true,
      );
      final cancelled = open();
      await tester.pumpAndSettle();
      final card = tester.widget<Dialog>(find.byType(Dialog));
      expect(card.backgroundColor, context.drawer);
      expect(card.elevation, 0);
      expect(card.surfaceTintColor, Colors.transparent);
      expect(
        (card.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(22),
      );
      final title = find.text('删除这段对话？');
      expect(tester.getCenter(title).dx, 180);
      expect(tester.widget<Text>(title).style!.fontSize, 17);
      expect(
        tester.widget<Text>(find.textContaining('从本机移除')).textAlign,
        TextAlign.center,
      );
      final cancel = find.widgetWithText(TextButton, '取消');
      final confirm = find.widgetWithText(TextButton, '删除');
      expect(tester.getSize(cancel), tester.getSize(confirm));
      expect(tester.getSize(cancel).height, greaterThanOrEqualTo(50));
      expect(tester.getRect(cancel).left, 28);
      expect(tester.getRect(confirm).right, 332);
      expect(tester.getCenter(find.byType(VerticalDivider)).dx, 180);
      Color? color(Finder button) =>
          tester.widget<TextButton>(button).style!.foregroundColor!.resolve({});
      expect(color(cancel), accent);
      expect(color(confirm), Color(dark ? 0xffff696e : 0xffcf333c));
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(await cancelled, isFalse);
      final accepted = open();
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(await accepted, isTrue);
    });
  }

  testWidgets(
    'long disclosures scroll above pinned actions with the keyboard up',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.4)),
            child: child!,
          ),
          home: const Scaffold(body: SizedBox()),
        ),
      );
      final result = confirmRelink(
        tester.element(find.byType(Scaffold)),
        title: '运行本地命令',
        detail: '说明内容。' * 100,
        action: '运行',
      );
      await tester.pumpAndSettle();
      final run = find.text('运行');
      final bounds = tester.getRect(run);
      expect(bounds.bottom, lessThan(340));
      final text = find.textContaining('说明内容');
      expect(tester.widget<Text>(text).maxLines, isNull);
      final top = tester.getTopLeft(text).dy;
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -150),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(text).dy, lessThan(top));
      expect(tester.getRect(run), bounds);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    },
  );
}
