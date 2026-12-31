import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/rendering.dart'
    show debugPrintLayouts, debugOnProfilePaint;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/controls.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/dsh_timeline.dart';
import 'package:relink/file_bubble.dart';
import 'package:relink/message_menu.dart' show ReplyMenu;
import 'package:relink/message_frame.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/workspace_location.dart';

class _Remote extends Fake implements DshRemote {
  @override
  ({String url, Map<String, String> headers}) generatedMedia(String id) =>
      (url: 'https://example.invalid/$id', headers: const {});
  int reads = 0;
  String content = '海风';
  @override
  Stream<List<int>> deliveredBytes(String id, {int? size}) async* {
    reads++;
    yield utf8.encode(content);
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

Map<String, Object> file(String name, String id) => {
  'type': 'file',
  'id': id * 32,
  'name': name,
  'size': 6,
};
final txt = file('清单.txt', 'a');
final group = {
  ...file('旅行包.zip', 'b'),
  'items': [txt, file('路线.md', 'd')],
};

Widget view(Map data, _Remote host, {bool dark = false}) => MaterialApp(
  theme: dark ? ThemeData.dark() : ThemeData.light(),
  home: Scaffold(
    body: SizedBox(
      width: 330,
      child: MessageFrame(
        role: previewRole,
        user: false,
        display: const ChatDisplay(),
        bubblePadding: const EdgeInsets.all(5),
        body: FileBubble(file: RichMessage.read(data)!.file!, remote: host),
      ),
    ),
  ),
);
void main() {
  testWidgets(
    'Markdown preview reuses the excerpt and loads formatted text only on tap',
    (t) async {
      final host = _Remote()
        ..content =
            '# 标题\n\n- **重点**\n\n|类别|说明|\n|---|---|\n|路线|港口|\n\n![配图](https://example.invalid/image)';
      final data = {
        ...file('说明.md', 'd'),
        'preview': '# 标题\n\n- **重点**',
        'size': utf8.encode(host.content).length,
      };
      final paths = PathProviderPlatform.instance;
      final root = (await t.runAsync(() => Directory.systemTemp.createTemp()))!;
      PathProviderPlatform.instance = _Paths(root.path);
      addTearDown(() async {
        PathProviderPlatform.instance = paths;
        await root.delete(recursive: true);
      });
      await t.pumpWidget(view(data, host));
      await t.pumpAndSettle();
      final header = find.text('标题', findRichText: true);
      final render = t.renderObject(header);
      final name = render.toStringShort();
      final prevBuild = debugOnRebuildDirtyWidget,
          prevPrint = debugPrint,
          prevLayout = debugPrintLayouts,
          prevPaint = debugOnProfilePaint;
      int builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (e, once) {
        if (e.widget is MarkdownBody) builds++;
        prevBuild?.call(e, once);
      };
      debugPrintLayouts = true;
      debugPrint = (s, {wrapWidth}) {
        if (s?.startsWith('Laying out (') ?? false) {
          if (s!.contains(name)) layouts++;
          return;
        }
        prevPrint(s, wrapWidth: wrapWidth);
      };
      debugOnProfilePaint = (o) {
        if (identical(o, render)) paints++;
        prevPaint?.call(o);
      };
      try {
        for (var i = 0; i < 12; i++) await t.pumpWidget(view({...data}, host));
        expect([builds, layouts, paints, host.reads], [0, 0, 0, 0]);
        await t.pumpWidget(view({...data, 'preview': '# 新标题'}, host));
        expect(find.text('新标题', findRichText: true), findsOneWidget);
        expect(builds, 1);
      } finally {
        debugOnRebuildDirtyWidget = prevBuild;
        debugPrint = prevPrint;
        debugPrintLayouts = prevLayout;
        debugOnProfilePaint = prevPaint;
      }
      await t.pumpWidget(view(data, host, dark: true));
      await t.pumpAndSettle();
      expect(host.reads, 0);
      await t.tap(header);
      for (var i = 0; i < 30 && find.byType(Table).evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 80));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await t.pumpAndSettle();
      expect(find.byType(Table), findsOneWidget);
      expect(find.text('配图', findRichText: true), findsOneWidget);
      expect(host.reads, 1);
    },
  );

  testWidgets('timeline opens both file menus and all generated card actions', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 840);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final remote = _Remote();
    final session = DshChat(remote, 'room');
    addTearDown(session.dispose);
    session.messageActions.value = true;
    DshJson node(String key, String kind, DshJson data) => {
      'node': {
        'key': key,
        'kind': kind,
        'visibility': 'visible',
        'data': {'turn': 1, ...data},
      },
    };
    final reply = <String, Object?>{
      'turn': 1,
      'status': 'settled',
      'blocks': [
        {'kind': 'text', 'text': '请查收'},
      ],
    };
    session.nodes.apply({
      'cursor': {'epoch': 'test', 'version': 1},
      'snapshot': {
        'order': ['in', 'out', 'tail'],
        'nodes': [
          node('in', 'user', {
            'seq': 1,
            'source': {'kind': 'user', 'rpcId': 'req'},
            'content': [
              {'type': 'text', 'text': '给我一份文件'},
            ],
          }),
          node('out', 'assistant-step', reply),
          node('tail', 'turn-tail', {
            'seq': 5,
            'closing': reply,
            'tokenUsage': {'totalTokens': 99},
          }),
        ],
      },
    });
    for (final entry in [
      {...file('测试文件卡.md', 'c'), 'preview': '# 标题\n\n- 列表'},
      txt,
      group,
      for (final ext in ['docx', 'pptx', 'xlsx', 'pdf', 'html'])
        {...file('示例.$ext', 'a'), 'size': 10000000},
      for (final (kind, ext) in [
        ('image', 'png'),
        ('speech', 'mp3'),
        ('video', 'mp4'),
      ])
        {
          'type': 'media',
          'id': '123456789abc',
          'title': '示例',
          'kind': kind,
          'options': ['a' * 32 + '.$ext'],
        },
      {'type': 'space', 'id': 'space', 'title': '作品'},
    ]) {
      final rich = RichMessage.read(entry)!;
      final messages = (await assistantCardReply(
        remote,
        'room',
        'req',
        session.nodes.row('out').value!,
        'out',
        publications: [rich],
      ))!;
      final calls = <ReplyAction>[];
      Widget page(bool toolbar) => MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: session,
            layout: ReplyMode.assistant,
            display: ChatDisplay(replyToolbar: toolbar),
            companionMessages: messages,
            replyMenu: (input, message) => ReplyMenu((action, text, _) async {
              expect(input.inputRequestId, 'req');
              expect(message, same(messages.last));
              expect(text, rich.answerText ?? rich.summary);
              calls.add(action);
            }),
          ),
        ),
      );
      await t.pumpWidget(page(true));
      await t.pumpAndSettle();
      if (rich.file != null) {
        final inner = find.descendant(
          of: find.byType(FileBubble),
          matching: find.byWidgetPredicate(
            (w) => w is RpIcon && w.name == 'more_h_wide',
          ),
        );
        await t.tap(inner);
        await t.pumpAndSettle();
        expect(find.text('查看内容'), findsOneWidget);
        expect(find.text('下载'), findsOneWidget);
        await t.tapAt(const Offset(3, 3));
        await t.pumpAndSettle();
      }
      final more = find.bySemanticsLabel('更多消息操作');
      expect(more, findsOneWidget, reason: '$entry');
      await t.tap(more);
      await t.pumpAndSettle();
      expect(find.text('编辑消息'), findsNothing);
      expect(find.text('用量'), findsOneWidget);
      expect(find.text('删除消息'), findsOneWidget);
      await t.tap(find.text('在新聊天中创建分支'));
      await t.pumpAndSettle();
      expect(calls, [ReplyAction.branch]);
      if (rich.file?.isMarkdown == true) {
        await t.tap(more);
        await t.pumpAndSettle();
        await t.tap(find.text('删除消息'));
        await t.pumpAndSettle();
        await t.tap(find.text('删除'));
        await t.pumpAndSettle();
        expect(calls, [ReplyAction.branch, ReplyAction.delete]);
        await t.pumpWidget(page(false));
        await t.pumpAndSettle();
        expect(more, findsNothing);
        await t.longPress(find.text(rich.file!.name));
        await t.pumpAndSettle();
        expect(find.text('编辑'), findsNothing);
        expect(find.text('创建分支'), findsOneWidget);
        expect(find.text('删除'), findsOneWidget);
        await t.tapAt(const Offset(3, 3));
        await t.pumpAndSettle();
      }
      await t.pumpWidget(const SizedBox());
    }
    expect(remote.reads, 0);
  });

  testWidgets('office cards only load remaining content on tap', (
    tester,
  ) async {
    for (final ext in ['docx', 'xlsx', 'pptx']) {
      final host = _Remote()
        ..content = switch (ext) {
          'xlsx' => '行程\t人数\n港口\t2',
          'pptx' => '行程\n---\n港口',
          _ => '# 行程\n港口',
        };
      final item = {
        ...file('周末.$ext', 'c'),
        'preview': '行程',
        'source': 'e' * 32,
      };
      await tester.pumpWidget(view(item, host));
      await tester.pumpAndSettle();
      expect(host.reads, 0);
      await tester.tap(find.text('周末.$ext'));
      await tester.pumpAndSettle();
      expect(find.text('港口'), findsOneWidget);
      expect(host.reads, 1);
      await tester.pumpWidget(const SizedBox());
    }
  });
  test(
    'file publication keeps its host reference on replay without templates',
    () async {
      final row = DshChatRow({
        'node': <String, Object?>{
          'kind': 'assistant-step',
          'key': 'step',
          'visibility': 'visible',
          'data': <String, Object?>{
            'turn': 7,
            'status': 'settled',
            'blocks': [
              <String, Object?>{'kind': 'text', 'text': '文件做好了。'},
            ],
          },
        },
      });
      final batch = {
        'requestId': 'b',
        'items': [group],
      };
      expect(generatedChatMedia(batch, 'wrong'), isEmpty);
      final messages = await assistantCardReply(
        _Remote(),
        'room',
        'b',
        row,
        'reply',
        publications: generatedChatMedia(batch, 'b'),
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
      final card = saved.last.richMessage!;
      expect(card.isTemplate, isFalse);
      expect(card.file!.items.first.name, '清单.txt');
      expect(card.id, 'b' * 32);
      expect(saved.last.replyText(null), '[文件] 旅行包.zip');
      expect(RichMessage.read({...txt, 'name': '../bad'}), isNull);
      expect(
        RichMessage.read({
          ...group,
          'items': [group],
        }),
        isNull,
      );
    },
  );
  testWidgets('file menu and archive list do not transfer bytes', (
    tester,
  ) async {
    final host = _Remote();
    await tester.pumpWidget(view(group, host));
    await tester.pumpAndSettle();
    expect(find.text('打包下载'), findsOneWidget);
    await tester.tap(
      find.byWidgetPredicate((w) => w is RpIcon && w.name == 'more_h_wide'),
    );
    await tester.pumpAndSettle();
    expect(find.text('查看内容'), findsOneWidget);
    expect(find.text('下载'), findsOneWidget);
    expect(find.text('分享'), findsNothing);
    await tester.tap(find.text('查看内容'));
    await tester.pumpAndSettle();
    expect(find.text('清单.txt'), findsOneWidget);
    expect(host.reads, 0);
  });
  testWidgets(
    'one PDF thumbnail per immutable file, no transfer for text until tap',
    (tester) async {
      final host = _Remote();
      final paths = PathProviderPlatform.instance;
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp(),
      ))!;
      PathProviderPlatform.instance = _Paths(root.path);
      int renders = 0, exports = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(workspaceChannel, (call) async {
        if (call.method == 'exportResource') {
          exports++;
          expect(call.arguments['name'], '清单.txt');
          expect(
            File(call.arguments['path'] as String).readAsStringSync(),
            '海风',
          );
          return true;
        }
        expect(call.method, 'filePreview');
        renders++;
        return {
          'image': Uint8List.fromList(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
            ),
          ),
          'count': 2,
        };
      });
      addTearDown(() async {
        PathProviderPlatform.instance = paths;
        messenger.setMockMethodCallHandler(workspaceChannel, null);
        await root.delete(recursive: true);
      });
      Future<void> flush() async {
        for (int i = 0; i < 24; i++) {
          await tester.pump(const Duration(milliseconds: 80));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
        }
        await tester.pumpAndSettle();
      }

      for (int i = 0; i < 12; i++) await tester.pumpWidget(view(txt, host));
      expect(host.reads, 0);
      await tester.tap(find.text('清单.txt'));
      await flush();
      expect(find.text('海风'), findsOneWidget);
      await tester.tap(find.text('下载'));
      await flush();
      expect(exports, 1);
      expect(host.reads, 1);
      await tester.pumpWidget(const SizedBox());
      final pdf = file('正文.pdf', 'c');
      await tester.pumpWidget(view(pdf, host));
      await flush();
      for (int i = 0; i < 12; i++)
        await tester.pumpWidget(view(pdf, host, dark: i > 6));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view(pdf, host));
      await tester.pumpAndSettle();
      expect(renders, 1);
      expect(host.reads, 2);
      await tester.pumpWidget(view(file('更新.pdf', 'e'), host));
      await flush();
      expect(renders, 2);
      expect(host.reads, 3);
    },
  );
}
