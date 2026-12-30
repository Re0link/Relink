import 'dart:convert';
import 'dart:io';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:relink/relink_dialog.dart';
import 'package:relink/companion_icons.dart';
import 'package:relink/folder_action.dart';
import 'package:relink/main.dart';
import 'package:flutter/foundation.dart';
import 'package:relink/work_folder_sheet.dart';
import 'dart:async';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/chat_history.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/resource_library.dart';
import 'package:relink/resource_store.dart';
import 'package:relink/space_library.dart';
import 'package:relink/spaces.dart';
import 'package:relink/workspace_location.dart';

class _Memory extends PreviewStore {
  final persisted = Completer<void>();
  final saved = <String, Object?>{};
  int viewWrites = 0;
  @override
  Future<void> save(Map<String, Object?> changed) async {
    if (changed.containsKey('resourceView')) viewWrites++;
    saved.addAll(changed);
    if (!persisted.isCompleted &&
        changed['chats'] is String &&
        (changed['chats'] as String).contains('作品讨论'))
      persisted.complete();
  }
}

class _Files extends ResourceStore {
  _Files(super.spaces, this.data);
  final List<ResourceItem> data;
  int scans = 0;
  int pins = 0;
  @override
  Future<List<ResourceItem>> scan() async {
    scans++;
    return data.toList();
  }

  @override
  Future<void> update(ResourceItem item, {String? name, bool? pin}) async {
    if (pin != null) pins++;
  }
}

