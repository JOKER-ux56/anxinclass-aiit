import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/academic_term.dart';
import '../../core/models/exam_schedule.dart';
import '../../core/models/schedule_data.dart';
import '../../core/storage/settings_store.dart';
import '../../data/exam_schedule_service.dart';

DateTime _beijing(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 8));

// Date-only coordinates avoid daylight-saving offsets on devices outside China.
DateTime _day(DateTime date) => DateTime.utc(date.year, date.month, date.day);

String _subject(ExamScheduleItem item) {
  final course = item.courseName.trim();
  if (course.isNotEmpty) return course;
  final exam = item.examName.trim();
  return exam.isNotEmpty ? exam : '考试';
}

String _location(ExamScheduleItem item) {
  final room = item.room.trim();
  return room.isNotEmpty ? room : '地点待定';
}

String _title(ExamScheduleItem item) {
  final exam = item.examName.trim();
  final course = item.courseName.trim();
  if (exam.isEmpty) return course.isNotEmpty ? course : '考试安排';
  if (course.isEmpty || exam == course) return exam;
  return '$exam · $course';
}

/// Exams stay separate from editable lessons, exports and course statistics.
class TimetableExams {
  TimetableExams(this.data, DateTime first, {int days = 7}) {
    final start = _day(first);
    for (final item in data?.items ?? const <ExamScheduleItem>[]) {
      final time = item.startTime;
      if (time == null) continue;
      final date = _day(time);
      final offset = date.difference(start).inDays;
      if (offset < 0 || offset >= days) continue;
      byDay.putIfAbsent(date.weekday, () => []).add(item);
    }
    for (final items in byDay.values) {
      items.sort((a, b) => a.startTime!.compareTo(b.startTime!));
    }
  }

  final ExamScheduleSnapshot? data;
  final byDay = <int, List<ExamScheduleItem>>{};
  bool get isEmpty => byDay.isEmpty;
  bool get hasWeekend => byDay.containsKey(6) || byDay.containsKey(7);
  List<ExamScheduleItem> get all {
    final items = byDay.values.expand((items) => items).toList();
    items.sort((a, b) => a.startTime!.compareTo(b.startTime!));
    return items;
  }

  String get stamp =>
      DateFormat('yyyy-MM-dd HH:mm').format(_beijing(data!.fetchedAt));

  static TimetableExams today(BuildContext context, DateTime now) =>
      TimetableExams(
        watch(context, AcademicTerm.current(now)),
        _beijing(now),
        days: 1,
      );

  static ExamScheduleSnapshot? forTerm(
    ExamScheduleSnapshot? data,
    String? semester,
  ) {
    if (data == null ||
        semester == null ||
        !AcademicTerm.valid(semester) ||
        data.termCode != semester) {
      return null;
    }
    return data;
  }

  static ExamScheduleSnapshot? watch(BuildContext context, String? semester) =>
      forTerm(context.watch<ExamScheduleService?>()?.snapshot, semester);

  static bool hasDated(ExamScheduleSnapshot? data) =>
      data?.items.any((item) => item.startTime != null) ?? false;

  static Set<int> weeks(SettingsStore store, ExamScheduleSnapshot? data) {
    if (data == null ||
        (store.schedule != null &&
            data.termCode != store.schedule?.semester)) {
      return const {};
    }
    final term = data.termCode.isNotEmpty
        ? data.termCode
        : (store.schedule?.semester ?? '');
    final start = store.semesterStart ?? SemesterCalendar.defaultStart(term);
    final monday = _day(start).subtract(Duration(days: start.weekday - 1));
    final result = <int>{};
    for (final item in data.items) {
      if (item.startTime case final time?) {
        final days = _day(time).difference(monday).inDays;
        if (days >= 0 && days < 53 * 7) result.add(days ~/ 7 + 1);
      }
    }
    return result;
  }

  static int maxWeek(SettingsStore store, ExamScheduleSnapshot? data) => weeks(
    store,
    data,
  ).fold(store.maxWeek, (max, week) => week > max ? week : max);

  void open(BuildContext context, {int? weekday}) {
    final term = data!.termCode;
    final revision = context.read<SettingsStore>().revision;
    final selected = weekday == null
        ? all
        : (byDay[weekday] ?? const <ExamScheduleItem>[]);
    showDialog<void>(
      context: context,
      builder: (context) {
        final store = context.watch<SettingsStore>();
        final latest = watch(context, term);
        final valid =
            store.revision == revision &&
            latest?.termCode == term &&
            latest?.fetchedAt == data!.fetchedAt;
        return AlertDialog(
          scrollable: true,
          title: Text(weekday == null ? '本周考试' : '考试安排'),
          content: SizedBox(
            width: 410,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: valid
                  ? [
                      Text(
                        '上次查询 $stamp（北京时间）',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      for (final item in selected) ...[
                        const Divider(height: 26),
                        Text(
                          _title(item),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${DateFormat('M月d日').format(item.startTime!)}  ${examTimeRange(item)}',
                        ),
                        Text(
                          [
                            if (item.campus.trim().isNotEmpty)
                              item.campus.trim(),
                            _location(item),
                            if (item.seatNumber.trim().isNotEmpty)
                              '${item.seatNumber.trim()} 号座',
                          ].join(' · '),
                        ),
                      ],
                      const SizedBox(height: 14),
                      const Text('考试安排可能变动，请以学校最新通知为准。'),
                    ]
                  : [const Text('账号或考试安排已更新，请关闭后重新查看。')],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Widget cell(BuildContext context, int weekday, double height) {
    final items = byDay[weekday];
    if (items == null) return SizedBox(height: height);
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 1, 2, 4),
        child: Material(
          color: colors.errorContainer,
          borderRadius: BorderRadius.circular(9),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('exam-day-$weekday'),
            onTap: () => open(context, weekday: weekday),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Center(
                child: DefaultTextStyle(
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onErrorContainer,
                    fontSize: 11,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) => FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: constraints.maxWidth,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < items.length; i++) ...[
                              if (i > 0) const SizedBox(height: 2),
                              Text(
                                _subject(items[i]),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(_location(items[i])),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TodayExams extends StatelessWidget {
  const TodayExams({super.key, required this.exams});
  final TimetableExams exams;

  @override
  Widget build(BuildContext context) {
    if (exams.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      key: const ValueKey('today-exams'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: colors.errorContainer,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => exams.open(context, weekday: exams.byDay.keys.first),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '今日考试 · ${exams.all.length} 场',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onErrorContainer,
                  ),
                ),
                for (final item in exams.all) ...[
                  const SizedBox(height: 8),
                  Text(
                    _subject(item),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onErrorContainer,
                    ),
                  ),
                  Text(
                    _location(item),
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
