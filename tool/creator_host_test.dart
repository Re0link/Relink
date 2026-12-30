import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/creator_review.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_models.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/model_settings.dart';
import 'package:relink/provider_editor.dart';

class _Local extends ChatState {
  _Local(this.dshConnection) : super(const PreviewStore());
  @override
  final DshRemote dshConnection;
}

class _Loopback extends HttpOverrides {}

void main() {
  testWidgets(
    'installed creator bundle works in Flutter Models and normal chat',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 890);
      addTearDown(tester.view.reset);
      late Process fixture;
      late Uri url;
      late String work;
      late String pending;
      final installed = Completer<void>();
      late DshRemote host;
      final errors = StringBuffer();
      await tester.runAsync(() async {
        fixture = await Process.start('node', [
          'dsh/memory-host-test.mjs',
          '--flutter-model-page',
        ]);
        final invitation = Completer<Uri>();
        fixture.stderr.transform(utf8.decoder).listen(errors.write);
        fixture.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
              (line) {
                if (line.startsWith('MODEL_PAGE ')) {
                  final data = jsonDecode(line.substring(11));
                  work = data['session'] as String;
                  invitation.complete(Uri.parse(data['url'] as String));
                }
                if (line == 'PLUGIN_INSTALLED') installed.complete();
              },
              onDone: () {
                if (!invitation.isCompleted)
                  invitation.completeError(StateError(errors.toString()));
              },
            );
        url = await invitation.future.timeout(const Duration(seconds: 60));
        host = await HttpOverrides.runWithHttpOverrides(() async {
          final remote = await DshRemote.connect(url);
          final before = await remote.readChat(
            work,
            null,
            waitForChange: false,
          );
          pending = (before['review'] as DshJson)['id'] as String;
          remote.close();
          return DshRemote.connect(url);
        }, _Loopback());
      });
      Future<void> until(Finder item) async {
        for (var i = 0; i < 200; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 60));
          if (item.evaluate().isNotEmpty) return;
        }
        fail(
          'Model page did not reach $item. Visible text: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).take(18).toList()}',
        );
      }

      Future<void> tap(Finder item) async {
        await until(item);
        await tester.ensureVisible(item.first);
        await tester.pumpAndSettle();
        await tester.tap(item.first);
        await tester.pump();
      }

      final chat = _Local(host);
      final session = DshChat(host, work);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: CreatorReview(session: session)),
          ),
        );
        HttpOverrides.runWithHttpOverrides(() => session.start(), _Loopback());
        await tap(find.text('查看权限请求'));
        expect(session.review.value?['id'], pending);
        await tap(find.text('允许一次'));
        for (int i = 0; i < 300 && !installed.isCompleted; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }
        expect(installed.isCompleted, isTrue, reason: errors.toString());
        expect(session.review.value, isNull);
        await tester.pumpWidget(const SizedBox());
        session.dispose();
        await tester.runAsync(
          () => HttpOverrides.runWithHttpOverrides(
            () => host.reconnect(url),
            _Loopback(),
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: ModelSettingsPage(chat, onLobbyDrawer: () {}),
              ),
            ),
          ),
        );
        await until(find.text('离线像素'));
        await tap(find.text('离线对话'));
        await tester.pumpAndSettle();
        final inputs = find.descendant(
          of: find.byType(ProviderEditor),
          matching: find.byType(TextField),
        );
        await tester.enterText(inputs.first, '故事助手');
        await tester.enterText(inputs.at(2), 'chat-test');
        await tap(find.widgetWithText(TextButton, '保存'));
        await until(find.text('离线像素'));
        await until(find.text('故事助手'));
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(
          () => HttpOverrides.runWithHttpOverrides(() async {
            await host.reconnect(url);
            final models = await DshModels.load(
              host,
              catalog: host.modelCatalog(),
              settings: host.describeSettings(),
            );
            final account = models.providers.singleWhere(
              (p) => p.namespace == DshModels.pluginNamespace,
            );
            expect(account.name, '故事助手');
            expect(account.keyConfigured, isTrue);
            final model = models.catalogFor(account.id).single;
            expect(model['id'], 'story-v1');
            final session = await host.createSession(
              roleId: 'reader',
              agentPreset: 'relink-chat',
            );
            await host.sendChat(
              session,
              '讲个故事',
              requestId: 'story-from-flutter',
              roleContext: const {
                'id': 'reader',
                'name': '小雨',
                'description': '读者',
              },
              modelSelection: (
                provider: account.id,
                model: 'story-v1',
                effort: null,
              ),
            );
            for (var i = 0; i < 100; i++) {
              final packet = await host.readChat(
                session,
                null,
                waitForChange: false,
              );
              if (jsonEncode(packet['snapshot']).contains('离线回复-4242')) {
                fixture.stdin.writeln('saved');
                return;
              }
              await Future<void>.delayed(const Duration(milliseconds: 40));
            }
            fail('The configured plugin did not answer');
          }, _Loopback()),
        );
      } finally {
        host.close();
        chat.dispose();
        await tester.runAsync(() async {
          await fixture.stdin.close();
          final code = await fixture.exitCode.timeout(
            const Duration(seconds: 60),
          );
          expect(code, 0, reason: errors.toString());
        });
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
