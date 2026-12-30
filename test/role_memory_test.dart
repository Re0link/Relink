import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/chat_toolbox.dart';
import 'package:relink/companion_icons.dart';
import 'package:relink/controls.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/model_form_ui.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/role_memory.dart';
import 'package:relink/workspace_files.dart';

class _Remote implements DshRemote {
  int reads = 0;
  final writes = <Map<String, Object?>>[];
  final settings = <String, Map<String, Object?>>{};
  final grants = <String>{};
  final toggles = <(String, bool)>[];
  final loadedRoles = <String>[];
  @override
  Future<Map<String, Object?>> memorySettings(
    String roleId, {
    DshModelSelection? modelSelection,
  }) async {
    loadedRoles.add(roleId);
    return {
      'enabled': true,
      ...?settings[roleId],
      'tools': grants.contains(roleId),
    };
  }

  @override
  Future<Map<String, Object?>> toolboxSettings({
    DshModelSelection? modelSelection,
    required bool work,
    required String roleId,
    String? sessionId,
  }) async => {
    'toolGroups': {'web': '联网搜索', 'memory': '长期记忆'},
    'web': true,
    'memory': grants.contains(roleId),
  };

  @override
  Stream<Map<String, Object?>> watchMcpServers() => const Stream.empty();

  @override
  Future<void> setToolGroup(
    String key,
    bool enabled, {
    DshModelSelection? modelSelection,
    required bool work,
    required String roleId,
  }) async {
    expect(key, 'memory');
    expect(work, false);
    toggles.add((roleId, enabled));
    if (enabled) {
      grants.add(roleId);
    } else {
      grants.remove(roleId);
    }
  }

  @override
  Future<Map<String, Object?>> configureMemory(
    String roleId,
    Map<String, Object?> patch,
  ) async {
    writes.add(patch);
    settings[roleId] = {...?settings[roleId], ...patch};
    return memorySettings(roleId);
  }

