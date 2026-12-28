import 'dart:async';

import 'package:anxinclass/core/storage/settings_store.dart';
import 'package:anxinclass/features/aiclass/data/ai_class_api.dart';
import 'package:anxinclass/features/aiclass/data/ai_class_store.dart';
import 'package:anxinclass/features/aiclass/data/ai_reminder_scheduler.dart';
import 'package:anxinclass/features/aiclass/domain/ai_notice.dart';
import 'package:anxinclass/features/aiclass/domain/ai_reminder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _FakeApi implements AiClassApi {
  List<AiNotice> notices = [];
  final Map<String, AiNotice> details = {};
  final Map<String, Object> detailErrors = {};
  Object? error;
  Completer<void>? gate;
  final List<Completer<void>> fetchGates = [];
  final Map<String, Completer<void>> detailGates = {};
  int fetchCount = 0;
  int detailCount = 0;
  bool closed = false;

  @override
  Future<List<AiNotice>> fetchNotices({
    int maxPages = 8,
    void Function(int loaded)? onProgress,
  }) async {
    fetchCount++;
    final queued = fetchGates.isEmpty ? null : fetchGates.removeAt(0);
    if (queued != null) await queued.future;
    final wait = gate;
    if (wait != null) await wait.future;
    final failure = error;
    if (failure != null) throw failure;
    onProgress?.call(notices.length);
    return List<AiNotice>.of(notices);
  }

  @override
  Future<AiNotice> fetchDetail(AiNotice notice) async {
    detailCount++;
    final key = notice.key;
    final wait = detailGates[key];
    if (wait != null) await wait.future;
    final failure = detailErrors[key];
    if (failure != null) throw failure;
    final result = details[key];
    if (result == null) {
      throw const AiClassServiceException('缺少测试详情');
    }
    return result;
  }

  @override
  void close() {
    closed = true;
  }
}