void main() {
  testWidgets(
    'space long press and view switches never rescan the resource library',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('resource-icons-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final library = SpaceLibrary(root: () async => root);
      final id = (await tester.runAsync(
        () => library.install('灵感扭蛋机', '<html></html>'),
      ))!;
      final file = library.file(id);
      final stat = (await tester.runAsync(file.stat))!;
      final store = _Files(library, [
        ResourceItem(
          id,
          file,
          library.title(id),
          stat,
          false,
          space: library.tab(id),
        ),
      ]);
      final memory = _Memory();
      final chat = ChatState(memory, spaces: library);
      addTearDown(chat.dispose);
      Widget page() => ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ResourceLibraryPage(
              chat: chat,
              store: store,
              onDrawer: () {},
              bottom: 65,
            ),
          ),
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      final more = find.bySemanticsLabel('管理灵感扭蛋机');
      await tap(more);
      await tap(find.text('更改图标'));
      await tap(find.text('趣玩'));
      await tap(find.text('🎰').hitTestable());
      for (var i = 0; i < 60 && library.tab(id)!.icon != '🎰'; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.text('🎰'), findsOneWidget);
      for (var i = 0; i < 10; i++) {
        await tap(find.bySemanticsLabel('列表'));
      }
      expect(memory.saved['resourceView'], 'list2');
      expect(memory.viewWrites, 1);
      expect(store.scans, 1);
      expect(
        tester.getCenter(more).dx,
        greaterThan(tester.getRect(find.text('灵感扭蛋机')).right),
      );
      await tap(more);
      expect(find.text('更改图标'), findsOneWidget);
      expect(find.text('下载'), findsOneWidget);
      await tap(find.text('重命名'));
      await tap(find.text('取消'));
      await tester.longPress(find.text('灵感扭蛋机'));
      await tester.pumpAndSettle();
      await tap(find.text('重命名'));
      expect(find.byType(AlertDialog), findsNothing);
      await tap(find.text('取消'));
      await tap(find.text('灵感扭蛋机'));
      expect(
        tester.getRect(find.byType(SpacePage)),
        const Rect.fromLTWH(0, 0, 360, 780),
      );
      expect(find.byType(AppBar), findsNothing);
      expect(find.bySemanticsLabel('空间菜单'), findsNothing);
      final space = tester.state<SpacePageState>(find.byType(SpacePage));
      expect(await space.request('openSidebar', {}), isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(store.scans, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey('resources-list')),
        findsOneWidget,
      );
      expect(find.text('🎰'), findsOneWidget);
      expect(store.scans, 2);
    },
  );
  testWidgets(
    'mode switch survives sidebar dismissal and restores both rooms',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final memory = _Memory();
      final chat = ChatState(
        memory,
        saved: const {'open': 'a'},
        chats: const [
          Conversation('a', '小测', [], label: '聊天一'),
          Conversation('b', '小测', [], label: '聊天二'),
        ],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('小测').first);
      await tester.pumpAndSettle();
      Finder icon(String name) => find.byWidgetPredicate(
        (w) =>
            w is SvgPicture &&
            w.bytesLoader is SvgStringLoader &&
            (w.bytesLoader as SvgStringLoader).provideSvg(null) ==
                companionIcons[name],
      );
      Future<void> drawer() async {
        await tester.tap(find.bySemanticsLabel('聊天记录'));
        await tester.pumpAndSettle();
      }

      Future<void> toggle(String title) async {
        await drawer();
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      expect(icon('chatMenu'), findsOneWidget);
      final old = chat.openId;
      await tester.enterText(find.byType(EditableText), '聊天草稿');
      await toggle('创造');
      expect(chat.workMode, isTrue);
      expect(chat.current?.workId, chat.defaultFolderFor('小测').id);
      expect(chat.needsWorkFolder(chat.current), isFalse);
      expect(icon('createSparkle'), findsOneWidget);
      expect(icon('phone'), findsNothing);
      final hint = find.text('当前暂无工作区');
      expect(hint, findsNothing);
      expect(find.byType(EditableText), findsOneWidget);
      await tester.enterText(find.byType(EditableText), '默认创作草稿');
      await toggle('聊天');
      expect(find.text('聊天草稿'), findsOneWidget);
      await toggle('创造');
      expect(find.text('默认创作草稿'), findsOneWidget);
      final platform =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(workspaceChannel, (call) async {
        expect(call.method, 'pickWorkspaceTree');
        return {'uri': 'content://test.documents/tree/roleA', 'label': '素材'};
      });
      addTearDown(
        () => platform.setMockMethodCallHandler(workspaceChannel, null),
      );
      await drawer();
      await tester.tap(
        find.descendant(
          of: find.byType(ChatHistory),
          matching: find.bySemanticsLabel('添加工作区'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '我们的家');
      await tester.tap(find.text('从手机选择文件夹'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      final folder = chat.workFolders.value.single;
      expect(folder.name, '我们的家');
      expect(folder.location!.label, '素材');
      expect(hint, findsNothing);
      expect(find.text('选择工作区'), findsNothing);
      expect(find.text('创造模式'), findsNothing);
      expect(find.byType(ChatHistory), findsNothing);
      final work = chat.openId;
      expect(chat.current?.workId, folder.id);
      await tester.enterText(find.byType(EditableText), '工作草稿');
      await drawer();
      await tester.tap(find.byTooltip('新建创造').last);
      await tester.pumpAndSettle();
      expect(chat.openId, work);
      expect(find.text('工作草稿'), findsOneWidget);
      await toggle('聊天');
      expect(icon('chatMenu'), findsOneWidget);
      expect(chat.openId, old);
      expect(find.text('聊天草稿'), findsOneWidget);
      await toggle('创造');
      expect(chat.openId, work);
      expect(find.text('工作草稿'), findsOneWidget);
      await drawer();
      await tester.tap(find.text('模板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(workTemplates.first.$1));
      await tester.pumpAndSettle();
      expect(chat.current?.workId, folder.id);
      expect(chat.openId, isNot(work));
      expect(find.text(workTemplates.first.$3), findsOneWidget);
      expect(chat.current?.messages, isEmpty);
    },
  );

  test(
    'workspace settings and both modes persist without removing local files',
    () async {
      final root = await Directory.systemTemp.createTemp('worktest-');
      addTearDown(() => root.delete(recursive: true));
      final memory = _Memory();
      final chat = ChatState(
        memory,
        saved: const {'open': 'b'},
        chats: const [Conversation('a', '小测', []), Conversation('b', '小测', [])],
      );
      addTearDown(chat.dispose);
      chat.switchWorkMode(true);
      final base = await Directory(
        '${root.path}/.work-roles/${chat.roleIdFor('小测')}',
      ).create(recursive: true);
      final first = await base.createTemp('first-');
      final second = await base.createTemp('second-');
      final file = await File('${second.path}/notes.txt').writeAsString('keep');
      final folder = await chat.addWorkFolder(
        '小测',
        WorkspaceLocation.internal(first.path, '主目录'),
      );
      final edited = folder.updated(
        title: '我们的家',
        pinned: true,
        directories: [
          folder.location!,
          WorkspaceLocation.internal(second.path, '附加目录'),
        ],
      );
      await chat.updateWorkFolder(edited);
      final task = chat.startWork('小测', edited);
      chat.open(task);
      chat.setWorkFolderExpanded(edited, false);
      expect(chat.send('开始创作'), isTrue);
      chat.stop();
      chat.rename(task, '作品讨论');
      await memory.persisted.future.timeout(const Duration(seconds: 5));
      final restored = await ChatState.restore(memory, memory.saved);
      addTearDown(restored.dispose);
      final loaded = restored.workFolders.value.single;
      expect(loaded.name, '我们的家');
      expect(loaded.pinned, isTrue);
      expect(loaded.extra.single.path, second.path);
      expect(restored.workFolderExpanded(loaded), isFalse);
      expect(restored.workMode, isTrue);
      restored.switchWorkMode(false);
      expect(restored.openId, 'b');
      restored.switchWorkMode(true);
      expect(restored.openId, task);
      final store = ResourceStore(
        SpaceLibrary(root: () async => root),
        root: () async => root,
      );
      expect(await store.scan(), isEmpty);
      final moved = loaded.updated(directories: loaded.extra);
      await restored.updateWorkFolder(moved);
      expect(restored.needsWorkFolder(restored.current), isTrue);
      await restored.removeWorkFolder(moved);
      expect(
        restored.conversations.map((item) => item.id),
        isNot(contains(task)),
      );
      expect(restored.current?.workId, restored.defaultFolderFor('小测').id);
      restored.switchWorkMode(false);
      expect(restored.openId, 'b');
      expect(await file.readAsString(), 'keep');
    },
  );

  test('draft inputs stay separate until an accepted first send', () async {
    final memory = _Memory();
    final chat = ChatState(memory);
    addTearDown(chat.dispose);
    chat.newConversation('桃');
    chat.keepComposer(const TextEditingValue(
      text: '普通聊天',
      selection: TextSelection(baseOffset: 1, extentOffset: 3),
    ));
    final id = chat.startPortraitWork('桃', prompt: '开心');
    chat.open(id);
    chat.keepComposer(const TextEditingValue(text: '开心地跳起来'));
    chat.saveChatModelParameters(('a', 'b'), {'temperature': .3});
    expect(chat.send('  '), isFalse);
    expect(chat.readComposer(prompt: '开心').text, '开心地跳起来');
    final idle = chat.startPortraitWork('桃', prompt: '待机');
    expect(idle, isNot(id));
    chat.open(idle);
    expect(chat.readComposer(prompt: '待机').text, '待机');
    chat.switchWorkMode(false);
    expect(chat.openId, isEmpty);
    expect(chat.readComposer().text, '普通聊天');
    expect(chat.readComposer().selection, const TextSelection(baseOffset: 1, extentOffset: 3));
    chat.open(chat.startPortraitWork('桃', prompt: '开心'));
    expect(chat.openId, id);
    await Future<void>.delayed(Duration.zero);
    expect(chat.conversations, isEmpty);
    expect(memory.saved.containsKey('chats'), isFalse);
    expect(chat.send(chat.readComposer().text), isTrue);
    chat.stop();
    expect(chat.conversations.single.id, id);
    expect(chat.current!.messages.first.text, '开心地跳起来');
    expect(chat.readComposer().text, isEmpty);
    expect(chat.startPortraitWork('桃', prompt: '开心'), isNot(id));
    await Future<void>.delayed(Duration.zero);
    expect(memory.saved['composerDrafts'], isNot(contains('开心地跳起来')));
    expect(memory.saved['workDrafts'], isNot(contains(id)));
  });

  test('removing a workspace releases its unsent draft without writing history', () async {
    final memory = _Memory();
    final chat = ChatState(memory);
    addTearDown(chat.dispose);
    chat.newConversation('桃');
    final folder = await chat.addWorkFolder(
      '桃',
      WorkspaceLocation.internal('.work-roles/${chat.roleIdFor('桃')}/one', '测试'),
    );
    final id = chat.startWork('桃', folder);
    chat.open(id);
    chat.keepComposer(const TextEditingValue(text: '临时文字'));
    await chat.removeWorkFolder(folder);
    await Future<void>.delayed(Duration.zero);
    expect(chat.current?.workId, chat.defaultFolderFor('桃').id);
    expect(chat.conversations, isEmpty);
    expect(memory.saved.containsKey('chats'), isFalse);
    expect(memory.saved['composerDrafts'], isNot(contains('临时文字')));
    expect(memory.saved['workDrafts'], isNot(contains(id)));
  });

  test('role drafts follow renames and disappear on deletion', () async {
    final memory = _Memory();
    final chat = ChatState(memory);
    addTearDown(chat.dispose);
    await chat.saveRole(const ChatRole('海风', ''));
    chat.newConversation('海风');
    chat.keepComposer(const TextEditingValue(text: '私聊草稿'));
    chat.open(chat.startPortraitWork('海风', prompt: '开心'));
    chat.keepComposer(const TextEditingValue(text: '形象草稿'));
    await chat.saveRole(
      chat.role('海风').copyWith(name: '北风'),
      previousName: '海风',
    );
    expect(chat.current?.role, '北风');
    expect(chat.readComposer().text, '形象草稿');
    chat.switchWorkMode(false);
    expect(chat.readComposer().text, '私聊草稿');
    chat.switchWorkMode(true);
    await chat.deleteRole('北风');
    expect(chat.current, isNull);
    expect(jsonDecode(memory.saved['composerDrafts'] as String), isEmpty);
    expect(jsonDecode(memory.saved['workDrafts'] as String), isEmpty);
    expect(chat.conversations, isEmpty);
  });

  test('work labels stay independent of role directories and drafts', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final platform =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final root = Directory.systemTemp.createTempSync('work-roles-');
    addTearDown(() => root.deleteSync(recursive: true));
    platform.setMockMethodCallHandler(
      workspaceChannel,
      (call) async => root.path,
    );
    addTearDown(
      () => platform.setMockMethodCallHandler(workspaceChannel, null),
    );
    final chat = ChatState(_Memory());
    addTearDown(chat.dispose);
    Future<WorkspaceLocation> location(String role) async {
      final base = await WorkspaceLocation.workDirectory(chat.roleIdFor(role));
      final dir = Directory('${base.path}/creation')..createSync();
      File('${dir.path}/notes.txt').writeAsStringSync(role);
      return WorkspaceLocation.internal(dir.path, 'creation');
    }

    final a = await chat.addWorkFolder('甲', await location('甲'), title: '2');
    final b = await chat.addWorkFolder('乙', await location('乙'), title: '刚刚');
    expect(a.root, isNot(b.root));
    expect(File('${a.root}/notes.txt').readAsStringSync(), '甲');
    expect(File('${b.root}/notes.txt').readAsStringSync(), '乙');
    await expectLater(chat.addWorkFolder('乙', a.location!), throwsStateError);
    await expectLater(
      chat.addWorkFolder('乙', WorkspaceLocation.internal(root.path, '公共根目录')),
      throwsStateError,
    );
    await expectLater(
      chat.updateWorkFolder(b.updated(directories: [b.location!, a.location!])),
      throwsStateError,
    );
    final task = chat.startWork('乙', b);
    chat.open(task);
    final renamed = b.updated(title: '2');
    await chat.updateWorkFolder(renamed);
    expect(chat.startWork('乙', renamed), task);
    expect(chat.current?.dshWorkspace, b.root);
    expect(
      Directory('${Directory(b.root!).parent.path}/2').existsSync(),
      isFalse,
    );
    expect(renamed.location!.label, 'creation');
    final other = await chat.addWorkFolder('乙', b.location!, title: '2');
    expect(chat.startWork('乙', other), isNot(task));
    expect(
      chat.needsWorkFolder(
        Conversation('wrong', '甲', [], workId: b.id, dshWorkspace: b.root),
      ),
      isTrue,
    );
    await chat.addWorkFolder(
      '甲',
      WorkspaceLocation.external('content://docs/tree/primary%3Awork', '外部'),
    );
    await expectLater(
      chat.addWorkFolder(
        '乙',
        WorkspaceLocation.external(
          'content://docs/tree/primary%3Awork%2Ftest',
          '外部子目录',
        ),
      ),
      throwsStateError,
    );
  });

  test(
    'default work survives reopening and never borrows a project or another role',
    () async {
      final memory = _Memory();
      final chat = ChatState(memory);
      addTearDown(chat.dispose);
      chat.newConversation('甲');
      final folder = chat.defaultFolderFor('甲');
      expect(chat.defaultFolderFor('乙').id, isNot(folder.id));
      expect(() => chat.startWork('乙', folder), throwsStateError);
      final project = await chat.addWorkFolder(
        '甲',
        WorkspaceLocation.internal(
          '.work-roles/${folder.roleId}/project',
          '项目',
        ),
      );
      chat.switchWorkMode(true);
      expect(chat.current!.workId, folder.id);
      expect(chat.current!.dshWorkspace, isNull);
      chat.open(chat.startWork('甲', project));
      chat.open(chat.startPortraitWork('甲'));
      expect(chat.current!.workId, folder.id);
      expect(chat.current!.dshWorkspace, isNull);
      expect(chat.foldersFor('甲').toList(), [folder, project]);
      chat.keepComposer(const TextEditingValue(text: '改过的头像提示词'));
      await Future<void>.delayed(Duration.zero);
      expect(memory.saved.containsKey('chats'), isFalse);
      final restored = await ChatState.restore(memory, memory.saved);
      addTearDown(restored.dispose);
      expect(restored.current!.workId, folder.id);
      expect(restored.conversations, isEmpty);
      expect(restored.readComposer().text, '改过的头像提示词');
      expect(restored.startPortraitWork('甲'), restored.openId);
      expect(restored.current!.title, '动态形象');
      expect(restored.needsWorkFolder(restored.current), isFalse);
      expect(restored.foldersFor('甲').where((f) => f.isDefault), hasLength(1));
      expect(restored.workFolders.value.single.id, project.id);
    },
  );

  test('workspaces and work records reopen with role and path', () async {
    final memory = _Memory();
    final chat = ChatState(memory);
    addTearDown(chat.dispose);
    final role = chat.activeRole;
    final folder = await chat.addWorkFolder(
      role,
      WorkspaceLocation.internal(
        '.work-roles/${chat.roleIdFor(role)}/test-path',
        '测试',
      ),
    );
    final id = chat.startWork(role, folder);
    chat.open(id);
    expect(chat.send('开始创作'), isTrue);
    chat.stop();
    chat.rename(id, '作品讨论');
    expect(chat.current?.workId, folder.id);
    expect(() => chat.startWork('other', folder), throwsStateError);
    await memory.persisted.future.timeout(const Duration(seconds: 5));
    final restored = await ChatState.restore(memory, memory.saved);
    addTearDown(restored.dispose);
    expect(
      restored.workFolders.value.single.roleId,
      restored.existingRoleId(role),
    );
    expect(restored.current?.workId, folder.id);
    expect(restored.current?.dshWorkspace, folder.root);
    expect(restored.current?.title, '作品讨论');
  });
  test(
    'space updates preserve saves and resource removal leaves originals alone',
    () async {
      final root = await Directory.systemTemp.createTemp('resources-');
      addTearDown(() => root.delete(recursive: true));
      final work = await Directory(
        '${root.path}/.work-roles/role/folder',
      ).create(recursive: true);
      final note = await File('${work.path}/notes.txt').writeAsString('text');
      final app = await File(
        '${work.path}/space.html',
      ).writeAsString('<html>one</html>');
      final spaces = SpaceLibrary(root: () async => root);
      final store = ResourceStore(spaces, root: () async => root);
      await File('${work.path}/image-gen.mjs').writeAsString('code');
      await File('${work.path}/image-gen.config.json').writeAsString('{}');
      expect(await store.scan(), isEmpty);
      final incoming = await Directory('${root.path}/spaces/incoming').create();
      final spaceId = 'a' * 32;
      final title = base64Url.encode(utf8.encode('空间A')).replaceAll('=', '');
      Future<File> publish(int revision) => app.copy(
        '${incoming.path}/$spaceId.180000000000$revision-${'b' * 32}.$title.html',
      );
      await publish(1);
      final initial = await store.scan();
      expect(initial, hasLength(1));
      final space = initial.singleWhere((i) => i.space != null);
      expect(spaces.tabs, isEmpty);
      await spaces.setSidebar(space.id, true);
      await spaces.save(space.id, 'saved');
      await app.writeAsString('<html>changed</html>');
      await store.scan();
      expect(await spaces.source(space.id), contains('one'));
      await publish(2);
      await store.scan();
      expect(spaces.tabs.single.spaceId, space.id);
      expect(await spaces.load(space.id), 'saved');
      expect(await spaces.source(space.id), contains('changed'));
      await store.remove(space);
      expect(await File('${work.path}/image-gen.mjs').exists(), isTrue);
      expect(await store.scan(), isEmpty);
      expect(await note.readAsString(), 'text');
      await store.upload(XFile(note.path));
      final copy = (await store.scan()).single;
      await store.update(copy, name: '副本', pin: true);
      final reopened = ResourceStore(spaces, root: () async => root);
      final item = (await reopened.scan()).single;
      expect(item.pinned, isTrue);
      expect(item.exportName, '副本.txt');
      await reopened.remove(item);
      expect(await reopened.scan(), isEmpty);
      expect(await note.exists(), isTrue);
      await store.upload(XFile(app.path));
      final htmlFile = (await store.scan()).single;
      expect(htmlFile.type, ResourceType.file);
      await store.remove(htmlFile);
      expect(await store.scan(), isEmpty);
      expect(await app.exists(), isTrue);
    },
  );
  test('repeated searches do not sort files again', () async {
    final f = File('pubspec.yaml');
    final stat = await f.stat();
    final data = List.generate(
      500,
      (i) => ResourceItem('$i', f, 'n$i', stat, i == 2),
    );
    final results = ResourceResults();
    for (int i = 0; i < 20; i++) {
      results.reset(data, ResourceSort.name);
      expect(results.filter(null, 'n$i'), isNotEmpty);
    }
    expect(results.sorts, 1);
    results.reset(data, ResourceSort.size);
    expect(results.sorts, 2);
    expect(results.filter(null, '').first.id, '2');
  });
  testWidgets(
    'empty library centers the blue upload action above the dock without rescanning',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      final chat = ChatState(_Memory());
      addTearDown(chat.dispose);
      final store = _Files(chat.spaces, []);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ResourceLibraryPage(
                chat: chat,
                store: store,
                onDrawer: () {},
                bottom: 65,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final block = find.byType(FolderAction);
      final button = find.widgetWithText(FilledButton, '上传资源');
      expect(
        tester.widget<FilledButton>(button).style?.backgroundColor?.resolve({}),
        const Color(0xff0064e0),
      );
      for (final size in [const Size(360, 780), const Size(412, 915)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final top = tester.getTopLeft(find.byType(RefreshIndicator)).dy;
        expect(
          tester.getCenter(block).dy,
          closeTo((top + size.height - 65) / 2, 1),
        );
        expect(tester.getCenter(button).dx, closeTo(size.width / 2, 1));
        expect(
          tester.getCenter(find.text('当前暂无资源')).dx,
          closeTo(size.width / 2, 1),
        );
        expect(button.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.bySemanticsLabel('列表'));
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      expect(store.scans, 1);
      await tester.drag(find.text('当前暂无资源'), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(store.scans, 2);
    },
  );
  testWidgets(
    'library menu opens existing system files and search never rescans',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final memory = _Memory();
      final chat = ChatState(memory);
      addTearDown(chat.dispose);
      final f = File('pubspec.yaml');
      final stat = await tester.runAsync(f.stat);
      final store = _Files(chat.spaces, [
        ResourceItem('a', f, '测试.yaml', stat!, false),
        ResourceItem('b', f, 'other.yaml', stat, false),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ResourceLibraryPage(
                chat: chat,
                store: store,
                onDrawer: () {},
                bottom: 65,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      expect(find.text('测试.yaml'), findsOneWidget);
      for (final (button, last) in [
        ('筛选', '文件'),
        ('排序', '文件大小'),
        ('尺寸', '三列紧凑'),
      ]) {
        await tester.tap(find.text(button));
        await tester.pump();
        final option = find.text(last);
        expect(
          option.hitTestable(),
          findsOneWidget,
          reason: '${button}首帧应能点击最后一项',
        );
        final first = tester.getRect(option);
        await tester.pumpAndSettle();
        expect(tester.getRect(option), first);
        await tap(option);
      }
      await tap(find.bySemanticsLabel('列表'));
      expect(memory.saved['resourceView'], 'list3');
      final restored = await ChatState.restore(memory, memory.saved);
      addTearDown(restored.dispose);
      expect(restored.resourceList, isTrue);
      expect(restored.resourceColumns, 3);
      expect(find.bySemanticsLabel('管理测试.yaml'), findsOneWidget);
      await tester.longPress(find.text('测试.yaml'));
      await tester.pumpAndSettle();
      expect(find.text('更改图标'), findsNothing);
      await tap(find.text('固定'));
      expect(store.pins, 1);
      await tap(find.bySemanticsLabel('搜索资源'));
      for (final text in ['测', '测试', '测试.']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.pump();
      }
      expect(find.text('other.yaml'), findsNothing);
      expect(store.scans, 1);
      await tap(find.text('取消'));
      await tap(find.bySemanticsLabel('更多'));
      expect(find.text('上传资源'), findsOneWidget);
      expect(find.text('导入空间'), findsNothing);
      final temp = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('sys-files-'),
      ))!;
      addTearDown(() => temp.delete(recursive: true));
      final platform = tester.binding.defaultBinaryMessenger;
      var rootReads = 0;
      platform.setMockMethodCallHandler(workspaceChannel, (call) async {
        expect(call.method, 'systemFilesPath');
        rootReads++;
        return temp.path;
      });
      addTearDown(
        () => platform.setMockMethodCallHandler(workspaceChannel, null),
      );
      final dir = Directory(
        '${temp.path}/no_backup/dsh/workspace/.work-roles/abc',
      );
      await tester.runAsync(() async {
        await Directory('${temp.path}/files/resources').create(recursive: true);
        await dir.create(recursive: true);
        await File('${dir.path}/人设.md').writeAsString('sample');
      });
      Future<void> waitFor(Finder target) async {
        await tester.pump();
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(target, findsOneWidget);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('系统文件'));
      await waitFor(find.text('no_backup'));
      expect(find.text('files'), findsOneWidget);
      for (final absent in [
        '日常点滴',
        'MEMORY.md',
        '人设.md',
        '创造工作区',
        '应用内文件',
        '角色工作区',
        '资源库',
        '测试.yaml',
      ]) {
        expect(find.text(absent), findsNothing);
      }
      for (final (parent, child) in [
        ('no_backup', 'dsh'),
        ('dsh', 'workspace'),
        ('workspace', '.work-roles'),
        ('.work-roles', 'abc'),
        ('abc', '人设.md'),
      ]) {
        await tester.tap(find.text(parent));
        await waitFor(find.text(child));
      }
      await tester.tap(find.text('人设.md'));
      await waitFor(find.bySemanticsLabel('更多操作'));
      expect(find.text('sample', findRichText: true), findsWidgets);
      expect(find.bySemanticsLabel('编辑文件'), findsNothing);
      expect(rootReads, 1);
      expect(store.scans, 1);
    },
  );
  testWidgets(
    'history hints center after deleting the last chat and searching with a keyboard',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final chat = ChatState(
        _Memory(),
        saved: const {'open': 'last'},
        chats: const [Conversation('last', '小测', [], label: '最后一条记录')],
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text('小测').first);
      await tap(find.bySemanticsLabel('聊天记录'));
      expect(find.text('最后一条记录'), findsOneWidget);
      await tap(find.bySemanticsLabel('更多操作'));
      await tap(find.text('删除对话'));
      expect(find.byType(RelinkDialog), findsOneWidget);
      expect(find.text('删除这段对话？'), findsOneWidget);
      await tap(find.text('取消'));
      expect(chat.conversations, hasLength(1));
      await tap(find.bySemanticsLabel('更多操作'));
      await tap(find.text('删除对话'));
      await tap(find.text('删除'));
      expect(chat.conversations, isEmpty);
      expect(find.text('最后一条记录'), findsNothing);
      final history = find.byType(ChatHistory);
      final search = find.descendant(
        of: history,
        matching: find.byType(TextField),
      );
      void centered(String message) {
        final top = tester
            .getBottomLeft(
              find
                  .ancestor(
                    of: find.text('聊天'),
                    matching: find.byType(GestureDetector),
                  )
                  .first,
            )
            .dy;
        final bottom = tester.getTopLeft(search).dy;
        final center = tester.getCenter(find.text(message));
        expect(center.dx, closeTo(tester.getCenter(history).dx, 1));
        expect(center.dy, closeTo((top + bottom) / 2, 8));
      }

      centered('暂无聊天记录');
      expect(find.text('没有找到相关对话'), findsNothing);
      await tester.enterText(search, '不存在');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      centered('没有找到相关对话');
      await tester.tap(find.text('创造'));
      await tester.pumpAndSettle();
      await tester.enterText(search, '不存在');
      await tester.pumpAndSettle();
      centered('没有找到相关对话');
    },
  );
  testWidgets('history separates chat and work under the correct folder', (
    tester,
  ) async {
    final chat = ChatState(
      _Memory(),
      saved: const {'draftRole': '小测'},
      chats: const [Conversation('chat', '小测', [], label: '普通记录')],
    );
    addTearDown(chat.dispose);
    final folder = await chat.addWorkFolder(
      '小测',
      WorkspaceLocation.internal(
        '.work-roles/${chat.roleIdFor('小测')}/path',
        '我们的家',
      ),
    );
    final id = chat.startWork('小测', folder);
    chat.open(id);
    expect(chat.send('倒计时'), isTrue);
    chat.stop();
    chat.rename(id, '冬至倒计时');
    chat.open('chat');
    WorkFolder? selected;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ChatHistory(
              chat: chat,
              onOpen: chat.open,
              onNew: () {},
              onRole: (_) {},
              onDelete: (_) {},
              onWork: (v) => selected = v,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('普通记录'), findsOneWidget);
    expect(find.text('冬至倒计时'), findsNothing);
    await tester.tap(find.text('创造'));
    await tester.pumpAndSettle();
    expect(find.text('普通记录'), findsNothing);
    expect(find.text('冬至倒计时'), findsOneWidget);
    final art = find
        .byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter.runtimeType.toString() == '_FolderPainter',
        )
        .last;
    final folderInk = find
        .ancestor(of: find.text('我们的家'), matching: find.byType(InkWell))
        .first;
    final row = tester.getRect(folderInk);
    expect(row.height, 42);
    final childInk = find
        .ancestor(of: find.text('冬至倒计时'), matching: find.byType(InkWell))
        .first;
    expect(row.right, tester.getRect(childInk).right);
    expect(
      row.contains(tester.getCenter(find.bySemanticsLabel('工作区选项'))),
      isTrue,
    );
    expect(row.contains(tester.getCenter(find.byTooltip('新建创造').last)), isTrue);
    final opened = tester.widget<CustomPaint>(art).painter!;
    await tester.tap(find.text('我们的家'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    final moving = tester.widget<CustomPaint>(art).painter!;
    expect(moving.shouldRepaint(opened), isTrue);
    expect(find.text('冬至倒计时'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(
      tester.widget<CustomPaint>(art).painter!.shouldRepaint(moving),
      isTrue,
    );
    expect(find.text('冬至倒计时'), findsNothing);
    await tester.tap(find.byTooltip('新建创造').last);
    expect(selected, folder);
    await tester.tap(find.bySemanticsLabel('工作区选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('置顶工作区'));
    await tester.pumpAndSettle();
    expect(chat.workFolders.value.single.pinned, isTrue);
    expect(find.text('置顶'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('工作区选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工作区设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('重命名工作区'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '小屋');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(chat.workFolders.value.single.name, '小屋');
    expect(chat.current?.workId, folder.id);
  });
  testWidgets(
    'long work search builds only visible records and ignores normalized repeats',
    (tester) async {
      final chat = ChatState(
        _Memory(),
        saved: const {'open': 'r0', 'roleIds': '{"小测":"owner"}'},
        chats: [
          for (int i = 0; i < 1000; i++)
            Conversation(
              'r$i',
              '小测',
              const [],
              workId: 'folder',
              label: 'task $i',
            ),
        ],
      );
      addTearDown(chat.dispose);
      chat.workFolders.value = [
        WorkFolder(
          'folder',
          chat.roleIdFor('小测'),
          const WorkspaceLocation.internal('.work-roles/owner/root', '家'),
        ),
      ];
      Widget scene() => ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ChatHistory(
              chat: chat,
              onOpen: chat.open,
              onRole: (_) {},
              onNew: () {},
              onDelete: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpWidget(scene());
      await tester.pumpAndSettle();
      final rows = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_HistoryItem',
        skipOffstage: false,
      );
      expect(rows.evaluate().length, inInclusiveRange(1, 30));
      await tester.tap(find.text('家'));
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(scene());
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      await tester.enterText(find.byType(TextField), 'task 999');
      await tester.pumpAndSettle();
      expect(rows, findsOneWidget);
      expect(find.text('task 999'), findsNWidgets(2));
      expect(find.text('家'), findsNothing);
      expect(chat.workFolderExpanded(chat.workFolders.value.single), isFalse);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      await tester.tap(find.text('家'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final rowCount = rows.evaluate().length;
      expect(rowCount, inInclusiveRange(1, 30));
      final initial = debugOnRebuildDirtyWidget;
      var animationBuilds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget.runtimeType.toString() == '_HistoryItem')
          animationBuilds++;
      };
      try {
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(rows.evaluate().length, rowCount);
        }
      } finally {
        debugOnRebuildDirtyWidget = initial;
      }
      expect(animationBuilds, 0);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'task');
      await tester.pumpAndSettle();
      final row = tester.element(rows.first);
      final render = row.renderObject!;
      final print = debugPrint;
      final layouts = debugPrintLayouts;
      final paint = debugOnProfilePaint;
      final build = debugOnRebuildDirtyWidget;
      int builds = 0, paints = 0, layoutCount = 0;
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true &&
            message!.contains(render.toStringShort()))
          layoutCount++;
      };
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget.runtimeType.toString() == '_HistoryItem') builds++;
      };
      debugOnProfilePaint = (r) {
        if (identical(render, r)) paints++;
      };
      try {
        for (final input in ['TASK', ' task', 'Task ']) {
          await tester.enterText(find.byType(TextField), input);
          await tester.pumpAndSettle();
        }
      } finally {
        debugOnRebuildDirtyWidget = build;
        debugOnProfilePaint = paint;
        debugPrint = print;
        debugPrintLayouts = layouts;
      }
      expect((builds, layoutCount, paints), (0, 0, 0));
      await tester.enterText(find.byType(TextField), 'task 999');
      await tester.pumpAndSettle();
      expect(find.text('task 999'), findsNWidgets(2));
      expect(rows, findsOneWidget);
    },
  );
  testWidgets(
    'app directory picker creates and attaches a nested folder without keyboard rescans',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('picker-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final platform = tester.binding.defaultBinaryMessenger;
      int requests = 0;
      platform.setMockMethodCallHandler(workspaceChannel, (call) async {
        expect(call.method, 'workspacePath');
        requests++;
        return dir.path;
      });
      addTearDown(
        () => platform.setMockMethodCallHandler(workspaceChannel, null),
      );
      final chat = ChatState(_Memory());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => addWorkFolderSheet(ctx, chat, chat.activeRole),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> waitFor(String title) async {
        for (var i = 0; i < 50 && find.text(title).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pumpAndSettle();
        }
        expect(find.text(title), findsOneWidget);
      }

      await tap(find.text('打开'));
      final original = debugOnRebuildDirtyWidget;
      int builds = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget.runtimeType.toString() == '_WorkSheet') builds++;
      };
      try {
        for (final text in ['开', '开工', '开工啦']) {
          await tester.enterText(find.byType(TextField), text);
          await tester.pump();
        }
        for (final bottom in [80.0, 160.0, 280.0, 160.0, 80.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: bottom);
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = original;
      }
      expect(builds, 0);
      expect(requests, 0);
      await tap(find.text('选择应用内目录'));
      await waitFor('spaces');
      await tap(find.text('spaces'));
      await waitFor('暂无子文件夹');
      final crumb = find.text('Relink 应用目录', skipOffstage: false);
      expect(tester.getTopLeft(crumb).dx, lessThan(45));
      final sheetTop = tester.getTopLeft(
        find.text('选择应用内目录', skipOffstage: false),
      );
      await tap(find.bySemanticsLabel('新建文件夹'));
      final dialog = find.byType(TextFormField);
      final beforeKeyboard = tester.getCenter(dialog);
      for (final bottom in [80.0, 160.0, 280.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('选择应用内目录', skipOffstage: false)),
          sheetTop,
        );
      }
      expect(tester.getCenter(dialog).dy, lessThan(beforeKeyboard.dy));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '周末');
      await tap(find.text('新建'));
      await waitFor('添加「周末」');
      await tap(find.text('添加「周末」'));
      expect(find.text('开工啦'), findsOneWidget);
      expect(find.text('周末'), findsOneWidget);
      await tap(find.text('添加'));
      expect(requests, 1);
      final folder = chat.workFolders.value.single;
      expect(folder.location!.label, '周末');
      expect(
        await tester.runAsync(() => Directory(folder.location!.path!).exists()),
        isTrue,
      );
    },
  );

  testWidgets(
    'workspace picker preserves draft and Android grant after cancellation',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final platform = tester.binding.defaultBinaryMessenger;
      var count = 0;
      platform.setMockMethodCallHandler(workspaceChannel, (call) async {
        if (call.method == 'workspacePath') return 'root';
        if (call.method == 'pickWorkspaceTree')
          return ++count == 1
              ? null
              : {
                  'uri': 'content://test.documents/tree/external',
                  'label': '设备目录',
                };
        throw StateError(call.method);
      });
      addTearDown(
        () => platform.setMockMethodCallHandler(workspaceChannel, null),
      );
      final chat = ChatState(_Memory());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => addWorkFolderSheet(ctx, chat, chat.activeRole),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await tap('打开');
      await tester.enterText(find.byType(TextField), '旅行');
      await tap('从手机选择文件夹');
      await tap('从手机选择文件夹');
      expect(find.text('旅行'), findsOneWidget);
      await tap('添加');
      final folder = chat.workFolders.value.single;
      expect(folder.name, '旅行');
      expect(folder.location!.uri, 'content://test.documents/tree/external');
      expect(
        WorkspaceLocation.decode(folder.location!.encode())!.binding,
        folder.location!.binding,
      );
    },
  );
}
