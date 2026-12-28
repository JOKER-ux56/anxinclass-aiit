import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/storage/settings_store.dart';
import '../../aiclass/data/ai_reminder_scheduler.dart';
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
    SharedPreferences? prefs,
    SportsAttendanceApi? api,
    SportsAttendanceReminderScheduler? scheduler,
    DateTime Function()? now,
  }) : _settings = settings,
       _prefs = prefs,
       _scheduler = scheduler ?? const NoopAiReminderScheduler(),
       _now = now ?? DateTime.now,
       _ownsApi = api == null,
       _revision = settings.revision,
       _accountFingerprint = _fingerprint(settings.account) {
    _api = api ?? SportsAttendanceClient(settings: settings);
    _settings.addListener(_onSettingsChanged);
  }

  static const Duration autoSyncInterval = Duration(minutes: 15);

  final SettingsStore _settings;
  final SharedPreferences? _prefs;
  final SportsAttendanceReminderScheduler _scheduler;
  final DateTime Function() _now;
  final bool _ownsApi;
  late SportsAttendanceApi _api;
  late String _accountFingerprint;
  late int _revision;

  bool _disposed = false;
  bool _loaded = false;
  bool _syncing = false;
  bool _notificationsEnabled = false;
  bool _remindersAvailable = true;
  bool _authRequired = false;
  String? _errorMessage;
  DateTime? _lastSyncAt;
  List<SportsAttendanceTask> _tasks = const [];
  List<SportsAttendanceReminder> _reminders = const [];
  Future<void>? _initializing;
  Future<void>? _syncTask;

  bool get isLoaded => _loaded;
  bool get isSyncing => _syncing;
  bool get authRequired => _authRequired;
  String? get errorMessage => _errorMessage;
  DateTime? get lastSyncAt => _lastSyncAt;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get remindersAvailable => _remindersAvailable;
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
    await _loadFromCache();
    if (_disposed) return;
    _loaded = true;
    await _readPermissionState();
    _notify();
    if (autoSync && _shouldAutoSync()) {
      unawaited(refresh());
    }
  }

  bool _shouldAutoSync() {
    if (!isConfigured || _authRequired) return false;
    final last = _lastSyncAt;
    return last == null ||
        _now().toUtc().difference(last.toUtc()) >= autoSyncInterval;
  }

  Future<void> refreshIfStale() async {
    if (_disposed) return;
    if (!_loaded) await initialize(autoSync: false);
    if (!_disposed && _shouldAutoSync()) await refresh();
  }

  Future<void> _readPermissionState() async {
    try {
      _notificationsEnabled = await _scheduler.notificationsEnabled();
    } catch (_) {
      _notificationsEnabled = false;
    }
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
    var granted = false;
    try {
      granted = await _scheduler.requestPermission();
    } catch (_) {
      granted = false;
    }
    await _readPermissionState();
    if (granted && !_notificationsEnabled) _notificationsEnabled = true;
    if (granted) await _applyReminders(_reminders);
    _notify();
    return _notificationsEnabled;
  }

  Future<void> _applyReminders(List<SportsAttendanceReminder> reminders) async {
    try {
      await _scheduler.replaceSportsReminders(reminders);
      _remindersAvailable = true;
    } catch (_) {
      _remindersAvailable = false;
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
    _settings.removeListener(_onSettingsChanged);
    if (_ownsApi) _api.close();
    super.dispose();
  }
}
