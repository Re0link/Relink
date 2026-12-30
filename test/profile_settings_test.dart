import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as videos;
import 'package:relink/companion_icons.dart';
import 'package:relink/companion_document.dart';
import 'package:relink/reply_mode_segment.dart';
import 'package:relink/relink_dialog.dart';
import 'package:relink/avatar_crop.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/composer.dart' show keyboardChannel;

import 'package:relink/design_widgets.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/profile_settings.dart';
import 'package:relink/model_settings.dart';
import 'package:relink/settings.dart';
import 'package:relink/glass_dock.dart';
import 'package:relink/lobby.dart';
import 'package:relink/main.dart';
import 'package:relink/role_photo.dart';
import 'package:relink/role_card.dart';
import 'package:relink/role_catalog.dart' show ChatRole;
import 'package:relink/voice_account.dart' show RoleVoiceSelection;
import 'package:relink/role_profile.dart';
import 'package:relink/user_profile.dart';
import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> frames(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('voice setup returns to the original lobby models tab', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.reset);
    final chat = ChatState(
      _RolePhotoStore(),
      saved: const {'customRoles': '[{"name":"小雨","description":""}]'},
      chats: const [
        Conversation('one', '小雨', [Message('a', '你好', user: true)]),
      ],
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await frames(tester);
    final lobby = tester.state(find.byType(Lobby));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await frames(tester);
    }

    void checkModels() {
      expect(tester.state(find.byType(Lobby)), same(lobby));
      expect(
        tester.widget<GlassDock>(find.byType(GlassDock)).selected,
        LobbyTab.models,
      );
      expect(find.byType(ModelSettingsPage), findsOneWidget);
      expect(find.bySemanticsLabel('侧边栏'), findsOneWidget);
      expect(find.text('模型配置'), findsNothing);
      expect(Navigator.canPop(tester.element(find.byType(GlassDock))), isFalse);
    }

    final setup = find.text('去模型添加语音服务');
    await tap(find.text('小雨'));
    await tap(find.bySemanticsLabel('打开角色页'));
    await tap(find.bySemanticsLabel('声音'));
    await tap(setup);
    checkModels();

    await tap(find.byKey(const ValueKey(LobbyTab.characters)));
    await tap(find.bySemanticsLabel('小雨的资料'));
    await tap(find.bySemanticsLabel('声音'));
    await tap(setup);
    checkModels();

    await tap(find.byKey(const ValueKey(LobbyTab.characters)));
    await tap(find.bySemanticsLabel('添加角色'));
    await tap(find.bySemanticsLabel('声音'));
    await tap(setup);
    checkModels();

    await tap(find.byKey(const ValueKey(LobbyTab.characters)));
    await tap(find.bySemanticsLabel('添加角色'));
    await tap(find.bySemanticsLabel('编辑头像'));
    await tap(find.text('编辑名称'));
    await tester.enterText(find.byType(TextFormField), '纸鸢');
    await tap(find.text('保存'));
    await tap(find.bySemanticsLabel('声音'));
    await tap(setup);
    await tap(find.text('继续编辑'));
    expect(find.text('纸鸢'), findsOneWidget);
    await tap(setup);
    await tap(find.text('放弃修改'));
    checkModels();
    expect(chat.roles.single.name, '小雨');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'unnamed portrait draft opens a prefilled work chat without a name sheet',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 900);
      addTearDown(tester.view.reset);
      final chat = ChatState(_RolePhotoStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey(LobbyTab.characters)));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('添加角色'));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('编辑头像'));
      await frames(tester);
      await tester.tap(find.text('更换虚拟形象'));
      await frames(tester);
      await tester.tap(find.text('动态形象'));
      await frames(tester);
      await tester.tap(find.text('AI 生成此动作'));
      await frames(tester);
      await frames(tester);
      expect(find.text('编辑名称'), findsNothing);
      expect(chat.roles.single.name, '未命名角色');
      expect(chat.activeRole, '未命名角色');
      expect(chat.current?.workId, chat.defaultFolderFor('未命名角色').id);
      expect(chat.current!.messages, isEmpty);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.controller.text, contains('待机'));
      expect(field.controller.text, contains('填空卡'));
      expect(field.controller.text, isNot(contains('自然眨眼')));
      expect(
        field.controller.selection.baseOffset,
        field.controller.text.length,
      );
      expect(field.focusNode.hasFocus, isTrue);
      await tester.binding.handlePopRoute();
      await frames(tester);
      expect(find.byType(RoleProfile), findsNothing);
      expect(find.byType(Lobby), findsOneWidget);
    },
  );

  test(
    'global portrait sizes survive Android settings save and restore',
    () async {
      final android = File(
        'android/app/src/main/kotlin/app/rp/relink/MainActivity.kt',
      ).readAsStringSync();
      final keys = RegExp(
        r'val storedKeys\s*=\s*setOf\(([^)]*)\)',
      ).firstMatch(android)!.group(1)!;
      final store = _RolePhotoStore();
      var chat = ChatState(store);
      addTearDown(() => chat.dispose());
      for (final mode in ReplyMode.values) {
        expect(chat.displayFor(mode).value.names, isFalse);
      }
      expect(chat.showChatAvatars.value, isFalse);
      chat.setShowChatAvatars(true);
      chat.setShowChatAvatars(true);
      await Future<void>.delayed(Duration.zero);
      expect(store.writes, [
        {'showChatAvatars': 'true'},
      ]);
      expect(keys, contains('"showChatAvatars"'));
      for (final size in [44.0, 56.0, 80.0, 0.0, 68.0]) {
        final writes = store.writes.length;
        chat.setPortraitSize(size);
        chat.setPortraitSize(size);
        await Future<void>.delayed(Duration.zero);
        expect(store.writes, hasLength(writes + 1));
        final change = store.writes.last;
        expect(change, {'portraitSize': size.toInt().toString()});
        expect(keys, contains('"${change.keys.single}"'));
        chat.dispose();
        chat = await ChatState.restore(store, store.saved);
        expect(chat.portraitSize.value, size);
        expect(chat.showChatAvatars.value, isTrue);
      }
    },
  );

  testWidgets(
    'video crop keeps one player and saves the framing and trim per slot',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final store = _RolePhotoStore();
      final chat = _AccountRoleChat(
        store,
        saved: const {
          'customRoles':
              '[{"name":"纸鸢","description":"","motion":"dynamic","clips":{"idle":"idle.mp4","working":"work.webm"}}]',
        },
      );
      addTearDown(chat.dispose);
      final previous = videos.VideoPlayerPlatform.instance;
      final video = _CropVideo();
      videos.VideoPlayerPlatform.instance = video;
      const platform = MethodChannel('app.rp.preview/platform');
      const portrait = MethodChannel('relink/portrait');
      final messenger = tester.binding.defaultBinaryMessenger;
      final openings = <Map>[];
      final thumbnails = <Object>[];
      var strips = 0;
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'resourceThumbnail')
          thumbnails.add(call.arguments as Object);
        if (call.method == 'portraitFilmstrip') {
          strips++;
          return List.filled(8, null);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(portrait, (call) async {
        if (call.method != 'open') return null;
        openings.add(call.arguments as Map);
        return {'texture': openings.length, 'ratio': 16 / 9};
      });
      addTearDown(() {
        videos.VideoPlayerPlatform.instance = previous;
        messenger.setMockMethodCallHandler(platform, null);
        messenger.setMockMethodCallHandler(portrait, null);
      });
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await frames(tester);
      }

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: RoleProfile(chat, role: chat.role('纸鸢'))),
        ),
      );
      await frames(tester);
      await tap(find.bySemanticsLabel('编辑头像'));
      await tap(find.text('更换虚拟形象'));
      await tap(find.bySemanticsLabel('裁剪视频'));
      final view = find.byKey(const ValueKey('video-crop-viewport'));
      final strip = find.byKey(const ValueKey('video-crop-strip'));
      final zoom = find.byKey(const ValueKey('video-crop-zoom'));
      expect(view, findsOneWidget);
      final screen = tester.widget(view);
      final surface = find.byKey(const ValueKey('crop-test-player'));
      final preview = tester.widget(surface);
      final initial = tester.getRect(surface);
      expect(initial.height, closeTo(tester.getSize(view).height, 0.01));
      expect(initial.width, closeTo(initial.height * 16 / 9, 0.01));
      final element = tester.element(surface);
      final render = tester.renderObject(surface);
      final id = render.toStringShort();
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts;
      final oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e == element) builds++;
      };
      debugOnProfilePaint = (object) {
        if (object == render) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null && message.startsWith('Laying out')) {
          if (message.contains(id)) layouts++;
        } else {
          oldPrint(message, wrapWidth: wrapWidth);
        }
      };
      try {
        final start = tester.getCenter(view);
        final left = await tester.startGesture(start - const Offset(40, 0));
        final right = await tester.startGesture(start + const Offset(40, 0));
        for (int i = 1; i <= 6; i++) {
          await left.moveBy(const Offset(-10, 0));
          await right.moveBy(const Offset(10, 0));
          await tester.pump();
        }
        await left.up();
        await right.up();
        final slider = tester.widget(zoom);
        await tester.drag(view, const Offset(55, 32));
        await tester.pump();
        expect(tester.widget(zoom), same(slider));
        expect(tester.getRect(surface).height, greaterThan(initial.height));
        final rect = tester.getRect(strip);
        final scroll = await tester.startGesture(
          Offset(rect.left + 8, rect.center.dy),
        );
        final gate = video.block = Completer<void>();
        for (int i = 0; i < 6; i++) {
          await scroll.moveBy(Offset((rect.width - 32) / 30, 0));
          await tester.pump();
        }
        await scroll.up();
        expect(video.seeks.length, 1);
        gate.complete();
        await tester.pump();
        expect(video.seeks, [333, 2000]);
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
      }
      expect((builds, layouts, paints), (0, 0, 0));
      final rect = tester.getRect(strip);
      await tester.dragFrom(
        Offset(rect.right - 8, rect.center.dy),
        Offset(-(rect.width - 32) / 5, 0),
      );
      await tester.pump();
      expect(find.text('开始 0:02.00'), findsOneWidget);
      expect(find.text('结束 0:08.00'), findsOneWidget);
      expect(video.creates, 1);
      expect(strips, 1);
      expect(tester.widget(view), same(screen));
      expect(tester.widget(surface), same(preview));
      final framing = tester.getRect(surface);
      await tester.tapAt(rect.center);
      await tester.pump();
      expect(video.seeks.last, 5000);
      await tap(find.byTooltip('播放选段'));
      expect(find.byTooltip('暂停'), findsOneWidget);
      video.position = const Duration(milliseconds: 8050);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(video.seeks.last, 8000);
      await tap(find.byTooltip('播放选段'));
      expect(video.seeks.last, 2000);
      await tap(find.byTooltip('暂停'));
      await tap(find.text('完成'));
      expect(chat.role('纸鸢').clipCrops, isEmpty);
      expect(thumbnails.whereType<Map>().single['startMs'], 2000);
      expect(openings.last['startMs'], 2000);
      expect(openings.last['endMs'], 8000);
      await tap(find.bySemanticsLabel('裁剪视频'));
      expect(tester.getRect(surface), framing);
      expect(find.text('开始 0:02.00'), findsOneWidget);
      await tap(find.text('重置'));
      expect(find.text('开始 0:00.00'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await frames(tester);
      await tap(find.text('保存生效'));
      final restored = await ChatState.restore(store, store.saved);
      final role = restored.role('纸鸢');
      expect(role.clips, {'idle': 'idle.mp4', 'working': 'work.webm'});
      expect(role.clipCrops.keys, ['idle']);
      final crop = role.clipCrops['idle']!;
      expect(crop.zoom, greaterThan(1));
      expect(crop.x, lessThan(0));
      expect(crop.y, lessThan(0));
      expect((crop.startMs, crop.endMs), (2000, 8000));
      expect(video.creates, 2);
      expect(video.disposals, 2);
      restored.dispose();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'portrait studio previews real slots without adding plugin actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      final store = _RolePhotoStore();
      final original = (await tester.runAsync(_twoColorPhoto))!;
      final chat = _AccountRoleChat(
        store,
        saved: {
          'rolePhotos': jsonEncode({'纸鸢': base64Encode(original)}),
          'customRoles':
              '[{"name":"纸鸢","description":"","motion":"dynamic","clips":{"idle":"idle.mp4","working":"work.mp4","shy":"shy.mp4","翻书":"read.mp4"},"portraitBindings":{"memory":"翻书"}}]',
        },
      );
      addTearDown(chat.dispose);
      final music = chat.portraitSignals.register(
        'player',
        'playing',
        '播放器 · 播放中',
      );
      addTearDown(music.dispose);
      final thumbs = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      const platform = MethodChannel('app.rp.preview/platform');
      const portrait = MethodChannel('relink/portrait');
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'resourceThumbnail')
          thumbs.add(call.arguments as String);
        return null;
      });
      messenger.setMockMethodCallHandler(
        paths,
        (call) async => Directory.systemTemp.path,
      );
      messenger.setMockMethodCallHandler(
        portrait,
        (call) async =>
            call.method == 'open' ? {'texture': 1, 'ratio': 1.0} : null,
      );
      addTearDown(() {
        for (final channel in [platform, portrait, paths]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      });
      await tester.pumpWidget(
        MaterialApp(home: RoleProfile(chat, role: chat.role('纸鸢'))),
      );
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('编辑头像'));
      await frames(tester);
      await tester.tap(find.text('更换虚拟形象'));
      await frames(tester);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('动态形象'), findsOneWidget);
      expect(find.text('播放器 · 播放中'), findsNothing);
      expect(find.text('自定义动作'), findsNothing);
      expect(find.text('绑定'), findsNothing);
      expect(find.text('2/2'), findsOneWidget);
      expect(find.text('1/8'), findsOneWidget);
      final create = find.bySemanticsLabel('新建动态形象动作');
      expect(create, findsOneWidget);
      expect(
        tester.getCenter(create).dy,
        tester.getCenter(find.bySemanticsLabel('运行中').first).dy,
      );
      for (final name in ['唤醒', '纪念瞬间', '休眠', '翻书']) {
        expect(find.textContaining(name), findsNothing);
      }
      expect(find.text('2/2'), findsOneWidget);
      expect(chat.role('纸鸢').clips['idle'], 'idle.mp4');
      await tester.tap(find.bySemanticsLabel('移除素材'));
      await frames(tester);
      expect(find.text('1/2'), findsOneWidget);
      void checkBasicPage() {
        expect(find.text('AI 制作'), findsNothing);
        final header = find.ancestor(
          of: find.text('动态形象'),
          matching: find.byType(NavigationToolbar),
        );
        final bar = tester.getRect(header.first);
        final tabs = tester.getRect(
          find
              .ancestor(of: find.text('动态形象'), matching: find.byType(Row))
              .first,
        );
        expect(bar.height, 44);
        expect(tabs.center, bar.center);
        expect(tabs.left, greaterThanOrEqualTo(bar.left + 44));
        final guide = find.text('在创造对话里批量制作');
        final scroll = Scrollable.of(tester.element(guide));
        expect(scroll.position.maxScrollExtent, 0);
        expect(
          tester.getBottomLeft(guide).dy,
          lessThan(tester.getTopLeft(find.text('保存生效')).dy),
        );
      }

      checkBasicPage();
      tester.view.physicalSize = const Size(360, 800);
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 14);
      await frames(tester);
      checkBasicPage();
      expect(chat.role('纸鸢').clips.containsKey('idle'), isTrue);
      await tester.tap(find.text('情绪'));
      await frames(tester);
      await tester.tap(find.text('害羞'));
      await frames(tester);
      expect(find.text('被夸奖或调侃时'), findsOneWidget);
      await tester.tap(find.text('基础'));
      await frames(tester);
      expect(thumbs, unorderedEquals(['idle.mp4', 'shy.mp4', 'work.mp4']));
      await tester.tap(find.text('保存生效'));
      await frames(tester);
      final reopened = await ChatState.restore(store, store.saved);
      expect(reopened.role('纸鸢').clips, {
        '翻书': 'read.mp4',
        'shy': 'shy.mp4',
        'working': 'work.mp4',
      });
      expect(reopened.role('纸鸢').portraitBindings, {'memory': '翻书'});
      reopened.dispose();
    },
  );

  testWidgets(
    'role sticker folders use the viewed contact and handle back locally',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final chat = _AccountRoleChat(
        _RolePhotoStore(),
        saved: const {
          'customRoles':
              '[{"name":"白鸢","description":""},{"name":"纸鸢","description":""}]',
        },
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(home: RoleProfile(chat, role: chat.role('纸鸢'))),
      );
      await frames(tester);
      expect(chat.remote.stickerReads, isEmpty);
      await tester.tap(find.bySemanticsLabel('表情包'));
      await frames(tester);
      expect(find.text('表情文件夹'), findsOneWidget);
      expect(find.text('上传'), findsOneWidget);
      await tester.tap(find.text('猫猫'));
      await frames(tester);
      expect(find.text('选择'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await frames(tester);
      expect(find.text('选择'), findsNothing);
      expect(find.text('新建文件夹'), findsOneWidget);
      expect(chat.remote.stickerReads, [chat.roleIdFor('纸鸢')]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'role profile pairs silk cards below the opening and separates device controls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final store = _RolePhotoStore();
      final chat = ChatState(
        store,
        saved: const {
          'customRoles':
              '[{"name":"纸鸢","description":"长人设"},{"name":"白鸢","description":""}]',
        },
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(home: RoleProfile(chat, role: chat.role('纸鸢'))),
      );
      await frames(tester);
      expect(find.text('长人设'), findsOneWidget);
      expect(find.text('你心里的 TA...'), findsNothing);
      expect(find.text('请谨慎访问'), findsNothing);
      expect(find.text('纸鸢'), findsOneWidget);
      expect(find.text('编辑'), findsNothing);
      expect(find.text('工作区'), findsNothing);
      final tabs = [
        for (final label in ['角色设定', '声音', '专属设备', '聊天背景', '表情包'])
          tester.getCenter(find.bySemanticsLabel(label)).dx,
      ];
      expect(tabs, orderedEquals(tabs.toList()..sort()));
      Rect card(String label) => tester.getRect(
        find
            .ancestor(of: find.text(label), matching: find.byType(ClipRRect))
            .first,
      );
      final persona = card('人设'), memory = card('记忆');
      final opening = tester.getRect(
        find.widgetWithText(Container, '开场白').first,
      );
      expect(opening.height, 54);
      expect(opening.left, persona.left);
      expect(opening.right, memory.right);
      expect(persona.top - opening.bottom, closeTo(16, .01));
      expect(persona.top, memory.top);
      expect(persona.size, memory.size);
      expect(memory.left - persona.right, closeTo(12, .01));
      for (final (box, icon) in [
        (persona, 'personaBadge'),
        (memory, 'memoryBook'),
      ]) {
        final glyph = find.byWidgetPredicate(
          (w) =>
              w is SvgPicture &&
              w.bytesLoader is SvgStringLoader &&
              (w.bytesLoader as SvgStringLoader).provideSvg(null) ==
                  companionIcons[icon],
        );
        expect(box.contains(tester.getCenter(glyph)), isTrue);
      }
      final firstPair = find.byKey(const ValueKey('silk-pair-0'));
      expect(firstPair, findsOneWidget);
      expect(chat.portraitSize.value, 68);
      final custom = ChatState(store, saved: const {'portraitSize': '80'});
      expect(custom.portraitSize.value, 80);
      custom.dispose();
      await tester.tap(find.bySemanticsLabel('专属设备'));
      await frames(tester);
      expect(find.text('独立文件工作区'), findsNothing);
      expect(find.text('允许该角色操控手机'), findsOneWidget);
      expect(find.text('本机服务未连接'), findsOneWidget);
      expect(find.text('操作确认方式'), findsNothing);
      expect(find.text('无障碍服务'), findsNothing);
      expect(find.text('屏幕读取权限'), findsNothing);
      await tester.tap(find.bySemanticsLabel('角色设定'));
      await frames(tester);
      expect(firstPair, findsNothing);
      final pencil = tester.getRect(find.bySemanticsLabel('编辑头像'));
      await tester.tap(find.bySemanticsLabel('编辑头像'));
      await frames(tester);
      expect(find.text('编辑名称'), findsOneWidget);
      final menu = tester.getRect(
        find
            .ancestor(of: find.text('编辑名称'), matching: find.byType(Material))
            .first,
      );
      expect(menu.top, closeTo(pencil.bottom + 8, .01));
      expect(menu.left, closeTo(pencil.left - 74, .01));
      await tester.tap(find.text('更换虚拟形象'));
      await frames(tester);
      expect(find.text('运行中'), findsOneWidget);
      expect(find.text('0/2'), findsOneWidget);
      expect(find.text('0/8'), findsOneWidget);
      expect(find.text('待添加'), findsNWidgets(2));
      Decoration? buttonStyle(String text) => tester
          .widget<Container>(
            find
                .ancestor(of: find.text(text), matching: find.byType(Container))
                .first,
          )
          .decoration;
      final importStyle = buttonStyle('导入素材');
      expect(importStyle, isNotNull);
      expect(buttonStyle('AI 生成此动作'), importStyle);
      for (final title in ['唤醒', '纪念瞬间', '休眠']) {
        expect(find.text(title), findsNothing);
      }
      expect(find.text('MP4'), findsNothing);
      expect(find.text('添加新动作或情绪'), findsNothing);
      expect(find.text('保存生效'), findsNothing);
      expect(find.bySemanticsLabel('移除素材'), findsNothing);
      await tester.tap(find.text('情绪'));
      await frames(tester);
      expect(find.text('待添加'), findsNWidgets(8));
      expect(find.bySemanticsLabel('新建动态形象动作'), findsOneWidget);
      await tester.tap(find.text('害羞'));
      await frames(tester);
      await tester.tap(find.text('静态形象'));
      await frames(tester);
      expect(find.bySemanticsLabel('更换静态头像'), findsOneWidget);
      expect(find.bySemanticsLabel('新建动态形象动作'), findsNothing);
      expect(find.text('AI 制作'), findsNothing);
      expect(find.text('角色封面'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('专属设备'));
      await frames(tester);
      expect(find.text('操控手机'), findsNWidgets(2));
      final devices = find.byType(SettingsSegment<int>);
      final slider = find.descendant(
        of: devices,
        matching: find.byType(AnimatedSlide),
      );
      final thumb = find.descendant(
        of: slider,
        matching: find.byType(DecoratedBox),
      );
      expect(tester.getSize(devices), const Size(204, 44));
      expect(tester.getSize(thumb), const Size(95, 34));
      final surface = tester.renderObject(thumb);
      final left = tester.getCenter(thumb).dx;
      for (final label in ['操控电脑', '操控手机', '操控电脑']) {
        await tester.tap(
          find.descendant(of: devices, matching: find.text(label)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 64));
        expect(tester.renderObject(thumb), same(surface));
        expect(
          find.descendant(of: devices, matching: find.byType(DecoratedBox)),
          findsNWidgets(2),
        );
        final selected = find.descendant(
          of: devices,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.selected == true,
          ),
        );
        expect(
          find.descendant(of: selected, matching: find.text(label)),
          findsOneWidget,
        );
      }
      await frames(tester);
      expect(tester.getCenter(thumb).dx, left + 99);
      expect(find.text('操控电脑'), findsNWidgets(2));
      expect(find.text('连接我的电脑'), findsOneWidget);
      expect(find.text('连接云主机'), findsOneWidget);
      expect(find.text('暂未开放'), findsOneWidget);
      expect(find.text('未连接'), findsOneWidget);
      await tester.tap(find.text('连接云主机'));
      await frames(tester);
      final panel = find.byType(BottomSheet);
      expect(panel, findsOneWidget);
      expect(tester.getBottomLeft(panel).dy, closeTo(800, .1));
      expect(tester.getTopLeft(panel).dy, greaterThan(250));
      expect(find.text('一键部署并连接'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await frames(tester);
      expect(panel, findsNothing);
      expect(find.text('连接云主机'), findsOneWidget);
      expect(find.bySemanticsLabel('聊天外观'), findsNothing);
      expect(find.text('消息旁头像'), findsNothing);
      expect(find.text('当前角色聊天主题'), findsNothing);
      await tester.tap(find.bySemanticsLabel('角色设定'));
      await frames(tester);
      expect(find.text('人设'), findsOneWidget);
    },
  );
  testWidgets(
    'draft cloud moves inside a clean circle and respects reduced motion',
    (tester) async {
      final chat = _AccountRoleChat(_RolePhotoStore(), saved: const {});
      addTearDown(chat.dispose);
      Widget page(bool reduced) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            disableAnimations: reduced,
            size: const Size(382, 812),
          ),
          child: RoleProfile(chat),
        ),
      );
      await tester.pumpWidget(page(false));
      await frames(tester);
      final orb = find.byKey(const ValueKey('draft-orb'));
      final layer = tester.renderObject<RenderRepaintBoundary>(
        find.ancestor(of: orb, matching: find.byType(RepaintBoundary)).first,
      );
      Future<List<int>> sample() async {
        final image = layer.toImageSync(pixelRatio: 3);
        try {
          return (await tester.runAsync(() async {
            return (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!.buffer.asUint8List();
          }))!;
        } finally {
          image.dispose();
        }
      }

      final first = await sample();
      expect(first[3], 0);
      for (final y in [3, 60, 250, 308]) {
        final pixel = (312 * y + 156) * 4;
        expect(first[pixel + 2], greaterThan(210));
        expect(first[pixel + 3], 255);
      }
      for (var i = 1; i <= 3; i++) {
        await tester.pump(const Duration(seconds: 4));
        expect(await sample(), isNot(equals(first)));
      }
      await tester.pumpWidget(page(true));
      await tester.pump();
      final still = await sample();
      await tester.pump(const Duration(seconds: 3));
      expect(await sample(), equals(still));
    },
  );

  testWidgets('silk matches the design above and below the text', (
    tester,
  ) async {
    final chat = ChatState(_RolePhotoStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            size: Size(390, 844),
          ),
          child: RoleProfile(chat),
        ),
      ),
    );
    await frames(tester);
    // Sample the unscaled 112x112 canvas from persona-cards-v1.html, silk/role,
    // drawFrame(0). A fixed header/footer mask would erase the bright folds.
    for (final (card, points) in [
      (
        'persona-silk',
        [
          (12, 12, 147, 176, 214),
          (70, 60, 51, 77, 122),
          (93, 102, 52, 75, 115),
        ],
      ),
      (
        'memory-silk',
        [
          (45, 16, 166, 223, 236),
          (103, 19, 23, 57, 78),
          (92, 91, 157, 211, 231),
        ],
      ),
    ]) {
      final widget = tester.widget<CustomPaint>(find.byKey(ValueKey(card)));
      final recorder = ui.PictureRecorder();
      widget.painter!.paint(Canvas(recorder), const Size.square(112));
      final picture = recorder.endRecording();
      final image = picture.toImageSync(112, 112);
      try {
        final data = (await tester.runAsync(() => image.toByteData()))!;
        for (final (x, y, r, g, b) in points) {
          final offset = (y * 112 + x) * 4;
          for (final (channel, value) in [r, g, b].indexed) {
            expect(
              data.getUint8(offset + channel),
              closeTo(value, 4),
              reason: '$card at ($x, $y)',
            );
          }
        }
      } finally {
        image.dispose();
        picture.dispose();
      }
    }
  });

  testWidgets(
    'memory toolbar keeps the editor and saves raw Markdown variables',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      final chat = _AccountRoleChat(
        _RolePhotoStore(),
        saved: const {'customRoles': '[{"name":"纸鸢","description":""}]'},
      );
      addTearDown(chat.dispose);
      chat.remote.core = const {'entries': [], 'revision': 0};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openCompanionDocument(
                  context,
                  chat,
                  chat.role('纸鸢'),
                  kind: CompanionDocument.memory,
                ),
                child: const Text('记忆'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('记忆'));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('编辑文件'));
      await frames(tester);
      final field = find.byType(TextField);
      final editor = tester.widget<TextField>(field);
      final controller = editor.controller!;
      expect(controller.text, '## 关于我\n\n## 关于你');
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await frames(tester);
      final toolbar = find
          .ancestor(
            of: find.text('{{user}}'),
            matching: find.byType(TextFieldTapRegion),
          )
          .first;
      expect(tester.getBottomLeft(toolbar).dy, closeTo(542, .1));
      final bar = tester.element(find.text('{{user}}'));
      final previous = debugOnRebuildDirtyWidget;
      var rebuilds = 0;
      debugOnRebuildDirtyWidget = (e, first) {
        if (identical(e, bar)) rebuilds++;
      };
      try {
        for (var i = 0; i < 20; i++) {
          await tester.enterText(field, '## 关于我\n\n## 关于你\n第$i行');
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }
      expect(rebuilds, 0);
      expect(chat.remote.memoryReads, 1);
      await tester.enterText(field, '## 关于我\n\n## 关于你\n\n喜欢');
      await tester.tap(find.text('{{char}}'));
      await tester.pump();
      controller.selection = TextSelection.collapsed(
        offset: controller.text.indexOf('喜欢'),
      );
      await tester.tap(find.text('{{user}}'));
      await tester.pump();
      await tester.tap(find.byTooltip('无序列表'));
      await tester.pump();
      expect(editor.focusNode!.hasFocus, isTrue);
      expect(tester.widget<TextField>(field).controller, same(controller));
      const source = '## 关于我\n\n## 关于你\n\n- {{user}}喜欢{{char}}';
      expect(controller.text, source);
      await tester.tap(find.text('保存'));
      await frames(tester);
      expect(chat.remote.core['revision'], 1);
      await tester.tap(find.bySemanticsLabel('编辑文件'));
      await frames(tester);
      expect(tester.widget<TextField>(field).controller!.text, source);
    },
  );

  testWidgets('empty memory mirrors the persona hint and date until saved', (
    tester,
  ) async {
    final chat = _AccountRoleChat(
      _RolePhotoStore(),
      saved: const {
        'customRoles':
            '[{"name":"纸鸢","description":"","personaEdited":"2026-12-21T12:00:00"}]',
      },
    );
    addTearDown(chat.dispose);
    chat.remote.core = const {'entries': []};
    Widget profile() =>
        MaterialApp(home: RoleProfile(chat, role: chat.role('纸鸢')));
    await tester.pumpWidget(profile());
    await frames(tester);
    final hint = find.text('TA 记得的你...');
    final memory = find
        .ancestor(of: find.text('记忆'), matching: find.byType(ClipRRect))
        .first;
    expect(tester.getCenter(hint), tester.getCenter(memory));
    expect(
      tester.getCenter(hint).dy,
      tester.getCenter(find.text('你心里的 TA...')).dy,
    );
    expect(find.text('2026/12/21'), findsNWidgets(2));
    expect(chat.remote.memoryReads, 1);

    await tester.pumpWidget(const SizedBox());
    chat.remote.core = const {
      'entries': [
        {'text': '喜欢读书'},
      ],
      'savedAt': '2026-12-27T12:00:00',
    };
    await tester.pumpWidget(profile());
    await frames(tester);
    expect(hint, findsNothing);
    expect(find.text('1 条长期记忆'), findsOneWidget);
    expect(find.text('2026/12/21'), findsOneWidget);
    expect(
      find.descendant(of: memory, matching: find.text('2026/12/27')),
      findsOneWidget,
    );
    expect(chat.remote.memoryReads, 2);
  });

  testWidgets('profile card animation leaves the memory summary alone', (
    tester,
  ) async {
    final chat = _AccountRoleChat(
      _RolePhotoStore(),
      saved: const {'customRoles': '[{"name":"纸鸢","description":"喜欢读书"}]'},
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(home: RoleProfile(chat, role: chat.role('纸鸢'))),
    );
    await frames(tester);
    final summary = find.text('2 条长期记忆');
    Future<void> checkIdle(Finder target, {Finder? orb}) async {
      final element = tester.element(target);
      final render = tester.renderObject(target);
      final ball = orb == null ? null : tester.renderObject(orb);
      final layers = [
        for (final key in ['persona-silk', 'memory-silk'])
          tester.renderObject(find.byKey(ValueKey(key))),
      ];
      final silkPaints = [0, 0];
      var orbPaints = 0;
      final renderId = render.toStringShort();
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts;
      final oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e == element) builds++;
      };
      debugOnProfilePaint = (object) {
        if (object == render) paints++;
        if (object == ball) orbPaints++;
        for (var i = 0; i < layers.length; i++) {
          if (object == layers[i]) silkPaints[i]++;
        }
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null && message.startsWith('Laying out')) {
          if (message.contains(renderId)) layouts++;
        } else {
          oldPrint(message, wrapWidth: wrapWidth);
        }
      };
      try {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
      }
      expect((builds, layouts, paints), (0, 0, 0));
      expect(silkPaints, [12, 12]);
      if (ball != null) expect(orbPaints, 12);
    }

    await checkIdle(summary);
    expect(chat.remote.memoryReads, 1);
    final surface = find.byKey(const ValueKey('persona-silk'));
    final layer = tester.renderObject<RenderRepaintBoundary>(
      find.ancestor(of: surface, matching: find.byType(RepaintBoundary)).first,
    );
    Future<List<int>> pixels() async {
      final image = layer.toImageSync();
      try {
        return (await tester.runAsync(
          () async => (await image.toByteData())!.buffer.asUint8List(),
        ))!;
      } finally {
        image.dispose();
      }
    }

    final first = await pixels();
    await tester.pump(const Duration(seconds: 2));
    expect(await pixels(), isNot(equals(first)));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    final still = await pixels();
    await tester.pump(const Duration(seconds: 2));
    expect(await pixels(), equals(still));
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pump();
    expect(chat.remote.memoryReads, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: RoleProfile(chat)));
    await frames(tester);
    expect(summary, findsNothing);
    expect(find.text('TA 记得的你...'), findsOneWidget);
    final orb = find.byKey(const ValueKey('draft-orb'));
    expect(tester.getSize(orb), const Size.square(104));
    await checkIdle(find.text('新建角色'), orb: orb);
    expect(chat.remote.memoryReads, 1);
  });

  testWidgets('DeepSeek voice is selected explicitly and retained on reopening', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.reset);
    final store = _RolePhotoStore();
    final chat = _AccountRoleChat(store, saved: const {
      'customRoles': '[{"name":"小雨","description":""}]',
    });
    addTearDown(chat.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => openRoleProfile(context, chat, role: chat.role('小雨')),
        child: const Text('打开角色'),
      ))),
    ));
    await tester.tap(find.text('打开角色'));
    await frames(tester);
    await tester.tap(find.bySemanticsLabel('声音'));
    await frames(tester);
    expect(find.text('未选择'), findsOneWidget);
    expect(chat.remote.reads, 0);
    final prompt = find.text('请选择语音提供商');
    final viewport = tester.getRect(find.ancestor(
      of: prompt,
      matching: find.byType(CustomScrollView),
    ).first);
    final header = tester.widget<SliverToBoxAdapter>(find.ancestor(
      of: find.text('语音提供商'),
      matching: find.byType(SliverToBoxAdapter),
    ));
    final provider = tester.getRect(find.byWidget(header.child!));
    final center = tester.getCenter(prompt);
    expect(center.dx, closeTo(viewport.center.dx, 1));
    expect(center.dy, closeTo((provider.bottom + viewport.bottom) / 2, 1));
    await tester.tap(find.text('语音提供商'));
    await frames(tester);
    await tester.tap(find.text('DeepSeek'));
    await frames(tester);
    expect(prompt, findsNothing);
    expect(chat.role('小雨').voiceOutput, 'deepseek-tts');
    expect(chat.role('小雨').accountVoice, isNull);
    await tester.ensureVisible(find.text('tide'));
    await tester.tap(find.text('tide'));
    await frames(tester);
    expect(chat.remote.reads, 1);
    final restored = ChatState(store, saved: store.saved);
    addTearDown(restored.dispose);
    final role = restored.role('小雨');
    expect(role.accountVoice?.id, 'tide');
    final profile = restored.voiceOutput.settings.value.synthesis(role.voiceOutput, role.accountVoice);
    expect(profile?.request['protocol'], 'deepseek-tts');
    expect(profile?.request['voice'], 'tide');
    await tester.binding.handlePopRoute();
    await frames(tester);
    await tester.tap(find.text('打开角色'));
    await frames(tester);
    await tester.tap(find.bySemanticsLabel('声音'));
    await frames(tester);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('tide'), findsNWidgets(2));
    expect(chat.remote.reads, 2);
  });

  testWidgets('role name dialog keeps the draft local until submitted', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 650);
    addTearDown(tester.view.reset);
    final store = _RolePhotoStore();
    final chat = ChatState(
      store,
      saved: const {
        'customRoles':
            '[{"name":"纸鸢","description":""},{"name":"白鸢","description":""}]',
      },
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  openRoleProfile(context, chat, role: chat.role('纸鸢')),
              child: const Text('打开角色'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开角色'));
    await frames(tester);
    final field = find.byType(TextFormField);
    Future<void> edit() async {
      await tester.tap(find.bySemanticsLabel('编辑头像'));
      await frames(tester);
      await tester.tap(find.text('编辑名称'));
      await frames(tester);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '纸鸢',
      );
    }

    await edit();
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    await tester.pump();
    final panel = tester.getRect(find.byType(RelinkDialogFrame));
    expect(panel.left, 28);
    expect(panel.bottom, lessThanOrEqualTo(328));
    await tester.enterText(field, '未保存' * 36);
    await tester.tap(find.text('取消'));
    tester.view.resetViewInsets();
    await frames(tester);
    await edit();
    await tester.enterText(field, '  ');
    await tester.tap(find.text('保存'));
    await frames(tester);
    expect(find.text('请输入角色名称'), findsOneWidget);
    await tester.enterText(field, '白鸢');
    await tester.tap(find.text('保存'));
    await frames(tester);
    expect(find.text('已有同名角色'), findsOneWidget);
    expect(store.writes, isEmpty);
    await tester.enterText(field, '  晚风  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await frames(tester);
    expect(field, findsNothing);
    expect(chat.roles.map((role) => role.name), contains('晚风'));
    expect(store.writes, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('existing role saves name, opening and voice independently', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(382, 812);
    addTearDown(tester.view.reset);
    final store = _RolePhotoStore();
    final chat = _AccountRoleChat(
      store,
      saved: const {
        'roleIds': '{"纸鸢":"7daf812c-b455-4bfb-9236-f4e9bc4c214d"}',
        'customRoles': '[{"name":"纸鸢","description":"喜欢读书","voice":"v3"}]',
        'voiceOutput':
            '{"profiles":[{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","name":"我的 ElevenLabs","protocol":"elevenlabs","base":"https://api.elevenlabs.io/v1","model":"eleven_v3","voice":""}],"defaultId":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}',
      },
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  openRoleProfile(context, chat, role: chat.role('纸鸢')),
              child: const Text('打开角色'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开角色'));
    await frames(tester);
    await tester.tap(find.bySemanticsLabel('编辑头像'));
    await frames(tester);
    await tester.tap(find.text('编辑名称'));
    await frames(tester);
    final field = find.byType(TextFormField);
    expect(field, findsOneWidget);
    expect(find.text('一句话简介'), findsNothing);
    await tester.enterText(field, '白鸢');
    await tester.pump();
    final editor = tester.state<EditableTextState>(
      find.byType(EditableText).first,
    );
    final selection = editor.widget.controller.selection;
    final panel = find.byType(RelinkDialogFrame);
    expect(tester.getCenter(panel).dx, 191);
    expect(tester.getSize(panel).width, 326);
    final originalRect = tester.getRect(field);
    final title = tester.renderObject(find.text('编辑名称').hitTestable());
    final layoutName = '${title.toStringShort()} ';
    final oldBuild = debugOnRebuildDirtyWidget;
    final oldLayout = debugPrintLayouts;
    final oldLog = debugPrint;
    final oldPaint = debugOnProfilePaint;
    var builds = 0, layouts = 0, paints = 0, moves = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is TextFormField) builds++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.startsWith('Laying out (') &&
          message.contains(layoutName))
        layouts++;
    };
    debugOnProfilePaint = (render) {
      if (render == title) paints++;
    };
    try {
      for (final bottom in [80.0, 130.0, 270.0, 270.0, 120.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump(const Duration(milliseconds: 12));
        if (tester.getRect(field) != originalRect) moves++;
        expect(
          tester.state<EditableTextState>(find.byType(EditableText).first),
          same(editor),
        );
        expect(editor.widget.controller.selection, selection);
        expect(editor.widget.focusNode.hasFocus, isTrue);
      }
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugPrintLayouts = oldLayout;
      debugPrint = oldLog;
      debugOnProfilePaint = oldPaint;
    }
    expect((moves, builds, layouts, paints), (0, 0, 0, 0));
    tester.view.viewInsets = const FakeViewPadding(bottom: 460);
    await tester.pump();
    expect(tester.getBottomLeft(panel).dy, 812 - 460 - 12);
    expect(find.text('保存').hitTestable(), findsOneWidget);
    expect(editor.widget.focusNode.hasFocus, isTrue);
    expect(editor.widget.controller.selection, selection);
    tester.view.resetViewInsets();
    await tester.pump();
    expect(tester.getRect(field), originalRect);
    expect(store.writes, isEmpty);
    await tester.tap(find.text('保存'));
    await frames(tester);
    expect(chat.roles.single.name, '白鸢');
    expect(chat.roles.single.description, '喜欢读书');
    expect(store.writes.length, 1);
    await tester.tap(find.text('开场白'));
    await frames(tester);
    expect(find.byType(TextFormField), findsNothing);
    final reader = ModalRoute.of(tester.element(find.text('开场白')));
    await tester.tap(find.bySemanticsLabel('编辑文件'));
    await frames(tester);
    expect(find.text('{{user}}'), findsOneWidget);
    final greeting = '晚上好，{{user}}。我是{{char}}。\n' + '很长的开场白。\n' * 180;
    await tester.enterText(find.byType(TextField), greeting);
    await tester.tap(find.text('保存'));
    await frames(tester);
    expect(ModalRoute.of(tester.element(find.text('开场白'))), same(reader));
    expect(chat.role('白鸢').opening, greeting);
    expect(chat.role('白鸢').description, '喜欢读书');
    expect(
      chat.roleOpening(chat.role('白鸢'))!.text,
      startsWith('晚上好，User。我是白鸢。'),
    );
    await tester.tap(find.bySemanticsLabel('编辑文件'));
    await frames(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      greeting,
    );
    await tester.enterText(find.byType(TextField), '不保存');
    await tester.tap(find.text('取消'));
    await frames(tester);
    expect(chat.role('白鸢').opening, greeting);
    await tester.binding.handlePopRoute();
    await frames(tester);
    expect(find.byKey(const ValueKey('silk-pair-0')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('声音'));
    await frames(tester);
    expect(find.text('未选择'), findsOneWidget);
    expect(chat.remote.reads, 0);
    await tester.tap(find.text('语音提供商'));
    await frames(tester);
    expect(find.text('跟随默认'), findsNothing);
    expect(find.text('DeepSeek'), findsOneWidget);
    await tester.tap(find.text('我的 ElevenLabs'));
    await frames(tester);
    expect(find.text('合成试听'), findsOneWidget);
    expect(chat.remote.reads, 1);
    expect(find.text('搜索声音'), findsOneWidget);
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '搜索声音',
    );
    await tester.ensureVisible(search);
    await frames(tester);
    final input = tester.state<EditableTextState>(
      find.descendant(of: search, matching: find.byType(EditableText)),
    );
    for (final q in ['s', 'st', 'STU', 'STUDIO']) {
      await tester.enterText(search, q);
      await tester.pump();
      expect(find.text('工作室音色'), findsNothing);
      expect(find.text('Studio'), findsOneWidget);
      expect(
        tester.state<EditableTextState>(
          find.descendant(of: search, matching: find.byType(EditableText)),
        ),
        same(input),
      );
    }
    await tester.tap(find.byTooltip('清空搜索'));
    await frames(tester);
    await tester.ensureVisible(find.text('语言'));
    await tester.tap(find.text('语言'));
    await frames(tester);
    await tester.tap(find.text('中文'));
    await frames(tester);
    expect(find.text('Studio'), findsNothing);
    expect(find.text('女性，中文，温暖'), findsOneWidget);
    expect(chat.remote.reads, 1);
    final play = find.bySemanticsLabel('合成试听 工作室音色');
    expect(tester.getSize(play), const Size.square(48));
    await tester.ensureVisible(find.text('工作室音色'));
    await tester.tap(find.text('工作室音色'));
    await tester.pumpAndSettle();
    expect(chat.role('白鸢').accountVoice!.id, 'account-voice');
    expect(find.text('语速'), findsOneWidget);
    final speed = find.byType(Slider);
    expect(SliderTheme.of(tester.element(speed)).trackHeight, 4);
    await tester.ensureVisible(speed);
    await tester.tapAt(tester.getCenter(speed) + const Offset(115, 0));
    await tester.pumpAndSettle();
    final playbackRate = chat.role('白鸢').voicePlaybackRate;
    expect(playbackRate, greaterThan(1));
    final seg = tester.widget<Container>(
      find.byKey(const ValueKey('voice-stability')),
    );
    expect((seg.decoration as BoxDecoration).color, Colors.white);
    final selectedSegment = find
        .ancestor(of: find.text('自然').last, matching: find.byType(Container))
        .first;
    expect(
      (tester.widget<Container>(selectedSegment).decoration as BoxDecoration)
          .color,
      const Color(0xfff1f2f4),
    );
    await tester.ensureVisible(find.text('稳定'));
    await tester.tap(find.text('稳定'));
    await frames(tester);
    expect(chat.remote.reads, 1);
    final selectedVoice = find.ancestor(
      of: find.text('工作室音色').last,
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.selected == true,
      ),
    );
    expect(selectedVoice, findsOneWidget);
    final restored = ChatState(store, saved: store.saved);
    addTearDown(restored.dispose);
    expect(store.writes, hasLength(6));
    expect(restored.role('白鸢').description, '喜欢读书');
    expect(restored.role('白鸢').opening, greeting);
    expect(restored.role('白鸢').accountVoice!.id, 'account-voice');
    expect(restored.role('白鸢').accountVoice!.settings['stability'], 1);
    expect(restored.role('白鸢').voicePlaybackRate, playbackRate);
  });

  testWidgets(
    'role toolbar edits selected Markdown and inserts names at the caret',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      final store = _RolePhotoStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(home: ProviderScope(child: RoleProfile(chat))),
      );
      await frames(tester);
      await tester.tap(find.text('人设'));
      await frames(tester);
      expect(find.byType(BottomSheet), findsNothing);
      final field = find.byType(TextField);
      await tester.enterText(field, '甲\n乙\n丙');
      final editor = tester.widget<TextField>(field);
      final controller = editor.controller!;
      final toolbar = find
          .ancestor(
            of: find.text('{{user}}'),
            matching: find.byType(TextFieldTapRegion),
          )
          .first;
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await frames(tester);
      expect(tester.getBottomLeft(toolbar).dy, closeTo(542, .1));
      Future<void> tap(Finder item, String expected) async {
        await tester.tap(item);
        await tester.pump();
        expect(controller.text, expected);
        expect(editor.focusNode!.hasFocus, isTrue);
      }

      controller.selection = const TextSelection(
        baseOffset: 3,
        extentOffset: 0,
      );
      await tap(find.byTooltip('有序列表'), '1. 甲\n2. 乙\n丙');
      await tap(find.byTooltip('无序列表'), '- 甲\n- 乙\n丙');
      await tap(find.byTooltip('无序列表'), '甲\n乙\n丙');
      controller.selection = const TextSelection.collapsed(offset: 3);
      await tap(find.text('H1'), '甲\n# 乙\n丙');
      await tap(find.text('H2'), '甲\n## 乙\n丙');
      await tap(find.text('H3'), '甲\n### 乙\n丙');
      expect(controller.selection.extentOffset, 7);
      controller.selection = const TextSelection(
        baseOffset: 6,
        extentOffset: 7,
      );
      await tap(find.byTooltip('加粗'), '甲\n### **乙**\n丙');
      await tap(find.byTooltip('加粗'), '甲\n### 乙\n丙');
      await tap(find.byTooltip('加粗'), '甲\n### **乙**\n丙');
      await tap(find.text('{{user}}'), '甲\n### **{{user}}**\n丙');
      expect(controller.selection.extentOffset, 16);
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      await tap(find.byTooltip('斜体'), '甲\n### **{{user}}**\n丙**');
      await tap(find.text('{{char}}'), '甲\n### **{{user}}**\n丙*{{char}}*');
      expect(controller.selection.extentOffset, controller.text.length - 1);
      await tester.tap(find.text('取消'));
      await frames(tester);
      expect(store.writes, isEmpty);
      expect(field, findsNothing);
    },
  );

  testWidgets(
    'role writing preserves the field and selection through typing and keyboard changes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      final longText = List.generate(
        120,
        (i) => '第 ${i + 1} 行，窗外一直下着雨。',
      ).join('\n');
      final store = _RolePhotoStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(home: ProviderScope(child: RoleProfile(chat))),
      );
      await frames(tester);
      await tester.tap(find.text('人设'));
      await frames(tester);
      final field = find.byType(TextField);
      final state = tester.state(field);
      await tester.enterText(field, longText);
      await tester.pump();
      final controller = tester.widget<TextField>(field).controller!;
      const range = TextSelection(baseOffset: 50, extentOffset: 60);
      controller.selection = range;
      await tester.pump();
      final editor = tester.element(field);
      var builds = 0;
      final tools = tester.element(find.byTooltip('加粗'));
      var toolBuilds = 0;
      final before = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e == editor) builds++;
        if (e == tools) toolBuilds++;
      };
      try {
        for (final height in [120, 250, 325, 220, 100, 0, 300, 0, 300, 0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: height.toDouble());
          await tester.pump();
          expect(tester.state(field), same(state));
          expect(tester.widget<TextField>(field).controller, same(controller));
          expect(controller.selection, range);
        }
      } finally {
        debugOnRebuildDirtyWidget = before;
      }
      expect(builds, 0);
      expect(toolBuilds, 0);
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      editable.bringIntoView(range.extent);
      await frames(tester);
      editable.showToolbar();
      await frames(tester);
      await tester.tap(find.text('{{char}}').first);
      await frames(tester);
      expect(controller.text, longText.replaceRange(50, 60, '{{char}}'));
      expect(controller.selection, const TextSelection.collapsed(offset: 58));
      expect(editable.widget.focusNode.hasFocus, isTrue);
      await tester.binding.handlePopRoute();
      await frames(tester);
      await tester.tap(find.text('继续编辑'));
      await frames(tester);
      expect(tester.state(field), same(state));
      expect(controller.text, longText.replaceRange(50, 60, '{{char}}'));
      expect(store.writes, isEmpty);
      await tester.tap(find.bySemanticsLabel('保存'));
      await frames(tester);
      expect(field, findsNothing);
      expect(store.writes, isEmpty);
    },
  );

  testWidgets('model cover crops independently and restores the default', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(374, 812);
    tester.view.padding = const FakeViewPadding(top: 32);
    addTearDown(tester.view.reset);
    final original = await tester.runAsync(_twoColorPhoto);
    const channel = MethodChannel('app.rp.preview/platform');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'pickProfilePhoto' ? original : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = _RolePhotoStore();
    final chat = ChatState(store);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    bool whiteHeader() =>
        tester.widget<LobbyHeader>(find.byType(LobbyHeader)).whiteForeground;
    expect(whiteHeader(), isFalse);
    final edit = find.text('换封面');
    final art = find.byKey(const ValueKey('model-cover-art'));
    final photo = find.descendant(of: art, matching: find.byType(Image));
    for (final save in [false, true]) {
      await tester.tap(edit);
      await _waitForImage(
        tester,
        find.byKey(const ValueKey('cover-crop-viewport')),
      );
      await tester.pumpAndSettle();
      final crop = tester.widget<AvatarCropPage>(find.byType(AvatarCropPage));
      expect(crop.coverAspectRatio, 374 / 196);
      if (!save) {
        await tester.tap(find.bySemanticsLabel('返回'));
        await tester.pumpAndSettle();
        expect(store.writes, isEmpty);
        expect(photo, findsNothing);
      } else {
        await tester.tap(find.text('保存'));
        await _waitForImage(tester, photo);
        await tester.pumpAndSettle();
      }
    }
    expect(whiteHeader(), isTrue);
    expect(store.writes.single.keys, ['modelCover']);
    expect(chat.profile.value.photo, isNull);
    final saved = chat.modelCover.value!;
    final restored = ChatState(store, saved: store.saved);
    expect(restored.modelCover.value, saved);
    restored.dispose();
    final cache = PaintingBinding.instance.imageCache;
    Future<MemoryImage> cachedCover() async {
      final key = MemoryImage(chat.modelCover.value!);
      await tester.runAsync(() => precacheImage(key, tester.element(art)));
      await tester.pump();
      expect(cache.statusForKey(key).tracked, isTrue);
      return key;
    }

    final first = await cachedCover();
    store.failNext = true;
    await expectLater(chat.saveModelCover(original!), throwsStateError);
    expect(cache.statusForKey(first).tracked, isTrue);
    expect(chat.modelCover.value, same(saved));
    expect(store.saved['modelCover'], base64Encode(saved));

    final pending = store.wait = Completer<void>();
    final replacing = chat.saveModelCover(original);
    await tester.pump();
    expect(cache.statusForKey(first).tracked, isTrue);
    expect(chat.modelCover.value, same(saved));
    pending.complete();
    await replacing;
    expect(cache.statusForKey(first).untracked, isTrue);
    expect(store.saved, {'modelCover': base64Encode(original)});
    await tester.pumpAndSettle();
    final second = await cachedCover();
    expect(cache.statusForKey(first).untracked, isTrue);

    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认封面'));
    await tester.pumpAndSettle();
    expect(whiteHeader(), isFalse);
    expect(chat.modelCover.value, isNull);
    expect(photo, findsNothing);
    expect(store.writes.last, {'modelCover': ''});
    expect(cache.statusForKey(second).untracked, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('personal draft keeps profile header and avatar idle', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final store = _ProfileStore();
    final chat = ChatState(store);
    addTearDown(chat.dispose);
    await tester.pumpWidget(MaterialApp(home: ProfileSettingsPage(chat)));
    final field = find.byType(EditableText).last;
    final input = tester.widget<EditableText>(field);
    final draft = '喜欢下雨天。' * 200;
    await tester.enterText(field, draft);
    await tester.pumpAndSettle();
    final tracked = [
      find.byType(ProfileSettingsPage),
      find.byType(ProfileSaveButton),
      find.byType(RoleAvatar),
    ];
    final elements = tracked.map(tester.element).toSet();
    final renders = tracked.skip(1).map(tester.renderObject).toSet();
    final ids = renders.map((r) => r.toStringShort()).toList();
    final before = debugOnRebuildDirtyWidget;
    final paint = debugOnProfilePaint;
    final layout = debugPrintLayouts;
    final output = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (elements.contains(element)) builds++;
    };
    debugOnProfilePaint = (render) {
      if (renders.contains(render)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (line, {wrapWidth}) {
      if (line != null &&
          line.startsWith('Laying out') &&
          ids.any(line.contains))
        layouts++;
    };
    try {
      for (var i = 0; i < 4; i++) {
        tester.testTextInput.enterText('$draft$i');
        await tester.pump();
        input.controller.selection = TextSelection.collapsed(offset: i);
        await tester.pump();
      }
    } finally {
      debugPrint = output;
      debugPrintLayouts = layout;
      debugOnProfilePaint = paint;
      debugOnRebuildDirtyWidget = before;
    }
    expect((builds, layouts, paints), (0, 0, 0));
    expect(input.focusNode.hasFocus, isTrue);
    expect(input.controller.selection.baseOffset, 3);
    expect(input.controller.text, '${draft}3');
    expect(chat.profile.value.persona, isEmpty);
    expect(store.saved, isNull);
    await tester.enterText(field, '');
    await tester.pump();
    expect(
      tester
          .widget<ProfileSaveButton>(find.byType(ProfileSaveButton))
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'profile saves the pixels selected by the crop and restores them on launch',
    (tester) async {
      final original = await tester.runAsync(_twoColorPhoto);
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('app.rp.preview/platform');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'companionHaptic') return null;
        expect(call.method, 'pickProfilePhoto');
        return original;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final store = _ProfileStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ProviderScope(child: child!),
          home: SettingsPage(chat: chat, version: 'test'),
        ),
      );
      await tester.tap(find.text('个人资料'));
      await tester.pumpAndSettle();
      final profile = find.byType(ProfileSettingsPage);
      final rows = find.descendant(
        of: profile,
        matching: find.byType(SettingsRows),
      );
      final rowSurfaces = find.descendant(
        of: rows.first,
        matching: find.byType(Material),
      );
      expect(rows, findsNWidgets(2));
      expect(find.text('名字'), findsOneWidget);
      expect(find.text('性别'), findsOneWidget);
      expect(find.text('全名'), findsNothing);
      expect(find.text('昵称'), findsNothing);
      expect(find.text('个人设定'), findsOneWidget);
      expect(
        tester.getTopLeft(rows.last).dy - tester.getBottomLeft(rows.first).dy,
        24,
      );
      expect(rowSurfaces, findsNWidgets(2));
      expect(
        tester.getTopLeft(rowSurfaces.last).dy -
            tester.getBottomLeft(rowSurfaces.first).dy,
        2,
      );
      final avatar = find.descendant(
        of: profile,
        matching: find.byType(RoleAvatar),
      );
      expect(tester.getSize(avatar), const Size(96, 96));
      expect(
        find.ancestor(of: avatar, matching: find.byType(SettingsRows)),
        findsNothing,
      );
      expect(
        find.descendant(of: profile, matching: find.byType(Divider)),
        findsNothing,
      );
      expect(find.text('昵称会显示在对话和侧栏中。'), findsNothing);
      expect(chat.profile.value.displayName, 'User');
      final nameField = tester.widget<TextField>(
        find.descendant(of: rows.first, matching: find.byType(TextField)).first,
      );
      expect(nameField.controller!.text, isEmpty);
      expect(nameField.decoration!.hintText, 'User');
      expect(nameField.decoration!.hintStyle!.color, isNotNull);
      expect(tester.widget<RoleAvatar>(avatar).imageProvider, isNull);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .controller
            .text,
        isEmpty,
      );
      expect(find.text('恢复默认头像'), findsNothing);
      final fields = find.descendant(
        of: profile,
        matching: find.byType(EditableText),
      );
      expect(fields, findsNWidgets(3));
      await tester.enterText(fields.first, '小蓝');
      await tester.enterText(fields.at(1), '女');
      await tester.enterText(fields.last, ' 喜欢听雨。\n叫我蓝蓝。 ');
      await tester.ensureVisible(find.text('编辑头像'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑头像'));
      final viewport = find.byKey(const ValueKey('avatar-crop-viewport'));
      await _waitForImage(tester, viewport);

      final page = tester.element(find.byType(AvatarCropPage));
      final slider = tester.element(find.byType(Slider));
      var unchangedRebuilds = 0;
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, first) {
        previous?.call(element, first);
        if (identical(element, page) || identical(element, slider))
          unchangedRebuilds++;
      };
      try {
        await tester.timedDragFrom(
          tester.getCenter(viewport),
          Offset(-tester.getSize(viewport).width * .49, 0),
          const Duration(milliseconds: 320),
        );
        await tester.pump();
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }
      expect(unchangedRebuilds, 0);
      await tester.tap(find.text('保存'));
      final avatarPhoto = find.descendant(
        of: avatar,
        matching: find.byType(Image),
      );
      await _waitForImage(tester, avatarPhoto.hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(ProfileSettingsPage), findsOneWidget);
      expect(chat.profile.value.photo, isNull);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(chat.profile.value.displayName, '小蓝');
      final restored = UserProfile.restore(store.saved);
      expect(restored.fullName, '小蓝');
      expect(restored.gender, '女');
      expect(restored.persona, '喜欢听雨。\n叫我蓝蓝。');
      expect(restored.photo, isNotNull);

      final pixel = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(restored.photo!);
        final frame = (await codec.getNextFrame()).image;
        try {
          expect((frame.width, frame.height), (512, 512));
          final rgba = (await frame.toByteData())!;
          return rgba.getUint32((256 * frame.width + 100) * 4);
        } finally {
          frame.dispose();
          codec.dispose();
        }
      });
      expect(pixel, 0x0000ffff);

      final oldPhoto = chat.profile.value.photo!;
      final oldKey = MemoryImage(oldPhoto);
      final cache = PaintingBinding.instance.imageCache;
      await tester.runAsync(
        () => precacheImage(oldKey, tester.element(find.byType(SettingsPage))),
      );
      await tester.pump();
      expect(cache.statusForKey(oldKey).tracked, isTrue);

      await tester.tap(find.text('个人资料'));
      await tester.pumpAndSettle();
      expect(find.text('恢复默认头像'), findsNothing);
      await tester.tap(find.text('编辑头像'));
      await _waitForImage(tester, viewport);
      await tester.timedDragFrom(
        tester.getCenter(viewport),
        Offset(tester.getSize(viewport).width * .49, 0),
        const Duration(milliseconds: 320),
      );
      await tester.tap(find.text('保存'));
      await _waitForImage(tester, avatarPhoto.hitTestable());
      await tester.pumpAndSettle();
      expect(chat.profile.value.photo, same(oldPhoto));
      expect(
        tester.widget<EditableText>(fields.last).controller.text,
        restored.persona,
      );
      await tester.enterText(fields.last, '');
      await tester.enterText(fields.at(1), '');
      expect(chat.profile.value.persona, restored.persona);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final replaced = UserProfile.restore(store.saved);
      expect(replaced.gender, isEmpty);
      expect(replaced.persona, isEmpty);
      expect(replaced.displayName, '小蓝');
      expect(replaced.photo, isNot(equals(oldPhoto)));
      expect(replaced.photo, equals(chat.profile.value.photo));
      expect(cache.statusForKey(oldKey).untracked, isTrue);
    },
  );

  testWidgets('create check gives blank roles distinct names and workspaces', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.reset);
    final chat = ChatState(_RolePhotoStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    await frames(tester);
    await tester.tap(find.byKey(const ValueKey(LobbyTab.characters)));
    await frames(tester);
    for (final name in ['未命名角色', '未命名角色 2']) {
      await tester.tap(find.bySemanticsLabel('添加角色'));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('创建角色'));
      await frames(tester);
      await frames(tester);
      expect(find.byType(RoleProfile), findsNothing);
      expect(chat.roles.map((r) => r.name), contains(name));
    }
    expect(chat.roles, hasLength(2));
    expect(
      chat.defaultFolderFor('未命名角色').id,
      isNot(chat.defaultFolderFor('未命名角色 2').id),
    );
  });

  testWidgets(
    'contacts open a draft with paired import and create controls and can discard edits',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 900);
      addTearDown(tester.view.reset);
      final store = _RolePhotoStore();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ProviderScope(child: child!),
          home: Lobby(
            chat: chat,
            version: 'test',
            onOpenChat: (_, {id, role, prompt}) async {},
          ),
        ),
      );
      Future<void> advanceTransition() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
      }

      await tester.tap(find.byKey(const ValueKey(LobbyTab.characters)));
      await advanceTransition();
      await tester.tap(find.bySemanticsLabel('添加角色'));
      await advanceTransition();
      final profile = find.byType(RoleProfile);
      expect(profile, findsOneWidget);
      expect(find.text('人设'), findsOneWidget);
      expect(find.bySemanticsLabel('更多角色操作'), findsNothing);
      expect(find.bySemanticsLabel('发消息'), findsNothing);
      expect(find.text('创建'), findsNothing);
      final create = find.bySemanticsLabel('创建角色');
      final close = find.bySemanticsLabel('关闭角色页');
      expect(tester.getCenter(create).dy, tester.getCenter(close).dy);
      expect(tester.getCenter(create).dx, greaterThan(350));
      final importCard = find.bySemanticsLabel('导入角色卡');
      expect(
        tester.getCenter(create) - tester.getCenter(importCard),
        const Offset(46, 0),
      );
      await tester.tap(find.bySemanticsLabel('编辑头像'));
      await advanceTransition();
      await tester.tap(find.text('编辑名称'));
      await advanceTransition();
      expect(find.byType(TextFormField), findsOneWidget);
      expect(find.text('一句话简介'), findsNothing);
      await tester.enterText(find.byType(TextFormField), '纸鸢');
      await tester.tap(find.text('保存'));
      await advanceTransition();
      expect(find.text('纸鸢'), findsOneWidget);
      expect(find.byKey(const ValueKey('draft-orb')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await advanceTransition();
      await tester.tap(find.text('继续编辑'));
      await advanceTransition();
      expect(profile, findsOneWidget);
      expect(find.text('纸鸢'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('关闭角色页'));
      await advanceTransition();
      await tester.tap(find.text('放弃修改'));
      await advanceTransition();
      expect(profile, findsNothing);
      expect(chat.roles.any((role) => role.name == '纸鸢'), isFalse);
      expect(store.writes, isEmpty);
    },
  );

  testWidgets(
    'role menu downloads one importable PNG and cleans up on cancel',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(380, 820);
      addTearDown(tester.view.reset);
      final original = (await tester.runAsync(_twoColorPhoto))!;
      final cover = (await tester.runAsync(
        () => _testPicture(original, 576, 768),
      ))!;
      final store = _RolePhotoStore();
      final chat = ChatState(
        store,
        saved: {
          'customRoles': '[{"name":"桃","description":"角色资料"}]',
          'rolePhotos': jsonEncode({'桃': base64Encode(original)}),
          'roleCovers': jsonEncode({'桃': base64Encode(cover)}),
        },
      );
      addTearDown(chat.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('app.rp.preview/platform');
      final calls = <MethodCall>[];
      final pending = Completer<bool>();
      Uint8List? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'exportResource') return null;
        calls.add(call);
        saved = File(call.arguments['path'] as String).readAsBytesSync();
        return calls.length == 1 ? await pending.future : true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: RoleProfile(chat, role: chat.role('桃'), actionsOnly: true),
            ),
          ),
        ),
      );
      final more = find.bySemanticsLabel('更多角色操作');
      Future<void> open() async {
        await tester.tap(more);
        await frames(tester);
        expect(find.text('分享角色'), findsOneWidget);
      }

      Future<void> waitFor(bool Function() done) async {
        for (var i = 0; i < 120 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(done(), isTrue);
      }

      await open();
      expect(calls, isEmpty);
      await tester.tap(find.text('下载角色卡'));
      await waitFor(() => calls.isNotEmpty);
      await frames(tester);
      final first = File(calls.single.arguments['path'] as String);
      expect(first.existsSync(), isTrue);
      await tester.tap(more);
      await frames(tester);
      expect(find.text('下载角色卡'), findsNothing);
      pending.complete(false);
      await waitFor(() => !first.parent.existsSync());
      await frames(tester);
      expect(find.text('角色卡已保存'), findsNothing);
      await open();
      await tester.tap(find.text('下载角色卡'));
      await waitFor(() => find.text('角色卡已保存').evaluate().isNotEmpty);
      expect(calls, hasLength(2));
      expect(calls.last.arguments['name'], '桃.png');
      expect(calls.last.arguments['mime'], 'image/png');
      expect(
        File(calls.last.arguments['path'] as String).existsSync(),
        isFalse,
      );
      expect(_pngSize(saved!), (576, 768));
      final imported = (await tester.runAsync(
        () => importRoleCard(saved!, '自建'),
      ))!;
      expect(imported.role.description, '角色资料');
      expect(_pngSize(imported.photo!.bytes), (400, 200));
      expect(_pngSize(imported.cover!.bytes), (576, 768));
      expect(store.writes, isEmpty);
    },
  );

  testWidgets(
    'role card export keeps cover dimensions and uses gallery framing without a cover',
    (tester) async {
      await tester.runAsync(() async {
        final raw = await _twoColorPhoto();
        final avatar = RolePhoto(await _testPicture(raw, 256, 256));
        final cover = RolePhoto(await _testPicture(raw, 576, 768));
        const role = ChatRole('纸鸢', '风', opening: '你好');
        final saved = await exportRoleCard(role, avatar, cover);
        expect(_pngSize(saved), (576, 768));
        final imported = await importRoleCard(saved, '自建');
        expect(_pngSize(imported.photo!.bytes), (256, 256));
        expect(_pngSize(imported.cover!.bytes), (576, 768));
        expect(imported.role.opening, '你好');
        final fallback = await exportRoleCard(role, avatar, null);
        expect(_pngSize(fallback), (576, 768));
        final restored = await importRoleCard(fallback, '自建');
        expect(_pngSize(restored.photo!.bytes), (256, 256));
        expect(restored.cover, isNull);
        expect(_pngSize(await exportRoleCard(role, null, null)), (576, 768));
        expect(_pngSize(await exportRoleCard(role, avatar, RolePhoto(raw))), (
          400,
          200,
        ));
        final custom = await exportRoleCard(
          const ChatRole('桃', '', aspectRatio: .8),
          avatar,
          null,
        );
        expect(_pngSize(custom), (614, 768));
      });
    },
  );

  testWidgets(
    'PNG role cards preserve portable fields, skip private paths and reject ordinary images',
    (tester) async {
      await tester.runAsync(() async {
        final bytes = await _twoColorPhoto();
        final photo = RolePhoto(bytes);
        const role = ChatRole(
          '小雨',
          '**{{char}}** 认识 {{user}}',
          category: '朋友',
          opening: '晚上好🌙',
          title: '伙伴',
          aspectRatio: .8,
          residence: '/private/work',
          motion: 'dynamic',
          clips: {'idle': '/private/m.mp4'},
          portraitBindings: {'memory': 'idle'},
          voiceOutput: 'provider-1',
          voicePlaybackRate: 1.2,
          accountVoice: RoleVoiceSelection(
            'provider-1',
            'id',
            '晴',
            settings: {'speed': 1.1},
          ),
        );
        final png = await exportRoleCard(role, photo, photo);
        expect(png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
        final raw = latin1.decode(png);
        final start = raw.indexOf('tEXtchara\x00');
        expect(start, greaterThan(0));
        final length = ByteData.sublistView(png).getUint32(start - 4);
        final data = utf8.decode(
          base64Decode(raw.substring(start + 10, start + 4 + length)),
        );
        expect(jsonDecode(data)['spec'], 'chara_card_v2');
        expect(data, isNot(contains('/private')));
        expect(data, isNot(contains('portraitBindings')));
        final card = await importRoleCard(png, '自建');
        expect(
          card.role.hasSameDetails(
            role.copyWith(
              residence: '',
              motion: '',
              clips: const {},
              portraitBindings: const {},
            ),
          ),
          isTrue,
        );
        expect(card.photo, isNotNull);
        expect(card.cover, isNotNull);
        expect(latin1.decode(card.cover!.bytes), isNot(contains('tEXtchara')));
        final placeholder = await exportRoleCard(role, null, null);
        final noPhoto = await importRoleCard(placeholder, '自建');
        expect(noPhoto.photo, isNull);
        expect(noPhoto.cover, isNull);
        final old = await importRoleCard(
          utf8.encode(
            jsonEncode({
              'data': {
                'name': '叶',
                'description': '旧版',
                'extensions': {
                  'relink': {
                    'avatarData': photo.encoded,
                    'coverData': photo.encoded,
                    'residence': '/private',
                  },
                },
              },
            }),
          ),
          '分组',
        );
        expect(old.role.category, '分组');
        expect(old.role.residence, isEmpty);
        expect(old.photo, isNotNull);
        expect(old.cover, isNotNull);
        await expectLater(importRoleCard(bytes, '自建'), throwsFormatException);
        png[start + 11] ^= 1;
        await expectLater(importRoleCard(png, '自建'), throwsFormatException);
      });
    },
  );

  testWidgets(
    'PNG import previews in a draft until create and keeps the original role',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('relink-card-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/role.png');
      await tester.runAsync(() async {
        final png = await exportRoleCard(
          const ChatRole('小雨', '喜欢雨天', opening: '你好，{{user}}'),
          RolePhoto(await _twoColorPhoto()),
          null,
        );
        await file.writeAsBytes(png);
      });
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/file_selector');
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openFile');
        expect(call.arguments['multiple'], false);
        return [file.path];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = _RolePhotoStore();
      final chat = ChatState(
        store,
        saved: const {'customRoles': '[{"name":"小雨","description":"原角色"}]'},
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ProviderScope(child: child!),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openRoleProfile(context, chat),
                child: const Text('新建'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('新建'));
      await frames(tester);
      final pick = find.bySemanticsLabel('导入角色卡');
      await tester.runAsync(() async {
        await tester.tap(pick);
      });
      for (var i = 0; i < 80 && find.text('小雨 2').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      await frames(tester);
      expect(find.text('小雨 2'), findsOneWidget);
      expect(store.writes, isEmpty);
      expect(chat.role('小雨').description, '原角色');
      await tester.tap(find.bySemanticsLabel('创建角色'));
      await frames(tester);
      expect(chat.role('小雨 2').description, '喜欢雨天');
      expect(chat.role('小雨 2').opening, '你好，{{user}}');
      expect(chat.rolePhoto('小雨 2').value, isNotNull);
      expect(chat.role('小雨').description, '原角色');
    },
  );

  testWidgets(
    'role creation uses the profile and commits text and crops together',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 900);
      addTearDown(tester.view.reset);
      final original = (await tester.runAsync(_twoColorPhoto))!;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        keyboardChannel.name,
        (_) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
      );
      addTearDown(
        () => messenger.setMockMessageHandler(keyboardChannel.name, null),
      );
      const channel = MethodChannel('app.rp.preview/platform');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'companionHaptic') return null;
        expect(call.method, 'pickProfilePhoto');
        return original;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = _RolePhotoStore();
      final chat = ChatState(store, saved: const {'contactView': 'grid'});
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ProviderScope(child: child!),
          home: Lobby(
            chat: chat,
            version: 'test',
            onOpenChat: (_, {id, role, prompt}) async {},
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey(LobbyTab.characters)));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('添加角色'));
      await frames(tester);
      final editor = find.byType(RoleProfile);
      expect(editor, findsOneWidget);
      expect(find.text('人设'), findsOneWidget);
      expect(find.text('记忆'), findsOneWidget);
      expect(find.text('开场白'), findsOneWidget);
      expect(find.text('编辑名称与简介'), findsNothing);
      expect(find.text('工作区'), findsNothing);
      final hint = find.text('你心里的 TA...');
      final personaCard = find
          .ancestor(of: find.text('人设'), matching: find.byType(ClipRRect))
          .first;
      expect(tester.getCenter(hint), tester.getCenter(personaCard));
      await tester.tap(find.text('开场白'));
      await frames(tester);
      expect(find.byType(TextFormField), findsNothing);
      await tester.enterText(find.byType(TextField), '你好，{{user}}。');
      await tester.tap(find.bySemanticsLabel('保存'));
      await frames(tester);
      expect(store.writes, isEmpty);
      await tester.tap(find.text('记忆'));
      await frames(tester);
      final create = find.bySemanticsLabel('创建角色');
      expect(create, findsOneWidget);
      expect(find.text('设定'), findsNothing);
      expect(find.bySemanticsLabel('更多角色操作'), findsNothing);
      await tester.tap(find.bySemanticsLabel('声音'));
      await frames(tester);
      await tester.tap(find.text('语音提供商'));
      await frames(tester);
      await tester.tap(find.text('未选择').last);
      await frames(tester);
      await tester.tap(find.bySemanticsLabel('角色设定'));
      await frames(tester);
      expect(store.writes, isEmpty);
      await tester.tap(find.bySemanticsLabel('编辑头像'));
      await frames(tester);
      for (final item in ['工作区', '从剪贴板导入', '作者', '分组']) {
        expect(find.text(item), findsNothing);
      }
      await tester.tap(find.text('编辑名称'));
      await frames(tester);
      expect(find.byType(TextFormField), findsOneWidget);
      expect(find.text('一句话简介'), findsNothing);
      await tester.enterText(find.byType(TextFormField), '纸鸢');
      await tester.tap(find.text('保存'));
      await frames(tester);
      await tester.tap(find.text('人设'));
      await frames(tester);
      await tester.enterText(find.byType(TextField), '第一行\n第二行');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('保存'));
      await frames(tester);
      expect(hint, findsNothing);
      expect(find.text('第一行\n第二行'), findsOneWidget);
      expect(chat.roles.any((role) => role.name == '纸鸢'), isFalse);

      Future<void> cropAvatar() async {
        await tester.tap(find.bySemanticsLabel('更换静态头像'));
        final frame = find.byKey(const ValueKey('avatar-crop-viewport'));
        await _waitForImage(tester, frame.hitTestable());
        await frames(tester);
        final size = tester.getSize(frame);
        expect(size.aspectRatio, closeTo(1, .01));
        await tester.timedDragFrom(
          tester.getCenter(frame),
          Offset(size.width * -.65, 0),
          const Duration(milliseconds: 250),
        );
        await tester.tap(find.text('保存'));
        await _waitForImage(tester, find.text('保存生效').hitTestable());
        await frames(tester);
      }

      final pencil = find.bySemanticsLabel('编辑头像');
      await tester.tap(pencil);
      await frames(tester);
      await tester.tap(find.text('更换虚拟形象'));
      await frames(tester);
      await cropAvatar();
      await tester.tap(find.text('角色封面'));
      await _waitForImage(
        tester,
        find.byKey(const ValueKey('background-crop-stage')).hitTestable(),
      );
      await frames(tester);
      await tester.tap(find.text('保存封面'));
      await _waitForImage(tester, find.text('保存生效').hitTestable());
      await frames(tester);
      await tester.tap(find.text('保存生效'));
      await _waitForImage(tester, create.hitTestable());
      await frames(tester);
      expect(chat.rolePhoto('纸鸢').value, isNull);
      expect(chat.roleCover('纸鸢').value, isNull);
      expect(store.saved, isEmpty);
      expect(find.byKey(const ValueKey('draft-orb')), findsNothing);
      await tester.tap(create);
      await frames(tester);
      expect(editor, findsNothing);
      expect(chat.role('纸鸢').description, '第一行\n第二行');
      expect(chat.role('纸鸢').opening, '你好，{{user}}。');
      expect(chat.role('纸鸢').category, '自建');
      expect(chat.role('纸鸢').voiceOutput, isEmpty);
      expect(store.writes, hasLength(1));
      final firstAvatar = chat.rolePhoto('纸鸢').value!;
      final firstCover = chat.roleCover('纸鸢').value!;
      final bytes = ByteData.sublistView(base64Decode(firstCover.encoded));
      expect((bytes.getUint32(16), bytes.getUint32(20)), (576, 768));
      Future<(int, int, int)> sample(RolePhoto photo) async {
        final codec = await ui.instantiateImageCodec(
          base64Decode(photo.encoded),
        );
        final frame = (await codec.getNextFrame()).image;
        try {
          final rgba = (await frame.toByteData())!;
          return (
            frame.width,
            frame.height,
            rgba.getUint32(
              ((frame.height ~/ 2) * frame.width + frame.width ~/ 2) * 4,
            ),
          );
        } finally {
          frame.dispose();
          codec.dispose();
        }
      }

      expect(await tester.runAsync(() => sample(firstAvatar)), (
        512,
        512,
        0x0000ffff,
      ));
      final card = find.byKey(const ValueKey('纸鸢'));
      await tester.tap(card);
      await frames(tester);
      expect(create, findsNothing);
      expect(find.bySemanticsLabel('发消息'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('更多角色操作'));
      await frames(tester);
      expect(find.text('作者'), findsNothing);
      await tester.binding.handlePopRoute();
      await frames(tester);
      final writes = store.writes.length;
      await tester.tap(pencil);
      await frames(tester);
      expect(find.text('角色封面'), findsNothing);
      await tester.tap(find.text('更换虚拟形象'));
      await frames(tester);
      await tester.tap(find.text('角色封面'));
      await _waitForImage(
        tester,
        find.byKey(const ValueKey('background-crop-stage')).hitTestable(),
      );
      await frames(tester);
      await tester.tap(find.text('取消'));
      await frames(tester);
      expect(chat.roleCover('纸鸢').value, same(firstCover));
      expect(store.writes, hasLength(writes));
      await tester.binding.handlePopRoute();
      await frames(tester);
      Future<void> openMore() async {
        await tester.tap(find.bySemanticsLabel('更多角色操作'));
        await frames(tester);
        expect(find.text('角色封面'), findsNothing);
      }

      final nextAvatar = firstAvatar;
      final cache = PaintingBinding.instance.imageCache;
      final delete = find.text('删除角色');
      await openMore();
      await tester.tap(delete);
      await frames(tester);
      await tester.tap(find.text('取消'));
      await frames(tester);
      expect(chat.rolePhoto('纸鸢').value, same(nextAvatar));
      expect(chat.roleCover('纸鸢').value, same(firstCover));

      store.failNext = true;
      await openMore();
      await tester.tap(delete);
      await frames(tester);
      await tester.tap(find.text('删除'));
      await frames(tester);
      expect(find.text('角色删除失败，请重试'), findsOneWidget);
      expect(chat.rolePhoto('纸鸢').value, same(nextAvatar));
      expect(chat.roleCover('纸鸢').value, same(firstCover));

      final writesBeforeDeletion = store.writes.length;
      await openMore();
      await tester.tap(delete);
      await frames(tester);
      await tester.tap(find.text('删除'));
      await frames(tester);
      expect(editor, findsNothing);
      expect(card, findsNothing);
      expect(chat.rolePhoto('纸鸢').value, isNull);
      expect(chat.roleCover('纸鸢').value, isNull);
      expect(store.writes.length, writesBeforeDeletion + 1);
      expect(store.saved['customRoles'], '[]');
      expect(store.saved['rolePhotos'], '{}');
      expect(store.saved['roleCovers'], '{}');
      expect(cache.statusForKey(nextAvatar.image!).untracked, isTrue);
    },
  );

  testWidgets(
    'role avatar saves refresh just its inbox image and a failed image write keeps the old pair',
    (tester) async {
      final original = (await tester.runAsync(_twoColorPhoto))!;
      final photo = RolePhoto(original);
      final cover = RolePhoto(Uint8List.fromList(original));
      final store = _RolePhotoStore();
      final chat = ChatState(
        store,
        chats: [
          const Conversation('one', '纸鸢', [
            Message('reply', '第一句', user: false),
          ]),
          const Conversation('two', '松', [
            Message('other', '第二句', user: false),
          ]),
        ],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ProviderScope(child: child!),
          home: Lobby(
            chat: chat,
            version: 'test',
            onOpenChat: (_, {id, role, prompt}) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pictures = find.descendant(
        of: find.byKey(const ValueKey('纸鸢')),
        matching: find.byType(Image),
      );
      final unchanged = tester.element(find.text('第二句'));
      final firstSave = chat.saveRole(
        chat.role('纸鸢'),
        previousName: '纸鸢',
        photo: photo,
        cover: cover,
      );
      expect(await firstSave, isNull);
      await tester.pumpAndSettle();
      expect(tester.widget<Image>(pictures).image, same(photo.image));

      store.wait = Completer<void>();
      final next = RolePhoto(Uint8List.fromList(original));
      final pending = chat.saveRole(
        chat.role('纸鸢'),
        previousName: '纸鸢',
        photo: next,
      );
      await tester.pump();
      expect(chat.rolePhoto('纸鸢').value, same(photo));
      expect(tester.widget<Image>(pictures).image, same(photo.image));
      expect(
        PaintingBinding.instance.imageCache.statusForKey(photo.image!).tracked,
        isTrue,
      );
      store.wait!.complete();
      expect(await pending, isNull);
      var rowRebuilds = 0;
      final debug = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        debug?.call(element, builtOnce);
        if (element.widget.key == const ValueKey('松') ||
            element.widget.key == const ValueKey('纸鸢'))
          rowRebuilds++;
      };
      try {
        await tester.pumpAndSettle();
      } finally {
        debugOnRebuildDirtyWidget = debug;
      }
      expect(rowRebuilds, 0);
      expect(tester.element(find.text('第二句')), same(unchanged));
      expect(tester.widget<Image>(pictures).image, same(next.image));
      expect(chat.roleCover('纸鸢').value, same(cover));
      expect(
        PaintingBinding.instance.imageCache
            .statusForKey(photo.image!)
            .untracked,
        isTrue,
      );
      expect(store.writes.last.keys, ['rolePhotos']);

      store.failNext = true;
      final rejected = RolePhoto(Uint8List.fromList(original));
      await expectLater(
        chat.saveRole(
          chat.role('纸鸢'),
          previousName: '纸鸢',
          photo: rejected,
          cover: rejected,
        ),
        throwsStateError,
      );
      expect(chat.rolePhoto('纸鸢').value, same(next));
      expect(chat.roleCover('纸鸢').value, same(cover));
      expect(jsonDecode(store.saved['rolePhotos'] as String), {
        '纸鸢': next.encoded,
      });
      expect(jsonDecode(store.saved['roleCovers'] as String), {
        '纸鸢': cover.encoded,
      });
    },
  );
}

