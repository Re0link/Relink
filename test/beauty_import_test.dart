import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show RenderProxyBox, RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/beauty_files.dart';
import 'package:relink/beauty_import.dart';
import 'package:relink/chat_beauty.dart';

Future<Uint8List> _png(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(20, 20);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

class _Counts {
  int builds = 0, layouts = 0, paints = 0;
}

class _Probe extends SingleChildRenderObjectWidget {
  const _Probe(this.counts, {required super.child});
  final _Counts counts;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderProbe(counts);
}

class _RenderProbe extends RenderProxyBox {
  _RenderProbe(this.counts);
  final _Counts counts;
  @override
  void performLayout() {
    counts.layouts++;
    super.performLayout();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    counts.paints++;
    super.paint(context, offset);
  }
}

void main() {
  test('local image import limits file size before decoding', () async {
    final chunks = Stream<List<int>>.fromIterable([
      [1, 2],
      [3],
    ]);
    await expectLater(readBeautyBytes(chunks, 2), throwsFormatException);
  });

  test(
    'storage retains last library on failed commit and removes retired data',
    () async {
      final dir = await Directory.systemTemp.createTemp('relink-beauty-');
      addTearDown(() => dir.delete(recursive: true));
      final storage = BeautyFiles(dir);
      late String token;
      await storage.write('["first"]', (value) async {
        token = value;
      });
      await expectLater(
        storage.write('["second"]', (_) async {
          throw StateError('full');
        }),
        throwsStateError,
      );
      expect(dir.listSync(), hasLength(1));
      expect(await File('${dir.path}/$token').readAsString(), '["first"]');
      await storage.write('[]', (value) async {
        expect(value, '[]');
      });
      expect(dir.listSync(), isEmpty);
    },
  );

  test('invalid local images are rejected', () {
    for (final avatar in [true, false]) {
      expect(
        () => picturePack('wrong', Uint8List(12), avatar: avatar),
        throwsFormatException,
      );
    }
  });

  testWidgets(
    'animated local artwork shares frames and never rebuilds, lays out or paints the text again',
    (tester) async {
      late ChatBeauty beauty;
      var stored = <String, Object?>{};
      int saves = 0;
      await tester.runAsync(() async {
        final red = await _png(Colors.red);
        final blue = await _png(Colors.blue);
        final pack = BeautyPack.parse(
          jsonEncode({
            'version': 1,
            'id': 'local-animation',
            'name': '双色',
            'styles': {
              for (final side in ['userBubble', 'replyBubble'])
                side: {
                  'picture': {'name': '双色', 'art': true},
                },
            },
            'bubble': {
              'image': base64Encode(red),
              'point': [9, 9],
              'frames': [base64Encode(red), base64Encode(blue)],
              'interval': 50,
            },
          }),
        );
        final source = ChatBeauty(null, null, (values) async {
          stored = values;
          saves++;
        });
        await source.importPack(pack, apply: BeautyPart.userBubble);
        source.dispose();
        beauty = ChatBeauty(
          stored['beautyPacks'] as String?,
          stored['beautySelection'] as String?,
          (_) async {},
        );
      });
      addTearDown(beauty.dispose);
      expect(saves, 1);
      final art = beauty.style(BeautyPart.userBubble);
      expect(art.overlay!.slides, 2);
      expect(art.image!.slice, const Rect.fromLTWH(9, 9, 1, 1));
      expect(beauty.style(BeautyPart.replyBubble).image, isNull);
      expect(
        beauty.styles(BeautyPart.replyBubble).values.last.overlay,
        same(art.overlay),
      );
      final counts = _Counts();
      final key = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: art.artwork(
                _Probe(
                  counts,
                  child: Builder(
                    builder: (_) {
                      counts.builds++;
                      return const SizedBox(
                        width: 120,
                        height: 40,
                        child: Text('text'),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> advance() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }

      for (int i = 0; i < 6; i++) {
        await advance();
      }
      final before = (counts.builds, counts.layouts, counts.paints);
      final colors = <int>{};
      for (int i = 0; i < 12; i++) {
        await advance();
        await tester.runAsync(() async {
          final shot =
              await (key.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final data = await shot.toByteData();
          colors.add(data!.getUint32(4 * (20 * 120 + 90)));
          shot.dispose();
        });
      }
      expect(colors.length, 2);
      expect((counts.builds, counts.layouts, counts.paints), before);
      expect(saves, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await beauty.remove(beauty.packs.single);
        expect(beauty.style(BeautyPart.userBubble).image, isNull);
      });
    },
  );
}
