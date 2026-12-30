import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:relink/relink_dialog.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/composer.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/plugins.dart';
import 'package:relink/voice_input.dart';
import 'package:relink/chat.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _VoiceStore extends PreviewStore {
  const _VoiceStore();
  @override
  bool get canDictate => true;
}

class _VoiceChat extends ChatState {
  _VoiceChat() : super(const _VoiceStore(), localDshEnabled: true);
  _VoiceChat.call() : super(const _VoiceStore());
  @override
  final _SpeechHost localDshConnection = _SpeechHost();
}

class _SpeechHost implements DshRemote {
  VoiceStatus status = (phase: 'unprepared', bytes: 0, total: 0);
  int downloads = 0, reads = 0;
  final preferences = <String, Object?>{
    'defaultProvider': 'sensevoice-local',
    'language': 'zh',
  };
  @override
  Future<Map<String, Object?>> describeSettings() async => {
    'namespaces': [
      <String, Object?>{
        'ns': 'speech-to-text',
        'revision': 1,
        'value': preferences,
      },
    ],
  };
  @override
  Future<Map<String, Object?>> speechCatalog() async => {
    'providers': [
      {
        'id': 'sensevoice-local',
        'languages': ['zh', 'auto'],
      },
      {
        'id': 'deepseek-asr',
        'languages': ['auto'],
      },
    ],
  };
  @override
  Future<Map<String, Object?>> mutateSettings(
    String namespace,
    int revision,
    List<Map<String, Object?>> operations,
  ) async {
    expect(namespace, 'speech-to-text');
    for (final op in operations) {
      preferences[(op['path'] as List).single as String] = op['value'];
    }
    return {'revision': 2, 'value': preferences};
  }

  final recordings = <String>[];
  @override
  Future<VoiceStatus> voiceStatus() async {
    reads++;
    return status;
  }

  @override
  Future<void> prepareVoice() async {
    downloads++;
    status = (phase: 'downloading', bytes: 24000000, total: 239233841);
  }

  @override
  Future<void> cancelVoicePreparation() async {
    status = (phase: 'cancelled', bytes: 0, total: 0);
  }

