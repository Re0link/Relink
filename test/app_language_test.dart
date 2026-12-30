import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/app_language.dart';
import 'package:relink/ui_translations.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/main.dart';
import 'package:relink/settings.dart';

class _Store extends PreviewStore {
  final writes = <Map<String, Object?>>[];
  @override
  Future<void> save(Map<String, Object?> changed) async {
    writes.add(changed);
  }
}

void main() {
  test('translations have seven variants and preserve substitution slots', () {
    final slot = RegExp(r'\{\d+\}');
    List<String> slots(String s) =>
        slot.allMatches(s).map((m) => m[0]!).toList()..sort();
    for (final row in uiTranslations.entries) {
      expect(row.value, hasLength(7), reason: row.key);
      for (final text in row.value) {
        expect(text.trim(), isNotEmpty, reason: row.key);
        expect(slots(text), slots(row.key), reason: row.key);
      }
    }
  });
  testWidgets(
    'language changes update existing routes and persist without notifying chat',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(380, 830);
      addTearDown(tester.view.reset);
      final store = _Store();
      final chat = ChatState(store);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => SettingsPage(chat: chat, version: 'test'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      var notifications = 0;
      chat.addListener(() => notifications++);
      var lang = AppLanguage.zh;
      for (final next in [...AppLanguage.values, AppLanguage.en]) {
        final label = find.text(lang.text('语言'));
        expect(
          tester.getTopLeft(label).dy,
          lessThan(tester.getTopLeft(find.text(lang.text('聊天显示'))).dy),
        );
        expect(find.text(lang.label), findsNothing);
        await tester.tap(label);
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(SettingsTopBar), findsOneWidget);
        final tile = find.byKey(ValueKey(next));
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(find.text(next.text('设置')), findsOneWidget);
        expect(
          Localizations.localeOf(tester.element(find.byType(SettingsPage))),
          next.locale,
        );
        expect(tester.takeException(), isNull);
        lang = next;
      }
      expect(
        store.writes.where((row) => row.containsKey('language')),
        hasLength(8),
      );
      expect(notifications, 0);
      expect(
        ChatState(_Store(), saved: store.writes.last).languageChanges.value,
        AppLanguage.en,
      );
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.text('Messages'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      chat.dispose();
    },
  );
}
