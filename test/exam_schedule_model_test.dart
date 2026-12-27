import 'package:flutter_test/flutter_test.dart';

import 'package:anxinclass/core/models/exam_schedule.dart';

ExamScheduleItem _item(String course, String timeRaw, {String room = 'A101'}) =>
    ExamScheduleItem(
      courseName: course,
      examName: '期末考试',
      timeRaw: timeRaw,
      campus: '西校区',
      room: room,
      seatNumber: '12',
      classes: '软件工程2401班',
    );

void main() {
  test('解析门户时间并按北京时间倒计时和分区', () {
    final now = DateTime.utc(2026, 12, 27, 13, 21, 30); // 北京 12-27 21:21:30
    final endedMorning = _item('高等数学', '2026-12-27 09:00-11:00');
    final endedEvening = _item('大学英语', '2026-12-27 19:00-21:00');
    final tonight = _item('程序设计', '2026-12-27 22:00-23:30');
    final tomorrow = _item('数据结构', '2026-12-28 09:00-11:00');
    final unknownB = _item('军事理论', '时间另行通知', room: '待定');
    final unknownA = _item('职业生涯', '待定', room: '');
    final snapshot = ExamScheduleSnapshot(
      schoolYear: '2026-2027',
      semester: '1',
      items: [
        endedMorning,
        endedEvening,
        tonight,
        tomorrow,
        unknownB,
        unknownA,
      ],
      fetchedAt: now,
    );

    expect(snapshot.termLabel, '2026-2027 第一学期');
    expect(tonight.startTime, DateTime.utc(2026, 12, 27, 22));
    expect(tonight.endTime, DateTime.utc(2026, 12, 27, 23, 30));
    expect(examDateLabel(tonight), '12/27');
    expect(examWeekdayLabel(tonight), '周日');
    expect(examTimeRange(tonight), '22:00–23:30');
    expect(examTimeRange(unknownA), '待定');
    expect(examDateLabel(unknownA), '待定');

    expect(examDaysLeft(tonight, now), 0);
    expect(examCountdownLabel(tonight, now), '今天');
    expect(examDaysLeft(tomorrow, now), 1);
    expect(examCountdownLabel(tomorrow, now), '明天');
    expect(examCountdownLabel(endedMorning, now), '已结束');
    expect(examCountdownLabel(unknownA, now), '时间待定');

    final partition = partitionExamSchedule(snapshot, now);
    expect(partition.upcoming.map((e) => e.courseName), [
      '程序设计',
      '数据结构',
      '军事理论',
      '职业生涯',
    ]);
    expect(partition.todayCount, 1);
    expect(partition.next?.courseName, '程序设计');
    expect(partition.past.map((e) => e.courseName), ['大学英语', '高等数学']);
  });

  test('异常时间字符串不崩溃且标记为时间待定', () {
    for (final raw in [
      '',
      '待定',
      '2026-02-30 09:00-11:00',
      '2026-12-27 09:00-09:00',
      '2026-12-27 25:00-26:00',
    ]) {
      final item = _item('边界测试', raw);
      expect(item.startTime, isNull, reason: raw);
      expect(item.endTime, isNull, reason: raw);
      expect(examTimeRange(item), raw.trim());
    }
  });

  test('快照 JSON 往返保留学期、时区与全部字段', () {
    final snapshot = ExamScheduleSnapshot(
      schoolYear: '2026-2027',
      semester: '2',
      fetchedAt: DateTime.utc(2026, 12, 27, 13, 21, 5),
      items: [_item('数据结构', '2026-12-29 09:00-11:00')],
    );
    final restored = ExamScheduleSnapshot.fromJson(snapshot.toJson());
    expect(restored.schoolYear, '2026-2027');
    expect(restored.semester, '2');
    expect(restored.termLabel, '2026-2027 第二学期');
    expect(restored.fetchedAt, DateTime.utc(2026, 12, 27, 13, 21, 5));
    expect(restored.items, hasLength(1));
    expect(restored.items.first.courseName, '数据结构');
    expect(restored.items.first.room, 'A101');
    expect(restored.items.first.seatNumber, '12');
    expect(restored.items.first.classes, '软件工程2401班');
    expect(restored.items.first.startTime, DateTime.utc(2026, 12, 29, 9));
  });
}
