import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:relink/chat_state.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/dsh_models.dart';
import 'package:relink/settings.dart';
import 'package:relink/controls.dart' show RpIcon;

class _Chat extends ChatState {
  _Chat(this.dshConnection) : super(const PreviewStore());
  @override
  final _Host dshConnection;
}

class _Host implements DshRemote {
  int settingsReads = 0, catalogReads = 0, revision = 4;
  bool writable = true, conflict = false;
  final value = <String, Object?>{'model': 'automatic'};
  Object automatic = 'primary';
  ModelJson get doc => {
    'ns': 'auxiliary-model',
    'revision': revision,
    'value': {...value},
  };

  @override
  Future<ModelJson> describeSettings() async {
    settingsReads++;
    return {
      'writable': writable,
      'namespaces': [doc],
    };
  }

  @override
  Future<ModelJson> modelCatalog() async {
    catalogReads++;
    return {
      'default': {'provider': 'ds', 'model': 'flash'},
      'auxiliaryAutomatic': automatic,
      'groups': [
        <String, Object?>{
          'id': 'ds',
          'name': 'DeepSeek 账号',
          'models': [
            <String, Object?>{
              'id': 'flash',
              'name': 'Flash',
              'reasoning': {
                'efforts': [
                  for (final id in ['off', 'low', 'high', 'max'])
                    {'id': id, 'name': id.toUpperCase()},
                ],
              },
            },
          ],
        },
        <String, Object?>{
          'id': 'custom',
          'name': '自定义服务',
          'models': [
            <String, Object?>{'id': 'plain', 'name': '普通模型'},
          ],
        },
      ],
    };
  }

  @override
  Future<ModelJson> mutateSettings(
    String ns,
    int expected,
    List<ModelJson> ops,
  ) async {
    expect(ns, 'auxiliary-model');
    expect(expected, revision);
    expect(writable, isTrue);
    if (conflict) throw const DshRemoteError('settings/conflict', '');
    for (final op in ops) {
      final key = (op['path'] as List).single as String;
      if (op['op'] == 'unset') {
        value.remove(key);
      } else {
        value[key] = op['value'];
      }
    }
    revision++;
    return doc;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final mode in ['auto', 'readonly', 'conflict']) {
    testWidgets('auxiliary settings $mode use the DSH catalog and revision', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 780);
      addTearDown(t.view.reset);
      final host = _Host();
      final chat = _Chat(host);
      addTearDown(chat.dispose);
      if (mode == 'readonly') {
        host.writable = false;
        host.value['model'] = {'provider': 'removed', 'model': 'old'};
      }
      if (mode == 'conflict') {
        host.conflict = true;
        host.automatic = {'provider': 'custom', 'model': 'plain'};
      }
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: SettingsPage(chat: chat, version: 'test'),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(host.catalogReads, 0);
      expect(
        find.byWidgetPredicate(
          (w) => w is RpIcon && w.name == 'settings_auxiliary',
        ),
        findsOneWidget,
      );
      Future<void> tap(String text) async {
        await t.tap(find.text(text).last);
        await t.pumpAndSettle();
      }

      await tap('辅助模型');
      expect(host.catalogReads, 1);
      if (mode == 'readonly') {
        expect(find.text('不可用 · old'), findsOneWidget);
        expect(
          t.widget<ListTile>(find.byType(ListTile).first).enabled,
          isFalse,
        );
        return;
      }
      expect(find.text('自动'), findsOneWidget);
      expect(find.text('默认'), findsOneWidget);
      if (mode == 'conflict') {
        expect(t.widget<ListTile>(find.byType(ListTile).last).enabled, isFalse);
        await tap('默认辅助模型');
        await tap('Flash');
        expect(host.settingsReads, 2);
        expect(host.revision, 4);
        expect(find.text('自动'), findsOneWidget);
        await t.pump(const Duration(seconds: 4));
        return;
      }
      await tap('推理等级');
      for (final level in ['OFF', 'LOW', 'HIGH', 'MAX']) {
        expect(find.text(level), findsOneWidget);
      }
      await tap('HIGH');
      expect(host.value['reasoningEffort'], 'high');
      await tap('推理等级');
      await tap('默认');
      expect(host.value.containsKey('reasoningEffort'), isFalse);
      await tap('推理等级');
      await tap('LOW');
      await tap('默认辅助模型');
      expect(find.text('DeepSeek 账号'), findsOneWidget);
      await tap('普通模型');
      expect(host.value, {
        'model': {'provider': 'custom', 'model': 'plain'},
      });
      expect(find.text('普通模型 · 自定义服务'), findsOneWidget);
      expect(t.widget<ListTile>(find.byType(ListTile).last).enabled, isFalse);
      await tap('默认辅助模型');
      await tap('普通模型');
      expect(host.revision, 8);
      await tap('默认辅助模型');
      await tap('自动');
      expect(host.value, {'model': 'automatic'});
      expect(host.settingsReads, 1);
      expect(host.catalogReads, 1);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap('辅助模型');
      expect(find.text('自动'), findsOneWidget);
      expect(host.settingsReads, 2);
    });
  }
}
