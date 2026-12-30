import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:relink/chat_attachment.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/user_profile.dart';
import 'package:relink/chat_beauty.dart';
import 'package:relink/workspace_location.dart';
import 'package:relink/dsh_remote.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('app.rp.preview/platform');
const _session = 'fixture-session';
const _record = Conversation(
  'fixture-record',
  '小测',
  [],
  dshOrigin: 'relink:dsh-local',
  dshSession: _session,
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;

  _socketTest('attachment failure logs only stage, reason and elapsed time', () async {
    final host = await _Host.start('attachment');
    addTearDown(host.close);
    final reports = <Map>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'startDsh') return host.invitation;
      if (call.method == 'dshClientResult') reports.add(call.arguments as Map);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    final chat = ChatState(
      _PermissionTestStore(),
      saved: const {'open': 'fixture-record'},
      chats: const [_record],
      localDshEnabled: true,
    );
    addTearDown(chat.dispose);
    await chat.startLocalDsh();
    await _until(() => host.parkedReads == 1);
    final error = chat.actionErrors.first;
    final sent = await chat.sendAttachments('private', [
      ChatAttachment.picked(
        'private.png',
        Uint8List.fromList([1, 2, 3]),
        mediaType: 'image/png',
      ),
    ]);
    expect(sent, isFalse);
    expect(await error, contains('图片格式'));
    expect(chat.submittingAttachment, isFalse);
    expect(host.sends, 0);
    final report = reports.singleWhere((r) => r['stage'] == 'attachmentUpload');
    expect(report['code'], 'format');
    expect(report.keys, unorderedEquals(['stage', 'code', 'ms']));
  });

  _socketTest(
    'creator reads live originals, checks role and persists only confirmed fields',
    () async {
      final host = await _Host.start('creator');
      addTearDown(host.close);
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'startDsh') return host.invitation;
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final store = _PermissionTestStore();
      final chat = ChatState(
        store,
        saved: const {'open': 'record', 'roleIds': '{"桃":"shared"}'},
        chats: const [
          Conversation(
            'record',
            '桃',
            [],
            workId: 'work',
            dshOrigin: 'relink:dsh-local',
            dshSession: _session,
          ),
        ],
        localDshEnabled: true,
      );
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      final session = chat.officialChat(_session)!;
      await _until(() => host.reviewAnswers.length == 1);
      expect(host.reviewAnswers.single['result']['data']['roleId'], 'shared');
      final identity = {'workId': 'work', 'roleId': 'shared'};
      Future<Map<String, Object?>> apply(
        String tool,
        Map<String, Object?> draft, [
        Object? before,
      ]) => chat.applyCreator(session, {
        ...identity,
        'tool': tool,
        'draft': draft,
        'before': before,
      });
      Future<Object?> read(String tool) async => (await chat.readCreator(
        session,
        {...identity, 'tool': tool},
      ))['data'];
      expect(
        (await chat.readCreator(session, {
          ...identity,
          'roleId': 'other',
          'tool': 'role.read',
        }))['status'],
        'unavailable',
      );
      expect(
        (await apply('role.create', {
          'name': '新角色',
          'description': '新设定',
        }))['status'],
        'applied',
      );
      expect(chat.current!.role, '桃');
      final old = await read('role.read');
      final edit = {
        'roleId': 'shared',
        'changes': {'description': ' {{char}} 问 {{user}} 好 ', 'opening': '你好'},
      };
      expect((await apply('role.patch', edit, old))['status'], 'applied');
      final changed = await read('role.read') as Map;
      expect(changed['description'], ' {{char}} 问 {{user}} 好 ');
      expect((await apply('role.patch', edit, old))['status'], 'conflict');
      expect(
        (await apply('role.patch', {
          'roleId': 'shared',
          'changes': {'opening': '晚上好'},
        }, changed))['status'],
        'applied',
      );
      final appearance = await read('display.read');
      final patch = {
        'changes': {'fontSize': 18},
      };
      var updates = 0;
      chat.displayFor(ReplyMode.assistant).addListener(() => updates++);
      expect(
        (await apply('display.patch', patch, appearance))['status'],
        'applied',
      );
      expect(
        (await apply('display.patch', patch, appearance))['status'],
        'conflict',
      );
      expect(updates, 1);
      final prior = await read('beauty.list');
      final selection = {
        'changes': {'userBubble': 'pink'},
      };
      var styleUpdates = 0;
      chat.beauty.addListener(() => styleUpdates++);
      final other = chat.beauty.style(BeautyPart.replyBubble);
      expect(
        (await apply('beauty.apply', selection, prior))['status'],
        'applied',
      );
      expect(
        (await apply('beauty.apply', selection, prior))['status'],
        'conflict',
      );
      expect(styleUpdates, 1);
      expect(chat.beauty.style(BeautyPart.replyBubble), same(other));
      expect(
        (await apply('settings.patch', {
          'changes': {'theme': 'dark'},
        }, await read('settings.read')))['status'],
        'applied',
      );
      final restored = ChatState(store, saved: store.data);
      addTearDown(restored.dispose);
      expect(restored.role('桃').description, changed['description']);
      expect(restored.role('桃').opening, '晚上好');
      expect(restored.role('新角色').description, '新设定');
      expect(restored.beauty.selected(BeautyPart.userBubble), 'pink');
      expect(restored.appearance, Appearance.dark);
      expect(restored.displayFor(ReplyMode.assistant).value.fontSize, 18);
      expect(restored.displayFor(ReplyMode.companion).value.fontSize, 15);
    },
  );

  _socketTest('sticker upload sends the original bytes through DSH', () async {
    final host = await _Host.start('stickers');
    addTearDown(host.close);
    final remote = await DshRemote.connect(Uri.parse(host.invitation));
    addTearDown(remote.close);
    final chunk = List<int>.filled(64 * 1024, 0x46);
    final byteLength = chunk.length * 48;
    final result = await remote.uploadSticker(
      'alice',
      '猫猫 & 晚安.gif',
      Stream.fromIterable(List.filled(48, chunk)),
      byteLength: byteLength,
      folderId: 'sticker-folder',
    );
    expect(result['name'], '猫猫 & 晚安');
    expect(host.stickerUploads, [
      ('猫猫 & 晚安.gif', 'sticker-folder', byteLength, 0x46),
    ]);
  });

  _socketTest(
    'failed reconnect retains chat and restart never resends',
    () async {
      final first = await _Host.start('first');
      final second = await _Host.start('second');
      addTearDown(first.close);
      addTearDown(second.close);
      final actions = <String>[];
      final outcomes = <Map>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'localDshAlive') return false;
        if (call.method == 'dshClientResult') {
          outcomes.add(call.arguments as Map);
          return null;
        }
        if (call.method != 'startDsh') throw MissingPluginException();
        final action = call.arguments['action'] as String;
        actions.add(action);
        if (action == 'start') return first.invitation;
        if (action == 'restart') return second.invitation;
        if (action == 'repair') throw PlatformException(code: 'dsh_busy');
        throw PlatformException(code: 'dsh_start');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(
        _PermissionTestStore(),
        saved: const {'open': 'fixture-record'},
        chats: const [_record],
        localDshEnabled: true,
      );
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      final session = chat.officialChat(_session);
      await _until(() => first.parkedReads == 1);
      final remote = chat.dshConnection;
      await Future.wait([chat.localDshExited(), chat.localDshExited()]);
      expect(chat.localService.value, LocalService.disconnected);
      expect(chat.dshStatus.value, DshHostStatus.failed);
      expect(chat.dshConnection, isNull);
      expect(chat.send('keep the draft'), isFalse);
      await chat.startLocalDsh();
      expect(chat.localService.value, LocalService.retryFailed);
      await chat.recoverLocalDsh(LocalAction.restart);
      await _until(() => second.parkedReads == 1);
      expect(chat.localService.value, LocalService.connected);
      expect(chat.officialChat(_session), same(session));
      expect(chat.dshConnection, same(remote));
      expect(chat.openId, _record.id);
      expect(first.sends + second.sends, 0);
      expect(await chat.recoverLocalDsh(LocalAction.repair), isNotNull);
      expect(chat.localService.value, LocalService.connected);
      expect(chat.dshConnection, same(remote));
      expect(actions, ['start', 'reconnect', 'retry', 'restart', 'repair']);
      expect(outcomes.map((e) => e['stage']), ['ready', 'ready']);
      expect(outcomes.toString(), isNot(contains('/connect')));
    },
  );

  _socketTest(
    'wake replaces only parked reads and preserves chat and writes',
    () async {
      final host = await _Host.start('first');
      addTearDown(host.close);
      var invitations = 0;
      var healthChecks = 0;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'startDsh') {
          invitations++;
          return host.invitation;
        }
        if (call.method == 'localDshAlive') {
          healthChecks++;
          return true;
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(
        const PreviewStore(),
        saved: const {'open': 'fixture-record'},
        chats: const [_record],
        localDshEnabled: true,
      );
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      final remote = chat.dshConnection!;
      final session = chat.officialChat(_session)!;
      addTearDown(remote.close);
      final statuses = <String?>[];
      session.status.addListener(() => statuses.add(session.status.value));
      // Startup also sends a reader-status RPC on the command pool. Count
      // wakeups only after that request has returned its socket.
      await _until(() =>
          remote.translationKey != null &&
          host.parkedReads == 1 &&
          host.parkedFrames == 1);
      final order = session.nodes.order.value;
      final row = session.nodes.row(order.single).value;
      final startupPorts = host.commandPorts.toSet();
      expect(startupPorts, isNotEmpty);
      final pendingWrite = remote.sendChat(_session, 'ongoing write');
      await _until(() => host.sends == 1);

      var serviceChanges = 0;
      chat.localService.addListener(() => serviceChanges++);
      for (var wake = 1; wake <= 3; wake++) {
        chat.pauseDshPolling();
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(host.parkedReads, wake);
        expect(host.instantReads, wake - 1);
        final time = Stopwatch()..start();
        await chat.resumeDshPolling();
        await _until(
          () => host.parkedReads == wake + 1 && host.parkedFrames == wake + 1,
        );
        expect(time.elapsedMilliseconds, lessThan(2000));
        expect(host.instantReads, wake);
        expect(chat.officialChat(_session), same(session));
        expect(session.nodes.order.value, same(order));
        expect(session.nodes.row(order.single).value, same(row));
      }
      host.finishWrite.complete();
      await pendingWrite;
      expect(host.sends, 1);
      await remote.featureStatus('translation');
      expect(host.commandPorts, unorderedEquals(startupPorts));
      expect(host.fullReads, 1);
      expect(invitations, 1);
      expect(healthChecks, 3);
      expect(serviceChanges, 0);
      expect(statuses, isEmpty);
    },
  );

  _socketTest(
    'wake obtains a new invitation when the native Host has exited',
    () async {
      final first = await _Host.start('first');
      addTearDown(first.close);
      final replacement = await _Host.start('second');
      addTearDown(replacement.close);
      var invitations = 0;
      var alive = true;
      messenger.setMockMethodCallHandler(
        _channel,
        (call) async => switch (call.method) {
          'startDsh' =>
            ++invitations == 1 ? first.invitation : replacement.invitation,
          'localDshAlive' => alive,
          _ => throw MissingPluginException(call.method),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(
        const PreviewStore(),
        saved: const {'open': 'fixture-record'},
        chats: const [_record],
        localDshEnabled: true,
      );
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      final remote = chat.dshConnection!;
      final session = chat.officialChat(_session)!;
      await _until(() => first.parkedReads == 1);

      chat.pauseDshPolling();
      await first.close();
      alive = false;
      await chat.resumeDshPolling();
      await _until(() => replacement.parkedReads == 1);
      expect(invitations, 2);
      expect(chat.dshConnection, same(remote));
      expect(chat.officialChat(_session), same(session));
      expect(chat.openId, _record.id);
      expect(session.nodes.cursor?['epoch'], 'second');
      expect(first.sends + replacement.sends, 0);
      expect(session.status.value, isNull);
    },
  );

  _socketTest(
    'foreground host exit interrupts the old turn without replay',
    () async {
      final first = await _Host.start('before');
      final next = await _Host.start('after');
      addTearDown(first.close);
      addTearDown(next.close);
      var invitations = 0;
      messenger.setMockMethodCallHandler(
        _channel,
        (call) async => switch (call.method) {
          'startDsh' => ++invitations == 1 ? first.invitation : next.invitation,
          'localDshAlive' => false,
          _ => throw MissingPluginException(call.method),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(
        _PermissionTestStore(),
        saved: const {'open': 'fixture-record'},
        chats: const [_record],
        localDshEnabled: true,
      );
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      await _until(() => first.parkedReads == 1);
      final session = chat.officialChat(_session)!;
      final interrupted = expectLater(
        session.waitForTurn(99),
        throwsA(
          isA<DshRemoteError>().having((e) => e.code, 'code', 'host-exited'),
        ),
      );
      await Future.wait([chat.localDshExited(), chat.localDshExited()]);
      await interrupted;
      await _until(() => next.parkedReads == 1);
      expect(invitations, 2);
      expect(next.sends, 0);
      expect(session.nodes.cursor?['epoch'], 'after');
      expect(
        await session.waitFor((state) => true),
        same(session.nodes.state.value),
      );
      await chat.localDshExited();
      expect(invitations, 2, reason: 'a second immediate exit must not loop');
      expect(chat.localService.value, LocalService.disconnected);
    },
  );

  for (final mode in [ReplyMode.assistant, ReplyMode.companion]) {
    _socketTest(
      'background preparation hands off once in ${mode.name}',
      () async {
        final host = await _Host.start('handoff');
        addTearDown(host.close);
        final edges = <bool>[];
        messenger.setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'startDsh') return host.invitation;
          if (call.method == 'localDshAlive') return true;
          if (call.method == 'dshPreparing') {
            if (call.arguments != null) {
              expect(call.arguments, containsPair('name', '小测'));
            }
            edges.add(call.arguments != null);
            return null;
          }
          throw MissingPluginException(call.method);
        });
        addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
        final chat = ChatState(
          _PermissionTestStore(),
          saved: const {'open': 'fixture-record'},
          chats: const [_record],
          localDshEnabled: true,
        );
        addTearDown(chat.dispose);
        await chat.startLocalDsh();
        chat.setRoleReplyMode('小测', mode);
        expect(edges, isEmpty);
        expect(chat.send('测试'), isTrue);
        if (mode == ReplyMode.companion) expect(chat.send('第二句'), isTrue);
        chat.pauseDshPolling();
        await _until(() => host.sends == 1);
        expect(edges, [true]);
        host.finishWrite.complete();
        await _until(() => edges.length >= 2);
        await chat.resumeDshPolling();
        await _until(() => host.instantReads >= 1);
        expect(edges, [true, false]);
        expect(host.sends, 1);
      },
    );

    _socketTest(
      'existing session sends edited role variables in ${mode.name}',
      () async {
        final host = await _Host.start('role-context');
        addTearDown(host.close);
        messenger.setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'startDsh') return host.invitation;
          throw MissingPluginException(call.method);
        });
        addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
        final chat = ChatState(
          _PermissionTestStore(),
          saved: const {
            'open': 'fixture-record',
            'customRoles': '[{"name":"小测","description":"原人设"}]',
            'userProfile': '{"fullName":"原名","persona":"旧设定"}',
          },
          chats: const [_record],
          localDshEnabled: true,
        );
        addTearDown(chat.dispose);
        await chat.startLocalDsh();
        await _until(() => host.parkedReads == 1);
        chat.setRoleReplyMode('小测', mode);
        final role = chat.role('小测');
        const template = '**{{char}}** 称呼 {{user}}';
        expect(
          await chat.saveRole(
            role.copyWith(description: template),
            previousName: role.name,
          ),
          isNull,
        );
        await chat.saveProfile(
          const UserProfile(
            fullName: '阿雨',
            gender: '女',
            persona: '我是调音师。\n喜欢{{小雨}}。',
          ),
        );
        expect(chat.send('你好'), isTrue);
        await _until(() => host.sends == 1);
        host.finishWrite.complete();
        expect(host.sessionCreates, 0);
        expect(host.sentRole?['description'], '**小测** 称呼 阿雨');
        expect(host.sentRole?['userName'], '阿雨');
        expect(host.sentRole?['userGender'], '女');
        expect(host.sentRole?['userPersona'], '我是调音师。\n喜欢{{小雨}}。');
        expect(host.sentRole, isNot(contains('photo')));
        expect(host.sentRole, isNot(contains('bio')));
        expect(chat.role('小测').description, template);
      },
    );
  }

  _socketTest(
    'a draft permission is confirmed before sending and survives a rejected change',
    () async {
      final host = await _Host.start('permissions');
      addTearDown(host.close);
      final chat = ChatState(_PermissionTestStore());
      addTearDown(chat.dispose);
      await chat.connectDsh(host.invitation);
      final remote = chat.dshConnection!;
      expect(
        (await chat.readChatPermissions(remote)).current,
        'workspace-write',
      );
      await chat.selectChatPermission(remote, 'read-only');
      expect(host.permissionWrites, 0);
      expect((await chat.readChatPermissions(remote)).current, 'read-only');

      host.rejectPermission = true;
      expect(chat.send('first attempt'), isTrue);
      await _until(() => chat.reply == null);
      expect(host.sends, 0);
      expect(host.sessionCreates, 1);
      expect(chat.current?.pendingPermission, 'read-only');
      expect(chat.current?.dshSession, _session);
      expect(chat.notice, 'DSH 未确认权限变更');

      final failed = chat.current!;
      final request = failed.messages.singleWhere((m) => m.user).id;
      expect(failed.failures[request], isNotNull);
      host.rejectPermission = false;
      chat.retryPending(failed.id, request);
      await _until(() => host.sends == 1);
      expect(host.sessionCreates, 1);
      expect(host.permissionWrites, 2);
      expect(chat.current!.messages.singleWhere((m) => m.user).id, request);
      expect(chat.current!.failures, isEmpty);
      expect(host.permissionAtSend, 'read-only');
      expect(chat.current?.pendingPermission, isNull);
      expect((await chat.readChatPermissions(remote)).current, 'read-only');
      host.finishWrite.complete();
    },
  );

  _socketTest(
    'new local conversations inherit the saved DSH permission',
    () async {
      final host = await _Host.start('local-permission-default');
      addTearDown(host.close);
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'startDsh') return host.invitation;
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(_PermissionTestStore(), localDshEnabled: true);
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      final remote = chat.dshConnection!;

      await chat.selectChatPermission(remote, 'read-only');
      expect(host.defaultPermission, 'read-only');
      expect(host.defaultWrites, 1);
      expect(host.permissionWrites, 0);
      expect(host.permission, 'workspace-write');
      chat.newConversation('另一个角色');
      expect((await chat.readChatPermissions(remote)).current, 'read-only');
      expect(chat.send('new conversation'), isTrue);
      await _until(() => host.sends == 1);
      expect(host.permissionAtSend, 'read-only');
      expect(host.permissionWrites, 0);
      host.finishWrite.complete();
    },
  );

  for (final mode in [ReplyMode.assistant, ReplyMode.companion]) {
    _socketTest(
      'work draft sends the selected directory and current label separately in ${mode.name}',
      () async {
        final host = await _Host.start('work-folder');
        addTearDown(host.close);
        messenger.setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'startDsh') return host.invitation;
          throw MissingPluginException(call.method);
        });
        addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
        final chat = ChatState(_PermissionTestStore(), localDshEnabled: true);
        addTearDown(chat.dispose);
        await chat.startLocalDsh();
        final role = chat.activeRole;
        await chat.saveProfile(
          const UserProfile(fullName: '小蓝', gender: '女', persona: '我是调音师。'),
        );
        final base = '/selected/.work-roles/${chat.roleIdFor(role)}';
        final folder = await chat.addWorkFolder(
          role,
          WorkspaceLocation.internal('$base/creation', 'creation'),
          title: '2',
          extra: [WorkspaceLocation.internal('$base/extra', '其他')],
        );
        host.expectedWorkPath = '$base/creation';
        chat.open(chat.startWork(role, folder));
        chat.setRoleReplyMode(role, mode);
        await chat.updateWorkFolder(folder.updated(title: '刚刚'));
        for (var i = 0; i < 100; i++) {
          chat.prepareDshDraft('working $i');
        }
        expect(host.sessionCreates, 0);
        expect(chat.conversations, isEmpty);
        final draft = chat.openId;
        expect(chat.send('你好'), isTrue);
        expect(chat.conversations.single.id, draft);
        await _until(() => host.sends == 1);
        expect(host.sentWork, isTrue);
        expect(host.sentCompanion, mode == ReplyMode.companion);
        expect(host.sentRoleId, folder.roleId);
        expect(host.sentRole?['userName'], '小蓝');
        expect(host.sentRole?['userGender'], '女');
        expect(host.sentRole?['userPersona'], '我是调音师。');
        expect(host.sentRole?['workId'], folder.id);
        expect(host.sentRole?['workName'], '刚刚');
        expect(host.sentRole?['workRoot'], '$base/creation');
        expect(host.sentRole?['workDirectories'], '["$base/extra"]');
        expect(host.presets, ['relink-create']);
        expect(host.sessionCreates, 1);
        expect(host.workspaceRoles, isEmpty);
        host.finishWrite.complete();
      },
    );
  }

  _socketTest(
    'creation shares the chat directory without repeating lookups',
    () async {
      final host = await _Host.start('work-folder');
      addTearDown(host.close);
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'startDsh') return host.invitation;
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(_PermissionTestStore(), localDshEnabled: true);
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      chat.newConversation('桃');
      final owner = chat.roleIdFor('桃');
      chat.prepareDshDraft('聊天');
      await _until(() => host.sessionCreates == 1);
      chat.switchWorkMode(true);
      final id = chat.openId;
      await _until(() => host.workspaceRoles.isNotEmpty);
      expect(chat.current?.workId, chat.defaultFolderFor('桃').id);
      expect(chat.foldersFor('桃'), hasLength(1));
      for (var i = 0; i < 100; i++) {
        chat.prepareDshDraft('working $i');
        expect(chat.needsWorkFolder(chat.current), isFalse);
      }
      chat.switchWorkMode(false);
      expect(chat.current, isNull);
      chat.switchWorkMode(true);
      expect(chat.openId, id);
      expect(host.sessionCreates, 1);
      expect(chat.send('制作动态形象'), isTrue);
      await _until(() => host.sends == 1);
      expect(host.workspaceRoles, [owner]);
      expect(host.sentRole?['workRoot'], '/roles/$owner/workspace');
      expect(host.sentRole?['workName'], '默认工作区');
      expect(host.sentRole?['userName'], 'User');
      expect(host.sentWork, isTrue);
      expect(host.sessionCreates, 2);
      expect(host.presets, ['relink-chat', 'relink-create']);
      final active = chat.reply;
      expect(chat.send('保留原来的背景'), isTrue);
      expect(chat.send('只调整表情'), isTrue);
      expect(host.sends, 1);
      host.finishWrite.complete();
      await _until(() => host.sends == 3);
      expect(host.steers, ['保留原来的背景', '只调整表情']);
      expect(host.sentRole, isNull);
      expect(host.sessionCreates, 2);
      expect(host.workspaceRoles, [owner]);
      expect(chat.reply, same(active));
    },
  );

  _socketTest(
    'each role reuses only its own local draft and workspace',
    () async {
      final host = await _Host.start('role-drafts');
      addTearDown(host.close);
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'startDsh') return host.invitation;
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(_PermissionTestStore(), localDshEnabled: true);
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      for (final name in ['桃', '竹', '桃']) {
        final expected = host.sessionCreates + 1;
        chat.newConversation(name);
        host.expectedWorkPath = '/roles/${chat.roleIdFor(name)}/workspace';
        for (var i = 0; i < 100; i++) {
          chat.prepareDshDraft('draft $i');
        }
        await _until(() => host.sessionCreates == expected);
      }
      final peach = chat.roleIdFor('桃');
      expect(host.workspaceRoles, [peach, chat.roleIdFor('竹')]);
      expect(host.drafts[0], isNot(host.drafts[1]));
      expect(host.drafts[2], host.drafts.first);
      await chat.deleteRole('桃');
      expect(host.removedPhoneRoles, [peach]);
      expect(host.removedStickerRoles, [peach]);
      expect(host.removed, [host.drafts.first, peach]);
      expect(chat.roleIdFor('桃'), isNot(peach));
    },
  );

  _socketTest(
    'a prepared local draft picks up a later default permission',
    () async {
      final host = await _Host.start('prepared-permission-default');
      addTearDown(host.close);
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'startDsh') return host.invitation;
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final chat = ChatState(_PermissionTestStore(), localDshEnabled: true);
      addTearDown(chat.dispose);
      await chat.startLocalDsh();
      final remote = chat.dshConnection!;

      for (var i = 0; i < 100; i++) {
        chat.prepareDshDraft('prepared before the default changed');
      }
      await _until(() => host.sessionCreates == 1 && host.fullReads == 1);
      expect(host.permission, 'workspace-write');
      await remote.saveDefaultPermission('read-only');
      expect(host.permission, 'workspace-write');
      host.rejectPermission = true;
      expect(chat.send('reuse prepared conversation'), isTrue);
      await _until(() => chat.reply == null);
      expect(chat.current?.pendingPermission, 'read-only');
      expect(host.sends, 0);
      host.rejectPermission = false;
      expect(chat.send('retry prepared conversation'), isTrue);
      await _until(() => host.sends == 1);
      expect(host.sessionCreates, 1);
      expect(host.workspaceRoles, [chat.roleIdFor(chat.activeRole)]);
      expect(host.sentRoleId, host.workspaceRoles.single);
      expect(host.permissionAtSend, 'read-only');
      expect(host.permissionWrites, 2);
      host.finishWrite.complete();
    },
  );
}

