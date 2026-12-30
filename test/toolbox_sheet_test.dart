import 'dart:async';

import 'package:relink/chat_state.dart';
import 'package:relink/chat_toolbox.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _surface = find.byKey(const ValueKey('toolbox-sheet-surface'));

class _Chat extends ChatState {
  _Chat(this.dshConnection, this.workMode) : super(const PreviewStore());
  @override
  final bool workMode;
  @override
  final DshRemote dshConnection;
}

class _Host implements DshRemote {
  int reads = 0, watches = 0, catalogs = 0;
  bool extended = false;
  @override
  Future<List<Map<String, Object?>>> toolboxCatalog(
    String? sessionId, {
    DshModelSelection? modelSelection,
    required String roleId,
    required bool work,
  }) async {
    catalogs++;
    expect(roleId, loadedRole);
    expect(work, loadedWork);
    return [
      {
        'label': '角色形象',
        'id': 'relink_portrait',
        'state': '已关闭',
        'enabled': false,
      },
      {'label': '插件管理', 'id': 'plugin_manager', 'state': '可用', 'enabled': true},
      {'label': 'demo_tool', 'id': 'demo_tool', 'state': '可用', 'enabled': true},
    ];
  }

  bool? loadedWork, savedWork;
  String? loadedRole;
  final savedRoles = <String>[];
  final changes = <(String, bool)>[];
  bool fail = false, pluginsOn = true, memoryOn = true;
  @override
  Future<Map<String, Object?>> toolboxSettings({
    DshModelSelection? modelSelection,
    required bool work,
    required String roleId,
    String? sessionId,
  }) async {
    reads++;
    loadedRole = roleId;
    loadedWork = work;
    return {
      'toolGroups': {
        'web': '联网搜索',
        'forms': '创作辅助',
        'memory': '长期记忆',
        'coding': '编程工具',
        'planning': '任务规划',
        'agents': '多代理协作',
        'image': '图片生成',
        'video': '视频生成',
        'speech': '语音生成',
        'stickers': '搜索表情包',
        'cards': '互动卡片',
        'space': '空间创作',
        if (extended) ...{
          'portrait': '角色形象',
          'plugins': '插件管理',
          'connector': '添加 MCP',
          'creator': '应用设置',
          'skills': '技能',
          'inspect': '插件接口',
          'tool:demo_tool': 'demo_tool',
        },
      },
      if (extended) ...{
        'portrait': true,
        'plugins': true,
        'connector': true,
        'creator': work,
        'skills': work,
        'inspect': work,
        'tool:demo_tool': true,
      },
      'web': true,
      'forms': work,
      'stickersEnabled': pluginsOn,
      'cardsEnabled': pluginsOn,
      'coding': false,
      'planning': false,
      'agents': false,
      'memory': false,
      'memoryAvailable': true,
      'memoryEnabled': memoryOn,
      'image': true,
      'video': false,
      'speech': true,
      'stickers': true,
      'cards': true,
      'space': false,
    };
  }

  @override
  Future<void> setToolGroup(
    String key,
    bool enabled, {
    DshModelSelection? modelSelection,
    required bool work,
    required String roleId,
  }) async {
    savedRoles.add(roleId);
    savedWork = work;
    if (fail) throw const DshRemoteError('save', 'failed');
    changes.add((key, enabled));
  }