(int, int) _pngSize(Uint8List data) {
  final png = ByteData.sublistView(data);
  return (png.getUint32(16), png.getUint32(20));
}

Future<Uint8List> _testPicture(Uint8List source, int width, int height) async {
  final codec = await ui.instantiateImageCodec(
    source,
    targetWidth: width,
    targetHeight: height,
  );
  final image = (await codec.getNextFrame()).image;
  try {
    return Uint8List.sublistView(
      (await image.toByteData(format: ui.ImageByteFormat.png))!,
    );
  } finally {
    image.dispose();
    codec.dispose();
  }
}

Future<Uint8List> _twoColorPhoto() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, 200, 200),
      Paint()..color = const Color(0xffff0000),
    )
    ..drawRect(
      const Rect.fromLTWH(200, 0, 200, 200),
      Paint()..color = const Color(0xff0000ff),
    );
  final picture = recorder.endRecording();
  final image = await picture.toImage(400, 200);
  try {
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<void> _waitForImage(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (target.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
  }
  expect(target, findsWidgets);
}

class _AccountRoleChat extends ChatState {
  _AccountRoleChat(super.store, {required super.saved});
  final remote = _AccountVoiceRemote();

  @override
  DshRemote get dshConnection => remote;
}

class _AccountVoiceRemote implements DshRemote {
  int reads = 0;
  int memoryReads = 0;
  Map<String, Object?> core = const {
    'entries': [
      {'text': '喜欢读书'},
      {'text': '喜欢喝茶'},
    ],
  };
  final stickerReads = <String>[];

  @override
  Future<Map<String, Object?>> stickerCatalog(String roleId) async {
    stickerReads.add(roleId);
    return const {
      'folders': [
        {'id': 'abcdef0123456789abcdef0123456789', 'name': '猫猫'},
      ],
      'items': [],
    };
  }

  @override
  Future<Map<String, Object?>> saveMemoryDocument(
    String roleId,
    int revision,
    List<Map<String, Object?>> pages,
  ) async => core = {'entries': pages, 'revision': revision + 1};

  @override
  Future<Map<String, Object?>> memoryCore(String roleId) async {
    memoryReads++;
    return core;
  }

  @override
  Future<Map<String, Object?>> listAccountVoices(
    Map<String, Object> profile, {
    String? cursor,
  }) async {
    reads++;
    if (profile['protocol'] == 'deepseek-tts') {
      return {
        'voices': [
          for (final name in ['stella','tide']) {'id':name, 'name':name},
        ],
        'controls': const [],
      };
    }
    return {
      'voices': [
        {
          'id': 'account-voice',
          'name': '工作室音色',
          'category': 'cloned',
          'tags': {'gender': 'female', 'language': 'zh', 'tone': 'warm'},
        },
        {
          'id': 'second-voice',
          'name': 'Studio',
          'category': 'generated',
          'tags': {'gender': 'male', 'language': 'en', 'tone': 'deep'},
        },
      ],
      'controls': [
        {
          'id': 'stability',
          'label': '稳定度',
          'initial': 0.5,
          'choices': ['灵动', '自然', '稳定'],
        },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ProfileStore extends PreviewStore {
  String? saved;

  @override
  Future<void> save(Map<String, Object?> changed) async {
    saved = changed['userProfile'] as String?;
  }
}

class _CropVideo extends videos.VideoPlayerPlatform {
  int creates = 0, disposals = 0;
  final seeks = <int>[];
  Completer<void>? block;
  Duration position = Duration.zero;
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(videos.VideoCreationOptions options) async =>
      ++creates;
  @override
  Stream<videos.VideoEvent> videoEventsFor(int playerId) {
    final events = StreamController<videos.VideoEvent>(onCancel: () async {});
    events.add(
      videos.VideoEvent(
        eventType: videos.VideoEventType.initialized,
        size: const Size(1280, 720),
        duration: const Duration(seconds: 10),
      ),
    );
    return events.stream;
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<Duration> getPosition(int playerId) async => position;
  @override
  Future<void> seekTo(int playerId, Duration time) async {
    seeks.add(time.inMilliseconds);
    await block?.future;
    position = time;
  }

  @override
  Widget buildViewWithOptions(videos.VideoViewOptions options) =>
      ColoredBox(key: const ValueKey('crop-test-player'), color: Colors.blue);
  @override
  Future<void> dispose(int playerId) async {
    disposals++;
  }
}

class _RolePhotoStore extends PreviewStore {
  final saved = <String, Object?>{};
  final writes = <Map<String, Object?>>[];
  Completer<void>? wait;
  bool failNext = false;

  @override
  Future<void> save(Map<String, Object?> changed) async {
    await wait?.future;
    wait = null;
    if (failNext) {
      failNext = false;
      throw StateError('write failed');
    }
    writes.add(changed);
    saved.addAll(changed);
  }
}
