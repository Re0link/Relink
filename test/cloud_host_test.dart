import 'dart:async';
import 'dart:convert';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:relink/chat.dart';
import 'package:relink/sidebar_presentation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/chat_history.dart';
import 'package:relink/cloud_host.dart';
import 'package:relink/cloud_login.dart';
import 'package:relink/workspace_location.dart' show workspaceChannel;
import 'package:relink/cloud_ssh.dart';
import 'package:relink/cloud_ui.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_timeline.dart';
import 'package:relink/role_photo.dart';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'credential_input_checks.dart';

class _Tunnel extends Fake implements CloudTunnel {
  int closes = 0;
  @override
  void close() {
    closes++;
  }

  @override
  Future<String> createDirectory(String owner, String token) async =>
      '/cloud/.work-roles/$owner/$token';
}

class _ApprovalRemote extends Fake implements DshRemote {
  final reads = <Completer<Map<String, Object?>>>[];
  int cancelled = 0;
  @override
  Future<Map<String, Object?>> approvalAlerts(
    String owner,
    String? version,
    Future<void> stop,
  ) {
    expect(owner, 'mi');
    stop.then((_) => cancelled++);
    final reply = Completer<Map<String, Object?>>();
    reads.add(reply);
    return reply.future;
  }
}

class _Remote extends Fake implements DshRemote {
  int accountReads = 0, logins = 0, initialized = 0;
  @override
  Future<Map<String, Object?>> deepSeekAccountState() async {
    accountReads++;
    return {'status': 'signed-out'};
  }

  @override
  Future<Map<String, Object?>> startDeepSeekSignIn(
    Map<String, Object?> client,
  ) async {
    logins++;
    return {
      'status': 'credential-stored',
      'attempt': {'phase': 'succeeded', 'id': 'cloud'},
    };
  }

  @override
  Future<void> initializeAccountModel() async {
    initialized++;
  }

  @override
  Future<Map<String, Object?>> deepSeekBalance(
    Map<String, Object?> client,
  ) async => {'balance': '12'};
  final updates = StreamController<void>.broadcast();
  int reads = 0, writes = 0, removed = 0;
  bool useAccount = false;
  String key = 'demo-credential';
  @override
  Stream<void> get modelUpdates => updates.stream;
  @override
  Future<Map<String, Object?>> describeSettings() async {
    reads++;
    return {
      'writable': true,
      'namespaces': [
        {
          'ns': 'llm-deepseek',
          'revision': 0,
          'value': <String, Object?>{},
          'user': <String, Object?>{},
        },
        {
          'ns': 'permission',
          'revision': 0,
          'user': {'test': true},
        },
      ],
    };
  }

  @override
  Future<Map<String, Object?>> modelCatalog() async => {
    'groups': [],
    if (useAccount)
      'default': {'provider': 'deepseek-account', 'model': 'demo'},
  };
  @override
  Future<List<Map<String, Object?>>> configurableProviders() async => [
    {
      'settingsNs': 'llm-deepseek',
      'provider': 'deepseek-official',
      'settingsPath': <String>[],
    },
  ];
  @override
  Future<Map<String, Object?>> describeCredentials(List<String> refs) async => {
    for (final ref in refs)
      ref: {'configured': key.isNotEmpty, 'source': 'file', 'writable': true},
  };
  @override
  Future<String> revealModelKey(String provider) async => key;
  @override
  Future<Map<String, Object?>> mediaCatalog() async => {};
  @override
  Future<void> putCredential(String ref, String value) async {
    writes++;
  }

  @override
  Future<void> removeCredential(String ref) async {
    removed++;
  }
}

class _Store extends PreviewStore {
  const _Store();
  @override
  Future<void> save(Map<String, Object?> changed) async {}
  @override
  Future<String> version() async => '1.0.0';
}

class _Chat extends ChatState {
  _Chat(this.connection, {super.cloudOrigin, super.cloudParent, super.chats})
    : super(
        const _Store(),
        saved: {
          'draftRole': 'Alice',
          'roleIds': jsonEncode({'Alice': 'demo'}),
        },
      );
  final _Remote connection;
  @override
  DshRemote get dshConnection => connection;
  @override
  DshRemote get localDshConnection => connection;
}

