import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:relink/controls.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/sticker_message.dart';
import 'package:relink/sticker_widgets.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _imageId = '0123456789abcdef0123456789abcdef';
const _folderId = 'fedcba9876543210fedcba9876543210';

class _StickerPaths extends PathProviderPlatform {
  _StickerPaths(this.directory);
  final Directory directory;

  @override
  Future<String?> getTemporaryPath() async => directory.path;
}

void main() {
  testWidgets('sticker copy passes a complete original to the clipboard', (tester) async {
    final dir = Directory.systemTemp.createTempSync('relink-clipboard-');
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _StickerPaths(dir);
    const channel = MethodChannel('app.rp.preview/platform');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'copyStickerImage');
      expect(call.arguments, '$_imageId.gif');
      final file = File('${dir.path}/sticker-clipboard/${call.arguments}');
      expect(file.readAsBytesSync(), [1, 2, 3, 4]);
      requests++;
      return false;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      PathProviderPlatform.instance = previous;
      dir.deleteSync(recursive: true);
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('image'))));
    final context = tester.element(find.text('image'));
    expect(requests, 0);
    await tester.runAsync(() => copyStickerImage(context, _StickerRemote(), _imageId));
    expect(requests, 1);
    expect(dir.listSync().length, 1);
  });

  testWidgets('role stickers default on and toggling leaves the library alone', (tester) async {
    final remote = _StickerRemote(folderSize: 5);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: StickerPluginPage(roleId: 'alice', remote: remote)),
    ));
    await tester.pumpAndSettle();
    final toggle = find.byType(RelinkToggle);
    final folder = tester.widget(find.text('猫猫'));
    expect(tester.widget<RelinkToggle>(toggle).value, isTrue);
    expect(find.text('搜索表情包'), findsNothing);
    final top = tester.getTopLeft(find.text('猫猫'));
    await tester.tap(find.text('普通模式'));
    await tester.pump();
    expect(find.byType(PopupMenuItem<bool>), findsNothing);
    final mode = find.text('搜索表情包');
    final first = tester.getTopLeft(mode);
    final option = tester.widget(mode);
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.widget(mode), same(option));
    await tester.pumpAndSettle();
    final settled = tester.getTopLeft(mode);
    expect(settled.dy, greaterThan(first.dy));
    expect(settled.dx, closeTo(tester.getTopLeft(find.text('允许角色发表情包')).dx + 12, 1));
    expect(tester.widget(mode), same(option));
    expect(find.text('仅限支持工具调用的模型'), findsOneWidget);
    await tester.tap(find.text('搜索表情包'));
    await tester.pumpAndSettle();
    expect(find.text('搜索表情包'), findsOneWidget);
    expect(remote.modes, [true]);
    expect(tester.getTopLeft(find.text('猫猫')), top);
    expect(tester.widget(find.text('猫猫')), same(folder));
    await tester.tap(find.text('搜索表情包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('普通模式'));
    await tester.pumpAndSettle();
    expect(remote.modes, [true, false]);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<RelinkToggle>(toggle).value, isFalse);
    expect(remote.sending, [('alice', false)]);
    expect(remote.reads, 1);
    expect(tester.widget(find.text('猫猫')), same(folder));
  });

  testWidgets(
    'Android picker imports large GIF and JPG even when a batch has rejected files',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final directory = Directory.systemTemp.createTempSync(
        'relink-picker-test',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      String localFile(String name, int size) {
        final file = File('${directory.path}${Platform.pathSeparator}$name');
        final handle = file.openSync(mode: FileMode.write);
        handle.truncateSync(size);
        handle.closeSync();
        return file.path;
      }

      const gifSize = 3 * 1024 * 1024;
      final paths = [
        localFile('oversized.gif', stickerMaxBytes + 1),
        localFile('unsupported.heic', 80),
        localFile('animated.gif', gifSize),
        localFile('photo.JPG', 256),
      ];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/file_selector');
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openFile');
        expect(call.arguments['multiple'], true);
        final group =
            (call.arguments['acceptedTypeGroups'] as List).single as Map;
        expect(group['mimeTypes'], ['image/*']);
        return paths;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final remote = _StickerUploadRemote();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: StickerPluginPage(roleId: 'alice', remote: remote)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('猫猫'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('上传').hitTestable());
        await remote.finished.future.timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();

      expect(remote.transfers, [
        ('unsupported.heic', 80, _folderId),
        ('animated.gif', gifSize, _folderId),
        ('photo.JPG', 256, _folderId),
      ]);
      expect(find.text('animated'), findsOneWidget);
      expect(find.text('photo'), findsOneWidget);
      expect(find.textContaining('1 张超过 32 MB'), findsOneWidget);
      expect(find.textContaining('1 张格式不支持'), findsOneWidget);
    },
  );

  testWidgets('create a folder and move a sticker using the loaded library', (
    tester,
  ) async {
    final remote = _StickerRemote();
    await tester.pumpWidget(
      MaterialApp(
        home: StickerPluginPage(roleId: 'alice', remote: remote),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('新建文件夹'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '猫猫');
    await tester.pump();
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(remote.created, '猫猫');

    await tester.tap(find.text('未归类'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('猫点头'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动至文件夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('猫猫').hitTestable().last);
    await tester.pumpAndSettle();
    expect(remote.moves, [(_imageId, _folderId)]);
    expect(find.text('猫点头').hitTestable(), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('猫猫'));
    await tester.pumpAndSettle();
    expect(find.text('猫点头').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('猫点头').hitTestable(), findsNothing);
    expect(remote.reads, 1);
  });

  testWidgets(
    'sticker name dialog stays anchored until the keyboard would cover it',
    (tester) async {
      final view = tester.view;
      view.physicalSize = const Size(390, 820);
      view.devicePixelRatio = 1;
      view.padding = view.viewPadding = const FakeViewPadding(
        top: 26,
        bottom: 16,
      );
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.resetDevicePixelRatio);
      addTearDown(view.resetPadding);
      addTearDown(view.resetViewPadding);
      addTearDown(view.resetViewInsets);

      final remote = _StickerRemote(folderSize: 3);
      await tester.pumpWidget(
        MaterialApp(
          home: StickerPluginPage(roleId: 'alice', remote: remote),
        ),
      );
      await tester.pumpAndSettle();
      final folder = find.byKey(const ValueKey(_folderId));
      final folderBounds = tester.getRect(folder);
      await tester.tap(find.text('新建文件夹'));
      await tester.pumpAndSettle();

      final editor = find.byType(EditableText);
      final editorState = tester.state<EditableTextState>(editor);
      const draft = TextEditingValue(
        text: '晚安贴贴',
        selection: TextSelection(baseOffset: 1, extentOffset: 3),
      );
      tester.testTextInput.updateEditingValue(draft);
      await tester.pumpAndSettle();
      final inputRect = tester.getRect(editor);
      final heading = find.text('新建文件夹').hitTestable();
      final panel = find.ancestor(
        of: heading,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      final anchoredPanel = tester.getRect(panel);
      final titleRender = tester.renderObject(heading);
      final folderRender = tester.renderObject(find.text('猫猫'));
      final layoutNames = [
        titleRender,
        folderRender,
      ].map((render) => '${render.toStringShort()} ').toList();
      final previousBuild = debugOnRebuildDirtyWidget;
      final previousLayouts = debugPrintLayouts;
      final previousPrint = debugPrint;
      final previousPaint = debugOnProfilePaint;
      var formBuilds = 0;
      var contentLayouts = 0;
      var contentPaints = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is TextFormField ||
            element.widget.key == const ValueKey(_folderId)) {
          formBuilds++;
        }
        previousBuild?.call(element, builtOnce);
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out (') ?? false) {
          if (layoutNames.any(message!.contains)) contentLayouts++;
          return;
        }
        previousPrint(message, wrapWidth: wrapWidth);
      };
      debugOnProfilePaint = (render) {
        if (identical(render, titleRender) || identical(render, folderRender)) {
          contentPaints++;
        }
        previousPaint?.call(render);
      };

      Future<void> keyboardFrame(double height) async {
        view.viewInsets = FakeViewPadding(bottom: height);
        view.padding = FakeViewPadding(top: 26, bottom: height == 0 ? 16 : 0);
        await tester.pump(const Duration(milliseconds: 16));
      }

      try {
        for (final height in [90.0, 180.0, 285.0, 285.0, 150.0, 0.0]) {
          await keyboardFrame(height);
          expect(
            tester.getRect(editor),
            inputRect,
            reason: 'keyboard height $height',
          );
          expect(tester.getRect(folder), folderBounds);
        }
      } finally {
        debugOnRebuildDirtyWidget = previousBuild;
        debugPrintLayouts = previousLayouts;
        debugPrint = previousPrint;
        debugOnProfilePaint = previousPaint;
      }
      expect((formBuilds, contentLayouts, contentPaints), (0, 0, 0));

      await keyboardFrame(390);
      expect(tester.getSize(panel), anchoredPanel.size);
      expect(tester.getBottomLeft(panel).dy, 820 - 390 - 12);
      await keyboardFrame(610);
      await tester.ensureVisible(find.text('创建'));
      await tester.pumpAndSettle();
      expect(find.text('创建').hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(panel).dy, 820 - 610 - 12);
      await keyboardFrame(0);
      await tester.pumpAndSettle();
      expect(tester.getRect(editor), inputRect);
      expect(tester.state<EditableTextState>(editor), same(editorState));
      expect(editorState.widget.focusNode.hasFocus, isTrue);
      expect(editorState.widget.controller.value, draft);

      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();
      expect(remote.created, draft.text);
      expect(remote.reads, 1);
    },
  );

  testWidgets(
    'folder preview bounds photo work and keeps grid identity on entry',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final remote = _StickerRemote(folderSize: 60);
      await tester.pumpWidget(
        MaterialApp(
          home: StickerPluginPage(roleId: 'alice', remote: remote),
        ),
      );
      await tester.pumpAndSettle();

      final folderCard = find.byKey(const ValueKey(_folderId));
      expect(tester.getSize(folderCard), const Size(172, 150));
      expect(remote.imageIds.length, 3);
      expect(remote.reads, 1);
      final photo = tester.element(find.byType(Image).first);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(remote.imageLookupCount, 3);
      expect(tester.element(find.byType(Image).first), same(photo));

      await tester.tap(find.text('猫猫'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      expect(tester.getTopLeft(find.text('猫图 0')).dx, greaterThan(16));
      await tester.pumpAndSettle();
      expect(find.text('猫图 0').hitTestable(), findsOneWidget);
      expect(remote.imageIds.length, lessThan(60));
      await tester.tap(find.bySemanticsLabel('选择'));
      await tester.pumpAndSettle();
      final beforeSelection = remote.imageLookupCount;
      await tester.tap(find.text('猫图 0'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1'), findsOneWidget);
      expect(remote.imageLookupCount, beforeSelection);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(Image).first), same(photo));
      expect(remote.reads, 1);
    },
  );

  testWidgets('folder and menu open in one frame with reduced motion', (
    tester,
  ) async {
    final remote = _StickerRemote(folderSize: 1);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: StickerPluginPage(roleId: 'alice', remote: remote),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('普通模式'));
    await tester.pump();
    expect(find.text('搜索表情包').hitTestable(), findsOneWidget);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(remote.modes, isEmpty);
    await tester.tap(find.text('猫猫'));
    await tester.pump();
    expect(find.text('猫图 0').hitTestable(), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('文件夹操作'));
    await tester.pump();
    expect(find.text('重命名').hitTestable(), findsOneWidget);
  });

  testWidgets('folder pocket covers its thumbnails in both themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: StickerPluginPage(
            roleId: 'alice',
            remote: _StickerRemote(folderSize: 3),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final folder = find.byKey(const ValueKey(_folderId));
      final pocket = tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: folder,
              matching: find.byType(AnimatedContainer),
            ),
          )
          .singleWhere(
            (container) =>
                (container.decoration as BoxDecoration).borderRadius ==
                const BorderRadius.vertical(
                  top: Radius.circular(16),
                  bottom: Radius.circular(20),
                ),
          );
      expect(
        (pocket.decoration as BoxDecoration).color,
        brightness == Brightness.light
            ? const Color(0xfffcfcfd)
            : const Color(0xff1e1e26),
      );
    }
  });
}