class _FakeScheduler implements AiReminderScheduler {
  bool granted = false;
  bool enabled = false;
  bool failReplace = false;
  bool throwOnPermission = false;
  int permissionRequests = 0;
  int replaceCalls = 0;
  List<AiHomeworkReminder> last = const [];
  final List<List<AiHomeworkReminder>> history = [];

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    if (throwOnPermission) throw StateError('permission api unavailable');
    if (granted) enabled = true;
    return granted;
  }

  @override
  Future<bool> notificationsEnabled() async => enabled;

  @override
  Future<void> replace(List<AiHomeworkReminder> reminders) async {
    replaceCalls++;
    final copy = List<AiHomeworkReminder>.of(reminders);
    history.add(copy);
    if (failReplace) throw StateError('notification scheduler unavailable');
    last = copy;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late SettingsStore settings;
  late _FakeApi api;
  late _FakeScheduler scheduler;
  late DateTime current;
  late AiClassStore store;

  AiNotice notice(
    String key, {
    DateTime? dueAt,
    bool homework = true,
    bool withDetail = false,
  }) {
    return AiNotice(
      uid: key,
      id: 'id-$key',
      msgType: homework ? '3' : '1',
      title: homework ? '作业 $key' : '普通通知 $key',
      summary: '摘要 $key',
      content: withDetail ? '完成实验报告并上传' : '',
      sourceName: 'AI课堂',
      thumbnailUrl: '',
      images: withDetail
          ? ['https://cdn.example.com/$key.png']
          : const [],
      publishedAt: current.subtract(const Duration(hours: 1)),
      dueAt: dueAt,
      isHomework: homework,
      locallySeen: false,
      detailLoaded: withDetail,
    );
  }

  Future<void> settle(AiClassStore target) async {
    for (var i = 0; i < 100; i++) {
      await pumpEventQueue(times: 3);
      if (target.isLoaded && !target.isSyncing && target.lastSyncAt != null) {
        return;
      }
    }
    fail('store did not settle');
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsStore(prefs, FakeCredentialStore());
    settings.account = 'aiitexample0000';
    settings.password = 'synthetic';
    api = _FakeApi();
    scheduler = _FakeScheduler();
    current = DateTime.utc(2026, 12, 1, 8);
    store = AiClassStore(
      settings: settings,
      prefs: prefs,
      api: api,
      scheduler: scheduler,
      now: () => current,
    );
  });

  tearDown(() {
    store.dispose();
  });

  test('只读同步会去重、合并详情、本机已读、安排提醒并持久化缓存', () async {
    final due = current.add(const Duration(days: 2));
    final first = notice('uid-1');
    final duplicate = notice('uid-1').copyWith(title: '重复项');
    final ordinary = notice('uid-2', homework: false);
    api.notices = [first, duplicate, ordinary];
    api.details['uid-1'] = notice('uid-1', dueAt: due, withDetail: true);

    await store.initialize(autoSync: false);
    expect(api.fetchCount, 0);
    expect(store.isLoaded, isTrue);
    await store.refresh();

    expect(api.fetchCount, 1);
    expect(store.messages.map((item) => item.key), ['uid-1', 'uid-2']);
    expect(store.messages.first.title, '作业 uid-1');
    expect(store.messages.first.detailLoaded, isFalse);
    expect(store.unreadCount, 2);
    expect(store.homeworkCount, 1);
    expect(store.lastSyncAt, current);
    expect(store.reminders, isEmpty);
    expect(scheduler.last, isEmpty);
    expect(store.errorMessage, isNull);
    expect(store.authRequired, isFalse);

    await store.markSeen(first);
    await store.markSeen(first);
    expect(store.unreadCount, 1);
    expect(store.messages.first.locallySeen, isTrue);

    final detail = await store.loadDetail(first);
    expect(detail.content, '完成实验报告并上传');
    expect(detail.images, ['https://cdn.example.com/uid-1.png']);
    expect(detail.detailLoaded, isTrue);
    expect(detail.locallySeen, isTrue);
    expect(detail.dueAt, due);
    expect(api.detailCount, 1);
    expect(store.messages.first.content, '完成实验报告并上传');
    expect(store.messages.first.locallySeen, isTrue);
    expect(store.unreadCount, 1);
    expect(store.reminders, hasLength(3));
    expect(
      scheduler.last.map((item) => item.notificationId),
      store.reminders.map((item) => item.notificationId),
    );
    expect(scheduler.history.last, hasLength(3));

    final refreshed = first.copyWith(
      title: '作业新标题',
      summary: '新摘要',
      isHomework: false,
      detailLoaded: false,
    );
    api.notices = [refreshed, ordinary];
    await store.refresh();
    final merged = store.messages.first;
    expect(merged.title, '作业新标题');
    expect(merged.summary, '新摘要');
    expect(merged.content, '完成实验报告并上传');
    expect(merged.images, ['https://cdn.example.com/uid-1.png']);
    expect(merged.detailLoaded, isTrue);
    expect(merged.isHomework, isTrue);
    expect(merged.dueAt, due);
    expect(merged.locallySeen, isTrue);
    expect(store.reminders, hasLength(3));

    final restoredScheduler = _FakeScheduler();
    final restored = AiClassStore(
      settings: settings,
      prefs: prefs,
      api: _FakeApi(),
      scheduler: restoredScheduler,
      now: () => current,
    );
    try {
      await restored.initialize(autoSync: false);
      expect(restored.messages, hasLength(2));
      expect(restored.messages.first.title, '作业新标题');
      expect(restored.messages.first.content, '完成实验报告并上传');
      expect(restored.messages.first.locallySeen, isTrue);
      expect(restored.messages.last.locallySeen, isFalse);
      expect(restored.unreadCount, 1);
      expect(restored.reminders, hasLength(3));
      expect(restored.lastSyncAt, current);
      expect(restoredScheduler.replaceCalls, 0);
    } finally {
      restored.dispose();
    }
  });

  test('同一通知的并发详情请求共享一次网络调用，其他通知不受阻', () async {
    final due = current.add(const Duration(days: 2));
    api.notices = [notice('uid-1'), notice('uid-2', homework: false)];
    await store.initialize(autoSync: false);
    await store.refresh();
    api.details['uid-1'] = notice('uid-1', dueAt: due, withDetail: true);
    api.details['uid-2'] = notice('uid-2', homework: false, withDetail: true);
    api.detailGates['uid-1'] = Completer<void>();

    final first = notice('uid-1');
    final a = store.loadDetail(first);
    final b = store.loadDetail(first);
    final other = await store.loadDetail(notice('uid-2', homework: false));
    expect(other.content, '完成实验报告并上传');
    // uid-1 的两次请求只发一次，uid-2 自己发一次。
    expect(api.detailCount, 2);
    api.detailGates.remove('uid-1')!.complete();

    final results = await Future.wait([a, b]);
    expect(results[0].key, 'uid-1');
    expect(results[1].content, '完成实验报告并上传');
    expect(api.detailCount, 2);
    expect(store.messages.first.detailLoaded, isTrue);
    expect(store.reminders, hasLength(3));
    expect(
      store.reminders.every((item) => item.noticeKey == 'uid-1'),
      isTrue,
    );
    await store.loadDetail(store.messages.first);
    expect(api.detailCount, 2);
  });

  test('详情失败抛出原始错误，鉴权失败标记会话过期，普通错误保持本地状态', () async {
    final due = current.add(const Duration(days: 2));
    api.notices = [notice('uid-1'), notice('uid-2')];
    await store.initialize(autoSync: false);
    await store.refresh();

    api.detailErrors['uid-1'] = const AiClassServiceException('详情暂时不可用');
    await expectLater(
      store.loadDetail(notice('uid-1')),
      throwsA(isA<AiClassServiceException>()),
    );
    expect(store.authRequired, isFalse);
    expect(store.errorMessage, isNull);
    expect(store.messages.first.detailLoaded, isFalse);

    api.detailErrors['uid-2'] = const AiClassAuthException('会话已过期，请重新登录');
    await expectLater(
      store.loadDetail(notice('uid-2')),
      throwsA(isA<AiClassAuthException>()),
    );
    expect(store.authRequired, isTrue);
    expect(store.errorMessage, '会话已过期，请重新登录');
    expect(store.messages.last.detailLoaded, isFalse);
    expect(store.reminders, isEmpty);

    api.notices = [notice('uid-1'), notice('uid-2'), notice('uid-3')];
    api.details['uid-3'] = notice('uid-3', dueAt: due, withDetail: true);
    await store.refresh();
    expect(store.authRequired, isFalse);
    expect(store.errorMessage, isNull);
    await store.loadDetail(notice('uid-3'));
    expect(store.reminders, hasLength(3));
  });

  test('同步失败保留旧消息与旧同步时间，并按错误类型分类', () async {
    final due = current.add(const Duration(days: 2));
    api.notices = [notice('uid-1', dueAt: due)];
    await store.initialize(autoSync: false);
    await store.refresh();
    final oldMessages = store.messages;
    final oldReminders = store.reminders;
    final oldSyncAt = store.lastSyncAt;
    expect(oldReminders, hasLength(3));

    api.error = const AiClassAuthException('登录已失效');
    await store.refresh();
    expect(store.authRequired, isTrue);
    expect(store.errorMessage, '登录已失效');
    expect(store.messages, same(oldMessages));
    expect(store.reminders, same(oldReminders));
    expect(store.lastSyncAt, oldSyncAt);
    expect(api.fetchCount, 2);
    expect(scheduler.replaceCalls, 1);
    // 鉴权失败后自动刷新不再发请求。
    current = current.add(const Duration(hours: 2));
    await store.refreshIfStale();
    expect(api.fetchCount, 2);

    api.error = const AiClassNetworkException('网络不可达');
    await store.refresh();
    expect(store.authRequired, isFalse);
    expect(store.errorMessage, '网络不可达');
    expect(store.messages, same(oldMessages));

    api.error = StateError('unexpected');
    await store.refresh();
    expect(store.authRequired, isFalse);
    expect(store.errorMessage, '同步失败，请稍后重试');
    expect(store.messages, hasLength(1));
    expect(store.reminders, hasLength(3));

    api.error = const AiClassServiceException('服务暂时不可用');
    await store.refresh();
    expect(store.errorMessage, '服务暂时不可用');
    expect(store.messages, hasLength(1));
    expect(store.authRequired, isFalse);
  });

  test('未配置账号不发请求；手动刷新期间重复调用复用同一任务；过期刷新按15分钟节流', () async {
    final unconfigured = AiClassStore(
      settings: settings..account = '   ',
      prefs: prefs,
      api: api,
      scheduler: scheduler,
      now: () => current,
    );
    try {
      await unconfigured.initialize(autoSync: false);
      expect(unconfigured.isConfigured, isFalse);
      await unconfigured.refresh();
      expect(unconfigured.errorMessage, '请先在设置中登录教务账号');
      expect(unconfigured.authRequired, isFalse);
      await unconfigured.refreshIfStale();
      expect(api.fetchCount, 0);
    } finally {
      unconfigured.dispose();
    }
    settings.account = 'aiitexample0000';
    settings.password = 'synthetic';
    api.notices = [notice('uid-1', dueAt: current.add(const Duration(days: 2)))];
    api.gate = Completer<void>();
    await store.initialize(autoSync: false);
    final a = store.refresh();
    final b = store.refresh();
    expect(store.isSyncing, isTrue);
    await pumpEventQueue();
    expect(api.fetchCount, 1);
    api.gate!.complete();
    api.gate = null;
    await Future.wait([a, b]);
    expect(store.isSyncing, isFalse);
    expect(store.lastSyncAt, current);
    expect(store.reminders, hasLength(3));

    current = current.add(const Duration(minutes: 14));
    await store.refreshIfStale();
    expect(api.fetchCount, 1);
    current = current.add(const Duration(minutes: 1));
    await store.refreshIfStale();
    expect(api.fetchCount, 2);
    expect(store.lastSyncAt, current);
    await store.refreshIfStale();
    expect(api.fetchCount, 2);
  });

  test('切换账号立即清空内存与旧提醒，再加载新作用域缓存并自动刷新', () async {
    api.notices = [
      notice('uid-1', dueAt: current.add(const Duration(days: 2))),
    ];
    await store.initialize(autoSync: false);
    await store.refresh();
    await store.markAllSeen();
    expect(store.unreadCount, 0);
    expect(scheduler.last, hasLength(3));

    api.notices = [
      notice('uid-9', dueAt: current.add(const Duration(days: 2))),
      notice('uid-10', homework: false),
    ];
    scheduler.history.clear();
    scheduler.replaceCalls = 0;
    settings.account = 'aiitexample0001';
    settings.notifyListeners();

    expect(store.isLoaded, isFalse);
    expect(store.messages, isEmpty);
    expect(store.reminders, isEmpty);
    expect(store.lastSyncAt, isNull);
    expect(store.unreadCount, 0);
    await settle(store);
    expect(api.fetchCount, 2);
    expect(api.closed, isFalse);
    expect(store.messages.map((item) => item.key), ['uid-9', 'uid-10']);
    expect(store.messages.every((item) => !item.locallySeen), isTrue);
    expect(store.unreadCount, 2);
    expect(store.reminders, hasLength(3));
    expect(scheduler.history.first, isEmpty);
    expect(scheduler.last, hasLength(3));
    expect(scheduler.last.every((item) => item.noticeKey == 'uid-9'), isTrue);

    final restored = AiClassStore(
      settings: settings,
      prefs: prefs,
      api: _FakeApi(),
      scheduler: _FakeScheduler(),
      now: () => current,
    );
    try {
      await restored.initialize(autoSync: false);
      expect(restored.messages.map((item) => item.key), ['uid-9', 'uid-10']);
    } finally {
      restored.dispose();
    }
  });

  test('通知授权需显式请求；调度失败标记不可用但保留作业数据', () async {
    final due = current.add(const Duration(days: 2));
    api.notices = [notice('uid-1', dueAt: due)];
    await store.initialize(autoSync: false);
    await store.refresh();
    expect(store.notificationsEnabled, isFalse);
    expect(store.remindersAvailable, isTrue);
    expect(scheduler.replaceCalls, 1);

    expect(await store.enableNotifications(), isFalse);
    expect(scheduler.permissionRequests, 1);
    expect(scheduler.replaceCalls, 1);
    expect(store.notificationsEnabled, isFalse);

    scheduler.granted = true;
    expect(await store.enableNotifications(), isTrue);
    expect(store.notificationsEnabled, isTrue);
    expect(scheduler.replaceCalls, 2);
    expect(scheduler.last, hasLength(3));

    scheduler.failReplace = true;
    await store.refresh();
    expect(store.remindersAvailable, isFalse);
    expect(store.reminders, hasLength(3));
    expect(store.messages, hasLength(1));
    expect(store.errorMessage, isNull);
    expect(store.notificationsEnabled, isTrue);
    expect(await store.enableNotifications(), isTrue);
    expect(store.remindersAvailable, isFalse);

    scheduler
      ..failReplace = false
      ..throwOnPermission = true;
    await store.refresh();
    expect(store.remindersAvailable, isTrue);
    expect(await store.enableNotifications(), isTrue);
    expect(store.notificationsEnabled, isTrue);
    expect(scheduler.last, hasLength(3));
  });

  test('账号切换不会被旧账号进行中的同步阻塞，旧结果会按作用域丢弃', () async {
    final oldGate = Completer<void>();
    final newGate = Completer<void>();
    api.fetchGates.addAll([oldGate, newGate]);
    api.notices = [
      notice('uid-a', dueAt: current.add(const Duration(days: 2))),
    ];
    await store.initialize(autoSync: false);
    final oldSync = store.refresh();
    await pumpEventQueue();
    expect(api.fetchCount, 1);
    expect(store.isSyncing, isTrue);

    api.notices = [
      notice('uid-b', dueAt: current.add(const Duration(days: 2))),
    ];
    settings.account = 'aiitexample0001';
    settings.notifyListeners();
    await pumpEventQueue();
    expect(api.fetchCount, 2);
    expect(store.messages, isEmpty);

    newGate.complete();
    await settle(store);
    expect(store.messages.single.key, 'uid-b');
    expect(store.isSyncing, isFalse);

    oldGate.complete();
    await oldSync;
    await pumpEventQueue();
    expect(store.messages.single.key, 'uid-b');
    expect(store.isSyncing, isFalse);
    expect(store.authRequired, isFalse);
    expect(store.errorMessage, isNull);
  });

  test('账号切换丢弃旧账号进行中的详情任务，新账号重新请求自己的详情', () async {
    api.notices = [notice('uid-1')];
    await store.initialize(autoSync: false);
    await store.refresh();
    api.details['uid-1'] = notice(
      'uid-1',
      dueAt: current.add(const Duration(days: 2)),
      withDetail: true,
    );
    final gate = Completer<void>();
    api.detailGates['uid-1'] = gate;
    final oldDetail = store.loadDetail(store.messages.first);
    await pumpEventQueue();
    expect(api.detailCount, 1);

    api.notices = [notice('uid-1')];
    settings.account = 'aiitexample0001';
    settings.notifyListeners();
    await settle(store);
    expect(store.messages.single.detailLoaded, isFalse);
    expect(store.messages.single.locallySeen, isFalse);
    expect(api.detailCount, 1);

    api.detailGates.remove('uid-1');
    final fresh = await store.loadDetail(store.messages.first);
    expect(api.detailCount, 2);
    expect(fresh.content, '完成实验报告并上传');
    expect(store.messages.single.detailLoaded, isTrue);
    expect(store.reminders, hasLength(3));

    gate.complete();
    await oldDetail;
    await pumpEventQueue();
    expect(store.messages.single.detailLoaded, isTrue);
    expect(store.messages.single.locallySeen, isFalse);
    expect(store.reminders, hasLength(3));
  });

  test('释放后停止监听账号变化并关闭客户端', () async {
    await store.initialize(autoSync: false);
    store.dispose();
    settings.account = 'aiitexample0002';
    settings.notifyListeners();
    await pumpEventQueue();
    expect(api.closed, isTrue);
    expect(api.fetchCount, 0);
    // tearDown 会再次 dispose；重建一个已被释放的替身避免重复释放。
    store = AiClassStore(
      settings: settings,
      prefs: prefs,
      api: _FakeApi(),
      scheduler: _FakeScheduler(),
    );
  });
}
