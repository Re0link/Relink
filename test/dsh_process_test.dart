import 'dart:async';
import 'dart:ui' as ui show ImageByteFormat;

import 'package:relink/chat_display.dart';
import 'package:relink/chat_state.dart'
    show
        Conversation,
        Message,
        ReplyMode,
        decodeConversations,
        encodeConversations;
import 'package:relink/design_widgets.dart' show RoleAvatar;
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_process_activity.dart';
import 'package:relink/message_frame.dart' show MessageReplyActions;
import 'package:relink/dsh_process_icons.dart';
import 'package:relink/dsh_process_ui.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/dsh_timeline.dart';
import 'package:relink/message_timeline.dart';
import 'package:relink/role_catalog.dart' show previewRole;
import 'package:relink/reply_waiting.dart';
import 'package:relink/rich_message.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter_svg/flutter_svg.dart' show SvgPicture;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  testWidgets(
    'live group keeps only the latest title for 150 ms and closes immediately',
    (tester) async {
      DshJson row(String title, {bool closed = false}) => {
        'label': title,
        'data': <String, Object?>{'closed': closed},
      };
      final group = ValueNotifier<DshJson?>(row('分析'));
      addTearDown(group.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DshInlineProcessGroup(group: group, onTap: () {}),
          ),
        ),
      );
      group.value = row('读取');
      await tester.pump(const Duration(milliseconds: 90));
      group.value = row('搜索');
      await tester.pump(const Duration(milliseconds: 59));
      expect(find.text('分析'), findsOneWidget);
      expect(find.text('读取'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('搜索'), findsOneWidget);
      group.value = row('编辑');
      await tester.pump(const Duration(milliseconds: 10));
      group.value = row('已完成', closed: true);
      await tester.pump();
      expect(find.text('已完成'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('已完成'), findsOneWidget);
      expect(find.text('编辑'), findsNothing);
    },
  );

  testWidgets('process sheet keeps stage text evenly spaced between groups', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2.5;
    tester.view.physicalSize = const Size(900, 1980);
    addTearDown(tester.view.reset);
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    final start = DateTime.now().millisecondsSinceEpoch;
    DshJson stage(String text) => _row('stage', 'assistant-step', 66, {
      'turn': 9,
      'status': 'settled',
      'blocks': [
        {'kind': 'reasoning', 'text': '分析请求'},
        {'kind': 'text', 'text': text},
      ],
    });
    DshJson group(String key, String label, String member) => {
      'key': key,
      'label': label,
      'data': {'turn': 9, 'closed': true},
      'members': [
        {'kind': 'node', 'key': member},
      ],
    };
    const message = '好的，我会给你一张填写密钥的卡片。';
    nodes.apply({
      'cursor': {'epoch': 'spacing', 'version': 1},
      'snapshot': {
        'order': ['process', 'stage', 'tool'],
        'nodes': [
          _control(start, steps: 1, end: start + 1200),
          stage('\n\n$message'),
          _tool(start, done: true),
        ],
        'flow': [
          {'kind': 'node', 'key': 'process'},
          {'kind': 'group', 'key': 'a'},
          {'kind': 'node', 'key': 'stage', 'groupPart': 'response'},
          {'kind': 'group', 'key': 'b'},
        ],
        'groups': [group('a', '已完成分析', 'stage'), group('b', '已调用工具', 'tool')],
      },
    });
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: DshProcessCapsule(nodes.process(9)!))),
    );
    await tester.tap(find.byKey(const ValueKey('dsh-process-pill')));
    await tester.pumpAndSettle();
    final before = find.text('已完成分析');
    final after = find.text('已调用工具');
    double distance() =>
        tester.getCenter(after).dy - tester.getCenter(before).dy;
    final padded = distance();
    var version = 1;
    Future<void> update(String text) async {
      nodes.apply({
        'cursor': {'epoch': 'spacing', 'version': ++version},
        'changes': [
          {
            'version': version,
            'removed': [],
            'upserts': [stage(text)],
          },
        ],
      });
      await tester.pumpAndSettle();
    }

    await update(message);
    expect(padded, distance());
    expect(distance(), 78);
    final center = tester.getCenter(find.text(message)).dy;
    expect(
      center - tester.getCenter(before).dy,
      closeTo(tester.getCenter(after).dy - center, .1),
    );
    final header = tester.element(before);
    final render = tester.renderObject(before);
    final oldBuild = debugOnRebuildDirtyWidget, oldPaint = debugOnProfilePaint;
    final oldLayout = debugPrintLayouts, log = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (identical(e, header)) builds++;
    };
    debugOnProfilePaint = (r) {
      if (identical(r, render)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('Laying out') == true &&
          message!.contains(render.toStringShort()))
        layouts++;
    };
    try {
      for (var i = 0; i < 8; i++) {
        await update('\n\n阶段 $i');
        expect(find.text('阶段 $i'), findsOneWidget);
      }
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrintLayouts = oldLayout;
      debugPrint = log;
    }
    expect(tester.element(before), same(header));
    expect((builds, layouts, paints), (0, 0, 0));
    await update('\r\n  \r\n第一段\n\n第二段\r\n');
    expect(find.text('第一段\n\n第二段'), findsOneWidget);
    await update(' \n\n ');
    expect(distance(), 40);
  });

  testWidgets('context injection shows tool changes and follows its own row', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 792);
    addTearDown(tester.view.reset);
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    final start = DateTime.now().millisecondsSinceEpoch;
    DshJson injection(List<DshJson> content, {String? source}) => _row(
      'ctx',
      'context',
      66,
      {
        'source': source == null ? {'kind': 'tool-registry'} : {'name': source},
        'content': content,
      },
    );
    DshJson group() => {
      'key': 'g',
      'label': '正在分析请求',
      'data': {'turn': 9, 'closed': false},
      'members': [
        {'kind': 'node', 'key': 'ctx'},
        {'kind': 'node', 'key': 'tool'},
      ],
    };
    final added = {'type': 'tool-addition', 'toolName': 'generate_image'};
    final removed = {'type': 'tool-removal', 'toolName': 'custom_tool'};
    nodes.apply({
      'cursor': {'epoch': 'ctx', 'version': 1},
      'snapshot': {
        'order': ['process', 'ctx', 'tool'],
        'nodes': [
          _control(start, steps: 1),
          injection([added, removed]),
          _tool(start, name: 'list_services'),
        ],
        'flow': [
          {'kind': 'node', 'key': 'process'},
          {'kind': 'group', 'key': 'g'},
        ],
        'groups': [group()],
      },
    });
    var version = 1;
    Future<void> update(DshJson row) async {
      nodes.apply({
        'cursor': {'epoch': 'ctx', 'version': ++version},
        'changes': [
          {
            'version': version,
            'removed': [],
            'upserts': [row],
            if ((row['node'] as DshJson)['kind'] == 'tool-call')
              'groups': [group()],
          },
        ],
      });
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: DshProcessCapsule(nodes.process(9)!))),
    );
    await tester.tap(find.byKey(const ValueKey('dsh-process-pill')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    await tester.tap(find.text('正在分析请求').last);
    await tester.pump();
    final title = find.textContaining('上下文注入');
    expect(title, findsOneWidget);
    final details = find.byType(SelectableText);
    expect(details, findsNothing);
    await tester.tap(title);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    String content() => tester.widget<SelectableText>(details).data!;
    expect(content(), '新增工具 · 生成图片（generate_image）\n移除工具 · custom_tool');
    expect(find.text('上下文注入 · 工具变更'), findsOneWidget);
    final original = tester.widget(details);
    final element = tester.element(details);
    final render = tester.renderObject(details);
    final renderId = render.toStringShort();
    final oldBuild = debugOnRebuildDirtyWidget;
    final oldPaint = debugOnProfilePaint;
    final oldLayouts = debugPrintLayouts;
    final oldPrint = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (identical(e, element)) builds++;
    };
    debugOnProfilePaint = (r) {
      if (identical(r, render)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (line, {wrapWidth}) {
      if (line != null &&
          line.startsWith('Laying out') &&
          line.contains(renderId))
        layouts++;
    };
    try {
      for (var i = 0; i < 8; i++) {
        await update(
          _tool(start, name: 'list_services', argsRaw: '{"index":$i}'),
        );
      }
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrintLayouts = oldLayouts;
      debugPrint = oldPrint;
    }
    expect((builds, layouts, paints), (0, 0, 0));
    expect(tester.widget(details), same(original));
    await update(
      injection([
        {'type': 'text', 'text': '第一段'},
        {'type': 'text', 'text': '正文'},
        removed,
        {
          'type': 'file',
          'attachment': {'name': 'demo.txt', 'path': 'private'},
        },
        {'type': 'plugin-item', 'data': 'private'},
      ], source: '示例'),
    );
    expect(find.text('上下文注入 · 示例'), findsOneWidget);
    expect(
      content(),
      '第一段正文\n移除工具 · custom_tool\n文件 · demo.txt\n内容类型 · plugin-item',
    );
    await update(
      injection([
        {'type': 'text', 'text': '  '},
      ]),
    );
    expect(content(), '没有可显示的内容');
    await update(injection([for (var i = 0; i < 24; i++) added]));
    expect(content().split('\n'), hasLength(24));
    final scroll = find
        .ancestor(of: details, matching: find.byType(SingleChildScrollView))
        .first;
    final controller = tester.widget<SingleChildScrollView>(scroll).controller!;
    expect(controller.position.maxScrollExtent, greaterThan(0));
    controller.jumpTo(80);
    await tester.pump();
    await update(_tool(start, name: 'list_services', done: true));
    expect(controller.offset, 80);
    await update(
      injection([
        {
          'type': 'image',
          'attachment': {'name': 'preview.png'},
        },
        {'type': 'tool-addition', 'toolName': 'plugin.draw'},
      ]),
    );
    expect(content(), '图片 · preview.png\n新增工具 · plugin.draw');
    await update(injection([]));
    expect(content(), '没有可显示的内容');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'standard sheet keeps 36 commands in one native group and keeps the running glyph',
    (tester) async {
      tester.view.devicePixelRatio = 2.5;
      tester.view.physicalSize = const Size(900, 1980);
      addTearDown(tester.view.reset);
      final nodes = DshChatNodes();
      addTearDown(nodes.dispose);
      final start = DateTime.now().millisecondsSinceEpoch;
      final rows = [
        _control(start, steps: 36),
        _reason('Check the result.', live: false),
        for (int i = 0; i < 36; i++)
          _tool(
            start,
            key: 'c$i',
            seq: 67 + i,
            done: i != 35,
            argsRaw: i == 0
                ? '{"command":"node -e ${'word ' * 40}","timeoutMs":45000}'
                : '{"cmd":"pwd"}',
          ),
      ];
      final group = <String, Object?>{
        'key': 'g',
        'label': '正在运行命令',
        'activity': 'commands',
        'data': {
          'turn': 9,
          'closed': false,
          'summary': {'runningDetail': 'pwd'},
        },
        'members': [
          for (final row in rows.skip(1))
            {'kind': 'node', 'key': (row['node'] as DshJson)['key']},
        ],
      };
      nodes.apply({
        'cursor': {'epoch': 'group', 'version': 1},
        'snapshot': {
          'order': [for (final row in rows) (row['node'] as DshJson)['key']],
          'nodes': rows,
          'flow': [
            {'kind': 'node', 'key': 'process'},
            {'kind': 'group', 'key': 'g'},
          ],
          'groups': [group],
        },
      });
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: DshProcessCapsule(nodes.process(9)!))),
      );
      await tester.tap(find.byKey(const ValueKey('dsh-process-pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      final sheet = find.byKey(const ValueKey('dsh-process-sheet'));
      final h = tester.getRect(sheet);
      final running = find.text('正在运行命令 · pwd');
      expect(running, findsOneWidget);
      expect(find.text('运行命令'), findsNothing);
      final icons = find.descendant(
        of: sheet,
        matching: find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter is ProcessGlyphPainter &&
              (w.painter as ProcessGlyphPainter).glyph == ProcessGlyph.terminal,
        ),
      );
      final motion =
          (tester.widget<CustomPaint>(icons).painter as ProcessGlyphPainter)
              .motion!;
      expect(motion.isAnimating, isTrue);
      final label = tester.widget<Text>(running);
      for (var i = 0; i < 8; i++) {
        (nodes.flowGroup('g') as ValueNotifier<DshJson?>).value = {...group};
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.widget<Text>(running), same(label));
      }
      await tester.tap(running);
      await tester.pump();
      expect(motion.isAnimating, isFalse);
      expect(find.text('思考过程'), findsOneWidget);
      expect(find.text(' · pwd'), findsWidgets);
      expect(find.text(' · Check the result.'), findsOneWidget);
      expect(find.text('运行命令'), findsWidgets);
      var calls = 0;
      nodes.translate = (parts, locale) async {
        expect(locale, 'zh');
        calls++;
        return ['检查结果。'];
      };
      await tester.tap(find.text('思考过程'));
      await tester.pump();
      await tester.pump();
      expect(find.text('检查结果。'), findsOneWidget);
      expect(tester.getRect(sheet), h);
      await tester.tap(running);
      await tester.pump();
      expect(motion.isAnimating, isTrue);
      await tester.tap(running);
      await tester.pump();
      expect(find.text('检查结果。'), findsOneWidget);
      expect(calls, 1);
      await tester.tap(find.text('思考过程'));
      await tester.pump();
      final body = find.byKey(const ValueKey('process-scroll'));
      final command = find.byKey(const ValueKey('c4'));
      expect(find.text('运行命令').evaluate().length, lessThan(25));
      expect(
        find.descendant(of: body, matching: find.byType(Scrollable)),
        findsOneWidget,
      );
      final firstCommand = find.descendant(
        of: find.byKey(const ValueKey('c0')),
        matching: find.text('运行命令'),
      );
      await tester.tap(firstCommand);
      await tester.pump();
      expect(find.text('展开命令').hitTestable(), findsOneWidget);
      expect(find.textContaining('timeoutMs'), findsNothing);
      await tester.tap(find.text('查看原文'));
      await tester.pump();
      expect(find.textContaining('timeoutMs'), findsOneWidget);
      await tester.tap(find.text('返回详情'));
      await tester.pump();
      await tester.tap(firstCommand);
      await tester.pump();
      await tester.tap(
        find.descendant(of: command, matching: find.text('运行命令')),
      );
      await tester.pump();
      expect(find.text('工具返回的结果').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('工具返回的结果')).dy,
        greaterThan(tester.getBottomLeft(running).dy + 232),
      );
      expect(tester.getRect(sheet), h);
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: body, matching: find.byType(Scrollable)).first,
          )
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('c35')), findsOneWidget);
      position.jumpTo(0);
      await tester.pump();
      await tester.tap(running);
      await tester.pump();
      (nodes.flowGroup('g') as ValueNotifier<DshJson?>).value = {
        ...group,
        'label': '执行了命令',
        'data': {'turn': 9, 'closed': true},
      };
      await tester.pump();
      expect(motion.isAnimating, isFalse);
      expect(find.text('执行了命令'), findsOneWidget);
      final shortHeight = tester.getSize(find.text('执行了命令')).height;
      final longTitle = '已调用工具 · ${'查阅记忆、搜索资料、整理记录' * 12}';
      (nodes.flowGroup('g') as ValueNotifier<DshJson?>).value = {
        ...group,
        'label': longTitle,
        'data': {'turn': 9, 'closed': true},
      };
      for (final expanded in [false, true]) {
        await tester.pump();
        final header = find.text(longTitle);
        final label = tester.widget<Text>(header);
        expect(label.maxLines, 1);
        expect(label.overflow, TextOverflow.ellipsis);
        expect(tester.getSize(header).height, shortHeight);
        if (!expanded) await tester.tap(header);
      }
      for (final caption in ['思考过程', ' · Check the result.', '运行命令']) {
        final text = tester.widget<Text>(find.text(caption).first);
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
      }
      expect(tester.getRect(sheet), h);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'both modes use the process design and translate only the open reasoning row',
    (tester) async {
      addTearDown(tester.view.reset);
      final nodes = DshChatNodes();
      addTearDown(nodes.dispose);
      final start = DateTime.now().millisecondsSinceEpoch;
      final paragraphs = [
        for (var index = 0; index < 12; index++)
          'Check the evening weather before answering, note ${index + 1}.',
      ];
      final english = paragraphs.first;
      const chinese = '先查看今晚的天气，再回复。';
      nodes.apply({
        'cursor': {'epoch': 'process-sheet', 'version': 1},
        'snapshot': {
          'order': ['process', 'reason', 'tool'],
          'nodes': [
            _control(start, end: start + 500),
            _reason(paragraphs.join('\n\n'), live: false),
            _tool(start, done: true, name: 'web_search'),
          ],
        },
      });
      var requests = 0;
      var result = Completer<List<String>>();
      nodes.translate = (parts, locale) {
        expect(parts, paragraphs);
        requests++;
        return result.future;
      };

      for (final companion in [false, true]) {
        final ratio = companion ? 2.75 : 1.0;
        tester.view.devicePixelRatio = ratio;
        tester.view.physicalSize = const Size(382, 818) * ratio;
        await tester.pumpWidget(
          MaterialApp(
            theme: companion ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(
              body: Center(
                child: companion
                    ? DshTimeline(
                        chat: null,
                        coldHistory: nodes,
                        layout: ReplyMode.companion,
                        display: ChatDisplay.companionDefault,
                        companionMessages: const [
                          Message(
                            'marker',
                            '',
                            user: false,
                            companionGroup: 'batch',
                            batch: 'batch',
                            processTurn: 9,
                          ),
                          Message(
                            'message',
                            '你好',
                            user: false,
                            companionGroup: 'batch',
                            batch: 'batch',
                          ),
                        ],
                      )
                    : DshProcessCapsule(nodes.process(9)!),
              ),
            ),
          ),
        );
        await tester.tap(
          companion
              ? find.bySemanticsLabel('查看本轮思考与工具调用')
              : find.byKey(const ValueKey('dsh-process-pill')),
        );
        await tester.pumpAndSettle();
        final sheet = find.byKey(const ValueKey('dsh-process-sheet'));
        final title = find.text('思考与工具调用');
        final rule = find.byKey(const ValueKey('dsh-process-header-rule'));
        final reason = find.text('思考过程');
        final tool = find.text('搜索网页');
        final rail = find.byKey(const ValueKey('dsh-process-step-rail'));
        final close = find.bySemanticsLabel('关闭思考与工具调用');
        expect(tester.getSize(sheet).height, closeTo(818 * .68, .01));
        expect(tester.getCenter(title).dx, 191);
        expect(rule, findsNothing);
        expect(close, findsNothing);
        expect(tester.getTopLeft(reason).dx, 52);
        expect(tester.getCenter(tool).dy - tester.getCenter(reason).dy, 40);
        expect(
          tester.getSize(rail).width * ratio,
          closeTo(ratio.round(), .001),
        );
        final glyphs = find.descendant(
          of: sheet,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint && widget.painter is ProcessGlyphPainter,
          ),
        );
        expect(
          tester.widgetList<CustomPaint>(glyphs).map((icon) => icon.size.width),
          [15.5, 16.5],
        );
        expect(tester.getSize(rail).height, 6);
        expect(find.text('翻译'), findsNothing);
        expect(requests, companion ? 1 : 0);

        await tester.tap(reason);
        await tester.pumpAndSettle();
        final detail = find.descendant(
          of: sheet,
          matching: find.byType(SingleChildScrollView),
        );
        expect(tester.getSize(detail).height, 168);
        expect(tester.getSize(rail).height, 174);
        expect(tester.getTopLeft(find.text(english)).dx, 52);
        expect(
          tester.getCenter(find.text('翻译中')).dy,
          tester.getCenter(reason).dy,
        );
        expect(find.text('翻译中'), findsOneWidget);
        expect(find.text(english), findsOneWidget);
        if (companion) {
          result.completeError(Exception('provider unavailable'));
          await tester.pumpAndSettle();
          expect(find.text('翻译失败，点「翻译」重试'), findsOneWidget);
          expect(find.text(english), findsOneWidget);
          result = Completer<List<String>>();
          await tester.tap(find.text('翻译'));
          await tester.pump();
          result.completeError(TimeoutException('timeout'));
          await tester.pumpAndSettle();
          expect(find.text('翻译超时，点「翻译」重试'), findsOneWidget);
          expect(find.text(english), findsOneWidget);
          expect(find.text(chinese), findsNothing);
        } else {
          result.complete([chinese, ...paragraphs.skip(1)]);
          await tester.pumpAndSettle();
          expect(find.text(chinese), findsOneWidget);
          expect(find.text(english), findsNothing);
          await tester.tap(find.text('原文'));
          await tester.pumpAndSettle();
          expect(find.text(english), findsOneWidget);
          await tester.tap(find.text('翻译'));
          await tester.pumpAndSettle();
          expect(find.text(chinese), findsOneWidget);
          expect(requests, 1);
          result = Completer<List<String>>();
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(requests, 3);
    },
  );

  testWidgets('assistant bubbles fit short Markdown and bound long replies', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 900);
    addTearDown(tester.view.reset);
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    const short = '你好！可以帮你。';
    final long = '长回复在到达消息区的边缘时会自然地换行。' * 5;
    final replies = {'short': short, 'long': long};
    nodes.apply({
      'cursor': {'epoch': 'bubble-widths', 'version': 1},
      'snapshot': {
        'order': replies.keys.toList(),
        'nodes': [
          for (final (index, entry) in replies.entries.indexed)
            _row(entry.key, 'assistant-step', index + 1, {
              'turn': index + 1,
              'status': 'settled',
              'blocks': [
                {'kind': 'text', 'text': entry.value},
              ],
            }),
        ],
        'markdown': {
          for (final entry in replies.entries)
            entry.key: [
              {
                'index': 0,
                'retain': 0,
                'blocks': [
                  {
                    'key': 0,
                    'type': 'paragraph',
                    'children': [
                      {'type': 'text', 'value': entry.value},
                    ],
                  },
                ],
              },
            ],
        },
      },
    });
    for (final social in [false, true]) {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: null,
                coldHistory: nodes,
                display: ChatDisplay(social: social, showAvatars: true),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder body(String text) => find.text(text, findRichText: true);
      Rect bubble(String text) => tester.getRect(
        find.ancestor(of: body(text), matching: find.byType(InkWell)),
      );
      final shortBubble = bubble(short);
      final longBubble = bubble(long);
      final padding = social ? 28 : 30;
      expect(
        shortBubble.width,
        closeTo(tester.getSize(body(short)).width + padding, .01),
      );
      expect(shortBubble.width, lessThan(longBubble.width));
      expect(longBubble.left, shortBubble.left);
      expect(tester.getRect(find.byType(RoleAvatar).first).left, 12);
      expect(longBubble.right, lessThanOrEqualTo(390 - 12));
      expect(longBubble.height, greaterThan(shortBubble.height * 2));
    }
  });

  testWidgets(
    'each companion bubble has a half-pixel avatar rim and keeps its spacing',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.reset);
      final start = DateTime(2026, 12, 10, 10);
      final messages = [
        for (var index = 0; index < 6; index++)
          Message(
            'companion-$index',
            index == 0 || index == 2
                ? 'A long message for wrapping. ' * 3
                : '好',
            user: index < 2 || index >= 4,
            companionGroup: 'spacing',
            sentAt: start.add(Duration(minutes: index == 5 ? 10 : index)),
          ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: null,
                companionMessages: messages,
                companionDisplay: AlwaysStoppedAnimation(
                  ChatDisplay.companionDefault.copyWith(showAvatars: true),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder row(int index) => find.byKey(ValueKey('companion-$index'));
      Rect bubble(int index) => tester.getRect(
        find.descendant(
          of: row(index),
          matching: find.byKey(const ValueKey('message-bubble-content')),
        ),
      );
      Finder avatar(int index) =>
          find.descendant(of: row(index), matching: find.byType(RoleAvatar));
      for (final (index, message) in messages.indexed) {
        final avatarFinder = avatar(index);
        expect(tester.widget<RoleAvatar>(avatarFinder).showBorder, isFalse);
        expect(tester.widget<RoleAvatar>(avatarFinder).shape.radius, .10);
        final face = tester.getRect(avatarFinder);
        final body = bubble(index);
        expect(face.size, const Size.square(38));
        expect(face.top, body.top);
        expect(message.user ? 390 - face.right : face.left, 12);
        expect(
          message.user ? face.left - body.right : body.left - face.right,
          8,
        );
      }
      expect(tester.getTopLeft(avatar(0)).dy, 12);
      expect(bubble(0).left, 58);
      expect(390 - bubble(2).right, 58);
      expect(bubble(0).width, 390 - 116);
      expect(bubble(2).width, 390 - 116);
      for (final index in [1, 3]) {
        final text = find.descendant(of: row(index), matching: find.text('好'));
        expect(
          bubble(index).width,
          closeTo(tester.getSize(text).width + (index == 1 ? 30 : 31.5), .01),
        );
      }
      for (var index = 1; index <= 4; index++) {
        expect(bubble(index).top - bubble(index - 1).bottom, 11);
      }
      final anchor = tester.getRect(
        find.byKey(const ValueKey('message-time-anchor')),
      );
      expect(anchor.top - bubble(4).bottom, 17);
      expect(bubble(5).top - anchor.bottom, 13);
    },
  );

  testWidgets(
    'companion bubbles keep send order and reuse the inline thought',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'companion-process');
      addTearDown(chat.dispose);
      final start = DateTime.now().millisecondsSinceEpoch;
      final rows = [
        _row('wire-input', 'user', 64, {
          'source': {'rpcId': 'first'},
          'content': [
            {'type': 'text', 'text': '未拆的批次'},
          ],
        }),
        _control(start, steps: 1, end: start + 1200),
        _tool(start, done: true),
        _row('wire-answer', 'assistant-step', 68, {
          'turn': 9,
          'status': 'settled',
          'blocks': [
            {'kind': 'text', 'text': '最终回复二\n\n未拆的正文'},
          ],
        }),
      ];
      chat.nodes.apply({
        'cursor': {'epoch': 'companion', 'version': 1},
        'snapshot': {
          'order': rows.map((row) => (row['node'] as DshJson)['key']).toList(),
          'nodes': rows,
          'flow': [
            {'kind': 'node', 'key': 'wire-input'},
            {'kind': 'node', 'key': (rows[1]['node'] as DshJson)['key']},
            {'kind': 'group', 'key': 'companion-tools'},
            {'kind': 'node', 'key': 'wire-answer', 'groupPart': 'response'},
          ],
          'groups': [
            {
              'key': 'companion-tools',
              'label': '执行了命令',
              'activity': 'commands',
              'members': [
                {'kind': 'node', 'key': (rows[2]['node'] as DshJson)['key']},
              ],
              'data': {'turn': 9, 'closed': true},
            },
          ],
        },
      });
      const initial = [
        Message('first', '第一条输入', user: true, companionGroup: 'group'),
        Message(
          'process',
          '',
          user: false,
          companionGroup: 'group',
          processTurn: 9,
        ),
        Message(
          'stage',
          '阶段回复',
          user: false,
          companionGroup: 'group',
          batch: 'first',
        ),
        Message(
          'early',
          '最终回复一',
          user: false,
          companionGroup: 'group',
          batch: 'first',
        ),
        Message('extra', '插话', user: true, companionGroup: 'group'),
      ];
      Widget page(List<Message> messages) => ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DshTimeline(chat: chat, companionMessages: messages),
          ),
        ),
      );
      await tester.pumpWidget(page(initial));
      await tester.pumpAndSettle();
      final capsule = find.bySemanticsLabel('查看本轮思考与工具调用');
      final existing = tester.element(capsule);
      final extra = find.text('插话');
      final first = find.text('第一条输入');
      expect(find.text('未拆的批次'), findsNothing);
      expect(
        find.byKey(const ValueKey('dsh-assistant-turn:9:0')),
        findsNothing,
      );
      expect(find.textContaining('未拆的正文'), findsNothing);
      expect(find.text('阶段回复'), findsOneWidget);
      expect(find.byKey(const ValueKey('dsh-process-pill')), findsNothing);
      expect(find.text('TA 运行命令'), findsNothing);
      Rect bubble(Finder text) => tester.getRect(
        find.ancestor(
          of: text,
          matching: find.byKey(const ValueKey('message-bubble-content')),
        ),
      );
      expect(bubble(find.text('阶段回复')).top - bubble(first).bottom, 11);
      expect(
        tester.getCenter(extra).dy,
        greaterThan(tester.getCenter(find.text('最终回复一')).dy),
      );
      await tester.pumpWidget(
        page([
          ...initial,
          const Message(
            'late',
            '',
            user: false,
            companionGroup: 'group',
            batch: 'first',
            companionBubble: (step: 'wire-answer', index: 0),
          ),
        ]),
      );
      expect(
        tester
            .widgetList<ReplyArrival>(find.byType(ReplyArrival))
            .where((a) => a.animate),
        hasLength(1),
      );
      expect(find.text('最终回复二'), findsOneWidget);
      final earlier = tester.getCenter(find.text('阶段回复'));
      final latest = tester.getCenter(find.text('最终回复二'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getCenter(find.text('阶段回复')), earlier);
      expect(tester.getCenter(find.text('最终回复二')).dy, lessThan(latest.dy));
      await tester.pumpAndSettle();
      expect(tester.element(capsule), same(existing));
      expect(
        tester.getCenter(find.text('最终回复二')).dy,
        greaterThan(tester.getCenter(extra).dy),
      );
      final nextReply = _row('plain-answer', 'assistant-step', 71, {
        'turn': 10,
        'step': 1,
        'status': 'settled',
        'blocks': [
          {'kind': 'text', 'text': '助手模式正文'},
        ],
      });
      chat.nodes.apply({
        'cursor': {'epoch': 'companion', 'version': 2},
        'changes': [
          {
            'version': 2,
            'order': [...chat.nodes.order.value, 'plain-answer'],
            'removed': [],
            'upserts': [nextReply],
            'flow': [
              for (final entry in chat.nodes.assistantFlow.value!)
                {
                  'kind': entry.group ? 'group' : 'node',
                  'key': entry.key,
                  if (entry.part != null) 'groupPart': entry.part,
                },
              {'kind': 'node', 'key': 'plain-answer', 'groupPart': 'response'},
            ],
          },
        ],
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('dsh-assistant-turn:9:0')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('dsh-assistant-turn:10:0')),
        findsOneWidget,
      );
      expect(find.text('助手模式正文', findRichText: true), findsOneWidget);
      expect(find.bySemanticsLabel('查看本轮思考与工具调用'), findsOneWidget);
      expect(tester.element(capsule), same(existing));

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                layout: ReplyMode.companion,
                display: ChatDisplay.companionDefault,
                companionMessages: [
                  ...initial.take(2),
                  const Message(
                    'reference',
                    '',
                    user: false,
                    companionGroup: 'group',
                    batch: 'first',
                    companionBubble: (step: 'wire-answer', index: 0),
                  ),
                  ...initial.skip(2),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final header = find.bySemanticsLabel('查看本轮思考与工具调用');
      expect(header, findsOneWidget);
      final stage = find.text('最终回复二');
      final bounds = tester.getRect(header);
      expect(bubble(stage).contains(bounds.topLeft), isTrue);
      final label = find.descendant(of: header, matching: find.text('思考'));
      final arrow = find.descendant(
        of: header,
        matching: find.byType(SvgPicture),
      );
      expect(tester.getSize(arrow), const Size.square(10.5));
      expect(tester.getTopLeft(label).dx - tester.getTopRight(arrow).dx, 3.5);
      expect(tester.widget<Text>(label).style!.fontSize, 12);
      expect(tester.getTopLeft(stage).dy - tester.getBottomLeft(label).dy, 5);
      expect(
        find.descendant(of: header, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      expect(bubble(find.text('最终回复一')).width, bubble(stage).width);
      final original = tester.widget(label);
      final process = chat.nodes.process(9)!;
      final steps = process.entries.value.length;
      final render = tester.renderObject(label);
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts;
      final oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget == original || element.widget is DshTimeline)
          builds++;
      };
      debugOnProfilePaint = (object) {
        if (object == render) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (line, {wrapWidth}) {
        if (line != null &&
            line.startsWith('Laying out') &&
            line.contains(render.toStringShort())) {
          layouts++;
        }
      };
      try {
        for (var i = 1; i <= 3; i++) {
          chat.nodes.apply({
            'cursor': {'epoch': 'companion', 'version': 2 + i},
            'changes': [
              {
                'version': 2 + i,
                'removed': [],
                'upserts': [
                  _tool(start, key: 'extra-$i', seq: 72 + i, done: true),
                ],
              },
            ],
          });
          await tester.pump();
          expect(process.entries.value.length, steps + i);
          expect(tester.widget(label), same(original));
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
      }
      expect((builds, layouts, paints), (0, 0, 0));
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dsh-process-sheet')), findsOneWidget);
      expect(find.textContaining('运行命令'), findsNothing);
      await tester.tap(find.text('执行了命令'));
      await tester.pumpAndSettle();
      expect(find.textContaining('运行命令'), findsWidgets);
    },
  );

  testWidgets('card preparation only updates the live portrait', (
    tester,
  ) async {
    final chat = DshChat(_UnusedRemote(), 'named-card-process');
    addTearDown(chat.dispose);
    final start = DateTime.now().millisecondsSinceEpoch;
    var version = 1;
    const name = 'relink_rich_card';
    chat.nodes.apply({
      'cursor': {'epoch': 'named-card', 'version': version},
      'snapshot': {
        'order': ['process', 'tool'],
        'nodes': [_control(start), _tool(start, name: name)],
      },
    });
    void update(DshJson row) {
      chat.nodes.apply({
        'cursor': {'epoch': 'named-card', 'version': ++version},
        'changes': [
          {
            'version': version,
            'upserts': [row],
            'removed': [],
            'order': ['process', 'tool'],
          },
        ],
      });
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: chat,
            companionMessages: const [
              Message(
                'status',
                '',
                user: false,
                companionGroup: 'turn',
                processTurn: 9,
              ),
            ],
          ),
        ),
      ),
    );
    final activity = chat.nodes.process(9)!.companionActivity;
    expect(activity.value.tool, isNull);
    expect(activity.value.label, isNull);
    expect(find.byType(DshProcessCapsule), findsNothing);
    var updates = 0;
    activity.addListener(() => updates++);
    final result = _tool(
      start,
      name: name,
      done: true,
      output:
          '{"marker":"sample","templateName":"旅行卡","pendingStatus":"正在找照片"}',
    );
    update(result);
    await tester.pump();
    expect(activity.value.label, '正在找照片');
    expect(updates, 1);
    for (var i = 0; i < 6; i++) {
      update(result);
      await tester.pump();
    }
    expect(updates, 1);
    expect(find.textContaining('正在找照片'), findsNothing);
    update(_control(start, end: start + 1200, steps: 1));
    await tester.pump();
    expect(activity.value.live, isFalse);
    expect(activity.value.label, isNull);
    expect(updates, 2);
    expect(find.textContaining('旅行卡'), findsNothing);
    expect(find.byType(DshProcessCapsule), findsNothing);
  });

  testWidgets(
    'older page keeps its anchor and ignores a new tail while loading',
    (tester) async {
      final remote = _PagedRemote();
      final chat = DshChat(remote, 'prepend');
      addTearDown(chat.dispose);
      void send(int start, int end, int version) {
        chat.nodes.apply({
          'cursor': {'epoch': 'prepend', 'version': version},
          'snapshot': {
            'facts': {'hasMore': start > 0},
            'order': [for (var i = start; i < end; i++) 'u$i'],
            'nodes': [
              for (var i = start; i < end; i++)
                _row('u$i', 'user', i, {
                  'content': [
                    {'type': 'text', 'text': '旧消息 $i'},
                  ],
                }),
            ],
          },
        });
      }

      send(30, 70, 1);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                readingInset: 96,
                layout: ReplyMode.assistant,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final list = find.byType(CustomScrollView);
      final pos = tester.widget<CustomScrollView>(list).controller!.position;
      expect(remote.loads, 0);
      await tester.fling(list, const Offset(0, 260), 7500);
      for (var i = 0; i < 75; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(remote.loads, 1);
      final spinner = find.byType(HistoryProgress);
      expect(spinner, findsOneWidget);
      expect(tester.getCenter(spinner).dy, greaterThan(96));
      final anchor = find.text('旧消息 30');
      final y = tester.getTopLeft(anchor).dy;
      final before = pos.pixels;
      send(30, 71, 2);
      await tester.pump();
      expect(spinner, findsOneWidget);
      expect(tester.getTopLeft(anchor).dy, closeTo(y, 1));
      send(0, 71, 3);
      await tester.pumpAndSettle();
      expect(spinner, findsNothing);
      expect(tester.getTopLeft(anchor).dy, closeTo(y, 1));
      await tester.drag(list, const Offset(0, 250));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CustomScrollView>(list).controller!.position.pixels,
        lessThan(before - 150),
      );
      expect(remote.loads, 1);
    },
  );

  testWidgets(
    'short companion page can pull earlier history after repeated switches',
    (tester) async {
      final remote = _PagedRemote();
      final chat = DshChat(remote, 'older');
      addTearDown(chat.dispose);
      final rows = [
        _row('user', 'user', 1, {
          'content': [
            {'type': 'text', 'text': '你好'},
          ],
        }),
        _row('answer', 'assistant-step', 2, {
          'turn': 1,
          'status': 'settled',
          'blocks': [
            {'kind': 'text', 'text': '你好呀'},
          ],
        }),
      ];
      chat.nodes.apply({
        'cursor': {'epoch': 'older', 'version': 1},
        'snapshot': {
          'facts': {'hasMore': true},
          'order': ['user', 'answer'],
          'nodes': rows,
        },
      });
      for (var i = 0; i < 6; i++) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: chat,
                  readingInset: 100,
                  layout: i.isEven ? ReplyMode.assistant : ReplyMode.companion,
                  display: i.isEven
                      ? const ChatDisplay()
                      : ChatDisplay.companionDefault,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(remote.loads, 0);
      final scroll = find.byType(CustomScrollView);
      for (int i = 0; i < 4; i++) {
        await tester.drag(scroll, const Offset(0, 180));
        await tester.pump(const Duration(milliseconds: 32));
        expect(find.byType(HistoryProgress), findsOneWidget);
      }
      expect(remote.loads, 1);
      chat.nodes.apply({
        'cursor': {'epoch': 'older', 'version': 2},
        'snapshot': {
          'facts': {'hasMore': true, 'historyLoadStatus': 'error'},
          'order': ['user', 'answer'],
          'nodes': rows,
        },
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(find.textContaining('未能加载'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(HistoryProgress), findsNothing);
      await tester.drag(scroll, const Offset(0, 180));
      await tester.pump(const Duration(milliseconds: 32));
      expect(remote.loads, 2);
      expect(find.byType(HistoryProgress), findsOneWidget);
      chat.nodes.apply({
        'cursor': {'epoch': 'older', 'version': 3},
        'snapshot': {
          'facts': {'hasMore': false, 'historyLoadStatus': 'error'},
          'order': ['user', 'answer'],
          'nodes': rows,
        },
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('未能加载'), findsNothing);
      expect(find.byType(HistoryProgress), findsNothing);
      await chat.older();
      await tester.drag(scroll, const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(remote.loads, 2);
    },
  );

  testWidgets(
    'repeated layout switches keep assistant history draggable and use current chrome',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'history');
      addTearDown(chat.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final start = DateTime.now().millisecondsSinceEpoch;
      final rows = <DshJson>[];
      for (var turn = 1; turn <= 40; turn++) {
        final answer = {
          'turn': turn,
          'step': 1,
          'status': 'settled',
          'blocks': [
            {'kind': 'text', 'text': '第 $turn 条消息。你好呀，刚收到你的消息。有什么想聊的吗？'},
          ],
        };
        final seq = turn * 5;
        rows.addAll([
          _row('u$turn', 'user', seq, {
            'source': {'rpcId': 'batch$turn'},
            'content': [
              {'type': 'text', 'text': '你好'},
            ],
          }),
          _row(
            'p$turn',
            'turn-process',
            seq + 1,
            {'turn': turn, 'toolCallCount': 1, 'subagentCount': 0},
            location: {
              'kind': 'turn',
              'turn': {
                'turn': turn,
                'status': 'closed',
                'start': {'time': start},
                'end': {'time': start + 3300},
              },
            },
          ),
          _row('r$turn', 'assistant-step', seq + 2, {
            'turn': turn,
            'step': 1,
            'status': 'settled',
            'blocks': [
              {'kind': 'reasoning', 'text': '想一想'},
            ],
          }),
          _row('a$turn', 'assistant-step', seq + 3, answer),
          _row('t$turn', 'turn-tail', seq + 4, {
            'turn': turn,
            'closing': answer,
          }),
        ]);
        (rows.last['node'] as DshJson)['groupTree'] = 'turn';
      }
      chat.nodes.apply({
        'cursor': {'epoch': 'history', 'version': 1},
        'snapshot': {
          'order': [for (final row in rows) (row['node'] as DshJson)['key']],
          'nodes': rows,
          'flow': [
            for (final row in rows)
              {
                'kind': 'node',
                'key': (row['node'] as DshJson)['key'],
                if ((row['node'] as DshJson)['kind'] == 'assistant-step')
                  'groupPart':
                      ((row['node'] as DshJson)['key'] as String).startsWith(
                        'r',
                      )
                      ? 'reasoning'
                      : 'response',
              },
          ],
        },
      });
      final list = find.byType(CustomScrollView);
      for (var i = 0; i < 8; i++) {
        final mode = i.isEven ? ReplyMode.assistant : ReplyMode.companion;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DshTimeline(
                  chat: chat,
                  readingInset: 120,
                  layout: mode,
                  display: i.isEven
                      ? const ChatDisplay()
                      : ChatDisplay.companionDefault,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final pos = tester.widget<CustomScrollView>(list).controller!.position;
        final pill = find.byKey(const ValueKey('dsh-process-pill'));
        final thinking = find.bySemanticsLabel('查看本轮思考与工具调用');
        expect(pill, i.isEven ? findsWidgets : findsNothing);
        expect(thinking, i.isEven ? findsNothing : findsWidgets);
        expect(
          find.byType(MessageReplyActions),
          i.isEven ? findsWidgets : findsNothing,
        );
        if (i < 7) continue;
        final before = pos.pixels;
        await tester.drag(list, const Offset(0, 320));
        await tester.pumpAndSettle();
        expect(pos.pixels, lessThan(before - 100), reason: 'switch $i');
      }
    },
  );

  testWidgets('assistant grouped replies keep the process under one heading', (
    tester,
  ) async {
    final chat = DshChat(_UnusedRemote(), 'choices');
    addTearDown(chat.dispose);
    final start = DateTime.now().millisecondsSinceEpoch;
    final nodes = [
      _row(
        'input',
        'user',
        64,
        {
          'source': {'rpcId': 'batch'},
          'content': [
            {'type': 'text', 'text': '测试选项'},
          ],
        },
        location: {
          'kind': 'step',
          'turn': {'turn': 9},
        },
      ),
      _control(start, steps: 1, end: start + 1900),
      _reason('查看选择', live: false),
      _tool(start, done: true, name: 'relink_choices'),
    ];
    chat.nodes.apply({
      'cursor': {'epoch': 'choices', 'version': 1},
      'snapshot': {
        'order': nodes.map((row) => (row['node'] as DshJson)['key']).toList(),
        'nodes': nodes,
      },
    });
    final card = RichMessage.read({
      'type': 'choices',
      'kind': 'reply',
      'id': '123456789abc',
      'title': '选哪个？',
      'options': ['散步', '听歌'],
    })!;
    Future<void> display(
      ReplyMode mode, {
      bool restored = false,
      bool cardFirst = false,
    }) async {
      final group = restored ? 'chat' : 'card-reply:batch';
      final rows = [
        if (restored)
          Message(
            'user',
            '测试选项',
            user: true,
            companionGroup: group,
            batch: 'batch',
          ),
        if (!restored)
          Message(
            'marker',
            '',
            user: false,
            companionGroup: group,
            batch: 'batch',
            processTurn: 9,
          ),
        if (!cardFirst)
          Message(
            'before',
            '这是选项',
            user: false,
            companionGroup: group,
            batch: 'batch',
          ),
        Message(
          'choices',
          '',
          user: false,
          companionGroup: group,
          batch: 'batch',
          richMessage: card,
        ),
        Message(
          'after',
          '选好就告诉我',
          user: false,
          companionGroup: group,
          batch: 'batch',
        ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                layout: mode,
                companionMessages: rows,
                display: mode == ReplyMode.assistant
                    ? const ChatDisplay(names: true)
                    : ChatDisplay.companionDefault,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final pill = find.byKey(const ValueKey('dsh-process-pill'));
    void checkAssistant(String first) {
      expect(pill, findsOneWidget);
      final heading = find.text(previewRole.name);
      expect(heading, findsOneWidget);
      final bubble = find.ancestor(
        of: find.text(first),
        matching: find.byKey(const ValueKey('message-bubble-content')),
      );
      expect(
        tester.getBottomLeft(heading).dy,
        lessThan(tester.getTopLeft(pill).dy),
      );
      expect(find.descendant(of: bubble, matching: pill), findsOneWidget);
      expect(
        tester.getBottomLeft(pill).dy,
        lessThan(tester.getTopLeft(find.text(first)).dy),
      );
      expect(find.text('选好就告诉我'), findsOneWidget);
    }

    await display(ReplyMode.assistant);
    checkAssistant('这是选项');
    await display(ReplyMode.assistant, cardFirst: true);
    checkAssistant('选哪个？');
    await display(ReplyMode.companion, restored: true);
    expect(pill, findsNothing);
    await display(ReplyMode.assistant, restored: true);
    checkAssistant('这是选项');
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('准备对话卡片'), findsOneWidget);
    expect(processToolActivity('relink_choices').glyph, ProcessGlyph.choices);
  });

  testWidgets(
    'a card keeps its thought in the reply and never adds a centered status',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final nodes = DshChatNodes();
      addTearDown(nodes.dispose);
      final start = DateTime.now().millisecondsSinceEpoch;
      nodes.apply({
        'cursor': {'epoch': 'card-caption', 'version': 1},
        'snapshot': {
          'order': ['older-process', 'older-reason', 'process', 'reason'],
          'nodes': [
            _row(
              'older-process',
              'turn-process',
              60,
              {'turn': 8, 'toolCallCount': 0},
              location: {
                'kind': 'turn',
                'turn': {
                  'turn': 8,
                  'status': 'closed',
                  'start': {'time': start - 1000},
                  'end': {'time': start - 500},
                },
              },
            ),
            _row('older-reason', 'assistant-step', 61, {
              'turn': 8,
              'status': 'settled',
              'blocks': [
                {'kind': 'reasoning', 'text': '上一轮的思考'},
              ],
            }),
            _control(start, end: start + 1000),
            _reason('这一轮的思考', live: false),
          ],
        },
      });
      const oldMarker = Message(
        'old-status',
        '',
        user: false,
        companionGroup: 'chat',
        processTurn: 8,
        batch: 'older',
      );
      const marker = Message(
        'card-status',
        '',
        user: false,
        companionGroup: 'chat',
        processTurn: 9,
        batch: 'card',
      );
      const card = Message(
        'card',
        '',
        user: false,
        companionGroup: 'chat',
        batch: 'card',
        richMessage: RichMessage.card(
          id: '123456789abc',
          templateId: 'redpacket',
          name: '红包',
          title: '买杯奶茶',
          note: '',
        ),
      );
      Widget scene(List<Message> messages) => MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: null,
            coldHistory: nodes,
            companionMessages: messages,
          ),
        ),
      );
      const olderBody = Message(
        'old-text',
        '上一轮',
        user: false,
        companionGroup: 'chat',
        batch: 'older',
      );
      const body = Message(
        'body',
        '红包给你发了',
        user: false,
        companionGroup: 'chat',
        batch: 'card',
      );
      const replies = [oldMarker, olderBody, marker, body];
      await tester.pumpWidget(scene(replies));
      await tester.pumpAndSettle();
      final thinking = find.bySemanticsLabel('查看本轮思考与工具调用');
      expect(thinking, findsNWidgets(2));
      final olderLine = tester.element(thinking.first);
      await tester.pumpWidget(
        scene([...replies, Message.fromJson(card.toJson())]),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('发了一个红包'), findsNothing);
      expect(find.textContaining('正在包红包'), findsNothing);
      expect(thinking, findsNWidgets(2));
      expect(tester.element(thinking.first), same(olderLine));
      await tester.tap(thinking.last);
      await tester.pumpAndSettle();
      expect(find.text('思考与工具调用'), findsOneWidget);
      await tester.tap(find.text('思考过程'));
      await tester.pumpAndSettle();
      expect(find.text('这一轮的思考'), findsOneWidget);
      expect(find.text('上一轮的思考'), findsNothing);
    },
  );

  testWidgets(
    'a plain companion reply skips thinking and its first timestamp',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'companion-short-voice');
      addTearDown(chat.dispose);
      final start = DateTime(2026, 12, 13, 20, 7);
      final time = start.millisecondsSinceEpoch;
      chat.nodes.apply({
        'cursor': {'epoch': 'activity', 'version': 1},
        'snapshot': {
          'order': ['background', 'input', 'process'],
          'nodes': [
            _row('background', 'assistant-step', 1, {
              'turn': 8,
              'status': 'settled',
              'time': time - const Duration(minutes: 10).inMilliseconds,
              'blocks': [
                {'kind': 'reasoning', 'text': '只有隐藏的推理'},
              ],
            }),
            _row('input', 'user', 64, {
              'source': {'rpcId': 'batch'},
              'time': time,
              'content': [
                {'type': 'text', 'text': '第一句话'},
              ],
            }),
            _control(time),
          ],
        },
      });
      final messages = ValueNotifier<List<Message>>([
        Message(
          'batch',
          '第一句话',
          user: true,
          companionGroup: 'group',
          sentAt: start,
        ),
        const Message(
          'activity',
          '',
          user: false,
          companionGroup: 'group',
          processTurn: 9,
        ),
      ]);
      addTearDown(messages.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: messages,
                builder: (_, rows, _) =>
                    DshTimeline(chat: chat, companionMessages: rows),
              ),
            ),
          ),
        ),
      );
      final indicator = find.bySemanticsLabel('查看本轮思考与工具调用');
      final times = find.byKey(const ValueKey('message-time-anchor'));
      await tester.pump(const Duration(milliseconds: 320));
      expect(indicator, findsNothing);
      expect(times, findsNothing);

      chat.nodes.apply({
        'cursor': {'epoch': 'activity', 'version': 2},
        'changes': [
          {
            'version': 2,
            'order': ['background', 'input', 'process', 'answer'],
            'upserts': [
              _control(time, end: time + 800),
              _row('answer', 'assistant-step', 66, {
                'turn': 9,
                'status': 'settled',
                'blocks': [
                  {'kind': 'text', 'text': '直接回复'},
                ],
              }),
            ],
            'removed': [],
          },
        ],
      });
      messages.value = [
        ...messages.value,
        Message(
          'reply',
          '',
          user: false,
          companionGroup: 'group',
          companionBubble: (step: 'answer', index: 0),
          sentAt: start.add(const Duration(seconds: 1)),
        ),
      ];
      await tester.pump();
      final reply = find.text('直接回复');
      expect(reply, findsOneWidget);
      expect(indicator, findsNothing);
      expect(times, findsNothing);

      messages.value = [
        ...messages.value,
        Message(
          'next',
          '后来发的消息',
          user: true,
          companionGroup: 'group',
          sentAt: start.add(const Duration(minutes: 5, seconds: 1)),
        ),
      ];
      await tester.pump();
      expect(times, findsOneWidget);
      expect(
        tester.getRect(times).top,
        greaterThan(tester.getRect(reply).bottom),
      );
      expect(indicator, findsNothing);
    },
  );

  testWidgets('reopened companion batches hide only their own raw DSH rows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 900);
    addTearDown(tester.view.reset);
    final chat = DshChat(_UnusedRemote(), 'mixed-history');
    addTearDown(chat.dispose);
    DshJson input(String id, int seq, int turn, String text) => _row(
      'wire-$id',
      'user',
      seq,
      {
        'source': {'rpcId': id},
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
      location: {
        'kind': 'step',
        'turn': {'turn': turn},
      },
    );
    DshJson answer(int seq, int turn, String text) =>
        _row('answer-$turn', 'assistant-step', seq, {
          'turn': turn,
          'status': 'settled',
          'blocks': [
            {'kind': 'text', 'text': text},
          ],
        });
    final start = DateTime.now().millisecondsSinceEpoch;
    final nodes = [
      input('batch', 64, 9, '合并发送的原文'),
      _control(start, steps: 1, end: start + 500),
      _tool(start, done: true),
      answer(68, 9, '已经拆成气泡\n\n尚未发出的回复'),
      input('normal', 70, 10, '助手输入'),
      answer(74, 10, '{"reply":"助手原样"}'),
    ];
    chat.nodes.apply({
      'cursor': {'epoch': 'mixed', 'version': 1},
      'snapshot': {
        'order': nodes.map((row) => (row['node'] as DshJson)['key']).toList(),
        'nodes': nodes,
      },
    });
    const local = [
      Message(
        'batch',
        '第一条',
        user: true,
        companionGroup: 'group',
        batch: 'batch',
      ),
      Message(
        'extra',
        '第二条',
        user: true,
        companionGroup: 'group',
        batch: 'batch',
      ),
      Message(
        'split',
        '',
        user: false,
        companionGroup: 'group',
        batch: 'batch',
        companionBubble: (step: 'answer-9', index: 0),
      ),
    ];
    Widget page(List<Message> rows) => ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: DshTimeline(chat: chat, companionMessages: rows),
        ),
      ),
    );
    await tester.pumpWidget(page(local));
    await tester.pumpAndSettle();
    final capsule = find.bySemanticsLabel('查看本轮思考与工具调用');
    final element = tester.element(capsule);
    expect(find.text('第二条'), findsOneWidget);
    expect(
      tester.getCenter(find.text('第二条')).dy,
      lessThan(tester.getCenter(capsule).dy),
    );
    expect(find.text('已经拆成气泡'), findsOneWidget);
    expect(find.textContaining('合并发送的原文', findRichText: true), findsNothing);
    expect(find.textContaining('尚未发出的回复', findRichText: true), findsNothing);
    expect(find.text('助手输入'), findsOneWidget);
    expect(find.textContaining('助手原样', findRichText: true), findsOneWidget);

    final saved = encodeConversations([
      Conversation('mixed', '角色', [
        local[0],
        local[1],
        const Message(
          'companion-process:batch',
          '',
          user: false,
          companionGroup: 'group',
          batch: 'batch',
          processTurn: 9,
        ),
        local[2],
        const Message('placeholder', '', user: false),
      ]),
    ]);
    expect(saved, isNot(contains('已经拆成气泡')));
    final rows = decodeConversations(saved).single.messages;
    expect(rows.map((row) => row.id), [
      'batch',
      'extra',
      'companion-process:batch',
      'split',
    ]);
    await tester.pumpWidget(page(rows));
    await tester.pumpAndSettle();
    expect(tester.element(capsule), same(element));
    expect(find.text('已经拆成气泡'), findsOneWidget);
    expect(find.textContaining('尚未发出的回复', findRichText: true), findsNothing);
    expect(find.textContaining('助手原样', findRichText: true), findsOneWidget);
  });

  testWidgets('DSH streams one capsule and updates the open process in place', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(382, 812);
    addTearDown(tester.view.reset);
    final chat = DshChat(_UnusedRemote(), 'process');
    addTearDown(chat.dispose);
    final start = DateTime.now().millisecondsSinceEpoch;
    final history = [
      for (var i = 0; i < 64; i++)
        _row('history-$i', 'user', i, {
          'content': [
            {'type': 'text', 'text': '之前的消息 $i'},
          ],
        }),
    ];
    final input = _row('input', 'user', 64, {
      'content': [
        {'type': 'text', 'text': '新的问题'},
      ],
    });
    const initialReason = '实时思考';
    final nodes = [...history, input, _control(start), _reason(initialReason)];
    var version = 1;
    chat.nodes.apply({
      'cursor': {'epoch': 'process', 'version': version},
      'snapshot': {
        'order': nodes.map((r) => (r['node'] as DshJson)['key']).toList(),
        'nodes': nodes,
      },
    });
    void update(List<DshJson> rows, {List<String>? order}) {
      chat.nodes.apply({
        'cursor': {'epoch': 'process', 'version': ++version},
        'changes': [
          {
            'version': version,
            'upserts': rows,
            'removed': [],
            ...?order == null ? null : {'order': order},
          },
        ],
      });
    }

    const screenKey = ValueKey('process-pixels');
    await tester.pumpWidget(
      RepaintBoundary(
        key: screenKey,
        child: ProviderScope(
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(body: DshTimeline(chat: chat)),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    final pill = find.byKey(const ValueKey('dsh-process-pill'));
    final timeline = find.byType(MessageTimeline);
    final capsule = find.byType(DshProcessCapsule);
    final caption = find.textContaining('思考中 ');
    expect(capsule, findsOneWidget);
    expect(caption, findsWidgets);
    expect(tester.getSize(pill).height, 30);
    expect(find.text(initialReason), findsNothing);
    final process = chat.nodes.process(9)!;
    final firstSummary = process.summary.value;
    final firstEntries = process.entries.value;
    final mountedCapsule = tester.element(capsule);
    final glyph = find.descendant(of: pill, matching: find.byType(SvgPicture));
    expect(tester.getSize(glyph), const Size.square(10.5));
    expect(
      tester.getTopLeft(caption.last).dx - tester.getTopRight(glyph).dx,
      closeTo(3.5, .01),
    );

    var activityChanges = 0;
    chat.nodes.liveProcess.addListener(() => activityChanges++);
    process.companionActivity.addListener(() => activityChanges++);
    var capsuleBuilds = 0;
    var outerBuilds = 0;
    var rowBuilds = 0;
    var glyphPaints = 0;
    var historyPaints = 0;
    final liveGlyph = tester.renderObject(glyph);
    final historyText = tester.renderObject(find.text('之前的消息 63'));
    final oldDebug = debugOnRebuildDirtyWidget;
    final oldPaint = debugOnProfilePaint;
    debugOnProfilePaint = (renderObject) {
      if (identical(renderObject, liveGlyph)) glyphPaints++;
      if (identical(renderObject, historyText)) historyPaints++;
    };
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (!builtOnce) return;
      if (element.widget is DshProcessCapsule) capsuleBuilds++;
      if (element.widget is DshTimeline || element.widget is MessageTimeline)
        outerBuilds++;
      if (element.widget.runtimeType.toString() == '_DshRow') rowBuilds++;
    };
    var text = initialReason;
    try {
      for (var i = 0; i < 6; i++) {
        update([
          _reason({'retain': text.length, 'append': '。'}),
        ]);
        text += '。';
        await tester.pump(const Duration(milliseconds: 110));
      }
    } finally {
      debugOnRebuildDirtyWidget = oldDebug;
      debugOnProfilePaint = oldPaint;
    }
    expect(process.entries.value, same(firstEntries));
    expect(process.summary.value, same(firstSummary));
    expect([outerBuilds, rowBuilds, capsuleBuilds], [0, 0, 0]);
    expect([glyphPaints, historyPaints], [0, 0]);
    expect(activityChanges, 0);

    await tester.tap(pill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final title = find.text('思考与工具调用');
    expect(title, findsOneWidget);
    final header = find.ancestor(of: title, matching: find.byType(Stack)).first;
    final activityGlyph = find.byWidgetPredicate(
      (widget) =>
          widget is CustomPaint && widget.painter is ProcessGlyphPainter,
    );
    expect(find.descendant(of: header, matching: activityGlyph), findsNothing);
    expect(find.byKey(const ValueKey('dsh-process-header-rule')), findsNothing);
    expect(find.text(text), findsNothing);
    final reasoningHeader = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('思考中'),
    );
    expect(reasoningHeader, findsOneWidget);
    final reasoningButton = find.ancestor(
      of: reasoningHeader,
      matching: find.byType(InkWell),
    );
    final reasoningGlyph = find.descendant(
      of: reasoningButton,
      matching: activityGlyph,
    );
    expect(tester.getSize(reasoningButton).height, 40);
    expect(tester.getSize(reasoningGlyph), const Size.square(15.5));
    final bulb = tester.widget<CustomPaint>(reasoningGlyph).painter;
    expect((bulb as ProcessGlyphPainter).glyph, ProcessGlyph.thought);
    expect(
      tester.getTopLeft(reasoningHeader).dx -
          tester.getTopRight(reasoningGlyph).dx,
      closeTo(14.25, .01),
    );
    final headerElement = tester.element(reasoningHeader);
    var headerBuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (builtOnce && identical(element, headerElement)) headerBuilds++;
    };
    try {
      for (var i = 0; i < 6; i++) {
        update([
          _reason({'retain': text.length, 'append': '。'}),
        ]);
        text += '。';
        await tester.pump(const Duration(milliseconds: 16));
      }
    } finally {
      debugOnRebuildDirtyWidget = oldDebug;
    }
    expect(headerBuilds, 0);
    expect(find.text(text), findsNothing);
    final sample = tester.getCenter(reasoningButton) + const Offset(36, 0);
    Future<int?> rowPixel() => tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(screenKey),
      );
      final image = boundary.toImageSync();
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return bytes.getUint32(
          (sample.dy.floor() * image.width + sample.dx.floor()) * 4,
        );
      } finally {
        image.dispose();
      }
    });

    final idlePixel = await rowPixel();
    final press = await tester.startGesture(sample);
    await tester.pump(const Duration(milliseconds: 150));
    expect(await rowPixel(), idlePixel);
    await press.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(await rowPixel(), idlePixel);
    expect(find.text(text), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(text)).dx,
      tester.getTopLeft(reasoningHeader).dx,
    );
    final dialogScroll = find
        .descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        )
        .first;
    final scroll = tester.state<ScrollableState>(dialogScroll);
    update([
      _reason({'retain': text.length, 'append': '新内容'}),
    ]);
    await tester.pump();
    expect(find.text('${text}新内容'), findsOneWidget);
    expect(tester.state<ScrollableState>(dialogScroll), same(scroll));

    final order = [
      ...nodes.map((r) => (r['node'] as DshJson)['key'] as String),
      'tool',
      'answer',
    ];
    update([
      _reason('${text}新内容', live: false),
      _tool(start),
      _control(start, steps: 1),
      _row('answer', 'assistant-step', 68, {
        'turn': 9,
        'status': 'running',
        'blocks': <DshJson>[],
      }),
    ], order: order);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('运行命令…'), findsOneWidget);
    final toolIcon = find.descendant(of: pill, matching: activityGlyph).first;
    final painter =
        tester.widget<CustomPaint>(toolIcon).painter! as ProcessGlyphPainter;
    expect(painter.glyph, ProcessGlyph.terminal);
    expect(painter.motion!.isAnimating, isTrue);
    expect(find.text('运行命令'), findsOneWidget);
    ProcessGlyphPainter toolPainter() =>
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.ancestor(
                      of: find.text('运行命令'),
                      matching: find.byType(InkWell),
                    ),
                    matching: find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is ProcessGlyphPainter,
                    ),
                  ),
                )
                .painter!
            as ProcessGlyphPainter;
    expect(toolPainter().glyph, ProcessGlyph.terminal);
    final rowMotion = toolPainter().motion!;
    expect(rowMotion.isAnimating, isTrue);
    update([_tool(start)]);
    await tester.pump();
    expect(toolPainter().motion, same(rowMotion));
    final runningTool = find.ancestor(
      of: find.text('运行命令'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(runningTool).height, 40);
    final toolLabel = tester.widget<Text>(find.text('运行命令'));
    expect(toolLabel.maxLines, 1);
    expect(toolLabel.style!.fontWeight, FontWeight.w400);
    expect(
      tester.getSize(find.descendant(of: runningTool, matching: activityGlyph)),
      const Size.square(16.5),
    );
    final toolGlyph = tester.renderObject(
      find.descendant(
        of: runningTool,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is ProcessGlyphPainter,
        ),
      ),
    );
    var toolPaints = 0;
    var neighboringTextPaints = 0;
    final neighboringText = tester.renderObject(find.text('${text}新内容'));
    debugOnProfilePaint = (renderObject) {
      if (identical(renderObject, toolGlyph)) toolPaints++;
      if (identical(renderObject, neighboringText)) neighboringTextPaints++;
    };
    try {
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    } finally {
      debugOnProfilePaint = oldPaint;
    }
    expect([toolPaints, neighboringTextPaints], [4, 0]);
    await tester.tap(find.text('运行命令'));
    await tester.pump();
    expect(find.text('pwd'), findsOneWidget);
    expect(find.text('{"cmd":"pwd"}'), findsNothing);
    await tester.tap(find.text('查看原文'));
    await tester.pump();
    expect(find.text('{"cmd":"pwd"}'), findsOneWidget);
    await tester.tap(find.text('返回详情'));
    await tester.pump();

    update([_tool(start, done: true, failed: true)]);
    await tester.pump(const Duration(milliseconds: 350));
    final waiting = find.textContaining('等待模型回复 · 已用');
    expect(waiting, findsWidgets);
    final heldCapsule = tester.widget(capsule);
    final heldTimeline = tester.widget(timeline);
    var publications = 0;
    void countSummary() => publications++;
    process.summary.addListener(countSummary);
    for (var i = 0; i < 10; i++) {
      update([_tool(start, done: true, failed: true)]);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(publications, 0);
    expect(tester.widget(capsule), same(heldCapsule));
    expect(tester.widget(timeline), same(heldTimeline));
    expect(tester.state<ScrollableState>(dialogScroll), same(scroll));
    update([
      _row('answer', 'assistant-step', 68, {
        'turn': 9,
        'status': 'running',
        'blocks': [
          {'kind': 'text', 'text': '角色的正式回复'},
        ],
      }),
    ]);
    await tester.pump();
    expect(waiting, findsNothing);
    expect(publications, 1);
    process.summary.removeListener(countSummary);
    update([
      _tool(start, done: true, failed: true),
      _control(start, steps: 1, end: start + 3200),
      _row('answer', 'assistant-step', 68, {
        'turn': 9,
        'status': 'settled',
        'blocks': [
          {'kind': 'text', 'text': '角色的正式回复'},
        ],
      }),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('工具返回的结果'), findsOneWidget);
    expect(find.textContaining('0.4s'), findsNothing);
    expect(find.text('失败'), findsOneWidget);
    expect(
      tester.getCenter(find.text('失败')).dy,
      tester.getCenter(find.text('运行命令')).dy,
    );
    expect(rowMotion.isAnimating, isFalse);
    expect(toolPainter().motion, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('思考 3.2s · 1 步'), findsOneWidget);
    expect(find.text('角色的正式回复'), findsOneWidget);
    expect(find.text('工具返回的结果'), findsNothing);
    expect(tester.element(capsule), same(mountedCapsule));
    expect(tester.element(timeline), isNotNull);
    expect(glyph, findsOneWidget);
    expect(find.descendant(of: pill, matching: activityGlyph), findsNothing);
    expect(
      tester.getTopLeft(pill).dy,
      lessThan(tester.getTopLeft(find.text('角色的正式回复')).dy),
    );
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('思考过程'), findsOneWidget);
    expect(find.text('${text}新内容'), findsNothing);
    expect(find.text('工具返回的结果'), findsNothing);
    final collapsedReason = find.ancestor(
      of: find.text('思考过程'),
      matching: find.byType(InkWell),
    );
    expect(
      tester.getCenter(runningTool).dy - tester.getCenter(collapsedReason).dy,
      40,
    );
  });

  test('CUA actions describe the actual gesture, key and application', () {
    ProcessActivity action(String method, [DshJson params = const {}]) =>
        processCuaActivity({'method': method, 'params': params});
    expect(processToolActivity('functions.cua_run_code'), (
      label: '执行操控脚本',
      glyph: ProcessGlyph.code,
    ));
    expect(action('findApps', {'query': '日历'}), (
      label: '查找「日历」',
      glyph: ProcessGlyph.search,
    ));
    expect(action('getApp', {'selector': '相册'}), (
      label: '打开「相册」',
      glyph: ProcessGlyph.openApp,
    ));
    expect(
      action('getApp', {'selector': 'com.example.calendar'}).label,
      '打开应用',
    );
    expect(action('getCapabilities').glyph, ProcessGlyph.sliders);
    expect(action('listWindows').glyph, ProcessGlyph.windows);
    expect(action('listApps').glyph, ProcessGlyph.apps);
    expect(action('getState').glyph, ProcessGlyph.scan);
    expect(action('screenshot').glyph, ProcessGlyph.camera);
    expect(action('click').glyph, ProcessGlyph.tap);
    expect(action('click', {'holdMs': 800}), (
      label: '长按屏幕 0.8 秒',
      glyph: ProcessGlyph.hold,
    ));
    expect(action('invoke').glyph, ProcessGlyph.pointer);
    expect(action('typeText', {'text': 'private'}), (
      label: '输入文字',
      glyph: ProcessGlyph.keyboard,
    ));
    expect(action('setValue').glyph, ProcessGlyph.edit);
    expect(action('pressKey', {'key': 'Back'}).label, '返回上一页');
    expect(action('pressKey', {'key': 'Space'}).glyph, ProcessGlyph.key);
    expect(action('drag', {'fromX': 0, 'fromY': 310, 'toX': 20, 'toY': 710}), (
      label: '向下滑动',
      glyph: ProcessGlyph.down,
    ));
    expect(action('scroll', {'deltaLinesY': 6}), (
      label: '向上滚动',
      glyph: ProcessGlyph.up,
    ));
    expect(action('scroll', {'deltaLinesX': -6}), (
      label: '向右滚动',
      glyph: ProcessGlyph.right,
    ));
    expect(action('drag', {'fromX': 9, 'fromY': 1, 'toX': 2, 'toY': 1}), (
      label: '向左滑动',
      glyph: ProcessGlyph.left,
    ));
    expect(action('drag').label, '滑动界面');
    expect(action('nextMethod').label, 'nextMethod');
    expect(processCuaActivity(null).label, '操作界面');
  });

  testWidgets('CUA dispatch rows reuse arguments and preserve each operation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(410, 1200);
    addTearDown(tester.view.reset);
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    const start = 100000;
    const script =
        '''{"code":"await cua.findApps('日历'); const app = await cua.getApp('日历'); await app.getWindows()"}''';
    DshJson row(int version, {String app = '日历'}) {
      final row = _tool(
        start,
        done: true,
        name: 'cua_run_code',
        argsRaw: script,
        output: '结果 $version',
      );
      final root =
          ((row['node'] as DshJson)['data'] as DshJson)['root'] as DshJson;
      final inputs = [
        '{"method":"findApps","params":{"query":"日历"}}',
        '{"method":"getCapabilities","params":{}}',
        '{"method":"getApp","params":{"selector":"$app"}}',
        '{"method":"listWindows","params":{"appHandle":"opaque"}}',
      ];
      root['subCalls'] = [
        for (var i = 0; i < inputs.length; i++)
          {
            'callId': 'child$i',
            'name': 'cua',
            if (version == 1)
              'argsRaw': inputs[i]
            else ...{
              'kind': 'tool-result',
              'call': {'argsRaw': inputs[i]},
              if (i == 3) 'isError': true,
            },
          },
      ];
      return row;
    }

    nodes.apply({
      'cursor': {'epoch': 'cua', 'version': 1},
      'snapshot': {
        'order': ['process', 'tool'],
        'nodes': [_control(start, steps: 1, end: start + 3200), row(1)],
      },
    });
    Future<void> update(int version, {String app = '日历'}) async {
      nodes.apply({
        'cursor': {'epoch': 'cua', 'version': version},
        'changes': [
          {
            'version': version,
            'upserts': [row(version, app: app)],
            'removed': [],
          },
        ],
      });
      await tester.pump();
    }

    var decodes = 0;
    debugOnToolArgumentDecode = () => decodes++;
    addTearDown(() => debugOnToolArgumentDecode = null);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: DshProcessCapsule(nodes.process(9)!))),
    );
    await tester.tap(find.byKey(const ValueKey('dsh-process-pill')));
    await tester.pumpAndSettle();
    expect(decodes, 0);
    await tester.tap(find.text('执行操控脚本'));
    await tester.pump();
    expect(decodes, 5);
    for (final title in ['查找「日历」', '检查操控能力', '打开「日历」', '查看应用窗口']) {
      expect(find.text(title), findsOneWidget);
    }
    await update(2);
    final search = tester.widget<Text>(find.text('查找「日历」'));
    for (var i = 3; i <= 101; i++) {
      await update(i);
      expect(tester.widget<Text>(find.text('查找「日历」')), same(search));
    }
    expect(find.text('结果 101'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    await tester.tap(find.text('打开「日历」'));
    await tester.pumpAndSettle();
    expect(find.text('getApp'), findsOneWidget);
    await tester.tap(find.text('查看原文').last);
    await tester.pumpAndSettle();
    expect(find.text('cua'), findsOneWidget);
    expect(decodes, 5);
    await update(102, app: '相册');
    expect(find.text('打开「相册」'), findsOneWidget);
    expect(
      find.text('{"method":"getApp","params":{"selector":"相册"}}'),
      findsOneWidget,
    );
    expect(decodes, 6);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('思考 3.2s · 1 步'), findsOneWidget);
  });

  test('DSH tool families have their own activity glyph', () {
    const families = {
      ProcessGlyph.file: ['read', 'read_mcp_resource', 'web_fetch'],
      ProcessGlyph.folder: [
        'list_files',
        'working_directory',
        'list_mcp_resources',
        'eleckoi_list_toolsets',
      ],
      ProcessGlyph.search: [
        'grep',
        'glob',
        'workspace_inspect',
        'eleckoi_grep_setting_files',
        'eleckoi_glob_variables',
      ],
      ProcessGlyph.image: ['read_image', 'image_gen'],
      ProcessGlyph.write: ['write', 'eleckoi_create_setting_file'],
      ProcessGlyph.edit: ['edit', 'apply_patch', 'eleckoi_apply_setting_patch'],
      ProcessGlyph.terminal: [
        'bash',
        'pwsh',
        'shell_command',
        'exec_command',
        'functions.exec_command',
        'write_stdin',
        'terminal_read',
      ],
      ProcessGlyph.code: ['run_code'],
      ProcessGlyph.jobs: ['job_output', 'job_list', 'job_kill'],
      ProcessGlyph.webSearch: [
        'web_search',
        'eleckoi_web_search',
        'eleckoi_native_web_search_bridge',
      ],
      ProcessGlyph.browser: ['computer_use'],
      ProcessGlyph.plan: [
        'todo_write',
        'create_goal',
        'update_goal',
        'get_goal',
        'workflow',
        'update_roleplay_plan',
      ],
      ProcessGlyph.question: [
        'ask_user_question',
        'request_user_input',
        'request_permissions',
      ],
      ProcessGlyph.team: [
        'subagent',
        'subagent_fork',
        'send_message',
        'interrupt_agent',
        'list_agents',
      ],
      ProcessGlyph.calendar: [
        'schedule_create',
        'schedule_list',
        'schedule_view',
        'schedule_edit',
      ],
      ProcessGlyph.book: [
        'skill',
        'eleckoi_read_setting_files',
        'eleckoi_describe_toolset',
        'worldbook.search',
      ],
      ProcessGlyph.memory: ['memory.search'],
      ProcessGlyph.state: [
        'eleckoi_read_variables',
        'eleckoi_apply_variable_patch',
      ],
      ProcessGlyph.message: ['eleckoi_roleplay_reply'],
      ProcessGlyph.tool: [
        'mcp__other__lookup',
        'request_plugin_install',
        'list_available_plugins_to_install',
        'eleckoi_call_capability',
        '',
      ],
    };
    for (final family in families.entries) {
      for (final name in family.value) {
        expect(processToolActivity(name).glyph, family.key, reason: name);
      }
    }
    expect(processToolActivity('exec_command').label, '运行命令');
    expect(
      processToolActivity('mcp__other__lookup').label,
      'mcp__other__lookup',
    );
  });

  testWidgets(
    'long process lists mount visible rows and scroll tool output locally',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(382, 812);
      addTearDown(tester.view.reset);
      final chat = DshChat(_UnusedRemote(), 'long-process');
      addTearDown(chat.dispose);
      final start = DateTime.now().millisecondsSinceEpoch;
      final longOutput = List.generate(200, (line) => '结果第 $line 行').join('\n');
      final rows = [
        _control(start, steps: 150, end: start + 3200),
        for (var i = 0; i < 150; i++)
          _tool(
            start,
            done: true,
            key: 'tool-$i',
            seq: 67 + i,
            output: i == 0 ? longOutput : '工具短输出',
          ),
      ];
      chat.nodes.apply({
        'cursor': {'epoch': 'long-process', 'version': 1},
        'snapshot': {
          'order': ['process', for (var i = 0; i < 150; i++) 'tool-$i'],
          'nodes': rows,
        },
      });
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: DshTimeline(chat: chat)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dsh-process-pill')));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      final list = find.descendant(of: sheet, matching: find.byType(ListView));
      final panel = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      expect(find.text('运行命令').evaluate().length, lessThan(25));
      expect(
        find.descendant(
          of: list,
          matching: find.byKey(const ValueKey('tool-149')),
        ),
        findsNothing,
      );
      expect(find.text(longOutput), findsNothing);
      await tester.tap(find.text('运行命令').first);
      await tester.pumpAndSettle();
      final detail = find.descendant(
        of: sheet,
        matching: find.byType(SingleChildScrollView),
      );
      expect(tester.getSize(detail).height, 168);
      final detailScroll = tester
          .widget<SingleChildScrollView>(detail)
          .controller!;
      final panelOffset = panel.position.pixels;
      await tester.drag(detail, const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(detailScroll.offset, greaterThan(100));
      expect(panel.position.pixels, panelOffset);
      panel.position.jumpTo(3000);
      await tester.pumpAndSettle();
      expect(find.text('思考与工具调用'), findsOneWidget);
      expect(
        find.descendant(
          of: list,
          matching: find.byKey(const ValueKey('tool-0')),
        ),
        findsNothing,
      );
      expect(find.text('运行命令').evaluate().length, lessThan(30));
    },
  );

  testWidgets(
    'the process capsule keeps its social inset with reduced motion',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'social');
      addTearDown(chat.dispose);
      final start = DateTime.now().millisecondsSinceEpoch;
      final nodes = [_control(start), _reason('加载中的思考')];
      chat.nodes.apply({
        'cursor': {'epoch': 'motion', 'version': 1},
        'snapshot': {
          'order': ['process', 'reason'],
          'nodes': nodes,
        },
      });
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: const MediaQueryData(
                size: Size(382, 812),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: DshTimeline(
                chat: chat,
                display: const ChatDisplay(
                  social: true,
                  bubbles: false,
                  showAvatars: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final pill = find.byKey(const ValueKey('dsh-process-pill'));
      expect(
        find.descendant(of: pill, matching: find.byType(SvgPicture)),
        findsOneWidget,
      );
      expect(tester.getSize(pill).height, 30);
      expect(
        tester.getTopLeft(pill).dx,
        greaterThan(const ChatDisplay().avatarSize),
      );
      chat.nodes.apply({
        'cursor': {'epoch': 'motion', 'version': 2},
        'changes': [
          {
            'version': 2,
            'upserts': [_tool(start)],
            'removed': [],
            'order': ['process', 'reason', 'tool'],
          },
        ],
      });
      await tester.pump();
      await tester.tap(pill);
      await tester.pumpAndSettle();
      final terminalPainters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<ProcessGlyphPainter>()
          .where((painter) => painter.glyph == ProcessGlyph.terminal);
      expect(terminalPainters, hasLength(2));
      expect(
        terminalPainters.map((painter) => painter.motion),
        everyElement(isNull),
      );
    },
  );

  testWidgets(
    'closing the process sheet keeps the keyboard hidden and the draft intact',
    (tester) async {
      final chat = DshChat(_UnusedRemote(), 'process-ime');
      final focus = FocusNode();
      final draft = TextEditingController(text: '这段草稿还在');
      addTearDown(chat.dispose);
      addTearDown(focus.dispose);
      addTearDown(draft.dispose);
      final now = DateTime.now().millisecondsSinceEpoch;
      chat.nodes.apply({
        'cursor': {'epoch': 'ime', 'version': 1},
        'snapshot': {
          'order': ['process', 'reason'],
          'nodes': [
            _control(now, end: now + 1200),
            _reason('已完成的思考', live: false),
          ],
        },
      });
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(child: DshTimeline(chat: chat)),
                  TextField(controller: draft, focusNode: focus),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final hideFirst in [true, false]) {
        await tester.showKeyboard(find.byType(TextField));
        draft.selection = const TextSelection(baseOffset: 2, extentOffset: 4);
        await tester.pump();
        expect(focus.hasFocus, isTrue);
        if (hideFirst) tester.testTextInput.hide();
        tester.testTextInput.log.clear();
        await tester.tap(find.byKey(const ValueKey('dsh-process-pill')));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(
          tester.testTextInput.log.where(
            (call) => call.method == 'TextInput.show',
          ),
          isEmpty,
        );
        expect(draft.text, '这段草稿还在');
        expect(
          draft.selection,
          const TextSelection(baseOffset: 2, extentOffset: 4),
        );
      }
    },
  );
}

