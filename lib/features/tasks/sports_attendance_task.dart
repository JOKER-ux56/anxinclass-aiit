import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../sports/domain/sports_attendance.dart';
import 'task_model.dart';

const _sportsAttendancePrefix = 'sports-attendance:';

/// 体育考勤任务在本地待办中的稳定标识，由平台任务 key 派生。
String sportsAttendanceTaskId(String taskKey) =>
    '$_sportsAttendancePrefix${sha256.convert(utf8.encode(taskKey.trim()))}';

TaskItem sportsAttendanceTask(
  SportsAttendanceTask task, {
  required DateTime syncedAt,
  TaskItem? previous,
}) {
  final deadline = task.deadline;
  final prior = previous?.origin == TaskOrigin.sportsAttendance
      ? previous
      : null;
  final priorUnknownDue = prior != null && !prior.dueKnown && !prior.done
      ? prior.due
      : null;
  final completedAt = task.isCompleted
      ? (prior?.done == true ? prior!.completedAt : syncedAt)
      : null;
  return TaskItem(
    id: sportsAttendanceTaskId(task.key),
    title: task.title,
    due: deadline ?? priorUnknownDue ?? syncedAt,
    dueKnown: deadline != null,
    origin: TaskOrigin.sportsAttendance,
    sourceName: '体育考勤',
    note: task.progressLabel,
    completedAt: completedAt,
    priority: TaskPriority.normal,
    weekly: false,
  );
}
