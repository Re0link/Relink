import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:relink/chat_background.dart';
import 'package:relink/chat_background_store.dart';
import 'package:relink/chat_beauty.dart';
import 'package:relink/chat_conversation_body.dart' show chatComposerUnderlay;
import 'package:relink/chat_mist.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/composer.dart' show Composer, keyboardChannel;
import 'package:relink/controls.dart' show RpIcon, accent;
import 'package:relink/main.dart';
import 'package:relink/message_frame.dart';
import 'package:relink/role_photo.dart';
import 'package:relink/user_profile.dart';
import 'package:relink/role_catalog.dart' show ChatRole;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, debugPrint;
import 'package:flutter/rendering.dart'
    show
        RenderBox,
        RenderRepaintBoundary,
        debugOnProfilePaint,
        debugPrintLayouts;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGNUXfuSgRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBSnAHjZZ476wAAAABJRU5ErkJggg==',
);

final _blackWallpaper = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAACAAAABACAIAAAD07OL5AAAAHUlEQVR42u3BMQEAAADCoPVP7W0HoAAAAAAAAN4AGEAAAZmW8/MAAAAASUVORK5CYII=',
);
final _orangeWallpaper = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAACAAAABACAIAAAD07OL5AAAANUlEQVR42u3NMQEAMAgAIF1IK5nZbyX0gwLkdMWlF8cEAoFAIBAIBAKBQCAQCAQCgUAgEGz7raUCVnuvA58AAAAASUVORK5CYII=',
);
final _mixedWallpaper = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAACAAAABACAIAAAD07OL5AAAANElEQVR42u3PQREAMAgEMYp/z1cV8CFrILNVkiTpRC/JKNDTBwAAAAAAAAAAAAAAAAAWgQ+B+wNTPRruRwAAAABJRU5ErkJggg==',
);

class _BackgroundPreviewStore extends PreviewStore {
  const _BackgroundPreviewStore();

  @override
  Future<void> save(Map<String, Object?> changed) async {}
}

class _TrackedBackgroundLibrary extends ChatBackgroundLibrary {
  _TrackedBackgroundLibrary({required super.directory});

  int saves = 0;

  @override
  Future<void> save() async {
    saves++;
  }
}

