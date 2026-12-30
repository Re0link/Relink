import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/creator_review.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/role_catalog.dart';

class _Host implements DshRemote {
  final replies = <DshJson>[];
  @override
  Future<String> claimCreator(String sessionId, String id) async => 'token';
  @override
  Future<void> finishCreator(
    String sessionId,
    String id,
    DshJson result, {
    String? token,
  }) async {
    replies.add(result);
  }

  @override
  Future<void> answerReview(String sessionId, String id, bool allow) async {
    expect(allow, false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Store extends PreviewStore {
  final saved = <String, Object?>{};
  bool fail = false;
  @override
  Future<void> save(Map<String, Object?> changed) async {
    if (fail) throw const FileSystemException();
    saved.addAll(changed);
  }
}

class _Chat extends ChatState {
  _Chat(this.host, _Store store, String? workspace)
    : super(
        store,
        saved: const {
          'open': 'c',
          'roleIds': '{"桃":"r","梨":"p"}',
          'customRoles':
              '[{"name":"桃","description":"原人设"},{"name":"梨","description":"不对外展示","motion":"dynamic","clips":{"working":"work.mp4"}}]',
        },
        chats: [Conversation('c', '桃', [], workId: workspace, dshSession: 's')],
      );
  final _Host host;
  @override
  DshRemote? get localDshConnection => host;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'portrait cleanup preserves shared clips and ignores late frames',
    () async {
      final dir = await Directory.systemTemp.createTemp('relink-clip-');
      final clip = await File('${dir.path}/portrait-71.mp4').create();
      final store = _Store();
      final role = ChatRole('甲', '', clips: {'idle': clip.path});
      final chat = ChatState(
        store,
        saved: {
          'customRoles': jsonEncode([
            role.toJson(),
            role.copyWith(name: '乙').toJson(),
          ]),
        },
        chats: const [Conversation('a', '甲', [])],
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const platform = MethodChannel('app.rp.preview/platform');
      final gate = Completer<Uint8List>();
      int reads = 0;
      messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method != 'resourceThumbnail') return null;
        reads++;
        return {'bytes': await gate.future};
      });
      addTearDown(() async {
        chat.dispose();
        messenger.setMockMethodCallHandler(paths, null);
        messenger.setMockMethodCallHandler(platform, null);
        await dir.delete(recursive: true);
      });
      final initial = chat.prepareInbox(1);
      for (var i = 0; i < 10; i++) {
        chat.ensurePortraitPhoto(chat.role('甲'));
      }
      await chat.deleteRole('甲');
      expect(await clip.exists(), isTrue);
      gate.complete(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGNUXfuSgRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBSnAHjZZ476wAAAABJRU5ErkJggg==',
        ),
      );
      await initial;
      expect(reads, 1);
      expect(chat.rolePhoto('甲').value, isNull);
      expect(store.saved['rolePhotos'], isNull);
      await chat.deleteRole('乙');
      expect(await clip.exists(), isFalse);
      expect(
        await dir
            .list()
            .where((entry) => !entry.path.endsWith('chat-backgrounds'))
            .toList(),
        isEmpty,
      );
    },
  );
  for (final work in [null, 'w']) {
    test(
      'portrait tools save own images and another role video in ${work ?? "chat"}',
      () async {
        final dir = await Directory.systemTemp.createTemp('relink-portrait-');
        final archive = await Directory('${dir.path}/resources-chat').create();
        final host = _Host(), store = _Store();
        final chat = _Chat(host, store, work);
        final session = DshChat(host, 's');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        const platform = MethodChannel('app.rp.preview/platform');
        final calls = <int>[];
        late Uint8List videoFrame;
        messenger.setMockMethodCallHandler(paths, (call) async => dir.path);
        messenger.setMockMethodCallHandler(platform, (call) async {
          if (call.method != 'resourceThumbnail') return null;
          calls.add(call.arguments['startMs'] as int);
          return {'duration': 5000, 'bytes': videoFrame};
        });
        addTearDown(() async {
          session.dispose();
          chat.dispose();
          messenger.setMockMethodCallHandler(paths, null);
          messenger.setMockMethodCallHandler(platform, null);
          await dir.delete(recursive: true);
        });
        final base = <String, Object?>{
          'kind': 'creator',
          'roleId': 'r',
          'workId': work,
        };
        Future<DshJson> read([String? role]) => chat.readCreator(session, {
          ...base,
          'tool': 'portrait.read',
          'draft': {'role': role},
        });
        Future<DshJson> request(String name, DshJson args) async {
          final before = (await read(name))['data'];
          final req = {
            ...base,
            'tool': 'portrait.apply',
            'draft': {'role': name, ...args},
            'before': before,
          };
          session.review.value = req;
          return req;
        }

        expect((await read())['data'], containsPair('name', '桃'));
        expect((await read('梨')).toString(), isNot(contains('不对外展示')));
        expect((await read('不存在'))['status'], 'failed');
        final roleRequest = {...base, 'tool': 'role.read'};
        expect(
          (await chat.readCreator(session, roleRequest))['status'],
          'applied',
        );
        expect(
          (await chat.readCreator(session, {
            ...roleRequest,
            'workId': 'other',
          }))['status'],
          'unavailable',
        );
        final id = '${"a" * 32}.mov';
        final img = '${"b" * 32}.png';
        await File('${archive.path}/$id').writeAsBytes([1, 2, 3]);
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(12, 8);
        videoFrame = (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
        await File('${archive.path}/$img').writeAsBytes(videoFrame);
        image.dispose();
        picture.dispose();
        for (final action in ['avatar', 'cover']) {
          final req = await request('桃', {
            'action': action,
            'resourceId': img,
            'zoom': 1.5,
            'x': 0.5,
          });
          final plan = await chat.preparePortrait(session, req);
          expect(plan.preview, isNotNull);
          final result = await chat.applyCreator(session, req, portrait: plan);
          expect(result['status'], 'applied', reason: result.toString());
        }
        expect(chat.rolePhoto('桃').value, isNotNull);
        expect(chat.roleCover('桃').value, isNotNull);
        expect(chat.role('桃').description, '原人设');
        expect(chat.rolePhoto('梨').value, isNull);
        final set = await request('梨', {
          'action': 'setClip',
          'slot': 'idle',
          'resourceId': id,
          'startMs': 1000,
          'endMs': 4000,
          'zoom': 2,
        });
        final plan = await chat.preparePortrait(session, set);
        expect(chat.role('梨').clips.keys, ['working']);
        expect(
          (await chat.applyCreator(session, set, portrait: plan))['status'],
          'applied',
        );
        expect(calls, [1000]);
        expect(chat.rolePhoto('梨').value?.automatic, isTrue);
        expect((await chat.applyCreator(session, set))['status'], 'conflict');
        final path = chat.role('梨').clips['idle']!;
        expect(path, endsWith('.mov'));
        expect(await File(path).readAsBytes(), [1, 2, 3]);
        final crop = await request('梨', {
          'action': 'crop',
          'slot': 'idle',
          'x': -0.5,
          'startMs': 1500,
        });
        expect((await chat.applyCreator(session, crop))['status'], 'applied');
        final pose = chat.role('梨').clipCrops['idle']!;
        expect(
          (pose.x, pose.zoom, pose.startMs, pose.endMs),
          (-0.5, 2, 1500, 4000),
        );
        expect(chat.role('梨').clips['working'], 'work.mp4');
        expect(chat.role('桃').clips, isEmpty);
        final bad = await request('梨', {
          'action': 'crop',
          'slot': 'idle',
          'endMs': 6000,
        });
        expect((await chat.applyCreator(session, bad))['status'], 'failed');
        expect(chat.role('梨').clipCrops['idle'], pose);
        final original = chat.rolePhoto('桃').value;
        store.fail = true;
        final replacement = await request('桃', {
          'action': 'avatar',
          'resourceId': img,
        });
        expect(
          (await chat.applyCreator(session, replacement))['status'],
          'failed',
        );
        expect(chat.rolePhoto('桃').value, same(original));
        final failed = await request('梨', {
          'action': 'setClip',
          'slot': 'idle',
          'resourceId': id,
        });
        expect((await chat.applyCreator(session, failed))['status'], 'failed');
        expect(chat.role('梨').clips['idle'], path);
        expect(
          await dir
              .list()
              .where((entity) => entity is File)
              .map((file) => file.path)
              .toList(),
          [path],
        );
        store.fail = false;
        final remove = await request('梨', {
          'action': 'removeClip',
          'slot': 'idle',
        });
        expect((await chat.applyCreator(session, remove))['status'], 'applied');
        expect(chat.role('梨').clipCrops, isEmpty);
        expect(await File(path).exists(), false);
        expect(chat.rolePhoto('梨').value, isNull);
        expect(await File('${archive.path}/$id').exists(), true);
        final stale = await request('梨', {'action': 'mode', 'mode': 'static'});
        await chat.saveRole(
          chat.role('梨').copyWith(description: '新设定'),
          previousName: '梨',
        );
        expect((await chat.applyCreator(session, stale))['status'], 'conflict');
        expect(chat.role('梨').motion, 'dynamic');
        expect(chat.role('梨').description, '新设定');
      },
    );
  }
  testWidgets('portrait confirmation names the target before saving', (
    tester,
  ) async {
    final host = _Host(), chat = _Chat(host, _Store(), null);
    final session = DshChat(host, 's');
    addTearDown(session.dispose);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CreatorReview(session: session, chat: chat),
        ),
      ),
    );
    final base = {'kind': 'creator', 'roleId': 'r'};
    final before = (await chat.readCreator(session, {
      ...base,
      'tool': 'portrait.read',
      'draft': {'role': '梨'},
    }))['data'];
    for (final choice in ['拒绝', '确认保存']) {
      session.review.value = {
        ...base,
        'tool': 'portrait.apply',
        'id': choice,
        'before': before,
        'draft': {'role': '梨', 'action': 'mode', 'mode': 'static'},
      };
      await tester.pump();
      await tester.tap(find.text('核对角色形象'));
      await tester.pumpAndSettle();
      expect(find.textContaining('梨\n使用静态形象'), findsOneWidget);
      expect(chat.role('梨').motion, 'dynamic');
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }
    expect(host.replies.single['status'], 'applied');
    expect(chat.role('梨').motion, 'static');
  });
}
