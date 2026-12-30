import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/storage/settings_store.dart';
import '../../aiclass/data/ai_reminder_scheduler.dart';
import '../../aiclass/data/reminder_retry.dart';
import '../domain/sports_attendance.dart';
import '../domain/sports_attendance_reminder.dart';
import 'sports_attendance_api.dart';

typedef _SportsScope = ({String fingerprint, int revision});

/// 体育考勤只读缓存、手动/自动同步与本地截止提醒。
///
/// 服务端 rows 是权威来源：同步成功后用完整快照覆盖本账号的体育任务镜像。
class SportsAttendanceStore extends ChangeNotifier {
  SportsAttendanceStore({
    required SettingsStore settings,
    this._prefs,
    SportsAttendanceApi? api,
    SportsAttendanceReminderScheduler? scheduler,
    DateTime Function()? now,
    List<Duration> reminderRetryDelays = defaultReminderRetryDelays,
  }) : _settings = settings,
       _scheduler = scheduler ?? const NoopAiReminderScheduler(),
       _now = now ?? DateTime.now,
       _ownsApi = api == null,
       _revision = settings.revision,
       _accountFingerprint = _fingerprint(settings.account) {
    _api = api ?? SportsAttendanceClient(settings: settings);
    _reminderRetries = ReminderRetryController(
      delays: reminderRetryDelays,
      onRetry: _retryReminders,
    );
    _settings.addListener(_onSettingsChanged);
  }

  static const Duration autoSyncInterval = Duration(minutes: 15);

  final SettingsStore _settings;
  final SharedPreferences? _prefs;
  final SportsAttendanceReminderScheduler _scheduler;
  final DateTime Function() _now;
  final bool _ownsApi;
  late final ReminderRetryController _reminderRetries;
  late SportsAttendanceApi _api;
  late String _accountFingerprint;
  late int _revision;

  bool _disposed = false;
  bool _loaded = false;
  bool _syncing = false;
  // null 表示无法读取系统权限，区别于用户明确关闭通知。
  bool? _notificationsEnabled = false;
  bool _remindersAvailable = true;
  bool _authRequired = false;
  String? _errorMessage;
  DateTime? _lastSyncAt;
  List<SportsAttendanceTask> _tasks = const [];
  List<SportsAttendanceReminder> _reminders = const [];
  Future<void>? _initializing;
  Future<void>? _syncTask;
  Future<void>? _resumeTask;

  bool get isLoaded => _loaded;
  bool get isSyncing => _syncing;
  bool get authRequired => _authRequired;
  String? get errorMessage => _errorMessage;
  DateTime? get lastSyncAt => _lastSyncAt;
  bool get notificationsEnabled => _notificationsEnabled == true;
  bool get remindersAvailable =>
      _notificationsEnabled != null && _remindersAvailable;

  /// 首次失败后的两次自动重试仍在进行；界面只展示恢复状态，不提供手动重试。
  bool get remindersRecovering => _reminderRetries.isRecovering;

  /// 两次自动重试都失败后静默停止：不再重试，界面也不展示失败提示。
  bool get remindersSilent => _reminderRetries.isExhausted;

  bool get isConfigured =>
      _settings.account.trim().isNotEmpty && _settings.password.isNotEmpty;
  List<SportsAttendanceTask> get tasks => _tasks;
  List<SportsAttendanceReminder> get reminders => _reminders;
  int get activeCount => _tasks.where((task) => task.isActive).length;
  int get completedCount => _tasks.where((task) => task.isCompleted).length;

  static String _fingerprint(String account) =>
      sha256.convert(utf8.encode(account.trim().toLowerCase())).toString();

  _SportsScope get _scope =>
      (fingerprint: _accountFingerprint, revision: _revision);

  bool _scopeMatches(_SportsScope scope) =>
      scope.fingerprint == _accountFingerprint && scope.revision == _revision;

  String _baseKey(_SportsScope scope) =>
      'sports_attendance.v1.${scope.fingerprint}.${scope.revision}';
  String _tasksKey(_SportsScope scope) => '${_baseKey(scope)}.tasks';
  String _lastSyncKey(_SportsScope scope) => '${_baseKey(scope)}.last_sync';

  Future<SharedPreferences> _resolvePrefs() async =>
      _prefs ?? await SharedPreferences.getInstance();

  Future<void> initialize({bool autoSync = true}) {
    if (_disposed) return Future<void>.value();
    return _initializing ??= _initialize(autoSync);
  }