  @override
  Future<Map<String, Object?>> describeSettings() async => {};
  @override
  Future<Map<String, Object?>> modelCatalog() async {
    reads++;
    return {
      'groups': [
        for (final id in ['a', 'b'])
          {
            'id': id,
            'name': '提供商 $id',
            'models': [
              {'model': 'flash', 'name': 'Flash'},
            ],
          },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Chat extends ChatState {
  _Chat(this.remote)
    : super(
        _Store(),
        saved: const {'open': 'test'},
        chats: const [
          Conversation('test', '桃', [], dshSession: 's', dshOrigin: 'local'),
          Conversation('other', '竹', [], dshSession: 't', dshOrigin: 'local'),
        ],
      );
  final _Remote remote;
  @override
  DshRemote get dshConnection => remote;
  @override
  String get dshOrigin => 'local';
}

class _Store extends PreviewStore {
  final saved = <String, Object?>{};
  int writes = 0;

  @override
  Future<void> save(Map<String, Object?> changed) async {
    writes++;
    saved.addAll(changed);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Finder toggle(String label) =>
      find.byWidgetPredicate((w) => w is RelinkToggle && w.label == label);

  testWidgets(
    'toolbox and memory settings share only the selected role grant',
    (tester) async {
      final remote = _Remote();
      final chat = _Chat(remote);
      addTearDown(chat.dispose);
      final peach = chat.roleIdFor('桃');
      final bamboo = chat.roleIdFor('竹');
      expect(chat.activeRole, '桃');
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => showConversationToolbox(context, chat),
                    child: const Text('工具'),
                  ),
                  TextButton(
                    onPressed: () => openMemorySettings(context, chat, '竹'),
                    child: const Text('竹的记忆设置'),
                  ),
                  TextButton(
                    onPressed: () =>
                        openMemoryFiles(context, chat, chat.role('桃')),
                    child: const Text('角色资料'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> close() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      bool value(String name) =>
          tester.widget<RelinkToggle>(toggle(name)).value;
      const readWrite = '允许角色查阅和修改记忆';
      await tap(find.text('工具'));
      expect(value('长期记忆'), isFalse);
      await tap(toggle('长期记忆'));
      await tap(find.text('开启'));
      await close();
      await tap(find.text('角色资料'));
      await tap(find.bySemanticsLabel('显示与排序'));
      await tap(find.text('记忆设置'));
      expect(value(readWrite), isTrue);
      await tap(toggle('自动整理记忆'));
      expect(value(readWrite), isTrue);
      await tap(toggle(readWrite));
      expect(value(readWrite), isFalse);
      await tap(toggle(readWrite));
      expect(find.textContaining('模型支持工具调用'), findsOneWidget);
      await tap(find.text('取消'));
      expect(remote.toggles, [(peach, true), (peach, false)]);
      await close();
      await close();
      await tap(find.text('工具'));
      expect(value('长期记忆'), isFalse);
      await close();
      await tap(find.text('竹的记忆设置'));
      expect(value('自动整理记忆'), isTrue);
      expect(value(readWrite), isFalse);
      await tap(toggle(readWrite));
      await tap(find.text('开启'));
      expect(remote.grants, {bamboo});
      expect(remote.settings, {
        peach: {'enabled': false},
      });
      expect(remote.loadedRoles, [peach, peach, bamboo]);
      expect(remote.toggles, [(peach, true), (peach, false), (bamboo, true)]);
      await close();
      await tap(find.text('工具'));
      expect(value('长期记忆'), isFalse);
      await close();
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'memory menu and model sheet use the active provider in $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(360, 690);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final host = _Remote();
        final chat = _Chat(host);
        addTearDown(chat.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      openMemoryFiles(context, chat, chat.role('桃')),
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

        await tap(find.text('打开'));
        await tap(find.bySemanticsLabel('显示与排序'));
        expect(find.text('整理记忆'), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is SvgPicture &&
                w.bytesLoader is SvgStringLoader &&
                (w.bytesLoader as SvgStringLoader).provideSvg(null) ==
                    companionIcons['memoryBook'],
          ),
          findsOneWidget,
        );
        await tap(find.text('记忆设置'));
        expect(host.reads, 0);
        expect(find.text('允许角色查阅和修改记忆'), findsOneWidget);
        expect(find.text('自动整理记忆'), findsOneWidget);
        await tap(find.text('整理模型'));
        expect(find.byType(ModelSheet), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        final rows = find.byType(ModelSheetRow);
        ModelSheetRow selected() => tester
            .widgetList<ModelSheetRow>(rows)
            .singleWhere((r) => r.selected);
        expect(selected().title, '跟随对话模型');
        expect(host.reads, 1);
        await tap(find.text('提供商 b'));
        expect(host.writes, [
          {
            'model': {'provider': 'b', 'model': 'flash'},
          },
        ]);
        await tap(find.text('整理模型'));
        expect(selected().subtitle, '提供商 b');
        await tap(find.text('提供商 b'));
        expect(host.writes, hasLength(1));
        await tap(find.text('整理模型'));
        await tap(find.text('跟随对话模型'));
        expect(host.writes.last, {'model': null});
        expect(host.reads, 3);
        await tap(toggle('自动整理记忆'));
        expect(host.writes.last, {'enabled': false});
      },
    );
  }

  test(
    'role identity survives renaming and restart, never name reuse',
    () async {
      final store = _Store();
      final chat = ChatState(store);
      addTearDown(chat.dispose);
      expect(await chat.saveRole(const ChatRole('桃', '桃')), isNull);
      expect(await chat.saveRole(const ChatRole('竹', '竹')), isNull);
      final id = chat.roleIdFor('桃');
      final other = chat.roleIdFor('竹');
      expect(id, isNot(other));
      final before = store.writes;
      for (var i = 0; i < 1000; i++) {
        expect(chat.roleIdFor('桃'), id);
      }
      await Future<void>.delayed(Duration.zero);
      expect(store.writes, before);
      expect(
        await chat.saveRole(const ChatRole('杏', '杏'), previousName: '桃'),
        isNull,
      );
      expect(chat.roleIdFor('杏'), id);
      final reopened = ChatState(store, saved: store.saved);
      addTearDown(reopened.dispose);
      expect(reopened.roleIdFor('杏'), id);
      await reopened.deleteRole('杏');
      expect(await reopened.saveRole(const ChatRole('杏', '新')), isNull);
      expect(reopened.roleIdFor('杏'), isNot(id));
      expect(reopened.roleIdFor('竹'), other);
    },
  );
}
