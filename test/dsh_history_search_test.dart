import 'package:relink/chat_state.dart';
import 'package:relink/design_widgets.dart';
import 'package:relink/search.dart';
import 'package:flutter/rendering.dart'
    show debugPrintLayouts, debugOnProfilePaint;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('search reads the DSH transcript once across edited queries', (
    tester,
  ) async {
    final chat = _SearchChat();
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LobbyPage(
            '消息',
            actions: const [],
            onDrawer: () {},
            searchLabel: '搜索',
            searchHint: '搜索角色或聊天记录',
            searchResults: (q, close) => HistorySearchResults(
              chat: chat,
              query: q,
              onSelected: (_) => close(),
            ),
            child: const Text('原列表'),
          ),
        ),
      ),
    );
    final original = ModalRoute.of(tester.element(find.text('原列表')));
    await tester.tap(find.bySemanticsLabel('搜索'));
    await tester.pumpAndSettle();
    expect(
      ModalRoute.of(tester.element(find.byType(EditableText))),
      same(original),
    );

    Future<void> findMatch(String query, String snippet) async {
      await tester.enterText(find.byType(EditableText), query);
      await tester.pump(const Duration(milliseconds: 80));
      final hit = find.text(snippet);
      for (var i = 0; i < 40 && hit.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(hit, findsOneWidget);
    }

    await findMatch('用户', 'DSH的用户原文');
    await tester.pumpAndSettle();
    final result = tester.renderObject(find.text('DSH的用户原文'));
    final oldBuild = debugOnRebuildDirtyWidget;
    final oldPaint = debugOnProfilePaint;
    final oldLayouts = debugPrintLayouts;
    final oldPrint = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is LobbyPage || e.widget is HistorySearchResults) builds++;
    };
    debugOnProfilePaint = (object) {
      if (identical(result, object)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.startsWith('Laying out') &&
          message.contains(result.toStringShort()))
        layouts++;
    };
    try {
      for (final text in [' 用户', '用户 ', '用户']) {
        await tester.enterText(find.byType(EditableText), text);
        await tester.pump(const Duration(milliseconds: 90));
      }
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrintLayouts = oldLayouts;
      debugPrint = oldPrint;
    }
    expect([builds, layouts, paints], [0, 0, 0]);
    expect(tester.renderObject(find.text('DSH的用户原文')), same(result));
    await findMatch('助手', 'DSH的助手正文');
    await findMatch('原文', 'DSH的用户原文');
    expect(chat.reads, 1);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('原列表'), findsOneWidget);
  });
}

class _SearchChat extends ChatState {
  _SearchChat()
    : super(
        const PreviewStore(),
        chats: const [
          Conversation(
            'record',
            '小测',
            [],
            label: '单独的标题',
            dshOrigin: 'host',
            dshSession: 'session',
          ),
        ],
      );

  int reads = 0;

  @override
  Future<Conversation> readHistory(Conversation chat) async {
    reads++;
    return chat.withMessages(const [
      Message('user', 'DSH的用户原文', user: true),
      Message('assistant', 'DSH的助手正文', user: false),
    ]);
  }
}