  Future<void> _initialize(bool autoSync) async {
    final scope = _scope;
    await _loadFromCache();
    if (_disposed || !_scopeMatches(scope)) return;
    _loaded = true;
    await _readPermissionState();
    if (_disposed || !_scopeMatches(scope)) return;
    // 升级前可能只保存了缓存，未成功向系统登记这些提醒。
    if (autoSync &&
        !_shouldAutoSync() &&
        notificationsEnabled &&
        _reminders.isNotEmpty) {
      await _applyReminders(_reminders);
      if (_disposed || !_scopeMatches(scope)) return;
    }
    _notify();
    if (autoSync && _shouldAutoSync()) {
      unawaited(_refreshIfStale(restoreOnFailure: true));
    }
  }

  bool _shouldAutoSync() {
    if (!isConfigured || _authRequired) return false;
    final last = _lastSyncAt;
    return last == null ||
        _now().toUtc().difference(last.toUtc()) >= autoSyncInterval;
  }

  /// 从系统设置返回时总是复查本机权限，缓存新鲜时不发网络请求。
  Future<void> refreshIfStale() {
    final running = _resumeTask;
    if (running != null) return running;
    late final Future<void> task;
    task = _refreshIfStale().whenComplete(() {
      if (identical(_resumeTask, task)) _resumeTask = null;
    });
    return _resumeTask = task;
  }

  Future<void> _refreshIfStale({bool restoreOnFailure = false}) async {
    if (_disposed) return;
    final scope = _scope;
    if (!_loaded) await initialize(autoSync: false);
    if (_disposed || !_scopeMatches(scope)) return;
    if (_syncing || _shouldAutoSync()) {
      await refresh();
      // 同步成功时已重新安排提醒并检查权限。离线时仍可用缓存恢复。
      if (_disposed || !_scopeMatches(scope) || _errorMessage == null) return;
    }
    final wasEnabled = notificationsEnabled;
    final wasAvailable = remindersAvailable;
    await _readPermissionState();
    if (_disposed || !_scopeMatches(scope)) return;
    if (notificationsEnabled &&
        (!wasEnabled ||
            !wasAvailable ||
            (restoreOnFailure && _reminders.isNotEmpty))) {
      await _applyReminders(_reminders);
      if (_disposed || !_scopeMatches(scope)) return;
    }
    if (wasEnabled != notificationsEnabled ||
        wasAvailable != remindersAvailable) {
      _notify();
    }
  }

  Future<void> _readPermissionState() async {
    final scope = _scope;
    bool? enabled;
    try {
      enabled = await _scheduler.notificationsEnabled();
    } catch (_) {
      enabled = null;
    }
    if (_disposed || !_scopeMatches(scope)) return;
    _notificationsEnabled = enabled;
    if (enabled == null) {
      _reminderRetries.schedule();
    } else if (!enabled) {
      // 用户明确关闭通知时没有可自动执行的任务；重新授权后立即安排提醒。
      _remindersAvailable = true;
      _reminderRetries.reset();
    } else if (_remindersAvailable) {
      _reminderRetries.reset();
    }
  }

  Future<void> _retryReminders() async {
    if (_disposed) return;
    final scope = _scope;
    await _readPermissionState();
    if (_disposed || !_scopeMatches(scope)) return;
    if (_notificationsEnabled == true && !_remindersAvailable) {
      await _applyReminders(_reminders);
      if (_disposed || !_scopeMatches(scope)) return;
    }
    if (_notificationsEnabled == true && _remindersAvailable) {
      _reminderRetries.reset();
    }
    _notify();
  }

