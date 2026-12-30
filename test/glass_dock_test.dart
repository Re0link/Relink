import 'dart:ui' as ui;

import 'package:relink/controls.dart' show RpIcon;
import 'package:relink/glass_dock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _BackdropStripes extends CustomPainter {
  const _BackdropStripes();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Colors.white, BlendMode.src);
    final paint = Paint()..color = Colors.black;
    for (var x = 0.0; x < size.width; x += 4) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 2, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_BackdropStripes oldDelegate) => false;
}

void main() {
  testWidgets(
    'the glass tray animates the selected icon and scrubs across tabs',
    (tester) async {
      final selection = ValueNotifier(LobbyTab.messages);
      final visited = <LobbyTab>[];
      addTearDown(selection.dispose);
      await tester.pumpWidget(
        MaterialApp(
          darkTheme: ThemeData.dark(),
          home: Center(
            child: SizedBox(
              width: 320,
              child: ValueListenableBuilder(
                valueListenable: selection,
                builder: (_, tab, _) => GlassDock(
                  selected: tab,
                  onSelect: (next) {
                    visited.add(next);
                    selection.value = next;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tray = find.byKey(const ValueKey('dock-tray-backdrop'));
      final filter = tester.renderObject(tray);
      final layer = filter.debugLayer;
      final tint = tester.renderObject(
        find.byKey(const ValueKey('dock-tray-tint')),
      );
      final oldPaint = debugOnProfilePaint;
      int tintPaints = 0;
      addTearDown(() => debugOnProfilePaint = oldPaint);
      debugOnProfilePaint = (object) {
        oldPaint?.call(object);
        if (identical(object, tint)) tintPaints++;
      };
      Finder tab(LobbyTab id) => find.byKey(ValueKey(id));
      Finder glyph(LobbyTab id) =>
          find.descendant(of: tab(id), matching: find.byType(RpIcon));
      double scale(LobbyTab id) => tester
          .widget<Transform>(
            find
                .ancestor(of: glyph(id), matching: find.byType(Transform))
                .first,
          )
          .transform
          .entry(0, 0);
      final dock = find.byType(GlassDock);
      expect(
        find.descendant(of: dock, matching: find.byType(Text)),
        findsNothing,
      );
      for (final id in LobbyTab.values) {
        expect(
          find.descendant(of: dock, matching: find.bySemanticsLabel(id.label)),
          findsOneWidget,
        );
        expect(tester.getSize(tab(id)).height, 44);
        final frame = find.byKey(ValueKey(('dock-icon-frame', id)));
        expect(tester.getSize(frame), const Size.square(32));
        expect(tester.getCenter(frame), tester.getCenter(glyph(id)));
        final selected = id == LobbyTab.messages ? '_fill' : '';
        expect(
          tester.widget<RpIcon>(glyph(id)).name,
          'dock_${id.icon}$selected',
        );
        expect(tester.getSize(glyph(id)), const Size.square(28));
      }
      expect(
        tester.getCenter(tab(LobbyTab.community)).dx,
        tester.getCenter(dock).dx,
      );

      final lens = find.byKey(const ValueKey('dock-selection-lens'));
      final modelsIcon = tester.element(glyph(LobbyTab.models));
      await tester.tap(tab(LobbyTab.community));
      await tester.pump();
      expect(scale(LobbyTab.community), closeTo(.86, .002));
      await tester.pump(const Duration(milliseconds: 162));
      expect(scale(LobbyTab.community), closeTo(1.09, .002));
      await tester.pumpAndSettle();
      expect(scale(LobbyTab.community), 1);
      expect(tester.element(glyph(LobbyTab.models)), same(modelsIcon));
      expect(
        tester.widget<RpIcon>(glyph(LobbyTab.community)).name,
        'dock_community_fill',
      );
      expect(lens, findsNothing);
      expect(selection.value, LobbyTab.community);

      visited.clear();
      final start = tester.getCenter(tab(LobbyTab.community));
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(16, 0));
      await tester.pump();
      expect(tester.getCenter(lens).dx, greaterThan(start.dx));
      await gesture.moveBy(const Offset(7, 0));
      await tester.pump();
      expect(visited, isEmpty);
      await gesture.moveTo(tester.getCenter(tab(LobbyTab.library)));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(tab(LobbyTab.models)));
      await tester.pump();
      expect(
        tester.getCenter(lens).dx,
        closeTo(tester.getCenter(tab(LobbyTab.models)).dx, .01),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(visited, [LobbyTab.library, LobbyTab.models]);
      expect(selection.value, LobbyTab.models);
      expect(lens, findsNothing);
      expect(tester.renderObject(tray), same(filter));
      expect(tester.renderObject(tray).debugLayer, same(layer));
      expect(tintPaints, 0);

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpAndSettle();
      expect(tintPaints, 1);
    },
  );

  testWidgets('the dock softens backdrop detail before painting the tabs', (
    tester,
  ) async {
    const screen = ValueKey('dock-optics');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: screen,
            child: SizedBox(
              width: 382,
              height: 112,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const CustomPaint(painter: _BackdropStripes()),
                  Positioned(
                    left: 20,
                    right: 20,
                    top: 26,
                    child: GlassDock(
                      selected: LobbyTab.messages,
                      onSelect: (_) {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(screen),
    );
    await tester.runAsync(() async {
      for (final scale in [1, 2]) {
        final image = await boundary.toImage(pixelRatio: scale.toDouble());
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int contrastAt(int y) {
            final samples = [
              for (var x = 149; x < 161; x++)
                pixels.getUint8((y * scale * image.width + x * scale) * 4),
            ]..sort();
            return samples.last - samples.first;
          }

          expect(contrastAt(12), 255);
          expect(contrastAt(43), 255);
          expect(contrastAt(55), lessThan(8));
          expect(contrastAt(84), lessThan(8));
          expect(contrastAt(108), 255);
        } finally {
          image.dispose();
        }
      }
    });
  });

  testWidgets(
    'the light glass tray draws a level highlight all the way across',
    (tester) async {
      const scene = ValueKey('dock-white-backdrop');
      final previousShadows = debugDisableShadows;
      debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = previousShadows);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: scene,
              child: SizedBox(
                width: 360,
                height: 124,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Color(0xfff8f8f8)),
                    Positioned(
                      left: 20,
                      right: 20,
                      top: 26,
                      child: GlassDock(
                        selected: LobbyTab.messages,
                        onSelect: (_) {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(scene),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int redAt(int x, int y) => pixels.getUint8((y * image.width + x) * 4);
          for (final x in [22, 180, 337]) {
            expect(redAt(x, 43), 248);
            final edge = [for (var y = 45; y <= 47; y++) redAt(x, y)];
            expect(edge, contains(lessThan(248)));
            expect(edge, contains(greaterThan(248)));
          }
          expect(redAt(180, 52), greaterThan(248));
          expect(redAt(180, 112), 248);
        } finally {
          image.dispose();
        }
      });
    },
  );

  testWidgets('the dark tray has a soft edge without outlining the selection', (
    tester,
  ) async {
    const scene = ValueKey('dock-dark-backdrop');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: scene,
              child: ColoredBox(
                color: Colors.black,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: SizedBox(
                    width: 320,
                    child: GlassDock(
                      selected: LobbyTab.messages,
                      onSelect: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(scene),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int redAt(double x, double y) => pixels.getUint8(
          ((y * 2).round() * image.width + (x * 2).round()) * 4,
        );
        for (final x in [24.0, 180.0, 335.0]) {
          expect(redAt(x, 38), 0);
          expect([
            for (var y = 40.0; y <= 42; y += .5) redAt(x, y),
          ], contains(greaterThan(redAt(x, 48) + 4)));
        }
        expect(redAt(49, 52), closeTo(redAt(112, 52), 2));
        expect(redAt(180, 48), greaterThan(0));
        expect(redAt(180, 48), lessThanOrEqualTo(redAt(180, 56)));
      } finally {
        image.dispose();
      }
    });
  });

  testWidgets('the tray shader refracts evenly across both straight edges', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/dock_glass.frag',
      );
      for (final scale in [1, 2]) {
        const width = 160.0, height = 104.0;
        final inputRecorder = ui.PictureRecorder();
        final inputCanvas = Canvas(inputRecorder)..scale(scale.toDouble());
        inputCanvas.drawColor(Colors.white, BlendMode.src);
        inputCanvas.drawRect(
          const Rect.fromLTWH(0, 0, width, 43),
          Paint()..color = Colors.blue,
        );
        inputCanvas.drawRect(
          const Rect.fromLTWH(0, 74, width, 30),
          Paint()
            ..shader = ui.Gradient.linear(
              const Offset(0, 74),
              const Offset(0, 104),
              const [Color(0xff606060), Color(0xffe0e0e0)],
            ),
        );
        final source = inputRecorder.endRecording();
        final pixelsWide = (width * scale).round();
        final pixelsHigh = (height * scale).round();
        final input = source.toImageSync(pixelsWide, pixelsHigh);
        final shader = program.fragmentShader()
          ..setFloat(0, pixelsWide.toDouble())
          ..setFloat(1, pixelsHigh.toDouble())
          ..setFloat(2, scale.toDouble())
          ..setFloat(3, 0)
          ..setFloat(4, 0)
          ..setFloat(5, 44.0 * scale)
          ..setFloat(6, pixelsWide.toDouble())
          ..setFloat(7, 60.0 * scale)
          ..setFloat(8, pixelsWide.toDouble())
          ..setFloat(9, pixelsHigh.toDouble())
          ..setFloat(10, 0)
          ..setFloat(11, 1)
          ..setFloat(12, 1)
          ..setFloat(13, 0)
          ..setFloat(14, 1)
          ..setImageSampler(0, input);
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(
          Rect.fromLTWH(0, 0, pixelsWide.toDouble(), pixelsHigh.toDouble()),
          Paint()..shader = shader,
        );
        final picture = recorder.endRecording();
        final image = picture.toImageSync(pixelsWide, pixelsHigh);
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int redAt(int x, int y) =>
              data.getUint8(((y * scale) * pixelsWide + x * scale) * 4);
          int alphaAt(int x, int y) =>
              data.getUint8(((y * scale) * pixelsWide + x * scale) * 4 + 3);
          for (final x in [5, 80, 154]) {
            final alpha = [
              for (final y in [43, 48, 52, 61]) alphaAt(x, y),
            ];
            expect(alpha.first, 0);
            expect(alpha[1], inExclusiveRange(0, alpha[2]));
            expect(alpha[2], lessThan(alpha.last));
            expect(alpha.last, 255);
            expect(redAt(x, 46), lessThan(70));
            expect(redAt(x, 62), 255);
            expect(redAt(x, 82), closeTo(redAt(80, 82), 1));
            expect(redAt(x, 100), closeTo(redAt(80, 100), 1));
          }
          expect(redAt(80, 100), greaterThan(220));
        } finally {
          image.dispose();
          picture.dispose();
          shader.dispose();
          input.dispose();
          source.dispose();
        }
      }
    });
  });

  testWidgets(
    'the capsule shader bends the curved edges and magnifies the drag lens',
    (tester) async {
      await tester.runAsync(() async {
        final program = await ui.FragmentProgram.fromAsset(
          'shaders/dock_glass.frag',
        );
        for (final scale in [1, 2]) {
          for (final (left, top, right, bottom) in [
            (0, 0, 0, 0),
            (18, 31, 11, 4),
          ]) {
            final width = (342 + left + right) * scale;
            final height = (60 + top + bottom) * scale;
            final scene = Rect.fromLTWH(
              0,
              0,
              width.toDouble(),
              height.toDouble(),
            );
            final inputRecorder = ui.PictureRecorder();
            ui.Canvas(inputRecorder).drawRect(
              scene,
              ui.Paint()
                ..shader = ui.Gradient.linear(
                  Offset.zero,
                  Offset(width.toDouble(), 0),
                  const [Color(0xff000000), Color(0xffc0c0c0)],
                ),
            );
            final inputPicture = inputRecorder.endRecording();
            final input = inputPicture.toImageSync(width, height);
            Future<List<int>> render(
              double drop, {
              bool fullViewport = true,
            }) async {
              final shader = program.fragmentShader()
                ..setFloat(0, scene.width)
                ..setFloat(1, scene.height)
                ..setFloat(2, scale.toDouble())
                ..setFloat(3, drop)
                ..setFloat(4, left * scale.toDouble())
                ..setFloat(5, top * scale.toDouble())
                ..setFloat(6, 342 * scale.toDouble())
                ..setFloat(7, 60 * scale.toDouble())
                ..setFloat(8, fullViewport ? scene.width : scene.width + 100)
                ..setFloat(9, scene.height)
                ..setFloat(10, 0)
                ..setFloat(11, 1)
                ..setFloat(12, 1)
                ..setFloat(13, 0)
                ..setFloat(14, 0)
                ..setImageSampler(0, input);
              final recorder = ui.PictureRecorder();
              ui.Canvas(recorder).drawRect(scene, ui.Paint()..shader = shader);
              final frame = recorder.endRecording();
              final image = frame.toImageSync(width, height);
              try {
                final pixels = (await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                ))!;
                return [
                  for (final x in [6, 90, 252, 335])
                    pixels.getUint8(
                      (((top + 30) * scale) * width + (x + left) * scale) * 4,
                    ),
                  pixels.getUint8(
                    (((top + 11) * scale) * width + (left + 8) * scale) * 4,
                  ),
                ];
              } finally {
                image.dispose();
                frame.dispose();
                shader.dispose();
              }
            }

            try {
              final rest = await render(0);
              final croppedCapture = await render(0, fullViewport: false);
              final drag = await render(1);
              final slope = 192 / (width / scale);
              final leftUnwarped = ((6.5 + left) * slope * 1.03).round();
              final rightUnwarped = ((335.5 + left) * slope * 1.03).round();
              expect(rest.first, lessThan(leftUnwarped - 1));
              expect(rest[3], greaterThan(rightUnwarped + 1));
              expect(drag[2] - drag[1], greaterThan(rest[2] - rest[1]));
              expect(rest[4], lessThan((left * slope * 1.03).round() + 3));
              if (left == 0) {
                expect(croppedCapture, rest);
              } else {
                expect(croppedCapture.first, closeTo((6.5 + left) * slope, 2));
                expect(croppedCapture[3], closeTo((335.5 + left) * slope, 2));
              }
            } finally {
              input.dispose();
              inputPicture.dispose();
            }
          }
        }
      });
    },
  );

  testWidgets('the selected lens keeps a neutral edge on flat white', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/dock_glass.frag',
      );
      const scene = Rect.fromLTWH(0, 0, 88, 52);
      Future<List<({int red, int green, int blue})>> sample(
        Color color,
        double drop, {
        double dark = 0,
        bool capsule = false,
        bool containSample = false,
      }) async {
        final inputRecorder = ui.PictureRecorder();
        final canvas = ui.Canvas(inputRecorder);
        if (capsule) {
          canvas.drawColor(Colors.black, BlendMode.src);
          canvas.drawRRect(
            RRect.fromRectAndRadius(scene, const Radius.circular(26)),
            Paint()..color = color,
          );
        } else {
          canvas.drawColor(color, BlendMode.src);
        }
        final inputPicture = inputRecorder.endRecording();
        final input = inputPicture.toImageSync(88, 52);
        final shader = program.fragmentShader()
          ..setFloat(0, 88)
          ..setFloat(1, 52)
          ..setFloat(2, 1)
          ..setFloat(3, drop)
          ..setFloat(4, 0)
          ..setFloat(5, 0)
          ..setFloat(6, 88)
          ..setFloat(7, 52)
          ..setFloat(8, 88)
          ..setFloat(9, 52)
          ..setFloat(10, dark)
          ..setFloat(11, 1)
          ..setFloat(12, 1)
          ..setFloat(13, containSample ? 1 : 0)
          ..setFloat(14, 0)
          ..setImageSampler(0, input);
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawRect(scene, Paint()..shader = shader);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(88, 52);
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return [
            for (final (x, y) in [(44, 26), (11, 6), (82, 40)])
              (
                red: pixels.getUint8((y * 88 + x) * 4),
                green: pixels.getUint8((y * 88 + x) * 4 + 1),
                blue: pixels.getUint8((y * 88 + x) * 4 + 2),
              ),
          ];
        } finally {
          image.dispose();
          picture.dispose();
          shader.dispose();
          input.dispose();
          inputPicture.dispose();
        }
      }

      const white = (red: 255, green: 255, blue: 255);
      final [center, upper, lower] = await sample(Colors.white, 1);
      expect(center, white);
      expect(upper, (red: upper.red, green: upper.red, blue: upper.red));
      expect(lower, (red: lower.red, green: lower.red, blue: lower.red));
      expect(upper.red, inInclusiveRange(245, 254));
      expect(lower.red, inInclusiveRange(220, 242));
      expect(await sample(Colors.white, 0), everyElement(white));
      expect(await sample(Colors.white, 1, dark: 1), everyElement(white));
      final blueLens = await sample(const Color(0xff569bff), 1);
      expect(blueLens, everyElement(blueLens.first));
      const charcoal = Color(0xff242424);
      final exposed = await sample(charcoal, 1, dark: 1, capsule: true);
      final contained = await sample(
        charcoal,
        1,
        dark: 1,
        capsule: true,
        containSample: true,
      );
      expect(exposed[1].red, lessThan(exposed.first.red));
      expect(contained, everyElement(exposed.first));
    });
  });
}
