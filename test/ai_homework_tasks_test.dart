import 'dart:convert';

import 'package:anxinclass/core/storage/settings_store.dart';
import 'package:anxinclass/features/aiclass/domain/ai_notice.dart';
import 'package:anxinclass/features/schedule/cat_profile.dart';
import 'package:anxinclass/features/tasks/ai_homework_task.dart';
import 'package:anxinclass/features/tasks/task_model.dart';
import 'package:anxinclass/features/tasks/task_store.dart';
import 'package:anxinclass/features/tasks/tasks.dart';
import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

AiNotice _notice(
  String key, {
  String title = '实验报告',
  String source = '物理',
  DateTime? dueAt,
  bool homework = true,
}) => AiNotice(
  uid: key,
  id: key,
  msgType: homework ? 'homework' : 'notice',
  title: title,
  summary: '',
  content: '',
  sourceName: source,
  thumbnailUrl: '',
  images: const [],
  publishedAt: DateTime(2026, 12, 13),
  dueAt: dueAt,
  isHomework: homework,
  locallySeen: false,
  detailLoaded: false,
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late SharedPreferences prefs;
  late SettingsStore settings;
  late TaskStore store;
  late DateTime now;
  final published = <List<Map<String, dynamic>>>[];

  CatProfile catProfile() => CatProfile.fromJson(
    jsonDecode(prefs.getString(catProfileKey(settings.account))!),
  );

  setUp(() async {
    messenger.setMockMethodCallHandler(backgroundChannel, (call) async => true);
    addTearDown(
      () => messenger.setMockMethodCallHandler(backgroundChannel, null),
    );
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsStore(prefs, FakeCredentialStore());
    await settings.load();
    await settings.saveSetup(
      account: ' test-student-a ',
      password: 'test-only',
      roomNo: '1001',
    );
    now = DateTime(2026, 12, 14, 9);
    published.clear();
    store = TaskStore(
      settings,
      clock: () => now,
      publish: (items) async => published.add(items),
    );
  });

  Widget app(Widget child) => ChangeNotifierProvider.value(
    value: settings,
    child: MaterialApp(home: child),
  );

  test(
    'imports only homework, keeps a stable id and projects no private fields',
    () async {
      final due = DateTime(2026, 12, 16, 18);
      final homework = _notice('fif:course:class:1', dueAt: due);
      await store.importAiHomework([
        homework,
        _notice('fif:course:class:2', title: '普通通知', homework: false),
      ]);

      expect(store.ready, isTrue);
      final task = store.items.single;
      expect(task.id, aiHomeworkTaskId('fif:course:class:1'));
      expect(task.title, '实验报告');
      expect(task.origin, TaskOrigin.aiClassroom);
      expect(task.sourceName, '物理');
      expect(task.due, due);
      expect(task.dueKnown, isTrue);
      expect(task.weekly, isFalse);
      expect(task.projection().keys, ['id', 'title', 'due', 'weekly']);
      expect(jsonEncode(task.projection()), isNot(contains('物理')));
      expect(published.single, [task.projection()]);

      final calls = published.length;
      await store.importAiHomework([homework]);
      expect(store.items, hasLength(1));
      expect(published, hasLength(calls));

      final raw = jsonEncode(store.items.single.toJson());
      final restored = TaskItem.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      expect(restored.toJson(), store.items.single.toJson());
      expect(restored.origin, TaskOrigin.aiClassroom);
      expect(restored.dueKnown, isTrue);
    },
  );

  test(
    'fills an unknown deadline from detail without overwriting local edits',
    () async {
      await store.importAiHomework([_notice('fif:course:class:3', source: '')]);
      final initial = store.items.single;
      expect(initial.dueKnown, isFalse);
      expect(initial.sourceName, 'AI课堂');

      final edited = TaskItem(
        id: initial.id,
        title: '我的实验记录',
        due: DateTime(2026, 12, 20, 12),
        priority: TaskPriority.high,
        subtasks: [TaskSubtask('整理数据')],
        origin: initial.origin,
        sourceName: initial.sourceName,
        dueKnown: false,
      );
      await store.save(store.session, edited, original: initial);

      final actual = DateTime(2026, 12, 18, 10);
      await store.importAiHomework([
        _notice('fif:course:class:3', title: '远端新标题', dueAt: actual),
      ]);
      final updated = store.items.single;
      expect(updated.title, '我的实验记录');
      expect(updated.priority, TaskPriority.high);
      expect(updated.subtasks.single.title, '整理数据');
      expect(updated.sourceName, 'AI课堂');
      expect(updated.due, actual);
      expect(updated.dueKnown, isTrue);

      await store.importAiHomework([
        _notice(
          'fif:course:class:3',
          title: '远端再改标题',
          dueAt: DateTime(2026, 12, 22, 10),
        ),
      ]);
      expect(store.items.single.due, actual);
      expect(store.items.single.title, '我的实验记录');
    },
  );

  test('finishing and reopening an AI task rewards one fish and mirrors stay idempotent', () async {
    final homework = _notice('fif:course:class:4', dueAt: now);
    await store.importAiHomework([homework]);
    final task = store.items.single;
    expect(prefs.containsKey(catProfileKey(settings.account)), isFalse);

    await store.toggle(store.session, task);
    expect(store.items.single.done, isTrue);
    expect(store.items.single.origin, TaskOrigin.aiClassroom);
    expect(catProfile().fish, 1);

    await store.importAiHomework([homework]);
    expect(store.items, hasLength(1));
    expect(store.items.single.done, isTrue);
    expect(catProfile().fish, 1);

    await store.toggle(store.session, store.items.single);
    expect(store.items.single.done, isFalse);
    expect(store.items.single.origin, TaskOrigin.aiClassroom);
    expect(catProfile().fish, 1);

    await store.toggle(store.session, store.items.single);
    expect(catProfile().fish, 1);
    await expectLater(
      store.delete(store.session, store.items.single),
      throwsStateError,
    );
  });

  test('unknown deadlines are excluded from week statistics and calendars but completion still counts', () {
    final unknown = TaskItem(
      title: '待确认作业',
      due: now,
      dueKnown: false,
      origin: TaskOrigin.aiClassroom,
    );
    final known = TaskItem(title: '本周作业', due: now);
    final pending = TaskWeekStats([unknown, known], now);
    expect(pending.due, 1);
    expect(pending.completed, 0);
    final finished = TaskWeekStats([
      unknown.occurrence(completed: now),
      known,
    ], now);
    expect(finished.due, 1);
    expect(finished.completed, 1);
    expect(finished.overdue, 0);
  });

  testWidgets(
    'home card shows future AI homework and completing it adds a fish',
    (tester) async {
      final data = TaskStore.of(settings);
      final due = DateTime(2026, 12, 20, 18);
      await data.importAiHomework([
        _notice('fif:course:class:5', title: '课程论文', dueAt: due),
      ]);
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(children: [TasksCard(now: now)]),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('课程论文'), findsOneWidget);
      expect(find.text('AI课堂 · 物理'), findsOneWidget);
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(data.items.single.done, isTrue);
      expect(catProfile().fish, 1);
    },
  );

  testWidgets('unknown AI deadline shows a pending label instead of overdue', (
    tester,
  ) async {
    final data = TaskStore.of(settings);
    await data.importAiHomework([_notice('fif:course:class:6', source: '')]);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: ListView(children: [TasksCard(now: now)]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('实验报告'), findsOneWidget);
    expect(find.text('AI课堂'), findsOneWidget);
    expect(find.text('截止待定'), findsOneWidget);
    expect(find.textContaining('逾期'), findsNothing);
  });
}
