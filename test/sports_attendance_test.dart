import 'dart:async';
import 'dart:convert';

import 'package:anxinclass/core/storage/settings_store.dart';
import 'package:anxinclass/features/aiclass/data/ai_reminder_scheduler.dart';
import 'package:anxinclass/features/sports/data/sports_attendance_api.dart';
import 'package:anxinclass/features/sports/data/sports_attendance_store.dart';
import 'package:anxinclass/features/sports/domain/sports_attendance.dart';
import 'package:anxinclass/features/sports/domain/sports_attendance_reminder.dart';
import 'package:anxinclass/features/tasks/sports_attendance_task.dart';
import 'package:anxinclass/features/tasks/sports_attendance_page.dart';
import 'package:anxinclass/features/tasks/task_model.dart';
import 'package:anxinclass/features/tasks/task_store.dart';
import 'package:anxinclass/features/tasks/tasks.dart';
import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _FakeSportsApi implements SportsAttendanceApi {
  List<SportsAttendanceTask> tasks = [];
  final List<Object?> nextErrors = [];
  Object? refreshError;
  Completer<void>? gate;
  int fetchCount = 0;
  int refreshCount = 0;
  bool closed = false;

  @override
  Future<List<SportsAttendanceTask>> fetchTasks() async {
    fetchCount++;
    final wait = gate;
    if (wait != null) await wait.future;
    if (nextErrors.isNotEmpty) {
      final error = nextErrors.removeAt(0);
      if (error != null) throw error;
    }
    return List<SportsAttendanceTask>.of(tasks);
  }

  @override
  Future<void> refreshSession() async {
    refreshCount++;
    final failure = refreshError;
    if (failure != null) throw failure;
  }

  @override
  void close() {
    closed = true;
  }
}

class _FakeSportsScheduler implements SportsAttendanceReminderScheduler {
  bool granted = false;
  bool enabled = false;
  bool failReplace = false;
  bool throwOnPermission = false;
  bool throwOnRead = false;
  int permissionRequests = 0;
  int replaceCalls = 0;
  List<SportsAttendanceReminder> last = const [];
  final List<List<SportsAttendanceReminder>> history = [];

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    if (throwOnPermission) throw StateError('permission api unavailable');
    if (granted) enabled = true;
    return granted;
  }

  @override
  Future<bool> notificationsEnabled() async {
    if (throwOnRead) throw StateError('notification plugin unavailable');
    return enabled;
  }

  @override
  Future<void> replaceSportsReminders(
    List<SportsAttendanceReminder> reminders,
  ) async {
    replaceCalls++;
    final copy = List<SportsAttendanceReminder>.of(reminders);
    history.add(copy);
    if (failReplace) throw StateError('notification scheduler unavailable');
    last = copy;
  }
}