DshJson _row(
  String key,
  String kind,
  num seq,
  DshJson data, {
  DshJson? location,
}) => {
  'node': {
    'key': key,
    'kind': kind,
    'visibility': 'visible',
    'anchorSeq': seq,
    'data': data,
    if (location != null) 'location': location,
  },
};

DshJson _control(int start, {int steps = 0, int? end}) => _row(
  'process',
  'turn-process',
  65,
  {'turn': 9, 'toolCallCount': steps, 'subagentCount': 0},
  location: {
    'kind': 'turn',
    'turn': {
      'turn': 9,
      'status': end == null ? 'open' : 'closed',
      'start': {'time': start},
      if (end != null) 'end': {'time': end},
    },
  },
);

DshJson _reason(Object value, {bool live = true}) =>
    _row('reason', 'assistant-step', 66, {
      'turn': 9,
      'status': live ? 'running' : 'settled',
      'blocks': [
        {'kind': 'reasoning', 'text': value},
      ],
    });

DshJson _tool(
  int start, {
  bool done = false,
  bool failed = false,
  String key = 'tool',
  int seq = 67,
  String output = '工具返回的结果',
  String argsRaw = '{"cmd":"pwd"}',
  String name = 'exec_command',
}) => _row(
  key,
  'tool-call',
  seq,
  {
    'root': {
      'name': name,
      'callId': key,
      if (!done) ...{'phase': 'start', 'time': start + 600, 'argsRaw': argsRaw},
      if (done) ...{
        'kind': 'tool-result',
        if (failed) 'isError': true,
        'time': start + 1000,
        'callTime': start + 600,
        'call': {'name': name, 'argsRaw': argsRaw},
        'content': [
          {'type': 'text', 'text': output},
        ],
      },
    },
  },
  location: {
    'kind': 'step',
    'turn': {'turn': 9},
  },
);

class _UnusedRemote implements DshRemote {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PagedRemote extends _UnusedRemote {
  int loads = 0;
  @override
  Future<void> loadOlderChat(String sessionId) async {
    loads++;
  }
}
