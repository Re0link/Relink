import 'dart:io';
import 'package:relink/space_library.dart';
import 'package:relink/spaces.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:relink/chat.dart';
import 'package:relink/chat_history.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/companion_icons.dart';
import 'package:relink/search.dart' show HistorySearchResults;
import 'package:relink/controls.dart'
    show RoundAction, RpIcon, bottomSlideRoute, pageRoute;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:relink/design_widgets.dart' show LobbyHeader, RoleAvatar;
import 'package:relink/main.dart';
import 'package:relink/glass_dock.dart';
import 'package:relink/glass_material.dart';
import 'package:relink/lobby.dart';
import 'package:relink/settings.dart' show SettingsTopBar;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, debugPrint;
import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('keyboard frames skip hidden selection handles', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final chat = ChatState(
      const PreviewStore(),
      chats: const [Conversation('current', '小测', [])],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小测'));
    await tester.pumpAndSettle();
    final editor = find.byType(EditableText);
    await tester.tap(editor);
    await tester.pumpAndSettle();
    final state = tester.state<EditableTextState>(editor);
    await tester.enterText(editor, 'select the word');
    await tester.pumpAndSettle();
    final editable = state.renderEditable;
    final word = editable.getLocalRectForCaret(const TextPosition(offset: 2));
    final controller = state.widget.controller;
    await tester.longPressAt(editable.localToGlobal(word.center));
    await tester.pumpAndSettle();
    final range = controller.selection;
    expect(range.textInside(controller.text), 'select');
    expect(state.selectionOverlay?.handlesAreVisible, isTrue);
    final copy = find.text(
      MaterialLocalizations.of(state.context).copyButtonLabel,
    );
    expect(copy, findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 284);
    await tester.pumpAndSettle();
    expect(controller.selection, range);
    expect(state.selectionOverlay?.handlesAreVisible, isTrue);
    expect(copy, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final caret = controller.selection;
    expect(caret.isCollapsed, isTrue);
    expect(state.selectionOverlay?.handlesAreVisible, isFalse);
    expect(state.selectionOverlay?.toolbarIsVisible, isTrue);
    expect(state.selectionOverlay?.spellCheckToolbarIsVisible, isFalse);
    expect(state.selectionOverlay?.magnifierIsVisible, isFalse);
    expect(copy, findsNothing);

    final original = debugOnRebuildDirtyWidget;
    var handleBuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      original?.call(element, builtOnce);
      if (element.widget.runtimeType.toString() == '_SelectionHandleOverlay') {
        handleBuilds++;
      }
    };
    Future<void> keyboardFrames(List<double> insets) async {
      handleBuilds = 0;
      for (final bottom in insets) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(handleBuilds, 0);
    }

    try {
      await keyboardFrames([72, 150, 284, 150, 72, 0]);
      expect(state.selectionOverlay?.toolbarIsVisible, isTrue);
      state.hideToolbar(false);
      await tester.pumpAndSettle();
      expect(state.selectionOverlay?.toolbarIsVisible, isFalse);
      await keyboardFrames([88, 200, 0]);
    } finally {
      debugOnRebuildDirtyWidget = original;
    }
    expect(tester.state<EditableTextState>(editor), same(state));
    expect(controller.selection, caret);
    Future<void> dragToEnd({required bool multiline}) async {
      Rect caretAt(int offset) =>
          editable.getLocalRectForCaret(TextPosition(offset: offset));
      await tester.longPressAt(editable.localToGlobal(caretAt(2).center));
      await tester.pumpAndSettle();
      expect(controller.selection, range);
      expect(state.selectionOverlay?.handlesAreVisible, isTrue);
      final endpoint = editable.getEndpointsForSelection(range).last.point;
      final all = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
      final end = editable.getEndpointsForSelection(all).last.point;
      expect(end.dy > endpoint.dy, multiline);
      final drag = await tester.startGesture(
        editable.localToGlobal(endpoint + const Offset(1, 1)),
      );
      await drag.moveBy(const Offset(24, 0));
      await tester.pump();
      await drag.moveTo(editable.localToGlobal(end + const Offset(1, 3)));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(controller.selection.textInside(controller.text), controller.text);
    }

    await dragToEnd(multiline: false);
    tester.view.viewInsets = const FakeViewPadding(bottom: 284);
    await tester.pumpAndSettle();
    await tester.enterText(editor, 'select this word and this one');
    await tester.pumpAndSettle();
    await dragToEnd(multiline: true);
  });

  testWidgets(
    'chat history and lobby sidebars retain independent geometry and motion',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.padding = const FakeViewPadding(top: 36, bottom: 24);
      addTearDown(tester.view.reset);
      final chat = ChatState(
        const PreviewStore(),
        saved: const {'theme': 'Light', 'open': 'current'},
        chats: const [
          Conversation('current', '小测', [], label: '当前记录', pinned: true),
          Conversation('other', '小测', [], label: '另一条记录'),
          Conversation('friend', '青禾', [], label: '青禾的记录'),
        ],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final lobby = find.byKey(const ValueKey('lobby-sidebar'));
      final history = find.byType(ChatHistory);
      Finder glyph(String name) => find.byWidgetPredicate(
        (w) =>
            w is SvgPicture &&
            w.bytesLoader is SvgStringLoader &&
            (w.bytesLoader as SvgStringLoader).provideSvg(null) ==
                companionIcons[name],
      );

      Future<void> openHistory() async {
        await tester.tap(find.bySemanticsLabel('聊天记录'));
      }

      double fraction(Finder panel) =>
          tester.getTopLeft(panel).dx / tester.getSize(panel).width;
      Future<List<double>> positions(Finder panel, List<int> frames) async {
        await tester.pump();
        await tester.pump();
        final values = [fraction(panel)];
        for (final frame in frames) {
          await tester.pump(Duration(milliseconds: frame));
          values.add(fraction(panel));
        }
        return values;
      }

      const entering = [35, 55, 75, 95];
      const leaving = [40, 60, 75, 25];
      await tester.tap(find.bySemanticsLabel('侧边栏'));
      final lobbyIn = await positions(find.byType(Lobby), entering);
      await tester.pumpAndSettle();
      expect(tester.getSize(lobby).width, 278);
      await tester.binding.handlePopRoute();
      final lobbyOut = await positions(find.byType(Lobby), leaving);
      await tester.pumpAndSettle();

      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();
      final timeline = find.byType(ChatPage);
      final timelineElement = tester.element(timeline);
      final editor = find.byType(EditableText);
      final editorState = tester.state<EditableTextState>(editor);
      await openHistory();
      final foreground = find
          .descendant(of: timeline, matching: find.byType(ClipRRect))
          .first;
      final chatIn = await positions(foreground, entering);
      await tester.pumpAndSettle();
      expect(lobbyIn.first, 0);
      expect(chatIn.first, 0);
      expect(lobbyIn.last, greaterThan(lobbyIn[1]));
      expect(chatIn.last, greaterThan(chatIn[1]));
      expect(lobbyOut.last, lessThan(lobbyOut[1]));
      expect(tester.getTopLeft(foreground).dx, 288);
      expect(
        tester.widget<ClipRRect>(foreground).borderRadius,
        BorderRadius.circular(46),
      );
      expect(tester.getSize(history).width, 288);
      expect(tester.getTopLeft(history).dx, 0);
      expect(find.text('置顶'), findsOneWidget);
      expect(tester.getSize(glyph('pin')), const Size.square(17));
      expect(find.text('最近'), findsOneWidget);
      final more = find.bySemanticsLabel('更多操作');
      expect(more, findsOneWidget);
      expect(
        tester.getCenter(more).dy,
        closeTo(tester.getCenter(find.text('当前记录')).dy, 1),
      );
      expect(tester.getSize(more), const Size.square(44));
      final background = find
          .descendant(of: history, matching: find.byType(Material))
          .first;
      expect(
        tester.widget<Material>(background).color,
        const Color(0xfffcfcfc),
      );
      final historyElement = tester.element(history);
      final beforeBuild = debugOnRebuildDirtyWidget;
      final beforePaint = debugOnProfilePaint;
      final historyRender = tester.renderObject(history);
      var historyBuilds = 0;
      var historyPaints = 0;
      var historyLayouts = 0;
      final beforeLayouts = debugPrintLayouts;
      final beforePrint = debugPrint;
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(historyRender.toStringShort())) {
          historyLayouts++;
        }
      };
      debugOnRebuildDirtyWidget = (element, _) {
        if (identical(element, historyElement)) historyBuilds++;
      };
      debugOnProfilePaint = (render) {
        if (identical(render, historyRender)) historyPaints++;
      };
      try {
        await tester.tapAt(const Offset(350, 450));
        final exit = await positions(foreground, leaving);
        expect(exit.last, lessThan(exit[1]));
        expect(historyBuilds, 0);
        expect(historyPaints, 0);
        expect(historyLayouts, 0);
      } finally {
        debugPrintLayouts = beforeLayouts;
        debugPrint = beforePrint;
        debugOnRebuildDirtyWidget = beforeBuild;
        debugOnProfilePaint = beforePaint;
      }
      expect(tester.element(history), same(historyElement));
      expect(tester.element(timeline), same(timelineElement));
      await tester.pumpAndSettle();
      expect(history, findsNothing);
      expect(tester.state<EditableTextState>(editor), same(editorState));

      chat.setAppearance(Appearance.dark);
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(25, 420), const Offset(180, 0));
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);
      expect(lobby, findsNothing);
      await tester.longPress(find.text('另一条记录'));
      await tester.pumpAndSettle();
      expect(find.text('重命名'), findsOneWidget);
      expect(glyph('pin'), findsNWidgets(2));
      expect(tester.getSize(glyph('pin').last), const Size.square(18));
      expect(glyph('unpin'), findsNothing);
      expect(chat.openId, 'current');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.longPress(find.text('当前记录'));
      await tester.pumpAndSettle();
      expect(find.text('取消置顶'), findsOneWidget);
      expect(tester.getSize(glyph('unpin')), const Size.square(18));
      await tester.tap(find.text('取消置顶'));
      await tester.pumpAndSettle();
      expect(glyph('pin'), findsNothing);
      await tester.longPress(find.text('当前记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('置顶'));
      await tester.pumpAndSettle();
      expect(tester.getSize(glyph('pin')), const Size.square(17));
      expect(
        tester.widget<Material>(background).color,
        const Color(0xff050505),
      );
      await tester.tap(find.text('聊天记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('青禾'));
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);
      expect(find.text('青禾的记录'), findsOneWidget);
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);
      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();
      expect(find.text('另一条记录'), findsOneWidget);
      await tester.dragFrom(const Offset(220, 450), const Offset(-211, 0));
      await tester.pumpAndSettle();
      expect(history, findsNothing);
      await openHistory();
      await tester.pumpAndSettle();
      await tester.tap(find.text('另一条记录'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(chat.openId, 'current');
      await tester.pumpAndSettle();
      expect(chat.openId, 'other');
      expect(history, findsNothing);
      await openHistory();
      await tester.pumpAndSettle();
      final search = find.descendant(
        of: history,
        matching: find.byType(TextField),
      );
      await tester.enterText(search, '另一条');
      await tester.pumpAndSettle();
      expect(find.text('置顶'), findsNothing);
      expect(more, findsOneWidget);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('重命名'), findsOneWidget);
      expect(chat.openId, 'other');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('清空搜索'));
      await tester.pumpAndSettle();
      expect(more, findsOneWidget);
      expect(
        tester.getCenter(more).dy,
        closeTo(tester.getCenter(find.text('另一条记录')).dy, 1),
      );
      await tester.enterText(search, '不存在的标题');
      await tester.pumpAndSettle();
      expect(find.text('没有找到相关对话'), findsOneWidget);
      expect(more, findsNothing);
      await tester.tap(find.bySemanticsLabel('清空搜索'));
      await tester.pumpAndSettle();
      final magnifier = find.descendant(of: search, matching: glyph('search'));
      await tester.tap(magnifier);
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);
      expect(find.byType(HistorySearchResults), findsNothing);
      final editorInHistory = find.descendant(
        of: search,
        matching: find.byType(EditableText),
      );
      expect(
        tester.widget<EditableText>(editorInHistory).focusNode.hasFocus,
        isTrue,
      );
      tester.testTextInput.enterText('当前');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byType(HistorySearchResults), findsNothing);
      expect(more, findsNothing);
      expect(find.text('另一条记录'), findsNothing);
      await tester.tap(find.text('当前记录'));
      await tester.pumpAndSettle();
      expect(chat.openId, 'current');
      expect(history, findsNothing);
      await openHistory();
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('新建对话'));
      await tester.pumpAndSettle();
      expect(chat.openId, isEmpty);
      expect(history, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('new chat draft survives switching records and backgrounding', (
    tester,
  ) async {
    final store = _DockStore();
    final chat = ChatState(
      store,
      saved: const {'open': 'old'},
      chats: const [Conversation('old', '桃', [], label: '原来的聊天')],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    Future<void> newChat() async {
      await tap(find.bySemanticsLabel('聊天记录'));
      await tap(find.bySemanticsLabel('新建对话'));
    }

    await tap(find.byKey(const ValueKey('桃')));
    final field = find.byType(EditableText);
    final history = chat.conversations;
    await tester.enterText(field, '原对话草稿');
    await newChat();
    expect(find.text('原对话草稿'), findsNothing);
    final writes = store.draftWrites;
    for (var i = 0; i < 100; i++) {
      await tester.enterText(field, '新对话草稿$i');
    }
    expect(store.draftWrites, writes);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(store.draftWrites, writes + 1);
    expect(store.data['composerDrafts'], contains('新对话草稿99'));
    await newChat();
    expect(find.text('新对话草稿99'), findsOneWidget);
    await tap(find.bySemanticsLabel('聊天记录'));
    await tap(find.text('原来的聊天'));
    expect(find.text('原对话草稿'), findsOneWidget);
    await newChat();
    expect(find.text('新对话草稿99'), findsOneWidget);
    expect(store.draftWrites, writes + 1);
    expect(chat.conversations, same(history));
    expect(store.data.containsKey('chats'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chat keyboard frames leave the covered lobby scaffold still', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    final chat = _longChat();
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    final lobby = find.byType(Lobby, skipOffstage: false);
    final scaffold = tester.element(
      find.descendant(
        of: lobby,
        matching: find.byType(Scaffold, skipOffstage: false),
        skipOffstage: false,
      ),
    );
    final scaffoldLayout = tester.renderObject(
      find
          .descendant(
            of: lobby,
            matching: find.byType(CustomMultiChildLayout, skipOffstage: false),
            skipOffstage: false,
          )
          .first,
    );
    await tester.tap(find.text('小测'));
    await tester.pumpAndSettle();
    final editor = find.byWidgetPredicate(
      (widget) => widget is EditableText && !widget.readOnly,
    );
    await tester.showKeyboard(editor);
    await tester.pumpAndSettle();
    final restingBottom = tester.getBottomLeft(editor).dy;
    final previousCallback = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = previousCallback);
    var lobbyBuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previousCallback?.call(element, builtOnce);
      if (identical(element, scaffold)) lobbyBuilds++;
    };

    Future<void> keyboardFrame(double height) async {
      tester.view.padding = FakeViewPadding(bottom: height == 0 ? 24 : 0);
      tester.view.viewInsets = FakeViewPadding(bottom: height);
      await tester.pump(const Duration(milliseconds: 11));
    }

    var lobbyLayouts = 0;
    var lobbyPaints = 0;
    final layoutName = '${scaffoldLayout.toStringShort()} ';
    final previousPrint = debugPrint;
    final previousPrintLayouts = debugPrintLayouts;
    final previousPaint = debugOnProfilePaint;
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('Laying out (') ?? false) {
        if (message!.contains(layoutName)) lobbyLayouts++;
        return;
      }
      previousPrint(message, wrapWidth: wrapWidth);
    };
    debugOnProfilePaint = (object) {
      previousPaint?.call(object);
      if (identical(object, scaffoldLayout)) lobbyPaints++;
    };
    try {
      for (final height in [40.0, 120.0, 220.0]) {
        await keyboardFrame(height);
      }
      expect(tester.getBottomLeft(editor).dy, lessThan(restingBottom - 100));
      for (final height in [120.0, 40.0, 0.0]) {
        await keyboardFrame(height);
      }
      await tester.pumpAndSettle();
    } finally {
      debugPrintLayouts = previousPrintLayouts;
      debugPrint = previousPrint;
      debugOnProfilePaint = previousPaint;
    }
    expect(tester.getBottomLeft(editor).dy, closeTo(restingBottom, 1));
    expect((lobbyBuilds, lobbyLayouts, lobbyPaints), (0, 0, 0));

    tester.view.viewPadding = const FakeViewPadding(bottom: 32);
    tester.view.padding = const FakeViewPadding(bottom: 32);
    await tester.pump();
    expect(MediaQuery.paddingOf(scaffold).bottom, 32);
    expect(lobbyBuilds, greaterThan(0));

    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(LobbyTab.characters)));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '新建'));
    await tester.pumpAndSettle();
    final lobbyEditor = tester.element(editor);
    final page = find.byType(LobbyHeader);
    final column = find.ancestor(of: page, matching: find.byType(Column)).first;
    final height = tester.getSize(column).height;
    await keyboardFrame(220);
    expect(tester.element(editor), same(lobbyEditor));
    expect(MediaQuery.viewInsetsOf(scaffold).bottom, 0);
    expect(tester.getSize(column).height, height - 220);
    await keyboardFrame(0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('library search keyboard keeps dock still across frames', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    final chat = _longChat();
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(LobbyTab.library)));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('搜索资源'));
    await tester.pumpAndSettle();
    final dock = find.byType(GlassDock);
    final box = tester.getRect(dock);
    final render = tester.renderObject(dock);
    final editor = tester.element(find.byType(EditableText));
    final results = find.byType(RefreshIndicator);
    final before = tester.getRect(results);
    final oldBuild = debugOnRebuildDirtyWidget;
    final oldPaint = debugOnProfilePaint;
    final oldPrint = debugPrint;
    final oldLayouts = debugPrintLayouts;
    var builds = 0, paints = 0, layouts = 0;
    final layoutName = '${render.toStringShort()} ';
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is GlassDock || e.widget is Scaffold) builds++;
    };
    debugOnProfilePaint = (r) {
      if (identical(r, render)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null &&
          msg.startsWith('Laying out') &&
          msg.contains(layoutName))
        layouts++;
    };
    try {
      for (final h in [40.0, 120.0, 270.0, 120.0, 40.0, 0.0]) {
        tester.view.padding = FakeViewPadding(bottom: h == 0 ? 24 : 0);
        tester.view.viewInsets = FakeViewPadding(bottom: h);
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getRect(dock), box);
        expect(tester.getRect(results).bottom, before.bottom - h);
        expect(tester.element(find.byType(EditableText)), same(editor));
      }
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrint = oldPrint;
      debugPrintLayouts = oldLayouts;
    }
    expect((builds, layouts, paints), (0, 0, 0));
  });

  testWidgets('reopening from messages starts on the message list', (
    tester,
  ) async {
    const saved = {'open': 'previous'};
    final history = decodeConversations(
      encodeConversations(const [
        Conversation(
          'previous',
          '小测',
          [
            Message(
              'reply',
              '',
              user: false,
              companionGroup: 'group',
              companionBubble: (step: 'step', index: 0),
            ),
          ],
          dshOrigin: 'fixture',
          dshSession: 'saved-session',
          inboxPreview: (messageId: 'reply', text: '之前的回复'),
        ),
      ]),
    );
    Future<void> launch() async {
      final chat = ChatState(
        const PreviewStore(),
        saved: saved,
        chats: history,
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      expect(find.byType(ChatPage, skipOffstage: false), findsNothing);
      expect(find.byType(Lobby), findsOneWidget);
      expect(chat.dshConnection, isNull);
      expect(find.text('之前的回复'), findsNothing);
      expect(
        tester.widget<GlassDock>(find.byType(GlassDock)).selected,
        LobbyTab.messages,
      );
      expect(chat.openId, 'previous');
    }

    await launch();
    await tester.tap(find.text('小测'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatPage), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(Lobby), findsOneWidget);
    expect(find.text('之前的回复'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await launch();
  });

  testWidgets(
    'an existing inbox row resolves its preview once and opens intact',
    (tester) async {
      final now = DateTime.now();
      final record = Conversation(
        'existing',
        '小测',
        const [
          Message(
            'reply',
            '',
            user: false,
            companionGroup: 'group',
            companionBubble: (step: 'existing-step', index: 0),
          ),
        ],
        dshOrigin: 'relink:dsh-local',
        dshSession: 'existing-session',
        updatedAt: DateTime(now.year, now.month, now.day - 1),
      );
      final store = _InboxPreviewStore();
      final chat = _InboxPreviewFixture(store, record);
      addTearDown(chat.dispose);
      final app = RelinkApp(chat: chat, version: 'test');
      final row = find.byKey(const ValueKey('小测'));
      final name = find.text('小测');
      final time = find.text('昨天');
      await tester.pumpWidget(app);
      final before = tester.getRect(row);
      final namePosition = tester.getTopLeft(name);
      expect(time, findsOneWidget);
      expect(chat.reads, 0);

      chat.host.value = DshHostStatus.connected;
      await tester.pump();
      expect(name, findsOneWidget);
      expect(time, findsOneWidget);
      expect(chat.reads, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app);
      expect(name, findsOneWidget);
      expect(time, findsOneWidget);
      expect(chat.reads, 1);

      chat.response.complete('原来的聊天摘要');
      await tester.pumpAndSettle();
      expect(find.text('小测'), findsOneWidget);
      expect(find.text('原来的聊天摘要'), findsOneWidget);
      expect(tester.getRect(row), before);
      expect(tester.getTopLeft(name), namePosition);
      expect(store.saved.isCompleted, isFalse);
      final restored = decodeConversations(
        encodeConversations(chat.conversations),
      );
      expect(restored.single.messages.single.text, isEmpty);
      expect(restored.single.inboxPreview, isNull);
      final cold = ChatState(store, chats: restored);
      addTearDown(cold.dispose);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(RelinkApp(chat: cold, version: 'test'));
      expect(cold.dshConnection, isNull);
      expect(name, findsOneWidget);
      expect(time, findsOneWidget);
      expect(find.text('原来的聊天摘要'), findsNothing);
    },
  );

  for (final mode in ReplyMode.values) {
    testWidgets(
      'local inbox and first chat frame share one DSH disk read (${mode.name})',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final companion = mode == ReplyMode.companion;
        final store = _InboxPreviewStore();
        final chat = ChatState(
          store,
          localDshEnabled: true,
          saved: const {'open': 'record'},
          chats: [
            Conversation(
              'record',
              '小测',
              [
                if (companion)
                  const Message(
                    'process',
                    '',
                    user: false,
                    companionGroup: 'group',
                    processTurn: 1,
                  ),
                if (companion)
                  const Message(
                    'prompt',
                    '',
                    user: true,
                    companionGroup: 'group',
                    inputPart: 0,
                  ),
                companion
                    ? const Message(
                        'first',
                        '',
                        user: false,
                        companionGroup: 'group',
                        companionBubble: (step: 'step', index: 0),
                      )
                    : const Message(
                        'answer',
                        '',
                        user: false,
                        dshReply: 'step',
                      ),
                if (companion)
                  const Message(
                    'second',
                    '',
                    user: false,
                    companionGroup: 'group',
                    companionBubble: (step: 'step', index: 1),
                  ),
              ],
              dshOrigin: 'relink:dsh-local',
              dshSession: 'cold',
            ),
          ],
        );
        addTearDown(chat.dispose);
        const platform = MethodChannel('app.rp.preview/platform');
        final messenger = tester.binding.defaultBinaryMessenger;
        final response = Completer<String>();
        final reads = <Object?>[];
        messenger.setMockMethodCallHandler(platform, (call) async {
          if (call.method != 'readLocalDshHistory') return null;
          reads.add(call.arguments);
          return response.future;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
        final initialInbox = chat.prepareInbox(1);
        expect(initialInbox, isNotNull);
        await tester.pumpWidget(
          RelinkApp(chat: chat, version: 'test', initialInbox: initialInbox),
        );
        await tester.pump();
        expect(reads, [
          ['cold'],
        ]);
        expect(find.text('小测'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.byType(ChatPage, skipOffstage: false), findsNothing);

        Map<String, Object?> row(
          String key,
          String kind,
          Map<String, Object?> data,
        ) => {
          'node': {
            'key': key,
            'kind': kind,
            'visibility': 'visible',
            'data': data,
          },
        };
        const answer = '\n\nDSH 第一段\n\nDSH 第二段';
        response.complete(
          jsonEncode([
            {
              'cursor': {'epoch': 'disk', 'version': 1},
              'snapshot': {
                'order': ['input', 'step'],
                'nodes': [
                  row('input', 'user', {
                    'source': {'rpcId': 'prompt'},
                    'content': [
                      {'type': 'text', 'text': 'DSH 用户正文'},
                    ],
                  }),
                  row('step', 'assistant-step', {
                    'turn': 1,
                    'status': 'settled',
                    'blocks': [
                      {'kind': 'text', 'text': answer},
                    ],
                  }),
                ],
                'facts': {'openState': 'open'},
              },
            },
          ]),
        );
        for (var i = 0; i < 50 && find.text('小测').evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(find.text('小测'), findsOneWidget);
        final preview = companion ? 'DSH 第二段' : 'DSH 第一段 DSH 第二段';
        expect(find.text(preview), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await tester.tap(find.text('小测'));
        await tester.pumpAndSettle();
        expect(find.byType(ChatPage), findsOneWidget);
        expect(find.text('DSH 用户正文'), findsOneWidget);
        expect(
          find.textContaining('DSH 第一段', findRichText: true),
          findsOneWidget,
        );
        if (companion) expect(find.text('DSH 第二段'), findsOneWidget);
        expect(chat.dshConnection, isNull);
        expect(chat.coldHistory('cold')?.cursor, isNull);
        final record = chat.conversations.single;
        expect(
          chat.cachedInboxPreview(record, record.assistantPreview!),
          preview,
        );
        expect(store.saved.isCompleted, isFalse);
        expect(reads, [
          ['cold'],
        ]);
        expect(
          encodeConversations(chat.conversations),
          isNot(contains('DSH 第二段')),
        );
      },
    );
  }

  testWidgets('return from chat keeps every visible inbox row painted', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final avatar = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(8, 8);
      try {
        return base64Encode(
          (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!.buffer.asUint8List(),
        );
      } finally {
        image.dispose();
        picture.dispose();
      }
    }))!;
    final chat = ChatState(
      _InboxPreviewStore(),
      saved: {
        'rolePhotos': jsonEncode({for (var i = 0; i < 12; i++) '伙伴$i': avatar}),
      },
      chats: [
        for (var i = 0; i < 12; i++)
          Conversation('chat-$i', '伙伴$i', [
            Message('m$i', '最后一条摘要$i', user: false),
          ]),
      ],
    );
    addTearDown(chat.dispose);
    const channel = MethodChannel('app.rp.preview/keyboard');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const key = ValueKey('return-surface');
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: RelinkApp(chat: chat, version: 'test'),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Lobby));
    await tester.runAsync(() async {
      await Future.wait([
        for (final entry in chat.roleEntries)
          precacheImage(chat.rolePhoto(entry.role).value!.image!, context),
      ]);
    });
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    final rows = [
      for (var i = 0; i < 9; i++)
        find.byKey(ValueKey('伙伴$i'), skipOffstage: false),
    ];
    final rects = [for (final row in rows) tester.getRect(row)];
    Future<List<int>> pixels() async => (await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int ink(Rect area) {
          var count = 0;
          for (int y = area.top.ceil(); y < area.bottom.floor(); y++) {
            for (int x = area.left.ceil(); x < area.right.floor(); x++) {
              if (bytes.getUint8((y * image.width + x) * 4) < 180) count++;
            }
          }
          return count;
        }

        return [
          for (final rect in rects) ...[
            ink(Rect.fromLTWH(13, rect.top + 10, 50, 50)),
            ink(Rect.fromLTWH(74, rect.top + 10, 105, 50)),
          ],
        ];
      } finally {
        image.dispose();
      }
    }))!;
    final base = await pixels();
    final inbox = find.byKey(
      const PageStorageKey('lobby-messages'),
      skipOffstage: false,
    );
    final initialHeight = tester.getSize(inbox).height;
    expect(base, everyElement(greaterThan(0)));
    for (final (index, height, evict) in [
      (3, 0.0, false),
      (3, 290.0, false),
      (0, 0.0, true),
      (1, 340.0, true),
    ]) {
      await tester.tap(rows[index]);
      await tester.pumpAndSettle();
      if (height > 0) {
        await tester.showKeyboard(find.byType(EditableText));
        tester.view.viewInsets = FakeViewPadding(bottom: height);
        await tester.pumpAndSettle();
      }
      if (evict) PaintingBinding.instance.imageCache.clear();
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pump();
      final listElement = tester.element(inbox);
      final previous = debugOnRebuildDirtyWidget;
      var listBuilds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        previous?.call(element, builtOnce);
        if (identical(element, listElement)) listBuilds++;
      };
      try {
        for (var frame = 1; frame <= 18; frame++) {
          if (height > 0 && frame >= 2 && frame <= 7) {
            tester.view.viewInsets = FakeViewPadding(
              bottom: height * (7 - frame) / 6,
            );
          }
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getSize(inbox).height, initialHeight);
          if (frame >= 6 && frame % 3 == 0) {
            final actual = await pixels();
            expect(
              actual,
              base,
              reason: 'row $index, inset $height, exit frame $frame',
            );
          }
        }
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }
      expect(listBuilds, 0);
      await tester.pumpAndSettle();
      expect(await pixels(), base);
    }
  });

  testWidgets('chat slides off as an opaque page over a stationary lobby', (
    tester,
  ) async {
    final chat = _longChat();
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    final lobby = find.byType(Lobby);
    final width = tester.getSize(lobby).width;
    final stationary = tester
        .widget<SnapshotWidget>(
          find.ancestor(of: lobby, matching: find.byType(SnapshotWidget)).first,
        )
        .controller;
    expect(stationary.allowSnapshotting, isFalse);
    await tester.tap(find.text('小测'));
    await tester.pump();
    await tester.pump();
    final conversation = find.byType(ChatPage, skipOffstage: false);
    final routeOpacity = find
        .ancestor(of: conversation, matching: find.byType(Opacity))
        .first;
    expect(stationary.allowSnapshotting, isTrue);
    expect(tester.getTopLeft(conversation).dx, width);
    expect(tester.widget<Opacity>(routeOpacity).opacity, closeTo(.4, .001));
    expect(tester.getTopLeft(lobby).dx, 0);
    // A slow first layout must not skip the first third of the animation.
    await tester.pump(const Duration(milliseconds: 110));
    expect(tester.getTopLeft(conversation).dx, greaterThan(width * .9));
    final hz = tester.view.display.refreshRate;
    final step = Duration(microseconds: (1000000 / (hz > 0 ? hz : 60)).round());
    await tester.pump(const Duration(milliseconds: 70) - step);
    expect(
      tester.getTopLeft(conversation).dx,
      closeTo(width * (1 - const Cubic(.2, 0, 0, 1).transform(.25)), 1),
    );
    expect(tester.getTopLeft(lobby).dx, 0);
    expect(tester.widget<Opacity>(routeOpacity).opacity, lessThan(1));
    await tester.pumpAndSettle();
    expect(stationary.allowSnapshotting, isFalse);
    final restingPosition = tester.getTopLeft(conversation);
    expect(restingPosition.dx, 0);

    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pump();
    expect(stationary.allowSnapshotting, isTrue);
    expect(tester.getTopLeft(conversation), restingPosition);
    expect(tester.widget<Opacity>(routeOpacity).opacity, 1);
    final departingPage = tester.element(conversation);
    var pageRebuilds = 0;
    final previousCallback = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = previousCallback);
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previousCallback?.call(element, builtOnce);
      if (identical(element, departingPage)) pageRebuilds++;
    };
    await tester.pump(const Duration(milliseconds: 70));
    expect(
      tester.getTopLeft(conversation),
      Offset(
        width * const Cubic(.2, 0, 0, 1).transform(.25),
        restingPosition.dy,
      ),
    );
    expect(tester.getTopLeft(lobby).dx, 0);
    expect(tester.widget<Opacity>(routeOpacity).opacity, 1);
    await tester.pump(const Duration(milliseconds: 130));
    expect(tester.widget<Opacity>(routeOpacity).opacity, 1);
    expect(tester.getTopLeft(conversation).dx, lessThan(width));
    expect(pageRebuilds, 0);
    await tester.pumpAndSettle();
    expect(conversation, findsNothing);
    expect(stationary.allowSnapshotting, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('short dark sidebar scrolls gameplay without moving the footer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.view.reset);
    final chat = ChatState(const PreviewStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
    await tester.pumpAndSettle();
    final footer = find.byKey(const ValueKey('lobby-sidebar-footer'));
    final before = tester.getRect(footer);
    final row = find.byKey(const ValueKey(('sidebar-tab', LobbyTab.models)));
    await tester.drag(row, const Offset(0, -235));
    await tester.pumpAndSettle();
    expect(tester.getRect(footer), before);
    expect(find.text('互动卡片').hitTestable(), findsOneWidget);
    expect(chat.dockOrder.value, LobbyTab.values);
  });

  testWidgets(
    'sidebar create space prefills the latest chat role once without sending',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 920);
      addTearDown(tester.view.reset);
      final chat = ChatState(
        _DockStore(),
        saved: const {'open': 'old'},
        chats: [
          Conversation(
            'old',
            '小测',
            const [Message('old-message', '你好', user: true)],
            pinned: true,
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
          Conversation(
            'work',
            '小测',
            const [Message('work-message', '工作', user: true)],
            workId: 'project',
            updatedAt: DateTime.utc(2026, 1, 3),
          ),
          Conversation(
            'latest',
            '青禾',
            const [],
            dshSession: 'unloaded',
            updatedAt: DateTime.utc(2026, 1, 2),
          ),
        ],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      var changes = 0;
      chat.conversationChanges.addListener(() => changes++);
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建空间'));
      await tester.pumpAndSettle();
      expect(find.text('空间名称'), findsNothing);
      expect(find.text('开始创作'), findsNothing);
      expect(chat.activeRole, '青禾');
      expect(chat.current!.workId, chat.defaultFolderFor('青禾').id);
      expect(chat.workFolders.value, isEmpty);
      expect(chat.current!.title, '搭建交互空间');
      final input = find.byType(EditableText);
      final editor = tester.widget<EditableText>(input);
      expect(editor.focusNode.hasFocus, isTrue);
      final prompt = editor.controller.text;
      expect(prompt, contains('互动空间'));
      expect(prompt, endsWith('我想要'));
      expect(
        editor.controller.selection,
        TextSelection.collapsed(offset: prompt.length),
      );
      for (final suffix in ['一个', '一个下雨的', '一个下雨的海边小屋']) {
        await tester.enterText(input, '$prompt$suffix');
        await tester.pump();
        expect(editor.controller.text, '$prompt$suffix');
      }
      expect(
        tester.widget<EditableText>(input).controller,
        same(editor.controller),
      );
      expect(changes, 0);
      expect(chat.current!.messages, isEmpty);
      final draftId = chat.openId;
      expect(chat.conversations.any((item) => item.id == draftId), isFalse);
      await tester.tap(find.bySemanticsLabel('聊天记录'));
      await tester.pumpAndSettle();
      expect(find.text('搭建交互空间'), findsNothing);
      expect(find.text('新建创造'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建空间'));
      await tester.pumpAndSettle();
      expect(chat.openId, draftId);
      expect(editor.controller.text, '${prompt}一个下雨的海边小屋');
      expect(changes, 0);
      expect(chat.reply, isNull);
      expect(chat.dockOrder.value, LobbyTab.values);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('create space without chat history uses the current role', () {
    final chat = ChatState(_DockStore(), saved: const {'draftRole': '青禾'});
    addTearDown(chat.dispose);
    chat.open(chat.startSpaceWork('搭建交互空间'));
    expect(chat.activeRole, '青禾');
    expect(chat.current!.workId, chat.defaultFolderFor('青禾').id);
    expect(chat.workFolders.value, isEmpty);
  });

  testWidgets('sidebar create space keeps the chat draft when switching back', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 920);
    addTearDown(tester.view.reset);
    final chat = ChatState(
      _DockStore(),
      saved: const {'open': 'one'},
      chats: const [
        Conversation('one', '小测', [Message('m', '你好', user: true)]),
      ],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小测'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '还没发的消息');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建空间'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('聊天记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('聊天'));
    await tester.pumpAndSettle();
    expect(chat.openId, 'one');
    expect(find.text('还没发的消息'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'sidebar promotes a space and connector into five live dock slots',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 920);
      addTearDown(tester.view.reset);
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('dock-space-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final spaces = SpaceLibrary(root: () async => root);
      final id = await tester.runAsync(() async {
        final id = await spaces.install('我们的家', '<html></html>');
        await spaces.setSidebar(id, true);
        return id;
      });
      final store = _DockStore();
      final chat = ChatState(store, spaces: spaces);
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      int changes = 0;
      chat.dockOrder.addListener(() => changes++);
      final space = chat.sidebarOrder.value.last;
      expect(space.spaceId, id);
      expect(find.text('小手机'), findsNothing);
      expect(find.text('更多'), findsOneWidget);
      Finder row(LobbyTab tab) => find.byKey(ValueKey(('sidebar-tab', tab)));
      final menu = find.text('移出侧边栏');
      final manage = find.byKey(ValueKey(('sidebar-space-menu', id)));
      expect(manage, findsNothing);
      final origin = tester.getCenter(row(space));
      final early = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 600));
      await early.up();
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      final cancelled = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 550));
      await cancelled.cancel();
      await tester.pump(const Duration(milliseconds: 400));
      expect(menu, findsNothing);
      final drift = await tester.startGesture(origin);
      await drift.moveBy(const Offset(0, 12));
      await tester.pump(const Duration(milliseconds: 550));
      await drift.moveTo(origin - const Offset(0, 12));
      await tester.pump(const Duration(milliseconds: 400));
      expect(menu, findsNothing);
      await drift.up();
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      for (final shift in [const Offset(30, 0), const Offset(0, -64)]) {
        final drag = await tester.startGesture(origin);
        await tester.pump(const Duration(milliseconds: 550));
        await drag.moveBy(shift);
        await tester.pump(const Duration(milliseconds: 80));
        await drag.moveTo(origin);
        await tester.pump(const Duration(milliseconds: 500));
        expect(menu, findsNothing);
        await drag.up();
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(store.writes, 0);
      }
      final held = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 500));
      await held.moveBy(const Offset(2, 3));
      await tester.pump(const Duration(milliseconds: 299));
      expect(menu, findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      await held.moveBy(const Offset(0, -70));
      await held.up();
      await tester.pumpAndSettle();
      expect(find.text('移出侧边栏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(changes, 0);
      await tester.tapAt(const Offset(370, 50));
      await tester.pumpAndSettle();
      for (final tab in [space, LobbyTab.connectors]) {
        final start = tester.getCenter(row(tab));
        final end = tester.getCenter(row(LobbyTab.characters));
        final gesture = await tester.startGesture(start);
        await tester.pump(const Duration(milliseconds: 600));
        final before = changes;
        for (var i = 1; i <= 12; i++) {
          await gesture.moveTo(Offset.lerp(start, end, i / 12)!);
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(changes, before);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(changes, before + 1);
        expect(find.text('移出侧边栏'), findsNothing);
        expect(chat.dockOrder.value, hasLength(5));
        expect(chat.dockOrder.value, contains(tab));
        expect(find.byKey(ValueKey(('dock-icon-frame', tab))), findsOneWidget);
      }
      expect(store.writes, 2);
      final reopened = SpaceLibrary(root: () async => root);
      await tester.runAsync(() => reopened.ready);
      final restored = await ChatState.restore(
        store,
        store.data,
        spaces: reopened,
      );
      addTearDown(restored.dispose);
      expect(
        restored.dockOrder.value.map((e) => e.name),
        chat.dockOrder.value.map((e) => e.name),
      );
      await tester.tap(row(space));
      await tester.pumpAndSettle();
      expect(find.byType(GlassDock), findsNothing);
      expect(find.byType(LobbyHeader), findsNothing);
      expect(find.text('我们的家'), findsNothing);
      final page = find.byType(SpacePage);
      expect(
        tester.getRect(find.byType(SpaceScreen)),
        const Rect.fromLTWH(0, 0, 390, 920),
      );
      expect(tester.getRect(page), const Rect.fromLTWH(0, 0, 390, 920));
      final surface = tester.state(page);
      expect(
        find.descendant(of: page, matching: find.byType(RoleAvatar)),
        findsNothing,
      );
      expect(find.bySemanticsLabel('空间菜单'), findsNothing);
      final drawer = find.bySemanticsLabel('侧边栏').hitTestable();
      expect(tester.getRect(drawer), const Rect.fromLTWH(16, 14, 48, 48));
      await tester.tap(drawer);
      await tester.pumpAndSettle();
      expect(manage, findsOneWidget);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
      await tester.tapAt(const Offset(370, 50));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(manage, findsNothing);
      expect(tester.state(page), same(surface));
      await tester.runAsync(() => spaces.rename(id!, '改名后'));
      await tester.pumpAndSettle();
      expect(tester.state(page), same(surface));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(GlassDock), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      expect(manage, findsNothing);
      await tester.tap(find.text('改名后').first);
      await tester.pumpAndSettle();
      expect(find.byType(GlassDock), findsNothing);
      await tester.runAsync(() => spaces.remove(id!));
      await tester.pumpAndSettle();
      expect(chat.dockOrder.value, hasLength(5));
      expect(
        tester.widget<GlassDock>(find.byType(GlassDock)).selected,
        LobbyTab.messages,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('sidebar reorder moves the real dock once and survives restart', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final store = _DockStore();
    final chat = ChatState(store);
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final dock = find.byType(GlassDock);
    final lobby = tester.element(find.byType(Lobby));
    Finder icon(LobbyTab tab) => find.byKey(ValueKey(('dock-icon-frame', tab)));
    Finder row(LobbyTab tab) => find.byKey(ValueKey(('sidebar-tab', tab)));
    final moving = LobbyTab.messages;
    final iconElement = tester.element(icon(moving));
    final initial = tester.getCenter(icon(moving));
    await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
    await tester.pumpAndSettle();
    final dockElement = tester.element(dock);
    final render = tester.renderObject(dock);
    final layoutName = '${render.toStringShort()} ';
    var builds = 0, layouts = 0, paints = 0;
    var changes = 0;
    chat.dockOrder.addListener(() => changes++);
    final original = debugOnRebuildDirtyWidget;
    final originalPrint = debugPrint;
    final originalLayout = debugPrintLayouts;
    final originalPaint = debugOnProfilePaint;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element == lobby || element == dockElement) builds++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('Laying out (') ?? false) {
        if (message!.contains(layoutName)) layouts++;
        return;
      }
      originalPrint(message, wrapWidth: wrapWidth);
    };
    debugOnProfilePaint = (object) {
      if (identical(object, render)) paints++;
    };
    final gesture = await tester.startGesture(tester.getCenter(row(moving)));
    try {
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 15));
        await tester.pump(const Duration(milliseconds: 65));
      }
      expect((changes, store.writes, builds, layouts, paints), (0, 0, 0, 0, 0));
    } finally {
      debugOnRebuildDirtyWidget = original;
      debugPrintLayouts = originalLayout;
      debugPrint = originalPrint;
      debugOnProfilePaint = originalPaint;
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect((changes, store.writes), (1, 1));
    expect(chat.dockOrder.value[2], moving);
    expect(
      tester.getCenter(row(moving)).dy,
      greaterThan(tester.getCenter(row(LobbyTab.community)).dy),
    );
    expect(tester.element(icon(moving)), same(iconElement));
    expect(tester.widget<GlassDock>(dock).selected, moving);
    expect(
      tester.getCenter(icon(moving)).dx,
      greaterThan(tester.getCenter(icon(LobbyTab.community)).dx),
    );
    await tester.tap(row(LobbyTab.characters));
    await tester.pumpAndSettle();
    expect(tester.widget<GlassDock>(dock).selected, LobbyTab.characters);
    expect(tester.getCenter(icon(LobbyTab.characters)), initial);
    await tester.pumpWidget(const SizedBox());
    final restored = await ChatState.load(store);
    addTearDown(restored.dispose);
    // The restored assistant portrait animates continuously. Wait only
    // for the dock transition instead of waiting for every ticker to stop.
    Future<void> settleDock() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
    }
    await tester.pumpWidget(RelinkApp(chat: restored, version: 'test'));
    await settleDock();
    expect(restored.dockOrder.value, chat.dockOrder.value);
    expect(tester.getCenter(icon(LobbyTab.characters)), initial);
    await tester.tapAt(initial);
    await settleDock();
    expect(tester.widget<GlassDock>(dock).selected, LobbyTab.characters);
    await tester.dragFrom(initial, tester.getCenter(icon(moving)) - initial);
    await settleDock();
    expect(tester.widget<GlassDock>(dock).selected, moving);
    expect(store.writes, 1);
  });

  for (final origin in ['menu', 'space', 'scrim']) {
    testWidgets('lobby sidebar closes by distance or flick from $origin', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final chat = ChatState(const PreviewStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      final lobby = find.byType(Lobby);
      final panel = find.byKey(const ValueKey('lobby-sidebar'));
      final original = tester.element(lobby);
      await tester.tap(find.bySemanticsLabel('侧边栏').hitTestable());
      await tester.pumpAndSettle();
      final start = switch (origin) {
        'menu' => tester.getCenter(
          find.descendant(of: panel, matching: find.text('社区')),
        ),
        'space' => const Offset(202, 566),
        _ => const Offset(348, 335),
      };
      if (origin == 'menu') {
        await tester.flingFrom(start, const Offset(-42, 1), 710);
      } else {
        final panelElement = tester.element(panel);
        final oldBuild = debugOnRebuildDirtyWidget;
        var builds = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (element == original || element == panelElement) builds++;
        };
        try {
          final gesture = await tester.startGesture(start);
          for (var i = 1; i <= 6; i++) {
            await gesture.moveBy(
              const Offset(-10, 0),
              timeStamp: Duration(milliseconds: 100 * i),
            );
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.pump(const Duration(milliseconds: 250));
          expect(tester.getTopLeft(lobby).dx, closeTo(216, .5));
          await gesture.up(timeStamp: const Duration(milliseconds: 850));
          expect(builds, 0);
        } finally {
          debugOnRebuildDirtyWidget = oldBuild;
        }
      }
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(tester.element(lobby), same(original));
      expect(tester.getTopLeft(lobby).dx, 0);
    });
  }

  testWidgets('lobby sidebar ignores small drags and accepts a final flick', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final chat = ChatState(const PreviewStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('lobby-sidebar'));
    await tester.timedDragFrom(
      const Offset(12, 550),
      const Offset(108, 0),
      const Duration(milliseconds: 1000),
    );
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    await tester.flingFrom(const Offset(12, 550), const Offset(64, 0), 800);
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    const start = Offset(180, 540);
    await tester.timedDragFrom(
      start,
      const Offset(-40, 0),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(Lobby)).dx, 276);
    await tester.dragFrom(start, const Offset(-5, -130));
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(
      const Offset(-25, 0),
      timeStamp: const Duration(milliseconds: 300),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.moveBy(
      const Offset(-9, 0),
      timeStamp: const Duration(milliseconds: 315),
    );
    await gesture.up(timeStamp: const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
  });

  testWidgets('the sidebar moves the cached lobby and closes from outside', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 36, bottom: 24);
    addTearDown(tester.view.reset);
    final chat = ChatState(
      const PreviewStore(),
      saved: const {
        'open': 'original',
        'userProfile': '{"fullName":"林屿"}',
      },
      chats: const [
        Conversation('original', '小测', [], label: '第一段对话'),
        Conversation('history', '小测', [
          Message('history-message', '会话里的正文', user: true),
        ], label: '翻开的旧对话'),
      ],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final lobby = find.byType(Lobby);
    final lobbyElement = tester.element(lobby);
    final lobbyPosition = tester.getTopLeft(lobby);
    final sidebar = find.byKey(const ValueKey('lobby-sidebar'));
    final profile = find.byKey(const ValueKey('lobby-sidebar-profile'));
    final footer = find.byKey(const ValueKey('lobby-sidebar-footer'));
    final open = find.bySemanticsLabel('侧边栏').hitTestable();
    Future<void> openSidebar() async {
      await tester.tap(open);
      await tester.pump();
      await tester.pump();
    }

    await openSidebar();
    expect(tester.getTopLeft(sidebar).dx, 0);
    final element = tester.element(sidebar);
    final footerRender = tester.renderObject(footer);
    final previousPaint = debugOnProfilePaint;
    final previousBuild = debugOnRebuildDirtyWidget;
    var builds = 0;
    var footerPaints = 0;
    debugOnRebuildDirtyWidget = (candidate, builtOnce) {
      if (identical(candidate, lobbyElement) || identical(candidate, element))
        builds++;
    };
    debugOnProfilePaint = (render) {
      if (identical(render, footerRender)) footerPaints++;
    };
    try {
      await tester.pump(const Duration(milliseconds: 100));
      final entrance = tester.getTopLeft(lobby).dx;
      expect(entrance, inExclusiveRange(0, 276));
      final paintsAtEntrance = footerPaints;
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(footerPaints, paintsAtEntrance);
      await tester.pumpAndSettle();
      expect(tester.getRect(sidebar), const Rect.fromLTWH(0, 0, 278, 844));
      expect(tester.getTopLeft(lobby).dx, 276);
      final front = find.byKey(const ValueKey('sidebar-foreground'));
      final clip = find
          .descendant(of: front, matching: find.byType(ClipRRect))
          .first;
      expect(
        tester.widget<ClipRRect>(clip).borderRadius,
        BorderRadius.circular(44),
      );
      Finder inSidebar(String label) =>
          find.descendant(of: sidebar, matching: find.text(label));
      final title = inSidebar('Relink');
      expect(tester.getTopLeft(title).dx, 18);
      expect(tester.getCenter(title).dy, closeTo(74.5, 1));
      expect(tester.widget<Text>(title).style!.fontWeight, FontWeight.w600);
      expect(inSidebar('家'), findsNothing);
      expect(inSidebar('聊天'), findsNothing);
      expect(inSidebar('翻开的旧对话'), findsNothing);
      expect(inSidebar('社区'), findsOneWidget);
      expect(inSidebar('插件'), findsOneWidget);
      final avatar = find.descendant(
        of: profile,
        matching: find.byType(RoleAvatar),
      );
      expect(tester.getSize(avatar), const Size.square(42));
      expect(tester.getSize(profile), const Size.square(44));
      expect(tester.getTopLeft(profile).dx, 24);
      expect(tester.widget<RoleAvatar>(avatar).showBorder, isFalse);
      expect(inSidebar('林屿'), findsNothing);
      expect(inSidebar('表情包'), findsNothing);
      final icons = find.descendant(
        of: sidebar,
        matching: find.byType(SvgPicture),
      );
      const labels = [
        '消息',
        '联系人',
        '社区',
        '资源库',
        '模型',
        '插件',
        '连接器',
        '创建空间',
        '互动卡片',
      ];
      for (final (i, label) in labels.indexed) {
        final labelFinder = inSidebar(label);
        final style = tester.widget<Text>(labelFinder).style!;
        expect(style.fontSize, 16);
        expect(style.fontWeight, FontWeight.w500);
        expect(tester.getSize(icons.at(i)), Size.square(i < 8 ? 27 : 23));
        expect(tester.getTopLeft(labelFinder).dx, 66);
        if (i > 0) {
          final gap =
              tester.getCenter(labelFinder).dy -
              tester.getCenter(inSidebar(labels[i - 1])).dy;
          expect(gap, i == 5 || i == 8 ? greaterThan(70) : closeTo(44, .1));
        }
      }
      for (final (group, first) in const [
        ('导航栏', '消息'),
        ('更多', '插件'),
        ('玩法', '互动卡片'),
      ]) {
        expect(
          tester.getBottomLeft(inSidebar(group)).dy,
          lessThan(tester.getTopLeft(inSidebar(first)).dy),
        );
      }
      expect(
        find.descendant(of: footer, matching: find.byType(RoleAvatar)),
        findsNothing,
      );
      final footerBounds = tester.getRect(footer);
      expect(footerBounds.bottom, 818);
      expect(footerBounds.right, 254);
      expect(tester.getCenter(avatar).dy, footerBounds.center.dy);
      final theme = find.descendant(
        of: footer,
        matching: find.bySemanticsLabel('切换外观'),
      );
      final gear = find.descendant(
        of: footer,
        matching: find.bySemanticsLabel('设置'),
      );
      expect(tester.getSize(theme), const Size(42, 38));
      expect(tester.getSize(gear), const Size(42, 38));
      expect(tester.getCenter(theme).dx, lessThan(tester.getCenter(gear).dx));
      expect(
        find.descendant(of: sidebar, matching: find.bySemanticsLabel('搜索')),
        findsNothing,
      );
      await tester.tapAt(Offset(350, tester.getCenter(inSidebar('插件')).dy));
      await tester.pump();
      final paintsAtExit = footerPaints;
      await tester.pump(const Duration(milliseconds: 175));
      expect(tester.getTopLeft(sidebar).dx, 0);
      expect(tester.element(sidebar), same(element));
      expect(
        tester.getTopLeft(lobby).dx,
        inExclusiveRange(lobbyPosition.dx, 276),
      );
      expect(builds, 0);
      expect(footerPaints, paintsAtExit);
    } finally {
      debugOnRebuildDirtyWidget = previousBuild;
      debugOnProfilePaint = previousPaint;
    }
    await tester.pumpAndSettle();
    expect(sidebar, findsNothing);
    expect(tester.element(lobby), same(lobbyElement));

    await openSidebar();
    await tester.pumpAndSettle();
    final theme = Theme.of(tester.element(sidebar)).brightness;
    Finder glyph(String name) => find.descendant(
      of: footer,
      matching: find.byWidgetPredicate((w) => w is RpIcon && w.name == name),
    );
    double opacity(String name) => tester
        .widget<FadeTransition>(
          find
              .ancestor(of: glyph(name), matching: find.byType(FadeTransition))
              .first,
        )
        .opacity
        .value;
    expect(opacity('sun'), 1);
    expect(opacity('moon'), 0);
    await tester.tap(find.bySemanticsLabel('切换外观'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacity('moon'), allOf(greaterThan(0), lessThan(1)));
    final moon = tester.widget<RotationTransition>(
      find
          .ancestor(
            of: glyph('moon'),
            matching: find.byType(RotationTransition),
          )
          .first,
    );
    expect(moon.turns.value, allOf(greaterThan(-.25), lessThan(0)));
    await tester.pumpAndSettle();
    expect(opacity('moon'), 1);
    expect(opacity('sun'), 0);
    expect(moon.turns.value, 0);
    expect(sidebar, findsOneWidget);
    expect(Theme.of(tester.element(sidebar)).brightness, isNot(theme));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(sidebar, findsNothing);
    await tester.dragFrom(const Offset(10, 400), const Offset(168, 0));
    await tester.pumpAndSettle();
    expect(sidebar, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(sidebar, findsNothing);
    expect(chat.openId, 'original');
  });

  testWidgets(
    'settings returns to the same open sidebar and models use the lobby header',
    (tester) async {
      final chat = ChatState(const PreviewStore());
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('侧边栏'));
      await tester.pumpAndSettle();
      const sidebarKey = ValueKey('lobby-sidebar');
      final sidebar = find.byKey(sidebarKey);
      final retainedSidebar = find.byKey(sidebarKey, skipOffstage: false);
      final sidebarElement = tester.element(sidebar);
      final sidebarAnimation = ModalRoute.of(sidebarElement)!.animation!;
      expect(find.text('插件'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('设置'));
      await tester.pump();
      expect(tester.element(retainedSidebar), same(sidebarElement));
      expect(sidebarAnimation.status, AnimationStatus.completed);
      final topBar = find.byType(SettingsTopBar, skipOffstage: false);
      expect(topBar, findsOneWidget);
      await tester.pump();
      final firstPosition = tester.getTopLeft(topBar).dx;
      await tester.pump(const Duration(milliseconds: 64));
      expect(tester.getTopLeft(topBar).dx, lessThan(firstPosition));
      await tester.pumpAndSettle();
      expect(tester.element(retainedSidebar), same(sidebarElement));
      final settings = tester.getCenter(find.text('设置').last);
      expect(settings.dx, tester.getRect(topBar).center.dx);
      expect(find.byType(SettingsTopBar), findsOneWidget);
      expect(find.text('聊天显示'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('返回').hitTestable());
      await tester.pump();
      expect(sidebarAnimation.status, AnimationStatus.completed);
      await tester.pumpAndSettle();
      expect(topBar, findsNothing);
      expect(tester.element(sidebar), same(sidebarElement));
      expect(find.text('插件'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('lobby-sidebar-profile')));
      await tester.pumpAndSettle();
      expect(topBar, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(topBar, findsNothing);
      expect(tester.element(sidebar), same(sidebarElement));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(retainedSidebar, findsNothing);
      expect(find.text('插件'), findsNothing);
      final dock = find.byType(GlassDock);
      await tester.tap(
        find.descendant(
          of: dock,
          matching: find.byKey(const ValueKey(LobbyTab.models)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      final title = find.descendant(
        of: find.byType(LobbyHeader),
        matching: find.text('模型'),
      );
      expect(
        tester.getCenter(title).dx,
        tester.getCenter(find.byType(LobbyHeader)).dx,
      );
      expect(find.bySemanticsLabel('搜索模型'), findsOneWidget);
      expect(find.bySemanticsLabel('添加服务'), findsOneWidget);
      expect(find.bySemanticsLabel('刷新模型列表'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      chat.dispose();
    },
  );

  testWidgets('a long reply scrolls when swiped on its text', (tester) async {
    final chat = _longChat();
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();

    final list = find.byType(CustomScrollView);
    final position = tester.widget<CustomScrollView>(list).controller!.position;
    final viewport = tester.getRect(list);
    final tail = position.pixels;
    expect(tail, greaterThan(1500));
    await tester.dragFrom(viewport.center, const Offset(0, 330));
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(tail - 200));
    for (var swipe = 0; swipe < 25 && position.pixels > 0; swipe++) {
      await tester.dragFrom(viewport.center, const Offset(0, 330));
      await tester.pumpAndSettle();
    }
    expect(position.pixels, 0);
    expect(find.text('长对话').hitTestable(), findsOneWidget);
  });

  testWidgets('chat header covers messages through the status bar', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 28);
    tester.view.viewPadding = const FakeViewPadding(top: 28);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final chat = ChatState(
      const PreviewStore(),
      saved: const {'open': 'long', 'roleReplyModes': '{"小测":"companion"}'},
      chats: [
        Conversation('long', '小测', [
          const Message('prompt', '长对话', user: true),
          Message(
            'reply',
            ['第一行撑开气泡以覆盖取样点', ...List.filled(99, '一')].join('\n'),
            user: false,
          ),
        ]),
      ],
    );
    addTearDown(chat.dispose);
    const key = ValueKey('chat-pixels');
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: RelinkApp(chat: chat, version: 'test'),
      ),
    );
    await tester.pumpAndSettle();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    Future<List<int>?> samples() => tester.runAsync(() async {
      final image = boundary.toImageSync();
      try {
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return [
          for (final y in [10, 55, 79, 80, 113])
            pixels.getUint8((y * image.width + 139) * 4),
        ];
      } finally {
        image.dispose();
      }
    });

    final view = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    final position = view.controller!.position;
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(await samples(), [5, 5, 5, 5, 5]);

    final back = find.bySemanticsLabel('返回');
    final before = tester.getCenter(back);
    final backdrop = find.byType(GlassBackdrop);
    expect(backdrop, findsNothing);
    position.jumpTo(550);
    await tester.pumpAndSettle();
    final darkPixels = (await samples())!;
    expect(darkPixels.first, 5);
    expect(darkPixels.last, greaterThan(darkPixels[1]));
    expect(tester.getCenter(back), before);
    expect(backdrop, findsNothing);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    final lightPixels = (await samples())!;
    expect(lightPixels.first, 252);
    expect(lightPixels.last, lessThan(lightPixels[1]));
    expect(tester.getCenter(back), before);
  });

  testWidgets('switching history waits for the first complete page', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    final chat = ChatState(
      _InboxPreviewStore(),
      localDshEnabled: true,
      saved: const {'open': 'first'},
      chats: const [
        Conversation('first', '小测', [Message('one', '旧会话', user: true)]),
        Conversation(
          'second',
          '小测',
          [
            Message(
              'prompt',
              '',
              user: true,
              companionGroup: 'g',
              inputPart: 0,
            ),
            Message('last', '末条消息', user: false, companionGroup: 'g'),
          ],
          label: '另一场对话',
          dshOrigin: 'relink:dsh-local',
          dshSession: 'second',
        ),
      ],
    );
    addTearDown(chat.dispose);
    const platform = MethodChannel('app.rp.preview/platform');
    final messenger = tester.binding.defaultBinaryMessenger;
    final pending = Completer<String>();
    var reads = 0;
    messenger.setMockMethodCallHandler(platform, (call) async {
      if (call.method != 'readLocalDshHistory') return null;
      reads++;
      return pending.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    Future<void> switchTo(String title) async {
      await tester.tap(find.bySemanticsLabel('聊天记录'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(ChatHistory),
          matching: find.text(title),
        ),
      );
      await tester.pumpAndSettle();
    }

    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    final last = find.text('末条消息');
    await switchTo('另一场对话');
    expect(last, findsNothing);
    await switchTo('旧会话');
    expect(find.text('旧会话'), findsOneWidget);
    await switchTo('另一场对话');
    expect(chat.openId, 'second');
    expect(find.text('旧会话'), findsNothing);
    expect(last, findsNothing);
    final positions = <double>[];
    void sample() {
      if (last.evaluate().isNotEmpty) positions.add(tester.getTopLeft(last).dy);
    }

    pending.complete(
      jsonEncode([
        {
          'cursor': {'epoch': 'disk', 'version': 1},
          'snapshot': {
            'order': ['input'],
            'nodes': [
              {
                'node': {
                  'key': 'input',
                  'kind': 'user',
                  'visibility': 'visible',
                  'data': {
                    'source': {'rpcId': 'prompt'},
                    'content': [
                      {'type': 'text', 'text': '前一条消息'},
                    ],
                  },
                },
              },
            ],
            'facts': {'openState': 'open'},
          },
        },
      ]),
    );
    for (var i = 0; i < 50 && chat.coldHistory('second') == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      sample();
    }
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      sample();
    }
    expect(reads, 1);
    expect(find.text('前一条消息'), findsOneWidget);
    expect(last, findsOneWidget);
    expect(tester.state(find.byType(EditableText)), same(editor));
    expect(positions.length, greaterThanOrEqualTo(15));
    expect(positions, everyElement(positions.last));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a conversation starts fading in at its settled reading position',
    (tester) async {
      final chat = _longChat()..open('short');
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();

      chat.open('long');
      await tester.pump();
      final reply = find.textContaining('第 119 行');
      final copy = find.byWidgetPredicate(
        (widget) => widget is RoundAction && widget.label == '复制回复',
      );
      expect(find.text('短对话'), findsNothing);
      final firstTextBottom = tester.getBottomLeft(reply).dy;
      final firstActionTop = tester.getTopLeft(copy).dy;
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getBottomLeft(reply).dy, closeTo(firstTextBottom, 0.5));
      expect(tester.getTopLeft(copy).dy, closeTo(firstActionTop, 0.5));
      expect(firstActionTop - firstTextBottom, inInclusiveRange(12, 24));
      expect(
        firstActionTop,
        lessThan(tester.getSize(find.byType(CustomScrollView)).height),
      );
    },
  );

  testWidgets('creator works slide vertically without rebuilding the page', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox.expand()),
    );
    final nav = navigator.currentState!;
    final surface = GlobalKey();
    var builds = 0;
    final route = bottomSlideRoute<bool>(nav.context, (_) {
      builds++;
      return RepaintBoundary(
        key: surface,
        child: const ColoredBox(color: Colors.white),
      );
    });
    const duration = Duration(milliseconds: 280);
    expect(route.transitionDuration, duration);
    expect(route.reverseTransitionDuration, duration);
    final result = nav.push(route);
    await tester.pump();
    await tester.pump();
    final page = find.byKey(surface);
    final height = tester.getSize(page).height;
    final render = tester.renderObject(page);
    var paints = 0, layouts = 0;
    final paint = debugOnProfilePaint, log = debugPrint;
    final profile = debugPrintLayouts;
    debugOnProfilePaint = (r) {
      if (identical(r, render)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('Laying out') == true &&
          message!.contains(render.toStringShort()))
        layouts++;
    };
    Future<void> check(int step) async {
      await tester.pump(const Duration(milliseconds: 35));
      final offset = tester.getTopLeft(page);
      expect(offset.dx, 0);
      expect(
        offset.dy,
        closeTo(
          height * (1 - const Cubic(.32, .72, 0, 1).transform(step / 8)),
          .01,
        ),
      );
    }

    try {
      for (var i = 1; i <= 8; i++) {
        await check(i);
      }
      nav.pop(true);
      await tester.pump();
      for (var i = 7; i >= 1; i--) {
        await check(i);
      }
    } finally {
      debugOnProfilePaint = paint;
      debugPrintLayouts = profile;
      debugPrint = log;
    }
    expect(builds, 1);
    expect(layouts, 0);
    expect(paints, 0);
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(page, findsNothing);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    final reduced = bottomSlideRoute<void>(
      nav.context,
      (_) => const SizedBox(),
    );
    expect(reduced.transitionDuration, Duration.zero);
    expect(reduced.reverseTransitionDuration, Duration.zero);
  });

  testWidgets('returning to chat starts its fade in on the first frames', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    const chat = ColoredBox(key: ValueKey('chat'), color: Colors.white);
    const settings = ColoredBox(key: ValueKey('settings'), color: Colors.grey);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        onGenerateRoute: (route) => pageRoute<void>(
          navigator.currentContext ?? tester.element(find.byType(MaterialApp)),
          (_) => chat,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chatContext = tester.element(find.byKey(chat.key!));
    navigator.currentState!.push(pageRoute<void>(chatContext, (_) => settings));
    await tester.pumpAndSettle();

    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_opacity(tester, chat.key!), greaterThan(0.2));
    expect(_opacity(tester, settings.key!), lessThan(0.5));

    await tester.pump(const Duration(milliseconds: 50));
    expect(_opacity(tester, settings.key!), 0);
    expect(_opacity(tester, chat.key!), inExclusiveRange(0.5, 1));

    await tester.pumpAndSettle();
    expect(find.byKey(settings.key!), findsNothing);
    expect(_opacity(tester, chat.key!), 1);
  });
}

