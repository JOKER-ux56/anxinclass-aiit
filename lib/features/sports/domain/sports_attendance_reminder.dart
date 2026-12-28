import 'dart:convert';

import 'sports_attendance.dart';

const List<Duration> sportsAttendanceReminderLeads = [
  Duration(days: 1),
  Duration(hours: 2),
  Duration(minutes: 30),
];

class SportsAttendanceReminder {
  const SportsAttendanceReminder({
    required this.taskKey,
    required this.title,
    required this.body,
    required this.dueAt,
    required this.remindAt,
    required this.lead,
  });

  final String taskKey;
  final String title;
  final String body;
  final DateTime dueAt;
  final DateTime remindAt;
  final Duration lead;

  int get notificationId => sportsAttendanceNotificationId(taskKey, lead);
}

int sportsAttendanceNotificationId(String key, Duration lead) {
  final bytes = utf8.encode(
    'sports_attendance:${key.trim()}:${lead.inMinutes}',
  );
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  // 与 AI 课堂提醒（100000..900099999）错开，避免覆盖彼此的待发通知。
  return 1000000000 + (hash % 500000000);
}

String formatSportsAttendanceDateTime(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
}

String sportsAttendanceLeadLabel(Duration lead) {
  if (lead.inDays >= 1) return '${lead.inDays}天';
  if (lead.inHours >= 1) return '${lead.inHours}小时';
  return '${lead.inMinutes}分钟';
}

/// 只给仍在进行且截止时间明确的考勤任务安排提醒。
List<SportsAttendanceReminder> buildSportsAttendanceReminders(
  Iterable<SportsAttendanceTask> tasks, {
  required DateTime now,
}) {
  final current = now.toUtc();
  final result = <SportsAttendanceReminder>[];
  for (final task in tasks) {
    if (!task.isActive) continue;
    final due = task.deadline;
    if (due == null || !due.isAfter(now)) continue;
    for (final lead in sportsAttendanceReminderLeads) {
      final remindAt = due.subtract(lead);
      if (!remindAt.isAfter(now) || !remindAt.toUtc().isAfter(current)) {
        continue;
      }
      final progress = task.progressLabel;
      final lines = <String>[
        task.title,
        if (progress.isNotEmpty) progress,
        '${sportsAttendanceLeadLabel(lead)}后截止（${formatSportsAttendanceDateTime(due)}）',
      ];
      result.add(
        SportsAttendanceReminder(
          taskKey: task.key,
          title: '体育考勤即将截止',
          body: lines.join('\n'),
          dueAt: due,
          remindAt: remindAt,
          lead: lead,
        ),
      );
    }
  }
  result.sort((a, b) {
    final byTime = a.remindAt.compareTo(b.remindAt);
    if (byTime != 0) return byTime;
    final byKey = a.taskKey.compareTo(b.taskKey);
    if (byKey != 0) return byKey;
    return b.lead.compareTo(a.lead);
  });
  if (result.length <= 60) return List.unmodifiable(result);
  return List.unmodifiable(result.take(60));
}