SportsAttendanceTask _attendance(
  String key, {
  String title = '晨练一',
  int requiredMinutes = 60,
  int completedMinutes = 20,
  SportsAttendanceState state = SportsAttendanceState.active,
  DateTime? deadline,
}) => SportsAttendanceTask(
  key: key,
  title: title,
  requiredMinutes: requiredMinutes,
  completedMinutes: completedMinutes,
  state: state,
  deadline: deadline,
);

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  late SettingsStore settings;
  late _FakeSportsApi api;
  late _FakeSportsScheduler scheduler;
  late DateTime current;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore();
    settings = SettingsStore(prefs, credentials);
    settings.account = 'sports-student-a';
    settings.password = 'test-only';
    current = DateTime(2026, 12, 20, 10);
    api = _FakeSportsApi();
    scheduler = _FakeSportsScheduler();
  });

  SportsAttendanceStore makeStore({
    _FakeSportsApi? source,
    List<Duration> reminderRetryDelays = const [],
  }) => SportsAttendanceStore(
    settings: settings,
    prefs: prefs,
    api: source ?? api,
    scheduler: scheduler,
    now: () => current,
    reminderRetryDelays: reminderRetryDelays,
  );

  Future<void> configureSportsCookies() => settings.saveScheduleCookies(
    jsonEncode({
      'accessToken': 'test-token',
      'userCode': 'sports-demo-0001',
      'userName': '示例同学',
      'userType': '1',
    }),
  );

  group('体育考勤提醒与只读镜像', () {
    test('只在截止前按 1 天、2 小时、30 分钟生成提醒', () {
      final due = current.add(const Duration(days: 3));
      final task = _attendance('task-1', deadline: due);
      final reminders = buildSportsAttendanceReminders([
        task,
        _attendance(
          'task-done',
          state: SportsAttendanceState.completed,
          deadline: due,
        ),
        _attendance(
          'task-unknown',
          state: SportsAttendanceState.unknown,
          deadline: due,
        ),
      ], now: current);

      expect(reminders, hasLength(3));
      expect(reminders.map((item) => item.lead.inMinutes), [
        Duration(days: 1).inMinutes,
        Duration(hours: 2).inMinutes,
        Duration(minutes: 30).inMinutes,
      ]);
      expect(reminders.map((item) => item.taskKey), everyElement('task-1'));
      expect(
        reminders.map((item) => item.notificationId).toSet(),
        hasLength(3),
      );
      expect(reminders.first.title, '体育考勤即将截止');
      expect(reminders.first.body, contains('晨练一'));
      expect(reminders.first.body, contains('已记录 20/60 分钟'));
      expect(reminders.first.body, contains('1天后截止'));
      expect(reminders.first.body, contains('12-23 10:00'));
      expect(
        reminders.every((item) => item.notificationId >= 1000000000),
        isTrue,
      );
    });

    test('截止在两小时内时跳过已过去或此刻的提醒', () {
      final due = current.add(const Duration(hours: 2));
      final reminders = buildSportsAttendanceReminders([
        _attendance('task-1', deadline: due),
      ], now: current);

      expect(reminders, hasLength(1));
      expect(reminders.single.lead, const Duration(minutes: 30));
      expect(
        reminders.single.remindAt,
        due.subtract(const Duration(minutes: 30)),
      );
      expect(reminders.single.body, contains('30分钟后截止'));
    });

    test('无截止时间、已过期、已完成和未知状态都不提醒', () {
      expect(
        buildSportsAttendanceReminders([
          _attendance('no-deadline'),
          _attendance(
            'past',
            deadline: current.subtract(const Duration(minutes: 1)),
          ),
          _attendance(
            'done',
            state: SportsAttendanceState.completed,
            deadline: current.add(const Duration(days: 2)),
          ),
          _attendance(
            'unknown',
            state: SportsAttendanceState.unknown,
            deadline: current.add(const Duration(days: 2)),
          ),
        ], now: current),
        isEmpty,
      );
    });

    test('任务镜像保留稳定标识、进度和平台完成状态', () {
      final due = current.add(const Duration(days: 2));
      final task = _attendance('task-1', deadline: due);
      final mapped = sportsAttendanceTask(task, syncedAt: current);

      expect(mapped.id, sportsAttendanceTaskId('task-1'));
      expect(mapped.id, sportsAttendanceTaskId(' task-1 '));
      expect(mapped.origin, TaskOrigin.sportsAttendance);
      expect(mapped.title, '晨练一');
      expect(mapped.note, '已记录 20/60 分钟');
      expect(mapped.due, due);
      expect(mapped.dueKnown, isTrue);
      expect(mapped.done, isFalse);
      expect(mapped.weekly, isFalse);

      final completed = sportsAttendanceTask(
        _attendance('task-1', state: SportsAttendanceState.completed),
        syncedAt: current,
      );
      expect(completed.done, isTrue);
      expect(completed.completedAt, current);
      expect(completed.dueKnown, isFalse);

      final syncedLater = current.add(const Duration(hours: 1));
      final preserved = sportsAttendanceTask(
        _attendance('task-1', state: SportsAttendanceState.completed),
        syncedAt: syncedLater,
        previous: completed,
      );
      expect(preserved.completedAt, current);

      final reopened = sportsAttendanceTask(
        task,
        syncedAt: syncedLater,
        previous: completed,
      );
      expect(reopened.done, isFalse);
      expect(reopened.completedAt, isNull);
      expect(reopened.dueKnown, isTrue);
      expect(reopened.due, due);
    });
  });

  group('体育考勤只读接口', () {
    test('大一大二携带完整身份字段读取任务并不调用写接口', () async {
      await configureSportsCookies();
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/checkDsStudent.do')) {
          return _json({'flag': true, 'result': '大一大二学生'});
        }
        if (request.url.path.endsWith('/auto/clubInfo.do')) {
          return _json({
            'flag': true,
            'rows': [
              {
                'autoId': 'auto-1',
                'name': '晨练一',
                'requiredTime': '60',
                'completeTime': '20',
                'startDate': '2026-12-01 00:00:00',
                'endDate': '2026-12-31 23:59:59',
                'checkState': '1',
                'memberId': 'demo-member',
              },
              {'autoId': 'auto-1', 'name': '重复任务', 'checkState': '1'},
              {
                'name': '夜跑',
                'requiredTime': 30,
                'completeTime': 5,
                'endDate': '2026/12/25 21:30',
                'checkState': '2',
              },
              {'id': 'id-3', 'title': '待确认项目', 'checkState': '9'},
              'invalid-row',
            ],
          });
        }
        return _json({'flag': false, 'msg': 'unexpected endpoint'});
      });
      final sportsApi = SportsAttendanceClient(
        settings: settings,
        client: client,
      );

      final tasks = await sportsApi.fetchTasks();

      expect(requests, hasLength(2));
      expect(requests[0].method, 'POST');
      expect(
        requests[0].url.toString(),
        'http://sports.aiit.edu.cn:8082/mobile/sportApp/checkDsStudent.do',
      );
      expect(requests[0].bodyFields, {
        'studentCode': 'sports-demo-0001',
        'accessToken': 'test-token',
        'access_token': 'test-token',
        'userCode': 'sports-demo-0001',
        '_userCode': 'sports-demo-0001',
        'xh': 'sports-demo-0001',
        'userName': '示例同学',
        '_userType[0]': '1',
        '_userType[1]': '1',
      });
      expect(
        requests[1].url.toString(),
        'http://sports.aiit.edu.cn:8082/mobile/auto/clubInfo.do',
      );
      expect(requests[1].bodyFields['grade'], '大一大二学生');
      expect(requests[1].bodyFields['accessToken'], 'test-token');
      expect(
        requests.every((request) => !request.url.path.contains('newAutoInfo')),
        isTrue,
      );

      expect(tasks, hasLength(3));
      final first = tasks[0];
      expect(first.key, 'auto-1');
      expect(first.title, '晨练一');
      expect(first.requiredMinutes, 60);
      expect(first.completedMinutes, 20);
      expect(first.remainingMinutes, 40);
      expect(first.progress, closeTo(1 / 3, 0.0001));
      expect(first.state, SportsAttendanceState.active);
      expect(first.rawCheckState, '1');
      expect(first.deadline, DateTime(2026, 12, 31, 23, 59, 59));

      final second = tasks[1];
      expect(second.title, '夜跑');
      expect(second.key, contains('夜跑'));
      expect(second.state, SportsAttendanceState.completed);
      expect(second.deadline, DateTime(2026, 12, 25, 21, 30));

      final third = tasks[2];
      expect(third.key, 'id-3');
      expect(third.title, '待确认项目');
      expect(third.state, SportsAttendanceState.unknown);
      expect(third.deadline, isNull);
    });

    test('大三大四不请求任务接口', () async {
      await configureSportsCookies();
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        return _json({'flag': true, 'result': '大三大四学生'});
      });
      final sportsApi = SportsAttendanceClient(
        settings: settings,
        client: client,
      );

      expect(await sportsApi.fetchTasks(), isEmpty);
      expect(paths, ['/mobile/sportApp/checkDsStudent.do']);
    });

    test('业务失败且提示登录失效时抛出鉴权异常', () async {
      await configureSportsCookies();
      final client = MockClient(
        (_) async => _json({'flag': false, 'result': 'token已失效，请重新登录'}),
      );
      final sportsApi = SportsAttendanceClient(
        settings: settings,
        client: client,
      );

      await expectLater(
        sportsApi.fetchTasks(),
        throwsA(isA<SportsAttendanceAuthException>()),
      );
    });

    test('HTTP 401/403 视为登录失效，其他状态码视为平台异常', () async {
      await configureSportsCookies();
      final unauthorized = SportsAttendanceClient(
        settings: settings,
        client: MockClient(
          (_) async => _json({'msg': 'unauthorized'}, status: 401),
        ),
      );
      await expectLater(
        unauthorized.fetchTasks(),
        throwsA(isA<SportsAttendanceAuthException>()),
      );

      final unavailable = SportsAttendanceClient(
        settings: settings,
        client: MockClient((_) async => _json({'msg': 'busy'}, status: 503)),
      );
      await expectLater(
        unavailable.fetchTasks(),
        throwsA(
          isA<SportsAttendanceException>().having(
            (error) => error.message,
            'message',
            contains('HTTP 503'),
          ),
        ),
      );
    });

    test('缺少 token 或学号时不发请求并提示重新登录', () async {
      var requested = false;
      final client = MockClient((_) async {
        requested = true;
        return _json({'flag': true, 'result': '大一大二学生'});
      });
      final sportsApi = SportsAttendanceClient(
        settings: settings,
        client: client,
      );

      await expectLater(
        sportsApi.fetchTasks(),
        throwsA(isA<SportsAttendanceAuthException>()),
      );
      expect(requested, isFalse);
    });
  });

  group('体育考勤 Store', () {
    test('同步成功后更新内存、缓存和本地提醒；鉴权失败会重登重试一次', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      api.nextErrors.add(const SportsAttendanceAuthException('登录状态已失效'));
      final store = makeStore();

      await store.initialize(autoSync: false);
      expect(store.isLoaded, isTrue);
      await store.refresh();

      expect(api.fetchCount, 2);
      expect(api.refreshCount, 1);
      expect(store.tasks.single.key, 'task-1');
      expect(store.activeCount, 1);
      expect(store.completedCount, 0);
      expect(store.lastSyncAt, current.toUtc());
      expect(store.errorMessage, isNull);
      expect(store.authRequired, isFalse);
      expect(scheduler.last, hasLength(3));
      expect(scheduler.last.first.taskKey, 'task-1');
      final sportsCacheKeys = prefs
          .getKeys()
          .where(
            (key) =>
                key.startsWith('sports_attendance.v1.') &&
                key.endsWith('.tasks'),
          )
          .toList();
      expect(sportsCacheKeys, hasLength(1));
      expect(prefs.getString(sportsCacheKeys.single), contains('task-1'));

      final restoredApi = _FakeSportsApi();
      final scheduler2 = _FakeSportsScheduler();
      final restored = SportsAttendanceStore(
        settings: settings,
        prefs: prefs,
        api: restoredApi,
        scheduler: scheduler2,
        now: () => current,
        reminderRetryDelays: const [],
      );
      await restored.initialize(autoSync: false);
      expect(restoredApi.fetchCount, 0);
      expect(restored.tasks.single.key, 'task-1');
      expect(restored.reminders, hasLength(3));
      expect(restored.lastSyncAt, current.toUtc());
    });

    test('同步失败保留上次快照和提醒，仅设置错误', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();
      final previousSync = store.lastSyncAt;
      final previousReminders = scheduler.last;

      api.nextErrors.add(const SportsAttendanceException('平台维护'));
      current = current.add(const Duration(minutes: 5));
      await store.refresh();

      expect(store.tasks.single.key, 'task-1');
      expect(store.errorMessage, '平台维护');
      expect(store.authRequired, isFalse);
      expect(store.lastSyncAt, previousSync);
      expect(scheduler.last, previousReminders);
    });

    test('重登失败标记需要重新登录且保留旧快照', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();

      api.nextErrors.add(const SportsAttendanceAuthException('登录状态已失效'));
      api.refreshError = const SportsAttendanceAuthException('重新登录失败');
      await store.refresh();

      expect(api.refreshCount, 1);
      expect(store.tasks.single.key, 'task-1');
      expect(store.authRequired, isTrue);
      expect(store.errorMessage, '重新登录失败');
    });

    test('并发刷新共享同一个请求', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      api.gate = Completer<void>();
      final store = makeStore();
      await store.initialize(autoSync: false);

      final first = store.refresh();
      final second = store.refresh();
      expect(identical(first, second), isTrue);
      expect(api.fetchCount, 1);
      expect(store.isSyncing, isTrue);

      api.gate!.complete();
      await Future.wait([first, second]);
      expect(api.fetchCount, 1);
      expect(store.isSyncing, isFalse);
      expect(store.tasks.single.key, 'task-1');
    });

    test('系统设置授权后补排缓存，调度失败可重试且不重复联网', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      addTearDown(store.dispose);
      await store.initialize(autoSync: false);
      await store.refresh();
      expect(store.notificationsEnabled, isFalse);
      expect(store.remindersAvailable, isTrue);

      scheduler.throwOnRead = true;
      await store.refreshIfStale();
      expect(store.notificationsEnabled, isFalse);
      expect(store.remindersAvailable, isFalse);
      scheduler
        ..throwOnRead = false
        ..enabled = true
        ..failReplace = true;
      await Future.wait([store.refreshIfStale(), store.refreshIfStale()]);
      expect(store.notificationsEnabled, isTrue);
      expect(store.remindersAvailable, isFalse);
      expect(scheduler.replaceCalls, 2);

      scheduler.failReplace = false;
      await store.refreshIfStale();
      expect(store.remindersAvailable, isTrue);
      expect(scheduler.last, hasLength(3));
      await store.refreshIfStale();
      expect(scheduler.replaceCalls, 3);
      expect(scheduler.permissionRequests, 0);
      expect(api.fetchCount, 1);
    });

    test('请求权限出错但系统已授权时仍安排考勤提醒', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      addTearDown(store.dispose);
      await store.initialize(autoSync: false);
      await store.refresh();
      scheduler
        ..enabled = true
        ..throwOnPermission = true;
      expect(await store.enableNotifications(), isTrue);
      expect(store.remindersAvailable, isTrue);
      expect(scheduler.replaceCalls, 2);
      expect(scheduler.last, hasLength(3));
    });

    test('显式请求通知权限后安排提醒；调度失败不影响任务数据', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();
      expect(store.notificationsEnabled, isFalse);
      expect(scheduler.permissionRequests, 0);

      scheduler.granted = true;
      final enabled = await store.enableNotifications();
      expect(enabled, isTrue);
      expect(store.notificationsEnabled, isTrue);
      expect(scheduler.permissionRequests, 1);
      expect(scheduler.last, hasLength(3));
      expect(store.remindersAvailable, isTrue);

      scheduler.failReplace = true;
      final store2 = makeStore();
      await store2.initialize(autoSync: false);
      await store2.refresh();
      expect(store2.tasks.single.key, 'task-1');
      expect(store2.reminders, hasLength(3));
      expect(store2.remindersAvailable, isFalse);
    });

    test('切换账号立即清空旧快照与旧提醒，并按新作用域重新加载', () async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();
      expect(store.tasks, hasLength(1));
      expect(scheduler.last, hasLength(3));

      api.tasks = [];
      await settings.saveSetup(
        account: 'sports-student-b',
        password: 'test-only',
        roomNo: '0101',
      );
      expect(store.tasks, isEmpty);
      expect(store.reminders, isEmpty);
      expect(store.lastSyncAt, isNull);
      expect(scheduler.last, isEmpty);
      await pumpEventQueue(times: 10);
      expect(store.isLoaded, isTrue);
      expect(store.tasks, isEmpty);
      expect(api.fetchCount, 2);
    });
  });

  group('体育考勤界面', () {
    Widget wrap(
      Widget child, {
      SportsAttendanceStore? store,
      SettingsStore? settingsStore,
    }) {
      final material = MaterialApp(home: child);
      if (store == null && settingsStore == null) return material;
      return MultiProvider(
        providers: [
          if (settingsStore != null)
            ChangeNotifierProvider<SettingsStore>.value(value: settingsStore),
          if (store != null)
            ChangeNotifierProvider<SportsAttendanceStore>.value(value: store),
        ],
        child: material,
      );
    }

    testWidgets('考勤页已授权但调度失败时自动重试，不误报权限被拒绝', (tester) async {
      api.tasks = [
        _attendance('task-1', deadline: current.add(const Duration(days: 2))),
      ];
      final store = makeStore(
        reminderRetryDelays: const [Duration(seconds: 1)],
      );
      addTearDown(store.dispose);
      await store.initialize(autoSync: false);
      await store.refresh();
      scheduler
        ..granted = true
        ..failReplace = true;
      await tester.pumpWidget(wrap(const SportsAttendancePage(), store: store));
      await tester.tap(find.text('开启截止提醒'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('通知权限已开启，体育考勤截止提醒将自动重试'), findsOneWidget);
      expect(find.text('正在恢复'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      expect(store.notificationsEnabled, isTrue);
      expect(store.remindersAvailable, isFalse);
      expect(store.remindersRecovering, isTrue);
      expect(find.text('测试提醒'), findsOneWidget);
      expect(find.text('截止提醒已开启'), findsNothing);
      scheduler.failReplace = false;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(store.remindersAvailable, isTrue);
      expect(store.remindersRecovering, isFalse);
      expect(store.reminders, hasLength(3));
      await tester.pumpAndSettle();
      expect(find.text('截止提醒已开启'), findsOneWidget);
      expect(find.text('正在恢复'), findsNothing);
      expect(find.text('测试提醒'), findsOneWidget);
      expect(scheduler.last, hasLength(3));
    });

    testWidgets('未授权时不会自动申请通知权限，仍由用户开启提醒', (tester) async {
      api.tasks = [
        _attendance('task-1', deadline: current.add(const Duration(days: 2))),
      ];
      final store = makeStore(
        reminderRetryDelays: const [Duration(seconds: 1)],
      );
      addTearDown(store.dispose);
      await store.initialize(autoSync: false);
      await tester.pumpWidget(wrap(const SportsAttendancePage(), store: store));
      await tester.pumpAndSettle();
      expect(store.notificationsEnabled, isFalse);
      expect(store.remindersRecovering, isFalse);
      expect(find.text('开启截止提醒'), findsOneWidget);
      expect(find.text('正在恢复'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(scheduler.permissionRequests, 0);
      expect(scheduler.replaceCalls, 0);
      expect(store.notificationsEnabled, isFalse);
    });

    testWidgets('考勤提醒两次自动重试仍失败后静默停止，不再提示或保留恢复按钮', (tester) async {
      api.tasks = [
        _attendance('task-1', deadline: current.add(const Duration(days: 2))),
      ];
      final store = makeStore(
        reminderRetryDelays: const [Duration(seconds: 1), Duration(seconds: 3)],
      );
      addTearDown(store.dispose);
      await store.initialize(autoSync: false);
      await store.refresh();
      scheduler
        ..granted = true
        ..failReplace = true;
      await tester.pumpWidget(wrap(const SportsAttendancePage(), store: store));
      await tester.tap(find.text('开启截止提醒'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final calls = scheduler.replaceCalls;
      expect(store.notificationsEnabled, isTrue);
      expect(store.remindersAvailable, isFalse);
      expect(store.remindersRecovering, isTrue);
      expect(store.remindersSilent, isFalse);
      expect(find.text('正在恢复'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      expect(find.text('测试提醒'), findsOneWidget);

      // 第 1 秒第 1 次自动重试，仍失败，继续等第 3 秒。
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(scheduler.replaceCalls, calls + 1);
      expect(store.remindersAvailable, isFalse);
      expect(store.remindersRecovering, isTrue);
      expect(find.text('正在恢复'), findsOneWidget);

      // 第 4 秒前不会提前发起第 2 次重试。
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(scheduler.replaceCalls, calls + 1);
      expect(store.remindersRecovering, isTrue);

      // 第 4 秒第 2 次自动重试仍失败：静默收尾，恢复为可主动开启的普通状态。
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(scheduler.replaceCalls, calls + 2);
      expect(store.notificationsEnabled, isTrue);
      expect(store.remindersAvailable, isFalse);
      expect(store.remindersRecovering, isFalse);
      expect(store.remindersSilent, isTrue);
      expect(store.reminders, hasLength(3));
      // 首次点击时那一条确认提示会正常消失，不会继续重复弹出。
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('正在恢复'), findsNothing);
      expect(find.text('开启截止提醒'), findsOneWidget);
      expect(find.textContaining('自动恢复'), findsNothing);
      expect(find.textContaining('自动重试'), findsNothing);
      expect(find.textContaining('暂不可用'), findsNothing);
      expect(find.textContaining('重试'), findsNothing);
      expect(find.text('测试提醒'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);

      // 此后没有继续重试或循环弹出提示的定时器。
      await tester.pump(const Duration(minutes: 10));
      await tester.pump();
      expect(scheduler.replaceCalls, calls + 2);
      expect(store.remindersSilent, isTrue);
      expect(find.byType(SnackBar), findsNothing);

      // 首页考勤入口同样回到普通未开启文案，不再显示恢复或错误样式。
      await TaskStore.of(settings).importSportsAttendance(store.tasks);
      await tester.pumpWidget(
        wrap(
          Scaffold(body: TasksCard(now: current)),
          store: store,
          settingsStore: settings,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('开启提醒'), findsOneWidget);
      expect(find.text('消息提示：晨练一将于 12月22日 10:00 截止'), findsOneWidget);
      expect(find.textContaining('自动恢复'), findsNothing);
      expect(find.textContaining('正在重试'), findsNothing);
      expect(find.textContaining('暂不可用'), findsNothing);
      expect(tester.takeException(), isNull);

      // 用户主动开启会重新获得完整额度，成功后首页提示恢复正常。
      scheduler.failReplace = false;
      await tester.tap(find.text('开启提醒'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.notificationsEnabled, isTrue);
      expect(store.remindersAvailable, isTrue);
      expect(store.remindersRecovering, isFalse);
      expect(store.remindersSilent, isFalse);
      expect(scheduler.replaceCalls, calls + 3);
      expect(store.reminders, hasLength(3));
      expect(find.text('开启提醒'), findsNothing);
      expect(find.text('消息提示已开启 · 截止前1天、2小时、30分钟提醒'), findsOneWidget);
      expect(find.text('体育考勤截止提醒已开启'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('考勤页显示自主练习任务与只读提示', (tester) async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();
      addTearDown(store.dispose);

      await tester.pumpWidget(wrap(const SportsAttendancePage(), store: store));
      await tester.pumpAndSettle();

      expect(find.text('体育考勤'), findsOneWidget);
      expect(find.text('自主练习'), findsOneWidget);
      expect(find.text('晨练一'), findsOneWidget);
      expect(find.text('进行中'), findsWidgets);
      expect(find.text('已记录 20/60 分钟'), findsOneWidget);
      expect(find.text('还需 40 分钟'), findsOneWidget);
      expect(find.textContaining('截止 12月22日 10:00'), findsOneWidget);

      await tester.tap(find.text('晨练一'));
      await tester.pumpAndSettle();
      expect(find.text('状态：进行中'), findsOneWidget);
      expect(find.textContaining('完成打卡或修改数据请前往学校体育考勤平台'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.text('状态：进行中'), findsNothing);
    });

    testWidgets('首页作业与待办直接显示体育考勤任务、进度和消息提示', (tester) async {
      final due = current.add(const Duration(days: 2));
      api.tasks = [
        _attendance('task-1', deadline: due),
        _attendance(
          'task-2',
          title: '耐力跑',
          state: SportsAttendanceState.completed,
        ),
      ];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();
      await TaskStore.of(settings).importSportsAttendance(store.tasks);
      addTearDown(store.dispose);

      await tester.pumpWidget(
        wrap(
          Scaffold(body: TasksCard(now: current)),
          store: store,
          settingsStore: settings,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('进行中 1 项 · 已完成 1 项'), findsOneWidget);
      expect(find.text('晨练一'), findsOneWidget);
      expect(find.text('已记录 20/60 分钟'), findsOneWidget);
      expect(find.text('还需 40 分钟'), findsOneWidget);
      expect(find.text('截止 12月22日 10:00'), findsOneWidget);
      expect(find.text('消息提示：晨练一将于 12月22日 10:00 截止'), findsOneWidget);
      expect(find.text('开启提醒'), findsOneWidget);

      scheduler.granted = true;
      await tester.tap(find.text('开启提醒'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(scheduler.permissionRequests, 1);
      expect(store.notificationsEnabled, isTrue);
      expect(scheduler.last, hasLength(3));
      expect(find.text('体育考勤截止提醒已开启'), findsOneWidget);
      expect(find.text('开启提醒'), findsNothing);
      expect(find.text('消息提示已开启 · 截止前1天、2小时、30分钟提醒'), findsOneWidget);
      await tester.pumpAndSettle();

      await tester.tap(find.text('体育考勤'));
      await tester.pumpAndSettle();
      expect(find.text('自主练习'), findsOneWidget);
      expect(find.text('耐力跑'), findsOneWidget);
    });

    testWidgets('首页考勤任务只读展示且不会重复成普通待办', (tester) async {
      final messenger =
          TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        backgroundChannel,
        (call) async => true,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(backgroundChannel, null),
      );
      final due = current.add(const Duration(hours: 6));
      final taskStore = TaskStore.of(settings);
      api.tasks = [_attendance('task-1', deadline: due)];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();
      await taskStore.importSportsAttendance(store.tasks);
      addTearDown(store.dispose);

      await tester.pumpWidget(
        wrap(
          Scaffold(body: TasksCard(now: current)),
          store: store,
          settingsStore: settings,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('晨练一'), findsOneWidget);
      expect(find.text('已记录 20/60 分钟'), findsOneWidget);
      expect(find.text('体育考勤'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      await tester.tap(find.text('晨练一'));
      await tester.pumpAndSettle();
      expect(find.textContaining('该任务由体育考勤平台管理'), findsOneWidget);
    });

    testWidgets('首页体育考勤在窄屏和大字号下不溢出', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final due = current.add(const Duration(hours: 6));
      api.tasks = [
        _attendance('task-1', deadline: due),
        _attendance(
          'task-2',
          title: '耐力跑',
          deadline: due.add(const Duration(days: 1)),
        ),
        _attendance(
          'task-3',
          title: '校园阳光长跑',
          deadline: due.add(const Duration(days: 2)),
        ),
      ];
      final store = makeStore();
      await store.initialize(autoSync: false);
      await store.refresh();
      addTearDown(store.dispose);

      await tester.pumpWidget(
        wrap(
          Scaffold(
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.6)),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: TasksCard(now: current),
                ),
              ),
            ),
          ),
          store: store,
          settingsStore: settings,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('体育考勤'), findsOneWidget);
      expect(find.text('晨练一'), findsOneWidget);
      expect(find.text('开启提醒'), findsOneWidget);
    });
  });
}
