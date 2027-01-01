import 'dart:io';

import 'package:flutter/services.dart';
import 'package:relink/dsh_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:relink/app_diagnostics.dart';
import 'package:relink/dsh_chat.dart';

class _LocalHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'RPC reports failure class once without URL, cookie or response',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('app.rp.preview/platform');
      final calls = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'dshClientResult') calls.add(call.arguments as Map);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var status = 429;
      server.listen((request) async {
        await request.drain<void>();
        final response = request.response;
        if (request.uri.path == '/connect') {
          response.statusCode = 303;
          response.cookies.add(Cookie('test', 'private-cookie'));
        } else {
          response.statusCode = status;
          response.write('private-body');
        }
        await response.close();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        final remote = await DshRemote.connect(
          Uri.parse('http://127.0.0.1:${server.port}/connect?token=private'),
        );
        addTearDown(remote.close);
        for (final next in [429, 429, 403, 502]) {
          status = next;
          await expectLater(
            remote.modelCatalog(),
            throwsA(isA<DshRemoteError>()),
          );
        }
      }, _LocalHttp());
      expect(calls, [
        {'stage': 'model', 'code': 'rate'},
        {'stage': 'model', 'code': 'auth'},
        {'stage': 'model', 'code': 'server'},
      ]);
    },
  );
  test('live errors only, no chat data or repeated diagnostics', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('app.rp.preview/platform');
    final calls = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'dshClientResult') calls.add(call.arguments as Map);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    DshJson row(String key, String kind, int turn) => {
      'node': {
        'key': key,
        'kind': kind,
        'visibility': 'visible',
        'data': {
          'turn': turn,
          if (kind == 'assistant-step') ...{
            'status': 'running',
            'blocks': [
              {'kind': 'text', 'text': 'response $turn'},
            ],
          },
          'message': '401 secret-payload',
          'code': 'private-code',
        },
      },
    };
    nodes.apply({
      'cursor': {'epoch': 'a', 'version': 1},
      'snapshot': {
        'order': ['old'],
        'nodes': [row('old', 'turn-error', 1)],
        'flow': [],
      },
    });
    var version = 1;
    void update(DshJson next) {
      nodes.apply({
        'cursor': {'epoch': 'a', 'version': ++version},
        'changes': [
          {
            'version': version,
            'removed': [],
            'upserts': [next],
          },
        ],
      });
    }

    for (var n = 0; n < 100; n++) {
      update(row('live', 'assistant-step', n + 2));
    }
    expect(calls, isEmpty);
    for (var n = 0; n < 100; n++) {
      update(row('err$n', 'turn-error', n + 2));
    }
    AppDiagnostics.record(
      'framework',
      AppDiagnostics.reason(StateError('secret-payload')),
    );
    expect(calls, [
      {'stage': 'reply', 'code': 'auth'},
      {'stage': 'framework', 'code': 'state'},
    ]);
  });
}