ChatState _longChat() => ChatState(
  const PreviewStore(),
  saved: const {'open': 'long'},
  chats: [
    Conversation('long', '小测', [
      const Message('prompt', '长对话', user: true),
      Message(
        'response',
        List.generate(
          120,
          (i) => '第 $i 行 她把窗边的椅子拉开。窗外正下着雨，站台上的灯一盏一盏亮起来。',
        ).join('\n'),
        user: false,
      ),
    ]),
    const Conversation('short', '小测', [Message('other', '短对话', user: true)]),
  ],
);

double _opacity(WidgetTester tester, Key key) => tester
    .widget<Opacity>(
      find.ancestor(of: find.byKey(key), matching: find.byType(Opacity)).first,
    )
    .opacity;

class _InboxPreviewStore extends PreviewStore {
  final saved = Completer<String>();

  @override
  Future<void> save(Map<String, Object?> changed) async {
    if (changed['chats'] case final String chats when !saved.isCompleted) {
      saved.complete(chats);
    }
  }
}

class _InboxPreviewFixture extends ChatState {
  _InboxPreviewFixture(PreviewStore store, Conversation record)
    : super(store, chats: [record], localDshEnabled: true);

  final host = ValueNotifier(DshHostStatus.idle);
  final response = Completer<String?>();
  int reads = 0;

  @override
  ValueNotifier<DshHostStatus> get dshStatus => host;

  @override
  Future<String?> readCompanionPreview(
    String? session,
    String? origin,
    Message message,
  ) {
    reads++;
    return response.future;
  }

  @override
  void dispose() {
    host.dispose();
    super.dispose();
  }
}

class _DockStore extends PreviewStore {
  final data = <String, Object?>{};
  int writes = 0;
  int draftWrites = 0;
  @override
  Future<void> save(Map<String, Object?> changed) async {
    if (changed.containsKey('dockOrder')) writes++;
    if (changed.containsKey('composerDrafts')) draftWrites++;
    data.addAll(changed);
  }

  @override
  Future<Map<String, Object?>> load() async => data;
}