  @override
  Stream<Map<String, Object?>> watchMcpServers() {
    watches++;
    return Stream.value(const {
      'revision': '1',
      'servers': [
        {
          'name': 'notes',
          'id': 'notes',
          'state': 'on',
          'raw': {'url': 'https://example.org'},
        },
      ],
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_Host> _open(
  WidgetTester tester, {
  bool dark = false,
  bool work = false,
  bool pluginsOn = true,
  bool memoryOn = true,
  bool extended = false,
}) async {
  final host = _Host()
    ..memoryOn = memoryOn
    ..pluginsOn = pluginsOn
    ..extended = extended;
  final chat = _Chat(host, work);
  addTearDown(chat.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(376, 760);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showConversationToolbox(context, chat),
              child: const Text('+'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('+'));
  await tester.pumpAndSettle();
  return host;
}

Finder _switchFor(String label) =>
    find.byWidgetPredicate((w) => w is RelinkToggle && w.label == label);

void main() {
  for (final work in [false, true]) {
    testWidgets(
      'host controls, ungrouped tools and lazy inventory work=$work',
      (tester) async {
        final host = await _open(tester, work: work, extended: true);
        await tester.tap(find.text('更多工具'));
        await tester.pumpAndSettle();
        expect(find.text('智能搜图'), findsNothing);
        for (final label in [
          '长期记忆',
          '插件管理',
          '添加 MCP',
          '应用设置',
          '技能',
          '插件接口',
          '创作辅助',
        ]) {
          expect(_switchFor(label), findsOneWidget);
        }
        expect(_switchFor('创作辅助').hitTestable(), findsOneWidget);
        for (final label in ['角色形象', 'demo_tool']) {
          await tester.ensureVisible(_switchFor(label));
          await tester.pumpAndSettle();
          await tester.tap(_switchFor(label));
          await tester.pumpAndSettle();
        }
        expect(host.changes, [('portrait', false), ('tool:demo_tool', false)]);
        expect(host.catalogs, 0);
        await tester.tap(find.text('清单'));
        await tester.pumpAndSettle();
        expect(find.text('relink_portrait'), findsOneWidget);
        expect(find.text('已关闭'), findsOneWidget);
        expect(find.text('plugin_manager'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('返回工具箱'));
        await tester.pumpAndSettle();
        expect(tester.widget<RelinkToggle>(_switchFor('角色形象')).value, false);
        expect([host.catalogs, host.reads, host.watches], [1, 1, 1]);
      },
    );
  }

  testWidgets('toolbox labels and icons never toggle a setting', (
    tester,
  ) async {
    final host = await _open(tester);
    for (final name in ['联网搜索', '长期记忆', '编程工具', '搜索表情包']) {
      if (name == '编程工具') {
        await tester.tap(find.text('更多工具'));
        await tester.pumpAndSettle();
      }
      final label = find.text(name);
      await tester.tap(label);
      await tester.tapAt(tester.getTopLeft(label) + const Offset(-16, 10));
      await tester.pumpAndSettle();
      expect(host.changes, isEmpty);
    }
    await tester.tap(_switchFor('联网搜索'));
    await tester.pumpAndSettle();
    expect(host.changes, [('web', false)]);
  });

  testWidgets('disabled memory plugin leaves the role setting alone', (
    tester,
  ) async {
    final host = await _open(tester, memoryOn: false);
    await tester.tap(_switchFor('长期记忆'));
    await tester.pumpAndSettle();
    expect(host.changes, isEmpty);
    expect(host.savedRoles, isEmpty);
    expect(tester.widget<RelinkToggle>(_switchFor('长期记忆')).value, isFalse);
  });

  testWidgets('disabled plugins cannot be started from the toolbox', (
    tester,
  ) async {
    final host = await _open(tester, pluginsOn: false);
    for (final name in ['搜索表情包', '互动卡片']) {
      if (name == '搜索表情包') {
        await tester.tap(find.text('更多工具'));
        await tester.pumpAndSettle();
      }
      final control = _switchFor(name);
      await tester.ensureVisible(control);
      expect(tester.widget<RelinkToggle>(control).value, isFalse);
      await tester.tap(control);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tester.widget<RelinkToggle>(control).value, isFalse);
    }
    expect(host.changes, isEmpty);
    expect(host.savedRoles, isEmpty);
    expect(host.reads, 1);
  });

  testWidgets(
    'smart sticker shortcut explains model requirement before enabling',
    (tester) async {
      final host = await _open(tester);
      await tester.tap(find.text('更多工具'));
      await tester.pumpAndSettle();
      final toggle = _switchFor('搜索表情包');
      await tester.ensureVisible(toggle);
      for (var i = 0; i < 2; i++) {
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      expect(find.text('开启搜索表情包？'), findsOneWidget);
      expect(find.textContaining('只搜索当前角色的表情包库'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(host.changes, [('stickers', false)]);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('开启'));
      await tester.pumpAndSettle();
      expect(host.changes.last, ('stickers', true));
    },
  );

  testWidgets('chat pins creation assistance and confirms before saving', (
    tester,
  ) async {
    final host = await _open(tester, extended: true);
    final toggle = _switchFor('创作辅助');
    bool enabled() => tester.widget<RelinkToggle>(toggle).value;
    final y = tester.getCenter(toggle.hitTestable()).dy;
    expect(y, greaterThan(tester.getCenter(_switchFor('联网搜索')).dy));
    expect(y, lessThan(tester.getCenter(_switchFor('长期记忆')).dy));
    expect(enabled(), isFalse);
    final memory = tester.widget<RelinkToggle>(_switchFor('长期记忆'));
    for (final choice in ['取消', '开启']) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('开启创作辅助？'), findsOneWidget);
      expect(find.textContaining('模型支持工具调用'), findsOneWidget);
      expect(find.textContaining('报错'), findsOneWidget);
      expect(host.changes, isEmpty);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
      expect(enabled(), choice == '开启');
    }
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    expect(find.text('开启创作辅助？'), findsNothing);
    expect(host.changes, [('forms', true), ('forms', false)]);
    expect(host.savedRoles, [host.loadedRole, host.loadedRole]);
    expect(host.savedWork, isFalse);
    expect(tester.widget<RelinkToggle>(_switchFor('长期记忆')), same(memory));
    expect([host.reads, host.watches], [1, 1]);
  });

  testWidgets('memory asks before enabling and turns off directly', (
    tester,
  ) async {
    final host = await _open(tester, pluginsOn: false);
    final toggle = _switchFor('长期记忆');
    bool enabled() => tester.widget<RelinkToggle>(toggle).value;
    expect(enabled(), isFalse);
    for (final choice in ['取消', '开启']) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('开启长期记忆？'), findsOneWidget);
      expect(find.textContaining('模型支持工具调用'), findsOneWidget);
      expect(find.textContaining('报错'), findsOneWidget);
      expect(host.savedRoles, isEmpty);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
      expect(enabled(), choice == '开启');
    }
    expect(host.changes, [('memory', true)]);
    final web = tester.widget<RelinkToggle>(_switchFor('联网搜索'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    expect(find.text('开启长期记忆？'), findsNothing);
    expect(tester.widget<RelinkToggle>(_switchFor('联网搜索')), same(web));
    expect(host.changes, [('memory', true), ('memory', false)]);
    expect(host.savedRoles, [host.loadedRole, host.loadedRole]);
    expect([host.reads, host.watches], [1, 1]);
  });

  testWidgets('role switches never write global plugins', (tester) async {
    final host = await _open(tester);
    await tester.tap(_switchFor('长期记忆'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更多工具'));
    await tester.pumpAndSettle();
    for (final label in ['语音生成', '搜索表情包', '互动卡片']) {
      await tester.ensureVisible(_switchFor(label));
      await tester.tap(_switchFor(label));
      await tester.pumpAndSettle();
    }
    expect(host.changes, [
      ('memory', true),
      ('speech', false),
      ('stickers', false),
      ('cards', false),
    ]);
    expect(host.savedRoles, List.filled(4, host.loadedRole));
    expect(host.loadedRole, isNotEmpty);
    expect(host.reads, 1);
  });

  testWidgets('work mode pins coding and keeps memory in more tools', (
    tester,
  ) async {
    final host = await _open(tester, work: true);
    expect(host.loadedWork, true);
    expect(_switchFor('长期记忆').hitTestable(), findsNothing);
    await tester.tap(_switchFor('编程工具'));
    await tester.pumpAndSettle();
    expect(host.savedWork, true);
    expect(host.changes, [('coding', true)]);
  });

  for (final dark in [false, true]) {
    testWidgets('toolbox snaps before scrolling and loads once dark=$dark', (
      tester,
    ) async {
      final host = await _open(tester, dark: dark);
      final half = tester.getSize(_surface).height;
      expect(half, closeTo(328, 1));
      Color? track(String name) {
        final toggle = find.byWidgetPredicate(
          (w) => w is RelinkToggle && w.label == name,
        );
        final control = tester.widget<AnimatedContainer>(
          find.descendant(of: toggle, matching: find.byType(AnimatedContainer)),
        );
        return (control.decoration! as BoxDecoration).color;
      }

      expect(track('联网搜索'), const Color(0xff306af7));
      expect(
        track('编程工具'),
        dark ? const Color(0xff3a3a3f) : const Color(0xffe2e2e6),
      );
      expect(find.text('其他工具'), findsNothing);
      expect(find.text('wait_agent'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('MCP').hitTestable(), findsNothing);
      expect(find.bySemanticsLabel('关闭工具箱'), findsNothing);
      expect(find.text('长期记忆').hitTestable(), findsOneWidget);
      expect(find.text('编程工具').hitTestable(), findsOneWidget);
      expect(
        tester.getCenter(find.text('编程工具')).dy,
        closeTo(tester.getCenter(find.text('长期记忆')).dy + 53, 1),
      );
      expect(find.text('图片生成').hitTestable(), findsNothing);
      await tester.timedDrag(
        find.text('联网搜索'),
        const Offset(0, -300),
        const Duration(milliseconds: 380),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(_surface).height, closeTo(699, 1));
      expect(host.changes, isEmpty);
      expect(host.watches, 1);
      await tester.tap(_switchFor('搜索表情包'));
      await tester.pumpAndSettle();
      expect(host.changes, [('stickers', false)]);
      await tester.drag(find.text('工具箱'), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(tester.getSize(_surface).height, closeTo(half, 1));
      expect(host.reads, 1);
      await tester.drag(find.text('工具箱'), const Offset(0, 325));
      await tester.pumpAndSettle();
      expect(_surface, findsNothing);
    });
  }

  testWidgets(
    'group toggle updates just its row and rolls back failed writes',
    (tester) async {
      final host = await _open(tester);
      RelinkToggle toggle(String name) => tester.widget<RelinkToggle>(
        find.byWidgetPredicate((w) => w is RelinkToggle && w.label == name),
      );
      await tester.tap(find.text('更多工具'));
      await tester.pumpAndSettle();
      final web = toggle('联网搜索');
      await tester.tap(_switchFor('编程工具'));
      await tester.pumpAndSettle();
      expect(host.changes, [('coding', true)]);
      expect(toggle('编程工具').value, isTrue);
      expect(toggle('联网搜索'), same(web));
      host.fail = true;
      await tester.tap(_switchFor('编程工具'));
      await tester.pumpAndSettle();
      expect(toggle('编程工具').value, isTrue);
      expect(host.reads, 1);
      await tester.tapAt(const Offset(100, 40));
      await tester.pumpAndSettle();
      expect(_surface, findsNothing);
    },
  );

  testWidgets('MCP services are inline without a separate folder', (
    tester,
  ) async {
    final host = await _open(tester);
    await tester.tap(find.text('更多工具'));
    await tester.pumpAndSettle();
    expect(find.text('MCP'), findsNothing);
    expect(find.text('添加 MCP 服务器'), findsNothing);
    expect(find.text('notes').hitTestable(), findsOneWidget);
    await tester.tap(
      find.byWidgetPredicate((w) => w is RelinkToggle && w.label == '开关 notes'),
    );
    await tester.pumpAndSettle();
    expect(host.changes, [('mcp:notes', true)]);
    expect(host.savedRoles, [host.loadedRole]);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('notes').hitTestable(), findsNothing);
    expect(host.watches, 1);
    expect(host.reads, 1);
  });
}