class _CropLibrary extends ChatBackgroundLibrary {
  final uploads = <Uint8List>[];
  @override
  Future<Directory> load() async => Directory.systemTemp;
  @override
  Future<void> add(
    String scope,
    List<Uint8List> files, {
    int shade = 0,
    int blur = 0,
  }) async {
    uploads.add(files.single);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('default wallpaper bubbles are 90% opaque on both sides and themes', () {
    for (final dark in [false, true]) {
      for (final user in [false, true]) {
        expect(
          defaultBubbleFill(dark, user, wallpaper: true).a,
          closeTo(.90, .002),
        );
      }
    }
  });

  test('deletion removes the actual file and every saved selection', () async {
    final root = await Directory.systemTemp.createTemp('relink-wallpaper-');
    addTearDown(() => root.delete(recursive: true));
    final library = ChatBackgroundLibrary(directory: () async => root);
    const message = 'message:chat:a';
    const project = 'work:folder-b';
    const other = 'message:chat:c';
    await library.add(message, [_png, _png]);
    final [deleted, retained] = library.gallery.value;
    expect(await deleted.file.exists(), isTrue);
    expect(await retained.file.exists(), isTrue);
    final look = (source: deleted.id, shade: 85, blur: 24);
    library.preview(project, look);
    library.preview(other, (source: retained.id, shade: 7, blur: 1));
    await library.save();
    library.dispose();

    final reopened = ChatBackgroundLibrary(directory: () async => root);
    await reopened.load();
    expect(reopened.lookOf(project).value, look);
    expect(reopened.lookOf(message).value.source, deleted.id);
    await reopened.delete(reopened.image(deleted.id)!);
    expect(await deleted.file.exists(), isFalse);
    expect(await retained.file.readAsBytes(), _png);
    expect(reopened.lookOf(message).value, pureChatBackground);
    expect(reopened.lookOf(project).value, pureChatBackground);
    expect(reopened.image(deleted.id), isNull);
    reopened.dispose();

    final afterRestart = ChatBackgroundLibrary(directory: () async => root);
    addTearDown(afterRestart.dispose);
    await afterRestart.load();
    expect(afterRestart.gallery.value.map((image) => image.id), [retained.id]);
    expect(afterRestart.lookOf(message).value, pureChatBackground);
    expect(afterRestart.lookOf(project).value, pureChatBackground);
    expect(afterRestart.lookOf(other).value, (
      source: retained.id,
      shade: 7,
      blur: 1,
    ));
    expect(
      await File.fromUri(root.uri.resolve('settings.json')).readAsString(),
      isNot(contains(deleted.id)),
    );
  });

  testWidgets(
    'new and saved conversations reuse the wallpaper for their role',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('relink-role-wallpaper-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      const old = 'message:chat:older';
      const otherScope = 'message:role:另一个角色';
      final (chat, backgrounds, selected) = (await tester.runAsync(() async {
        final seed = ChatBackgroundLibrary(directory: () async => root);
        await seed.add(old, [_blackWallpaper]);
        await seed.add(otherScope, [_orangeWallpaper]);
        final selected = seed.lookOf(old).value;
        seed.dispose();
        final backgrounds = ChatBackgroundLibrary(directory: () async => root);
        final chat = ChatState(
          const _BackgroundPreviewStore(),
          saved: const {'open': 'recent'},
          chats: const [
            Conversation('recent', '小测', []),
            Conversation('older', '小测', []),
          ],
          backgrounds: backgrounds,
        );
        await backgrounds.load();
        await backgrounds.save();
        final file = File.fromUri(root.uri.resolve('settings.json'));
        final data =
            jsonDecode(await file.readAsString()) as Map<String, Object?>;
        expect(data.keys, unorderedEquals(['message:role:小测', otherScope]));
        return (chat, backgrounds, selected);
      }))!;
      addTearDown(chat.dispose);
      final scope = chat.chatBackgroundScope('小测');
      final look = backgrounds.lookOf(scope);
      var changes = 0;
      look.addListener(() => changes++);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final imageContext = tester.element(find.byType(SizedBox).last);
      await tester.runAsync(() async {
        for (final image in backgrounds.gallery.value) {
          await precacheImage(image.image, imageContext);
          await precacheImage(
            ResizeImage(
              image.image,
              width: 96,
              height: 128,
              policy: ResizeImagePolicy.fit,
            ),
            imageContext,
          );
        }
      });
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      ChatBackground active() =>
          tester.widget<ChatBackground>(find.byType(ChatBackground));
      expect(active().scope, scope);
      expect(look.value, selected);

      chat.newConversation('小测');
      await tester.pump();
      expect(chat.current, isNull);
      expect(active().scope, scope);
      expect(chat.send('新会话第一条'), isTrue);
      await tester.pump();
      expect(chat.current!.id, isNot('recent'));
      expect(active().scope, scope);
      chat.stop();
      expect(active().library.lookOf(scope), same(look));
      expect(changes, 0);

      chat.newConversation('另一个角色');
      await tester.pump();
      expect(active().scope, otherScope);
      expect(
        backgrounds.lookOf(otherScope).value.source,
        isNot(selected.source),
      );

      chat.open('older');
      await tester.pump();
      expect(active().scope, scope);
      expect(look.value, selected);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('one timestamp color follows the wallpaper through scrolling', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 850);
    addTearDown(tester.view.reset);
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('relink-wallpaper-time-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    final backgrounds = ChatBackgroundLibrary(directory: () async => root);
    const scope = 'message:role:小测';
    final [black, orange, mixed] = (await tester.runAsync(() async {
      await backgrounds.add(scope, [
        _blackWallpaper,
        _orangeWallpaper,
        _mixedWallpaper,
      ]);
      return backgrounds.gallery.value;
    }))!;
    final start = DateTime(2026, 12, 10, 11);
    final chat = ChatState(
      const _BackgroundPreviewStore(),
      saved: const {'open': 'timeline', 'theme': 'Light'},
      chats: [
        Conversation('timeline', '小测', [
          for (var index = 0; index < 30; index++)
            Message(
              'row-$index',
              'Timeline row $index',
              user: index.isEven,
              sentAt: start.add(Duration(minutes: index * 6)),
            ),
        ]),
      ],
      backgrounds: backgrounds,
    );
    addTearDown(chat.dispose);
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final anchors = find.byKey(const ValueKey('message-time-anchor'));
    List<Text> timestamps() => tester.widgetList<Text>(anchors).toList();
    bool matchesInk(Text text, Color color) =>
        text.style?.color == color &&
        (text.style?.shadows?.isEmpty ?? true) &&
        text.style?.foreground == null;
    Future<void> expectInk(Color color) async {
      for (var i = 0; i < 60; i++) {
        final labels = timestamps();
        if (labels.length >= 2 &&
            labels.every((text) => matchesInk(text, color))) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(timestamps().length, greaterThanOrEqualTo(2));
      expect(
        timestamps(),
        everyElement(predicate<Text>((text) => matchesInk(text, color))),
      );
    }

    void select(ChatBackgroundImage image, {int shade = 0, int blur = 0}) {
      backgrounds.preview(scope, (source: image.id, shade: shade, blur: blur));
    }

    const inkDark = Color(0xff141416);
    await expectInk(Colors.white);
    select(black, shade: 68);
    await expectInk(inkDark);
    final stableShadeLabels = timestamps();
    select(black, shade: 67);
    await tester.pumpAndSettle();
    expect(timestamps(), stableShadeLabels);
    select(orange);
    await tester.pump();
    await expectInk(inkDark);
    select(mixed);
    await tester.pump();
    await expectInk(inkDark);

    final timeline = find.byType(CustomScrollView).first;
    final before = tester.widget<CustomScrollView>(timeline);
    final scroll = before.controller!;
    final position = scroll.position;
    final previousLabels = {for (final text in timestamps()) text.data: text};
    scroll.jumpTo(position.pixels - 100);
    await tester.pump();
    final shared = timestamps().where(
      (text) => previousLabels.containsKey(text.data),
    );
    expect(shared, isNotEmpty);
    for (final text in shared) {
      expect(text, same(previousLabels[text.data]));
    }
    scroll.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.widget<CustomScrollView>(timeline), same(before));
    expect(
      timestamps().where((text) => !previousLabels.containsKey(text.data)),
      isNotEmpty,
    );
    await expectInk(inkDark);
    final stableBlurLabels = timestamps();
    select(mixed, blur: 14);
    await tester.pumpAndSettle();
    await expectInk(inkDark);
    expect(timestamps(), stableBlurLabels);

    chat.setAppearance(Appearance.dark);
    select(orange, shade: 68);
    await tester.pumpAndSettle();
    await expectInk(Colors.white);
    backgrounds.preview(scope, pureChatBackground);
    await tester.pumpAndSettle();
    await expectInk(const Color(0xff98989f));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'scrolling bubbles show wallpaper tint without filters or extra textures',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final messenger = tester.binding.defaultBinaryMessenger;
      final keyboard = MethodChannel(keyboardChannel.name);
      messenger.setMockMethodCallHandler(keyboard, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(keyboard, null));
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 850);
      addTearDown(tester.view.reset);
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('relink-wallpaper-scroll-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final backgrounds = ChatBackgroundLibrary(directory: () async => root);
      const scope = 'message:role:小测';
      final bytes = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        // Fine stripes stay visible through translucent unfiltered fills.
        for (final top in [0.0, 425.0]) {
          final base = top == 0 ? 0xff00ff00 : 0xff0000ff;
          canvas.drawRect(
            Rect.fromLTWH(0, top, 400, 425),
            Paint()..color = Color(base),
          );
          final stripe = Paint()..color = Color(base | 0xff0000);
          for (var x = 0.0; x < 400; x += 12) {
            canvas.drawRect(Rect.fromLTWH(x, top, 6, 425), stripe);
          }
        }
        final picture = recorder.endRecording();
        final image = await picture.toImage(400, 850);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        image.dispose();
        picture.dispose();
        return png.buffer.asUint8List();
      }))!;
      await tester.runAsync(() => backgrounds.add(scope, [bytes]));
      final chat = ChatState(
        const _BackgroundPreviewStore(),
        saved: {
          'open': 'scroll',
          'theme': 'Light',
          'chatDisplay': const ChatDisplay(names: true).encode(),
        },
        chats: [
          Conversation('scroll', '小测', [
            for (var i = 0; i < 48; i++)
              Message(
                'message-$i',
                '测试壁纸下的第 $i 条气泡',
                user: i.isEven && i <= 44,
              ),
          ]),
        ],
        backgrounds: backgrounds,
      );
      addTearDown(chat.dispose);
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      const screen = ValueKey('wallpaper-scroll-screen');
      await tester.pumpWidget(
        RepaintBoundary(
          key: screen,
          child: RelinkApp(chat: chat, version: 'test'),
        ),
      );
      await tester.pumpAndSettle();
      final artwork = find.descendant(
        of: find.byType(ChatBackground),
        matching: find.byType(RawImage),
      );
      for (
        var frame = 0;
        frame < 60 && tester.widget<RawImage>(artwork).image == null;
        frame++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.widget<RawImage>(artwork).image, isNotNull);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(screen),
      );
      final bubbles = find.descendant(
        of: find.byType(MessageFrame),
        matching: find.byKey(const ValueKey('message-bubble-content')),
      );
      for (final name in [UserProfile.defaultDisplayName, '小测']) {
        final captions = find.descendant(
          of: find.byType(MessageFrame),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.data == name &&
                w.overflow == TextOverflow.ellipsis,
          ),
        );
        expect(captions, findsWidgets, reason: name);
        for (final caption in tester.widgetList<Text>(captions)) {
          expect(caption.style?.color, const Color(0xff0d0d0d));
        }
      }
      final actions = find.byType(MessageReplyActions);
      expect(actions, findsWidgets);
      expect(
        find.descendant(
          of: actions,
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).borderRadius != null,
          ),
        ),
        findsNothing,
      );
      for (final label in ['复制回复', '重新生成']) {
        final button = find.bySemanticsLabel(label).last;
        final icon = find.descendant(of: button, matching: find.byType(RpIcon));
        expect(tester.widget<RpIcon>(icon).color, const Color(0xff0d0d0d));
        expect(tester.getSize(button), const Size.square(34));
      }

      final wallpaperCopies = find.descendant(
        of: find.byType(MessageFrame),
        matching: find.byType(CompositedTransformFollower),
      );
      Future<void> checkTint() async {
        expect(find.byType(BackdropFilter), findsNothing);
        expect(wallpaperCopies, findsNothing);
        final areas = <(Rect, bool)>[];
        for (final element in tester.elementList(bubbles)) {
          final render = element.renderObject! as RenderBox;
          final area = render.localToGlobal(Offset.zero) & render.size;
          if (area.top > 166 && area.bottom < 744) {
            final frame = element
                .findAncestorWidgetOfExactType<MessageFrame>()!;
            areas.add((area, frame.user));
          }
        }
        expect(areas.length, greaterThanOrEqualTo(2));
        final pixels = (await tester.runAsync(() async {
          final frame = boundary.toImageSync();
          try {
            return await frame.toByteData(format: ui.ImageByteFormat.rawRgba);
          } finally {
            frame.dispose();
          }
        }))!;
        int contrast(int x, int y) {
          final samples = [
            for (var dx = 0; dx < 36; dx++)
              pixels.getUint8(4 * (400 * y + x + dx)),
          ]..sort();
          return samples.last - samples.first;
        }

        expect(contrast(0, 322), greaterThan(180));
        for (final (area, user) in areas) {
          final y = area.top.round() + 5;
          if ((y - 425).abs() > 35) {
            final offset = 4 * (400 * y + area.center.dx.round());
            final expected = Color.alphaBlend(
              defaultBubbleFill(false, user, wallpaper: true),
              Color(y < 425 ? 0xff00ff00 : 0xff0000ff),
            );
            expect(pixels.getUint8(offset + 1), closeTo(expected.g * 255, 1));
            expect(pixels.getUint8(offset + 2), closeTo(expected.b * 255, 1));
          }
          expect(
            contrast(area.center.dx.round() - 18, area.top.round() + 5),
            inInclusiveRange(23, 27),
            reason: 'top of bubble $area',
          );
        }
      }

      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      scroll.jumpTo(scroll.position.pixels - 600);
      await tester.pumpAndSettle();
      await checkTint();
      final drag = await tester.startGesture(const Offset(180, 360));
      for (final dy in [65.0, 96.0, 112.0, -82.0, -94.0]) {
        await drag.moveBy(Offset(0, dy));
        await tester.pump(const Duration(milliseconds: 16));
        await checkTint();
      }
      await drag.up();
      await tester.pumpAndSettle();
      await checkTint();

      for (final leading in [true, false]) {
        final sign = leading ? 1.0 : -1.0;
        scroll.jumpTo(
          leading
              ? scroll.position.minScrollExtent
              : scroll.position.maxScrollExtent,
        );
        await tester.pumpAndSettle();
        await checkTint();
        final pull = await tester.startGesture(const Offset(180, 380));
        await pull.moveBy(Offset(0, 50 * sign));
        await tester.pump();
        final visible = tester.elementList(bubbles).where((e) {
          final box = e.renderObject! as RenderBox;
          final top = box.localToGlobal(Offset.zero).dy;
          return top > 120 && top + box.size.height < 700;
        }).toSet();
        final layers = visible.map((e) => e.renderObject!).toSet();
        final layerIds = layers.map((r) => r.toStringShort()).toList();
        expect(visible.length, greaterThanOrEqualTo(2));
        var builds = 0, layouts = 0, paints = 0;
        final oldBuild = debugOnRebuildDirtyWidget;
        final oldPaint = debugOnProfilePaint;
        final oldLayouts = debugPrintLayouts;
        final oldPrint = debugPrint;
        debugOnRebuildDirtyWidget = (e, _) {
          if (visible.contains(e)) builds++;
        };
        debugOnProfilePaint = (r) {
          if (layers.contains(r)) paints++;
        };
        debugPrintLayouts = true;
        debugPrint = (message, {wrapWidth}) {
          if (message != null &&
              message.startsWith('Laying out') &&
              layerIds.any(message.contains))
            layouts++;
        };
        try {
          for (var n = 0; n < 3; n++) {
            await pull.moveBy(Offset(0, 60 * sign));
            await tester.pump(const Duration(milliseconds: 20));
          }
        } finally {
          debugOnRebuildDirtyWidget = oldBuild;
          debugOnProfilePaint = oldPaint;
          debugPrintLayouts = oldLayouts;
          debugPrint = oldPrint;
        }
        expect([builds, layouts, paints], [0, 0, 0]);
        await checkTint();
        await pull.up();
        await tester.pumpAndSettle();
        await checkTint();
      }
    },
  );

  testWidgets('chat wallpaper fades only just above the composer', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 850);
    tester.view.viewPadding = const FakeViewPadding(top: 28, bottom: 24);
    tester.view.padding = const FakeViewPadding(top: 28);
    addTearDown(tester.view.reset);
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('relink-wallpaper-fade-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    final backgrounds = ChatBackgroundLibrary(directory: () async => root);
    const scope = 'message:role:小测';
    await tester.runAsync(() => backgrounds.add(scope, [_orangeWallpaper]));
    final chat = ChatState(
      const _BackgroundPreviewStore(),
      saved: const {'open': 'fade', 'theme': 'Light'},
      chats: [
        Conversation('fade', '小测', [
          Message('reply', List.filled(100, '正在滚动的内容').join('\n'), user: false),
        ]),
      ],
      backgrounds: backgrounds,
    );
    addTearDown(chat.dispose);
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    const screen = ValueKey('wallpaper-fade-screen');
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: RelinkApp(chat: chat, version: 'test'),
      ),
    );
    await tester.pumpAndSettle();
    final artwork = find.descendant(
      of: find.byType(ChatBackground),
      matching: find.byType(RawImage),
    );
    for (var frame = 0; frame < 60; frame++) {
      if (tester.widget<RawImage>(artwork).image != null) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.widget<RawImage>(artwork).image, isNotNull);

    final composer = find.byType(Composer);
    final panel = find.byKey(const ValueKey('composer-input'));
    final field = find.byType(EditableText);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(screen),
    );
    Future<void> expectFade(
      double visibleBottom, {
      bool scrolling = false,
      bool tray = false,
    }) async {
      final bounds = tester.getRect(panel);
      expect(
        tester.getBottomLeft(find.byType(CustomScrollView)).dy,
        bounds.top + chatComposerUnderlay,
      );
      if (tray) {
        final grid = find.byKey(const ValueKey('composer-plus-grid'));
        expect(tester.getTopLeft(grid).dy, bounds.bottom + 6);
      } else {
        expect(visibleBottom - bounds.bottom, visibleBottom == 850 ? 28 : 6);
      }
      final fade = tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget is ChatEdgeHaze && widget.bottom,
        ),
      );
      expect(bounds.top - fade.top, 10);
      final page = find.ancestor(of: composer, matching: find.byType(Scaffold));
      final surface = tester.widget<Scaffold>(page.first).backgroundColor!;
      final pixels = (await tester.runAsync(() async {
        final image = boundary.toImageSync();
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int pixel(int x, int y) => bytes.getUint32((y * image.width + x) * 4);
          // Outside the controls, the wallpaper should be clear up to
          // the input, then fade into the page color behind the controls.
          final top = bounds.top.round();
          return (
            clear: pixel(2, top - 110),
            actions: pixel(2, top - 12),
            edge: pixel(2, top),
            corner: pixel(16, top + 2),
            besideCorner: pixel(2, top + 2),
            below: pixel(80, top + 52),
            besideBelow: pixel(320, top + 52),
            middle: pixel(2, top + 24),
            right: pixel(image.width - 3, top + 24),
            tools: tray ? pixel(2, bounds.bottom.round() + 32) : null,
            foot: pixel(2, visibleBottom.round() - 2),
          );
        } finally {
          image.dispose();
        }
      }))!;
      final rgb = (surface.toARGB32() << 8 & 0xffffffff) | 0xff;
      int distance(int a, int b) => [8, 16, 24].fold<int>(
        0,
        (sum, shift) =>
            sum + (((a >> shift) & 255) - ((b >> shift) & 255)).abs(),
      );
      expect(pixels.actions, pixels.clear);
      if (scrolling) {
        expect(distance(pixels.corner, pixels.besideCorner), greaterThan(30));
        expect(distance(pixels.below, pixels.besideBelow), lessThan(5));
      }
      final contrast = distance(pixels.clear, rgb);
      expect(contrast, greaterThan(0));
      expect(distance(pixels.edge, pixels.clear), lessThan(contrast * .16));
      expect(
        distance(pixels.middle, rgb),
        inInclusiveRange(contrast * .30, contrast * .60),
      );
      if (tray) {
        expect(distance(pixels.right, pixels.middle), lessThanOrEqualTo(3));
        expect(distance(pixels.tools!, rgb), lessThanOrEqualTo(3));
      }
      expect(distance(pixels.foot, rgb), lessThan(contrast * .12));
    }

    for (final appearance in [Appearance.light, Appearance.dark]) {
      chat.setAppearance(appearance);
      await tester.pumpAndSettle();
      final timeline = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      final scroll = timeline.controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(panel).dy -
            tester.getBottomLeft(find.byType(MessageFrame)).dy,
        26,
      );
      final menu = find.bySemanticsLabel('聊天记录');
      final header = find.byKey(const ValueKey('shared-avatar'));
      expect(
        find.ancestor(of: menu, matching: find.byType(MistSurface)),
        findsNothing,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      final title = find.descendant(of: header, matching: find.text('小测'));
      expect(
        DefaultTextStyle.of(tester.element(title)).style.color,
        appearance == Appearance.light
            ? const Color(0xff111112)
            : const Color(0xfff5f5f7),
      );
      final controlColor = appearance == Appearance.light
          ? const Color(0xffffffff)
          : const Color(0xff353638);
      final controlFill = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == controlColor,
      );
      expect(find.ancestor(of: title, matching: controlFill), findsWidgets);
      expect(find.descendant(of: menu, matching: controlFill), findsWidgets);
      await expectFade(850);
      final editor = tester.state<EditableTextState>(field);
      await tester.tap(find.bySemanticsLabel('添加附件'));
      await tester.pumpAndSettle();
      await expectFade(850, tray: true);
      await tester.tap(find.bySemanticsLabel('关闭附件菜单'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await expectFade(850, tray: true);
      await tester.pumpAndSettle();
      expect(tester.state<EditableTextState>(field), same(editor));
      await expectFade(850);
      expect(tester.widget<MistSurface>(panel).color, controlColor);
      final haze = tester.renderObject(
        find.byWidgetPredicate(
          (widget) => widget is ChatEdgeHaze && widget.bottom,
        ),
      );
      final backdrop = tester.renderObject(panel);
      final previousPaint = debugOnProfilePaint;
      var paints = 0;
      debugOnProfilePaint = (render) {
        previousPaint?.call(render);
        if (identical(render, backdrop) || identical(render, haze)) paints++;
      };
      try {
        for (final offset in [260.0, 380.0, 500.0]) {
          timeline.controller!.jumpTo(offset);
          await tester.pumpAndSettle();
        }
        expect(paints, 0);
      } finally {
        debugOnProfilePaint = previousPaint;
      }
      await expectFade(850, scrolling: true);
      await tester.enterText(field, '输入草稿');
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      await expectFade(610, scrolling: true);
      tester.view.viewInsets = const FakeViewPadding();
      await tester.pumpAndSettle();
      await expectFade(850);
    }
  });

  testWidgets(
    'the conversation menu opens the gallery and deletes an active background',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 850);
      addTearDown(tester.view.reset);
      final messenger = tester.binding.defaultBinaryMessenger;
      final keyboard = MethodChannel(keyboardChannel.name);
      messenger.setMockMethodCallHandler(keyboard, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(keyboard, null));
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('relink-wallpaper-ui-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final backgrounds = _TrackedBackgroundLibrary(
        directory: () async => root,
      );
      const scope = 'message:role:小测';
      await tester.runAsync(() => backgrounds.add(scope, [_png, _png]));
      final chat = ChatState(
        const _BackgroundPreviewStore(),
        saved: {
          'open': 'current',
          'theme': 'Light',
          'roleCovers': jsonEncode({'小测': base64Encode(_png)}),
        },
        chats: const [Conversation('current', '小测', [])],
        backgrounds: backgrounds,
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final imageContext = tester.element(find.byType(SizedBox).last);
      await tester.runAsync(() async {
        for (final image in backgrounds.gallery.value) {
          await precacheImage(image.image, imageContext);
          await precacheImage(image.thumbnail, imageContext);
          await precacheImage(
            ResizeImage(
              image.image,
              width: 96,
              height: 128,
              policy: ResizeImagePolicy.fit,
            ),
            imageContext,
          );
        }
      });
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();

      Future<void> open() async {
        await tester.longPress(find.bySemanticsLabel('聊天记录'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('聊天背景'));
        await tester.pumpAndSettle();
        expect(find.text('聊天背景'), findsOneWidget);
        final boxes = [
          '纯净',
          '角色封面',
          '添加',
        ].map((name) => tester.getCenter(find.text(name))).toList();
        expect(boxes.map((p) => p.dy).toSet(), hasLength(1));
        expect(boxes[0].dx, lessThan(boxes[1].dx));
        expect(boxes[1].dx, lessThan(boxes[2].dx));
      }

      final track = find.byType(Slider);
      final wallpaper = find.descendant(
        of: find.byType(ChatBackground),
        matching: find.byType(RepaintBoundary),
      );
      final tint = find.descendant(
        of: find.byType(ChatBackground),
        matching: find.byType(ColoredBox),
      );
      Future<int> wallpaperBrightness() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          wallpaper.first,
        );
        return (await tester.runAsync(() async {
          final image = boundary.toImageSync();
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            final offset =
                ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
            return bytes.getUint8(offset) +
                bytes.getUint8(offset + 1) +
                bytes.getUint8(offset + 2);
          } finally {
            image.dispose();
          }
        }))!;
      }

      expect(tint, findsNothing);
      final original = await wallpaperBrightness();
      await open();
      expect(track, findsNWidgets(2));
      final style = SliderTheme.of(tester.element(track.first));
      expect(style.thumbColor, Colors.white);
      expect(style.activeTrackColor, accent);
      expect(style.inactiveTrackColor, const Color(0xffe8e8ed));
      expect(
        (style.thumbShape! as RoundSliderThumbShape).enabledThumbRadius,
        9,
      );
      final gallery = find.byType(GridView);
      final galleryBounds = tester.getRect(gallery);
      final second = find.byKey(ValueKey(backgrounds.gallery.value.first.id));
      expect(
        tester.getBottomLeft(second).dy,
        lessThanOrEqualTo(galleryBounds.bottom),
      );
      expect(find.text('图 1').hitTestable(), findsOneWidget);
      final before = tester.widget(gallery);
      final shade = track.first;
      final blur = track.last;
      expect(tester.getSize(shade).height, 48);
      expect(tester.getSize(blur).height, 48);
      Offset trackPoint(Finder slider, double fraction, double dy) {
        final rect = tester.getRect(slider);
        return Offset(
          rect.left + 12 + fraction * (rect.width - 24),
          rect.center.dy + dy,
        );
      }

      await tester.tapAt(trackPoint(shade, 18 / 68, 20));
      await tester.pump();
      expect(tester.widget(gallery), same(before));
      expect(backgrounds.lookOf(scope).value.shade, 18);
      expect(
        tester.widget<ColoredBox>(tint).color,
        Colors.white.withValues(alpha: .18),
      );
      expect(await wallpaperBrightness(), greaterThan(original));
      expect(backgrounds.saves, 1);

      await tester.tapAt(trackPoint(blur, 4 / 14, -20));
      await tester.pump();
      expect(backgrounds.lookOf(scope).value.blur, 4);
      expect(backgrounds.saves, 2);
      final blurSlider = tester.widget(blur);
      final filter = find.descendant(
        of: find.byType(ChatBackground),
        matching: find.byType(ImageFiltered),
      );
      final blurFilter = tester.widget(filter);
      final filteredLayer = tester.renderObject<RenderRepaintBoundary>(
        wallpaper.last,
      );
      filteredLayer.debugResetMetrics();
      final previewValues = <int>[];
      final look = backgrounds.lookOf(scope);
      void recordShade() => previewValues.add(look.value.shade);
      look.addListener(recordShade);

      final gallerySliver = tester.renderObject(
        find.descendant(of: gallery, matching: find.byType(SliverGrid)),
      );
      final galleryId = gallerySliver.toStringShort();
      final previousPaint = debugOnProfilePaint;
      final previousLayout = debugPrintLayouts;
      final previousPrint = debugPrint;
      void restoreTracing() {
        debugOnProfilePaint = previousPaint;
        debugPrintLayouts = previousLayout;
        debugPrint = previousPrint;
      }

      addTearDown(restoreTracing);
      var galleryLayouts = 0, galleryPaints = 0;
      debugOnProfilePaint = (render) {
        previousPaint?.call(render);
        if (identical(render, gallerySliver)) galleryPaints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true) {
          if (message!.contains(galleryId)) galleryLayouts++;
        } else {
          previousPrint(message, wrapWidth: wrapWidth);
        }
      };
      final drag = await tester.startGesture(trackPoint(shade, -.02, -20));
      await drag.moveTo(trackPoint(shade, .25, -17));
      await tester.pump();
      expect(look.value.shade, 17);
      await drag.moveTo(trackPoint(shade, .25, -14));
      await drag.moveTo(trackPoint(shade, .251, -14));
      await tester.pump();
      expect(previewValues, [17]);
      await drag.moveTo(trackPoint(shade, .76, -8));
      await tester.pump();
      expect(look.value.shade, 52);
      await drag.moveTo(trackPoint(shade, 1.05, -5));
      await tester.pump();
      expect(look.value.shade, 68);
      await drag.moveTo(trackPoint(shade, .93, -5));
      await tester.pump();
      expect(look.value.shade, 63);
      expect(backgrounds.saves, 2);
      await drag.up();
      await tester.pumpAndSettle();
      restoreTracing();
      expect(backgrounds.saves, 3);
      expect(previewValues, [17, 52, 68, 63]);
      look.removeListener(recordShade);
      expect(look.value.blur, 4);
      expect(tester.widget(blur), same(blurSlider));
      expect(tester.widget(filter), same(blurFilter));
      expect(filteredLayer.debugSymmetricPaintCount, 0);
      expect(filteredLayer.debugAsymmetricPaintCount, previewValues.length);
      expect(tester.widget(gallery), same(before));
      expect(galleryLayouts, 0);
      expect(galleryPaints, 0);

      await tester.dragFrom(trackPoint(shade, .5, -18), const Offset(2, -40));
      await tester.pumpAndSettle();
      expect(look.value.shade, 63);
      expect(backgrounds.saves, 3);
      await tester.tapAt(trackPoint(shade, 18 / 68, 19));
      await tester.tapAt(trackPoint(blur, 0, -19));
      await tester.pumpAndSettle();
      expect(look.value.shade, 18);
      expect(look.value.blur, 0);
      expect(find.bySemanticsLabel('删除图 1'), findsNothing);
      await tester.tap(find.text('管理'));
      await tester.pumpAndSettle();
      final delete = find.bySemanticsLabel('删除图 1');
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(backgrounds.gallery.value, hasLength(2));
      await tester.tap(find.bySemanticsLabel('关闭聊天背景'));
      await tester.pumpAndSettle();

      chat.setAppearance(Appearance.dark);
      await tester.pumpAndSettle();
      final darkTint = tester.widget<ColoredBox>(tint).color;
      expect(darkTint.withValues(alpha: 1), const Color(0xff08080c));
      expect(darkTint.a, closeTo(.31, .0001));
      final shaded = await wallpaperBrightness();
      final saved = backgrounds.lookOf(scope).value;
      backgrounds.preview(scope, (source: saved.source, shade: 0, blur: 0));
      await tester.pump();
      expect(tester.widget<ColoredBox>(tint).color.a, closeTo(.16, .0001));
      expect(await wallpaperBrightness(), greaterThan(shaded));
      backgrounds.preview(scope, saved);
      await tester.pump();

      await open();
      expect(track, findsNWidgets(2));
      expect(find.text('图 1'), findsOneWidget);
      final activeMessage = backgrounds.image(
        backgrounds.lookOf(scope).value.source,
      )!;
      final index = backgrounds.gallery.value.indexOf(activeMessage) + 1;
      await tester.tap(find.text('管理'));
      await tester.pumpAndSettle();
      final cross = find.bySemanticsLabel('删除图 $index');
      await tester.ensureVisible(cross);
      await tester.tap(cross);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      final finishManaging = find.widgetWithText(TextButton, '完成');
      bool deletionFinished() =>
          finishManaging.evaluate().isNotEmpty &&
          tester.widget<TextButton>(finishManaging).onPressed != null;
      for (var i = 0; i < 40 && !deletionFinished(); i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pumpAndSettle();
      expect(deletionFinished(), isTrue);
      expect(activeMessage.file.existsSync(), isFalse);
      expect(backgrounds.gallery.value, hasLength(1));
      expect(backgrounds.lookOf(scope).value, pureChatBackground);
      await tester.tap(find.bySemanticsLabel('关闭聊天背景'));
      await tester.pumpAndSettle();
      Future<void> settleProfile() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 470));
        await tester.pump(const Duration(milliseconds: 370));
      }

      await tester.tap(find.bySemanticsLabel('打开角色页'));
      await settleProfile();
      await tester.tap(find.bySemanticsLabel('聊天背景'));
      await settleProfile();
      expect(find.text('更换'), findsNothing);
      expect(find.text('角色封面'), findsNothing);
      expect(find.text('添加'), findsOneWidget);
      expect(find.bySemanticsLabel('关闭聊天背景'), findsNothing);
      final photoTile = find.bySemanticsLabel('图 1');
      expect(find.bySemanticsLabel('角色封面'), findsNothing);
      final pureTile = find.bySemanticsLabel('纯净');
      expect(tester.getTopLeft(photoTile).dy, tester.getTopLeft(pureTile).dy);
      expect(
        tester.getTopLeft(photoTile).dx - tester.getTopRight(pureTile).dx,
        closeTo(11, .01),
      );
      await tester.tap(find.text('管理'));
      await settleProfile();
      expect(find.bySemanticsLabel('删除图 1'), findsOneWidget);
      expect(find.text('添加'), findsNothing);
      await tester.tap(find.text('完成'));
      await settleProfile();
      await tester.tap(photoTile);
      await settleProfile();
      final selectedScope = backgrounds.lookOf(scope);
      expect(selectedScope.value.source, backgrounds.gallery.value.single.id);
      expect(track, findsNothing);
      await tester.tap(find.text('调节'));
      await settleProfile();
      expect(find.text('画面调节'), findsOneWidget);
      expect(backgrounds.lookOf('message:role:小星').value, pureChatBackground);
      expect(track, findsNWidgets(2));
      expect(find.text('18%'), findsOneWidget);
      expect(find.text('今天记得带伞了吗？'), findsOneWidget);
      final inlineGrid = find.byKey(const ValueKey('profile-background-grid'));
      final profileGrid = tester.widget(inlineGrid);
      final inlineBlur = tester.widget(track.last);
      for (final shade in [12, 16, 24]) {
        backgrounds.preview(scope, (
          source: selectedScope.value.source,
          shade: shade,
          blur: 0,
        ));
        await tester.pump();
        expect(tester.widget(inlineGrid), same(profileGrid));
        expect(tester.widget(track.last), same(inlineBlur));
      }
      await tester.ensureVisible(find.text('重置'));
      await settleProfile();
      await tester.tap(find.text('重置'));
      await settleProfile();
      expect(selectedScope.value.shade, 18);
      await tester.tap(find.text('完成'));
      await settleProfile();
      expect(track, findsNothing);
      await tester.ensureVisible(pureTile);
      await settleProfile();
      await tester.tap(pureTile);
      await settleProfile();
      expect(selectedScope.value, pureChatBackground);
      expect(find.text('调节'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('background portrait has no built-in image for an empty role', () {
    final avatar = ValueNotifier<RolePhoto?>(null);
    addTearDown(avatar.dispose);
    final portrait = backgroundPortrait(const ChatRole('纸鸢', ''), avatar);
    expect(portrait.asset, isNull);
    expect(portrait.photo, same(avatar));
  });

  testWidgets('profile crops cover and background independently', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(378, 812);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final lib = _CropLibrary();
    final avatar = ValueNotifier<RolePhoto?>(RolePhoto(_png));
    final cover = ValueNotifier<RolePhoto?>(null);
    const channel = MethodChannel('app.rp.preview/platform');
    final messenger = tester.binding.defaultBinaryMessenger;
    var picks = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'pickProfilePhoto') return null;
      picks++;
      return _orangeWallpaper;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ChatBackgroundPicker(
              library: lib,
              scope: 'test',
              cover: cover,
              coverAsset: null,
              portrait: (photo: avatar, asset: null),
              pick: () async => [],
              inline: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final stage = find.byKey(const ValueKey('background-crop-stage'));
    Future<void> waitFor(bool Function() ready) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      for (var i = 0; i < 100 && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 32));
      }
      expect(ready(), isTrue);
      await tester.pumpAndSettle();
    }

    void checkSize(Uint8List png, int w, int h) {
      final header = ByteData.sublistView(png);
      expect(header.getUint32(16), w);
      expect(header.getUint32(20), h);
    }

    expect(find.text('角色封面'), findsNothing);
    expect(cover.value, isNull);
    final cropping = cropRoleCover(
      tester.element(find.byType(ChatBackgroundPicker)),
      avatar.value!.image,
    );
    await waitFor(() => stage.evaluate().isNotEmpty);
    expect(find.text('裁剪角色封面'), findsOneWidget);
    expect(find.text('1.00×'), findsOneWidget);
    tester.widget<Slider>(find.byType(Slider)).onChanged!(1.5);
    await tester.pump();
    expect(find.text('1.50×'), findsOneWidget);
    Future<void> checkDrag() async {
      final surface = tester.widget(stage);
      final gesture = await tester.startGesture(tester.getCenter(stage));
      await gesture.moveBy(const Offset(0, 26));
      await tester.pump();
      final canvas = find.descendant(
        of: stage,
        matching: find.byType(CustomPaint),
      );
      final render = tester.renderObject(canvas);
      final panel = tester.element(stage);
      var builds = 0, layouts = 0, paints = 0;
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts;
      final oldPrint = debugPrint;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element == panel) builds++;
      };
      debugOnProfilePaint = (r) {
        if (r == render) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null &&
            message.startsWith('Laying out') &&
            message.contains(render.toStringShort()))
          layouts++;
      };
      try {
        for (var i = 0; i < 4; i++) {
          await gesture.moveBy(const Offset(-2, 2));
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
        await gesture.up();
      }
      expect((builds, layouts, paints), (0, 0, 4));
      await tester.pumpAndSettle();
      expect(tester.widget(stage), same(surface));
    }

    await checkDrag();
    await tester.tap(find.text('复原'));
    await tester.pumpAndSettle();
    expect(find.text('1.00×'), findsOneWidget);
    await tester.tap(find.text('重选图片'));
    await waitFor(() => stage.evaluate().isNotEmpty && picks == 1);
    await tester.tap(find.text('保存封面'));
    await waitFor(() => stage.evaluate().isEmpty);
    final saved = await cropping;
    checkSize(saved!, 576, 768);
    final gallery = find.byKey(const ValueKey('profile-background-grid'));
    final originalGrid = tester.widget(gallery);
    cover.value = RolePhoto(saved);
    avatar.value = RolePhoto(_blackWallpaper);
    await tester.pumpAndSettle();
    expect(tester.widget(gallery), same(originalGrid));
    expect(find.image(cover.value!.image!), findsNothing);
    expect(find.image(avatar.value!.image!), findsNothing);
    expect(lib.lookOf('test').value.source, 'pure');
    void checkFrame() {
      final canvas = find.descendant(
        of: stage,
        matching: find.byType(CustomPaint),
      );
      final size = tester.getSize(canvas);
      final frame = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: 242 * tester.view.physicalSize.aspectRatio,
        height: 242,
      );
      expect(
        canvas,
        paints..rrect(
          rrect: RRect.fromRectAndRadius(frame, const Radius.circular(16)),
        ),
      );
    }

    for (final cancel in [true, false]) {
      await tester.tap(find.text('添加'));
      await waitFor(() => stage.evaluate().isNotEmpty);
      expect(find.text('裁剪聊天背景'), findsOneWidget);
      expect(find.text('聊天背景 · 拖动构图'), findsOneWidget);
      checkFrame();
      expect(find.text('1.06×'), findsOneWidget);
      if (cancel) {
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(lib.uploads, isEmpty);
      } else {
        tester.widget<Slider>(find.byType(Slider)).onChanged!(1.5);
        await tester.pump();
        await checkDrag();
        final picked = picks;
        tester.view.devicePixelRatio = 2.5;
        tester.view.physicalSize = const Size(1080, 2400);
        await tester.pumpAndSettle();
        checkFrame();
        expect(find.text('1.50×'), findsOneWidget);
        expect(picks, picked);
        await tester.tap(find.text('设为背景'));
        await waitFor(() => lib.uploads.isNotEmpty);
        checkSize(lib.uploads.single, 1080, 2400);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    avatar.dispose();
    cover.dispose();
    lib.dispose();
  });
}
