import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/space_library.dart';
import 'package:relink/space_host.g.dart';
import 'package:relink/spaces.dart';

class _Store extends PreviewStore {
  @override
  Future<void> save(Map<String, Object?> changed) async {}
}

class _Library extends SpaceLibrary {
  final revision = ValueNotifier(0);
  final entry = ValueNotifier((title: '小屋', icon: 'home'));
  @override
  ValueNotifier<int> version(String id) => revision;
  @override
  ValueNotifier<({String title, String icon})> label(String id) => entry;
  @override
  String title(String id) => '小屋';
  @override
  Future<String> source(String id) async => '<html></html>';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final denied = throwsA(isA<SpaceError>());
  testWidgets(
    'space grants expire when republished and preview has no access',
    (tester) async {
      final library = _Library();
      final owner = ChatState(_Store(), spaces: library);
      addTearDown(owner.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SpacePage(
              id: 'test',
              library: library,
              chat: owner,
              onExit: () {},
            ),
          ),
        ),
      );
      final page = tester.state<SpacePageState>(find.byType(SpacePage));
      expect(await page.request('ready', {}), containsPair('api', 1));
      final read = page.request('roles.list', {});
      await tester.pumpAndSettle();
      await tester.tap(find.text('允许'));
      await tester.pumpAndSettle();
      expect(await read, contains('items'));
      expect(await page.request('roles.groups', {}), isList);
      library.revision.value++;
      await expectLater(page.request('roles.list', {}), denied);
      await tester.pumpWidget(
        const MaterialApp(home: SpacePage.preview('<html></html>')),
      );
      await expectLater(
        tester
            .state<SpacePageState>(find.byType(SpacePage))
            .request('roles.list', {}),
        denied,
      );
    },
  );
  test('space grants, role mutation deduplication and revocation', () async {
    final owner = ChatState(_Store());
    addTearDown(owner.dispose);
    var current = true, allowed = false, asks = 0;
    final api = SpaceApi(
      owner,
      approve: (_, _, _) async {
        asks++;
        return allowed;
      },
      isCurrent: () => current,
      emit: (_) {},
    );
    addTearDown(api.dispose);
    final run = api.dispatch;
    await expectLater(run('roles.create', {'name': 'no'}), denied);
    await expectLater(run('roles.list', {'limit': 51}), denied);
    await expectLater(run('roles.list', {'token': 'x'}), denied);
    await expectLater(run('internal', {}), denied);
    expect(asks, 0);
    final args = {'name': '小屋', 'description': '介绍', 'requestId': 'a'};
    await expectLater(run('roles.create', args), denied);
    expect(owner.savedRole('小屋'), isNull);
    allowed = true;
    args['requestId'] = 'b';
    final created = await Future.wait([
      run('roles.create', args),
      run('roles.create', args),
    ]);
    expect(created.first, created.last);
    await expectLater(run('roles.create', {...args, 'name': '别的'}), denied);
    expect(asks, 2);
    final who = {'roleId': (created.first as Map)['id']};
    expect(await run('roles.image', {...who, 'kind': 'avatar'}), isEmpty);
    expect(await run('roles.get', who), containsPair('description', '介绍'));
    expect(
      await run('roles.update', {...who, 'requestId': 'c', 'opening': '你好'}),
      containsPair('name', '小屋'),
    );
    expect(await run('roles.get', who), containsPair('opening', '你好'));
    expect(asks, 5);
    expect(await run('roles.delete', {...who, 'requestId': 'd'}), true);
    expect(owner.savedRole('小屋'), isNull);
    final pending = run('roles.create', {...args, 'requestId': 'e'});
    current = false;
    await expectLater(pending, denied);
    expect(owner.savedRole('小屋'), isNull);
  });
  test('space role groups follow the same catalog', () async {
    final owner = ChatState(_Store());
    addTearDown(owner.dispose);
    final api = SpaceApi(
      owner,
      approve: (_, _, _) async => true,
      isCurrent: () => true,
      emit: (_) {},
    );
    addTearDown(api.dispose);
    final run = api.dispatch;
    await run('roles.createGroup', {'name': '分组甲', 'requestId': 'a'});
    await run('roles.createGroup', {'name': '分组乙', 'requestId': 'b'});
    await run('roles.create', {
      'name': '猫',
      'category': '分组甲',
      'requestId': 'c',
    });
    await run('roles.renameGroup', {
      'group': '分组甲',
      'name': '分组丙',
      'requestId': 'd',
    });
    expect(owner.role('猫').category, '分组丙');
    await run('roles.moveGroup', {
      'group': '分组乙',
      'target': '分组丙',
      'requestId': 'e',
    });
    expect(owner.roleGroups.value, containsAllInOrder(['分组乙', '分组丙']));
    await run('roles.deleteGroup', {'group': '分组丙', 'requestId': 'f'});
    expect(owner.savedRole('猫')!.category, isEmpty);
    await expectLater(
      run('roles.deleteGroup', {'group': '分组丙', 'requestId': 'g'}),
      denied,
    );
  });
  test('space history pages and unrelated notifications stay scoped', () async {
    final owner = ChatState(
      _Store(),
      chats: [
        Conversation(
          'c',
          '角色',
          List.generate(1000, (i) => Message('m$i', '第$i', user: true)),
        ),
        const Conversation('other', '角色', []),
        const Conversation('work', '工作', [], workId: 'work'),
        const Conversation('elsewhere', '异地', [], dshOrigin: 'other'),
      ],
    );
    addTearDown(owner.dispose);
    var asks = 0;
    final events = <SpaceMap>[];
    final api = SpaceApi(
      owner,
      approve: (_, _, _) async {
        asks++;
        return true;
      },
      isCurrent: () => true,
      emit: events.add,
    );
    addTearDown(api.dispose);
    final run = api.dispatch;
    for (final id in ['work', 'elsewhere']) {
      await expectLater(run('chat.history', {'chatId': id}), denied);
    }
    expect(asks, 0);
    final roles = (await run('roles.list', {}) as Map)['items'] as List;
    expect(roles.map((r) => r['name']), ['角色']);
    final ids =
        ((await run('chats.list', {'roleId': 'name:角色'}) as Map)['items']
                as List)
            .map((c) => c['id']);
    expect(ids, ['c', 'other']);
    const target = {'chatId': 'c'};
    final first = await run('chat.history', target) as Map;
    expect(first['next'], 'm970');
    final second =
        await run('chat.history', {
              ...target,
              'before': first['next'],
              'limit': 10,
            })
            as Map;
    expect((second['items'] as List).last['text'], '第969');
    await run('chat.watch', {
      ...target,
      'stream': 1,
      'cursor': first['cursor'],
    });
    expect(await run('chat.status', target), containsPair('busy', false));
    expect(asks, 3);
    for (var i = 0; i < 12; i++) {
      owner.rename('other', '改$i');
      await Future<void>.value();
    }
    expect(events, isEmpty);
    expect(
      await run('chats.rename', {...target, 'title': '我的', 'requestId': '1'}),
      containsPair('title', '我的'),
    );
    expect(
      await run('chats.pin', {...target, 'pinned': true, 'requestId': '2'}),
      containsPair('pinned', true),
    );
    expect(events, isEmpty);
    await run('chats.delete', {...target, 'requestId': '3'});
    expect(events.single['value'], containsPair('kind', 'removed'));
  });
  test('space delta test forwards only new visible text', () async {
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    SpaceMap row(Object text) => {
      'node': {
        'key': 'a',
        'kind': 'assistant-step',
        'visibility': 'visible',
        'data': {
          'turn': 1,
          'status': 'running',
          'blocks': [
            {'kind': 'text', 'text': text},
          ],
        },
      },
    };
    nodes.apply({
      'cursor': {'epoch': 's', 'version': 1},
      'snapshot': {
        'order': ['a'],
        'nodes': [row('x' * 2048)],
      },
    });
    var version = 1, length = 2048, count = 0, chars = 0;
    final sub = nodes.visibleText.listen((e) {
      expect(e.append, true);
      count++;
      chars += e.text.length;
    });
    void add(String s) {
      version++;
      nodes.apply({
        'cursor': {'epoch': 's', 'version': version},
        'changes': [
          {
            'version': version,
            'removed': [],
            'upserts': [
              row({'retain': length, 'append': s}),
            ],
          },
        ],
      });
      length += s.length;
    }

    for (var i = 0; i < 12; i++) {
      add('');
    }
    expect(count, 0);
    for (var i = 0; i < 100; i++) {
      add('x');
    }
    expect(count, 100);
    expect(chars, 100);
    await sub.cancel();
    add('y');
    expect(count, 100);
  });
}