class _StickerUploadRemote extends _StickerRemote {
  _StickerUploadRemote() : super(folderSize: 1);
  final transfers = <(String, int, String?)>[];
  late final finished = Completer<void>();

  @override
  Future<Map<String, Object?>> uploadSticker(
    String roleId,
    String filename,
    Stream<List<int>> data, {
    required int byteLength,
    String? folderId,
  }) async {
    final bytes = await data.fold(0, (total, chunk) => total + chunk.length);
    expect(bytes, byteLength);
    transfers.add((filename, bytes, folderId));
    if (filename == 'unsupported.heic') {
      throw const DshRemoteError('stickers/image', '格式不支持');
    }
    if (filename == 'photo.JPG') finished.complete();
    return {
      'id': transfers.length.toString().padLeft(32, '0'),
      'name': filename.split('.').first,
      'folderId': folderId,
    };
  }
}

class _StickerRemote implements DshRemote {
  _StickerRemote({this.folderSize = 0});

  final int folderSize;
  var reads = 0;
  @override
  Stream<({String mime, Uint8List bytes})> stickerChunks(String id) async* {
    expect(id, _imageId);
    yield (mime: 'image/gif', bytes: Uint8List.fromList([1, 2]));
    yield (mime: 'image/gif', bytes: Uint8List.fromList([3, 4]));
  }