void main() {
  test(
    'cloud reconnect reads no bundle and requests at most one upload',
    () async {
      var loads = 0, writes = 0;
      Future<void> handshake(String signal) async {
        final input = StreamController<Uint8List>();
        input.stream.listen((bytes) {
          expect(bytes, [1, 2, 3]);
          writes++;
        });
        final stages = <String>[];
        final reply = await CloudTunnel.deploymentReply(
          Stream.fromIterable([signal, '{"revision":"test"}']),
          input.sink,
          () async {
            loads++;
            return Uint8List.fromList([1, 2, 3]);
          },
          (_) {},
          diagnostic: stages.add,
        );
        expect(stages, [signal == 'ready' ? 'cloudReuse' : 'cloudUpload']);
        expect(reply?['revision'], 'test');
      }

      for (var n = 0; n < 100; n++) {
        await handshake('ready');
      }
      expect((loads, writes), (0, 0));
      await handshake('upload');
      await handshake('ready');
      expect((loads, writes), (1, 1));
      expect(
        () => CloudTunnel.deploymentCommand('../x'),
        throwsA(isA<CloudFailure>()),
      );
    },
  );
  test(
    'one approval feed ignores heartbeats and late background responses',
    () async {
      final remote = _ApprovalRemote();
      final notices = <List>[];
      final watch = CloudApprovalWatch(
        remote,
        'mi',
        (items) async => notices.add(items),
      );
      watch.start();
      watch.start();
      expect(remote.reads, hasLength(1));
      Future<void> reply(String version, List items) async {
        remote.reads.last.complete({'version': version, 'items': items});
        await Future<void>.delayed(Duration.zero);
      }

      await reply('empty', []);
      expect(notices, isEmpty);
      for (var i = 0; i < 10; i++) {
        await reply('v1', ['first']);
      }
      expect(notices, [
        ['first'],
      ]);
      await reply('v2', []);
      await reply('v3', ['next']);
      watch.stop();
      await reply('v4', ['late']);
      expect(remote.cancelled, 1);
      expect(notices, [
        ['first'],
        [],
        ['next'],
        [],
      ]);
    },
  );
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test(
    'portrait changes share the saved image and keep local workspace paths private',
    () async {
      final parent = _Chat(_Remote());
      final cloud = _Chat(
        _Remote(),
        cloudParent: parent,
        cloudOrigin: 'ssh.host.demo',
      );
      final photo = RolePhoto(Uint8List.fromList([1, 2, 3]));
      final cover = RolePhoto(Uint8List.fromList([4, 5, 6]));
      await parent.saveRole(
        parent.role('Alice').copyWith(residence: '/phone'),
        previousName: 'Alice',
        photo: photo,
      );
      expect(cloud.rolePhoto('Alice').value, same(photo));
      expect(
        await cloud.saveRole(
          cloud.role('Alice'),
          previousName: 'Alice',
          cover: cover,
        ),
        isNull,
      );
      expect(parent.roleCover('Alice').value, same(cover));
      expect(parent.role('Alice').residence, '/phone');
      expect(cloud.role('Alice').residence, isEmpty);
      cloud.dispose();
      expect(parent.rolePhoto('Alice').value, same(photo));
      parent.dispose();
    },
  );
  testWidgets(
    'cloud and local share one drawer, selection, spacing and role art',
    (tester) async {
      final parent = _Chat(
        _Remote(),
        chats: const [
          Conversation('same', 'Alice', [
            Message('p', '手机内容', user: true),
          ], label: '本地记录'),
        ],
      )..open('same');
      final cloud = _Chat(
        _Remote(),
        cloudOrigin: 'ssh.host.demo',
        cloudParent: parent,
        chats: const [
          Conversation('same', 'Alice', [
            Message('q', '主机内容', user: true),
          ], label: '远端记录'),
          Conversation(
            'work',
            'Alice',
            [],
            workId: 'default-demo',
            label: '云端工作记录',
          ),
        ],
      );
      final link = CloudLink(
        parent,
        cloud,
        _Tunnel(),
        'demo',
        'Alice',
        CloudEndpoint('example.net', 22, 'alice'),
      );
      final hosts = CloudHosts.of(parent)..value = link;
      final draft = TextEditingController(text: '本机草稿');
      final focus = FocusNode();
      expect(cloud.rolePhoto('Alice'), same(parent.rolePhoto('Alice')));
      expect(cloud.roleCover('Alice'), same(parent.roleCover('Alice')));
      expect(cloud.backgrounds, same(parent.backgrounds));
      expect(cloud.profile, same(parent.profile));
      final approvals = ApprovalNavigation();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ChatPage(
              chat: parent,
              draft: draft,
              focus: focus,
              approvals: approvals,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final drawer = tester.state<PushSidebarState>(find.byType(PushSidebar));
      Future<void> openDrawer() async {
        unawaited(drawer.settle(true));
        await tester.pumpAndSettle();
        expect(find.text('云主机聊天'), findsOneWidget);
        expect(find.text('本地记录'), findsOneWidget);
        expect(find.text('远端记录'), findsOneWidget);
        double gap(String title, String row) =>
            tester.getTopLeft(find.text(row)).dy -
            tester.getBottomLeft(find.text(title)).dy;
        expect(gap('云主机聊天', '远端记录'), closeTo(gap('最近', '本地记录'), .01));
      }

      Future<void> select(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(find.byType(ChatPage, skipOffstage: false), findsOneWidget);
        expect(tester.state(find.byType(PushSidebar)), same(drawer));
        expect(drawer.active, isFalse);
        expect(find.textContaining('example.net'), findsNothing);
      }

      await openDrawer();
      final text = find.text('远端记录');
      final element = tester.element(text);
      final render = tester.renderObject(text);
      final id = render.toStringShort();
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts, oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e == element) builds++;
      };
      debugOnProfilePaint = (r) {
        if (r == render) paints++;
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
        for (final t in [.9, .8, .7, .6, .7, .8, .9, 1.0]) {
          drawer.slide.value = t;
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
      }
      expect((builds, layouts, paints), (0, 0, 0));
      final search = find.descendant(
        of: find.byType(ChatHistory),
        matching: find.byType(EditableText),
      );
      await tester.enterText(search, '不存在');
      await tester.pumpAndSettle();
      expect(find.text('没有找到相关对话'), findsOneWidget);
      await tester.enterText(search, '远端');
      await tester.pumpAndSettle();
      expect(find.text('本地记录'), findsNothing);
      await select('远端记录');
      expect(find.text('主机内容'), findsOneWidget);
      expect(find.text('手机内容'), findsNothing);
      await openDrawer();
      expect(
        tester.getTopLeft(find.bySemanticsLabel('更多操作').first).dy,
        lessThan(tester.getTopLeft(find.text('最近')).dy),
      );
      await select('本地记录');
      expect(find.text('手机内容'), findsOneWidget);
      expect(draft.text, '本机草稿');
      expect(approvals.open('same', link), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('主机内容'), findsOneWidget);
      expect(approvals.open('same', null), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('手机内容'), findsOneWidget);
      expect(draft.text, '本机草稿');
      expect(tester.state(find.byType(PushSidebar)), same(drawer));
      await openDrawer();
      await select('远端记录');
      await openDrawer();
      await tester.tap(find.text('创造'));
      await tester.pumpAndSettle();
      expect(find.text('云端工作区'), findsOneWidget);
      expect(find.text('默认工作区'), findsNWidgets(2));
      await select('云端工作记录');
      expect(cloud.openId, 'work');
      expect(parent.openId, 'same');
      hosts.disconnect();
      await tester.pumpAndSettle();
      expect(find.text('手机内容'), findsOneWidget);
      expect(cloud.connection.accountReads, 0);
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      focus.dispose();
      parent.dispose();
    },
  );

  testWidgets(
    'cloud sign in initializes only the cloud account and enables retry',
    (tester) async {
      final parent = _Chat(_Remote());
      final cloud = _Chat(
        _Remote(),
        cloudParent: parent,
        cloudOrigin: 'ssh.host.demo',
      );
      final session = DshChat(cloud.connection, 'session');
      addTearDown(session.dispose);
      session.messageActions.value = true;
      DshJson node(String key, String kind, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'groupTree': kind == 'user' ? 'exchange' : 'turn',
          'data': data,
          'location': {
            'turn': {
              'turn': 1,
              'status': 'closed',
              'start': {'time': 1000},
              'end': {
                'time': 1100,
                'data': {
                  'reason': {'kind': 'error'},
                },
              },
            },
          },
        },
      };
      const order = ['in', 'err', 'tail'];
      session.nodes.apply({
        'cursor': {'epoch': 'cloud', 'version': 1},
        'snapshot': {
          'order': order,
          'nodes': [
            node('in', 'user', {
              'seq': 1,
              'source': {'kind': 'user', 'rpcId': 'input'},
              'content': [
                {'type': 'text', 'text': '你好'},
              ],
            }),
            node('err', 'turn-error', {
              'turn': 1,
              'code': 'ACCOUNT_SIGN_IN_REQUIRED',
              'message': 'error',
            }),
            node('tail', 'turn-tail', {'turn': 1, 'seq': 4}),
          ],
          'flow': [
            for (final key in order) {'kind': 'node', 'key': key},
          ],
        },
      });
      final retries = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: session,
                onCloudSignIn: (ctx, retry) =>
                    showCloudAccount(ctx, cloud, canRetry: retry),
                onRetry: (row) => retries.add(row.key),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('点击登录云端 DeepSeek'));
      await tester.pumpAndSettle();
      expect(find.text('重新生成'), findsNothing);
      await tester.tap(find.text('登录'));
      await tester.pumpAndSettle();
      expect(cloud.connection.logins, 1);
      expect(cloud.connection.initialized, 1);
      expect(parent.connection.accountReads, 0);
      expect(parent.connection.logins, 0);
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      expect(retries, ['in']);
      await tester.pumpWidget(const SizedBox());
      cloud.dispose();
      parent.dispose();
    },
  );
  testWidgets(
    'SSH password stays sealed until reconnect and is bound to the trusted login',
    (tester) async {
      final ep = CloudEndpoint('example.net', 22, 'alice');
      const secret = '  demo-password  ';
      const pin = 'SHA256:demo';
      String? binding;
      var seals = 0, opens = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(workspaceChannel, (call) async {
        if (call.method == 'cloudRevision') return null;
        final args = call.arguments as Map;
        if (call.method == 'sealCloudPassword') {
          seals++;
          expect(args['value'], secret);
          binding = args['binding'] as String;
          return 'fake-ciphertext';
        }
        expect(call.method, 'openCloudPassword');
        opens++;
        if (args['binding'] != binding || args['value'] != 'fake-ciphertext')
          return null;
        return secret;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(workspaceChannel, null),
      );
      final prefs = SharedPreferencesAsync();
      await prefs.setString('ssh.pin.${ep.id}', pin);
        await prefs.setString(
          'ssh.last.demo',
          jsonEncode([ep.host, ep.port, ep.user, 'old-ciphertext']),
        );
        final previous = (await CloudLogin.load('demo'))!;
        expect(previous.endpoint.id, ep.id);
        expect(previous.remembered, isFalse);
      await CloudLogin.save('demo', ep, pin, secret);
      expect(
        jsonEncode(await prefs.getAll()),
        isNot(contains('demo-password')),
      );
      final chat = _Chat(_Remote());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: CloudConnectionRow(chat, 'Alice'))),
      );
      await tester.tap(find.text('连接云主机'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
      expect(find.text('已保存，留空使用'), findsOneWidget);
      expect((seals, opens), (1, 0));
      await tester.tap(find.text('一键部署并连接'));
      await tester.pumpAndSettle();
      expect((seals, opens), (1, 1));
      expect(find.text('缺少云端安装包'), findsOneWidget);
      await tester.enterText(fields.first, 'other.example.net');
      await tester.pumpAndSettle();
      expect(find.text('已保存，留空使用'), findsNothing);
      await tester.tap(find.text('一键部署并连接'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 SSH 密码'), findsOneWidget);
      expect(opens, 1);
      final saved = (await CloudLogin.load('demo'))!;
      expect(await saved.unlock('demo', ep, pin), secret);
      for (final (owner, host, fingerprint) in [
        ('other', ep, pin),
        ('demo', CloudEndpoint('example.net', 2222, 'alice'), pin),
        ('demo', CloudEndpoint('example.net', 22, 'bob'), pin),
        ('demo', ep, null),
        ('demo', ep, 'SHA256:changed'),
      ]) {
        await expectLater(
          saved.unlock(owner, host, fingerprint),
          throwsA(isA<CloudFailure>()),
        );
      }
      await tester.tap(find.bySemanticsLabel('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('连接云主机'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('忘记'));
      await tester.pumpAndSettle();
      expect((await CloudLogin.load('demo'))!.remembered, false);
      expect(find.text('已保存，留空使用'), findsNothing);
      expect((seals, opens), (1, 3));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('SSH never saves plaintext when private storage is unavailable', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(workspaceChannel, (call) async {
      throw PlatformException(code: 'unavailable');
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(workspaceChannel, null),
    );
    final ep = CloudEndpoint('example.net', 22, 'alice');
    expect(await CloudLogin.save('demo', ep, 'pin', 'test-password'), isFalse);
    final login = (await CloudLogin.load('demo'))!;
    expect(login.endpoint.id, ep.id);
    expect(login.remembered, false);
    expect(
      jsonEncode(await SharedPreferencesAsync().getAll()),
      isNot(contains('test-password')),
    );
  });

  testWidgets('SSH sheet reuses its panel when the keyboard fits', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 820);
    addTearDown(tester.view.reset);
    final chat = _Chat(_Remote());
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CloudConnectionRow(chat, 'Alice'))),
    );
    await tester.tap(find.text('连接云主机'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).last);
    await tester.pumpAndSettle();
    final shell = tester.element(find.byType(DisplayFeatureSubScreen).last);
    final panels = find.ancestor(
      of: find.byType(FilledButton),
      matching: find.byType(Column),
    );
    final panel = tester.renderObject(panels.first);
    final id = panel.toStringShort();
    final oldBuild = debugOnRebuildDirtyWidget, oldPaint = debugOnProfilePaint;
    final oldLayouts = debugPrintLayouts, oldPrint = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element == shell) builds++;
    };
    debugOnProfilePaint = (r) {
      if (r == panel) paints++;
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
      for (final height in [65, 120, 200, 245, 286, 250, 180, 90, 0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: height.toDouble());
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.getBottomLeft(find.byType(FilledButton)).dy,
          closeTo(820 - height - 16, .1),
        );
      }
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrintLayouts = oldLayouts;
      debugPrint = oldPrint;
    }
    expect((builds, layouts, paints), (0, 0, 0));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'SSH sheet keeps its fields and only moves the viewport for the keyboard',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 650);
      addTearDown(tester.view.reset);
      final chat = _Chat(_Remote());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: CloudConnectionRow(chat, 'Alice'))),
      );
      await tester.tap(find.text('连接云主机'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      final host = tester.widget<TextField>(fields.first).controller!;
      await tester.enterText(fields.first, 'example.net');
      await tester.enterText(fields.at(2), 'ubuntu');
      await tester.enterText(fields.last, 'demo');
      await tester.pump();
      expectOrdinaryKeyInput(tester, fields.last, 'demo');
      final password = tester.state<EditableTextState>(
        find.byType(EditableText).last,
      );
      password.widget.controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 3,
      );
      await tester.pumpAndSettle();
      final label = find.text('主机');
      final element = tester.element(label);
      final render = tester.renderObject(label);
      final id = render.toStringShort();
      final oldBuild = debugOnRebuildDirtyWidget,
          oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts, oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e == element) builds++;
      };
      debugOnProfilePaint = (r) {
        if (r == render) paints++;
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
        for (final height in [65, 120, 200, 245, 286, 250, 180, 90, 0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: height.toDouble());
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            tester.getBottomLeft(find.byType(FilledButton)).dy,
            lessThanOrEqualTo(650 - height),
          );
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
      }
      expect((builds, layouts, paints), (0, 0, 0));
      expect(tester.state(find.byType(EditableText).last), same(password));
      expect(password.widget.focusNode.hasFocus, true);
      expect(
        password.widget.controller.selection,
        const TextSelection(baseOffset: 1, extentOffset: 3),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('私钥登录'));
      await tester.pumpAndSettle();
      expect(fields, findsNWidgets(5));
      expect(tester.widget<TextField>(fields.first).controller, same(host));
      expect(host.text, 'example.net');
      expect(tester.widget<TextField>(fields.at(2)).controller!.text, 'ubuntu');
      expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
      const pem = 'first line\nsecond line\nthird line';
      await tester.enterText(fields.at(3), pem);
      await tester.pump();
      expectOrdinaryKeyInput(tester, fields.at(3), pem);
      await tester.enterText(fields.last, 'passphrase');
      await tester.pump();
      expectOrdinaryKeyInput(tester, fields.last, 'passphrase');
      await tester.tap(find.bySemanticsLabel('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(await SharedPreferencesAsync().getAll(), isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  test('endpoint binds identity to login, host and port', () {
    final id = CloudEndpoint(' EXAMPLE.net ', 22, 'alice').id;
    expect(CloudEndpoint('example.net', 22, 'alice').id, id);
    expect(CloudEndpoint('example.net', 23, 'alice').id, isNot(id));
    expect(CloudEndpoint('example.net', 22, 'bob').id, isNot(id));
    expect(
      () => CloudEndpoint('user@example.net', 22, 'bob'),
      throwsA(isA<CloudFailure>()),
    );
  });
  test(
    'cloud cache separates roles and never saves login or model keys',
    () async {
      final s = CloudStore('ssh.host.owner');
      await s.save({'chats': '[]', 'password': 'demo', 'apiKey': 'demo'});
      expect(await s.load(), {'chats': '[]'});
      expect(await CloudStore('ssh.host.other').load(), isEmpty);
      expect(
        (await SharedPreferencesAsync().getAll()).values,
        orderedEquals(['[]']),
      );
      final chat = ChatState(s, cloudOrigin: 'ssh.host.owner');
      expect(chat.send('offline'), false);
      expect(chat.conversations, isEmpty);
      chat.dispose();
    },
  );
  testWidgets('one sync for a model edit burst, none for 100 draft changes', (
    tester,
  ) async {
    final local = _Remote(), remote = _Remote(), tunnel = _Tunnel();
    final parent = _Chat(local),
        cloud = _Chat(remote, cloudOrigin: 'ssh.host.demo');
    final link = CloudLink(
      parent,
      cloud,
      tunnel,
      'demo',
      'Alice',
      CloudEndpoint('example.net', 22, 'alice'),
    );
    await link.start();
    final hosts = CloudHosts.of(parent)..value = link;
    expect(local.reads, 1);
    expect(remote.writes, 1);
    expect(link.models.usesDeepSeekAccount, false);
    expect(
      jsonEncode(await SharedPreferencesAsync().getAll()),
      isNot(contains('demo-credential')),
    );
    Widget drawer(String role, bool work) => MaterialApp(
      home: Scaffold(
        body: CustomScrollView(
          slivers: [CloudHistory(parent, role, work: work)],
        ),
      ),
    );
    await tester.pumpWidget(drawer('Bob', false));
    expect(find.text('云主机聊天'), findsNothing);
    await tester.pumpWidget(drawer('Alice', false));
    expect(find.text('云主机聊天'), findsOneWidget);
    await tester.pumpWidget(drawer('Alice', true));
    expect(find.text('云端工作区'), findsOneWidget);
    expect(find.text('默认工作区'), findsOneWidget);
    for (var i = 0; i < 100; i++) {
      parent.prepareDshDraft('input $i');
    }
    await tester.pump(const Duration(seconds: 1));
    expect(local.reads, 1);
    local.useAccount = true;
    for (var i = 0; i < 5; i++) {
      local.updates.add(null);
    }
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(local.reads, 2);
    expect(link.models.usesDeepSeekAccount, true);
    expect(remote.writes, 1);
    local.key = 'changed';
    local.updates.add(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(remote.writes, 2);
    local.key = '';
    local.updates.add(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(remote.removed, 1);
    hosts.disconnect();
    await tester.pump();
    expect(find.text('云端工作区'), findsNothing);
    expect(tunnel.closes, 1);
    expect(local.updates.hasListener, false);
    expect(parent.dshConnection, same(local));
    await tester.pumpWidget(const SizedBox());
    parent.dispose();
  });
}
