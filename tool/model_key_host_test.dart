import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_model_picker.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/dsh_models.dart';
import 'package:relink/model_key_card.dart';
import 'package:relink/model_providers.dart';
import 'package:relink/rich_message.dart';

class _Loopback extends HttpOverrides {}

void main() {
  testWidgets(
    'chat credential card adds a selectable model to the live Host picker',
    (tester) async {
      late DshRemote host;
      late String session;
      late Process server;
      late Directory home;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 840);
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        home = await Directory.systemTemp.createTemp('relink-key-');
        server = await Process.start(
          'node',
          [File('dsh/local-host.mjs').absolute.path],
          workingDirectory: home.path,
          environment: {
            for (final name in [
              'DSH_HOME',
              'CODEX_HOME',
              'CLAUDE_CONFIG_DIR',
              'HOME',
              'USERPROFILE',
            ])
              name: home.path,
          },
        );
        server.stderr.drain<void>();
        server.stdin.writeln('invite');
        final line = await server.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .firstWhere((line) => line.startsWith('RELINK_DSH_INVITE '))
            .timeout(const Duration(seconds: 25));
        host = await HttpOverrides.runWithHttpOverrides(
          () => DshRemote.connect(Uri.parse(line.substring(18))),
          _Loopback(),
        );
        session = await host.createSession(
          roleId: 'key-test',
          agentPreset: 'relink-chat',
        );
      });
      addTearDown(() async {
        await server.stdin.close();
        await server.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            server.kill();
            return -1;
          },
        );
        await home.delete(recursive: true);
      });
      Future<void> until(Finder finder) async {
        for (int i = 0; i < 160; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 60));
          if (finder.evaluate().isNotEmpty) return;
        }
        fail(
          'Missing $finder. Visible: ${tester.widgetList<Text>(find.byType(Text)).map((e) => e.data).take(18).toList()}',
        );
      }

      final message = RichMessage.read({
        'type': 'model-key',
        'id': 'test1234abcd',
        'kind': 'chat',
        'provider': 'openai-completions',
        'title': 'Test Cloud',
        'baseURL': 'https://chat.invalid/v1',
        'model': 'relink-test-v1',
      })!;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final before = await tester.runAsync(
        () => container.read(chatModelCatalogProvider(host).future),
      );
      final link = LayerLink();
      final target = GlobalKey();
      DshModelSelection? picked;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    ModelKeyCard(
                      message: message,
                      remote: host,
                      output: null,
                      style: const TextStyle(),
                    ),
                    const Spacer(),
                    CompositedTransformTarget(
                      key: target,
                      link: link,
                      child: TextButton(
                        onPressed: () => showChatModelPicker(
                          (
                            context: target.currentContext!,
                            target: target.currentContext!,
                            link: link,
                            keyboard: null,
                          ),
                          host,
                          container.read(chatModelCatalogProvider(host).future),
                          null,
                          (value) async {
                            try {
                              await host.selectSessionModel(session, value);
                            } catch (e) {
                              fail('Host selection failed: $e');
                            }
                            picked = value;
                          },
                          reloadCatalog: () =>
                              readFreshChatModelCatalog(container, host),
                        ),
                        child: const Text('选择模型'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('填写密钥'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'offline-test-value');
      await tester.pump();
      await tester.ensureVisible(find.text('添加'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加'));
      await until(find.text('已添加'));
      await tester.pumpAndSettle();
      ChatModelCatalog? loaded;
      unawaited(ChatModelCatalog.load(host).then((value) => loaded = value));
      for (int i = 0; i < 150 && loaded == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      final after = loaded;
      expect(after!.defaultModel, before!.defaultModel);
      final route = after.byRoute.keys.singleWhere(
        (r) => r.$2 == 'relink-test-v1',
      );
      await tester.tap(find.text('选择模型'));
      await until(find.text('模型'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('模型'));
      await until(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'relink-test-v1');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate((w) => w is Text && w.data == 'relink-test-v1'),
      );
      for (int i = 0; i < 100 && picked == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
      if (picked == null)
        fail(
          tester
              .widgetList<Text>(find.byType(Text))
              .map((e) => e.data)
              .toString(),
        );
      expect(picked, (provider: route.$1, model: route.$2, effort: null));
      await tester.pumpAndSettle();
      Future<void> checkRemoval() async {
        Future<DshModels> reload() => DshModels.load(
          host,
          catalog: host.modelCatalog(),
          settings: host.describeSettings(),
        );
        final settings = await reload();
        final deep = settings.providers.singleWhere(
          (p) => p.id == 'deepseek-official',
        );
        expectSync(deep.keyConfigured, isFalse);
        await settings.saveProvider(
          provider: deep,
          revision: settings.namespaces[deep.namespace]!['revision'] as int,
          changes: {'baseURL': 'https://example.invalid/v1'},
          key: 'mock-local-key',
          commitRevision: (_) {},
        );
        await settings.savePreferences(
          deep.id,
          settings.namespaces[DshModels.preferencesNamespace]!['revision']
              as int,
          name: '测试配置',
          createdAt: 10,
        );
        final configured = await reload();
        final removable = configured.providers.singleWhere(
          (p) => p.id == deep.id,
        );
        expectSync(removable.name, '测试配置');
        expectSync(removable.removable, isTrue);
        await configured.remove(
          removable,
          configured.namespaces[deep.namespace]!['revision'] as int,
        );
        final cleared = await reload();
        final restored = cleared.providers.singleWhere((p) => p.id == deep.id);
        expectSync(restored.keyConfigured, isFalse);
        expectSync(restored.removable, isFalse);
        expectSync(restored.name, deep.name);
        expectSync(restored.settings?['baseURL'], deep.settings?['baseURL']);
        final custom = cleared.providers.singleWhere((p) => p.id == route.$1);
        expectSync(custom.keyConfigured, isTrue);
        expectSync(custom.removable, isTrue);
        await cleared.saveProvider(
          provider: custom,
          revision: cleared.namespaces[custom.namespace]!['revision'] as int,
          changes: {
            'models': [
              {'id': route.$2},
              {'id': 'relink-test-v2'},
            ],
          },
          key: '',
          commitRevision: (_) {},
        );
        await cleared.savePreferences(
          custom.id,
          cleared.namespaces[DshModels.preferencesNamespace]!['revision']
              as int,
          selectedModel: 'relink-test-v2',
        );
        final switched = await reload();
        final updated = switched.providers.singleWhere(
          (p) => p.id == custom.id,
        );
        expectSync(updated.selectedModel, 'relink-test-v2');
        expectSync(switched.catalog['default'], cleared.catalog['default']);
        await switched.remove(
          updated,
          switched.namespaces[updated.namespace]!['revision'] as int,
        );
        expectSync(
          (await reload()).providers.any(
            (p) => p.id == route.$1 && p.configured,
          ),
          isFalse,
        );
        expectSync(
          (await host.describeCredentials([custom.keyRef]))[custom.keyRef],
          containsPair('configured', false),
        );
      }

      var finished = false;
      final removal = checkRemoval().whenComplete(() => finished = true);
      for (var i = 0; i < 250 && !finished; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(finished, isTrue);
      await removal;
      host.close();
    },
  );
}
