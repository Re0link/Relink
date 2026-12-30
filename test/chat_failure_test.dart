import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:relink/chat_failure_ui.dart';
import 'package:relink/chat_attachment.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/reply_failure.dart';
import 'package:relink/dsh_timeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/main.dart';

class _Store extends PreviewStore {
  @override
  Future<void> save(Map<String, Object?> changed) async {}
}

class _Remote implements DshRemote {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _State extends ChatState {
  _State(this.session, {bool grouped = false, bool failed = true})
    : super(
        _Store(),
        saved: const {'open': 'room'},
        chats: [
          Conversation(
            'room',
            '小测',
            [
              if (grouped) ...const [
                Message(
                  'input',
                  '你好呀',
                  user: true,
                  companionGroup: 'g',
                  batch: 'input',
                ),
                Message(
                  'marker',
                  '',
                  user: false,
                  companionGroup: 'g',
                  batch: 'input',
                  processTurn: 7,
                ),
                Message(
                  'part',
                  '保留这段回答',
                  user: false,
                  companionGroup: 'g',
                  batch: 'input',
                ),
              ],
            ],
            failures: failed ? const {'input': ReplyFailure.failed} : const {},
            dshSession: 's',
            dshOrigin: 'test',
          ),
        ],
      );
  final retries = <DshChatRow>[];
  @override
  Future<void> restartDsh(
    DshChat source,
    DshChatRow input, {
    String? replacement,
    int? replacementPart,
    List<ChatAttachment>? attachments,
    VoidCallback? onAccepted,
  }) async {
    retries.add(input);
  }

