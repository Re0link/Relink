import 'dart:convert';
import 'package:flutter/services.dart' show SystemChannels;

import 'package:flutter/rendering.dart' show RenderProxyBox, PaintingContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/model_key_card.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/voice_output.dart';

import 'credential_input_checks.dart';

const secret = 'test-key-not-for-history';

const platform = <String, Object>{
  'kind': 'image',
  'provider': 'plugin:studio:test:image',
  'label': 'Cloud',
  'baseURL': 'https://studio.invalid/v1',
  'model': 'demo',
  'platformRevision': 'live',
};

class _Host implements DshRemote {
  int reads = 0, voiceReads = 0, writes = 0;
  int discoveries = 0;
  @override
  Future<List<Map<String, Object?>>> discoverModels(
    Map<String, Object?> draft,
  ) async {
    discoveries++;
    expect(draft['apiKey'], secret);
    expect(draft['baseURL'], 'https://studio.invalid/v1');
    return [
      {'id': 'demo-image'},
      {'id': 'demo-image'},
      {'id': 'bad model'},
    ];
  }

  bool stale = false;
  String? ref, voiceKey, storedKey, removed;
  @override
  Future<Map<String, Object?>> mediaCatalog() async {
    reads++;
    return {
      'platforms': [
        {...platform, if (stale) 'baseURL': 'https://changed.invalid'},
      ],
      for (final kind in ['image', 'video'])
        '${kind}Profiles': [
          {
            'id': '$kind.item',
            'label': 'Cloud',
            'revision': stale ? 'new' : 'v1',
            'provider': 'openai-compatible',
            'pending': true,
            'baseURL': 'https://studio.invalid/v1',
          },
        ],
    };
  }

  void save(String kind, Map<String, Object?> item) {
    if (item['provider'] == platform['provider']) {
      expect(item, {...platform, 'apiKey': secret});
      writes++;
      return;
    }
    if (item['id'] == null) {
      expect(item, {
        'direct': true,
        'provider': 'openai-compatible',
        'label': 'Cloud',
        'baseURL': 'https://studio.invalid/v1',
        'apiKey': secret,
      });
      writes++;
      return;
    }
    expect(item['id'], '$kind.item');
    expect(item['revision'], 'v1');
    expect(item['apiKey'], secret);
    writes++;
  }

  @override
  Future<void> saveImageProfile(Map<String, Object?> profile) async =>
      save('image', profile);
  @override
  Future<void> saveVideoProfile(Map<String, Object?> profile) async =>
      save('video', profile);
  @override
  Future<void> putCredential(String id, String value) async {
    storedKey = value;
    ref = id;
    writes++;
  }

  @override
  Future<void> removeCredential(String id) async {
    removed = id;
    ref = null;
  }

