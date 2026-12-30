import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'chat_failure_ui.dart';
import 'companion_chrome.dart';
import 'controls.dart';
import 'dsh_chat.dart';
import 'dsh_plan.dart';
import 'relink_dialog.dart';

const planHeaderHeight = 46.0;
const _row = 30.0;
const _actions = 44.0;

const _maxTitleHeight = 72.0;
const _listGap = 10.0;

// Expansion belongs to this composer. A change to task text or progress
// refreshes the dock, but only a different height budget reaches the field.
class ComposerPlanController extends ChangeNotifier {
  ComposerPlanController(this.session) {
    session?.nodes.plan.addListener(_update);
  }

  final DshChat? session;
  final reserve = ValueNotifier<double>(0);
  bool _open = false;

  void toggle() {
    _open = !_open;
    _update();
  }

  void _update() {
    final (:goal, :tasks) = session!.nodes.plan.value;
    if (goal == null && tasks.items.isEmpty) _open = false;
    reserve.value = !_open
        ? 0
        : (goal == null
                  ? 0
                  : _maxTitleHeight + 1 - planHeaderHeight + _actions) +
              (tasks.items.isEmpty ? 0 : _row + _listGap);
    notifyListeners();
  }

  @override
  void dispose() {
    session?.nodes.plan.removeListener(_update);
    reserve.dispose();
    super.dispose();
  }
}

class ComposerPlanDock extends StatelessWidget {
  const ComposerPlanDock(this.controller, {super.key});
  final ComposerPlanController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (_, _) {
      final plan = controller.session!.nodes.plan.value;
      return plan.goal == null && plan.tasks.items.isEmpty
          ? const SizedBox.shrink()
          : RepaintBoundary(child: _PlanPanel(controller, plan));
    },
  );
}

class _PlanPanel extends StatefulWidget {
  const _PlanPanel(this.controller, this.plan);
  final ComposerPlanController controller;
  final SessionPlan plan;

  @override
  State<_PlanPanel> createState() => _PlanPanelState();
}

class _PlanPanelState extends State<_PlanPanel> {
  bool get _open => widget.controller._open;
  bool _busy = false;

