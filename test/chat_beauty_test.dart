import 'dart:math' as math;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, debugOnProfilePaint, debugPrintLayouts;
import 'package:relink/chat_display.dart';
import 'package:relink/chat_mist.dart';
import 'package:relink/message_frame.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/beauty_settings.dart';
import 'package:relink/chat_beauty.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/composer.dart';
import 'package:relink/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class _Store extends PreviewStore {
  @override
  bool get canDictate => true;

  final values = <String, Object?>{};
  Completer<void>? saveGate;
  @override
  Future<void> save(Map<String, Object?> changed) async {
    if (saveGate case final gate?) await gate.future;
    values.addAll(changed);
  }
}

class _CountedTail extends BubbleTailClipper {
  const _CountedTail(super.user, this.onClip);
  final VoidCallback onClip;

  @override
  Path getClip(Size size) {
    onClip();
    return super.getClip(size);
  }
}

void main() {
  test('outline changes notify only the selected mode once', () {
    final store = _Store();
    final chat = ChatState(store);
    addTearDown(chat.dispose);
    var assistant = 0, companion = 0, beauty = 0;
    chat.beauty.addListener(() => beauty++);
    chat.displayFor(ReplyMode.assistant).addListener(() => assistant++);
    final display = chat.displayFor(ReplyMode.companion);
    display.addListener(() => companion++);
    for (var i = 0; i < 10; i++) {
      chat.setDisplay(
        display.value.copyWith(bubbleShape: BubbleShape.tail),
        mode: ReplyMode.companion,
      );
    }
    expect((assistant, companion, beauty), (0, 1, 0));
    chat.setDisplay(
      chat.display.value.copyWith(bubbleShape: BubbleShape.rounded),
    );
    expect((assistant, companion, beauty), (1, 1, 0));
    expect(display.value.bubbleShape, BubbleShape.tail);
  });

  testWidgets('painted default bubbles match the light and dark palettes', (
    tester,
  ) async {
    const key = ValueKey('default-bubble-samples');
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: RepaintBoundary(
              key: key,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final user in [true, false])
                    MessageFrame(
                      display: ChatDisplay.companionDefault,
                      role: previewRole,
                      user: user,
                      companion: true,
                      body: Builder(
                        builder: (context) => Text(
                          user ? 'mine' : 'theirs',
                          style: messageTextStyle(
                            context,
                            ChatDisplay.companionDefault,
                            user: user,
                            companion: true,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(key),
      );
      final pixels = (await tester.runAsync(() async {
        final image = boundary.toImageSync();
        try {
          return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        } finally {
          image.dispose();
        }
      }))!;
      final boxes = find.byKey(const ValueKey('message-bubble-content'));
      for (final user in [true, false]) {
        final area = tester.getRect(user ? boxes.first : boxes.last);
        final point = boundary.globalToLocal(
          area.topCenter + const Offset(0, 4),
        );
        final pixel = pixels.getUint32(
          (point.dy.floor() * boundary.size.width.round() + point.dx.floor()) *
              4,
        );
        expect(
          pixel,
          user
              ? (dark ? 0x006feeff : 0xdcebffff)
              : (dark ? 0x1c1d22ff : 0xf3f5f8ff),
        );
        final text = tester.widget<Text>(find.text(user ? 'mine' : 'theirs'));
        expect(
          text.style!.color!.toARGB32(),
          user
              ? (dark ? 0xfff5f5f7 : 0xff11141c)
              : (dark ? 0xfff5f5f7 : 0xff111112),
        );
      }
    }
  });

  testWidgets(
    'bubble ink is saved per side and theme without changing other styles',
    (tester) async {
      tester.view.physicalSize = const Size(360, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _Store();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      Future<void> show(bool dark) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: dark ? ThemeData.dark() : ThemeData.light(),
              home: BeautySettings(chat: chat),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> choose(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await show(false);
      await choose(find.text('气泡'));
      const mine = BeautyPart.userBubble, theirs = BeautyPart.replyBubble;
      final reply = chat.beauty.style(theirs);
      var changes = 0;
      chat.beauty.addListener(() => changes++);
      for (var i = 0; i < 3; i++) {
        await choose(find.bySemanticsLabel('文字颜色·紫色'));
      }
      expect(changes, 1);
      expect(chat.beauty.style(theirs), same(reply));
      expect(
        tester.widget<Text>(find.text('今天心情不错')).style!.color,
        BubbleInk.purple.color,
      );
      await choose(find.bySemanticsLabel('丁香'));
      expect(chat.beauty.style(mine).inks.light, BubbleInk.purple);
      await choose(find.text('TA'));
      await choose(find.bySemanticsLabel('文字颜色·蓝色'));
      await show(true);
      await choose(find.bySemanticsLabel('文字颜色·白色'));
      final reload = ChatBeauty(
        null,
        store.values['beautySelection'] as String,
        store.save,
      );
      addTearDown(reload.dispose);
      expect(reload.style(theirs).inks, (
        light: BubbleInk.blue,
        dark: BubbleInk.white,
      ));
      expect(reload.style(mine).inks, (light: BubbleInk.purple, dark: null));
      await choose(find.text('自动'));
      expect(chat.beauty.style(theirs).inks, (
        light: BubbleInk.blue,
        dark: null,
      ));
    },
  );

  testWidgets('assistant default and rounded outlines apply on both sides', (
    tester,
  ) async {
    for (final shape in BubbleShape.assistantOptions) {
      const style = BeautyStyle('');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatBeautyScope(
              styles: {
                BeautyPart.replyBubble: style,
                BeautyPart.userBubble: style,
              },
              child: Column(
                children: [
                  for (final user in [true, false])
                    MessageFrame(
                      display: ChatDisplay(bubbleShape: shape),
                      role: previewRole,
                      user: user,
                      body: const Text('Hello'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is ClipPath && w.clipper is BubbleTailClipper,
        ),
        findsNothing,
      );
      final boxes = find.byKey(const ValueKey('message-bubble-content'));
      for (final i in [0, 1]) {
        final shell = find
            .ancestor(of: boxes.at(i), matching: find.byType(Material))
            .first;
        expect(
          tester.widget<Material>(shell).borderRadius,
          shape == BubbleShape.rounded
              ? BorderRadius.circular(18)
              : BorderRadius.only(
                  topLeft: Radius.circular(i == 0 ? 18 : 6),
                  topRight: Radius.circular(i == 0 ? 6 : 18),
                  bottomLeft: const Radius.circular(18),
                  bottomRight: const Radius.circular(18),
                ),
        );
        expect(
          tester.widget<Padding>(boxes.at(i)).padding,
          EdgeInsets.symmetric(horizontal: 15, vertical: i == 0 ? 10 : 12),
        );
      }
    }
  });

  testWidgets(
    'single-line bubbles align to the avatar top and retain designed padding',
    (tester) async {
      for (final shape in BubbleShape.companionOptions) {
        const style = BeautyStyle('');
        for (final display in [
          ChatDisplay.companionDefault.copyWith(showAvatars: true),
          const ChatDisplay(
            social: true,
            showAvatars: true,
            avatarSize: 52,
            fontSize: 13,
            lineHeight: 1.2,
          ),
          const ChatDisplay(
            social: true,
            showAvatars: true,
            avatarSize: 28,
            fontSize: 20,
            lineHeight: 2.2,
          ),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ChatBeautyScope(
                  styles: {
                    BeautyPart.replyBubble: style,
                    BeautyPart.userBubble: style,
                  },
                  child: Column(
                    children: [
                      for (final user in [false, true])
                        MessageFrame(
                          display: display.copyWith(bubbleShape: shape),
                          role: previewRole,
                          user: user,
                          companion: true,
                          body: Builder(
                            builder: (context) => Text(
                              user ? '给我发个红包' : '那现在怎么办',
                              style: messageTextStyle(
                                context,
                                display,
                                companion: true,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          final boxes = find.byKey(const ValueKey('message-bubble-content'));
          for (final i in [0, 1]) {
            final rect = tester.getRect(boxes.at(i));
            final avatar = tester.getRect(find.byType(BeautyAvatar).at(i));
            expect(rect.top, avatar.top);
            final gap = i == 0
                ? rect.left - avatar.right
                : avatar.left - rect.right;
            expect(gap, shape == BubbleShape.tail ? 6 : 8);
            final text = find.descendant(
              of: boxes.at(i),
              matching: find.byType(Text),
            );
            expect(tester.getCenter(text).dy, closeTo(rect.center.dy, .01));
            if (shape != BubbleShape.tail) {
              expect(
                rect.height,
                closeTo(
                  math.max(
                    display.avatarSize,
                    tester.getSize(text).height + (i == 0 ? 23.5 : 22),
                  ),
                  .01,
                ),
              );
              continue;
            }
            final clip = tester.widget<ClipPath>(
              find
                  .byWidgetPredicate(
                    (w) => w is ClipPath && w.clipper is BubbleTailClipper,
                  )
                  .at(i),
            );
            final path = clip.clipper!.getClip(rect.size);
            final x = i == 0 ? 1.0 : rect.width - 1;
            expect(path.contains(Offset(x, rect.height / 2)), isTrue);
            for (double y = .25; y < rect.height / 2; y += .5) {
              expect(
                path.contains(Offset(x, y)),
                path.contains(Offset(x, rect.height - y)),
              );
            }
          }
        }
      }
    },
  );

  testWidgets('bubble tail reuses its path until size or side changes', (
    tester,
  ) async {
    var calls = 0;
    Future<void> paint(int alpha, {bool user = false, double height = 46}) =>
        tester.pumpWidget(
          Center(
            child: ClipPath(
              clipper: _CountedTail(user, () => calls++),
              child: ColoredBox(
                color: Color.fromARGB(alpha, 120, 120, 120),
                child: SizedBox(width: 152, height: height),
              ),
            ),
          ),
        );
    await paint(255);
    expect(calls, 1);
    for (var i = 1; i <= 12; i++) {
      await paint(255 - i);
    }
    expect(calls, 1);
    await paint(243, user: true);
    expect(calls, 2);
    await paint(243, user: true, height: 82);
    expect(calls, 3);
  });

  testWidgets(
    'bubble tails have one continuous translucent edge on both sides',
    (tester) async {
      const key = ValueKey('tail-samples');
      const style = BeautyStyle('', opacity: .65);
      for (final mist in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: const Color(0xff17232f),
                  child: WallpaperMist(
                    active: mist,
                    child: const ChatBeautyScope(
                      styles: {
                        BeautyPart.replyBubble: style,
                        BeautyPart.userBubble: style,
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MessageFrame(
                            display: ChatDisplay(
                              social: true,
                              bubbleShape: BubbleShape.tail,
                            ),
                            role: previewRole,
                            user: false,
                            companion: true,
                            body: SizedBox(width: 110, height: 62),
                          ),
                          MessageFrame(
                            display: ChatDisplay(
                              social: true,
                              bubbleShape: BubbleShape.tail,
                            ),
                            role: previewRole,
                            user: true,
                            companion: true,
                            body: SizedBox(width: 110, height: 24),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        final pixels = (await tester.runAsync(() async {
          final image = boundary.toImageSync();
          try {
            return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          } finally {
            image.dispose();
          }
        }))!;
        final clips = find.byWidgetPredicate(
          (w) => w is ClipPath && w.clipper is BubbleTailClipper,
        );
        expect(clips, findsNWidgets(2));
        for (final user in [false, true]) {
          final rect = tester.getRect(user ? clips.last : clips.first);
          int pixel(int x, int y) {
            final dx = user
                ? rect.right.round() - x - 1
                : rect.left.round() + x;
            final dy = rect.top.round() + y;
            return pixels.getUint32(
              (dy * boundary.size.width.round() + dx) * 4,
            );
          }

          expect(pixel(2, 8), 0x17232fff);
          expect(pixel(2, 32), 0x17232fff);
          const center = 19;
          expect(pixel(2, center) >> 24, greaterThan(90));
          for (int x = 3; x <= 11; x++) {
            for (final shift in [24, 16, 8]) {
              int channel(int dx) => (pixel(dx, center) >> shift) & 255;
              expect(
                (channel(x) - channel(x - 1)).abs(),
                0,
                reason: 'user=$user mist=$mist x=$x',
              );
            }
          }
        }
      }
    },
  );

  testWidgets(
    'one beauty pack provides multiple styles and removes only its own choices',
    (tester) async {
      await tester.runAsync(() async {
        final package = BeautyPack.parse(
          File('examples/beauty/moonlit.relink-theme.json').readAsStringSync(),
        );
        final stored = <String, Object?>{};
        final beauty = ChatBeauty(
          null,
          null,
          (changes) async => stored.addAll(changes),
        );
        await beauty.importPack(package);
        await beauty.select(package.presets['月光信笺']!);
        expect(
          beauty.styles(BeautyPart.composer)['relink-moonlit/float']?.radius,
          26,
        );
        expect(beauty.style(BeautyPart.composer).radius, 26);
        expect(beauty.style(BeautyPart.frame).image, isNotNull);
        expect(beauty.style(BeautyPart.replyBubble).name, '晨雾');
        await beauty.select({BeautyPart.userBubble: 'mist'});
        await beauty.adjustBubble(BeautyPart.userBubble, (
          inks: automaticInks,
          hue: 182,
          light: .6,
          opacity: .7,
        ));
        expect(stored['beautySelection'], isNot(contains('bubbleShape')));
        final restored = ChatBeauty(
          stored['beautyPacks'] as String?,
          stored['beautySelection'] as String?,
          (changes) async => stored.addAll(changes),
        );
        expect(restored.selected(BeautyPart.composer), 'relink-moonlit/dock');
        expect(restored.style(BeautyPart.userBubble).opacity, .7);
        final bad = jsonDecode(package.source) as Map;
        bad['themes'] = {
          'invalid': {'frame': 'missing'},
        };
        expect(() => BeautyPack.parse(jsonEncode(bad)), throwsFormatException);
        await restored.remove(restored.packs.single);
        expect(restored.selected(BeautyPart.composer), '');
        expect(restored.selected(BeautyPart.frame), '');
        expect(restored.selected(BeautyPart.userBubble), 'mist');
        beauty.dispose();
        restored.dispose();
      });
    },
  );

  testWidgets(
    'settings opens beauty and previews the current default composer',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _Store();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      chat.setDisplay(
        ChatDisplay.companionDefault.copyWith(bubbleShape: BubbleShape.tail),
        mode: ReplyMode.companion,
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: SettingsPage(chat: chat, version: 'test'),
          ),
        ),
      );
      expect(find.text('自定义'), findsNothing);
      expect(find.text('默认'), findsNothing);
      await tester.tap(find.text('美化'));
      await tester.pumpAndSettle();
      expect(find.byType(BeautySettings), findsOneWidget);
      final tabInk = tester.widget<InkWell>(
        find
            .ancestor(of: find.text('输入框'), matching: find.byType(InkWell))
            .first,
      );
      expect(tabInk.splashFactory, NoSplash.splashFactory);
      for (final state in [
        WidgetState.pressed,
        WidgetState.hovered,
        WidgetState.focused,
      ]) {
        expect(tabInk.overlayColor?.resolve({state}), Colors.transparent);
      }

      final preview = find.byKey(const ValueKey('beauty-chat-preview'));
      final previewBounds = tester.getRect(preview);
      void checkSamples(int count) {
        final bars = find.byType(ComposerInputSurface);
        expect(bars, findsNWidgets(count));
        expect(find.byType(EditableText), findsNothing);
        expect(find.byTooltip('预览展开输入框'), findsNothing);
        expect(find.text('AI'), findsNothing);
        for (var i = 0; i < count; i++) {
          Finder inside(Finder f) =>
              find.descendant(of: bars.at(i), matching: f);
          final surface = inside(find.byType(MistSurface));
          expect(tester.widget<MistSurface>(surface).radius, 26);
          expect(tester.getSize(surface).height, 52);
          final plus = inside(
            find.byKey(const ValueKey('beauty-composer-plus')),
          );
          final voice = inside(
            find.byKey(const ValueKey('beauty-composer-voice')),
          );
          final text = inside(find.text('发消息…'));
          expect(
            tester.getCenter(plus).dx,
            lessThan(tester.getTopLeft(text).dx),
          );
          expect(
            tester.getCenter(voice).dx,
            greaterThan(tester.getTopRight(text).dx),
          );
        }
      }

      checkSamples(4);
      expect(previewBounds.height, 248);
      expect(
        previewBounds.bottom,
        lessThan(tester.getTopLeft(find.text('气泡')).dy),
      );
      expect(find.text('装扮插件'), findsNothing);
      expect(find.text('已接入 0 套'), findsNothing);
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();
      expect(find.text('气泡图片'), findsOneWidget);
      expect(find.text('头像挂件'), findsOneWidget);
      expect(find.text('美化包'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(ListTile), findsNWidgets(3));
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('头像框'));
      await tester.pumpAndSettle();
      expect(find.text('导入美化包'), findsNothing);
      await tester.tap(find.text('气泡'));
      await tester.pumpAndSettle();
      final opacity = find.byType(Slider);
      final originalOpacity = tester.element(opacity);
      final lavender = find.bySemanticsLabel('丁香');
      final gate = store.saveGate = Completer<void>();
      await tester.tap(lavender);
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.widget<Slider>(opacity).onChanged, isNotNull);
      expect(tester.element(opacity), same(originalOpacity));
      expect(tester.widget<Slider>(opacity).value, 1);
      store.saveGate = null;
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.element(opacity), same(originalOpacity));
      expect(chat.beauty.selected(BeautyPart.userBubble), 'lilac');
      expect(tester.widget<Slider>(opacity).value, 1);
      final swatchDecorations = tester
          .widgetList<DecoratedBox>(
            find.descendant(of: lavender, matching: find.byType(DecoratedBox)),
          )
          .map((widget) => widget.decoration)
          .whereType<BoxDecoration>();
      expect(
        swatchDecorations.where(
          (decoration) =>
              decoration.shape == BoxShape.circle && decoration.border != null,
        ),
        hasLength(2),
      );

      await tester.tap(find.bySemanticsLabel('颜色微调'));
      await tester.pumpAndSettle();
      final sliders = find.byType(Slider);
      expect(sliders, findsNWidgets(3));
      for (final (index, label) in ['色相', '明暗', '不透明度'].indexed) {
        expect(
          tester.getBottomLeft(find.text(label)).dy,
          lessThan(tester.getTopLeft(sliders.at(index)).dy),
        );
        expect(
          tester.getSize(sliders.at(index)).width,
          tester.getSize(sliders.first).width,
        );
      }
      await tester.tap(find.bySemanticsLabel('颜色微调'));
      await tester.pumpAndSettle();

      final sample = find.descendant(
        of: preview,
        matching: find.byType(ComposerInputSurface),
      );
      final element = tester.element(sample);
      final render = tester.renderObject(sample);
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts;
      final log = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (item, _) {
        if (identical(item, element)) builds++;
      };
      debugOnProfilePaint = (item) {
        if (identical(item, render)) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(render.toStringShort()))
          layouts++;
      };
      try {
        for (final alpha in [.9, .8, .7, 1.0]) {
          tester.widget<Slider>(opacity).onChanged!(alpha);
          await tester.pump();
          expect(tester.widget<Slider>(opacity).value, closeTo(alpha, .01));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = log;
      }
      expect([builds, layouts, paints], [0, 0, 0]);

      expect(find.text('气泡轮廓'), findsNothing);
      expect(find.text('带尖角'), findsNothing);
      expect(find.text('小圆角'), findsNothing);
      expect(tester.getRect(preview), previewBounds);
      await tester.tap(find.text('雾蓝清风'));
      await tester.pumpAndSettle();
      expect(
        chat.displayFor(ReplyMode.companion).value.bubbleShape,
        BubbleShape.tail,
      );
      expect(
        find.descendant(
          of: preview,
          matching: find.byWidgetPredicate(
            (w) => w is ClipPath && w.clipper is BubbleTailClipper,
          ),
        ),
        findsNWidgets(2),
      );
      await tester.tap(find.text('输入框'));
      await tester.pumpAndSettle();
      expect(find.text('贴底'), findsNothing);
      expect(find.text('微雾'), findsNothing);
      expect(find.text('默认'), findsOneWidget);
      checkSamples(2);
      expect(find.text('展开工具栏'), findsNothing);
      expect(find.text('语音输入按钮'), findsNothing);
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(find.byType(Composer), findsOneWidget);
      final editor = find.byType(EditableText);
      final surface = find.byKey(const ValueKey('composer-input'));
      expect(tester.widget<MistSurface>(surface).radius, 26);
      expect(tester.getSize(surface).height, 52);
      await tester.enterText(editor, '在这里试试输入');
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(editor).controller.text, '在这里试试输入');
    },
  );

  testWidgets(
    'changing composer colors preserves the mounted editor, focus and selection',
    (tester) async {
      final chat = ChatState(_Store());
      final focus = FocusNode();
      final draft = TextEditingController(text: '一份草稿');
      final look = ValueNotifier(BeautyStyle.standard);
      addTearDown(chat.dispose);
      addTearDown(focus.dispose);
      addTearDown(draft.dispose);
      addTearDown(look.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: look,
              builder: (_, style, child) => ChatBeautyScope(
                styles: {BeautyPart.composer: style},
                child: child!,
              ),
              child: Composer(
                draft: draft,
                focus: focus,
                chat: chat,
                generatingHere: false,
                busy: false,
                availableTextHeight: 180,
              ),
            ),
          ),
        ),
      );
      addTearDown(tester.view.resetViewInsets);
      final editor = find.byType(EditableText);
      final element = tester.element(editor);
      focus.requestFocus();
      draft.selection = const TextSelection(baseOffset: 1, extentOffset: 3);
      await tester.pumpAndSettle();
      look.value = const BeautyStyle(
        '自定义配色',
        surface: (light: Colors.white, dark: Colors.black),
      );
      await tester.pumpAndSettle();
      for (final bottom in [80.0, 160.0, 240.0, 240.0, 120.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump();
        expect(tester.element(editor), same(element));
      }
      expect(tester.element(editor), same(element));
      expect(focus.hasFocus, isTrue);
      expect(
        draft.selection,
        const TextSelection(baseOffset: 1, extentOffset: 3),
      );
    },
  );
}