  final DshChat session;
  @override
  DshChat? officialChat(String? id) => id == 's' ? session : null;
  @override
  String? get notice => 'DSH 结束了这次回复（error）';
}

void main() {
  for (final path in ['process', 'error', 'more', 'alone', 'hidden', 'older']) {
    testWidgets('delete interrupted reply and reopen via $path', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.rp.preview/keyboard'),
        (_) async => null,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final session = DshChat(_Remote(), 's');
      addTearDown(session.dispose);
      session.messageActions.value = true;
      final spec = {'turn': 7, 'inlineReasoning': true};
      DshJson row(String key, String kind, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'groupTree': kind == 'user' ? 'exchange' : 'turn',
          'data': data,
          'location': {
            'turn': {
              'turn': 7,
              'status': 'closed',
              'start': {'time': 1000},
              'end': {
                'time': 1100,
                'data': {
                  'reason': {'kind': 'error'},
                },
              },
            },
          },
        },
        if (kind == 'turn-process')
          'process': {'spec': spec, 'turnClosed': true},
      };
      final older = path == 'older';
      final hasError = path != 'alone' && !older;
      final order = [
        'in',
        'process',
        if (hasError) 'err',
        'tail',
        if (older) 'next',
      ];
      session.nodes.apply({
        'cursor': {'epoch': 'failure', 'version': 1},
        'snapshot': {
          'order': order,
          'nodes': [
            row('in', 'user', {
              'seq': 1,
              'source': {'kind': 'user', 'rpcId': 'input'},
              'content': [
                {'type': 'text', 'text': '你好'},
              ],
            }),
            row('process', 'turn-process', spec),
            if (hasError)
              row('err', 'turn-error', {
                'turn': 7,
                'code': 'test',
                'message': 'error',
              }),
            row('tail', 'turn-tail', {'turn': 7, 'seq': 4}),
            if (older)
              {
                'node': {
                  'key': 'next',
                  'kind': 'user',
                  'visibility': 'visible',
                  'groupTree': 'exchange',
                  'data': {
                    'turn': 8,
                    'seq': 5,
                    'source': {'kind': 'user', 'rpcId': 'next'},
                    'content': [
                      {'type': 'text', 'text': '下一条消息'},
                    ],
                  },
                },
              },
          ],
          'flow': [
            for (final key in order) {'kind': 'node', 'key': key},
          ],
        },
      });
      final state = _State(session, failed: hasError);
      addTearDown(state.dispose);
      if (path == 'hidden')
        state.setDisplay(
          state.display.value.copyWith(replyToolbar: false),
          persist: false,
        );
      Widget app() => RelinkApp(chat: state, version: 'test');
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final summary = find.byKey(
        const ValueKey('dsh-assistant-process-disclosure'),
      );
      final failure = find.byType(ReplyFailureBubble);
      final more = find.bySemanticsLabel('更多消息操作');
      expect(summary, findsOneWidget);
      expect(failure, hasError ? findsOneWidget : findsNothing);
      expect(more, path == 'hidden' ? findsNothing : findsOneWidget);
      if (path == 'more') {
        await tester.tap(more);
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除消息'));
      } else {
        await tester.longPress(path == 'error' ? find.text('模型请求失败') : summary);
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除'));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(
        decodeConversations(
          encodeConversations(state.conversations),
        ).single.failures,
        {'input': null},
      );
      for (final reopen in [false, true]) {
        if (reopen) {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(app());
          await tester.pumpAndSettle();
        }
        expect(summary, findsNothing);
        expect(failure, findsNothing);
        expect(more, findsNothing);
        expect(find.text('你好'), findsOneWidget);
        if (older) expect(find.text('下一条消息'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('only retry transitions show a temporary chat bubble', (
    tester,
  ) async {
    final session = DshChat(_Remote(), 's');
    addTearDown(session.dispose);
    final nodes = session.nodes;
    nodes.apply({
      'cursor': {'epoch': 'tools', 'version': 1},
      'snapshot': {'order': <String>[], 'nodes': <DshJson>[]},
    });
    var changes = 0;
    nodes.retryWithoutTools.addListener(() => changes++);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: session,
            display: ChatDisplay.companionDefault,
            layout: ReplyMode.companion,
          ),
        ),
      ),
    );
    void update(int version, bool? retry) {
      nodes.apply({
        'cursor': {'epoch': 'tools', 'version': version},
        'changes': <DshJson>[
          {
            'version': version,
            'upserts': [],
            'removed': [],
            'retryWithoutTools': ?retry,
          },
        ],
      });
    }

    update(2, true);
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(ToolRetryBubble),
        matching: find.byKey(const ValueKey('message-bubble-content')),
      ),
      findsOneWidget,
    );
    for (var i = 3; i < 53; i++) {
      update(i, null);
    }
    expect(changes, 1);
    update(53, false);
    await tester.pumpAndSettle();
    expect(find.byType(ToolRetryBubble), findsNothing);
    expect(changes, 2);
    showToolsDisabled(tester.element(find.byType(DshTimeline)), '示例模型');
    await tester.pumpAndSettle();
    expect(find.textContaining('示例模型'), findsOneWidget);
    expect(find.textContaining('重新开启'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('已切换为纯对话'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'a pending failure resends the same outbox request with bubbles off',
    (tester) async {
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: null,
              display: const ChatDisplay(bubbles: false),
              layout: ReplyMode.assistant,
              companionMessages: const [
                Message('pending', '这条没发出', user: true, pending: true),
              ],
              failures: const {'pending': ReplyFailure.permission},
              onResend: sent.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('这条没发出'), findsOneWidget);
      await tester.tap(find.text(ReplyFailure.permission.summary));
      await tester.pumpAndSettle();
      expect(find.text('重新生成'), findsNothing);
      await tester.tap(find.text('重新发送'));
      await tester.pumpAndSettle();
      expect(sent, ['pending']);
      expect(find.text('这条没发出'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'older failure stays between batches and cannot rewind later turns',
    (tester) async {
      final session = DshChat(_Remote(), 's');
      addTearDown(session.dispose);
      session.messageActions.value = true;
      DshJson node(String key, String kind, int turn, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'data': {'turn': turn, ...data},
        },
      };
      final rows = [
        for (final turn in [1, 2]) ...[
          node('in$turn', 'user', turn, {
            'seq': turn * 10,
            'source': {'kind': 'user', 'rpcId': 'r$turn'},
            'content': [
              {'type': 'text', 'text': '问题$turn'},
            ],
          }),
          if (turn == 1) node('limit', 'turn-max-tokens', turn, {'seq': 19}),
          node('tail$turn', 'turn-tail', turn, {'seq': turn * 10 + 9}),
        ],
      ];
      session.nodes.apply({
        'cursor': {'epoch': 'two', 'version': 1},
        'snapshot': {
          'order': [for (final row in rows) (row['node'] as DshJson)['key']],
          'nodes': rows,
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: DshTimeline(
              chat: session,
              display: ChatDisplay.companionDefault,
              layout: ReplyMode.companion,
              onRetry: (_) =>
                  fail('retrying an older turn would discard later messages'),
              onDismissFailure: (_) {},
              companionMessages: [
                for (final turn in [1, 2]) ...[
                  Message(
                    'r$turn',
                    '问题$turn',
                    user: true,
                    companionGroup: 'g',
                    batch: 'r$turn',
                  ),
                  Message(
                    'answer$turn',
                    '部分回答$turn',
                    user: false,
                    companionGroup: 'g',
                    batch: 'r$turn',
                  ),
                ],
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final failure = find.text(ReplyFailure.limit.summary);
      expect(failure, findsOneWidget);
      expect(
        tester.getCenter(failure).dy,
        greaterThan(tester.getCenter(find.text('部分回答1')).dy),
      );
      expect(
        tester.getCenter(failure).dy,
        lessThan(tester.getCenter(find.text('问题2')).dy),
      );
      await tester.tap(failure);
      await tester.pumpAndSettle();
      expect(find.text('重新生成'), findsNothing);
      expect(find.text('删除提示'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final grouped in [false, true]) {
    testWidgets(
      'one failure follows bubbles and reconnect stays in the caption, companion=$grouped',
      (tester) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('app.rp.preview/keyboard'),
          (_) async => null,
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.platformDispatcher.defaultRouteNameTestValue = '/chat';
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
        final session = DshChat(_Remote(), 's');
        addTearDown(session.dispose);
        session.messageActions.value = true;
        DshJson node(String key, String kind, DshJson data) => {
          'node': {
            'key': key,
            'kind': kind,
            'visibility': 'visible',
            'data': {'turn': 7, ...data},
          },
        };
        session.nodes.apply({
          'cursor': {'epoch': 'sample', 'version': 1},
          'snapshot': {
            'order': ['in', 'err', 'tail'],
            'nodes': [
              node('in', 'user', {
                'seq': 11,
                'source': {'kind': 'user', 'rpcId': 'input'},
                'content': [
                  {'type': 'text', 'text': '你好呀'},
                ],
              }),
              node('err', 'turn-error', {
                'code': 'TEST',
                'message': 'TEST provider error 429',
              }),
              node('tail', 'turn-tail', {'seq': 18, 'closing': null}),
            ],
          },
        });
        final state = _State(session, grouped: grouped);
        if (grouped) state.setRoleReplyMode('小测', ReplyMode.companion);
        addTearDown(state.dispose);
        session.status.value = 'DSH 正在重连…';
        Widget app() => RelinkApp(chat: state, version: 'test');
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        final summary = find.text('回复失败，请求过于频繁');
        final caption = find.text('正在重新连接');
        final bubble = find.descendant(
          of: find.byType(ReplyFailureBubble),
          matching: find.byKey(const ValueKey('message-bubble-content')),
        );
        expect(summary, findsOneWidget);
        expect(bubble, findsOneWidget);
        if (grouped) {
          final box = tester.widget<DecoratedBox>(
            find
                .ancestor(of: bubble, matching: find.byType(DecoratedBox))
                .first,
          );
          final corners =
              (box.decoration as BoxDecoration).borderRadius! as BorderRadius;
          expect(corners.topLeft.x, lessThan(corners.bottomLeft.x));
        }
        expect(tester.widget<Text>(summary).maxLines, 1);
        expect(find.textContaining('DSH'), findsNothing);
        expect(find.textContaining('TEST provider'), findsNothing);
        expect(caption, findsOneWidget);
        if (grouped) expect(find.text('保留这段回答'), findsOneWidget);
        final name = find.text('小测').last;
        final before = tester.getRect(summary);
        final nameCenter = tester.getCenter(name);
        final badge = find
            .ancestor(of: name, matching: find.byType(AnimatedContainer))
            .first;
        final firstBubble = find
            .ancestor(
              of: find.text('你好呀'),
              matching: find.byKey(const ValueKey('message-bubble-content')),
            )
            .first;
        final firstTop = tester.getTopLeft(firstBubble).dy;
        double firstGap() =>
            tester.getTopLeft(firstBubble).dy - tester.getBottomLeft(badge).dy;
        expect(
          tester.getCenter(caption).dy - nameCenter.dy,
          inInclusiveRange(10, 30),
        );
        final oldBuild = debugOnRebuildDirtyWidget;
        final oldPaint = debugOnProfilePaint;
        final oldLayout = debugPrintLayouts;
        final log = debugPrint;
        final surface = tester.renderObject(summary);
        var builds = 0, layouts = 0, paints = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (element.widget is DshTimeline ||
              element.widget is ReplyFailureBubble)
            builds++;
        };
        debugPrintLayouts = true;
        debugPrint = (message, {wrapWidth}) {
          if (message?.startsWith('Laying out') == true &&
              message!.contains(surface.toStringShort()))
            layouts++;
        };
        debugOnProfilePaint = (render) {
          if (identical(render, surface)) paints++;
        };
        try {
          for (var i = 0; i < 6; i++) {
            session.status.value = i.isEven ? null : 'DSH 正在重连…';
            await tester.pumpAndSettle();
            expect(caption, i.isEven ? findsNothing : findsOneWidget);
            expect(tester.getRect(summary), before);
            expect(tester.getTopLeft(firstBubble).dy, firstTop);
            if (i.isEven) expect(firstGap(), inInclusiveRange(17, 20));
            expect(tester.getCenter(name), nameCenter);
          }
        } finally {
          debugOnRebuildDirtyWidget = oldBuild;
          debugOnProfilePaint = oldPaint;
          debugPrintLayouts = oldLayout;
          debugPrint = log;
        }
        expect([builds, layouts, paints], [0, 0, 0]);
        session.status.value = null;
        await tester.pumpAndSettle();
        state.setPortraitSize(0);
        await tester.pumpAndSettle();
        expect(firstGap(), inInclusiveRange(13, 19));
        state.setPortraitSize(68);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(firstBubble).dy, firstTop);
        if (!grouped) {
          state.setDisplay(
            state.display.value.copyWith(bubbles: false),
            persist: false,
          );
          await tester.pumpAndSettle();
          expect(bubble, findsNothing);
          expect(summary, findsOneWidget);
        }
        await tester.tap(summary);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.text('重新生成'), findsOneWidget);
        await tester.tap(find.text('错误详情'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('HTTP · 429', findRichText: true),
          findsWidgets,
        );
        expect(find.textContaining('TEST provider'), findsNothing);
        await tester.tap(find.text('重新生成'));
        await tester.pumpAndSettle();
        expect(state.retries.single.inputRequestId, 'input');
        await tester.tap(summary);
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除提示'));
        await tester.pumpAndSettle();
        expect(summary, findsNothing);
        expect(find.bySemanticsLabel('重新生成'), findsNothing);
        expect(find.text('你好呀'), findsOneWidget);
        if (grouped) expect(find.text('保留这段回答'), findsOneWidget);
        final saved = encodeConversations(state.conversations);
        expect(decodeConversations(saved).single.failures, {'input': null});
        expect(saved, isNot(contains('TEST provider')));
        expect(state.current!.transcript(), isNot(contains('回复失败')));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        expect(summary, findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
