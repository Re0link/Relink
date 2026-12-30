import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:relink/chat_conversation_body.dart' show chatMessageBottomGap;
import 'package:relink/composer.dart';
import 'package:relink/controls.dart';
import 'package:relink/message_timeline.dart';
import 'package:relink/timeline_viewport.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'a DSH tail follows reply growth and preserves a reader on history',
    (tester) async {
      final bookmarks = <TimelineReading?>[];
      const latest = ValueKey('live row');
      final replyHeight = ValueNotifier(85.0);
      addTearDown(replyHeight.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MessageTimeline(
              onReadingPosition: bookmarks.add,
              count: 20,
              turnStart: 0,
              turnKey: 'input',
              showNewTurn: true,
              followSubmittedTail: true,
              readingInset: 70,
              bottomUnderlay: 65,
              bottomGap: chatMessageBottomGap,
              itemBuilder: (context, index) => index == 19
                  ? ValueListenableBuilder(
                      valueListenable: replyHeight,
                      builder: (context, height, _) =>
                          SizedBox(key: latest, height: height),
                    )
                  : SizedBox(height: 85, child: Text('History $index')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final before = tester.getBottomLeft(find.byKey(latest));
      expect(
        tester.getBottomLeft(find.byType(CustomScrollView)).dy - 65 - before.dy,
        26,
      );
      replyHeight.value += 70;
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.byKey(latest)), before);
      scroll.jumpTo(scroll.offset - 200);
      await tester.pumpAndSettle();
      final reading = scroll.offset;
      expect(bookmarks.whereType<TimelineReading>(), hasLength(1));
      final samples = bookmarks.length;
      replyHeight.value += 70;
      await tester.pumpAndSettle();
      expect(scroll.offset, reading);
      expect(bookmarks, hasLength(samples));
      final jump = find.bySemanticsLabel('跳到最新消息');
      expect(jump, findsOneWidget);

      await tester.tap(jump);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 65));
      replyHeight.value += 170;
      await tester.pumpAndSettle();
      expect(scroll.offset, scroll.position.maxScrollExtent);
      expect(jump, findsNothing);
      expect(bookmarks.last, isNull);
      replyHeight.value -= 130;
      await tester.pumpAndSettle();
      expect(scroll.offset, scroll.position.maxScrollExtent);
      expect(tester.getBottomLeft(find.byKey(latest)), before);
      expect(jump, findsNothing);

      final gesture = await tester.startGesture(const Offset(400, 150));
      await gesture.moveBy(const Offset(0, 270));
      await tester.pump(const Duration(milliseconds: 500));
      await gesture.up();
      await tester.pumpAndSettle();
      final readingAgain = scroll.offset;
      expect(readingAgain, lessThan(scroll.position.maxScrollExtent));
      replyHeight.value += 100;
      await tester.pumpAndSettle();
      expect(scroll.offset, readingAgain);
    },
  );

  testWidgets('a delayed transcript restores reading before following growth', (
    tester,
  ) async {
    Widget scene(int count) => MaterialApp(
      home: Scaffold(
        body: MessageTimeline(
          count: count,
          turnStart: 0,
          turnKey: 'active',
          showNewTurn: true,
          readingInset: 85,
          followSubmittedTail: true,
          initialReadingOffset: count == 0 ? null : 45,
          onReadingPosition: (_) {},
          itemBuilder: (_, index) => const SizedBox(height: 120),
        ),
      ),
    );
    await tester.pumpWidget(scene(0));
    await tester.pumpWidget(scene(20));
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    expect(scroll.offset, 45);
    scroll.jumpTo(160);
    await tester.pumpAndSettle();
    await tester.pumpWidget(scene(21));
    expect(scroll.offset, 160);
  });

  testWidgets('reading a reversed history row survives a new split', (
    tester,
  ) async {
    final readings = <TimelineReading?>[];
    Widget scene(int start, {double? offset}) => MaterialApp(
      home: Scaffold(
        body: MessageTimeline(
          key: ValueKey(start),
          count: 100,
          turnStart: start,
          turnKey: 'active',
          showNewTurn: true,
          splitHistory: true,
          readingInset: 85,
          followSubmittedTail: true,
          initialReadingOffset: offset,
          onReadingPosition: readings.add,
          itemBuilder: (_, index) => SizedBox(
            key: ValueKey('row-$index'),
            height: index.isEven ? 95 : 120,
          ),
        ),
      ),
    );
    await tester.pumpWidget(scene(97));
    await tester.pumpAndSettle();
    readings.clear();
    final gesture = await tester.startGesture(const Offset(300, 150));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 55));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(readings, hasLength(1));
    await gesture.up();
    await tester.pumpAndSettle();
    final reading = readings.last!;
    expect(reading.index, lessThan(97));
    final row = find.byKey(ValueKey('row-${reading.index}'));
    final before = tester.getTopLeft(row).dy;
    expect(before, closeTo(85 + reading.top, .5));
    expect(before, lessThanOrEqualTo(85));
    expect(tester.getBottomLeft(row).dy, greaterThan(85));
    await tester.pumpWidget(scene(reading.index, offset: -reading.top));
    expect(tester.getTopLeft(row).dy, closeTo(before, .5));
  });

  testWidgets('jump to latest keeps its compact placement in both themes', (
    tester,
  ) async {
    final mode = ValueNotifier(ThemeMode.light);
    addTearDown(mode.dispose);
    const composer = ValueKey('composer edge');
    const paintArea = ValueKey('jump paint area');
    const underlay = 65.0;
    await tester.pumpWidget(
      ValueListenableBuilder(
        valueListenable: mode,
        builder: (context, themeMode, _) => MaterialApp(
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeMode: themeMode,
          home: RepaintBoundary(
            key: paintArea,
            child: Scaffold(
              backgroundColor: themeMode == ThemeMode.dark
                  ? const Color(0xff141414)
                  : const Color(0xfffbfbfb),
              body: Stack(
                children: [
                  Positioned.fill(
                    child: MessageTimeline(
                      count: 20,
                      turnStart: 0,
                      turnKey: 'input',
                      showNewTurn: true,
                      followSubmittedTail: true,
                      bottomUnderlay: underlay,
                      itemBuilder: (context, index) =>
                          const SizedBox(height: 85),
                    ),
                  ),
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: underlay,
                    child: SizedBox(key: composer),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent - 200);
    await tester.pumpAndSettle();

    final button = find.bySemanticsLabel('跳到最新消息');
    final disc = find.descendant(
      of: button,
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).shape == BoxShape.circle,
      ),
    );
    final glyph = find.descendant(of: button, matching: find.byType(RpIcon));
    final composerRect = tester.getRect(find.byKey(composer));
    final discRect = tester.getRect(disc);
    expect(tester.getSize(button), const Size.square(48));
    expect(discRect.size, const Size.square(40));
    expect(tester.getSize(glyph), const Size.square(23));
    expect(discRect.center.dx, composerRect.center.dx);
    expect(composerRect.top - discRect.bottom, 22);
    BoxDecoration decoration() =>
        tester.widget<DecoratedBox>(disc).decoration as BoxDecoration;
    expect(decoration().color, Colors.white);
    expect(tester.element(glyph).foreground, const Color(0xff0d0d0d));

    Future<List<int>> sampleButton() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(paintArea),
      );
      final rect = discRect.shift(-boundary.localToGlobal(Offset.zero));
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int red(double x, double y) =>
              data.getUint8(4 * (x.floor() + image.width * y.floor()));
          return [
            red(rect.center.dx, rect.top - 3),
            red(rect.left - 3, rect.center.dy),
            red(rect.right + 3, rect.center.dy),
            red(rect.left + 6, rect.center.dy),
            red(rect.center.dx, rect.bottom + 1),
            red(rect.center.dx, rect.bottom + 9),
          ];
        } finally {
          image.dispose();
        }
      }))!;
    }

    final light = await sampleButton();
    expect(light[0], 251);
    expect(light[1], inInclusiveRange(248, 251));
    expect(light[2], inInclusiveRange(248, 251));
    expect(light[3], 255);
    expect(light[4], lessThan(235));
    expect(light[5], 251);

    final press = await tester.startGesture(
      discRect.center,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(await sampleButton(), light);
    await press.cancel();

    mode.value = ThemeMode.dark;
    await tester.pumpAndSettle();
    expect(tester.getRect(disc), discRect);
    expect(decoration().color, const Color(0xff242424));
    expect(tester.element(glyph).foreground, RelinkDarkColors.foreground);
    final dark = await sampleButton();
    expect(dark[0], 20);
    expect(dark[1], inInclusiveRange(18, 20));
    expect(dark[2], inInclusiveRange(18, 20));
    expect(dark[3], 36);
    expect(dark[4], lessThan(20));
    expect(dark[5], 20);
    expect(scroll.offset, closeTo(scroll.position.maxScrollExtent - 200, .01));
  });

  testWidgets(
    'jump button yields after three idle seconds and wakes on scroll',
    (tester) async {
      const timeline = ValueKey('timeline');
      final lastHeight = ValueNotifier(80.0);
      addTearDown(lastHeight.dispose);
      var rowBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MessageTimeline(
              key: timeline,
              count: 80,
              turnStart: 0,
              turnKey: 'input',
              showNewTurn: false,
              followSubmittedTail: true,
              itemBuilder: (context, index) {
                rowBuilds++;
                if (index == 79) {
                  return ValueListenableBuilder(
                    valueListenable: lastHeight,
                    builder: (context, height, _) => SizedBox(height: height),
                  );
                }
                return const SizedBox(height: 80);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final area = find.byKey(timeline);
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final jump = find.bySemanticsLabel('跳到最新消息');
      final fade = find.descendant(
        of: area,
        matching: find.byType(FadeTransition),
      );
      expect(jump, findsNothing);

      final drag = await tester.startGesture(tester.getCenter(area));
      await drag.moveBy(const Offset(0, 25));
      await drag.moveBy(const Offset(0, 190));
      await tester.pumpAndSettle();
      expect(jump, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(jump, findsOneWidget);
      await drag.up();
      await tester.pump();
      final buildsAtRest = rowBuilds;
      final readingOffset = scroll.offset;
      await tester.pump(const Duration(milliseconds: 2800));
      expect(jump, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(jump, findsNothing);
      await tester.pump(const Duration(milliseconds: 70));
      expect(
        tester.widget<FadeTransition>(fade).opacity.value,
        inExclusiveRange(0, 1),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FadeTransition>(fade).opacity.value, 0);
      expect(rowBuilds, buildsAtRest);
      expect(scroll.offset, readingOffset);

      lastHeight.value += 100;
      await tester.pumpAndSettle();
      expect(jump, findsNothing);
      expect(scroll.offset, readingOffset);
      await tester.drag(area, const Offset(0, 90));
      await tester.pumpAndSettle();
      expect(jump, findsOneWidget);
      await tester.tap(jump);
      await tester.pumpAndSettle();
      expect(scroll.offset, scroll.position.maxScrollExtent);
      expect(jump, findsNothing);
    },
  );

  testWidgets('prepending DSH history keeps the visible messages in place', (
    tester,
  ) async {
    final rows = ValueNotifier(List.generate(20, (index) => 'History $index'));
    addTearDown(rows.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: rows,
            builder: (context, value, _) => MessageTimeline(
              count: value.length,
              turnStart: value.indexOf('History 0'),
              turnKey: 'existing turn',
              showNewTurn: false,
              followSubmittedTail: true,
              readingInset: 70,
              indexOf: (key) =>
                  key is ValueKey<String> ? value.indexOf(key.value) : null,
              itemBuilder: (context, index) => SizedBox(
                key: ValueKey(value[index]),
                height: 80,
                child: Text(value[index]),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(160);
    await tester.pumpAndSettle();
    final visible = find.text('History 4');
    final before = tester.getTopLeft(visible);
    rows.value = ['Earlier 1', 'Earlier 2', ...rows.value];
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(visible), before);
  });

  testWidgets('IME frames clip the transcript without laying it out again', (
    tester,
  ) async {
    final keyboard = ValueNotifier<KeyboardMotion>((
      animating: false,
      visible: false,
    ));
    addTearDown(keyboard.dispose);
    final height = ValueNotifier(400.0);
    addTearDown(height.dispose);
    const bottom = ValueKey('transcript bottom');
    const top = ValueKey('transcript reading line');
    var layouts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder(
            valueListenable: height,
            builder: (context, value, child) =>
                SizedBox(width: 320, height: value, child: child),
            child: TimelineViewport(
              keyboard: keyboard,
              topInset: 52,
              bottomUnderlay: 36,
              content: LayoutBuilder(
                builder: (context, size) {
                  layouts++;
                  return const Stack(
                    children: [
                      Align(
                        alignment: Alignment.topCenter,
                        child: SizedBox(key: top, width: 12, height: 12),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: SizedBox(key: bottom, width: 12, height: 12),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    expect(layouts, 1);
    keyboard.value = (animating: true, visible: true);
    final mask = tester.layers.whereType<ShaderMaskLayer>().single;
    final shader = mask.shader;
    for (final frameHeight in [380.0, 315.0, 260.0, 210.0]) {
      height.value = frameHeight;
      await tester.pump();
      expect(layouts, 1);
      expect(tester.getTopLeft(find.byKey(top)).dy, 0);
      expect(tester.getBottomLeft(find.byKey(bottom)).dy, 436);
      expect(tester.getSize(find.byType(TimelineViewport)).height, frameHeight);
      final viewport = tester.renderObject(find.byType(TimelineViewport));
      expect(viewport.paintBounds, Rect.fromLTRB(0, 52, 320, frameHeight + 36));
      expect(tester.layers.whereType<ShaderMaskLayer>().single, same(mask));
      expect(mask.shader, same(shader));
      expect(mask.maskRect, Rect.fromLTWH(0, frameHeight, 320, 36));
    }
    keyboard.value = (animating: false, visible: true);
    await tester.pump();
    expect(layouts, 2);
    expect(tester.getBottomLeft(find.byKey(bottom)).dy, 246);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a short DSH conversation moves only as the keyboard reaches it',
    (tester) async {
      final keyboard = ValueNotifier<KeyboardMotion>((
        animating: false,
        visible: false,
      ));
      final height = ValueNotifier(400.0);
      final pinned = ValueNotifier<MessageTailEnd?>(null);
      final count = ValueNotifier(0);
      addTearDown(keyboard.dispose);
      addTearDown(height.dispose);
      addTearDown(pinned.dispose);
      addTearDown(count.dispose);
      const last = ValueKey('short reply');
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: ValueListenableBuilder(
              valueListenable: height,
              builder: (context, value, child) =>
                  SizedBox(width: 320, height: value, child: child),
              child: TimelineViewport(
                keyboard: keyboard,
                tailEnd: pinned,
                bottomUnderlay: 70,
                content: ValueListenableBuilder(
                  valueListenable: count,
                  builder: (context, count, _) => MessageTimeline(
                    count: count,
                    turnStart: 0,
                    turnKey: 'short turn',
                    showNewTurn: false,
                    followSubmittedTail: true,
                    readingInset: 78,
                    bottomUnderlay: 70,
                    bottomGap: chatMessageBottomGap,
                    onTailEnd: (value) => pinned.value = value,
                    itemBuilder: (context, index) => SizedBox(
                      key: index == 1 ? last : null,
                      height: 90,
                      child: Text('Message $index'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      count.value = 2;
      await tester.pumpAndSettle();
      double replyBottom() => tester.getBottomLeft(find.byKey(last)).dy;
      final resting = replyBottom();
      final jump = find.bySemanticsLabel('跳到最新消息');
      expect(resting, 78 + 12 + 2 * 90);
      final positions = <double>[];
      final expected = <double>[];

      keyboard.value = (animating: true, visible: true);
      for (final frameHeight in [350.0, 310.0, 250.0, 200.0]) {
        height.value = frameHeight;
        await tester.pump();
        positions.add(replyBottom());
        expected.add(math.min(resting, frameHeight - chatMessageBottomGap));
        expect(jump, findsNothing);
      }
      keyboard.value = (animating: false, visible: true);
      await tester.pumpAndSettle();
      expect(replyBottom(), 174);

      keyboard.value = (animating: true, visible: true);
      for (final frameHeight in [200.0, 235.0, 290.0, 350.0, 400.0]) {
        height.value = frameHeight;
        await tester.pump();
        positions.add(replyBottom());
        expected.add(math.min(resting, frameHeight - chatMessageBottomGap));
        expect(jump, findsNothing);
      }
      keyboard.value = (animating: false, visible: false);
      await tester.pumpAndSettle();
      expect(replyBottom(), resting);
      expect(positions, expected);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'opening IME at the tail keeps the final row and hides the jump button',
    (tester) async {
      final keyboard = ValueNotifier<KeyboardMotion>((
        animating: false,
        visible: false,
      ));
      final height = ValueNotifier(400.0);
      final pinned = ValueNotifier<MessageTailEnd?>(null);
      var lastRowBuilds = 0;
      addTearDown(keyboard.dispose);
      addTearDown(height.dispose);
      addTearDown(pinned.dispose);
      const last = ValueKey('last row');
      final jump = find.bySemanticsLabel('跳到最新消息');
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: ValueListenableBuilder(
              valueListenable: height,
              builder: (context, value, child) =>
                  SizedBox(width: 320, height: value, child: child),
              child: TimelineViewport(
                keyboard: keyboard,
                tailEnd: pinned,
                bottomUnderlay: 70,
                content: MessageTimeline(
                  count: 24,
                  turnStart: 20,
                  turnKey: 'turn',
                  showNewTurn: false,
                  readingInset: 78,
                  bottomUnderlay: 70,
                  bottomGap: chatMessageBottomGap,
                  onTailEnd: (value) => pinned.value = value,
                  itemBuilder: (context, index) {
                    if (index == 23) lastRowBuilds++;
                    return SizedBox(
                      height: 85,
                      key: index == 23 ? last : null,
                      child: Text('Message ${index + 1}'),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(pinned.value, isNotNull);
      expect(jump, findsNothing);
      final restingBottom = tester.getBottomLeft(find.byKey(last)).dy;
      expect(height.value - restingBottom, 26);
      final buildsBeforeKeyboard = lastRowBuilds;
      expect(buildsBeforeKeyboard, greaterThan(0));
      await tester.pump();
      keyboard.value = (animating: true, visible: true);
      height.value = 300;
      await tester.pump();
      expect(tester.getBottomLeft(find.byKey(last)).dy, restingBottom - 100);
      expect(jump, findsNothing);
      keyboard.value = (animating: false, visible: true);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.byKey(last)).dy, restingBottom - 100);
      expect(jump, findsNothing);
      expect(lastRowBuilds, buildsBeforeKeyboard);

      final list = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      final scroll = list.controller!;
      scroll.jumpTo(scroll.offset - 140);
      await tester.pumpAndSettle();
      expect(pinned.value, isNull);
      expect(jump, findsOneWidget);
      final readingOffset = scroll.offset;
      keyboard.value = (animating: true, visible: false);
      height.value = 400;
      await tester.pump();
      keyboard.value = (animating: false, visible: false);
      await tester.pumpAndSettle();
      expect(scroll.offset, readingOffset);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
