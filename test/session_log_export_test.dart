import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:relink/dsh_remote.dart';

void main() {
  test(
    'session log streams one authenticated ZIP and cleans up after save or cancel',
    () async {
      final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => host.close(force: true));
      final calls = <String>[];
      final footer = [80, 75, 5, 6, ...List.filled(18, 0)];
      final payload = List.filled(128 * 1024, 1);
      host.listen((request) async {
        final out = request.response;
        if (request.uri.path == '/connect') {
          out.statusCode = HttpStatus.seeOther;
          out.cookies.add(Cookie('test', 'owner'));
        } else {
          expect(request.method, 'GET');
          expect(request.uri.path, '/api/session.export');
          expect(request.cookies.single.value, 'owner');
          expect(request.uri.queryParameters['includeDescendants'], 'true');
          final id = request.uri.queryParameters['sessionId']!;
          calls.add(id);
          out.headers.contentType = ContentType('application', 'zip');
          switch (id) {
            case 'missing':
              out.statusCode = 404;
            case 'login':
              out.headers.contentType = ContentType.html;
              out.write('Sign in');
            case 'redirect':
              out.statusCode = 302;
              out.headers.set('location', '/not-an-export');
            default:
              out.add(payload);
              await out.flush();
              if (id != 'truncated') out.add(footer);
          }
        }
        await out.close();
      });
      final remote = await DshRemote.connect(
        Uri.parse('http://127.0.0.1:${host.port}/connect'),
      );
      addTearDown(remote.close);
      expect(calls, isEmpty);
      for (final action in ['save', 'cancel', 'error']) {
        late File source;
        final result = remote.exportSessionLog('a/b&$action', (file) async {
          source = file;
          expect(file.uri.pathSegments.last, 'dsh-session-a_b_$action.zip');
          final bytes = await file.readAsBytes();
          expect(bytes.length, payload.length + footer.length);
          expect(bytes.skip(payload.length), footer);
          if (action == 'error') throw const FileSystemException();
          return action == 'save';
        });
        if (action == 'error') {
          await expectLater(result, throwsA(isA<FileSystemException>()));
        } else {
          expect(await result, action == 'save');
        }
        expect(await source.parent.exists(), isFalse);
      }
      for (final id in ['missing', 'login', 'truncated', 'redirect']) {
        await expectLater(
          remote.exportSessionLog(id, (_) => fail('Unexpected file picker')),
          throwsA(
            id == 'missing' ? isA<DshRemoteError>() : isA<FormatException>(),
          ),
        );
      }
      expect(calls, [
        'a/b&save',
        'a/b&cancel',
        'a/b&error',
        'missing',
        'login',
        'truncated',
        'redirect',
      ]);
    },
  );
}
