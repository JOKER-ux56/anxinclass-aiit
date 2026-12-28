import 'ai_notice.dart';

/// 本地提醒提前量；只负责本机通知，不向 AI 课堂写入任何状态。
const List<Duration> aiReminderLeads = <Duration>[
  Duration(days: 1),
  Duration(hours: 2),
  Duration(minutes: 30),
];

class AiHomeworkReminder {
  const AiHomeworkReminder({
    required this.noticeKey,
    required this.title,
    required this.body,
    required this.dueAt,
    required this.remindAt,
    required this.lead,
  });

  final String noticeKey;
  final String title;
  final String body;
  final DateTime dueAt;
  final DateTime remindAt;
  final Duration lead;

  int get notificationId => aiReminderNotificationId(noticeKey, lead);
}

/// 稳定的 32 位 FNV-1a 哈希；同一通知与提前量在重启后仍是同一个通知编号。
int aiReminderNotificationId(String noticeKey, Duration lead) {
  var hash = 0x811c9dc5;
  for (final unit in '$noticeKey#${lead.inMinutes}'.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return 100000 + (hash % 900000000);
}

String _twoDigits(int value) => value.toString().padLeft(2, '0');

String formatAiDateTime(DateTime value) {
  final local = value.toLocal();
  return '${_twoDigits(local.month)}-${_twoDigits(local.day)} '
      '${_twoDigits(local.hour)}:${_twoDigits(local.minute)}';
}

String aiReminderLeadLabel(Duration lead) {
  if (lead.inDays > 0) return '${lead.inDays} 天';
  if (lead.inHours > 0) return '${lead.inHours} 小时';
  return '${lead.inMinutes} 分钟';
}

/// 为尚未截止的作业生成未来提醒；已过的提醒点不补发，最多保留 60 条。
List<AiHomeworkReminder> buildAiHomeworkReminders(
  Iterable<AiNotice> notices, {
  required DateTime now,
}) {
  final result = <AiHomeworkReminder>[];
  final seenKeys = <String>{};
  for (final notice in notices) {
    final dueAt = notice.dueAt;
    final key = notice.key;
    if (!notice.isHomework || dueAt == null || key.isEmpty) continue;
    for (final lead in aiReminderLeads) {
      final remindAt = dueAt.subtract(lead);
      if (!remindAt.isAfter(now)) continue;
      if (!seenKeys.add('$key#${lead.inMinutes}')) continue;
      result.add(
        AiHomeworkReminder(
          noticeKey: key,
          title: '作业即将截止',
          body: '${notice.displayTitle}\n'
              '距离截止还有 ${aiReminderLeadLabel(lead)}'
              '（${formatAiDateTime(dueAt)}）',
          dueAt: dueAt,
          remindAt: remindAt,
          lead: lead,
        ),
      );
    }
  }
  result.sort((a, b) {
    final byTime = a.remindAt.compareTo(b.remindAt);
    if (byTime != 0) return byTime;
    final byKey = a.noticeKey.compareTo(b.noticeKey);
    if (byKey != 0) return byKey;
    return b.lead.compareTo(a.lead);
  });
  return result.length > 60 ? result.sublist(0, 60) : result;
}