class _PermissionTestStore extends PreviewStore {
  final data = <String, Object?>{};
  @override
  Future<void> save(Map<String, Object?> changed) async {
    data.addAll(changed);
  }
}

void _socketTest(String name, Future<void> Function() body) {
  test(name, () => HttpOverrides.runWithHttpOverrides(body, _SocketHttp()));
}

class _SocketHttp extends HttpOverrides {}

Future<void> _until(bool Function() ready) async {
  final time = Stopwatch()..start();
  while (!ready()) {
    if (time.elapsedMilliseconds > 3000)
      fail('Timed out waiting for the fixture');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _Host {
  _Host(this.server, this.epoch);

  final HttpServer server;
  final String epoch;
  final finishWrite = Completer<void>();
  final reviewAnswers = <Map>[];
  final commandPorts = <int>{};
  final stickerUploads = <(String?, String?, int, int)>[];
  int fullReads = 0, instantReads = 0, parkedReads = 0, parkedFrames = 0;
  final workspaceRoles = <String>[];
  String? expectedWorkPath;
  final drafts = <String>[];
  final removedPhoneRoles = <String>[];
  final removedStickerRoles = <String>[];
  final removed = <String>[];
  Map? sentRole;
  bool sentWork = false, sentCompanion = false;
  String? get sentRoleId => sentRole?['id'] as String?;
  int sends = 0;
  final steers = <String>[];
  int sessionCreates = 0, permissionWrites = 0;
  final presets = <String?>[];
  int defaultWrites = 0;
  bool rejectPermission = false;
  String permission = 'workspace-write';
  String defaultPermission = 'workspace-write';
  String? permissionAtSend;
  bool _closing = false;

  String get invitation => 'http://127.0.0.1:${server.port}/connect';

  static Future<_Host> start(String epoch) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final host = _Host(server, epoch);
    server.listen((request) async {
      try {
        await host._serve(request);
      } on HttpException {
        if (!host._closing) rethrow;
      }
    });
    return host;
  }

  Future<void> close() async {
    _closing = true;
    await server.close(force: true);
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path == '/connect') {
      response.cookies.add(Cookie('fixture', epoch));
      response.statusCode = HttpStatus.seeOther;
      await response.close();
      return;
    }
    if (!request.cookies.any(
      (cookie) => cookie.name == 'fixture' && cookie.value == epoch,
    )) {
      response.statusCode = HttpStatus.unauthorized;
      await response.close();
      return;
    }
    if (request.uri.path == '/api/session/uploadFileBinary') {
      await request.drain<void>();
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({
        'ok': false,
        'error': {
          'code': 'session/attachment-invalid',
          'message': 'private',
          'details': {'reason': 'IMAGE_TYPE_MISMATCH'},
        },
      }));
      await response.close();
      return;
    }
    if (request.uri.path == '/api/relinkStickers/uploadBinary') {
      expect(request.method, 'POST');
      expect(
        request.headers.contentType?.mimeType,
        ContentType.binary.mimeType,
      );
      final params = request.uri.queryParameters;
      expect(params['roleId'], 'alice');
      var received = 0;
      var firstByte = -1;
      await for (final chunk in request) {
        if (received == 0 && chunk.isNotEmpty) firstByte = chunk.first;
        received += chunk.length;
      }
      expect(request.contentLength, received);
      stickerUploads.add((
        params['filename'],
        params['folderId'],
        received,
        firstByte,
      ));
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'ok': true,
          'value': {'name': '猫猫 & 晚安'},
        }),
      );
      await response.close();
      return;
    }
    final envelope = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    final args = envelope['payload']['args'] as Map;
    final method = envelope['method'];
    Object? data;
    switch (method) {
      case 'relinkFeatures/status':
        commandPorts.add(request.connectionInfo!.remotePort);
        data = {'enabled': true};
      case 'session/list':
        commandPorts.add(request.connectionInfo!.remotePort);
        data = {'items': []};
      case 'relinkMemory/workspace':
        workspaceRoles.add(args['roleId'] as String);
        data = {'directory': '/roles/${workspaceRoles.last}/workspace'};
      case 'relinkCua/configure':
        expect(args['enabled'], isFalse);
        removedPhoneRoles.add(args['roleId'] as String);
        data = {};
      case 'relinkStickers/deleteRole':
        removedStickerRoles.add(args['roleId'] as String);
        data = {};
      case 'relinkMemory/deleteRole':
        removed.add(args['roleId'] as String);
        data = {};
      case 'relinkConversation/delete':
        removed.add(args['sessionId'] as String);
        data = {
          'removed': [args['sessionId']],
        };
      case 'session/create':
        presets.add(args['request']['agentPreset'] as String?);
        expect(
          args['request']['cwd'],
          expectedWorkPath ?? '/roles/${workspaceRoles.last}/workspace',
        );
        sessionCreates++;
        permission = defaultPermission;
        if (epoch == 'role-drafts') {
          drafts.add(args['request']['sessionId'] as String);
          data = {'sessionId': drafts.last};
        } else {
          data = {'sessionId': _session};
        }
      case 'permissionPresets/catalog':
        data = {
          'defaultPreset': defaultPermission,
          'options': [
            {'value': 'read-only', 'name': '仅可查看'},
          ],
        };
      case 'session/projections':
        expect(args['request'], {'sessionId': _session});
        data = {
          'values': {
            'permissions': {'currentValue': permission},
          },
        };
      case 'commands/execute':
        expect(args['agentId'], _session);
        expect(args['line'], '/permission read-only');
        permissionWrites++;
        if (!rejectPermission) permission = 'read-only';
        data = {
          'result': {'kind': rejectPermission ? 'error' : 'success'},
        };
      case 'settings/describe':
        data = {
          'writable': true,
          'namespaces': [
            {
              'ns': 'permission',
              'revision': defaultWrites,
              'value': {'defaultPreset': defaultPermission},
            },
          ],
        };
      case 'settings/mutate':
        expect(args['ns'], 'permission');
        expect(args['expectedRevision'], defaultWrites);
        expect(args['ops'], [
          {
            'op': 'set',
            'path': ['defaultPreset'],
            'value': 'read-only',
          },
        ]);
        defaultWrites++;
        defaultPermission = 'read-only';
        data = {'revision': defaultWrites};
      case 'relinkChat/review':
        reviewAnswers.add(args);
        data = {};
      case 'relinkChat/read':
        final cursor = {'epoch': epoch, 'version': 1};
        if ((args['cursor'] as Map?)?['epoch'] != epoch) {
          fullReads++;
          data = {
            if (epoch == 'creator')
              'review': {
                'kind': 'creator',
                'tool': 'role.read',
                'id': 'read-1',
                'roleId': 'shared',
                'workId': 'work',
                'read': true,
              },
            'cursor': cursor,
            'flutterFrames': true,
            'snapshot': {
              'order': ['user'],
              'nodes': [
                {
                  'node': {
                    'key': 'user',
                    'kind': 'user',
                    'visibility': 'visible',
                    'data': {},
                  },
                },
              ],
              'facts': {'openState': 'open'},
            },
          };
        } else if (args['waitForChange'] == false) {
          instantReads++;
          data = {'cursor': cursor, 'changes': []};
        } else {
          parkedReads++;
          return;
        }
      case 'relinkChat/frame':
        parkedFrames++;
        return;
      case 'relinkChat/send':
        if (args['steer'] == true) steers.add(args['text'] as String);
        sentRole = args['role'] as Map?;
        sentWork = args['work'] == true;
        sentCompanion = args['companion'] != null;
        sends++;
        permissionAtSend = permission;
        commandPorts.add(request.connectionInfo!.remotePort);
        await finishWrite.future;
        data = {};
    }
    response.write(
      jsonEncode({
        'type': 'server-response',
        'rpcId': envelope['rpcId'],
        'result': {'ok': true, 'value': data},
      }),
    );
    await response.close();
  }
}
