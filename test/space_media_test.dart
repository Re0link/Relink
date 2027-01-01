import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/space_host.g.dart';
import 'package:relink/workspace_location.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Remote implements DshRemote {
  int reads = 0;
  final bytes = Uint8List.fromList(List.generate(200000, (i) => i % 256));
  @override
  Stream<List<int>> generatedOriginal(String id) async* {
    reads++;
    yield bytes;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Owner extends ChatState {
  _Owner()
    : super(
        PreviewStore(),
        chats: [
          Conversation('c', '角色', [
            Message(
              'v',
              '',
              user: false,
              richMessage: MessageChoices.read('123456789012', '影片', 'video', [
                '${'a' * 32}.mp4',
              ], direct: true)!,
            ),
          ]),
        ],
      );
  final remote = _Remote();
  @override
  DshRemote get dshConnection => remote;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'space media uses one lazy read, bounded chunks and a native file save',
    () async {
      final root = await Directory.systemTemp.createTemp('space-test-');
      final paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(root.path);
      final owner = _Owner();
      addTearDown(owner.dispose);
      var allowed = true, exports = 0, picks = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(workspaceChannel, (call) async {
        if (call.method == 'pickChatAttachment') {
          picks++;
          if (call.arguments == 'audio') return null;
          return {
            'name': '影片.mp4',
            'mediaType': 'video/mp4',
            'bytes': owner.remote.bytes,
          };
        }
        if (call.method == 'exportResource') {
          exports++;
          expect(call.arguments['mime'], 'video/mp4');
          expect(
            File(call.arguments['path'] as String).readAsBytesSync(),
            owner.remote.bytes,
          );
          return true;
        }
        throw StateError(call.method);
      });
      addTearDown(() async {
        messenger.setMockMethodCallHandler(workspaceChannel, null);
        PathProviderPlatform.instance = paths;
        await root.delete(recursive: true);
      });
      final api = SpaceApi(
        owner,
        approve: (_, _, _) async => allowed,
        emit: (_) {},
        isCurrent: () => true,
      );
      addTearDown(api.dispose);
      final run = api.dispatch;
      final denied = throwsA(isA<SpaceError>());
      const ref = {'chatId': 'c', 'messageId': 'v', 'index': 0};
      for (var i = 0; i < 12; i++) {
        final page = await run('chat.history', {'chatId': 'c'}) as Map;
        final parts = (page['items'] as List).single['attachments'] as List;
        expect(parts.single['kind'], 'video');
      }
      expect(owner.remote.reads, 0);
      allowed = false;
      await expectLater(run('media.read', ref), denied);
      await expectLater(
        run('media.pick', {'requestId': 'no', 'source': 'audio'}),
        denied,
      );
      expect(picks, 0);
      expect(owner.remote.reads, 0);
      allowed = true;
      await expectLater(run('media.read', {...ref, 'index': 2}), denied);
      final open = await run('media.read', ref) as Map;
      final stream = {'handle': open['handle']};
      final data = BytesBuilder();
      for (var i = 0; i < 3; i++) {
        final part = await run('media.next', stream) as Map;
        final chunk = base64Decode(part['data'] as String);
        expect(chunk.length, lessThanOrEqualTo(98304));
        data.add(chunk);
      }
      expect(await run('media.next', stream), containsPair('done', true));
      await expectLater(run('media.next', stream), denied);
      expect(data.takeBytes(), owner.remote.bytes);
      expect(owner.remote.reads, 1);
      expect(
        await run('media.pick', {'requestId': 'p1', 'source': 'audio'}),
        isEmpty,
      );
      final picked =
          await run('media.pick', {'requestId': 'p2', 'source': 'video'})
              as Map;
      final handle = {'handle': picked['handle']};
      final preview = await run('media.preview', handle) as Map;
      await run('media.release', {'handle': preview['handle']});
      await run('media.release', handle);
      await expectLater(run('media.preview', handle), denied);
      await expectLater(
        run('chat.send', {
          'requestId': 'send',
          'chatId': 'c',
          'attachments': [picked['handle']],
        }),
        denied,
      );
      for (var i = 0; i < 2; i++) {
        expect(await run('media.save', {...ref, 'requestId': 'save'}), true);
      }
      expect(exports, 1);
      expect(owner.remote.reads, 2);
      expect(root.listSync(), isEmpty);
    },
  );
}
