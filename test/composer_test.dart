import 'package:relink/chat_state.dart';
import 'package:relink/chat_beauty.dart';
import 'package:relink/chat_conversation_body.dart';
import 'package:relink/chat_mist.dart';
import 'package:relink/composer.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/model_identity.dart';
import 'package:relink/token_stats.dart';
import 'package:relink/composer_plus_icons.dart';
import 'package:relink/composer_plus_tray.dart';
import 'package:relink/controls.dart' show RoundAction;
import 'package:relink/rich_message.dart';
import 'package:relink/rich_message_html.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DictationStore extends PreviewStore {
  const _DictationStore();
  @override
  bool get canDictate => true;
}

void main() {
  testWidgets(
    'steering uses one send tap and restores stop without replacing the editor',
    (tester) async {
      final chat = ChatState(const PreviewStore());
      final focus = FocusNode();
      final draft = TextEditingController();
      addTearDown(chat.dispose);
      addTearDown(focus.dispose);
      addTearDown(draft.dispose);
      final sent = <String>[];
      var stops = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Composer(
              draft: draft,
              focus: focus,
              chat: chat,
              generatingHere: true,
              allowSendWhileGenerating: true,
              busy: false,
              availableTextHeight: 400,
              onStop: () => stops++,
              onSend: (text) {
                sent.add(text);
                return true;
              },
            ),
          ),
        ),
      );
      final editor = find.byType(EditableText);
      final state = tester.state<EditableTextState>(editor);
      final stop = find.bySemanticsLabel('停止回复');
      final send = find.bySemanticsLabel('发送消息');
      await tester.enterText(editor, '  ');
      await tester.pumpAndSettle();
      expect(stop, findsOneWidget);
      for (final text in ['这句要补上', '再加一句\n第二行']) {
        await tester.enterText(editor, text);
        await tester.pumpAndSettle();
        expect(stop, findsNothing);
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(draft.text, isEmpty);
        expect(stop, findsOneWidget);
        expect(tester.state<EditableTextState>(editor), same(state));
        expect(focus.hasFocus, isTrue);
      }
      expect(sent, ['这句要补上', '再加一句\n第二行']);
      expect(stops, 0);
      await tester.tap(stop);
      expect(stops, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'context meter ignores unchanged batches and unrelated text updates',
    () {
      final nodes = DshChatNodes();
      addTearDown(nodes.dispose);
      const base = {
        'used': 4010,
        'capacity': 200000,
        'system': 110,
        'tools': 900,
        'messages': 3000,
      };
      nodes.apply({
        'cursor': {'epoch': 'stats', 'version': 1},
        'snapshot': {'nodes': [], 'order': [], 'contextMeter': base},
      });
      var readings = 0, updates = 0;
      nodes.contextMeter.addListener(() => readings++);
      nodes.order.addListener(() => updates++);
      nodes.state.addListener(() => updates++);
      void send(int start, int end, {bool changed = false}) {
        nodes.apply({
          'cursor': {'epoch': 'stats', 'version': end},
          'changes': [
            for (int i = start; i <= end; i++)
              {
                'version': i,
                'removed': [],
                'upserts': [],
                if (i.isEven)
                  'contextMeter': {...base, if (changed) 'used': 4010 + i},
              },
          ],
        });
      }

      for (int i = 2; i <= 101; i++) send(i, i);
      expect([readings, updates], [0, 0]);
      send(102, 110, changed: true);
      expect([readings, updates], [1, 0]);
      expect(nodes.contextMeter.value?.used, 4120);
      nodes.apply({
        'cursor': {'epoch': 'next', 'version': 1},
        'snapshot': {'nodes': [], 'order': []},
      });
      expect(nodes.contextMeter.value, isNull);
    },
  );

  {
    testWidgets('the mist plus tray pages without moving the editor', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final chat = ChatState(const _DictationStore());
      final draft = TextEditingController(text: '');
      final focus = FocusNode();
      final open = ValueNotifier(false);
      final scroll = ScrollController();
      addTearDown(chat.dispose);
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      addTearDown(open.dispose);
      addTearDown(scroll.dispose);
      final picks = <String>[];
      var reads = 0;
      var toolbox = 0;
      var models = 0;
      const builtins = [
        RichTemplate(
          id: 'redpacket',
          name: '红包',
          description: '',
          style: null,
          action: RichCardAction.redPacket,
        ),
        RichTemplate(
          id: 'gift',
          name: '礼物',
          description: '',
          style: null,
          action: RichCardAction.reveal,
        ),
        RichTemplate(
          id: 'draw',
          name: '一起画画',
          description: '',
          style: null,
          action: RichCardAction.coDraw,
        ),
      ];
      final sent = <(String, String, String?)>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: ChatBeautyScope(
              styles: {BeautyPart.composer: BeautyStyle('输入栏', radius: 8)},
              child: ChatConversationBody(
                color: Colors.white,
                composerFocus: focus,
                readingInset: 56,
                header: const Text('对话'),
                timeline: ListView.builder(
                  key: const ValueKey('plus-test-transcript'),
                  controller: scroll,
                  reverse: true,
                  padding: EdgeInsets.zero,
                  itemExtent: 60,
                  itemCount: 30,
                  itemBuilder: (_, index) => Text('历史消息 $index'),
                ),
                composer: Composer(
                  draft: draft,
                  focus: focus,
                  chat: chat,
                  generatingHere: false,
                  busy: false,
                  availableTextHeight: 600,
                  onModel: (_) => models++,
                  plus: ComposerPlusActions(
                    open: open,
                    onPick: (source, _) => picks.add(source),
                    onToolbox: (_) => toolbox++,
                    loadCards: () async => [
                      ...builtins,
                      if (++reads > 1)
                        for (var i = 1; i <= 6; i++)
                          RichTemplate(
                            id: '$i',
                            name: '卡片 $i',
                            description: '',
                            style: null,
                            action: RichCardAction.none,
                          ),
                    ],
                    sendCard: (_, title, note, amount) {
                      sent.add((title, note, amount));
                      return true;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final editor = find.byType(EditableText);
      final original = tester.state<EditableTextState>(editor);
      final transcript = find.byKey(const ValueKey('plus-test-transcript'));
      final closedTranscript = tester.getRect(transcript);
      Finder trayFilters() => find.descendant(
        of: find.byType(Composer),
        matching: find.byWidgetPredicate(
          (w) => w is BackdropFilter && w.enabled,
        ),
      );
      Future<void> openPlus() async {
        {
          await tester.showKeyboard(editor);
          await tester.pumpAndSettle();
          final background = find.byKey(
            const ValueKey('composer-tray-background'),
          );
          final surface = tester.widget<ColoredBox>(background);
          expect(surface.color, Colors.transparent);
          for (final height in [90.0, 240.0, 240.0, 70.0, 0.0, 240.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: height);
            await tester.pump();
            expect(tester.widget<ColoredBox>(background), same(surface));
            expect(trayFilters(), findsNothing);
          }
          await tester.pumpAndSettle();
        }
        await tester.tap(find.bySemanticsLabel('添加附件'));
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
      }

      expect(reads, 0);
      await openPlus();
      final tray = find.byKey(const ValueKey('composer-plus-grid'));
      final media = tester.widgetList<ComposerPlusGlyph>(
        find.descendant(of: tray, matching: find.byType(ComposerPlusGlyph)),
      );
      expect(media.map((glyph) => glyph.icon), [
        ComposerPlusIcon.photo,
        ComposerPlusIcon.camera,
        ComposerPlusIcon.file,
        ComposerPlusIcon.call,
        ComposerPlusIcon.toolbox,
        ComposerPlusIcon.redpacket,
        ComposerPlusIcon.gift,
        ComposerPlusIcon.draw,
      ]);
      expect(media.every((glyph) => glyph.size == (32)), isTrue);
      final photo = find.byKey(const ValueKey('composer-plus-icon-photo'));
      final tile = tester.widget<Container>(photo).decoration! as BoxDecoration;
      expect(tile.color, const Color(0xe62a2a30));
      expect(tile.border, isNull);
      expect(tile.boxShadow, isNull);
      expect(tile.borderRadius, BorderRadius.circular(10));
      expect(tester.getSize(photo), Size.square(59));
      expect(tester.getSize(tray).height, 210);
      expect(find.bySemanticsLabel('第 2 页'), findsNothing);
      expect(find.text('搜索网页'), findsNothing);
      expect(find.text('添加到对话'), findsNothing);
      final input = tester.getRect(editor);
      final grid = tester.getRect(tray);
      {
        expect(grid.top, greaterThan(input.bottom));
        expect(
          tester.getSize(transcript).height,
          lessThan(closedTranscript.height),
        );
      }
      await tester.tap(find.text('拍摄'));
      {
        final dock = find.byKey(const ValueKey('composer-tray-background'));
        await tester.pump();
        for (final ms in [0, 60, 70, 50]) {
          await tester.pump(Duration(milliseconds: ms));
          expect(
            tester.getSize(transcript).height,
            lessThan(closedTranscript.height),
          );
          expect(
            tester.widget<ColoredBox>(dock).color,
            const Color(0xff050505),
          );
        }
        await tester.pumpAndSettle();
        expect(tester.widget<ColoredBox>(dock).color, Colors.transparent);
        expect(tester.getSize(transcript), closedTranscript.size);
      }
      expect(picks, ['camera']);
      expect(tray, findsNothing);
      await openPlus();
      final openSize = tester.getRect(tray);
      expect(openSize.height, 230);
      final editable = original.renderEditable;
      final debugBuild = debugOnRebuildDirtyWidget;
      final debugPaint = debugOnProfilePaint;
      final debugLayout = debugPrintLayouts;
      final log = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      final editorElement = tester.element(editor);
      debugOnRebuildDirtyWidget = (element, _) {
        if (identical(element, editorElement)) builds++;
      };
      debugOnProfilePaint = (render) {
        if (identical(render, editable)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(editable.toStringShort()))
          layouts++;
      };
      try {
        await tester.timedDrag(
          tray,
          const Offset(-92, 0),
          const Duration(milliseconds: 600),
        );
        await tester.pumpAndSettle();
        expect(find.text('卡片 6').hitTestable(), findsOneWidget);
        expect(tester.getRect(tray), openSize);
        await tester.tap(find.bySemanticsLabel('第 1 页'));
        await tester.pumpAndSettle();
        expect(find.text('照片').hitTestable(), findsOneWidget);
      } finally {
        debugOnRebuildDirtyWidget = debugBuild;
        debugOnProfilePaint = debugPaint;
        debugPrintLayouts = debugLayout;
        debugPrint = log;
      }
      expect([builds, layouts, paints], [0, 0, 0]);
      expect(reads, 2);
      await tester.tap(find.text('红包'));
      await tester.pumpAndSettle();
      await tester.enterText(find.bySemanticsLabel('心意金额'), '5.2');
      await tester.enterText(find.bySemanticsLabel('祝福语'), '喝杯奶茶');
      await tester.tap(find.text('塞进红包发送'));
      await tester.pumpAndSettle();
      expect(sent, [('喝杯奶茶', '', '5.20')]);
      await openPlus();
      await tester.tap(find.text('工具箱'));
      await tester.pumpAndSettle();
      expect(toolbox, 1);
      expect(tray, findsNothing);
      {
        await openPlus();
        await tester.tap(find.bySemanticsLabel('选择模型和推理强度'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(models, 1);
        expect(open.value, isFalse);
        expect(
          tester
              .widget<ColoredBox>(
                find.byKey(const ValueKey('composer-tray-background')),
              )
              .color,
          const Color(0xff050505),
        );
        await tester.pumpAndSettle();
        expect(tray, findsNothing);
      }
      {
        for (final outside in [
          const Offset(16, 18),
          tester.getCenter(transcript),
        ]) {
          await openPlus();
          expect(open.value, isTrue);
          await tester.tapAt(outside);
          expect(open.value, isFalse);
          await tester.pumpAndSettle();
          expect(tray, findsNothing);
          expect(tester.getRect(transcript), closedTranscript);
        }
        expect(picks, ['camera']);
        expect(models, 1);
      }
      expect(tester.state<EditableTextState>(editor), same(original));
      expect(draft.text, '');
    });
  }

  test('keyboard progress follows actual insets through dismissal', () {
    final open = KeyboardFrame.fromInsets(320, 24, 320);
    final halfway = KeyboardFrame.fromInsets(172, 24, 320);
    final closed = KeyboardFrame.fromInsets(24, 24, 320);
    expect((open.bottom, open.progress), (320, 1));
    expect((halfway.bottom, halfway.progress), (172, .5));
    expect((closed.bottom, closed.progress), (24, 0));
    expect(KeyboardFrame.fromInsets(0, 0, 0).progress, 0);
  });

  testWidgets(
    'chat grows at the caret boundary and keeps long drafts editable',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final draft = TextEditingController(text: '请检查AB两段文字的换行效果，');
      final focus = FocusNode();
      final chat = ChatState(const _DictationStore());
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      addTearDown(chat.dispose);
      Widget surface(double width) => MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Center(
            child: SizedBox(
              width: width,
              child: Composer(
                draft: draft,
                focus: focus,
                chat: chat,
                generatingHere: false,
                busy: false,
                availableTextHeight: 400,
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(surface(460));
      final editor = find.byType(EditableText);
      final panel = find.byKey(const ValueKey('composer-input'));
      final expand = find.bySemanticsLabel('展开编辑框');
      final send = find.byKey(const ValueKey('mist-submit'));
      final state = tester.state<EditableTextState>(editor);
      final text = '${draft.text}可';
      final probe = TextPainter(
        text: TextSpan(
          text: text,
          style: tester.widget<TextField>(find.byType(TextField)).style,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final width = 460 - tester.getSize(editor).width + probe.width + 1;
      probe.dispose();
      await tester.pumpWidget(surface(width));
      await tester.showKeyboard(editor);
      await tester.pumpAndSettle();
      final focusedHeight = tester.getSize(panel).height;
      expect(focusedHeight, greaterThan(52));
      expect(expand, findsNothing);
      tester.testTextInput.enterText(text);
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, greaterThanOrEqualTo(focusedHeight));
      expect(
        tester
            .widget<TextField>(find.byType(TextField))
            .scrollController!
            .position
            .maxScrollExtent,
        0,
      );
      expect(expand, findsOneWidget);
      expect(
        tester.getBottomLeft(editor).dy,
        lessThan(tester.getTopLeft(send).dy),
      );
      tester.testTextInput.enterText('第一行\n第二行');
      await tester.pumpAndSettle();
      final two = tester.getSize(panel).height;
      tester.testTextInput.enterText(List.filled(7, '中文，标点。').join('\n'));
      await tester.pumpAndSettle();
      final seven = tester.getSize(panel).height;
      expect(
        seven - two,
        closeTo(state.renderEditable.preferredLineHeight * 5, 1),
      );
      tester.testTextInput.enterText('中文，标点。' * 80);
      await tester.pumpAndSettle();
      final capped = tester.getSize(panel).height;
      expect(capped, seven);
      expect(
        tester
            .widget<TextField>(find.byType(TextField))
            .scrollController!
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
      tester.testTextInput.enterText('长草稿，' * 200);
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, capped);
      final field = tester.widget<TextField>(find.byType(TextField));
      addTearDown(tester.view.resetViewInsets);
      for (final bottom in [80.0, 180.0, 80.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump();
        expect(tester.widget<TextField>(find.byType(TextField)), same(field));
        expect(tester.getSize(panel).height, capped);
      }
      const selection = TextSelection(baseOffset: 2, extentOffset: 6);
      draft.selection = selection;
      await tester.pump();
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, greaterThan(capped));
      expect(draft.selection, selection);
      await tester.tap(find.bySemanticsLabel('缩小编辑框'));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, capped);
      expect(draft.selection, selection);
      tester.testTextInput.enterText('短');
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, focusedHeight);
      expect(expand, findsNothing);
      expect(tester.state<EditableTextState>(editor), same(state));
      expect(focus.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('automatic wrapping and explicit newlines keep the same editor', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final draft = TextEditingController();
    final focus = FocusNode();
    final chat = ChatState(const PreviewStore());
    addTearDown(draft.dispose);
    addTearDown(focus.dispose);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 360,
              child: Composer(
                draft: draft,
                focus: focus,
                chat: chat,
                generatingHere: false,
                busy: false,
                availableTextHeight: 420,
              ),
            ),
          ),
        ),
      ),
    );
    final editor = find.byType(EditableText);
    final add = find.bySemanticsLabel('添加附件');
    final addAction = find.byWidgetPredicate(
      (widget) => widget is RoundAction && widget.icon == 'beauty_ring_plus',
    );
    expect(add, findsOneWidget);
    expect(tester.widget<RoundAction>(addAction).onTap, isNull);
    expect(find.bySemanticsLabel('展开编辑框'), findsNothing);
    expect(tester.getSize(addAction), const Size.square(mistActionSize));
    expect(
      tester.getBottomRight(addAction).dx,
      lessThanOrEqualTo(tester.getTopLeft(editor).dx + 2),
    );
    await tester.showKeyboard(editor);
    final original = tester.state<EditableTextState>(editor);
    tester.testTextInput.enterText('第一行\n第二行');
    await tester.pumpAndSettle();
    expect(draft.text, '第一行\n第二行');
    expect(draft.selection.extentOffset, draft.text.length);
    expect(tester.state<EditableTextState>(editor), same(original));
    expect(tester.testTextInput.isVisible, isTrue);

    tester.testTextInput.enterText('字' * 36);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('展开编辑框'), findsOneWidget);
    expect(add, findsOneWidget);
    expect(
      tester.getTopLeft(addAction).dy,
      greaterThan(tester.getTopLeft(editor).dy),
    );
    expect(tester.state<EditableTextState>(editor), same(original));
    expect(focus.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    final field = tester.widget<TextField>(find.byType(TextField));
    final expand = tester.widget(find.bySemanticsLabel('展开编辑框'));
    final panelFinder = find.byKey(const ValueKey('composer-input'));
    final panel = tester.widget(panelFinder);
    final resting = tester.getRect(panelFinder);
    addTearDown(tester.view.resetViewInsets);
    for (final bottom in [100.0, 140.0, 280.0, 140.0, 100.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: bottom);
      await tester.pump();
      expect(tester.widget(panelFinder), same(panel));
      expect(tester.widget<TextField>(find.byType(TextField)), same(field));
      expect(tester.widget(find.bySemanticsLabel('展开编辑框')), same(expand));
      final bounds = tester.getRect(panelFinder);
      if (bottom == 0) {
        expect(bounds, resting);
      } else {
        expect(bounds.bottom, lessThan(resting.bottom));
        expect(bounds.width, resting.width);
      }
    }

    // A cursor move does not rebuild the composer controls or its editor.
    draft.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)), same(field));
    expect(tester.widget(find.bySemanticsLabel('展开编辑框')), same(expand));

    tester.testTextInput.enterText('短');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('展开编辑框'), findsNothing);
    expect(tester.state<EditableTextState>(editor), same(original));
    expect(focus.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final embedded in [false, true]) {
    testWidgets(
      'mist bar keeps the plus on the left and reveals the model beside voice during IME (embedded $embedded)',
      (tester) async {
        const keyboard = MethodChannel('app.rp.preview/keyboard');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(keyboard, (_) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(keyboard, null));
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 720);
        addTearDown(tester.view.reset);
        final draft = TextEditingController();
        final focus = FocusNode();
        final chat = ChatState(const _DictationStore());
        final nodes = DshChatNodes();
        addTearDown(nodes.dispose);
        addTearDown(draft.dispose);
        addTearDown(focus.dispose);
        addTearDown(chat.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: embedded ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(
              resizeToAvoidBottomInset: embedded,
              body: Column(
                children: [
                  const Spacer(),
                  ChatBeautyScope(
                    styles: {
                      BeautyPart.composer:
                          builtInBeauty[BeautyPart.composer]!['']!,
                    },
                    child: Composer(
                      embedded: embedded,
                      contextMeter: nodes.contextMeter,
                      textHeightExcludesKeyboard: embedded,
                      draft: draft,
                      focus: focus,
                      chat: chat,
                      generatingHere: false,
                      busy: false,
                      availableTextHeight: 360,
                      onAttach: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        final editor = find.byType(EditableText);
        final panel = find.byKey(const ValueKey('composer-input'));
        expect(tester.widget<MistSurface>(panel).radius, 26);
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.style!.fontSize, 16);
        expect(field.decoration!.hintStyle!.fontSize, 16);
        expect(tester.getCenter(editor).dy, tester.getCenter(panel).dy);
        expect(tester.getSize(panel), const Size(332, 52));
        if (!embedded) {
          for (final bottom in [0.0, 22.0, 34.0, 0.0]) {
            tester.view.viewPadding = FakeViewPadding(bottom: bottom);
            await tester.pump();
            expect(
              720 - tester.getRect(panel).bottom,
              bottom > 28 ? bottom : 28,
            );
          }
        }
        expect(
          tester.widget<MistSurface>(panel).color,
          Color(embedded ? 0xff222327 : 0xfff1f2f4),
        );
        expect(find.bySemanticsLabel('选择模型和推理强度'), findsNothing);
        final attach = find.byWidgetPredicate(
          (w) => w is RoundAction && w.icon == 'beauty_ring_plus',
        );
        final voice = find.byWidgetPredicate(
          (w) => w is RoundAction && w.icon == 'beauty_ring_voice',
        );
        expect(attach, findsOneWidget);
        expect(voice, findsOneWidget);
        final attachmentFace = find.descendant(
          of: attach,
          matching: find.byType(AnimatedContainer),
        );
        final tap = await tester.startGesture(tester.getCenter(attach));
        await tester.pump(const Duration(milliseconds: 110));
        expect(
          (tester.widget<AnimatedContainer>(attachmentFace).decoration
                  as BoxDecoration)
              .color,
          Color(embedded ? 0xff2c2d33 : 0xffe7e9ec),
        );
        expect(tester.getSize(attach), const Size.square(36));
        await tap.up();
        await tester.pumpAndSettle();
        expect(
          (tester.widget<AnimatedContainer>(attachmentFace).decoration
                  as BoxDecoration)
              .color,
          Colors.transparent,
        );

        expect(
          tester.getCenter(voice).dx,
          greaterThan(tester.getCenter(editor).dx),
        );
        expect(
          tester.getCenter(attach).dx,
          lessThan(tester.getCenter(editor).dx),
        );
        final state = tester.state<EditableTextState>(editor);
        await tester.showKeyboard(editor);
        await tester.pumpAndSettle();
        final original = tester.widget(find.byType(TextField));
        for (final height in [110.0, 280.0, 280.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: height);
          await tester.pump();
          final bounds = tester.getRect(panel);
          final input = tester.getRect(editor);
          final clip = tester.widget<ClipRRect>(
            find.descendant(of: panel, matching: find.byType(ClipRRect)).first,
          );
          expect(clip.clipBehavior, isNot(Clip.none));
          expect(clip.borderRadius, BorderRadius.circular(26));
          expect(bounds.left, 14);
          expect(bounds.width, 332);
          expect(bounds.height, greaterThan(52));
          expect(input.left - bounds.left, 16);
          expect(bounds.right - input.right, 16);
          expect(tester.getCenter(attach).dx - bounds.left, 24);
          expect(bounds.right - tester.getCenter(voice).dx, 24);
          expect(tester.getCenter(attach).dy, greaterThan(input.bottom));
          expect(
            tester.getCenter(find.bySemanticsLabel('选择模型和推理强度')).dx,
            inExclusiveRange(input.center.dx, tester.getCenter(voice).dx),
          );
          expect(bounds.bottom, 720 - height - 6);
          expect(tester.state<EditableTextState>(editor), same(state));
          expect(tester.widget(find.byType(TextField)), same(original));
        }
        nodes.apply({
          'cursor': {'epoch': 'meter', 'version': 1},
          'snapshot': {
            'order': [],
            'nodes': [],
            'contextMeter': {
              'used': 4000,
              'capacity': 200000,
              'system': 300,
              'tools': 1000,
              'messages': 2700,
            },
          },
        });
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(ModelIdentityIcon)),
          const Size.square(25),
        );
        final ring = find.bySemanticsLabel('上下文已用 2%');
        expect(
          tester.getCenter(ring).dx,
          inExclusiveRange(
            tester.getCenter(find.bySemanticsLabel('选择模型和推理强度')).dx,
            tester.getCenter(voice).dx,
          ),
        );
        await tester.tap(ring);
        await tester.pumpAndSettle();
        expect(find.text('系统提示词'), findsOneWidget);
        expect(find.text('工具定义'), findsOneWidget);
        expect(find.text('对话消息'), findsOneWidget);
        expect(find.text('约 4,000 / 200,000 tok'), findsOneWidget);
        nodes.contextMeter.value = (
          used: 8000,
          capacity: 200000,
          system: 300,
          tools: 1000,
          messages: 6700,
        );
        await tester.pump();
        expect(find.text('4%'), findsOneWidget);
        final currentRing = find.byType(ContextMeterButton);
        final popup = find.byKey(const ValueKey('context-meter-popup'));
        final figures = tester.widget(find.text('约 8,000 / 200,000 tok'));
        for (final height in [245.0, 210.0, 280.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: height);
          await tester.pump();
          expect(
            tester.widget(find.text('约 8,000 / 200,000 tok')),
            same(figures),
          );
          expect(
            tester.getRect(popup).bottom,
            closeTo(tester.getRect(currentRing).top - 8, 1),
          );
        }
        tester.view.viewInsets = const FakeViewPadding(bottom: 0);
        await tester.pumpAndSettle();
        expect(popup, findsNothing);
        expect(find.text('系统提示词'), findsNothing);
        expect(currentRing, findsNothing);
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pumpAndSettle();
        expect(popup, findsNothing);
        await tester.tap(currentRing);
        await tester.pumpAndSettle();
        expect(popup, findsOneWidget);
        await tester.tapAt(const Offset(14, 7));
        await tester.pumpAndSettle();
        expect(popup, findsNothing);
        expect(tester.widget(find.byType(TextField)), same(original));
        expect(focus.hasFocus, isTrue);
        tester.testTextInput.enterText('草稿');
        await tester.pumpAndSettle();
        final selection = draft.selection;
        tester.view.viewInsets = const FakeViewPadding(bottom: 0);
        await tester.pumpAndSettle();
        expect(attach.hitTestable(), findsOneWidget);
        expect(voice.hitTestable(), findsNothing);
        expect(find.bySemanticsLabel('发送消息'), findsOneWidget);
        expect(tester.state<EditableTextState>(editor), same(state));
        expect(draft.selection, selection);
        expect(focus.hasFocus, isTrue);
        expect(tester.getSize(panel).height, 52);
        if (!embedded) expect(720 - tester.getRect(panel).bottom, 28);
        expect(find.bySemanticsLabel('选择模型和推理强度'), findsNothing);
        for (final text in ['', '第一行\n第二行\n第三行']) {
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          await tester.pumpAndSettle();
          tester.testTextInput.enterText(text);
          await tester.pumpAndSettle();
          expect(tester.getSize(panel).height, greaterThan(52));
          final currentSelection = draft.selection;
          final field = tester.widget(find.byType(TextField));
          var previousHeight = tester.getSize(panel).height;
          final element = tester.element(editor);
          final render = state.renderEditable;
          final oldBuild = debugOnRebuildDirtyWidget;
          final oldPaint = debugOnProfilePaint;
          final oldLayout = debugPrintLayouts;
          final log = debugPrint;
          var builds = 0, layouts = 0, paints = 0;
          debugOnRebuildDirtyWidget = (e, _) {
            if (identical(e, element)) builds++;
          };
          debugOnProfilePaint = (r) {
            if (identical(r, render)) paints++;
          };
          debugPrintLayouts = true;
          debugPrint = (message, {wrapWidth}) {
            if (message?.startsWith('Laying out') == true &&
                message!.contains(render.toStringShort()))
              layouts++;
          };
          try {
            for (final used in [6000, 6000, 9000]) {
              nodes.contextMeter.value = (
                used: used,
                capacity: 200000,
                system: 300,
                tools: 1000,
                messages: used - 1300,
              );
              await tester.pump();
            }
            expect((builds, layouts, paints), (0, 0, 0));
            for (final height in [245.0, 160.0, 90.0, 35.0]) {
              tester.view.viewInsets = FakeViewPadding(bottom: height);
              await tester.pump();
              expect(tester.widget(find.byType(TextField)), same(field));
              final current = tester.getSize(panel).height;
              expect(current, inExclusiveRange(52, previousHeight));
              previousHeight = current;
            }
          } finally {
            debugPrint = log;
            debugPrintLayouts = oldLayout;
            debugOnRebuildDirtyWidget = oldBuild;
            debugOnProfilePaint = oldPaint;
          }
          expect((builds, layouts, paints), (0, 0, 0));
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pump();
          expect(tester.getSize(panel).height, 52);
          await tester.pumpAndSettle();
          expect(tester.getSize(panel).height, 52);
          expect(draft.text, text);
          expect(draft.selection, currentSelection);
          expect(focus.hasFocus, isTrue);
          expect(tester.state<EditableTextState>(editor), same(state));
        }
        focus.unfocus();
        await tester.pumpAndSettle();
        expect(tester.getSize(panel).height, 52);
        expect(tester.state<EditableTextState>(editor), same(state));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