  Future<void> _loadFromCache() async {
    try {
      final prefs = await _resolvePrefs();
      final scope = _scope;
      final rawTasks = prefs.getString(_tasksKey(scope));
      final rawLastSync = prefs.getString(_lastSyncKey(scope));
      final loaded = <SportsAttendanceTask>[];
      if (rawTasks != null && rawTasks.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawTasks);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is! Map) continue;
              try {
                loaded.add(
                  SportsAttendanceTask.fromCacheJson(
                    Map<String, dynamic>.from(item),
                  ),
                );
              } catch (_) {}
            }
          }
        } catch (_) {}
      }
      DateTime? lastSync;
      if (rawLastSync != null) lastSync = DateTime.tryParse(rawLastSync);
      if (_disposed || !_scopeMatches(scope)) return;
      _tasks = List.unmodifiable(loaded);
      _lastSyncAt = lastSync;
      _reminders = List.unmodifiable(
        buildSportsAttendanceReminders(_tasks, now: _now()),
      );
    } catch (_) {}
  }

  Future<void> refresh() {
    final running = _syncTask;
    if (running != null) return running;
    late final Future<void> tracked;
    tracked = _performSync().whenComplete(() {
      if (identical(_syncTask, tracked)) _syncTask = null;
    });
    _syncTask = tracked;
    return tracked;
  }

  Future<void> _performSync() async {
    if (_disposed || _syncing) return;
    final scope = _scope;
    if (_settings.account.trim().isEmpty) {
      _errorMessage = '请先在设置中登录教务账号';
      _authRequired = false;
      _notify();
      return;
    }
    _syncing = true;
    _errorMessage = null;
    _authRequired = false;
    _notify();
    try {
      late List<SportsAttendanceTask> fresh;
      try {
        fresh = await _api.fetchTasks();
      } on SportsAttendanceAuthException {
        if (_disposed || !_scopeMatches(scope)) return;
        await _api.refreshSession();
        if (_disposed || !_scopeMatches(scope)) return;
        fresh = await _api.fetchTasks();
      }
      if (_disposed || !_scopeMatches(scope)) return;
      final reminders = buildSportsAttendanceReminders(fresh, now: _now());
      final lastSync = _now().toUtc();
      _tasks = List.unmodifiable(fresh);
      _reminders = List.unmodifiable(reminders);
      _lastSyncAt = lastSync;
      _errorMessage = null;
      _authRequired = false;
      await _persist(scope, fresh, lastSync);
      if (_disposed || !_scopeMatches(scope)) return;
      await _applyReminders(reminders);
    } on SportsAttendanceException catch (error) {
      if (_disposed || !_scopeMatches(scope)) return;
      _errorMessage = error.message;
      _authRequired = error is SportsAttendanceAuthException;
    } catch (_) {
      if (_disposed || !_scopeMatches(scope)) return;
      _errorMessage = '同步失败，请稍后重试';
      _authRequired = false;
    } finally {
      if (!_disposed && _scopeMatches(scope)) {
        _syncing = false;
        _notify();
      }
    }
  }

  Future<bool> enableNotifications() async {
    if (_disposed) return false;
    _reminderRetries.reset();
    final scope = _scope;
    var granted = false;
    try {
      granted = await _scheduler.requestPermission();
    } catch (_) {
      granted = false;
    }
    if (_disposed || !_scopeMatches(scope)) return false;
    await _readPermissionState();
    if (_disposed || !_scopeMatches(scope)) return false;
    if (granted || notificationsEnabled) await _applyReminders(_reminders);
    if (_disposed || !_scopeMatches(scope)) return false;
    _notify();
    return notificationsEnabled;
  }

  Future<void> _applyReminders(List<SportsAttendanceReminder> reminders) async {
    final scope = _scope;
    var available = true;
    try {
      await _scheduler.replaceSportsReminders(reminders);
    } catch (_) {
      available = false;
    }
    if (_disposed || !_scopeMatches(scope)) return;
    _remindersAvailable = available;
    if (available) {
      _reminderRetries.reset();
    } else {
      _reminderRetries.schedule();
    }
    await _readPermissionState();
  }

  Future<void> _persist(
    _SportsScope scope,
    List<SportsAttendanceTask> tasks,
    DateTime lastSync,
  ) async {
    if (!_scopeMatches(scope)) return;
    try {
      final prefs = await _resolvePrefs();
      if (_disposed || !_scopeMatches(scope)) return;
      await prefs.setString(
        _tasksKey(scope),
        jsonEncode(tasks.map((task) => task.toCacheJson()).toList()),
      );
      await prefs.setString(
        _lastSyncKey(scope),
        lastSync.toUtc().toIso8601String(),
      );
    } catch (_) {}
  }

  void _onSettingsChanged() {
    final fingerprint = _fingerprint(_settings.account);
    final revision = _settings.revision;
    if (fingerprint == _accountFingerprint && revision == _revision) return;
    if (_ownsApi) {
      _api.close();
      _api = SportsAttendanceClient(settings: _settings);
    }
    _accountFingerprint = fingerprint;
    _revision = revision;
    _tasks = const [];
    _reminders = const [];
    _lastSyncAt = null;
    _errorMessage = null;
    _authRequired = false;
    _loaded = false;
    _syncing = false;
    _initializing = null;
    _resumeTask = null;
    _notificationsEnabled = false;
    _remindersAvailable = true;
    _reminderRetries.reset();
    _syncTask = null;
    _notify();
    unawaited(
      _scheduler
          .replaceSportsReminders(const <SportsAttendanceReminder>[])
          .catchError((_) {}),
    );
    unawaited(initialize());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reminderRetries.dispose();
    _settings.removeListener(_onSettingsChanged);
    if (_ownsApi) _api.close();
    super.dispose();
  }
}
