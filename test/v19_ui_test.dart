import 'dart:async';
import 'dart:ui' as ui;

import 'package:relink/role_catalog.dart';

import 'package:relink/chat_history.dart';
import 'package:relink/chat_mist.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/composer.dart' show keyboardChannel;
import 'package:relink/controls.dart';
import 'package:relink/design_widgets.dart';
import 'package:relink/glass_dock.dart';
import 'package:relink/glass_material.dart';
import 'package:relink/lobby.dart';
import 'package:relink/main.dart';
import 'package:relink/role_photo.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart'
    show
        OffsetLayer,
        RenderRepaintBoundary,
        RenderSliverGrid,
        debugOnProfilePaint,
        debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          MethodChannel(keyboardChannel.name),
          (_) async => null,
        );
  });
  testWidgets('community opens the QQ group card before the shared link', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final chat = ChatState(_SavedChanges());
    addTearDown(chat.dispose);
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final opened = <String>[];
    String? copied;
    var installed = true;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      expect(call.method, 'launch');
      final url = (call.arguments as Map)['url'] as String;
      opened.add(url);
      return installed || url.startsWith('https:');
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(launcher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(LobbyTab.community)));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    final join = find.widgetWithText(FilledButton, '加入 QQ 群');
    final style = tester.widget<FilledButton>(join).style!;
    expect(style.shape!.resolve({}), const RoundedRectangleBorder());
    await tester.tap(join);
    await tester.pumpAndSettle();
    final uri = Uri.parse(opened.single);
    expect(uri.scheme, 'mqqapi');
    expect(uri.queryParameters['uin'], '1141997219');
    expect(uri.queryParameters['card_type'], 'group');
    installed = false;
    await tester.tap(join);
    await tester.pumpAndSettle();
    expect(opened, [uri.toString(), uri.toString(), 'https://qm.qq.com/q/fKBy7ohHPy']);
    expect(copied, isNull);
    await tester.tap(find.text('群号 1141997219'));
    await tester.pumpAndSettle();
    expect(copied, '1141997219');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('message press fills the row and lasts through chat entrance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    final keyboard = MethodChannel(keyboardChannel.name);
    messenger.setMockMethodCallHandler(keyboard, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(keyboard, null));
    final chat = ChatState(
      _SavedChanges(),
      saved: const {'open': 'second', 'preferredChatByRole': '{"栖夏":"second"}'},
      chats: const [
        Conversation('first', '小测', []),
        Conversation('second', '栖夏', []),
        Conversation('third', '第三个角色', []),
      ],
    );
    addTearDown(chat.dispose);
    const surface = ValueKey('inbox-press-surface');
    await tester.pumpWidget(
      RepaintBoundary(
        key: surface,
        child: RelinkApp(chat: chat, version: 'test'),
      ),
    );
    await tester.pumpAndSettle();

    final entry = find.byKey(const ValueKey('栖夏'), skipOffstage: false);
    final row = tester.getRect(entry);
    final fill = find
        .descendant(
          of: entry,
          matching: find.byType(ColoredBox, skipOffstage: false),
        )
        .first;
    final siblingFinder = find.byKey(const ValueKey('小测'));
    final sibling = tester.element(siblingFinder);
    final siblingRender = tester.renderObject(siblingFinder);
    final fillRender = tester.renderObject(fill);
    final list = tester.element(
      find.byKey(const PageStorageKey('lobby-messages')),
    );
    final avatar = tester.element(
      find.descendant(of: entry, matching: find.byType(RoleAvatar)),
    );
    var unrelatedBuilds = 0;
    final oldBuildCallback = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = oldBuildCallback);
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      oldBuildCallback?.call(element, builtOnce);
      if (element == list || element == sibling || element == avatar) {
        unrelatedBuilds++;
      }
    };
    var siblingPaints = 0;
    var fillPaints = 0;
    final oldPaintCallback = debugOnProfilePaint;
    addTearDown(() => debugOnProfilePaint = oldPaintCallback);
    debugOnProfilePaint = (render) {
      oldPaintCallback?.call(render);
      if (render == siblingRender) siblingPaints++;
      if (render == fillRender) fillPaints++;
    };

    Future<List<int>> edgePixels() async {
      final layer =
          tester
                  .renderObject<RenderRepaintBoundary>(find.byKey(surface))
                  .debugLayer!
              as OffsetLayer;
      return (await tester.runAsync(() async {
        final image = await layer.toImage(
          row.inflate(1).intersect(Rect.fromLTWH(0, 0, 390, 780)),
        );
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int pixel(int x, int y) =>
              pixels.getUint32((y * image.width + x) * 4);
          final right = image.width - 1;
          final bottom = image.height - 2;
          return [
            pixel(0, 0),
            pixel(0, 1),
            pixel(right, 2),
            pixel(0, bottom),
            pixel(right, bottom),
            pixel(0, bottom + 1),
          ];
        } finally {
          image.dispose();
        }
      }))!;
    }

    for (final (appearance, background, highlight) in [
      (Appearance.light, 0xffffffff, 0xecececff),
      (Appearance.dark, 0x0a0a0cff, 0x292929ff),
    ]) {
      chat.setAppearance(appearance);
      await tester.pumpAndSettle();
      unrelatedBuilds = 0;
      siblingPaints = 0;
      expect(await edgePixels(), everyElement(background));
      final tap = row.topLeft + const Offset(2, 30);
      final pointer = await tester.startGesture(tap);
      await tester.pump(const Duration(milliseconds: 120));
      expect(await edgePixels(), [
        background,
        highlight,
        highlight,
        highlight,
        highlight,
        background,
      ]);
      await pointer.cancel();
      await tester.pumpAndSettle();
      expect(await edgePixels(), everyElement(background));

      await tester.tapAt(tap);
      await tester.pump();
      expect((await edgePixels())[1], highlight);
      final paintsAtEntry = fillPaints;
      // Advance one normal tick before sampling the 280 ms transition.
      await tester.pump(const Duration(milliseconds: 4));
      await tester.pump(const Duration(milliseconds: 116));
      expect((await edgePixels())[1], highlight);
      await tester.pump(const Duration(milliseconds: 100));
      expect((await edgePixels())[1], highlight);
      await tester.pump(const Duration(milliseconds: 59));
      expect(tester.widget<ColoredBox>(fill).color, isNot(Colors.transparent));
      expect(fillPaints, paintsAtEntry);
      expect(tester.getRect(entry), row);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<ColoredBox>(fill).color, Colors.transparent);
      expect(unrelatedBuilds, 0);
      expect(siblingPaints, 0);
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(await edgePixels(), everyElement(background));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'messages show one dated assistant preview per role and open its last selected record',
    (tester) async {
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final now = DateTime.now();
      DateTime time(int minute) =>
          DateTime(now.year, now.month, now.day, 9, minute);
      final chat = ChatState(
        _SavedChanges(),
        saved: const {'open': 'other', 'preferredChatByRole': '{"小测":"older"}'},
        chats: [
          Conversation(
            'newer',
            '小测',
            const [Message('n1', '较新的角色回复', user: false)],
            label: '较新记录',
            updatedAt: time(42),
          ),
          Conversation(
            'older',
            '小测',
            const [
              Message('o1', '上次角色的回复', user: false),
              Message('o2', '用户自己的最新一句', user: true),
            ],
            label: '上次打开的记录',
            updatedAt: time(12),
          ),
          Conversation(
            'other',
            '栖夏',
            const [Message('x1', '另一位角色的回复', user: false)],
            label: '另一位角色的记录',
            updatedAt: time(32),
          ),
        ],
      );
      addTearDown(chat.dispose);
      const surface = ValueKey('inbox-divider-surface');
      await tester.pumpWidget(
        RepaintBoundary(
          key: surface,
          child: RelinkApp(chat: chat, version: 'test'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('小测'), findsOneWidget);
      expect(find.text('栖夏'), findsOneWidget);
      expect(find.text('上次角色的回复'), findsOneWidget);
      expect(find.text('09:12'), findsOneWidget);
      final lobbyHeader = find.byType(LobbyHeader);
      final title = find.descendant(of: lobbyHeader, matching: find.text('消息'));
      final menu = find.bySemanticsLabel('侧边栏');
      expect(tester.getSize(lobbyHeader).height, 60);
      expect(tester.getCenter(title).dx, tester.getCenter(lobbyHeader).dx);
      expect(DefaultTextStyle.of(tester.element(title)).style.fontSize, 18);
      expect(tester.getSize(menu), const Size(44, 44));
      expect(find.byType(DesignSearchField), findsNothing);
      final search = find.descendant(
        of: lobbyHeader,
        matching: find.bySemanticsLabel('搜索'),
      );
      final icon = find.descendant(of: search, matching: find.byType(RpIcon));
      expect(tester.widget<RpIcon>(icon).size, 25);
      expect(
        tester.getCenter(search).dx,
        greaterThan(tester.getCenter(menu).dx),
      );
      expect(tester.getSize(search), const Size(44, 44));
      expect(find.bySemanticsLabel('新建'), findsNothing);
      final dock = tester.getRect(find.byType(GlassDock));
      expect(dock.left, 0);
      expect(dock.width, tester.getSize(lobbyHeader).width);
      expect(dock.height, 78);
      expect(
        dock.bottom,
        tester.view.physicalSize.height / tester.view.devicePixelRatio,
      );
      final navigation = find.byType(GlassDock);
      final messagesTab = find.descendant(
        of: navigation,
        matching: find.byKey(const ValueKey(LobbyTab.messages)),
      );
      final messagesIcon = find.descendant(
        of: navigation,
        matching: find.byWidgetPredicate(
          (widget) => widget is RpIcon && widget.name == 'dock_messages_fill',
        ),
      );
      expect(
        tester.getTopRight(messagesIcon).dx -
            tester.getTopLeft(messagesIcon).dx,
        closeTo(28, 0.001),
      );
      expect(tester.getSize(messagesTab).height, 44);
      expect(tester.getCenter(messagesTab), tester.getCenter(messagesIcon));
      final slotWidth = (dock.width - 12) / LobbyTab.values.length;
      for (final tab in LobbyTab.values) {
        final position = tester.getCenter(
          find.byKey(ValueKey(('dock-icon-frame', tab))),
        );
        expect(
          position.dx,
          closeTo(
            dock.left + 6 + slotWidth * (LobbyTab.values.indexOf(tab) + .5),
            .01,
          ),
        );
        expect(position.dy - (dock.top + 20), 26);
        expect(dock.bottom - position.dy, 32);
      }
      expect(
        find.descendant(of: navigation, matching: find.byType(Text)),
        findsNothing,
      );
      final iconBottom = tester.getBottomLeft(messagesIcon).dy;
      final list = find.byKey(const PageStorageKey('lobby-messages'));
      double listBottomPadding() => tester
          .widget<ListView>(list)
          .padding!
          .resolve(TextDirection.ltr)
          .bottom;
      expect(listBottomPadding(), 92);
      addTearDown(tester.view.resetPadding);
      for (final (inset, height, iconShift) in [
        (8.0, 78.0, 0.0),
        (28.0, 96.0, 18.0),
      ]) {
        tester.view.padding = FakeViewPadding(
          bottom: inset * tester.view.devicePixelRatio,
        );
        await tester.pump();
        expect(tester.getRect(navigation).height, height);
        expect(tester.getRect(navigation).bottom, dock.bottom);
        expect(tester.getBottomLeft(messagesIcon).dy, iconBottom - iconShift);
        expect(listBottomPadding(), height + 14);
      }
      tester.view.resetPadding();
      await tester.pump();
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('上次打开的记录'), findsOneWidget);
      expect(find.text('较新记录'), findsOneWidget);
      expect(find.byType(LobbyHeader), findsNothing);
      expect(tester.getRect(navigation), dock);
      expect(
        find.byKey(const ValueKey('lobby-header-divider')),
        findsOneWidget,
      );
      final avatar = tester.widget<RoleAvatar>(find.byType(RoleAvatar).first);
      expect((avatar.radius, avatar.size, avatar.showBorder), (5, 50, false));
      final line = find.byKey(const ValueKey('message-entry-divider'));
      expect(line, findsNWidgets(2));
      expect(
        tester.getRect(line.first).left,
        tester.getTopLeft(find.text('上次打开的记录')).dx,
      );
      expect(tester.getRect(line.first).height, .5);
      final results = find.byType(ListView);
      final beforeIme = tester.getRect(results);
      addTearDown(tester.view.resetViewInsets);
      tester.view.viewInsets = FakeViewPadding(
        bottom: 200 * tester.view.devicePixelRatio,
      );
      await tester.pump();
      expect(tester.getRect(results).top, beforeIme.top);
      expect(tester.getRect(results).bottom, beforeIme.bottom - 200);
      expect(tester.getRect(navigation), dock);
      tester.view.resetViewInsets();
      await tester.pump();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      final sidebarBlank = Offset(tester.getRect(lobbyHeader).right - 5, 220);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Relink'), findsOneWidget);
      expect(find.text('插件'), findsOneWidget);
      expect(find.text('上次打开的记录'), findsNothing);
      expect(find.text('较新记录'), findsNothing);
      await tester.tapAt(sidebarBlank);
      await tester.pumpAndSettle();
      final entryAvatar = find.byWidgetPredicate(
        (widget) => widget is RoleAvatar && widget.name == '小测',
      );
      expect(tester.getSize(entryAvatar), const Size(50, 50));
      expect(tester.widget<RoleAvatar>(entryAvatar).radius, 5);
      expect(tester.getTopLeft(entryAvatar).dx, 13);
      final drawerIcon = tester.getRect(
        find.descendant(of: menu, matching: find.byType(RpIcon)),
      );
      // First stroke including its round cap in the 28-unit sidebar SVG.
      final inkLeft =
          drawerIcon.left + (5.4 - 2.85 / 2) * drawerIcon.width / 28;
      expect(inkLeft, closeTo(tester.getTopLeft(entryAvatar).dx, .1));
      expect(
        find.descendant(
          of: entryAvatar,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).border != null,
          ),
        ),
        findsNothing,
      );
      expect(
        tester.getTopLeft(entryAvatar).dy,
        tester.getRect(lobbyHeader).bottom + 10,
      );
      final avatarRect = tester.getRect(entryAvatar);
      expect(tester.getTopLeft(find.text('小测')).dx - avatarRect.right, 11);
      expect(tester.getTopLeft(find.text('上次角色的回复')).dx - avatarRect.right, 11);
      final divider = find.byKey(const ValueKey('message-entry-divider'));
      expect(divider, findsOneWidget);
      final first = find.byKey(const ValueKey('小测'));
      final last = find.byKey(const ValueKey('栖夏'));
      expect(find.descendant(of: first, matching: divider), findsNothing);
      final bounds = tester.getRect(last);
      final rowLine = tester.getRect(divider);
      expect(rowLine.top, bounds.top);
      expect(rowLine.top - avatarRect.bottom, 11);
      expect(rowLine.left, tester.getTopLeft(find.text('栖夏')).dx);
      expect(rowLine.right, bounds.right);
      expect(rowLine.height, .5);
      final headerLine = tester.getRect(
        find.byKey(const ValueKey('lobby-header-divider')),
      );
      expect(headerLine.left, tester.getRect(lobbyHeader).left);
      expect(headerLine.right, tester.getRect(lobbyHeader).right);
      expect(headerLine.bottom, tester.getRect(lobbyHeader).bottom);
      expect(tester.getTopLeft(first).dy, headerLine.bottom);
      expect(headerLine.height, .5);
      final lines = [headerLine, rowLine];
      final originalAppearance = chat.appearance;
      for (final (appearance, lineColors) in [
        (Appearance.light, [0xefefefff, 0xefefefff]),
        (Appearance.dark, [0x29292aff, 0x29292aff]),
      ]) {
        chat.setAppearance(appearance);
        await tester.pumpAndSettle();
        final layer =
            tester
                    .renderObject<RenderRepaintBoundary>(find.byKey(surface))
                    .debugLayer!
                as OffsetLayer;
        await tester.runAsync(() async {
          const scale = 3.5;
          for (final (index, line) in lines.indexed) {
            final clip = Rect.fromLTWH(
              line.right - 8,
              ((line.top * scale).floor() - 3) / scale,
              2,
              9 / scale,
            );
            final image = await layer.toImage(clip, pixelRatio: scale);
            try {
              final pixels = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              final background = pixels.getUint32(0);
              expect(
                [
                  for (var y = 0; y < image.height; y++)
                    if (pixels.getUint32(y * image.width * 4) != background)
                      pixels.getUint32(y * image.width * 4),
                ],
                [lineColors[index]],
              );
            } finally {
              image.dispose();
            }
          }
        });
      }
      chat.setAppearance(originalAppearance);
      await tester.pumpAndSettle();
      expect(bounds.top - tester.getTopLeft(first).dy, 71);
      expect(find.text('用户自己的最新一句'), findsNothing);
      expect(find.text('较新记录'), findsNothing);
      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();
      expect(chat.openId, 'older');
      await tester.longPress(find.bySemanticsLabel('聊天记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建对话'));
      await tester.pumpAndSettle();
      expect(chat.openId, isEmpty);
      expect(chat.activeRole, '小测');
      expect(find.text('用户自己的最新一句'), findsNothing);

      expect(find.text('小测'), findsWidgets);
      expect(find.bySemanticsLabel('语音通话'), findsNothing);
      await tester.longPress(find.bySemanticsLabel('聊天记录'));
      await tester.pumpAndSettle();
      expect(find.text('角色详情'), findsOneWidget);
      expect(find.text('删除对话'), findsNothing);
      expect(find.text('上次打开的记录'), findsNothing);
      await tester.tap(find.text('历史会话'));
      await tester.pumpAndSettle();
      expect(find.text('上次打开的记录'), findsOneWidget);
      expect(find.text('较新记录'), findsOneWidget);
      expect(find.text('另一位角色的记录'), findsNothing);
      await tester.tap(find.text('上次打开的记录'));
      await tester.pumpAndSettle();
      expect(chat.openId, 'older');
      await tester.longPress(find.bySemanticsLabel('聊天记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史会话'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('older')),
          matching: find.bySemanticsLabel('更多操作'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('删除对话'), findsOneWidget);
      await tester.tap(find.text('复制对话'));
      await tester.pumpAndSettle();
      expect(copied, '小测：上次角色的回复\n\n我：用户自己的最新一句');
      await tester.tap(find.text('较新记录'));
      await tester.pumpAndSettle();
      expect(chat.openId, 'newer');

      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(find.text('小测'), findsOneWidget);
      expect(find.text('较新的角色回复'), findsOneWidget);
      expect(find.text('09:42'), findsOneWidget);
      expect(find.text('上次角色的回复'), findsNothing);

      await tester.tap(search);
      await tester.pumpAndSettle();
      await tester.tap(find.text('上次打开的记录'));
      await tester.pumpAndSettle();
      expect(chat.openId, 'older');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('top bar circles and capsules have matching borders without shadows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 240);
    addTearDown(tester.view.reset);
    final previousShadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = previousShadows);
    const surface = ValueKey('header-shadow-surface');
    const darkBackdrop = Color(0xff505050);
    Future<void> show(Brightness brightness) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          themeAnimationDuration: Duration.zero,
          home: RepaintBoundary(
            key: surface,
            child: Scaffold(
              backgroundColor: brightness == Brightness.light
                  ? Colors.white
                  : darkBackdrop,
              body: Padding(
                padding: const EdgeInsets.only(top: 65),
                child: DesignHeader(
                  leading: RoundAction(
                    'sidebar',
                    '侧边栏',
                    () {},
                    style: RoundStyle.floating,
                    hitSize: 44,
                  ),
                  trailing: ActionGroup(
                    children: [
                      LobbyHeaderAction('search', '搜索', () {}),
                      LobbyHeaderAction('plus', '新建', () {}),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final group = find.byType(ActionGroup);
    final capsule = find
        .descendant(of: group, matching: find.byType(DecoratedBox))
        .first;
    final circle = find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is RoundAction && widget.label == '侧边栏',
      ),
      matching: find.byType(AnimatedContainer),
    );
    for (final brightness in Brightness.values) {
      await show(brightness);
      final dark = brightness == Brightness.dark;
      final fill = dark ? const Color(0xff343638) : Colors.white;
      final stroke = dark ? fill : const Color(0xffe9eaeb);
      final disc =
          tester.widget<AnimatedContainer>(circle).decoration! as BoxDecoration;
      final bar = tester.widget<DecoratedBox>(capsule).decoration as BoxDecoration;
      expect(disc.shape, BoxShape.circle);
      expect(bar.borderRadius, BorderRadius.circular(99));
      for (final face in [disc, bar]) {
        expect(face.border, Border.all(color: stroke));
        expect(face.color, fill);
        expect(face.boxShadow ?? const [], isEmpty);
      }
      final icons = find.descendant(
        of: group,
        matching: find.byType(AnimatedContainer),
      );
      expect(icons, findsNWidgets(2));
      for (final icon in tester.widgetList<AnimatedContainer>(icons)) {
        final face = icon.decoration! as BoxDecoration;
        expect(face.border, isNull);
        expect(face.boxShadow, isNull);
      }
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(surface),
      );
      final rects = [tester.getRect(circle), tester.getRect(capsule)];
      final samples = await tester.runAsync(() async {
        const scale = 4.0;
        final image = await boundary.toImage(pixelRatio: scale);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          int gray(double x, double y) => data.getUint8(
            ((y * scale).floor() * image.width + (x * scale).floor()) * 4,
          );
          return [
            for (final rect in rects)
              for (final y in [rect.top, rect.bottom]) ...[
                gray(rect.center.dx, y + (y == rect.top ? -8 : 8)),
                gray(rect.center.dx, y + (y == rect.top ? .5 : -.5)),
              ],
          ];
        } finally {
          image.dispose();
        }
      });
      expect(samples, [
        for (final _ in rects)
          for (var i = 0; i < 2; i++) ...[dark ? 80 : 255, dark ? 0x34 : 0xe9],
      ]);
    }
  });

  testWidgets(
    'lobby headers keep their geometry and scroll stays in the list',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 540);
      addTearDown(tester.view.reset);
      final chat = ChatState(
        _SavedChanges(),
        saved: const {},
        chats: [for (var i = 0; i < 15; i++) Conversation('c$i', '角色$i', [])],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();

      final header = find.byType(LobbyHeader);
      final initialRect = tester.getRect(header);
      final surfaces = find.descendant(
        of: header,
        matching: find.byWidgetPredicate(
          (widget) => widget is RoundAction && widget.style == RoundStyle.lobby,
        ),
      );
      expect(surfaces, findsNWidgets(2));
      final initialSurfaces = surfaces.evaluate().toList();

      void expectBareActions(List<(String, double)> expected) {
        expect(surfaces, findsNWidgets(expected.length));
        for (final (index, (icon, size)) in expected.indexed) {
          final action = surfaces.at(index);
          final widget = tester.widget<RoundAction>(action);
          final face = find.descendant(
            of: action,
            matching: find.byType(AnimatedContainer),
          );
          final decoration =
              tester.widget<AnimatedContainer>(face).decoration!
                  as BoxDecoration;
          expect(widget.icon, icon);
          expect(widget.iconSize, size);
          expect(tester.getSize(action), const Size(44, 44));
          expect(decoration.color, Colors.transparent);
          expect(decoration.boxShadow, isNull);
        }
      }

      expectBareActions([
        ('header_badge_sidebar', 25),
        ('header_badge_search', 25),
      ]);
      final entries = find.byKey(const PageStorageKey('lobby-messages'));
      final scroll = find.descendant(
        of: entries,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scroll).position;
      final headerLine = find.byKey(const ValueKey('lobby-header-divider'));
      Future<List<int>?> lineAlpha() => tester.runAsync(() async {
        final image = tester
            .renderObject<RenderRepaintBoundary>(headerLine)
            .toImageSync(pixelRatio: 2);
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return [bytes.getUint8(3), bytes.getUint8(image.width * 4 - 1)];
        } finally {
          image.dispose();
        }
      });
      Future<void> expectDividerScroll(
        ScrollPosition position,
        int alpha, {
        bool pinned = false,
      }) async {
        expect(await lineAlpha(), [alpha, alpha]);
        final line = tester.renderObject<RenderRepaintBoundary>(headerLine);
        final headerElement = tester.element(header);
        final headerActions = surfaces.evaluate().toList();
        final headerId = tester.renderObject(header).toStringShort();
        final lineId = line.toStringShort();
        final previousBuild = debugOnRebuildDirtyWidget;
        final previousPaint = debugOnProfilePaint;
        final previousLayout = debugPrintLayouts;
        final previousPrint = debugPrint;
        var linePaints = 0, headerBuilds = 0, headerLayouts = 0;
        debugOnRebuildDirtyWidget = (element, builtOnce) {
          previousBuild?.call(element, builtOnce);
          if (element == headerElement || headerActions.contains(element)) {
            headerBuilds++;
          }
        };
        debugOnProfilePaint = (render) {
          previousPaint?.call(render);
          if (identical(render, line.child)) linePaints++;
        };
        debugPrintLayouts = true;
        debugPrint = (message, {wrapWidth}) {
          if (message?.startsWith('Laying out') == true) {
            if (message!.contains(headerId) || message.contains(lineId)) {
              headerLayouts++;
            }
          } else {
            previousPrint(message, wrapWidth: wrapWidth);
          }
        };
        try {
          for (final offset in [20.0, 40.0, 85.0]) {
            position.jumpTo(offset);
            await tester.pump();
            expect(linePaints, pinned ? 0 : 1);
          }
          expect(await lineAlpha(), pinned ? [alpha, alpha] : [0, 0]);
          position.jumpTo(0);
          await tester.pump();
          expect(linePaints, pinned ? 0 : 2);
          expect(await lineAlpha(), [alpha, alpha]);
        } finally {
          debugOnRebuildDirtyWidget = previousBuild;
          debugOnProfilePaint = previousPaint;
          debugPrintLayouts = previousLayout;
          debugPrint = previousPrint;
        }
        expect(headerBuilds, 0);
        expect(headerLayouts, 0);
      }

      await expectDividerScroll(position, 17);
      await tester.drag(entries, const Offset(0, -170));
      await tester.pumpAndSettle();
      expect(tester.getRect(header), initialRect);
      expect(surfaces.evaluate().toList(), initialSurfaces);
      expect(find.byKey(const ValueKey('message-entry-divider')), findsWidgets);

      chat.setAppearance(Appearance.dark);
      await tester.pumpAndSettle();
      final nav = find.byType(GlassDock);
      for (final label in ['联系人', '资源库', '模型']) {
        await tester.tap(
          find.descendant(of: nav, matching: find.bySemanticsLabel(label)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final title = find.descendant(of: header, matching: find.text(label));
        final drawer = find.descendant(
          of: header,
          matching: find.bySemanticsLabel('侧边栏'),
        );
        expect(tester.getRect(header), initialRect);
        final layout = tester.widget<DesignHeader>(
          find.descendant(of: header, matching: find.byType(DesignHeader)),
        );
        expect(
          (layout.height, layout.titleSize, layout.sidePadding),
          (60, 18, 0),
        );
        if (label == '模型') {
          expect(headerLine, findsNothing);
          expect(tester.widget<LobbyHeader>(header).showDivider, isFalse);
          expect(
            tester.getTopLeft(find.byKey(const ValueKey('model-cover-art'))).dy,
            0,
          );
        } else {
          expect(
            tester.getRect(headerLine),
            Rect.fromLTRB(
              initialRect.left,
              initialRect.bottom - .5,
              initialRect.right,
              initialRect.bottom,
            ),
          );
          expect(await lineAlpha(), [32, 32]);
        }
        expect(tester.getCenter(title).dx, initialRect.center.dx);
        expectBareActions([
          ('header_badge_sidebar', 25),
          ('header_badge_search', 25),
          if (label != '资源库')
            ('header_badge_plus', 25)
          else
            ('header_badge_more', 23),
        ]);
        expect(
          find.descendant(of: header, matching: find.byType(GlassBackdrop)),
          findsNothing,
        );
        expect(tester.getSize(drawer), const Size(44, 44));
        expect(tester.getTopLeft(drawer).dx, initialRect.left);
        final page = find
            .ancestor(of: header, matching: find.byType(Scaffold))
            .first;
        expect(
          tester.widget<Scaffold>(page).backgroundColor,
          const Color(0xff0a0a0c),
        );
        expect(tester.getRect(surfaces.last).right, initialRect.right);
        if (label == '联系人') {
          final gallery = find.byKey(
            const PageStorageKey('lobby-contact-list-全部'),
          );
          final galleryScroll = tester
              .state<ScrollableState>(
                find
                    .descendant(of: gallery, matching: find.byType(Scrollable))
                    .first,
              )
              .position;
          await expectDividerScroll(galleryScroll, 32, pinned: true);
        }
      }
      await tester.tap(
        find.descendant(
          of: nav,
          matching: find.byKey(const ValueKey(LobbyTab.community)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(headerLine, findsOneWidget);
      expect(find.text('社区'), findsOneWidget);
      expectBareActions([('header_badge_sidebar', 25)]);
      expect(tester.getRect(header), initialRect);
      expect(find.text('Relink 官方群'), findsOneWidget);
      expect(tester.state<ScrollableState>(find.descendant(
        of: find.byType(Lobby), matching: find.byType(Scrollable),
      )).position.maxScrollExtent, 0);
      expect(tester.getBottomLeft(find.text('加入 QQ 群')).dy,
          lessThan(tester.getTopLeft(nav).dy));
      await tester.tap(
        find.descendant(
          of: nav,
          matching: find.byKey(const ValueKey(LobbyTab.messages)),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(header), initialRect);
      expect(
        tester.state<ScrollableState>(scroll).position.pixels,
        greaterThan(4),
      );
      expect(await lineAlpha(), [0, 0]);
      tester.state<ScrollableState>(scroll).position.jumpTo(0);
      await tester.pump();
      expect(await lineAlpha(), [32, 32]);
    },
  );

  test('reading a record without a timestamp leaves it empty', () async {
    final store = _SavedChanges();
    const record = Conversation('test-record', '小测', []);
    final chat = await ChatState.restore(store, {
      'chats': encodeConversations([record]),
      'open': record.id,
    });
    addTearDown(chat.dispose);
    expect(chat.current?.updatedAt, isNull);
    expect(store.saved, isEmpty);
  });

  test(
    'renaming a role saves the original records and selected entry together',
    () async {
      final store = _RoleWriteStore();
      final time = DateTime.utc(2026, 12, 8, 10);
      final original = Conversation(
        'selected',
        '米',
        const [Message('reply', '', user: false, dshReply: 'official-step')],
        label: '原来的标题',
        updatedAt: time,
        pinned: true,
        dshOrigin: 'relink:dsh-local',
        dshSession: 'official-session',
      );
      const other = Conversation('other', '小测', []);
      final chat = ChatState(
        store,
        saved: const {
          'draftRole': '米',
          'open': 'selected',
          'preferredChatByRole': '{"米":"selected"}',
          'rolePhotos': '{"米":"YQ=="}',
          'roleCovers': '{"米":"Yg=="}',
        },
        chats: [original, const Conversation('older', '米', []), other],
      );
      addTearDown(chat.dispose);
      expect(
        await chat.saveRole(const ChatRole('小测', '介绍'), previousName: '米'),
        '已有同名角色',
      );
      expect(chat.current, same(original));
      expect(
        await chat.saveRole(
          const ChatRole(' 纸鸢 ', ' 新介绍 ', category: '常聊'),
          previousName: '米',
        ),
        isNull,
      );
      expect(chat.openId, 'selected');
      expect(chat.activeRole, '纸鸢');
      expect(chat.conversations.last, same(other));
      final saved = await store.write.future.timeout(
        const Duration(seconds: 3),
      );
      final restored = await ChatState.restore(const PreviewStore(), saved);
      addTearDown(restored.dispose);
      expect(restored.conversations.map((entry) => entry.role), [
        '纸鸢',
        '纸鸢',
        '小测',
      ]);
      expect(restored.role('纸鸢').description, '新介绍');
      expect(restored.role('纸鸢').category, '常聊');
      expect(restored.conversationForRole('纸鸢')?.id, 'selected');
      expect(restored.current?.messages.single.dshReply, 'official-step');
      expect(restored.current?.messages.single.text, isEmpty);
      expect(restored.current?.dshSession, 'official-session');
      expect(restored.current?.title, '原来的标题');
      expect(restored.current?.updatedAt, time);
      expect(restored.current?.pinned, isTrue);
      expect(saved['draftRole'], '纸鸢');
      expect(saved['preferredChatByRole'], '{"纸鸢":"selected"}');
      expect(saved['rolePhotos'], '{"纸鸢":"YQ=="}');
      expect(saved['roleCovers'], '{"纸鸢":"Yg=="}');
      expect(chat.rolePhoto('米').value, isNull);
      expect(chat.roleCover('米').value, isNull);
      expect(restored.rolePhoto('纸鸢').value!.encoded, 'YQ==');
      expect(restored.roleCover('纸鸢').value!.encoded, 'Yg==');
    },
  );

  testWidgets('the selected avatar without art uses the blue gradient', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chat = ChatState(
      const PreviewStore(),
      saved: const {'theme': 'Light', 'open': 'test'},
      chats: const [Conversation('test', '小测', [])],
    );
    addTearDown(chat.dispose);
    const screen = ValueKey('drawer-pixels');
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: RelinkApp(chat: chat, version: 'test'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel('聊天记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('聊天记录'));
    await tester.pumpAndSettle();
    final avatar = tester.getRect(
      find
          .descendant(
            of: find.byType(ChatHistory),
            matching: find.byType(RoleAvatar),
          )
          .first,
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(screen),
    );
    final channels = await tester.runAsync(() async {
      final image = boundary.toImageSync();
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final x = avatar.center.dx.round();
        final y = (avatar.top - 2.2).floor();
        final top = (y * image.width + x) * 4;
        final bottom = ((avatar.bottom + 1.2).round() * image.width + x) * 4;
        return (top: bytes.getUint32(top), bottom: bytes.getUint32(bottom));
      } finally {
        image.dispose();
      }
    });
    final top = channels!.top;
    final bottom = channels.bottom;
    expect((top >> 8 & 255) - (top >> 24 & 255), greaterThan(70));
    expect((bottom >> 8 & 255) - (bottom >> 24 & 255), greaterThan(60));
    expect(top, isNot(bottom));
  });

  testWidgets('all roles only animates the circular icon before opening', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chat = ChatState(
      const PreviewStore(),
      saved: const {'theme': 'Light', 'open': 'test'},
      chats: const [Conversation('test', '小测', [])],
    );
    addTearDown(chat.dispose);
    const screen = ValueKey('all-roles-pixels');
    tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: RelinkApp(chat: chat, version: 'test'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel('聊天记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('聊天记录'));
    await tester.pumpAndSettle();
    final label = find.text('全部');
    final button = find.ancestor(of: label, matching: find.byType(InkWell));
    final circle = find.descendant(of: button, matching: find.byType(Material));
    final position = tester.getRect(label);
    final rail = find.byKey(const PageStorageKey('history-role-rail'));
    final railBefore = tester.widget(rail);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(screen),
    );
    Future<void> expectPlainLabelBackground() async {
      await tester.runAsync(() async {
        final image = boundary.toImageSync();
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final x = position.center.dx.round();
          final y = (position.top - 2).round();
          expect(pixels.getUint32((y * image.width + x) * 4), 0xfcfcfcff);
        } finally {
          image.dispose();
        }
      });
    }

    expect(tester.getRect(circle).width, 42);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(position.center);
    await tester.pumpAndSettle();
    await expectPlainLabelBackground();
    await mouse.removePointer();

    final finger = await tester.startGesture(position.center);
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.getRect(circle).width, closeTo(42 * .92, .01));
    expect(tester.getRect(label), position);
    expect(tester.widget(rail), same(railBefore));
    await expectPlainLabelBackground();
    await finger.up();
    await tester.pump();
    expect(find.textContaining('全部角色'), findsNothing);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(find.textContaining('全部角色'), findsOneWidget);
  });

  testWidgets('empty inbox shows a passive label above the dock', (
    tester,
  ) async {
    final chat = ChatState(_SavedChanges());
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    final label = find.text('暂无对话');
    expect(label, findsOneWidget);
    expect(find.text('新对话'), findsNothing);
    final top = tester.getBottomLeft(find.byType(LobbyHeader)).dy;
    final bottom = tester.getTopLeft(find.byType(GlassDock)).dy;
    expect(tester.getCenter(label).dy, closeTo((top + bottom) / 2, 1));
    await tester.tapAt(tester.getCenter(label));
    await tester.pumpAndSettle();
    expect(label, findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('portrait plus starts creation and preserves the chat draft', (
    tester,
  ) async {
    final chat = ChatState(
      _SavedChanges(),
      chats: const [Conversation('current', '小测', [])],
      saved: const {'open': 'current'},
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小测'));
    await tester.pumpAndSettle();
    final field = find.byType(EditableText);
    await tester.enterText(field, '未发的聊天内容');
    final state = tester.state<EditableTextState>(field);
    await tester.tap(find.bySemanticsLabel('打开角色页'));
    await _profileFrames(tester);
    await tester.tap(find.bySemanticsLabel('编辑头像'));
    await _profileFrames(tester);
    await tester.tap(find.text('更换虚拟形象'));
    await _profileFrames(tester);
    await tester.tap(find.bySemanticsLabel('新建动态形象动作'));
    await _profileFrames(tester);
    expect(chat.current?.workId, chat.defaultFolderFor('小测').id);
    expect(chat.current!.messages, isEmpty);
    expect(chat.conversations.single.id, 'current');
    expect(tester.widget<EditableText>(field).controller.text, contains('新增'));
    expect(tester.state<EditableTextState>(field), same(state));
    await tester.tap(find.bySemanticsLabel('聊天记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('聊天'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chat.openId, 'current');
    expect(tester.widget<EditableText>(field).controller.text, '未发的聊天内容');
  });

  testWidgets(
    'chat header uses matching round buttons and anchors the history menu',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      final chat = ChatState(
        _SavedChanges(),
        chats: const [Conversation('current', '小测', [])],
        saved: const {
          'theme': 'Light',
          'contactView': 'grid',
          'customRoles': '[{"name":"纸鸢","description":"一名喜欢读书和散步的角色。"}]',
        },
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      expect(find.text('暂无对话'), findsNothing);
      await tester.tap(find.text('小测'));
      await tester.pumpAndSettle();

      final back = find.bySemanticsLabel('返回');
      expect(
        find.ancestor(of: back, matching: find.byType(MistSurface)),
        findsNothing,
      );
      final left = find.ancestor(of: back, matching: find.byType(Row)).first;
      final portrait = find.bySemanticsLabel('打开角色页');
      expect(tester.getSize(back), const Size.square(48));
      expect(find.bySemanticsLabel('语音通话'), findsNothing);
      final menu = find.bySemanticsLabel('聊天记录');
      expect(tester.getSize(menu), const Size.square(48));
      expect(tester.getCenter(menu).dy, tester.getCenter(back).dy);
      expect(tester.getSize(portrait).width, closeTo(69.02, .01));
      expect(tester.getTopLeft(portrait).dy, 14);
      expect(tester.getTopLeft(back).dy, 14);
      expect(tester.getCenter(portrait).dx, 191);
      await tester.tap(portrait);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('人设'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('关闭角色页'));
      await tester.pumpAndSettle();
      expect(left, findsOneWidget);
      final selected = tester.getRect(menu);
      await tester.longPress(menu);
      await tester.pumpAndSettle();
      final popup = tester.getRect(
        find.byKey(const ValueKey('chat-header-menu')),
      );
      expect(popup.top - selected.bottom, 4);
      expect(popup.right, selected.right);
      expect(popup.width, 162);
      expect(find.text('历史会话'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('新建对话')).dy,
        lessThan(tester.getTopLeft(find.text('历史会话')).dy),
      );
      expect(find.text('装扮美化'), findsOneWidget);
      expect(find.text('角色资料'), findsNothing);
      expect(find.text('复制对话'), findsNothing);
      await tester.tap(find.text('角色详情'));
      await _profileFrames(tester);
      expect(find.text('开场白'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('编辑头像'));
      await _profileFrames(tester);
      await tester.tap(find.text('编辑名称'));
      await _profileFrames(tester);
      await tester.enterText(find.byType(TextFormField), '小测');
      await tester.tap(find.text('保存'));
      await _profileFrames(tester);
      expect(chat.activeRole, '小测');
      await tester.tap(find.bySemanticsLabel('关闭角色页'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(GlassDock),
          matching: find.byKey(const ValueKey(LobbyTab.characters)),
        ),
      );
      await tester.pumpAndSettle();
      final all = find.text('全部');
      final filter = find
          .ancestor(of: all, matching: find.byType(InkWell))
          .first;
      expect(tester.getTopLeft(filter).dx, 16);
      final underline = find.byKey(const ValueKey('lobby-filter-indicator'));
      expect(tester.getSize(underline), const Size(16, 2));
      expect(tester.getSize(filter).height, 44);
      expect(tester.getCenter(all).dy, tester.getCenter(filter).dy);
      TextStyle labelStyle(String name) =>
          DefaultTextStyle.of(tester.element(find.text(name))).style;
      final active = labelStyle('全部');
      final inactive = labelStyle('自建');
      expect(active.fontWeight, FontWeight.w700);
      expect(inactive.fontWeight, FontWeight.w500);
      expect(active.color, isNot(inactive.color));
      final card = find.byKey(const ValueKey('纸鸢'));
      final cover = find
          .descendant(of: card, matching: find.byType(ClipRRect))
          .first;
      final rect = tester.getRect(card);
      expect(
        tester.widget<ClipRRect>(cover).borderRadius,
        BorderRadius.circular(14),
      );
      const cardWidth = (382 - 2 * 14 - 11) / 2;
      expect(rect.width, closeTo(cardWidth, .01));
      expect(tester.getSize(cover).height, closeTo(cardWidth / .75, .01));
      expect(rect.top, tester.getRect(find.byType(LobbyHeader)).bottom + 52);
      expect(
        tester.getRect(find.text('纸鸢')).bottom,
        tester.getRect(cover).bottom - 9,
      );
      expect(find.text('常聊'), findsNothing);
      expect(find.text('长聊'), findsNothing);
      expect(find.text('收藏'), findsNothing);
      await tester.tap(find.text('自建'));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(underline).dx,
        tester.getCenter(find.text('自建')).dx,
      );
      expect(labelStyle('自建').color, active.color);
      expect(labelStyle('全部').color, inactive.color);
      expect(find.text('纸鸢'), findsOneWidget);
      expect(find.text('初音'), findsNothing);
      final header = find.byType(LobbyHeader);
      expect(tester.widget<LobbyHeader>(header).title, '联系人');
      expect(find.byType(ActionGroup), findsNothing);
      final dock = find.byType(GlassDock);
      for (final tab in ['联系人', '模型']) {
        await tester.tap(
          find.descendant(of: dock, matching: find.bySemanticsLabel(tab)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(tester.widget<LobbyHeader>(header).title, tab);
        final drawer = find.descendant(
          of: header,
          matching: find.bySemanticsLabel('侧边栏'),
        );
        expect(tester.getSize(drawer), const Size(44, 44));
        expect(tester.getTopLeft(drawer).dx, 0);
        expect(tester.getCenter(drawer).dx, 22);
      }

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'contact waterfall restores portrait proportions and isolates scrolling and edits',
    (tester) async {
      const scale = 3.0;
      tester.view.devicePixelRatio = scale;
      tester.view.physicalSize = const Size(1146, 1620);
      addTearDown(tester.view.reset);

      final chat = ChatState(
        _SavedChanges(),
        saved: {
          'theme': 'Light',
          'roleGroups': '["画室"]',
          'contactView': 'grid',
        },
      );
      addTearDown(chat.dispose);
      for (final role in [
        const ChatRole(
          '青禾',
          '',
          title: '青禾角色卡',
          category: '画室',
          aspectRatio: .75,
        ),
        const ChatRole(
          '白露',
          '',
          category: '画室',
          aspectRatio: 1.15,
        ),
        const ChatRole(
          '松风',
          '',
          title: '这是一个需要在窄屏自动换行显示的很长很长的角色标题',
          category: '画室',
        ),
        for (var i = 0; i < 27; i++) ChatRole('联系人$i', '', category: '画室'),
      ]) {
        expect(await chat.saveRole(role), isNull);
      }
      const screen = ValueKey('contact-card-screen');
      await tester.pumpWidget(
        RepaintBoundary(
          key: screen,
          child: RelinkApp(chat: chat, version: 'test'),
        ),
      );
      await tester.tap(
        find.descendant(
          of: find.byType(GlassDock),
          matching: find.byKey(const ValueKey(LobbyTab.characters)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('画室'));
      await tester.pumpAndSettle();
      final grid = find.byKey(const PageStorageKey('lobby-roles-画室'));
      final sliver = tester.renderObject<RenderSliverGrid>(
        find.descendant(of: grid, matching: find.byType(SliverGrid)),
      );
      final delegate = sliver.gridDelegate;
      final layout = delegate.getLayout(sliver.constraints);
      final card = find.byKey(const ValueKey('青禾'));
      final name = find.text('青禾');
      final rect = tester.getRect(card);
      final imageFrame = find.descendant(
        of: card,
        matching: find.byType(ClipRRect),
      );
      final imageRect = tester.getRect(imageFrame);
      expect(find.text('青禾角色卡'), findsNothing);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(screen),
      );
      expect(imageRect.width / imageRect.height, closeTo(.75, .001));
      expect(imageRect, rect);
      expect(tester.getRect(name).left, rect.left + 11);
      expect(tester.getRect(name).bottom, rect.bottom - 9);
      expect(tester.widget<Text>(name).style!.color, Colors.white);

      for (final (appearance, background, poster) in [
        (Appearance.light, 0xffffffff, 0xf4f5f7ff),
        (Appearance.dark, 0x0a0a0cff, 0x17181dff),
      ]) {
        chat.setAppearance(appearance);
        await tester.pumpAndSettle();
        expect(sliver.gridDelegate, same(delegate));
        expect(delegate.getLayout(sliver.constraints), same(layout));
        expect(tester.getRect(card), rect);
        final samples = (await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: scale);
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            int pixel(double x, double y) => bytes.getUint32(
              ((y * scale).floor() * image.width + (x * scale).floor()) * 4,
            );

            return [
              pixel(rect.left + .5, rect.top + .5),
              pixel(rect.right - 12, rect.top + 12),
              pixel(rect.right - 24, imageRect.bottom - 2),
            ];
          } finally {
            image.dispose();
          }
        }))!;
        expect(samples.take(2), [background, poster]);
        expect(samples.last, lessThan(poster));
      }

      final photo = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(8, 8);
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return RolePhoto(png.buffer.asUint8List());
        } finally {
          image.dispose();
          picture.dispose();
        }
      }))!;
      final gridBefore = tester.widget(grid);
      final nameBefore = tester.widget(name);
      final neighborBefore = tester.widget(find.byKey(const ValueKey('白露')));
      final priorBuild = debugOnRebuildDirtyWidget;
      var posterBuilds = 0, imageBuilds = 0;
      final cardElement = tester.element(card);
      final imageElement = tester.element(
        find
            .descendant(
              of: card,
              matching: find.byWidgetPredicate(
                (widget) => widget is ValueListenableBuilder<RolePhoto?>,
              ),
            )
            .first,
      );
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        priorBuild?.call(element, builtOnce);
        if (identical(element, cardElement)) posterBuilds++;
        if (identical(element, imageElement)) imageBuilds++;
      };
      try {
        expect(
          await chat.saveRole(
            chat.role('青禾').copyWith(voicePlaybackRate: 1.25),
            previousName: '青禾',
          ),
          isNull,
        );
        await tester.pump();
        expect(imageBuilds, 0);
        expect(chat.role('青禾').voicePlaybackRate, 1.25);
        expect(tester.widget(grid), same(gridBefore));
        expect(delegate.getLayout(sliver.constraints), same(layout));
        final avatar = RolePhoto.restorePhoto(photo.encoded)!;
        expect(
          await chat.saveRole(
            chat.role('青禾'),
            previousName: '青禾',
            photo: avatar,
          ),
          isNull,
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Image>(
                find.descendant(of: card, matching: find.byType(Image)),
              )
              .image,
          same(avatar.image),
        );
        expect(imageBuilds, 0);
        expect(
          await chat.saveRole(
            chat.role('青禾'),
            previousName: '青禾',
            cover: photo,
          ),
          isNull,
        );
        await tester.pumpAndSettle();
        expect(imageBuilds, 1);
        expect(
          await chat.saveRole(
            chat.role('青禾'),
            previousName: '青禾',
            photo: RolePhoto.restorePhoto(photo.encoded)!,
          ),
          isNull,
        );
        await tester.pumpAndSettle();
        expect(imageBuilds, 1);
        expect(posterBuilds, 0);
      } finally {
        debugOnRebuildDirtyWidget = priorBuild;
      }
      final artwork = find.descendant(of: card, matching: find.byType(Image));
      expect(tester.widget<Image>(artwork).image, same(photo.image));
      expect(tester.widget(name), same(nameBefore));
      expect(
        tester.widget(find.byKey(const ValueKey('白露'))),
        same(neighborBefore),
      );

      final scroll = tester.state<ScrollableState>(
        find.descendant(of: grid, matching: find.byType(Scrollable)),
      );
      final previousLayout = debugPrintLayouts;
      final previousPrint = debugPrint;
      final previousPaint = debugOnProfilePaint;
      final posterRender = tester.renderObject(card);
      final posterId = posterRender.toStringShort();
      var scrollBuilds = 0, scrollLayouts = 0, scrollPaints = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        priorBuild?.call(element, builtOnce);
        if (identical(element, cardElement)) scrollBuilds++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true) {
          if (message!.contains(posterId)) scrollLayouts++;
        } else {
          previousPrint(message, wrapWidth: wrapWidth);
        }
      };
      debugOnProfilePaint = (render) {
        previousPaint?.call(render);
        if (identical(render, posterRender)) scrollPaints++;
      };
      try {
        for (final offset in [24.0, 48.0, 0.0]) {
          scroll.position.jumpTo(offset);
          await tester.pump();
          expect(sliver.gridDelegate, same(delegate));
          expect(delegate.getLayout(sliver.constraints), same(layout));
          expect(tester.getRect(card).top, rect.top - offset);
          expect(tester.widget(grid), same(gridBefore));
        }
      } finally {
        debugOnRebuildDirtyWidget = priorBuild;
        debugPrintLayouts = previousLayout;
        debugPrint = previousPrint;
        debugOnProfilePaint = previousPaint;
      }
      expect((scrollBuilds, scrollLayouts, scrollPaints), (0, 0, 0));
      for (var repeat = 0; repeat < 2; repeat++) {
        await tester.tap(find.bySemanticsLabel('排序方式'));
        await tester.pumpAndSettle();
        expect(tester.widget(grid), same(gridBefore));
        await tester.tap(find.bySemanticsLabel('排序方式'));
        await tester.pumpAndSettle();
      }
      tester.view.physicalSize = const Size(960, 1620);
      final dispatcher = tester.platformDispatcher;
      dispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final narrowLayout = sliver.gridDelegate.getLayout(sliver.constraints);
      expect(narrowLayout, isNot(same(layout)));
      expect(tester.getSize(imageFrame).aspectRatio, closeTo(.75, .001));
      expect(tester.widget<Text>(find.text('松风')).maxLines, 1);
      dispatcher.textScaleFactorTestValue = 1.6;
      await tester.pumpAndSettle();
      expect(
        sliver.gridDelegate.getLayout(sliver.constraints),
        same(narrowLayout),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'contact list remembers mode and filters flat rows without saving on restore',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      addTearDown(tester.view.reset);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('app.rp.preview/platform');
      final settings = <String, Object?>{
        'roleGroups': '["收藏","自建","工作室"]',
        'customRoles': '''[
          {"name":"青禾","description":"","category":"自建"},
          {"name":"白露","description":"","category":"自建"},
          {"name":"松竹","description":"","category":"工作室"},
          {"name":"候鸟","description":"角色的原始设定","category":"收藏"}
        ]''',
      };
      final writes = <Map<String, Object?>>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'load':
            return settings;
          case 'save':
            final change = (call.arguments as Map).cast<String, Object?>();
            writes.add(change);
            settings.addAll(change);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final contacts = find.descendant(
        of: find.byType(GlassDock),
        matching: find.byKey(const ValueKey(LobbyTab.characters)),
      );
      final list = find.byKey(const PageStorageKey('lobby-contact-list-全部'));
      final gridButton = find.bySemanticsLabel('画廊视图');
      final listButton = find.bySemanticsLabel('列表视图');
      final thumb = find.byKey(const ValueKey('contact-thumb'));
      final selfCreated = find.byKey(const ValueKey('青禾'));
      final workspace = find.byKey(const ValueKey('松竹'));
      final formerFavorite = find.byKey(const ValueKey('候鸟'));
      const captureKey = ValueKey('contacts-toolbar-capture');
      Future<ChatState> launch() async {
        final chat = await ChatState.load(const PreviewStore());
        addTearDown(chat.dispose);
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: RelinkApp(chat: chat, version: 'test'),
          ),
        );
        await tester.tap(contacts);
        await tester.pumpAndSettle();
        return chat;
      }

      final initial = await launch();
      expect(list, findsOneWidget);
      expect(selfCreated, findsOneWidget);
      expect(initial.role('候鸟').description, '角色的原始设定');
      expect(initial.role('候鸟').category, isEmpty);
      expect(initial.roleGroups.value, ['自建', '工作室']);
      expect(initial.saveRoleGroup('收藏'), isNotNull);
      expect(writes, isEmpty);
      expect(workspace, findsOneWidget);
      expect(formerFavorite, findsOneWidget);
      expect(find.text('全部伙伴'), findsNothing);
      expect(find.text('暂无设定'), findsNWidgets(3));
      expect(find.text('角色的原始设定'), findsOneWidget);
      expect(find.byKey(const ValueKey('recent-contacts')), findsNothing);
      final bounds = tester.getRect(gridButton);
      final sort = find.bySemanticsLabel('排序方式');
      expect(bounds.top, tester.getRect(find.byType(LobbyHeader)).bottom);
      expect(tester.getTopLeft(list).dy, bounds.bottom);
      expect(bounds.size, const Size(37, 44));
      expect(tester.getSize(listButton), bounds.size);
      expect(tester.getSize(sort), const Size(34, 44));
      expect(tester.getRect(sort).right, 304);
      expect(tester.getRect(sort).left, tester.getRect(listButton).right + 8);
      expect(tester.getSize(thumb), const Size(34, 28));
      expect(tester.getRect(thumb).left, bounds.left + 37);
      expect(find.text('收藏'), findsNothing);
      await tester.tap(listButton);
      await tester.pumpAndSettle();
      expect(writes, isEmpty);
      Future<void> tapButtonCorner(Finder button) async {
        await tester.tapAt(tester.getTopLeft(button) + const Offset(3, 3));
        await tester.pumpAndSettle();
      }

      await tapButtonCorner(gridButton);
      expect(tester.getRect(thumb).left, bounds.left + 3);
      expect(list, findsNothing);
      expect(formerFavorite, findsOneWidget);
      expect(writes, [
        {'contactView': 'grid'},
      ]);

      await tapButtonCorner(sort);
      final sortPanel = find.byKey(const ValueKey('character-sort-panel'));
      expect(sortPanel, findsOneWidget);
      await tapButtonCorner(sort);
      expect(sortPanel, findsNothing);
      await tapButtonCorner(sort);
      await tester.tap(find.text('我的分组'));
      await tester.pumpAndSettle();
      expect(find.text('新建'), findsOneWidget);
      expect(find.text('收藏'), findsNothing);
      await tester.tap(find.text('全部').last);
      await tester.pumpAndSettle();
      expect(find.text('我的分组'), findsNothing);

      Future<int?> toolbarPixel() => tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(captureKey),
        );
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return bytes.getUint32(
            (bounds.center.dy.toInt() * image.width +
                    bounds.left.toInt() +
                    10) *
                4,
          );
        } finally {
          image.dispose();
        }
      });

      final gallery = find.byKey(const PageStorageKey('lobby-roles-全部'));
      final gridBefore = tester.widget(gallery);
      final base = await toolbarPixel();
      expect(base, 0xffffffff);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: bounds.center);
      await tester.pumpAndSettle(const Duration(milliseconds: 900));
      expect(find.text('切换视图'), findsNothing);
      expect(await toolbarPixel(), base);
      expect(tester.widget(gallery), same(gridBefore));
      await mouse.down(bounds.center);
      await tester.pumpAndSettle(const Duration(milliseconds: 900));
      expect(find.text('切换视图'), findsNothing);
      expect(await toolbarPixel(), base);
      expect(tester.widget(gallery), same(gridBefore));
      await mouse.cancel();
      await mouse.removePointer();

      await tapButtonCorner(listButton);
      expect(list, findsOneWidget);
      expect(tester.getRect(gridButton), bounds);
      expect(selfCreated, findsOneWidget);
      expect(workspace, findsOneWidget);
      expect(formerFavorite, findsOneWidget);
      expect(writes, [
        {'contactView': 'grid'},
        {'contactView': 'list'},
      ]);
      await tester.tap(find.text('自建'));
      await tester.pumpAndSettle();
      expect(selfCreated, findsOneWidget);
      expect(workspace, findsNothing);
      expect(formerFavorite, findsNothing);
      await tester.tap(find.byKey(const ValueKey(LobbyTab.messages)));
      await tester.pumpAndSettle();
      await tester.tap(contacts);
      await tester.pumpAndSettle();
      expect(workspace, findsNothing);
      expect(selfCreated, findsOneWidget);
      expect(writes, hasLength(2));
      await tester.pumpWidget(const SizedBox());
      final chat = await launch();
      expect(list, findsOneWidget);
      expect(workspace, findsOneWidget);
      expect(writes, hasLength(2));
      expect(chat.saveRoleGroup('画室', previous: '工作室'), isNull);
      await tester.pumpAndSettle();
      expect(workspace, findsOneWidget);
      expect(writes.last['roleGroups'], '["自建","画室"]');
      expect(writes.last, isNot(contains('expandedContactGroups')));
      await tapButtonCorner(gridButton);
      final priorWrites = writes.length;
      await tester.pumpWidget(const SizedBox());
      await launch();
      expect(list, findsNothing);
      expect(gallery, findsOneWidget);
      expect(writes, hasLength(priorWrites));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('contact rows isolate scrolling and persona edits', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(378, 812);
    addTearDown(tester.view.reset);
    final chat = ChatState(
      _SavedChanges(),
      saved: const {
        'customRoles': r'''[
          {"name":"联系人0","description":"  安静的画师\n喜欢花草  "},
          {"name":"联系人1","description":"   ","opening":"这是开场白"}
        ]''',
      },
      chats: [
        for (var i = 0; i < 40; i++)
          Conversation('i$i', '联系人$i', const [
            Message('first', '聊天预览', user: false),
          ], updatedAt: DateTime(2026, 1, 1, 0, 40 - i)),
      ],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(LobbyTab.characters)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recent-contacts')), findsNothing);
    final row = find.byKey(const ValueKey('联系人0'));
    final header = find.byType(LobbyHeader);
    final list = find.byKey(const PageStorageKey('lobby-contact-list-全部'));
    final avatar = find.descendant(of: row, matching: find.byType(RoleAvatar));
    final title = find.text('联系人0');
    final summary = find.text('安静的画师 喜欢花草');
    final second = find.byKey(const ValueKey('联系人1'));
    final empty = find.descendant(of: second, matching: find.text('暂无设定'));
    expect(empty, findsOneWidget);
    expect(find.text('聊天预览'), findsNothing);
    expect(find.text('这是开场白'), findsNothing);
    expect(tester.getSize(avatar), const Size.square(44));
    expect(tester.getRect(avatar).left, 16);
    expect(tester.getRect(row).top, tester.getRect(list).top + 2);
    expect(tester.getSize(row).height, 58);
    expect(tester.getRect(second).top, tester.getRect(row).bottom);
    expect(tester.getRect(title).left, 16 + 44 + 13);
    expect(tester.getRect(summary).left, tester.getRect(title).left);
    expect(tester.getRect(summary).top, tester.getRect(title).bottom + 2);
    final style = tester.widget<Text>(title).style!;
    expect((style.fontSize, style.fontWeight), (15, FontWeight.w500));
    final subtitle = tester.widget<Text>(summary);
    expect(
      (subtitle.style!.fontSize, subtitle.maxLines, subtitle.overflow),
      (12, 1, TextOverflow.ellipsis),
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    final elements = {
      for (final finder in [list, header, row, summary, empty])
        tester.element(finder),
    };
    final renders = {
      for (final finder in [header, row, summary, empty])
        tester.renderObject(finder),
    };
    final ids = renders.map((render) => render.toStringShort()).toList();
    final onBuild = debugOnRebuildDirtyWidget,
        onPaint = debugOnProfilePaint,
        printLayouts = debugPrintLayouts,
        log = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (element, built) {
      if (elements.contains(element)) builds++;
      onBuild?.call(element, built);
    };
    debugOnProfilePaint = (render) {
      if (renders.contains(render)) paints++;
      onPaint?.call(render);
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('Laying out') == true) {
        if (ids.any(message!.contains)) layouts++;
      } else {
        log(message, wrapWidth: wrapWidth);
      }
    };
    try {
      for (final offset in [24.0, 90.0, 210.0, 0.0]) {
        position.jumpTo(offset);
        await tester.pump();
        expect(position.pixels, offset);
      }
    } finally {
      debugOnRebuildDirtyWidget = onBuild;
      debugOnProfilePaint = onPaint;
      debugPrintLayouts = printLayouts;
      debugPrint = log;
    }
    expect((builds, layouts, paints), (0, 0, 0));
    final previousList = tester.widget(list);
    final previousEmpty = tester.widget(empty);
    final previousAvatar = tester.widget(avatar);
    expect(
      await chat.saveRole(
        chat.role('联系人0').copyWith(description: '新的设定' * 1000),
        previousName: '联系人0',
      ),
      isNull,
    );
    await tester.pumpAndSettle();
    expect(summary, findsNothing);
    final updated = find.text('新的设定' * 25);
    expect(updated, findsOneWidget);
    final currentSummary = tester.widget(updated);
    chat.togglePin('i0');
    await tester.pumpAndSettle();
    expect(tester.widget(updated), same(currentSummary));
    expect(tester.widget(avatar), same(previousAvatar));
    expect(tester.widget(empty), same(previousEmpty));
    expect(tester.widget(list), same(previousList));
    expect(tester.getSize(row).height, 58);
    await tester.tap(avatar);
    await _profileFrames(tester);
    expect(find.text('人设'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('character gallery sorts real roles and manages their groups', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(382, 812);
    addTearDown(tester.view.reset);
    final store = _SavedChanges();
    final chat = ChatState(
      store,
      saved: const {
        'contactView': 'grid',
        'roleGroups': '["工作室","常聊","自建"]',
        'preferredChatByRole': '{"竹":"chat-bamboo"}',
        'customRoles': '''[
          {"name":"桃","title":"桃的立绘","description":"介绍乙","category":"工作室","author":"作者乙","aspectRatio":0.75},
          {"name":"竹","description":"介绍甲","category":"工作室","author":"作者甲","aspectRatio":1.1},
          {"name":"松","description":"介绍丙","category":"自建","aspectRatio":0.8}
        ]''',
      },
      chats: [
        Conversation(
          'chat-peach',
          '桃',
          const [],
          updatedAt: DateTime(2026, 11, 1),
        ),
        Conversation(
          'chat-bamboo',
          '竹',
          const [],
          updatedAt: DateTime(2026, 12, 1),
        ),
        Conversation('newer', '竹', const [], updatedAt: DateTime(2026, 12, 2)),
      ],
    );
    addTearDown(chat.dispose);
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ProviderScope(child: child!),
        home: Lobby(
          chat: chat,
          version: 'test',
          onOpenChat: (context, {id, role, prompt}) async {
            opened = id ?? role;
            await Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    Scaffold(appBar: AppBar(title: const Text('测试聊天'))),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(GlassDock),
        matching: find.byKey(const ValueKey(LobbyTab.characters)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('作者甲'), findsNothing);
    expect(find.text('介绍甲'), findsNothing);
    expect(find.text('桃的立绘'), findsNothing);
    expect(find.text('常聊'), findsNothing);
    final gallery = find.byKey(const PageStorageKey('lobby-roles-全部'));
    Rect card(String name) => tester.getRect(
      find.descendant(of: gallery, matching: find.byKey(ValueKey(name))),
    );
    expect(card('竹').left, lessThan(card('桃').left));
    expect(card('竹').height, lessThan(card('桃').height));
    expect(card('松').top, closeTo(card('竹').bottom + 12, .001));
    expect(card('松').left, card('竹').left);

    final sortButton = find.bySemanticsLabel('排序方式');
    final sortPanel = find.byKey(const ValueKey('character-sort-panel'));
    double panelOpacity() => tester
        .widget<Opacity>(
          find.ancestor(of: sortPanel, matching: find.byType(Opacity)).first,
        )
        .opacity;
    final panelTop = tester.getRect(find.byType(LobbyHeader)).bottom + 40;
    await tester.tap(sortButton);
    await tester.pump();
    final initialPanel = tester.getRect(sortPanel);
    expect(initialPanel.width, closeTo(184 * .92, .001));
    expect(initialPanel.right, 382 - 14);
    expect(initialPanel.top, closeTo(panelTop - 4, .001));
    expect(panelOpacity(), 0);
    await tester.pump(const Duration(milliseconds: 60));
    final progress = const Cubic(.2, .8, .2, 1).transform(.3);
    expect(
      tester.getRect(sortPanel).width,
      closeTo(184 * (.92 + .08 * progress), .001),
    );
    expect(panelOpacity(), closeTo(progress.clamp(0, 1), .001));
    await tester.pump(const Duration(milliseconds: 140));
    expect(
      tester.getRect(sortPanel),
      Rect.fromLTWH(382 - 14 - 184, panelTop, 184, 188),
    );
    expect(panelOpacity(), 1);
    expect(find.text('最近聊过'), findsOneWidget);
    await tester.tap(find.text('最近添加'));
    await tester.pump();
    expect(sortPanel, findsNothing);
    await tester.pumpAndSettle();
    expect(card('松').left, lessThan(card('竹').left));
    await tester.tap(sortButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('按名称排序'));
    await tester.pumpAndSettle();
    expect(card('松').left, lessThan(card('桃').left));
    expect(card('竹').left, card('松').left);

    final view = find.bySemanticsLabel('列表视图');
    final toolbarRect = tester.getRect(view);
    await tester.tap(view);
    await tester.pumpAndSettle();
    expect(tester.getRect(view), toolbarRect);
    expect(gallery, findsNothing);
    expect(find.byKey(const ValueKey('桃')), findsOneWidget);
    final list = find.byKey(const PageStorageKey('lobby-contact-list-全部'));
    expect(find.byKey(const ValueKey('recent-contacts')), findsNothing);
    expect(find.text('介绍甲'), findsOneWidget);
    expect(find.byKey(const ValueKey('松')), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('工作室')), findsNothing);
    await tester.tap(find.text('介绍甲'));
    await tester.pumpAndSettle();
    expect(opened, 'chat-bamboo');
    await tester.pageBack();
    await tester.pumpAndSettle();
    opened = null;
    await tester.tap(find.bySemanticsLabel('搜索角色'));
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    await tester.enterText(search, '桃的立绘');
    await tester.pumpAndSettle();
    expect(find.text('搜索结果'), findsNothing);
    expect(find.text('介绍乙'), findsOneWidget);
    expect(find.byKey(const ValueKey('桃')), findsOneWidget);
    expect(find.byKey(const ValueKey('竹')), findsNothing);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editable),
    );
    expect(find.byKey(const ValueKey('竹')), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('画廊视图'));
    await tester.pumpAndSettle();
    expect(tester.getRect(view), toolbarRect);
    expect(gallery, findsOneWidget);

    await tester.longPress(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '新画廊');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(chat.roleGroups.value.last, '新画廊');
    expect(find.text('该分组暂无联系人'), findsOneWidget);
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(
      tester.getCenter(find.text('新画廊').last),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(tester.getCenter(find.text('自建').last));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(chat.roleGroups.value, ['工作室', '新画廊', '自建']);
    await tester.tap(find.text('工作室').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '画室');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(chat.role('桃').category, '画室');
    await tester.tap(find.bySemanticsLabel('删除分组 画室'));
    await tester.pumpAndSettle();
    expect(chat.role('桃').category, isEmpty);
    expect(chat.conversationForRole('桃')?.id, 'chat-peach');
    final restored = ChatState(
      store,
      saved: store.saved,
      chats: chat.conversations,
    );
    addTearDown(restored.dispose);
    expect(restored.roleGroups.value, ['新画廊', '自建']);
    expect(restored.role('桃').category, isEmpty);
    expect(restored.role('桃').toJson(), isNot(contains('author')));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('桃')));
    await _profileFrames(tester);
    expect(find.text('人设'), findsOneWidget);
    expect(opened, isNull);
    Future<void> more() async {
      await tester.tap(find.bySemanticsLabel('更多角色操作'));
      await _profileFrames(tester);
    }

    await more();
    expect(find.text('封面'), findsNothing);
    expect(find.text('发消息'), findsNothing);
    expect(find.text('作者'), findsNothing);
    for (final label in ['分组', '分享角色', '下载角色卡', '删除角色']) {
      expect(find.text(label), findsOneWidget);
    }
    final group = find.text('分组');
    await tester.ensureVisible(group);
    await tester.tap(group);
    await _profileFrames(tester);
    expect(find.byTooltip('关闭'), findsNothing);
    expect(
      tester.getCenter(find.text('分组')).dx,
      closeTo(tester.getCenter(find.byType(BottomSheet)).dx, .01),
    );
    expect(find.byType(BottomSheet), findsOneWidget);
    final selectedGroup = find.ancestor(
      of: find.text('未分组'),
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.selected == true,
      ),
    );
    expect(selectedGroup, findsOneWidget);
    await tester.tap(find.text('新画廊'));
    await _profileFrames(tester);
    expect(chat.role('桃').category, '新画廊');
    final chatButton = find.bySemanticsLabel('发消息');
    final menu = find.bySemanticsLabel('更多角色操作');
    expect(tester.getCenter(chatButton).dy, tester.getCenter(menu).dy);
    expect(
      tester.getCenter(chatButton).dx,
      lessThan(tester.getCenter(menu).dx),
    );
    await tester.tap(chatButton);
    await _profileFrames(tester);
    expect(opened, 'chat-peach');
    expect(find.text('测试聊天'), findsOneWidget);
    await tester.pageBack();
    await _profileFrames(tester);
    expect(find.text('人设'), findsOneWidget);
    await more();
    expect(find.text('新画廊'), findsNothing);
    await tester.tap(group);
    await _profileFrames(tester);
    expect(find.text('新画廊'), findsOneWidget);
  });

  test('empty catalogs do not supply a sample character', () async {
    final chat = ChatState(_SavedChanges());
    addTearDown(chat.dispose);
    expect(chat.roles, isEmpty);
    expect(chat.activeRole, 'AI');
    expect(chat.roleOpening(previewRole), isNull);
    expect(await chat.saveRole(const ChatRole('小测', '')), isNull);
    chat.newConversation('小测');
    await chat.deleteRole('小测');
    expect(chat.roles, isEmpty);
    expect(chat.activeRole, previewRole.name);
    expect(chat.conversations, isEmpty);
  });

  test(
    'deleting a role removes its records in one write and keeps other roles',
    () async {
      final store = _RoleWriteStore();
      const other = Conversation('other', '竹', []);
      final chat = ChatState(
        store,
        saved: const {
          'open': 'selected',
          'draftRole': '桃',
          'customRoles':
              '[{"name":"桃","description":""},{"name":"竹","description":""}]',
          'preferredChatByRole': '{"桃":"selected","竹":"other"}',
        },
        chats: [
          const Conversation('selected', '桃', []),
          const Conversation('older', '桃', []),
          other,
        ],
      );
      addTearDown(chat.dispose);
      await chat.deleteRole('桃');
      final saved = await store.write.future;
      expect(chat.roles.map((role) => role.name), isNot(contains('桃')));
      expect(chat.conversations.single, same(other));
      expect(chat.current, isNull);
      expect(chat.activeRole, '竹');
      expect(
        decodeConversations(
          saved['chats'] as String,
        ).map((record) => record.id),
        ['other'],
      );
      expect(saved['preferredChatByRole'], '{"竹":"other"}');
    },
  );
}

class _SavedChanges extends PreviewStore {
  Map<String, Object?> saved = {};

  @override
  Future<void> save(Map<String, Object?> changed) async =>
      saved.addAll(changed);
}

class _RoleWriteStore extends PreviewStore {
  final write = Completer<Map<String, Object?>>();

  @override
  Future<void> save(Map<String, Object?> changed) async =>
      write.complete(changed);
}

Future<void> _profileFrames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 480));
}
