import 'package:anxinclass/features/aiclass/domain/ai_notice.dart';
import 'package:anxinclass/features/aiclass/domain/ai_reminder.dart';
import 'package:flutter_test/flutter_test.dart';

AiNotice _notice({
  String key = 'uid-1',
  String title = '高等数学作业',
  DateTime? dueAt,
  bool isHomework = true,
}) {
  return AiNotice(
    uid: key,
    id: 'id-$key',
    msgType: '3',
    title: title,
    summary: '',
    content: '',
    sourceName: 'AI课堂',
    thumbnailUrl: '',
    images: const [],
    publishedAt: null,
    dueAt: dueAt,
    isHomework: isHomework,
    locallySeen: false,
    detailLoaded: true,
  );
}

void main() {
  final now = DateTime.utc(2026, 12, 1, 8);

  test('提前一天、两小时、三十分钟各生成一条未来提醒', () {
    final due = now.add(const Duration(days: 2));
    final reminders = buildAiHomeworkReminders(
      [_notice(dueAt: due)],
      now: now,
    );
    expect(reminders.map((item) => item.lead), const [
      Duration(days: 1),
      Duration(hours: 2),
      Duration(minutes: 30),
    ]);
    expect(reminders.map((item) => item.remindAt), [
      due.subtract(const Duration(days: 1)),
      due.subtract(const Duration(hours: 2)),
      due.subtract(const Duration(minutes: 30)),
    ]);
    expect(reminders.every((item) => item.remindAt.isAfter(now)), isTrue);
    expect(reminders.every((item) => item.noticeKey == 'uid-1'), isTrue);
    expect(reminders.every((item) => item.dueAt == due), isTrue);
    expect(reminders[0].body, contains('高等数学作业'));
    expect(reminders[0].body, contains('1 天'));
    expect(reminders[1].body, contains('2 小时'));
    expect(reminders[2].body, contains('30 分钟'));
  });

  test('已过的提醒点不补发', () {
    final inOneHour = now.add(const Duration(hours: 1));
    expect(
      buildAiHomeworkReminders([_notice(dueAt: inOneHour)], now: now)
          .map((item) => item.lead),
      const [Duration(minutes: 30)],
    );
    expect(
      buildAiHomeworkReminders(
        [_notice(dueAt: now.add(const Duration(minutes: 20)))],
        now: now,
      ),
      isEmpty,
    );
    expect(
      buildAiHomeworkReminders(
        [_notice(dueAt: now.add(const Duration(days: 1)))],
        now: now,
      )
          .map((item) => item.lead),
      const [Duration(hours: 2), Duration(minutes: 30)],
    );
    expect(
      buildAiHomeworkReminders(
        [_notice(dueAt: now.subtract(const Duration(minutes: 1)))],
        now: now,
      ),
      isEmpty,
    );
  });

  test('普通通知、无截止时间、已截止作业与重复项不生成提醒', () {
    final due = now.add(const Duration(days: 2));
    final reminders = buildAiHomeworkReminders([
      _notice(key: 'ordinary', dueAt: due, isHomework: false),
      _notice(key: 'no-due', isHomework: true),
      _notice(
        key: 'expired',
        dueAt: now.subtract(const Duration(days: 1)),
        isHomework: true,
      ),
      _notice(key: 'hw', dueAt: due),
      _notice(key: 'hw', dueAt: due),
    ], now: now);
    expect(reminders, hasLength(3));
    expect(reminders.every((item) => item.noticeKey == 'hw'), isTrue);
  });

  test('超过 60 条时按提醒时间保留最早的 60 条', () {
    final notices = List.generate(30, (index) {
      return _notice(
        key: 'uid-$index',
        dueAt: now.add(Duration(days: 2, minutes: index)),
      );
    });
    final reminders = buildAiHomeworkReminders(notices, now: now);
    expect(reminders, hasLength(60));
    for (var i = 1; i < reminders.length; i++) {
      expect(
        reminders[i].remindAt.isBefore(reminders[i - 1].remindAt),
        isFalse,
      );
    }
    final keys = reminders.map((item) => item.noticeKey).toSet();
    expect(keys, {for (var i = 0; i < 30; i++) 'uid-$i'});
    expect(
      reminders.where((item) => item.lead == const Duration(days: 1)),
      hasLength(30),
    );
    expect(
      reminders.where((item) => item.lead == const Duration(hours: 2)),
      hasLength(30),
    );
    expect(
      reminders.where((item) => item.lead == const Duration(minutes: 30)),
      isEmpty,
    );
  });

  test('通知编号稳定、可区分且处于应用分配的区间', () {
    final idA = aiReminderNotificationId('uid-1', const Duration(days: 1));
    final idAgain = aiReminderNotificationId('uid-1', const Duration(days: 1));
    final idOtherLead = aiReminderNotificationId(
      'uid-1',
      const Duration(hours: 2),
    );
    final idOtherNotice = aiReminderNotificationId(
      'uid-2',
      const Duration(days: 1),
    );
    expect(idA, idAgain);
    expect({idA, idOtherLead, idOtherNotice}, hasLength(3));
    for (final id in [idA, idOtherLead, idOtherNotice]) {
      expect(id, inInclusiveRange(100000, 900099999));
    }
  });

  test('提前量文案', () {
    expect(aiReminderLeadLabel(const Duration(days: 1)), '1 天');
    expect(aiReminderLeadLabel(const Duration(hours: 2)), '2 小时');
    expect(aiReminderLeadLabel(const Duration(minutes: 30)), '30 分钟');
  });
}
