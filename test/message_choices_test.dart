import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:relink/workspace_location.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/message_frame.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/message_choices.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/role_photo.dart';
import 'package:relink/voice_output.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Map<String, Object> card(String kind, List<String> options) => {
  'id': '123456789abc',
  'type': 'choices',
  'title': '你想做什么？',
  'kind': kind,
  'options': options,
};

class _Remote implements DshRemote {
  int resolves = 0, catalogs = 0;
  @override
  Future<Object?> resolveRichMessage(
    String sessionId,
    String requestId,
    String id,
  ) async {
    resolves++;
    return card('reply', ['一起散步', '读一本书']);
  }

  @override
  Future<Map<String, Object?>> listAccountVoices(
    Map<String, Object> profile, {
    String? cursor,
  }) async {
    catalogs++;
    return {
      'voices': [
        {'id': 'voice-a', 'name': '晚风'},
        {'id': 'voice-b', 'name': '清晨'},
      ],
      'controls': [],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  int reads = 0;
  @override
  Future<String?> getApplicationSupportPath() async {
    reads++;
    return path;
  }
}

class _Chat extends ChatState {
  bool local = false;
  @override
  bool canReadLocalHistory(String? origin) => local;

  _Chat() : super(const PreviewStore());
  final sent = <String>[];
  final saved = <ChatRole>[];
  RolePhoto? avatar, background;
  @override
  String get activeRole => '小测';
  @override
  ChatRole? savedRole(String name) => ChatRole(name, '', voiceOutput: provider);
  String provider = '';
  @override
  bool send(String text, {bool Function()? hasDraft}) {
    sent.add(text);
    return true;
  }

  @override
  Future<String?> saveRole(
    ChatRole draft, {
    String? previousName,
    RolePhoto? photo,
    RolePhoto? cover,
    Future<Uint8List?>? portraitPreview,
    bool removeCover = false,
    bool preserveDescription = false,
  }) async {
    saved.add(draft);
    avatar = photo;
    background = cover;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  test(
    'generated media settles once before choices, without a marker or extra RPC',
    () async {
      final remote = _Remote();
      final data = {
        'requestId': 'r',
        'items': [
          for (final (i, kind, ext) in [
            (1, 'image', 'png'),
            (2, 'video', 'mp4'),
            (3, 'speech', 'wav'),
          ])
            {
              ...card(kind, ['${'$i' * 32}.$ext']),
              'id': '$i' * 12,
              'type': 'media',
            },
          {
            ...card('image', ['../bad.png']),
            'type': 'media',
          },
          {
            ...card('reply', ['甲', '乙']),
            'type': 'media',
          },
        ],
      };
      expect(generatedChatMedia(data, 'other'), isEmpty);
      final generated = generatedChatMedia(data, 'r');
      expect(generated.length, 3);
      final row = DshChatRow({
        'node': <String, Object?>{
          'kind': 'assistant-step',
          'key': 'step',
          'visibility': 'visible',
          'data': <String, Object?>{
            'turn': 7,
            'status': 'settled',
            'blocks': [
              <String, Object?>{
                'kind': 'text',
                'text':
                    '给你看\n\n【富消息:111111111111】\n\n【富消息:111111111111】\n\n【富消息:123456789abc】',
              },
            ],
          },
        },
      });
      final messages = await assistantCardReply(
        remote,
        'room',
        'r',
        row,
        'reply',
        publications: generated,
      );
      final saved = decodeConversations(
        encodeConversations([
          Conversation(
            'room',
            '小测',
            messages!,
            dshSession: 'room',
            dshOrigin: 'host',
          ),
        ]),
      ).single.messages;
      final rich = saved.map((m) => m.richMessage).nonNulls;
      expect(rich.map((r) => r.choices!.kind), [
        ChoiceKind.image,
        ChoiceKind.video,
        ChoiceKind.speech,
        ChoiceKind.reply,
      ]);
      expect(rich.where((r) => r.isMedia).length, 3);
      expect(rich.any((r) => r.isTemplate), isFalse);
      expect(remote.resolves, 1);
    },
  );

  testWidgets('portrait and landscape photos align with the bubble edge', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('relink-photo-');
    final previous = PathProviderPlatform.instance;
    final paths = _Paths(root.path);
    PathProviderPlatform.instance = paths;
    final chat = _Chat()..local = true;
    addTearDown(() {
      PathProviderPlatform.instance = previous;
      chat.dispose();
      root.deleteSync(recursive: true);
    });
    for (final (letter, w, h) in [('a', 512, 1024), ('b', 512, 384)]) {
      final id = '${letter * 32}.png';
      final bytes = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawPaint(Paint()..color = Colors.blue);
        final picture = recorder.endRecording();
        final image = await picture.toImage(w, h);
        final result = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        return result!.buffer.asUint8List();
      });
      File('${root.path}/resources-chat/$id')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!);
      final message = RichMessage.read({
        ...card('image', [id]),
        'type': 'media',
      })!;
      Widget view() => MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: SizedBox(
              width: 340,
              child: Column(
                children: [
                  for (final part in [0, 1, 2])
                    MessageFrame(
                      display: const ChatDisplay(),
                      role: previewRole,
                      user: false,
                      flatBody: part == 1,
                      useBubbleWidth: part == 1,
                      body: part == 1
                          ? ChoiceCard(
                              key: ValueKey(id),
                              message: message,
                              chat: chat,
                              remote: null,
                              role: '小测',
                            )
                          : const SizedBox(width: double.infinity, height: 12),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(view());
      for (int i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (tester
            .widgetList<RawImage>(find.byType(RawImage))
            .any((w) => w.image != null))
          break;
      }
      final photo = find.byType(RawImage);
      final pixels = tester.widget<RawImage>(photo).image!;
      final box = tester.getRect(photo);
      final fit = applyBoxFit(
        BoxFit.contain,
        Size(pixels.width.toDouble(), pixels.height.toDouble()),
        box.size,
      );
      final painted = tester
          .widget<RawImage>(photo)
          .alignment
          .resolve(TextDirection.ltr)
          .inscribe(fit.destination, box);
      final bubbles = find.byKey(const ValueKey('message-bubble-content'));
      expect(painted.left, tester.getRect(bubbles.first).left);
      expect(painted.left, tester.getRect(bubbles.last).left);
      expect(
        painted.right,
        lessThanOrEqualTo(tester.getRect(bubbles.first).right),
      );
      expect(painted.width / painted.height, closeTo(w / h, .001));
      expect(painted, box);
      final thumb = tester.widget<Image>(find.byType(Image));
      for (var i = 0; i < 20; i++) {
        await tester.pumpWidget(view());
      }
      expect(tester.widget<Image>(find.byType(Image)), same(thumb));
    }
    expect(paths.reads, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('native media renders offline and only taps play or send', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('relink-inline-');
    final previous = PathProviderPlatform.instance;
    final paths = _Paths(root.path);
    PathProviderPlatform.instance = paths;
    final chat = _Chat()..local = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    const audio = MethodChannel('app.rp.preview/voice_output');
    var posters = 0, plays = 0;
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final ref = 'e' * 32;
    final files = Directory('${root.path}/resources-chat')..createSync();
    File('${files.path}/$ref.png').writeAsBytesSync(png);
    File(
      '${files.path}/$ref.wav',
    ).writeAsBytesSync(utf8.encode('RIFF0000WAVE'));
    messenger.setMockMethodCallHandler(workspaceChannel, (call) async {
      expect(call.method, 'resourceThumbnail');
      posters++;
      return {'bytes': png};
    });
    messenger.setMockMethodCallHandler(audio, (call) async {
      if (call.method == 'play') plays++;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(workspaceChannel, null);
      messenger.setMockMethodCallHandler(audio, null);
      PathProviderPlatform.instance = previous;
      chat.dispose();
      root.deleteSync(recursive: true);
    });
    Widget view(String kind, List<String> ids, {bool select = false}) {
      final data = {
        ...card(kind, ids),
        'id': 'EEEEEEEEEEEE',
        if (!select) 'type': 'media',
        if (select) 'replies': ['选左边', '选右边'],
      };
      final message = RichMessage.read(data)!;
      expect(message.toJson(), data);
      return MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 244,
            child: ChoiceCard(
              key: ValueKey((kind, select)),
              message: message,
              chat: chat,
              remote: null,
              role: '小测',
            ),
          ),
        ),
      );
    }

    Future<void> until(bool Function() ready) async {
      for (int i = 0; i < 120; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        if (ready()) return;
      }
      fail('media did not settle');
    }

    await tester.pumpWidget(view('image', ['$ref.png']));
    await until(
      () => tester
          .widgetList<RawImage>(find.byType(RawImage))
          .any((w) => w.image != null),
    );
    expect(find.text('你想做什么？'), findsNothing);
    expect(tester.getSize(find.byType(Image)).width, 244);
    await tester.pumpWidget(view('video', ['$ref.mp4']));
    await until(() => posters == 1);
    for (var i = 0; i < 20; i++) {
      await tester.pumpWidget(view('video', ['$ref.mp4']));
    }
    expect(posters, 1);
    expect(paths.reads, 2);
    await tester.pumpWidget(
      view('speech', ['$ref.wav', '$ref.mp3'], select: true),
    );
    await tester.pumpAndSettle();
    expect(plays, 0);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded).first);
    await until(() => plays == 1);
    await until(() => find.byIcon(Icons.stop_rounded).evaluate().isEmpty);
    expect(chat.sent, isEmpty);
    await tester.tap(find.text('选左边'));
    await tester.pumpAndSettle();
    expect(chat.sent, ['选左边']);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      view('speech', ['$ref.wav', '$ref.mp3'], select: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('✓ 选左边'), findsOneWidget);
    expect(plays, 1);
    expect(chat.sent, ['选左边']);
    await tester.pumpWidget(const SizedBox());
  });
  for (final cover in [false, true]) {
    final label = cover ? '封面' : '头像';
    testWidgets('crop $label can cancel, confirm and reopen once', (
      tester,
    ) async {
      final root = Directory.systemTemp.createTempSync('relink-crop-');
      final previous = PathProviderPlatform.instance;
      final paths = _Paths(root.path);
      PathProviderPlatform.instance = paths;
      final chat = _Chat()..local = true;
      addTearDown(() {
        PathProviderPlatform.instance = previous;
        chat.dispose();
        root.deleteSync(recursive: true);
      });
      final id = (cover ? 'a' : 'b') * 32;
      File('${root.path}/resources-chat/$id.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
          ),
        );
      final message = RichMessage.read({
        ...card(cover ? 'cover' : 'avatar', ['$id.png']),
        'id': id.substring(0, 12),
      })!;
      Widget view() => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: ChoiceCard(
              message: message,
              chat: chat,
              remote: null,
              role: '小测',
            ),
          ),
        ),
      );
      Future<void> until(bool Function() ready) async {
        for (int i = 0; i < 150; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (ready()) return;
        }
        fail('crop did not finish');
      }

      await tester.pumpWidget(view());
      await until(
        () => tester
            .widgetList<RawImage>(find.byType(RawImage))
            .any((w) => w.image != null),
      );
      await tester.tap(find.bySemanticsLabel('图片 1'));
      await tester.pump();
      for (final save in [false, true]) {
        await tester.tap(find.text('裁剪并设为角色$label'));
        final button = find.widgetWithText(TextButton, '保存');
        await until(
          () =>
              button.evaluate().isNotEmpty &&
              tester.widget<TextButton>(button).onPressed != null,
        );
        await tester.pumpAndSettle();
        expect(find.text('裁剪$label'), findsOneWidget);
        if (!save) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(chat.saved, isEmpty);
        } else {
          await tester.tap(button);
          await until(() => chat.saved.isNotEmpty);
          await tester.pumpAndSettle();
        }
      }
      expect(chat.saved.single.name, '小测');
      expect(cover ? chat.avatar : chat.background, isNull);
      final cropped = base64Decode(
        (cover ? chat.background : chat.avatar)!.encoded,
      );
      expect(cropped.buffer.asByteData().getUint32(20), cover ? 768 : 512);
      expect(paths.reads, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view());
      await tester.pumpAndSettle();
      expect(find.text('已设为角色$label'), findsOneWidget);
      expect(chat.saved.length, 1);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('local pictures reopen before host startup and reuse paths', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('relink-card-');
    final previous = PathProviderPlatform.instance;
    final paths = _Paths(root.path);
    PathProviderPlatform.instance = paths;
    final chat = _Chat()..local = true;
    addTearDown(() {
      PathProviderPlatform.instance = previous;
      chat.dispose();
      root.deleteSync(recursive: true);
    });
    final a = 'a' * 32, b = 'b' * 32;
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final archived = File('${root.path}/resources-chat/$a.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    final original = File('${root.path}/resources/media-$b/$b.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    final raw = card('image', ['$a.png', '$b.png']);
    final host = _Remote(); // has no media endpoint
    Widget view({DshRemote? remote}) => MaterialApp(
      home: Scaffold(
        body: ChoiceCard(
          message: RichMessage.read(raw)!,
          chat: chat,
          remote: remote,
          role: '小测',
        ),
      ),
    );
    Future<void> load() async {
      for (int i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (tester
                .widgetList<RawImage>(find.byType(RawImage))
                .where((w) => w.image != null)
                .length ==
            2)
          return;
      }
      fail('images did not decode');
    }

    await tester.pumpWidget(view());
    await load();
    final providers = tester
        .widgetList<Image>(find.byType(Image))
        .map(
          (w) =>
              ((w.image as ResizeImage).imageProvider as FileImage).file.path,
        );
    expect(providers, [archived.path, original.path]);
    final firstImage = tester.widget<Image>(find.byType(Image).first);
    for (int i = 0; i < 20; i++) {
      await tester.pumpWidget(view(remote: host));
    }
    expect(tester.widget<Image>(find.byType(Image).first), same(firstImage));
    await tester.tap(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).image, isA<FileImage>());
    expect(paths.reads, 1);
    await tester.pumpWidget(const SizedBox());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await tester.pumpWidget(view());
    await load();
    expect(paths.reads, 2);
    await tester.pumpWidget(const SizedBox());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    archived.deleteSync();
    await tester.pumpWidget(view(remote: host));
    final retry = find.text('图片加载失败，点此重试');
    for (int i = 0; i < 100 && retry.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(retry, findsOneWidget);
    archived.writeAsBytesSync(bytes);
    await tester.tap(retry);
    await tester.pump();
    await load();
    expect(paths.reads, 4);
    await tester.pumpWidget(const SizedBox());
    chat.local = false;
    await tester.pumpWidget(view());
    expect(find.text('连接后可查看'), findsOneWidget);
    expect(paths.reads, 4);
    await tester.pumpWidget(const SizedBox());
  });

  test('only typed safe choices survive rich message decoding', () {
    final ref = 'a' * 32;
    for (final bad in [
      card('reply', ['only']),
      card('reply', ['a', 'a']),
      card('avatar', ['../a.png']),
      card('cover', ['$ref.mp4']),
      card('speech', ['$ref.png']),
      card('video', ['https://example.org']),
      card('video', ['$ref.png']),
      card('video', ['$ref.webm.exe']),
      card('voice', ['fake']),
      card('run', ['id']),
    ]) {
      expect(RichMessage.read(bad), isNull);
    }
    for (final ext in ['mp4', 'webm', 'mov', 'm4v', 'mkv']) {
      final raw = card('video', ['$ref.$ext']);
      expect(RichMessage.read(raw)!.toJson(), raw);
    }
    for (final entry in {
      'avatar': ['$ref.jpg'],
      'cover': ['$ref.png'],
      'image': ['$ref.png', '$ref.webp', '$ref.gif', '$ref.heic'],
      'speech': ['$ref.wav', '$ref.mp3'],
      'voice': <String>[],
    }.entries) {
      final raw = card(entry.key, entry.value);
      expect(RichMessage.read(raw)!.toJson(), raw);
    }
  });
  testWidgets(
    'settled markers resolve once, repeated builds and reopen never resend',
    (tester) async {
      final chat = _Chat();
      final remote = _Remote();
      final row = DshChatRow({
        'node': <String, Object?>{
          'kind': 'assistant-step',
          'key': 'step',
          'visibility': 'visible',
          'data': <String, Object?>{
            'turn': 7,
            'status': 'settled',
            'blocks': [
              <String, Object?>{
                'kind': 'text',
                'text': '前文\n\n【富消息:123456789abc】\n\n【富消息:123456789abc】',
              },
            ],
          },
        },
      });
      final messages = await assistantCardReply(
        remote,
        'room',
        'r1',
        row,
        'message',
      );
      final saved = decodeConversations(
        encodeConversations([
          Conversation(
            'room',
            '小测',
            messages!,
            dshSession: 'room',
            dshOrigin: 'host',
          ),
        ]),
      ).single.messages;
      final message = saved
          .where((m) => m.richMessage != null)
          .single
          .richMessage!;
      Widget view() => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 248,
            child: ChoiceCard(
              message: message,
              chat: chat,
              role: '小测',
              remote: remote,
            ),
          ),
        ),
      );
      for (int i = 0; i < 20; i++) {
        await tester.pumpWidget(view());
      }
      await tester.pumpAndSettle();
      expect(remote.resolves, 1);
      expect(chat.sent, isEmpty);
      final outlines = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.foregroundPainter is ReplyOutline,
      );
      expect(outlines, findsNWidgets(2));
      expect(tester.getSize(outlines.first).width, 248);
      expect(
        tester.getTopLeft(outlines.last).dy,
        greaterThan(tester.getBottomLeft(outlines.first).dy),
      );
      await tester.tap(find.text('一起散步'));
      await tester.tap(find.text('读一本书'));
      await tester.pumpAndSettle();
      expect(chat.sent, ['一起散步']);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view());
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(chat.sent, ['一起散步']);
      expect(remote.resolves, 1);
      await tester.pumpWidget(const SizedBox());
      chat.dispose();
    },
  );
  testWidgets('voice choices load on demand and commit only on confirmation', (
    tester,
  ) async {
    final chat = _Chat();
    final remote = _Remote();
    final profile = VoiceOutputProfile(
      name: 'test',
      protocol: VoiceProtocol.elevenlabs,
      base: '',
      model: 'eleven_v3',
      voice: '',
    );
    chat.provider = profile.id;
    chat.voiceOutput.settings.value = VoiceOutputSettings([
      profile,
    ], profile.id);
    final message = RichMessage.read({
      ...card('voice', []),
      'id': '987654321abc',
    })!;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: ChoiceCard(
            message: message,
            chat: chat,
            role: '小测',
            remote: remote,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(remote.catalogs, 0);
    await tester.tap(find.text('试听并选择声音'));
    await tester.pumpAndSettle();
    expect(remote.catalogs, 1);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(remote.catalogs, 1);
    await tester.tap(find.text('晚风').last);
    await tester.pumpAndSettle();
    expect(chat.saved, isEmpty);
    await tester.tap(find.text('使用这个声音').last);
    await tester.pumpAndSettle();
    expect(chat.saved.single.accountVoice?.id, 'voice-a');
    expect(find.text('已选 · 晚风'), findsOneWidget);
    expect(chat.sent, isEmpty);
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
  });
}
