import 'package:flutter/rendering.dart'
    show debugOnProfilePaint, debugPrintLayouts;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/chat_mist.dart';
import 'package:relink/composer.dart';
import 'package:relink/composer_plan.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_plan.dart';
import 'package:relink/dsh_remote.dart';

const _goal = {
  'id': 'g',
  'objective': '设计语音通话界面',
  'revision': 1,
  'armed': true,
  'phase': 'active',
};
const _tasks = [
  {'content': '确认通话操作', 'status': 'completed'},
  {'content': '梳理音色设置', 'status': 'completed'},
  {'content': '绘制通话界面', 'status': 'in_progress'},
  {'content': '适配深色模式', 'status': 'pending'},
  {'content': '检查来电和挂断', 'status': 'pending'},
];

class _Remote extends Fake implements DshRemote {
  final calls = <(String, GoalAction, String?)>[];
  @override
  Future<void> changeGoal(
    String sessionId,
    SessionGoal goal,
    GoalAction action, {
    String? objective,
  }) async {
    calls.add((sessionId, action, objective));
  }
}

void main() {
  test('plan ignores stream patches and batches independent projections', () {
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    nodes.apply({
      'cursor': {'epoch': 's', 'version': 1},
      'snapshot': {'nodes': [], 'order': [], 'goal': _goal, 'todos': _tasks},
    });
    final original = nodes.plan.value.tasks;
    var changes = 0, timeline = 0, version = 1;
    nodes.plan.addListener(() => changes++);
    nodes.order.addListener(() => timeline++);
    nodes.state.addListener(() => timeline++);
    void send(List<Map<String, Object?>> data) {
      nodes.apply({
        'cursor': {'epoch': 's', 'version': version + data.length},
        'changes': [
          for (final item in data)
            {'version': ++version, 'removed': [], 'upserts': [], ...item},
        ],
      });
    }

    for (var i = 0; i < 100; i++) {
      send([
        {
          'contextMeter': {'used': i, 'capacity': 1000},
        },
      ]);
    }
    send([
      {
        'goal': {..._goal},
        'todos': [..._tasks],
      },
    ]);
    expect([changes, timeline], [0, 0]);
    send([
      {'goal': null},
      {
        'goal': {..._goal, 'phase': 'paused'},
      },
    ]);
    expect(identical(nodes.plan.value.tasks, original), isTrue);
    expect([changes, timeline], [1, 0]);
    send([
      {'todos': []},
      {'goal': null},
      {
        'todos': [_tasks.last],
      },
    ]);
    expect(nodes.plan.value.tasks.current, '检查来电和挂断');
    expect(nodes.plan.value.goal, isNull);
    expect([changes, timeline], [2, 0]);
    nodes.apply({
      'cursor': {'epoch': 'next', 'version': 1},
      'snapshot': {'nodes': [], 'order': []},
    });
    expect(nodes.plan.value.tasks.items, isEmpty);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'plan shares composer in ${dark ? "dark" : "light"} mode and keeps draft focus',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(375, 800);
        addTearDown(tester.view.reset);
        final remote = _Remote();
        final session = DshChat(remote, 'one');
        final other = DshChat(remote, 'two');
        final chat = ChatState(const PreviewStore());
        final focus = FocusNode();
        final draft = TextEditingController();
        addTearDown(session.dispose);
        addTearDown(other.dispose);
        addTearDown(chat.dispose);
        addTearDown(focus.dispose);
        addTearDown(draft.dispose);
        Widget app(DshChat source, {double available = 668}) => MaterialApp(
          theme: ThemeData(
            brightness: dark ? Brightness.dark : Brightness.light,
          ),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Composer(
                draft: draft,
                focus: focus,
                chat: chat,
                session: source,
                generatingHere: false,
                busy: false,
                availableTextHeight: available,
              ),
            ),
          ),
        );
        await tester.pumpWidget(app(session));
        await tester.pumpAndSettle();
        final panel = find.byKey(const ValueKey('composer-input'));
        final initial = tester.getSize(panel).height;
        final editor = find.byType(EditableText);
        final state = tester.state<EditableTextState>(editor);
        final plan = session.nodes.plan;
        plan.update({'goal': _goal}, {'todos': _tasks});
        await tester.pumpAndSettle();
        expect(tester.getSize(panel).height, initial + planHeaderHeight);
        expect(
          tester.widget<MistSurface>(panel).color,
          Color(dark ? 0xff222327 : 0xfff1f2f4),
        );
        final title = find.text('设计语音通话界面');
        expect(
          tester.widget<Text>(title).style!.color,
          Color(dark ? 0xfff5f5f7 : 0xff111112),
        );
        expect(find.text('2/5'), findsOneWidget);
        expect(find.text('检查来电和挂断'), findsNothing);
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(find.text('检查来电和挂断').hitTestable(), findsOneWidget);
        expect(tester.getSize(panel).height, initial + 250);
        await tester.showKeyboard(editor);
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        draft.value = const TextEditingValue(
          text: 'abcd',
          selection: TextSelection(baseOffset: 1, extentOffset: 3),
        );
        await tester.pumpAndSettle();
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isTrue);
        expect(
          draft.selection,
          const TextSelection(baseOffset: 1, extentOffset: 3),
        );
        await tester.tap(title);
        await tester.pumpAndSettle();
        final item = tester.element(title);
        final render = tester.renderObject(title);
        final oldBuild = debugOnRebuildDirtyWidget;
        final oldPaint = debugOnProfilePaint;
        final oldLayout = debugPrintLayouts;
        final log = debugPrint;
        var builds = 0, paints = 0, layouts = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (identical(element, item)) builds++;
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
          for (var i = 0; i < 12; i++) {
            draft.text = 'abcd$i';
            await tester.pump();
          }
        } finally {
          debugPrint = log;
          debugPrintLayouts = oldLayout;
          debugOnRebuildDirtyWidget = oldBuild;
          debugOnProfilePaint = oldPaint;
        }
        expect([builds, layouts, paints], [0, 0, 0]);
        await tester.tap(find.byTooltip('暂停目标'));
        await tester.pumpAndSettle();
        expect(remote.calls.last, ('one', GoalAction.pause, null));
        plan.update({
          'goal': {..._goal, 'phase': 'paused', 'armed': false},
        }, null);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('继续目标'));
        await tester.pumpAndSettle();
        expect(remote.calls.last, ('one', GoalAction.resume, null));
        tester.view.resetViewInsets();
        focus.unfocus();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('编辑目标'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), '新目标');
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(remote.calls.last, ('one', GoalAction.edit, '新目标'));
        expect(draft.text, 'abcd11');
        await tester.tap(find.byTooltip('清除目标'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(remote.calls.length, 3);
        await tester.tap(find.byTooltip('清除目标'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('清除目标'));
        await tester.pumpAndSettle();
        expect(remote.calls.last, ('one', GoalAction.clear, null));
        plan.update({'goal': null}, null);
        await tester.pumpAndSettle();
        expect(find.byTooltip('编辑目标'), findsNothing);
        expect(find.text('检查来电和挂断').hitTestable(), findsOneWidget);
        await tester.tap(find.text('任务'));
        await tester.pumpAndSettle();
        expect(find.text('绘制通话界面'), findsOneWidget);
        other.nodes.plan.update({'goal': _goal}, null);
        await tester.pumpWidget(app(other));
        await tester.pumpAndSettle();
        expect(find.text('2/5'), findsNothing);
        expect(find.text('进行中'), findsOneWidget);
        expect(tester.state<EditableTextState>(editor), same(state));
        other.nodes.plan.update({
          'goal': {..._goal, 'phase': 'complete'},
        }, null);
        await tester.pumpAndSettle();
        expect(title, findsNothing);
        expect(tester.getSize(panel).height, initial);

        tester.view.physicalSize = const Size(320, 640);
        await tester.pumpWidget(app(other, available: 508));
        final longTitle = '长目标内容' * 30;
        other.nodes.plan.update(
          {
            'goal': {
              ..._goal,
              'objective': longTitle,
              'phase': 'blocked',
              'reason': '请调整目标',
            },
          },
          {
            'todos': [
              for (var i = 0; i < 30; i++)
                {'content': '第$i 项', 'status': 'pending'},
            ],
          },
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(longTitle));
        await tester.pumpAndSettle();
        expect(find.byTooltip('继续目标'), findsNothing);
        expect(find.byTooltip('暂停目标'), findsNothing);
        expect(find.text('请调整目标'), findsOneWidget);
        final list = find.byKey(const ValueKey('plan-tasks'));
        expect(tester.getSize(list).height, 150);
        await tester.drag(list, const Offset(0, -120));
        await tester.pumpAndSettle();
        expect(find.text('第6 项').hitTestable(), findsOneWidget);
        await tester.showKeyboard(editor);
        draft.text = 'long draft line\n' * 40;
        for (final height in [100.0, 260.0, 280.0, 180.0, 0.0, 280.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: height);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(panel).dy, greaterThanOrEqualTo(0));
          expect(tester.getSize(list).height % 30, 0);
          expect(tester.state<EditableTextState>(editor), same(state));
        }
        expect(find.byTooltip('编辑目标').hitTestable(), findsOneWidget);
        expect(
          tester.getRect(list).bottom,
          lessThanOrEqualTo(tester.getRect(editor).top),
        );
        expect(draft.text, 'long draft line\n' * 40);
      },
    );
  }
}
