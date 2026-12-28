/// 安小信门户「考试信息」接口 `selectExamInformation.do` 返回的排考条目。
class ExamScheduleItem {
  const ExamScheduleItem({
    this.courseName = '',
    this.examName = '',
    this.timeRaw = '',
    this.campus = '',
    this.room = '',
    this.seatNumber = '',
    this.classes = '',
  });

  final String courseName;
  final String examName;
  final String timeRaw;
  final String campus;
  final String room;
  final String seatNumber;
  final String classes;

  static final _range = RegExp(
    r'(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})\s*[-~～–—]\s*(\d{1,2}):(\d{2})',
  );

  /// 门户打印的是北京时间墙上时间；返回 UTC 标记的墙上时间，便于不依赖设备时区解析。
  (DateTime, DateTime)? get _wallRange {
    final match = _range.firstMatch(timeRaw.trim());
    if (match == null) return null;
    int part(int i) => int.parse(match[i]!);
    final year = part(1), month = part(2), day = part(3);
    final sh = part(4), sm = part(5), eh = part(6), em = part(7);
    final date = DateTime.utc(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    if (sh > 23 || sm > 59 || eh > 23 || em > 59) return null;
    final start = DateTime.utc(year, month, day, sh, sm);
    var end = DateTime.utc(year, month, day, eh, em);
    if (!end.isAfter(start)) return null;
    return (start, end);
  }

  DateTime? get startTime => _wallRange?.$1;
  DateTime? get endTime => _wallRange?.$2;

  Map<String, dynamic> toJson() => {
    'courseName': courseName,
    'examName': examName,
    'timeRaw': timeRaw,
    'campus': campus,
    'room': room,
    'seatNumber': seatNumber,
    'classes': classes,
  };

  factory ExamScheduleItem.fromJson(Map<String, dynamic> json) =>
      ExamScheduleItem(
        courseName: '${json['courseName'] ?? ''}',
        examName: '${json['examName'] ?? ''}',
        timeRaw: '${json['timeRaw'] ?? ''}',
        campus: '${json['campus'] ?? ''}',
        room: '${json['room'] ?? ''}',
        seatNumber: '${json['seatNumber'] ?? ''}',
        classes: '${json['classes'] ?? ''}',
      );
}

class ExamScheduleSnapshot {
  const ExamScheduleSnapshot({
    required this.schoolYear,
    required this.semester,
    required this.items,
    required this.fetchedAt,
  });

  final String schoolYear;
  final String semester;
  final List<ExamScheduleItem> items;
  final DateTime fetchedAt;

  /// 与教务课表的学期键（如 `2026-2027-1`）对齐。
  String get termCode {
    final year = schoolYear.trim();
    final term = semester.trim();
    if (RegExp(r'^\d{4}-\d{4}-[12]$').hasMatch(term)) return term;
    if (RegExp(r'^\d{4}-\d{4}$').hasMatch(year) &&
        RegExp(r'^[12]$').hasMatch(term)) {
      return '$year-$term';
    }
    return '';
  }

  String get termLabel {
    final sem = switch (semester.trim()) {
      '1' => '第一学期',
      '2' => '第二学期',
      final other => other,
    };
    return [schoolYear.trim(), sem].where((s) => s.isNotEmpty).join(' ');
  }

  Map<String, dynamic> toJson() => {
    'schoolYear': schoolYear,
    'semester': semester,
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
    'items': items.map((item) => item.toJson()).toList(growable: false),
  };

  factory ExamScheduleSnapshot.fromJson(Map<String, dynamic> json) =>
      ExamScheduleSnapshot(
        schoolYear: '${json['schoolYear'] ?? ''}',
        semester: '${json['semester'] ?? ''}',
        fetchedAt: DateTime.parse('${json['fetchedAt']}').toUtc(),
        items: [
          for (final row in (json['items'] as List? ?? const []))
            if (row is Map)
              ExamScheduleItem.fromJson(Map<String, dynamic>.from(row)),
        ],
      );
}

/// 按北京时间把考试分成待考 / 已结束，并保留原顺序中的时间不确定项。
class ExamSchedulePartition {
  const ExamSchedulePartition({
    required this.upcoming,
    required this.todayCount,
    required this.past,
  });

  final List<ExamScheduleItem> upcoming;
  final int todayCount;
  final List<ExamScheduleItem> past;

  ExamScheduleItem? get next => upcoming.isEmpty ? null : upcoming.first;
}

String examDateLabel(ExamScheduleItem item) {
  final start = item.startTime;
  if (start == null) return '待定';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(start.month)}/${two(start.day)}';
}

String examWeekdayLabel(ExamScheduleItem item) {
  final start = item.startTime;
  if (start == null) return '';
  const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return names[start.weekday - 1];
}

String examTimeRange(ExamScheduleItem item) {
  final range = item._wallRange;
  if (range == null) return item.timeRaw.trim();
  String two(int v) => v.toString().padLeft(2, '0');
  final start = range.$1, end = range.$2;
  return '${two(start.hour)}:${two(start.minute)}–${two(end.hour)}:${two(end.minute)}';
}

/// 返回距考试还有几天；今天为 0，已经过去为负数，时间未定返回 null。
int? examDaysLeft(ExamScheduleItem item, DateTime now) {
  final start = item.startTime;
  if (start == null) return null;
  final wallNow = now.toUtc().add(const Duration(hours: 8));
  final today = DateTime.utc(wallNow.year, wallNow.month, wallNow.day);
  final day = DateTime.utc(start.year, start.month, start.day);
  return day.difference(today).inDays;
}

String examCountdownLabel(ExamScheduleItem item, DateTime now) {
  if (isExamPast(item, now)) return '已结束';
  final days = examDaysLeft(item, now);
  if (days == null) return '时间待定';
  if (days == 0) return '今天';
  if (days == 1) return '明天';
  return '$days 天后';
}

/// 以绝对时间判断考试是否已结束；时间未定的考试不算结束。
bool isExamPast(ExamScheduleItem item, DateTime now) {
  final end = item.endTime;
  if (end == null) return false;
  // end 与「当前 UTC + 8 小时」都是带 UTC 标记的北京时间墙上时间。
  return end.isBefore(now.toUtc().add(const Duration(hours: 8)));
}

ExamSchedulePartition partitionExamSchedule(
  ExamScheduleSnapshot snapshot,
  DateTime now,
) {
  bool isPast(ExamScheduleItem item) => isExamPast(item, now);

  int compareUpcoming(ExamScheduleItem a, ExamScheduleItem b) {
    final first = a.startTime, second = b.startTime;
    if (first == null) {
      return second == null ? a.courseName.compareTo(b.courseName) : 1;
    }
    if (second == null) return -1;
    return first.compareTo(second);
  }

  final upcoming = snapshot.items.where((item) => !isPast(item)).toList()
    ..sort(compareUpcoming);
  final past = snapshot.items.where(isPast).toList()
    ..sort((a, b) {
      final first = a.startTime, second = b.startTime;
      if (first == null) {
        return second == null ? a.courseName.compareTo(b.courseName) : 1;
      }
      if (second == null) return -1;
      return second.compareTo(first);
    });
  final today = upcoming.where((item) => examDaysLeft(item, now) == 0).length;
  return ExamSchedulePartition(
    upcoming: upcoming,
    todayCount: today,
    past: past,
  );
}
