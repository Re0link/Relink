import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/controls.dart';
import 'package:relink/font_library.dart';
import 'package:relink/main.dart';
import 'package:relink/reply_mode_segment.dart';
import 'package:relink/message_frame.dart';

class _Probe extends SingleChildRenderObjectWidget {
  const _Probe(this.counts, {required super.child});
  final List<int> counts;
  @override
  RenderObject createRenderObject(BuildContext context) => _Counter(counts);
}

class _Counter extends RenderProxyBox {
  _Counter(this.counts);
  final List<int> counts;
  @override
  void performLayout() {
    counts[0]++;
    super.performLayout();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    counts[1]++;
    super.paint(context, offset);
  }
}

class _Store extends PreviewStore {
  final saved = <String, Object?>{};
  @override
  Future<void> save(Map<String, Object?> changed) async {
    saved.addAll(changed);
  }
}

void main() {
  test(
    'workspace font is verified, loaded once and restored without the original',
    () async {
      final dir = await Directory.systemTemp.createTemp('font-test');
      addTearDown(() => dir.delete(recursive: true));
      final file = await File(
        'assets/fonts/RelinkTimeDigits-Regular.ttf',
      ).copy('${dir.path}/手写.ttf');
      final hash = sha256.convert(await file.readAsBytes()).toString();
      String? saved;
      int loads = 0, writes = 0, ui = 0, chat = 0;
      FontLibrary open() => FontLibrary(
        saved,
        (value) async {
          writes++;
          saved = value;
        },
        directory: dir,
        register: (name, bytes) async {
          loads++;
        },
      );
      final fonts = open();
      addTearDown(fonts.dispose);
      fonts.ui.addListener(() => ui++);
      fonts.chat.addListener(() => chat++);
      Future<void> import(String path, String digest) => fonts.importWorkspace(
        dir.path,
        path,
        digest,
        target: 'reply',
        version: 0,
        active: () => true,
      );
      await expectLater(import('../手写.ttf', hash), throwsFormatException);
      await expectLater(import('手写.ttf', 'changed'), throwsStateError);
      await import('手写.ttf', hash);
      expect(fonts.chat.value, (id: hash, repliesOnly: true));
      await file.delete();
      for (var i = 0; i < 100; i++) {
        await fonts.select(chat: hash);
      }
      expect([loads, writes, ui, chat], [1, 1, 0, 1]);
      await fonts.select(ui: hash);
      expect([loads, writes, ui, chat], [1, 2, 1, 1]);
      final restored = open();
      addTearDown(restored.dispose);
      await restored.ready;
      expect(restored.ui.value, hash);
      expect(restored.chat.value, fonts.chat.value);
      expect(loads, 2);
      await restored.remove(hash);
      expect(restored.ui.value, 'system');
      expect(restored.chat.value.id, 'inherit');
      expect(dir.listSync(), isEmpty);
    },
  );
  test(
    'invalid import, mismatched download and write failure keep the selection',
    () async {
      final dir = await Directory.systemTemp.createTemp('failed-font');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('assets/fonts/RelinkTimeDigits-Regular.ttf');
      final fonts = FontLibrary(
        null,
        (_) async {
          throw const FileSystemException();
        },
        directory: dir,
        download: (_) => file.readAsBytes(),
        register: (_, _) async {},
      );
      addTearDown(fonts.dispose);
      await expectLater(
        fonts.importFile('a.ttf', Stream.value([1, 2, 3])),
        throwsFormatException,
      );
      await expectLater(
        fonts.download('wenkai', target: 'ui'),
        throwsFormatException,
      );
      await expectLater(
        fonts.importFile('a.ttf', file.openRead(), target: 'both'),
        throwsA(isA<FileSystemException>()),
      );
      expect(fonts.ui.value, 'system');
      expect(fonts.installed.length, 2);
      expect(dir.listSync(), isEmpty);
    },
  );
  testWidgets('only changed message families rebuild', (tester) async {
    final fonts = FontLibrary(null, (_) async {});
    addTearDown(fonts.dispose);
    final builds = [0, 0];
    final counts = [
      [0, 0],
      [0, 0],
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: fonts.chat,
            builder: (_, value, child) => MessageFonts(value, child: child!),
            child: Column(
              children: [
                for (final i in [0, 1])
                  RepaintBoundary(
                    child: _Probe(
                      counts[i],
                      child: Builder(
                        builder: (context) {
                          builds[i]++;
                          return Text(
                            '正文$i',
                            style: messageTextStyle(
                              context,
                              const ChatDisplay(),
                              user: i == 0,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final initial = [...builds];
    for (final c in counts) c.fillRange(0, 2, 0);
    for (var i = 0; i < 10; i++) {
      await fonts.select(chat: 'inherit');
      await tester.pump();
    }
    expect(counts, [
      [0, 0],
      [0, 0],
    ]);
    expect(builds, initial);
    await fonts.select(chat: 'happy', repliesOnly: true);
    await tester.pump();
    expect(builds, [initial[0], initial[1] + 1]);
    expect(counts, [
      [0, 0],
      [1, 1],
    ]);
    expect(
      tester.widget<Text>(find.text('正文1')).style!.fontFamily,
      'RelinkHappy',
    );
    await fonts.select(repliesOnly: false);
    await tester.pump();
    expect(builds, [initial[0] + 1, initial[1] + 1]);
    expect(counts, [
      [1, 1],
      [1, 1],
    ]);
  });
  testWidgets('settings change the interface and chat independently', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _Store();
    final chat = ChatState(store);
    addTearDown(chat.dispose);
    await tester.pumpWidget(RelinkApp(chat: chat, version: 'test'));
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await tester.pumpAndSettle();
    }

    await tap(find.bySemanticsLabel('侧边栏'));
    await tap(find.bySemanticsLabel('设置'));
    await tap(find.text('字体'));
    void checkPill(Finder segment) {
      final surfaces = find.descendant(
        of: segment,
        matching: find.byType(DecoratedBox),
      );
      final track = tester.getRect(surfaces.first);
      expect(track.left, 16);
      expect(track.size, const Size(358, 44));
      expect(
        (tester.widget<DecoratedBox>(surfaces.first).decoration
                as BoxDecoration)
            .color,
        Colors.white,
      );
      final thumb = find.descendant(
        of: find.descendant(of: segment, matching: find.byType(AnimatedSlide)),
        matching: find.byType(DecoratedBox),
      );
      expect(tester.getSize(thumb), const Size(172, 34));
      final decoration =
          tester.widget<DecoratedBox>(thumb).decoration as BoxDecoration;
      expect(decoration.color, const Color(0xfff1f2f4));
      expect(decoration.borderRadius, BorderRadius.circular(99));
      expect(decoration.boxShadow, isNull);
    }

    checkPill(find.byType(SettingsSegment<bool>));
    await tap(find.text('站酷快乐体'));
    expect(chat.fonts.ui.value, 'happy');
    expect(
      DefaultTextStyle.of(tester.element(find.text('界面字体'))).style.fontFamily,
      'RelinkHappy',
    );
    await tap(find.text('聊天字体'));
    await tap(find.text('系统默认'));
    await tap(find.byType(RelinkToggle));
    expect(chat.fonts.chat.value, (id: 'system', repliesOnly: true));
    expect(chat.fonts.ui.value, 'happy');
    await tap(find.text('跟随界面'));
    expect(chat.fonts.chat.value, (id: 'inherit', repliesOnly: false));
    expect(store.saved['fontLibrary'], isNotNull);
    await tap(find.text('界面字体'));
    await tap(find.text('系统默认'));
    expect(chat.fonts.ui.value, 'system');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(find.text('聊天显示'));
    checkPill(find.byType(ReplyModeSegment));
    expect(tester.takeException(), isNull);
  });
}
