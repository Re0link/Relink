import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as videos;
import 'package:relink/chat_attachment.dart';
import 'package:relink/portrait_files.dart';
import 'package:relink/resource_store.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/companion_chrome.dart';
import 'package:relink/composer_attachments.dart';
import 'package:relink/image_preview.dart';
import 'package:relink/controls.dart' show pageRoute;

void main() {
  test('video attachments, library and portraits agree on containers', () {
    final id = 'a' * 32;
    for (final ext in ['mp4', 'webm', 'mov', 'm4v', 'mkv']) {
      final name = 'clip.${ext.toUpperCase()}';
      expect(ChatAttachment.picked(name, Uint8List(0)).video, isTrue);
      expect(ResourceType.of(name), ResourceType.video);
      expect(isPortraitVideo(name), isTrue);
      expect(portraitClipExtensions, contains(ext));
      expect(portraitResourceId.hasMatch('$id.$ext'), isTrue);
    }
    expect(portraitResourceId.hasMatch('../$id.mov'), isFalse);
    expect(isPortraitVideo('clip.mov.exe'), isFalse);
    final saved = ChatAttachment.saved({'name': 'clip', 'mediaType': 'video/webm'});
    expect(saved.image, isFalse);
    expect(saved.video, isTrue);
  });

  testWidgets(
    'photo opens from the tapped thumbnail without sliding either page',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final image = (await t.runAsync(() => createTestImage(width: 100, height: 150)))!;
      addTearDown(image.dispose);
      var builds = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                pageRoute<void>(
                  context,
                  (page) => Scaffold(
                    body: Padding(
                      padding: const EdgeInsets.only(top: 108, left: 24),
                      child: Builder(
                        builder: (tile) => GestureDetector(
                          onTap: () => openMediaPreview(tile, [
                            PreviewMedia.resolved(
                              'photo.png',
                              () => Future.value(File('unused')),
                              picture: (_) {
                                builds++;
                                return RawImage(
                                  image: image,
                                  fit: BoxFit.contain,
                                );
                              },
                            ),
                          ], thumbnail: tile),
                          child: RawImage(
                            image: image,
                            width: 80,
                            height: 120,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('进入聊天'),
            ),
          ),
        ),
      );
      await t.tap(find.text('进入聊天'));
      await t.pumpAndSettle();
      final source = find.byType(RawImage);
      final start = t.getRect(source);
      const target = Rect.fromLTWH(0, 129.5, 390, 585);
      final flight = find.byKey(const ValueKey('fullscreen-media-transition'));
      await t.tap(source);
      await t.pump();
      await t.pump();
      void check(double tValue) {
        expect(t.getTopLeft(flight), Offset.zero);
        expect(t.getRect(find.byType(RawImage).first), start);
        final end = Rect.lerp(
          start,
          target,
          Curves.easeOutCubic.transform(tValue),
        );
        expect(flight, paints..drawImageRect(destination: end));
      }

      check(0);
      for (var i = 1; i <= 10; i++) {
        await t.pump(const Duration(milliseconds: 13));
      }
      check(.5);
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      check(.5);
      await t.pumpAndSettle();
      expect(builds, 1);
      expect(t.getRect(source), start);
    },
  );
  test(
    'picker fixes mislabeled captures once without converting image bytes',
    () {
      for (final (name, type, signature, expected) in [
        ('抓图.png', 'image/png', [255, 216, 255, 224], 'jpg'),
        ('抓图.jpg', 'image/jpeg', [137, 80, 78, 71, 13, 10, 26, 10], 'png'),
        ('抓图.png', 'image/png', [71, 73, 70, 56, 57, 97], 'gif'),
        (
          '抓图.jpg',
          'image/jpeg',
          [82, 73, 70, 70, 0, 0, 0, 0, 87, 69, 66, 80],
          'webp',
        ),
      ]) {
        final data = Uint8List.fromList(signature);
        final file = ChatAttachment.picked(name, data, mediaType: type);
        expect(file.name, '抓图.$expected');
        expect(
          file.mediaType,
          expected == 'jpg' ? 'image/jpeg' : 'image/$expected',
        );
        expect(file.bytes, same(data));
        expect(ChatAttachment.picked('文件', data).mediaType, isNull);
      }
      final failure = DshRemoteError.fromJson({
        'code': 'session/attachment-invalid',
        'message': 'private',
        'details': {'reason': 'IMAGE_TYPE_MISMATCH'},
      });
      expect(failure.code, 'attachment/format');
      expect(failure.message, isNot(contains('private')));
    },
  );
  testWidgets(
    'sent images swipe from tapped index, lock when zoomed and save cached original',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final files = [
        ChatAttachment.saved({'name': 'first.png', 'mediaType': 'image/png'}),
        ChatAttachment.saved({'name': 'notes.txt'}),
        ChatAttachment.saved({'name': 'second.png', 'mediaType': 'image/png'}),
      ];
      final data = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      int reads = 0;
      final saves = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(companionPlatform, (call) async {
        if (call.method != 'exportResource') return null;
        saves.add(call.arguments['name'] as String);
        expect(call.arguments['mime'], 'image/png');
        expect(File(call.arguments['path'] as String).readAsBytesSync(), data);
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(companionPlatform, null),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MessageAttachments(
              files: files,
              loadImage: (file) async {
                reads++;
                return data;
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final thumb = t.element(find.byType(Image).first);
      await t.tap(find.byType(Image).last);
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel('第 2 项，共 2 项'), findsOneWidget);
      expect(find.byTooltip('分享'), findsNothing);
      final view = find.byType(InteractiveViewer);
      Future<void> toggle() async {
        await t.tap(view);
        await t.pump(const Duration(milliseconds: 75));
        await t.tap(view);
        await t.pumpAndSettle();
      }

      await toggle();
      expect(
        t
            .widget<InteractiveViewer>(view)
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        3,
      );
      await t.drag(view, const Offset(290, 0));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel('第 2 项，共 2 项'), findsOneWidget);
      await toggle();
      await t.drag(view, const Offset(290, 0));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel('第 1 项，共 2 项'), findsOneWidget);
      final mid = t.getCenter(view);
      final left = await t.startGesture(mid - const Offset(25, 0), pointer: 8);
      final right = await t.startGesture(mid + const Offset(25, 0), pointer: 9);
      for (var i = 0; i < 5; i++) {
        await left.moveBy(const Offset(-12, 0));
        await right.moveBy(const Offset(12, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await left.up();
      await right.up();
      await t.pumpAndSettle();
      expect(
        t
            .widget<InteractiveViewer>(view)
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        greaterThan(1.3),
      );
      expect(find.bySemanticsLabel('第 1 项，共 2 项'), findsOneWidget);
      await t.tap(find.byTooltip('下载'));
      await t.tap(find.byTooltip('下载'));
      for (int i = 0; i < 80 && find.text('图片已保存').evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(saves, ['first.png']);
      expect(reads, 2);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
      expect(t.element(find.byType(Image).first), same(thumb));
    },
  );

  testWidgets('video download keeps the original bytes, extension and MIME', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    const types = {
      'mp4': 'video/mp4',
      'webm': 'video/webm',
      'mov': 'video/quicktime',
      'mkv': 'video/x-matroska',
      'm4v': 'video/x-m4v',
    };
    final saved = <String, String>{};
    final data = Uint8List.fromList([1, 2, 3, 4]);
    messenger.setMockMethodCallHandler(companionPlatform, (call) async {
      if (call.method != 'exportResource') return null;
      saved[call.arguments['name'] as String] = call.arguments['mime'] as String;
      expect(File(call.arguments['path'] as String).readAsBytesSync(), data);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(companionPlatform, null));
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    final context = t.element(find.byType(Scaffold));
    for (final ext in types.keys) {
      final item = PreviewMedia.memory(
        ext == 'webm' ? 'clip' : 'clip.$ext',
        () async => data,
        mime: ext == 'webm' ? 'video/webm' : 'application/octet-stream',
        video: true,
      );
      expect(await t.runAsync(() => item.save(context)), isTrue);
    }
    expect(saved, {for (final e in types.entries) 'clip.${e.key}': e.value});
  });

  testWidgets(
    'video ticks leave page and controls alone and dispose offscreen player',
    (t) async {
      final previous = videos.VideoPlayerPlatform.instance;
      final platform = _Player();
      videos.VideoPlayerPlatform.instance = platform;
      addTearDown(() => videos.VideoPlayerPlatform.instance = previous);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openMediaPreview(context, [
                  PreviewMedia.file(File('video.webm'), video: true),
                  PreviewMedia.resolved(
                    'still.png',
                    () => Future.value(File('still.png')),
                    picture: (_) => const ColoredBox(color: Colors.blue),
                  ),
                ]),
                child: const Text('视频'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('视频'));
      await t.pumpAndSettle();
      final player = t.widget<VideoPlayer>(find.byType(VideoPlayer)).controller;
      expect(player.value.isPlaying, isTrue);
      expect(platform.creates, 1);
      final play = t.element(find.byTooltip('暂停'));
      final page = t.element(find.byType(PageView));
      final old = debugOnRebuildDirtyWidget;
      final render = t.renderObject(find.byType(PageView));
      final name = '${render.toStringShort()} ';
      final originalPrint = debugPrint;
      final originalLayout = debugPrintLayouts;
      final originalPaint = debugOnProfilePaint;
      var builds = 0, layouts = 0, paints = 0;
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out (') ?? false) {
          if (message!.contains(name)) layouts++;
          return;
        }
        originalPrint(message, wrapWidth: wrapWidth);
      };
      debugOnProfilePaint = (object) {
        if (identical(object, render)) paints++;
      };
      debugOnRebuildDirtyWidget = (e, built) {
        if (e == play || e == page) builds++;
      };
      try {
        for (var i = 1; i <= 40; i++) {
          platform.position = Duration(milliseconds: i * 100);
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(player.value.position, greaterThan(Duration.zero));
        expect((builds, layouts, paints), (0, 0, 0));
      } finally {
        debugOnRebuildDirtyWidget = old;
        debugPrint = originalPrint;
        debugPrintLayouts = originalLayout;
        debugOnProfilePaint = originalPaint;
      }
      await t.drag(find.byType(VideoProgressIndicator), const Offset(100, 0));
      await t.pump(const Duration(milliseconds: 150));
      expect(platform.seeks, isNotEmpty);
      expect(platform.creates, 1);
      await t.tap(find.byTooltip('静音'));
      await t.pumpAndSettle();
      expect(player.value.volume, 0);
      await t.tap(find.byTooltip('暂停'));
      await t.pumpAndSettle();
      expect(player.value.isPlaying, isFalse);
      await t.tap(find.byTooltip('播放'));
      await t.pumpAndSettle();
      await t.drag(find.byType(PageView), const Offset(-620, 0));
      await t.pumpAndSettle();
      expect(platform.disposals, 1);
      expect(find.byType(VideoPlayer), findsNothing);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
    },
  );
}

class _Player extends videos.VideoPlayerPlatform {
  int creates = 0, disposals = 0;
  final seeks = <int>[];

  Duration position = Duration.zero;
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(videos.VideoCreationOptions options) async =>
      ++creates;
  @override
  Stream<videos.VideoEvent> videoEventsFor(int playerId) {
    final events = StreamController<videos.VideoEvent>(onCancel: () async {});
    events.add(
      videos.VideoEvent(
        eventType: videos.VideoEventType.initialized,
        size: const Size(1280, 720),
        duration: const Duration(seconds: 10),
      ),
    );
    return events.stream;
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<Duration> getPosition(int playerId) async => position;
  @override
  Future<void> seekTo(int playerId, Duration time) async {
    seeks.add(time.inMilliseconds);

    position = time;
  }

  @override
  Widget buildViewWithOptions(videos.VideoViewOptions options) => ColoredBox(
    key: const ValueKey('preview-test-player'),
    color: Colors.blue,
  );
  @override
  Future<void> dispose(int playerId) async {
    disposals++;
  }
}