  Future<void> _change(SessionGoal goal, GoalAction action) async {
    if (_busy) return;
    final session = widget.controller.session!;
    setState(() => _busy = true);
    try {
      String? objective;
      if (action == GoalAction.edit) {
        var text = goal.objective;
        objective = await showRelinkDialog<String>(
          context: context,
          builder: (ctx) {
            final c = CompanionColors(ctx);
            void save() {
              if (text.trim().isNotEmpty) Navigator.pop(ctx, text.trim());
            }

            return RelinkDialog(
              title: '编辑目标',
              content: TextFormField(
                initialValue: goal.objective,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                onChanged: (value) => text = value,
                style: TextStyle(fontSize: 15, color: c.fg),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: c.surface,
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  contentPadding: const EdgeInsets.all(14),
                ),
              ),
              actions: [
                RelinkDialogAction('取消', () => Navigator.pop(ctx)),
                RelinkDialogAction('保存', save),
              ],
            );
          },
        );
        if (objective == null || objective == goal.objective) return;
      } else if (action == GoalAction.clear) {
        final confirmed = await confirmRelink(
          context,
          title: '清除目标？',
          action: '清除目标',
          destructive: true,
        );
        if (!confirmed) return;
      }
      if (!mounted) return;
      await session.remote.changeGoal(
        session.sessionId,
        goal,
        action,
        objective: objective,
      );
    } catch (_) {
      if (mounted) showChatError(context, uiLabel(context, '目标更新失败，请重试'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (:goal, :tasks) = widget.plan;
    final c = CompanionColors(context);
    final ink = c.fg.withValues(alpha: c.dark ? .78 : .68);
    final running = goal?.phase == 'active' && goal?.armed == true;
    final status = uiLabel(context, switch (goal?.phase) {
      'paused' => '已暂停',
      'blocked' => '受阻',
      _ => running ? '进行中' : '未运行',
    });
    final label =
        goal?.objective ??
        (!_open ? tasks.current : null) ??
        uiLabel(context, '任务');
    final count = tasks.items.isEmpty
        ? status
        : '${!_open && goal != null && !running ? "$status · " : ""}${tasks.completed}/${tasks.items.length}';
    final title = Text(
      label,
      maxLines: _open ? null : 1,
      overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
      style: TextStyle(fontSize: 15, height: 1.45, color: c.fg),
    );
    final header = Semantics(
      expanded: _open,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.controller.toggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: planHeaderHeight - 1),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15),
            child: Row(
              children: [
                _glyph(goal == null ? _calendar : _target, ink),
                const SizedBox(width: 9),
                Expanded(
                  child: _open && goal != null
                      ? ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxHeight: _maxTitleHeight,
                          ),
                          child: SingleChildScrollView(
                            primary: false,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: title,
                          ),
                        )
                      : title,
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 128),
                  child: Text(
                    count,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: TextStyle(fontSize: 14, color: c.muted),
                  ),
                ),
                const SizedBox(width: 10),
                RotatedBox(
                  quarterTurns: _open ? 0 : 2,
                  child: RpIcon('chev_down', size: 18, color: ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    Widget action(GoalAction kind, String title, Widget icon) => IconButton(
      tooltip: uiLabel(context, title),
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      padding: EdgeInsets.zero,
      onPressed: _busy ? null : () => _change(goal!, kind),
      icon: icon,
    );

    final actions = !_open || goal == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(left: 44, right: 8),
            child: SizedBox(
              height: _actions,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      goal.reason ?? (tasks.items.isEmpty ? '' : status),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: c.muted),
                    ),
                  ),
                  action(
                    GoalAction.edit,
                    '编辑目标',
                    RpIcon('pencil', size: 21, color: ink),
                  ),
                  action(
                    GoalAction.clear,
                    '清除目标',
                    RpIcon('trash', size: 21, color: ink),
                  ),
                  if (running)
                    action(GoalAction.pause, '暂停目标', _glyph(_pause, ink))
                  else if (goal.phase == 'active' || goal.phase == 'paused')
                    action(GoalAction.resume, '继续目标', _glyph(_play, ink)),
                ],
              ),
            ),
          );
    // Keyboard frames change the height constraint, not the task data.
    final taskList = !_open || tasks.items.isEmpty
        ? null
        : ListView.builder(
            key: const ValueKey('plan-tasks'),
            primary: false,
            padding: EdgeInsets.zero,
            itemExtent: _row,
            itemCount: tasks.items.length,
            itemBuilder: (_, index) => _TaskRow(tasks.items[index]),
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_open)
          header
        else
          Flexible(
            child: LayoutBuilder(
              builder: (_, box) {
                final available =
                    box.maxHeight -
                    (goal == null
                        ? planHeaderHeight
                        : _maxTitleHeight + 1 + _actions) -
                    _listGap;
                final rows = math.min(
                  tasks.items.length,
                  (available / _row).floor().clamp(1, 5),
                );
                return SingleChildScrollView(
                  primary: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      header,
                      ?actions,
                      if (rows > 0)
                        Padding(
                          padding: const EdgeInsets.only(bottom: _listGap),
                          child: SizedBox(height: rows * _row, child: taskList),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          height: 1,
          color: c.line,
        ),
      ],
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow(this.task);
  final SessionTask task;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final current = task.status == 'in_progress';
    return SizedBox(
      height: _row,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 20,
              child: Center(
                child: switch (task.status) {
                  'completed' => RpIcon('check', color: c.muted, size: 16),
                  'in_progress' => SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(
                      value: .78,
                      strokeWidth: 2,
                      strokeCap: StrokeCap.round,
                      color: c.dark ? const Color(0xff759fff) : accent,
                      backgroundColor: c.line,
                    ),
                  ),
                  _ => Container(
                    height: 5,
                    width: 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.subtle,
                    ),
                  ),
                },
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                task.content,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: current ? c.fg : c.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _target =
    '<circle cx="12" cy="12" r="9.5"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1" fill="currentColor" stroke="none"/>';
const _calendar =
    '<rect x="3" y="4" width="18" height="17" rx="4"/><path d="M8 2v4m8-4v4M3 9h18m-13 6 2.5 2.5L16 12"/>';
const _pause = '<circle cx="12" cy="12" r="9.5"/><path d="M10 9v6m4-6v6"/>';
const _play =
    '<circle cx="12" cy="12" r="9.5"/><path d="M10 8.5v7l5-3.5z" fill="currentColor" stroke-width="1.5"/>';

Widget _glyph(String body, Color ink) => SvgPicture.string(
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">$body</svg>',
  theme: SvgTheme(currentColor: ink),
  width: 20,
  height: 20,
  excludeFromSemantics: true,
);
