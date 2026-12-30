import 'package:flutter/foundation.dart';

typedef SessionGoal = ({
  String id,
  int revision,
  String objective,
  String phase,
  bool armed,
  String? reason,
});

typedef SessionTask = ({String content, String status});

class SessionTasks {
  const SessionTasks._(this.items, this.completed, this.current);
  static const empty = SessionTasks._([], 0, null);

  final List<SessionTask> items;
  final int completed;
  final String? current;

  static SessionTasks read(Object? data, SessionTasks prior) {
    if (data is! List || data.isEmpty) return empty;
    final items = <SessionTask>[];
    var completed = 0;
    String? current, pending;
    for (final item in data) {
      if (item case {
        'content': final String content,
        'status': final String status,
      }) {
        items.add((content: content, status: status));
        if (status == 'completed') completed++;
        if (status == 'pending') pending ??= content;
        if (status == 'in_progress') current ??= content;
      }
    }
    if (listEquals(prior.items, items)) return prior;
    return SessionTasks._(
      List.unmodifiable(items),
      completed,
      current ?? pending,
    );
  }
}

typedef SessionPlan = ({SessionGoal? goal, SessionTasks tasks});

class PlanProjection extends ValueNotifier<SessionPlan> {
  PlanProjection() : super((goal: null, tasks: SessionTasks.empty));

  void update(
    Map<String, Object?>? goalPatch,
    Map<String, Object?>? tasksPatch,
  ) {
    if (goalPatch == null && tasksPatch == null) return;
    final goal = goalPatch == null
        ? value.goal
        : switch (goalPatch['goal']) {
            {
              'id': final String id,
              'revision': final int revision,
              'objective': final String objective,
              'phase': final String phase,
            }
                when phase != 'complete' =>
              (
                id: id,
                revision: revision,
                objective: objective,
                phase: phase,
                armed: (goalPatch['goal'] as Map)['armed'] == true,
                reason: (goalPatch['goal'] as Map)['reason'] as String?,
              ),
            _ => null,
          };
    final tasks = tasksPatch == null
        ? value.tasks
        : SessionTasks.read(tasksPatch['todos'], value.tasks);
    value = (goal: goal, tasks: tasks);
  }
}

enum GoalAction { edit, pause, resume, clear }