  final modes = <bool>[];
  @override
  Future<void> setToolGroup(
    String key,
    bool enabled, {
    DshModelSelection? modelSelection,
    required bool work,
    required String roleId,
  }) async {
    expect((key, work, roleId), ('stickers', false, 'alice'));
    modes.add(enabled);
  }

  final sending = <(String, bool)>[];
  @override
  Future<void> setStickerSending(String roleId, bool allow) async {
    sending.add((roleId, allow));
  }

  var imageLookupCount = 0;
  final imageIds = <String>{};
  String? created;
  final moves = <(String, String?)>[];

  @override
  Future<Map<String, Object?>> stickerCatalog(String roleId) async {
    expect(roleId, 'alice');
    reads++;
    return {
      'enabled': true,
      'folders': [
        if (folderSize > 0) {'id': _folderId, 'name': '猫猫'},
      ],
      'items': [
        if (folderSize == 0) {'id': _imageId, 'name': '猫点头'},
        for (var index = 0; index < folderSize; index++)
          {
            'id': index.toRadixString(16).padLeft(32, '0'),
            'folderId': _folderId,
            'name': '猫图 $index',
          },
      ],
    };
  }

  @override
  Future<Map<String, Object?>> setStickerFolder(
    String roleId,
    String name, {
    String? id,
  }) async {
    created = name;
    return {'id': _folderId, 'name': name};
  }

  @override
  Future<Map<String, Object?>> moveSticker(
    String roleId,
    String id,
    String? folderId,
  ) async {
    moves.add((id, folderId));
    return {'id': id, 'folderId': folderId, 'name': '猫点头'};
  }

  @override
  ({String url, Map<String, String> headers}) stickerImage(String id) {
    imageIds.add(id);
    imageLookupCount++;
    return (url: 'http://localhost/stickers/$id', headers: const {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