  @override
  Future<String> transcribeVoice(String audio) async {
    recordings.add(audio);
    if (audio == 'noise') return '';
    return '语音';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  testWidgets(
    'voice plugin observes an existing download and stops polling on exit',
    (tester) async {
      final chat = _VoiceChat();
      addTearDown(chat.dispose);
      final host = chat.localDshConnection;
      host.status = (phase: 'downloading', bytes: 3000000, total: 239233841);
      await tester.pumpWidget(MaterialApp(home: PluginsPage(chat: chat)));
      await tester.pump();
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      expect(host.reads, 0);
      await tester.tap(find.text('语音输入'));
      await tester.pumpAndSettle();
      expect(host.reads, 1);
      expect(find.textContaining('3.0 MB'), findsOneWidget);
      expect(host.downloads, 0);
      await tester.pump(const Duration(milliseconds: 750));
      expect(host.reads, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      expect(host.reads, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'speech settings switch provider and reset unsupported language without downloading',
    (tester) async {
      final chat = _VoiceChat();
      addTearDown(chat.dispose);
      final host = chat.localDshConnection;
      await tester.pumpWidget(MaterialApp(home: PluginsPage(chat: chat)));
      await tester.pumpAndSettle();
      for (final label in [
        '更多',
        '语音输入',
        'SenseVoice · 本机识别',
        'DeepSeek · 云端识别',
        '保存',
      ]) {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }
      expect(host.preferences, {
        'defaultProvider': 'deepseek-asr',
        'language': 'auto',
      });
      expect(host.downloads, 0);
    },
  );

  test('hold notifies only on threshold crossings and release', () {
    final hold = VoiceHold(const Offset(120, 750));
    final changes = <bool>[];
    hold.addListener(() => changes.add(hold.cancelling));
    for (var i = 0; i < 120; i++) {
      hold.move(Offset(120, 750.0 - i));
    }
    hold.move(const Offset(120, 750));
    hold.release();
    hold.release();
    expect(changes, [true, false, false]);
    hold.dispose();
  });

  testWidgets(
    'call sends speech once and keeps capture across display changes',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      late MockStreamHandlerEventSink events;
      late int id;
      late Completer<String?> wave;
      bool isCall = false;
      final operations = <String>[];
      messenger.setMockStreamHandler(
        voiceEvents,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            events = sink;
          },
          onCancel: (_) {},
        ),
      );
      messenger.setMockMethodCallHandler(voiceChannel, (call) async {
        operations.add(call.method);
        switch (call.method) {
          case 'available':
            return true;
          case 'start':
            isCall = call.arguments['call'] == true;
            id = call.arguments['id'] as int;
            wave = Completer<String?>();
            return wave.future;
          case 'stop':
            wave.complete('hello');
          case 'cancel':
            wave.complete(null);
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(voiceChannel, null);
        messenger.setMockStreamHandler(voiceEvents, null);
      });
      final chat = _VoiceChat.call();
      addTearDown(chat.dispose);
      chat.localDshConnection.status = (phase: 'ready', bytes: 1, total: 1);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(380, 812);
      addTearDown(tester.view.reset);
      final draft = TextEditingController();
      final focus = FocusNode();
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ChatPage(
              chat: chat,
              draft: draft,
              focus: focus,
              startCall: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2200));
      expect(find.bySemanticsLabel('语音输入'), findsNothing);
      expect(operations.last, 'start');
      expect(isCall, isTrue);
      wave.complete('noise');
      await tester.pump();
      await tester.pump();
      expect(find.text('聆听中'), findsOneWidget);
      expect(find.textContaining('没听清'), findsNothing);
      expect(chat.current, isNull);
      expect(operations.where((op) => op == 'start'), hasLength(2));
      void level(double value) =>
          events.success({'id': id, 'type': 'level', 'value': value});
      events.success({'id': id, 'type': 'speech', 'value': true});
      await tester.pump();
      await tester.pump();
      expect(find.text('正在听你说…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 420));
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayout = debugPrintLayouts;
      final oldLog = debugPrint;
      final disc = tester.renderObject(
        find.byKey(const ValueKey('living-portrait-disc')),
      );
      final editor = tester.renderObject(find.byType(EditableText));
      int builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (_, _) => builds++;
      debugOnProfilePaint = (object) {
        if (object == disc || object == editor) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out') == true) layouts++;
      };
      try {
        for (var i = 0; i < 30; i++) {
          level(.04);
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayout;
        debugPrint = oldLog;
      }
      expect([builds, layouts, paints], [0, 0, 0]);
      expect(operations.last, 'start');
      wave.complete('hello');
      await tester.pump(const Duration(seconds: 1));
      expect(chat.localDshConnection.recordings, ['noise', 'hello']);
      expect(operations.last, 'start');
      expect(
        chat.current!.messages.where((message) => message.user).single.text,
        '语音',
      );
      await tester.pump(const Duration(seconds: 6));
      expect(operations.last, 'start');
      expect(find.text('语音'), findsOneWidget);
      expect(chat.current!.messages.last.user, isFalse);
      final before = List.of(operations);
      await tester.tap(find.bySemanticsLabel('全屏通话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(operations, before);
      await tester.tap(find.bySemanticsLabel('静音'));
      await tester.pump();
      expect(operations.last, 'cancel');
      await tester.tap(find.bySemanticsLabel('取消静音'));
      await tester.pump();
      expect(operations.last, 'start');
      expect(
        operations.where((op) => op == 'start').length,
        before.where((op) => op == 'start').length + 1,
      );
      await tester.tap(find.bySemanticsLabel('挂断'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(operations.last, 'cancel');
      expect(chat.localDshConnection.recordings, ['noise', 'hello']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('voice pill centers actions and restores only an open keyboard', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const keyboard = MethodChannel('app.rp.preview/keyboard');
    messenger.setMockMethodCallHandler(keyboard, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(keyboard, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final chat = _VoiceChat();
    chat.localDshConnection.status = (phase: 'ready', bytes: 1, total: 1);
    final focus = FocusNode();
    final draft = TextEditingController();
    addTearDown(chat.dispose);
    addTearDown(focus.dispose);
    addTearDown(draft.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Composer(
              draft: draft,
              focus: focus,
              chat: chat,
              generatingHere: false,
              busy: false,
              availableTextHeight: 300,
              onAttach: () {},
            ),
          ),
        ),
      ),
    );
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    final panel = find.byKey(const ValueKey('composer-input'));
    final before = tester.getRect(panel);
    await tester.tap(find.bySemanticsLabel('语音输入'));
    await tester.pumpAndSettle();
    final bounds = tester.getRect(panel);
    final left = tester.getCenter(find.bySemanticsLabel('添加附件'));
    final right = tester.getCenter(find.bySemanticsLabel('切换到键盘'));
    expect(bounds, before);
    expect(bounds.height, 52);
    expect(left, bounds.centerLeft + const Offset(24, 0));
    expect(right, bounds.centerRight - const Offset(24, 0));
    expect(tester.getCenter(find.text('按住说话')), bounds.center);
    await tester.tap(find.bySemanticsLabel('切换到键盘'));
    await tester.pumpAndSettle();
    final input = tester.testTextInput;
    expect(input.log.where((c) => c.method == 'TextInput.show'), isEmpty);
    expect(focus.hasFocus, isFalse);

    final field = find.byType(TextField);
    await tester.showKeyboard(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    input.hide();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    input.log.clear();
    expect(focus.hasFocus, isTrue);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.bySemanticsLabel('语音输入'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('切换到键盘'));
      await tester.pumpAndSettle();
      expect(tester.getRect(panel), before);
    }
    expect(input.log.where((c) => c.method == 'TextInput.show'), isEmpty);
    expect(input.isVisible, isFalse);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(input.isVisible, isTrue);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('语音输入'));
    await tester.pumpAndSettle();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(input.isVisible, isFalse);
    await tester.tap(find.bySemanticsLabel('切换到键盘'));
    await tester.pumpAndSettle();
    expect(input.isVisible, isTrue);
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editor),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hold sends once, cancels without a draft change and times out', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const keyboard = MethodChannel('app.rp.preview/keyboard');
    messenger.setMockMethodCallHandler(keyboard, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(keyboard, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final calls = <String>[];
    Completer<String?>? recognition;
    late MockStreamHandlerEventSink events;
    late int session;
    messenger.setMockMethodCallHandler(voiceChannel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'available':
          return true;
        case 'start':
          session = call.arguments['id'] as int;
          recognition = Completer<String?>();
          return recognition!.future;
        case 'stop':
          recognition!.complete('encoded-wave');
        case 'cancel':
          if (recognition?.isCompleted == false) recognition!.complete(null);
      }
      return null;
    });
    messenger.setMockStreamHandler(
      voiceEvents,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
        onCancel: (_) {},
      ),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(voiceChannel, null);
      messenger.setMockStreamHandler(voiceEvents, null);
    });
    final chat = _VoiceChat();
    final host = chat.localDshConnection;
    final draft = TextEditingController(text: '  　   ')
      ..selection = const TextSelection(baseOffset: 2, extentOffset: 4);
    final focus = FocusNode();
    final sent = <String>[];
    addTearDown(chat.dispose);
    addTearDown(draft.dispose);
    addTearDown(focus.dispose);
    const timeline = ValueKey('timeline');
    const composer = ValueKey('composer-paint');
    const surface = ValueKey('voice-composite');
    await tester.pumpWidget(
      RepaintBoundary(
        key: surface,
        child: MaterialApp(
          theme: ThemeData(scaffoldBackgroundColor: Colors.white),
          home: Scaffold(
            body: Column(
              children: [
                const Expanded(
                  child: RepaintBoundary(
                    key: timeline,
                    child: SizedBox.expand(),
                  ),
                ),
                RepaintBoundary(
                  key: composer,
                  child: Composer(
                    draft: draft,
                    focus: focus,
                    chat: chat,
                    generatingHere: false,
                    busy: false,
                    availableTextHeight: 300,
                    onSend: (text) {
                      sent.add(text);
                      return true;
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final mic = find.bySemanticsLabel('语音输入');
    final speak = find.text('按住说话');
    final keyboardAction = find.bySemanticsLabel('切换到键盘');
    final draftSelection = draft.selection;
    final editor = tester.state<EditableTextState>(find.byType(EditableText));

    Future<TestGesture> hold() async {
      final gesture = await tester.startGesture(tester.getCenter(speak));
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump();
      await tester.pump();
      expect(calls, isNotEmpty);
      expect(calls.last, 'start');
      return gesture;
    }

    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(host.reads, 1);
    expect(find.textContaining('241 MB'), findsOneWidget);
    expect(find.byType(RelinkDialog), findsOneWidget);
    expect(
      tester.getSize(find.widgetWithText(TextButton, '稍后')),
      tester.getSize(find.widgetWithText(TextButton, '下载')),
    );
    expect(host.downloads, 0);
    expect(calls, isEmpty);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(host.downloads, 0);
    await tester.longPress(mic);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    expect(host.downloads, 1);
    expect(find.textContaining('24.0 MB'), findsOneWidget);
    final progress = tester.widget(find.byType(RelinkDialog));
    final readsBeforePolling = host.reads;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pump();
      expect(tester.widget(find.byType(RelinkDialog)), same(progress));
    }
    expect(host.reads, readsBeforePolling + 3);
    await tester.tap(find.text('取消下载'));
    await tester.pumpAndSettle();
    expect(host.status.phase, 'cancelled');
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    host.status = (phase: 'standby', bytes: 0, total: 0);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(speak.hitTestable(), findsOneWidget);
    expect(mic, findsNothing);
    expect(host.recordings, isEmpty);
    await tester.tap(keyboardAction);
    await tester.pumpAndSettle();
    expect(mic.hitTestable(), findsOneWidget);
    expect(focus.hasFocus, isFalse);
    final readyReads = host.reads;
    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(host.reads, readyReads + 1);
    expect(speak.hitTestable(), findsOneWidget);
    expect(focus.hasFocus, isFalse);
    expect(draft.selection, draftSelection);
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, isEmpty);
    expect(host.recordings, isEmpty);
    expect(host.downloads, 2);
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editor),
    );
    final first = await hold();
    expect(host.reads, readyReads + 2);
    events.success({'id': session, 'type': 'level', 'value': .4});
    await tester.pump();
    expect(find.text('松手发送，上滑取消'), findsOneWidget);
    expect(find.byTooltip('取消'), findsNothing);
    expect(find.byTooltip('完成'), findsNothing);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 46));
    }
    final arc = tester.renderObject(find.byKey(const ValueKey('voice-arc')));
    final wave = tester.renderObject(find.byKey(const ValueKey('voice-wave')));
    final timelineLayer = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(timeline, skipOffstage: false),
    );
    final composerLayer = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(composer, skipOffstage: false),
    );
    int paints(RenderRepaintBoundary layer) =>
        layer.debugSymmetricPaintCount + layer.debugAsymmetricPaintCount;
    final before = (paints(timelineLayer), paints(composerLayer));
    final original = debugOnRebuildDirtyWidget;
    final reads = host.reads;
    final originalPaint = debugOnProfilePaint;
    final originalLayout = debugPrintLayouts;
    final originalPrint = debugPrint;
    var layouts = 0, arcPaints = 0, wavePaints = 0;
    debugOnProfilePaint = (render) {
      originalPaint?.call(render);
      if (identical(render, arc)) arcPaints++;
      if (identical(render, wave)) wavePaints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('Laying out') == true) {
        layouts++;
      } else {
        originalPrint(message, wrapWidth: wrapWidth);
      }
    };
    var editorOrComposerBuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      original?.call(element, builtOnce);
      if (element.widget is Composer || element.widget is EditableText) {
        editorOrComposerBuilds++;
      }
    };
    try {
      for (var i = 0; i < 20; i++) {
        events.success({
          'id': session,
          'type': 'level',
          'value': i.isEven ? .4 : .8,
        });
        await tester.pump(const Duration(milliseconds: 46));
      }
    } finally {
      debugOnRebuildDirtyWidget = original;
      debugOnProfilePaint = originalPaint;
      debugPrintLayouts = originalLayout;
      debugPrint = originalPrint;
    }
    expect((layouts, arcPaints, wavePaints), (0, 0, 20));
    expect(host.reads, reads);
    expect(editorOrComposerBuilds, 0);
    expect((paints(timelineLayer), paints(composerLayer)), before);
    await tester.pump(const Duration(milliseconds: 16));
    final painted = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(surface),
    );
    final samples = (await tester.runAsync(() async {
      final image = await painted.toImage();
      try {
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int red(int x, int y) => pixels.getUint8((y * image.width + x) * 4);
        return (red(195, 606), red(12, 606), red(195, 820), red(12, 820));
      } finally {
        image.dispose();
      }
    }))!;
    expect(samples.$2 - samples.$1, greaterThan(15));
    expect(samples.$3, lessThan(114));
    expect((samples.$3 - samples.$4).abs(), lessThan(5));
    expect(draft.text, '  　   ');
    await first.up();
    await tester.pump();
    await tester.pump();
    expect(calls, ['available', 'start', 'stop']);
    expect(draft.text, '  　   ');
    expect(sent, ['语音']);
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editor),
    );
    final second = await hold();
    await second.moveBy(const Offset(0, -90));
    await tester.pump();
    expect(find.text('松开取消'), findsOneWidget);
    await second.up();
    await tester.pump();
    await tester.pump();
    expect(calls.sublist(3), ['available', 'start', 'cancel']);
    expect(draft.text, '  　   ');
    expect(sent, ['语音']);

    final third = await hold();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    await third.up();
    expect(calls.sublist(6), ['available', 'start', 'cancel']);
    expect(find.byTooltip('完成'), findsNothing);

    final timedOut = await hold();
    await tester.pump(const Duration(seconds: 8));
    await tester.pump();
    expect(find.text('正在开启麦克风…'), findsNothing);
    expect(find.text('麦克风未启动，请重试'), findsOneWidget);
    expect(calls.sublist(9), ['available', 'start', 'cancel']);
    await timedOut.up();
    expect(sent, ['语音']);
    final early = await hold();
    recognition!.complete('提前返回');
    await tester.pump();
    expect(sent, ['语音']);
    await early.moveBy(const Offset(0, -90));
    await tester.pump();
    await early.up();
    await tester.pump();
    await tester.pump();
    expect(sent, ['语音']);
    final restored = await hold();
    events.success({'id': session, 'type': 'ready'});
    await restored.moveBy(const Offset(0, -100));
    await tester.pump();
    expect(find.text('松开取消'), findsOneWidget);
    await restored.moveBy(const Offset(0, 95));
    await tester.pump();
    expect(find.text('松手发送，上滑取消'), findsOneWidget);
    await restored.up();
    await tester.pump();
    await tester.pump();
    expect(sent, ['语音', '语音']);
    expect(host.recordings, ['encoded-wave', 'encoded-wave']);
    expect(host.downloads, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
