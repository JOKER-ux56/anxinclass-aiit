import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anxinclass/core/models/course.dart';
import 'package:anxinclass/core/models/exam_schedule.dart';
import 'package:anxinclass/core/models/schedule_data.dart';
import 'package:anxinclass/core/schedule/schedule_preferences.dart';
import 'package:anxinclass/core/storage/settings_store.dart';
import 'package:anxinclass/core/widgets/widget_data.dart';
import 'package:anxinclass/data/exam_schedule_service.dart';
import 'package:anxinclass/data/schedule_service.dart';
import 'package:anxinclass/features/schedule/home_layout.dart';
import 'package:anxinclass/features/schedule/schedule_screen.dart';
import 'package:anxinclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _platforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});
const _semester = '2026-2027-1';
const _previous = '2025-2026-2';
DateTime _now() => DateTime.utc(2026, 11, 18, 7, 30); // 第 12 周，周三

const _morning = ExamScheduleItem(
  courseName: '离散数学',
  examName: '期末考试',
  timeRaw: '2026-11-18 07:45~09:17',
  campus: '西校区',
  room: '考场 A301',
  seatNumber: '037',
);
const _afternoon = ExamScheduleItem(
  courseName: '计算机网络',
  examName: '期末考试',
  timeRaw: '2026-11-18 14:13~16:03',
  campus: '西校区',
  room: '考场 B502',
  seatNumber: '046',
);
const _sunday = ExamScheduleItem(
  courseName: '大学物理',
  examName: '期末考试',
  timeRaw: '2026-11-22 10:00~11:30',
  campus: '东校区',
  room: '一教 203',
);
const _nextWeek = ExamScheduleItem(
  courseName: '概率论',
  examName: '期末考试',
  timeRaw: '2026-11-25 10:00~11:30',
  campus: '西校区',
  room: '二教 105',
);
const _undated = ExamScheduleItem(
  courseName: '军事理论',
  examName: '期末考试',
  timeRaw: '时间另行通知',
  room: '待定',
);

class _ExamSchedules extends ExamScheduleService {
  _ExamSchedules(SettingsStore store)
    : super(store: store, clock: _now, apiFactory: () => fail('不应请求安小信门户'));

  ExamScheduleSnapshot? _data;

  @override
  ExamScheduleSnapshot? get snapshot => _data;

  void publish(
    List<ExamScheduleItem> items, {
    String term = _semester,
    int minute = 26,
  }) {
    final parts = term.split('-');
    _data = ExamScheduleSnapshot(
      schoolYear: '${parts[0]}-${parts[1]}',
      semester: parts[2],
      fetchedAt: DateTime.utc(2026, 11, 17, 23, minute),
      items: items,
    );
    notifyListeners();
  }
}

