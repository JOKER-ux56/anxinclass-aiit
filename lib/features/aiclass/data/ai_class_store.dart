// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/storage/settings_store.dart';
import '../domain/ai_notice.dart';
import '../domain/ai_reminder.dart';
import 'ai_class_api.dart';
import 'ai_reminder_scheduler.dart';
import 'fif_client.dart';
import 'reminder_retry.dart';

typedef _StoreScope = ({String fingerprint, int revision});

/// AI 课堂作业状态：缓存、只读同步、详情、本机已读与本地截止提醒。
class AiClassStore extends ChangeNotifier {
  AiClassStore({
    required SettingsStore settings,
    SharedPreferences? prefs,
    AiClassApi? api,
    AiReminderScheduler? scheduler,
    DateTime Function()? now,
    List<Duration> reminderRetryDelays = defaultReminderRetryDelays,
  }) : _settings = settings,
       _prefs = prefs,
       _scheduler = scheduler ?? const NoopAiReminderScheduler(),
       _now = now ?? DateTime.now,
       _ownsApi = api == null,
       _revision = settings.revision,
       _accountFingerprint = _fingerprint(settings.account) {
    _api = api ?? FifClient(settings: settings, now: _now);
    _reminderRetries = ReminderRetryController(
      delays: reminderRetryDelays,
      onRetry: _retryReminders,
    );
    _settings.addListener(_onSettingsChanged);
  }

  static const Duration autoSyncInterval = Duration(minutes: 15);

  final SettingsStore _settings;
  final SharedPreferences? _prefs;
  final AiReminderScheduler _scheduler;
  final DateTime Function() _now;
  final bool _ownsApi;
  late final ReminderRetryController _reminderRetries;
  late AiClassApi _api;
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
  List<AiNotice> _messages = const [];
  List<AiHomeworkReminder> _reminders = const [];
  Set<String> _seen = <String>{};
  Future<void>? _initializing;
  Future<void>? _syncTask;
  Future<void>? _resumeTask;
  final Map<String, Future<AiNotice>> _detailTasks = {};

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
  List<AiNotice> get messages => _messages;
  List<AiHomeworkReminder> get reminders => _reminders;
  int get unreadCount => _messages.where((item) => !item.locallySeen).length;
  int get homeworkCount => _messages.where((item) => item.isHomework).length;

  static String _fingerprint(String account) =>
      sha256.convert(utf8.encode(account.trim().toLowerCase())).toString();

  _StoreScope get _scope =>
      (fingerprint: _accountFingerprint, revision: _revision);

  bool _scopeMatches(_StoreScope scope) =>
      scope.fingerprint == _accountFingerprint && scope.revision == _revision;