  @override
  Future<Map<String, Object?>> draftVoices(
    Map<String, Object> profile,
    String apiKey, {
    String? cursor,
  }) async {
    voiceKey = apiKey;
    voiceReads++;
    return {
      'controls': [],
      'voices': [
        {'id': 'first', 'name': '第一音色'},
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Measure extends SingleChildRenderObjectWidget {
  const _Measure({required super.child});
  @override
  _Counter createRenderObject(BuildContext context) => _Counter();
}

class _Counter extends RenderProxyBox {
  int layouts = 0, paints = 0;
  @override
  void performLayout() {
    layouts++;
    super.performLayout();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    paints++;
    super.paint(context, offset);
  }
}

Map<String, Object> message(String kind) => {
  'type': 'model-key',
  'id': 'abc123abc123',
  'title': 'Cloud',
  'kind': kind,
  if (kind == 'direct') ...{
    'kind': 'image',
    'direct': true,
    'provider': 'openai-compatible',
  } else if (kind == 'legacy') ...{
    'kind': 'image',
    'direct': true,
    'provider': 'openai-compatible',
    'baseURL': 'https://studio.invalid/v1',
    'model': 'gpt-image-1',
  } else if (kind == 'plugin') ...{
    'kind': 'image',
    'provider': platform['provider']!,
    'model': 'demo',
    'baseURL': platform['baseURL']!,
  } else if (kind == 'voice' || kind == 'chat') ...{
    'provider': kind == 'voice' ? 'elevenlabs' : 'openai-completions',
    'baseURL': 'https://studio.invalid/v1',
    'model': 'example',
  } else ...{
    'provider': 'openai-compatible',
    'profileId': '$kind.item',
    'revision': 'v1',
  },
};

Future<RichMessage> mount(
  WidgetTester tester,
  _Host remote,
  String kind, {
  VoiceOutput? output,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(375, 812);
  addTearDown(tester.view.reset);
  final row = RichMessage.read(message(kind))!;
  expect(row.toJson(), message(kind));
  expect(row.answerText, 'Cloud');
  expect(row.isAnswerCard, true);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              child: _Measure(
                child: ModelKeyCard(
                  message: row,
                  remote: remote,
                  output: output,
                  style: const TextStyle(),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  expect(remote.reads, 0);
  await tester.tap(find.text('填写密钥'));
  await tester.pumpAndSettle();
  return row;
}

Future<void> submit(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField), secret);
  await tester.pump();
  final add = find.text('添加');
  await tester.ensureVisible(add);
  await tester.pumpAndSettle();
  final submit = tester
      .widget<FilledButton>(find.byType(FilledButton))
      .onPressed!;
  submit();
  submit();
  await tester.pumpAndSettle();
}

void main() {
  test('model card rejects unsafe addresses and never serializes secrets', () {
    final sized = {
      ...message('direct'),
      'model': 'demo',
      'size': '832x1216',
      'steps': 28,
      'baseURL': 'https://studio.invalid/v1',
    };
    expect(RichMessage.read(sized)!.toJson(), sized);
    expect(RichMessage.read({...sized, 'steps': 201}), isNull);
    expect(RichMessage.read({...sized, 'profileId': 'image.item'}), isNull);
    for (final url in [
      'http://studio.invalid',
      'https://name@other.invalid',
      'https://studio.invalid/?token=bad',
      'https://studio.invalid/#key',
    ]) {
      expect(RichMessage.read({...message('chat'), 'baseURL': url}), isNull);
      expect(RichMessage.read({...message('direct'), 'baseURL': url}), isNull);
    }
    expect(
      RichMessage.read({...message('chat'), 'apiKey': secret})!.toJson(),
      message('chat'),
    );
    expect(
      RichMessage.read({...message('video'), 'profileId': 'image.item'}),
      isNull,
    );
  });

  testWidgets('credential sheet pastes into a masked ordinary text field', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var reads = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.hasStrings') return {'value': true};
      if (call.method == 'Clipboard.getData') {
        reads++;
        return {'text': secret};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final host = _Host();
    await mount(tester, host, 'image');
    final field = find.byType(TextField);
    final local = MaterialLocalizations.of(tester.element(field));
    await tester.longPress(field);
    await tester.pumpAndSettle();
    expect(reads, 0);
    await tester.tap(find.text(local.pasteButtonLabel));
    await tester.pumpAndSettle();
    expect(reads, 1);
    expectOrdinaryKeyInput(tester, field, secret);
    await tester.longPress(field);
    await tester.pumpAndSettle();
    expect(find.text(local.copyButtonLabel), findsNothing);
    expect(find.text(local.cutButtonLabel), findsNothing);
    expect(host.writes, 0);
  });

  for (final height in [690.0, 880.0]) {
    testWidgets(
      'credential sheet holds position across IME frames at $height',
      (tester) async {
        final host = _Host();
        await mount(tester, host, 'plugin');
        tester.view.physicalSize = Size(375, height);
        await tester.pumpAndSettle();
        final sheet = find.byType(BottomSheet);
        final field = find.byType(TextField);
        final top = tester.getTopLeft(sheet).dy;
        await tester.enterText(field, secret);
        final state = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        state.widget.controller.selection = const TextSelection.collapsed(
          offset: 4,
        );
        await tester.pumpAndSettle();
        final fieldWidget = tester.widget<TextField>(field);
        for (final bottom in [
          90.0,
          180.0,
          270.0,
          350.0,
          270.0,
          180.0,
          90.0,
          0.0,
        ]) {
          tester.view.viewInsets = FakeViewPadding(bottom: bottom);
          await tester.pump();
          expect(tester.getTopLeft(sheet).dy, top);
          expect(tester.widget<TextField>(field), same(fieldWidget));
          expect(state.widget.focusNode.hasFocus, isTrue);
          expect(state.widget.controller.selection.baseOffset, 4);
          expect(state.widget.controller.text, secret);
          if (bottom == 350) {
            await tester.pumpAndSettle();
            expect(
              tester.getBottomLeft(field).dy,
              lessThanOrEqualTo(height - bottom),
            );
            await tester.ensureVisible(find.text('添加'));
            await tester.pumpAndSettle();
            expect(
              tester.getBottomLeft(find.text('添加')).dy,
              lessThanOrEqualTo(height - bottom),
            );
          }
        }
        expect(host.reads, 1);
        expect(host.writes, 0);
      },
    );
  }

  testWidgets('old third-party card ignores its suggested model', (
    tester,
  ) async {
    final host = _Host();
    await mount(tester, host, 'legacy');
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('studio.invalid'), findsOneWidget);
    expect(find.text('读取模型'), findsNothing);
    expect(find.text('gpt-image-1'), findsNothing);
    await tester.enterText(find.byType(TextField), secret);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(host.discoveries, 0);
    expect(host.writes, 1);
  });

  testWidgets('direct key card saves only the key without model discovery', (
    tester,
  ) async {
    final host = _Host();
    final row = await mount(tester, host, 'direct');
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    expect(find.text('读取模型'), findsNothing);
    expect(find.text('模型 ID'), findsNothing);
    Future<void> press(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tester.enterText(fields.at(1), secret);
    await tester.pumpAndSettle();
    await press('添加');
    expect(find.text('请输入有效的 HTTPS 接口地址'), findsOneWidget);
    await tester.enterText(fields.first, 'https://studio.invalid/v1');
    await tester.pumpAndSettle();
    final counter = tester.renderObject<_Counter>(find.byType(_Measure));
    final before = (counter.layouts, counter.paints);
    final button = tester.widget(find.byType(FilledButton));
    for (int i = 0; i < 20; i++) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(text: 'https://studio.invalid/v1$i'),
      );
      await tester.pump();
    }
    expect((counter.layouts, counter.paints), before);
    expect(tester.widget(find.byType(FilledButton)), same(button));
    await tester.enterText(fields.first, 'https://studio.invalid/v1');
    await tester.pumpAndSettle();
    expect(host.discoveries, 0);
    expect(host.reads, 0);
    await press('添加');
    expect(host.writes, 1);
    expect(host.discoveries, 0);
    expect(find.text('已添加'), findsOneWidget);
    expect(row.toJson(), message('direct'));
  });

  for (final kind in ['image', 'video']) {
    testWidgets('$kind key only reads on tap and edits stay local', (
      tester,
    ) async {
      final host = _Host();
      final row = await mount(tester, host, kind);
      expect(find.text('详细了解'), findsNothing);
      expect(find.text('studio.invalid'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), 'a');
      await tester.pumpAndSettle();
      expectOrdinaryKeyInput(tester, find.byType(TextField), 'a');
      final counter = tester.renderObject<_Counter>(find.byType(_Measure));
      final before = (counter.layouts, counter.paints);
      final button = tester.widget(find.byType(FilledButton));
      final label = tester.widget(find.text('填写密钥'));
      tester.testTextInput.log.clear();
      for (int i = 0; i < 20; i++) {
        tester.testTextInput.enterText('a$i');
        await tester.pump();
      }
      expect(
        tester.testTextInput.log.where(
          (call) =>
              call.method == 'TextInput.setClient' ||
              call.method == 'TextInput.updateConfig',
        ),
        isEmpty,
      );
      expect(tester.widget(find.byType(FilledButton)), same(button));
      expect(tester.widget(find.text('填写密钥')), same(label));
      expect((counter.layouts, counter.paints), before);
      expect(host.reads, 1);
      expect(host.writes, 0);
      await submit(tester);
      expect(find.text('已添加'), findsOneWidget);
      expect(host.writes, 1);
      expect(host.reads, 1);
      expect(jsonEncode(row.toJson()), isNot(contains(secret)));
    });
  }

  testWidgets(
    'installed platform uses live revision and rejects changed endpoint',
    (tester) async {
      final host = _Host()..stale = true;
      await mount(tester, host, 'plugin');
      expect(find.byType(TextField), findsNothing);
      expect(host.writes, 0);
      host.stale = false;
      await tester.tap(find.text('填写密钥'));
      await tester.pumpAndSettle();
      expect(host.reads, 2);
      expect(find.text('studio.invalid'), findsOneWidget);
      await submit(tester);
      expect(host.writes, 1);
      expect(find.text('已添加'), findsOneWidget);
    },
  );

  testWidgets('cancel clears field and stale reference cannot be submitted', (
    tester,
  ) async {
    final host = _Host();
    await mount(tester, host, 'image');
    await tester.enterText(find.byType(TextField), secret);
    await tester.pump();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    host.stale = true;
    await tester.tap(find.text('填写密钥'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(host.writes, 0);
    expect(host.reads, 2);
  });
  for (final fail in [false, true]) {
    testWidgets('voice preserves default and rolls back on failure $fail', (
      tester,
    ) async {
      final host = _Host();
      final old = VoiceOutputProfile(
        name: '原有',
        protocol: VoiceProtocol.openai,
        base: 'https://other.invalid',
        model: 'tts',
        voice: 'alloy',
      );
      String? saved;
      final output = VoiceOutput(VoiceOutputSettings([old], old.id).encoded, (
        value,
      ) async {
        saved = value;
        if (fail) throw Exception(secret);
      });
      addTearDown(output.dispose);
      await mount(tester, host, 'voice', output: output);
      await submit(tester);
      expect(host.voiceReads, 1);
      expect(host.voiceKey, secret);
      expect(host.storedKey, secret);
      expect(saved!, isNot(contains(secret)));
      expect(host.writes, 1);
      final result = output.settings.value;
      expect(result.defaultId, old.id);
      if (fail) {
        expect(host.ref, isNull);
        expect(host.removed, startsWith('RELINK_VOICE_'));
        expect(result.profiles.length, 1);
        expect(find.textContaining('添加失败'), findsOneWidget);
      } else {
        expect(result.profiles.last.credential, host.ref);
        expect(result.profiles.last.voice, 'first');
        expect(result.profiles.length, 2);
      }
    });
  }
}