Future<_ExamSchedules> _pumpSchedule(
  WidgetTester tester, {
  bool today = false,
  bool weekends = true,
  int weekCount = 20,
  List<ExamScheduleItem> exams = const [],
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final original = homeLayout.value;
  homeLayout.value = const HomeLayout(order: [HomeModule.agenda]);
  addTearDown(() => homeLayout.value = original);

  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SettingsStore(prefs, FakeCredentialStore());
  await store.load();
  await store.saveSetup(account: 'example', password: 'example', roomNo: '101');
  await store.saveSchedule(
    ScheduleData(
      semester: _semester,
      timeModeId: 'test',
      weekdays: ScheduleData.weekdayNames,
      slots: ScheduleSlot.fallback,
      courses: const [
        Course(
          name: '程序设计',
          day: 3,
          sections: [1, 2],
          weeks: [12],
          timeRange: '08:00-09:35',
          room: 'C108',
        ),
      ],
      weekCount: weekCount,
      notes: const [],
      fetchedAt: _now(),
    ),
  );
  await store.setSemesterStart(DateTime(2026, 8, 31));
  await store.saveSchedulePreferences(SchedulePreferences(weekends: weekends));
  final service = _ExamSchedules(store);
  if (exams.isNotEmpty) service.publish(exams);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => store),
        ChangeNotifierProvider<ExamScheduleService>(create: (_) => service),
        Provider(
          create: (_) => ScheduleService(
            store: store,
            widgets: WidgetPublisher(enabled: false),
            apiFactory: () => fail('不应同步课表'),
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: ScheduleScreen(showToday: today, now: _now),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return service;
}

final _grid = find.byKey(const ValueKey('week-days'));
final _dates = find.byKey(const ValueKey('week-dates'));
final _today = find.byKey(const ValueKey('today-exams'));
final _dialog = find.byType(Dialog);
Finder _button(int weekday) => find.byKey(ValueKey('exam-day-$weekday'));
Finder _within(Finder parent, String text) =>
    find.descendant(of: parent, matching: find.textContaining(text));

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _closeDialog(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(_dialog, findsNothing);
}

void main() {
  testWidgets('正常课程结束后可前往考试周，撤销时回到有效周次', (tester) async {
    final service = await _pumpSchedule(tester, weekCount: 12);
    service.publish(const [_nextWeek]);
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip(RegExp('^下一周')));
    expect(_button(3), findsOneWidget);
    service.publish(const [], minute: 28);
    await tester.pumpAndSettle();
    expect(_button(3), findsNothing);
    expect(_within(_grid, '程序设计').hitTestable(), findsOneWidget);
  }, variant: _platforms);

  testWidgets('课表只显示考试科目和地点，详情保留完整安排，课程仍可打开', (tester) async {
    await _pumpSchedule(
      tester,
      exams: const [_afternoon, _sunday, _morning, _undated],
    );
    final course = _within(_grid, '程序设计');
    expect(course.hitTestable(), findsOneWidget);
    expect(_button(3), findsOneWidget);
    for (final text in ['离散数学', '考场 A301', '计算机网络', '考场 B502']) {
      expect(_within(_dates, text), findsOneWidget, reason: text);
    }
    for (final hidden in ['07:45', '14:13', '037', '046', '西校区', '军事理论']) {
      expect(_within(_dates, hidden), findsNothing, reason: hidden);
    }
    final x = tester.getCenter(_button(3)).dx;
    final width =
        tester.getCenter(_within(_dates, '周四')).dx -
        tester.getCenter(_within(_dates, '周三')).dx;
    expect(x, closeTo(tester.getCenter(_within(_dates, '周三')).dx, width / 2));
    await _tap(tester, _button(3));
    expect(_dialog, findsOneWidget);
    for (final text in [
      '离散数学',
      'A301',
      '037',
      '07:45–09:17',
      '计算机网络',
      'B502',
      '046',
      '14:13–16:03',
      '上次查询 2026-11-18 07:26',
    ]) {
      expect(_within(_dialog, text), findsOneWidget, reason: text);
    }
    expect(_within(_dialog, '大学物理'), findsNothing);
    await _closeDialog(tester);
    await _tap(tester, course);
    expect(find.text('添加作业'), findsOneWidget);
    expect(_dialog, findsNothing);
  }, variant: _platforms);

  testWidgets('周课表只显示本周和本学期的考试，重复通知、变更和撤销不残留旧场次', (tester) async {
    final service = await _pumpSchedule(tester);
    expect(_button(3), findsNothing);
    // 模拟本学期的缓存意外返回日期相同的旧学期数据。
    service.publish(const [_afternoon], term: _previous);
    await tester.pumpAndSettle();
    expect(_button(3), findsNothing);
    service.publish(const [_morning, _afternoon]);
    await tester.pumpAndSettle();
    expect(_button(3), findsOneWidget);
    service.publish(const [_morning, _nextWeek], minute: 27);
    await tester.pumpAndSettle();
    service.publish(const [_morning, _nextWeek], minute: 27);
    await tester.pumpAndSettle();
    expect(_button(3), findsOneWidget);
    await _tap(tester, _button(3));
    expect(_within(_dialog, '离散数学'), findsOneWidget);
    expect(_within(_dialog, '07:27'), findsOneWidget);
    expect(_within(_dialog, '计算机网络'), findsNothing);
    expect(_within(_dialog, '概率论'), findsNothing);
    await _closeDialog(tester);
    await _tap(tester, find.byTooltip(RegExp('^下一周')));
    await _tap(tester, _button(3));
    expect(_within(_dialog, '概率论'), findsOneWidget);
    expect(_within(_dialog, '离散数学'), findsNothing);
    await _closeDialog(tester);
    service.publish(const [], minute: 28);
    await tester.pumpAndSettle();
    expect(_button(3), findsNothing);
    await _tap(tester, find.byTooltip(RegExp('^上一周')));
    expect(_button(3), findsNothing);
    expect(_within(_grid, '程序设计').hitTestable(), findsOneWidget);
  }, variant: _platforms);

  testWidgets('隐藏周末时周日考试仍可打开，撤销后恢复隐藏且不改偏好', (tester) async {
    final service = await _pumpSchedule(tester, weekends: false);
    expect(_within(_dates, '周日'), findsNothing);
    service.publish(const [_sunday]);
    await tester.pumpAndSettle();
    expect(_within(_dates, '周日'), findsOneWidget);
    expect(_button(7), findsOneWidget);
    if (defaultTargetPlatform != TargetPlatform.windows) {
      await tester.drag(_grid, const Offset(-240, 0));
      await tester.pumpAndSettle();
    }
    await _tap(tester, _button(7));
    expect(_within(_dialog, '大学物理'), findsOneWidget);
    await _closeDialog(tester);
    expect(service.store.schedulePreferences.weekends, isFalse);
    service.publish(const [], minute: 27);
    await tester.pumpAndSettle();
    expect(_button(7), findsNothing);
    expect(_within(_dates, '周日'), findsNothing);
  }, variant: _platforms);

  testWidgets('今日安排仅展示当日同学期考试，更新和撤销不重复、不改变课程数', (tester) async {
    final service = await _pumpSchedule(tester, today: true);
    expect(_today, findsNothing);
    expect(find.text('共 1 节课'), findsOneWidget);
    service.publish(const [_afternoon], term: _previous);
    await tester.pumpAndSettle();
    expect(_today, findsNothing);
    service.publish(const [_afternoon, _sunday, _morning, _nextWeek]);
    await tester.pumpAndSettle();
    expect(_today, findsOneWidget);
    expect(_within(_today, '离散数学'), findsOneWidget);
    expect(_within(_today, '计算机网络'), findsOneWidget);
    expect(_within(_today, '考场 A301'), findsOneWidget);
    expect(_within(_today, '考场 B502'), findsOneWidget);
    for (final hidden in ['07:45', '14:13', '037', '046', '上次查询']) {
      expect(_within(_today, hidden), findsNothing, reason: hidden);
    }
    expect(_within(_today, '大学物理'), findsNothing);
    expect(_within(_today, '概率论'), findsNothing);
    expect(find.text('共 1 节课'), findsOneWidget);
    expect(find.text('程序设计'), findsOneWidget);
    await _tap(tester, _today);
    expect(_within(_dialog, '计算机网络'), findsOneWidget);
    expect(_within(_dialog, '046'), findsOneWidget);
    service.publish(const [_morning], minute: 27);
    await tester.pumpAndSettle();
    expect(_within(_dialog, '计算机网络'), findsNothing);
    expect(_within(_dialog, '046'), findsNothing);
    await _closeDialog(tester);
    expect(_today, findsOneWidget);
    expect(_within(_today, '离散数学'), findsOneWidget);
    expect(_within(_today, '计算机网络'), findsNothing);
    service.publish(const [_sunday], minute: 28);
    await tester.pumpAndSettle();
    expect(_today, findsNothing);
    expect(find.text('共 1 节课'), findsOneWidget);
    expect(find.text('程序设计'), findsOneWidget);
  }, variant: _platforms);
}