  String _baseKey(_StoreScope scope) =>
      'ai_class.v2.${scope.fingerprint}.${scope.revision}';
  String _messagesKey(_StoreScope scope) => '${_baseKey(scope)}.messages';
  String _seenKey(_StoreScope scope) => '${_baseKey(scope)}.seen';
  String _lastSyncKey(_StoreScope scope) => '${_baseKey(scope)}.last_sync';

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
    final prefs = _prefs;
    if (prefs == null) return;
    final scope = _scope;
    final rawMessages = prefs.getString(_messagesKey(scope));
    final rawSeen = prefs.getString(_seenKey(scope));
    final rawLastSync = prefs.getString(_lastSyncKey(scope));
    final loaded = <AiNotice>[];
    if (rawMessages != null && rawMessages.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMessages);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            try {
              loaded.add(
                AiNotice.fromCacheJson(Map<String, dynamic>.from(item)),
              );
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
    final seen = <String>{};
    if (rawSeen != null && rawSeen.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSeen);
        if (decoded is List) {
          seen.addAll(decoded.whereType<String>());
        }
      } catch (_) {}
    }
    DateTime? lastSync;
    if (rawLastSync != null) lastSync = DateTime.tryParse(rawLastSync);
    if (!_scopeMatches(scope)) return;
    _seen = seen;
    _messages = List.unmodifiable(
      loaded.map((item) {
        final local = seen.contains(item.key);
        return local == item.locallySeen
            ? item
            : item.copyWith(locallySeen: local);
      }),
    );
    _lastSyncAt = lastSync;
    _reminders = List.unmodifiable(
      buildAiHomeworkReminders(_messages, now: _now()),
    );
  }

  Future<void> refresh() {
    final running = _syncTask;
    if (running != null) return running;
    final task = _performSync();
    _syncTask = task;
    return task.whenComplete(() {
      if (identical(_syncTask, task)) _syncTask = null;
    });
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
      final fresh = await _api.fetchNotices();
      if (_disposed || !_scopeMatches(scope)) return;
      final previous = <String, AiNotice>{
        for (final item in _messages) item.key: item,
      };
      final merged = <AiNotice>[];
      final usedKeys = <String>{};
      for (final item in fresh) {
        if (item.key.isEmpty || !usedKeys.add(item.key)) continue;
        final old = previous[item.key];
        final localSeen =
            _seen.contains(item.key) || (old?.locallySeen ?? false);
        final hasDetail = old != null && old.detailLoaded && old.id == item.id;
        merged.add(
          item.copyWith(
            content: hasDetail && old.content.isNotEmpty
                ? old.content
                : item.content,
            images: hasDetail && old.images.isNotEmpty
                ? old.images
                : item.images,
            dueAt: item.dueAt ?? (hasDetail ? old.dueAt : null),
            isHomework: item.isHomework || (hasDetail && old.isHomework),
            locallySeen: localSeen,
            detailLoaded: item.detailLoaded || hasDetail,
          ),
        );
      }
      final reminders = buildAiHomeworkReminders(merged, now: _now());
      final lastSync = _now().toUtc();
      _messages = List.unmodifiable(merged);
      _reminders = List.unmodifiable(reminders);
      _lastSyncAt = lastSync;
      _errorMessage = null;
      _authRequired = false;
      await _persist(scope, merged, reminders, lastSync);
      if (_disposed || !_scopeMatches(scope)) return;
      await _applyReminders(reminders);
    } on AiClassException catch (error) {
      if (_disposed || !_scopeMatches(scope)) return;
      _errorMessage = error.message;
      _authRequired = error is AiClassAuthException;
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

  Future<AiNotice> loadDetail(AiNotice notice) {
    final key = notice.key;
    final running = _detailTasks[key];
    if (running != null) return running;
    final task = _performLoadDetail(notice);
    _detailTasks[key] = task;
    return task.whenComplete(() {
      if (identical(_detailTasks[key], task)) _detailTasks.remove(key);
    });
  }

  Future<AiNotice> _performLoadDetail(AiNotice notice) async {
    final scope = _scope;
    final key = notice.key;
    final current = _findByKey(key) ?? notice;
    if (current.detailLoaded) return current;
    try {
      final fresh = await _api.fetchDetail(current);
      if (_disposed || !_scopeMatches(scope)) return fresh;
      final latest = _findByKey(key) ?? current;
      final updatedNotice = fresh.copyWith(
        title: fresh.title.isNotEmpty ? fresh.title : latest.title,
        summary: fresh.summary.isNotEmpty ? fresh.summary : latest.summary,
        dueAt: fresh.dueAt ?? latest.dueAt,
        isHomework: fresh.isHomework || latest.isHomework,
        locallySeen: latest.locallySeen,
        detailLoaded: fresh.detailLoaded,
      );
      final updated = _messages
          .map((item) => item.key == key ? updatedNotice : item)
          .toList();
      final reminders = buildAiHomeworkReminders(updated, now: _now());
      _messages = List.unmodifiable(updated);
      _reminders = List.unmodifiable(reminders);
      final lastSync = _lastSyncAt ?? _now().toUtc();
      await _persist(scope, updated, reminders, lastSync);
      if (_disposed || !_scopeMatches(scope)) return updatedNotice;
      await _applyReminders(reminders);
      _notify();
      return updatedNotice;
    } on AiClassException catch (error) {
      if (!_disposed && _scopeMatches(scope)) {
        if (error is AiClassAuthException) {
          _authRequired = true;
          _errorMessage = error.message;
          _notify();
        }
      }
      rethrow;
    }
  }

  AiNotice? _findByKey(String key) {
    for (final item in _messages) {
      if (item.key == key) return item;
    }
    return null;
  }

  Future<void> markSeen(AiNotice notice) async {
    final key = notice.key;
    if (key.isEmpty) return;
    final current = _findByKey(key) ?? notice;
    if (current.locallySeen) return;
    final scope = _scope;
    _rememberSeen(key);
    final updated = _messages
        .map(
          (item) => item.key == key ? item.copyWith(locallySeen: true) : item,
        )
        .toList();
    _messages = List.unmodifiable(updated);
    await _persist(scope, updated, _reminders, _lastSyncAt ?? _now().toUtc());
    _notify();
  }

  Future<void> markAllSeen() async {
    if (_messages.isEmpty) return;
    final scope = _scope;
    for (final item in _messages) {
      if (!item.locallySeen) _rememberSeen(item.key);
    }
    final updated = _messages
        .map((item) => item.copyWith(locallySeen: true))
        .toList();
    _messages = List.unmodifiable(updated);
    await _persist(scope, updated, _reminders, _lastSyncAt ?? _now().toUtc());
    _notify();
  }

  void _rememberSeen(String key) {
    _seen.remove(key);
    _seen.add(key);
    while (_seen.length > 800) {
      _seen.remove(_seen.first);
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

  Future<void> _applyReminders(List<AiHomeworkReminder> reminders) async {
    final scope = _scope;
    var available = true;
    try {
      await _scheduler.replace(reminders);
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
    _StoreScope scope,
    List<AiNotice> messages,
    List<AiHomeworkReminder> reminders,
    DateTime lastSync,
  ) async {
    final prefs = _prefs;
    if (prefs == null || !_scopeMatches(scope)) return;
    try {
      await prefs.setString(
        _messagesKey(scope),
        jsonEncode(messages.map((item) => item.toCacheJson()).toList()),
      );
      await prefs.setString(_seenKey(scope), jsonEncode(_seen.toList()));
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
      _api = FifClient(settings: _settings, now: _now);
    }
    _accountFingerprint = fingerprint;
    _revision = revision;
    _messages = const [];
    _reminders = const [];
    _seen = <String>{};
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
    // 旧账号的同步与详情请求仍会自行结束，但不能再被新账号复用或阻塞新同步。
    _syncTask = null;
    _detailTasks.clear();
    _notify();
    unawaited(
      _scheduler.replace(const <AiHomeworkReminder>[]).catchError((_) {}),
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
    _api.close();
    super.dispose();
  }
}
