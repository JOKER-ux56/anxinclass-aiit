import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models/exam_schedule.dart';
import '../core/schedule/sync_window.dart';
import '../core/storage/settings_store.dart';
import 'exam_schedule_api.dart';

DateTime _beijingDate(DateTime instant) {
  final wall = instant.toUtc().add(const Duration(hours: 8));
  return DateTime.utc(wall.year, wall.month, wall.day);
}

/// 门户排考查询状态与离线缓存协调器。
class ExamScheduleService extends ChangeNotifier {
  ExamScheduleService({
    required this.store,
    this.apiFactory,
    this.clock = DateTime.now,
  });

  final SettingsStore store;
  final ExamScheduleApi Function()? apiFactory;
  final DateTime Function() clock;

  bool _loading = false;
  bool _disposed = false;
  String? _error;
  Future<bool>? _inFlight;

  ExamScheduleSnapshot? get snapshot => store.examSchedule;
  bool get loading => _loading;
  String? get error => _error;

  /// 自动同步每天最多成功刷新一次；学期变化或首次使用时立即刷新。
  Future<bool> refreshIfStale({String? term}) async {
    if (ScheduleWindow.paused(clock())) return false;
    final latest = snapshot;
    if (latest != null &&
        (term == null || latest.termCode == term) &&
        _beijingDate(latest.fetchedAt) == _beijingDate(clock())) {
      return false;
    }
    return refresh();
  }

  Future<bool> refresh() {
    final running = _inFlight;
    if (running != null) return running;
    late final Future<bool> future;
    future = _run().whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
    _inFlight = future;
    return future;
  }

  Future<bool> _run() async {
    if (_disposed) return false;
    final revision = store.revision;
    final account = store.account.trim();
    final password = store.password;
    if (account.isEmpty || password.isEmpty) {
      _error = '请先在设置中填写学号和密码';
      _loading = false;
      if (!_disposed) notifyListeners();
      return false;
    }
    _loading = true;
    _error = null;
    notifyListeners();
    final api = apiFactory?.call() ?? ExamScheduleApi(clock: clock);
    try {
      final result = await api.loginAndFetch(
        username: account,
        password: password,
      );
      if (_disposed || store.revision != revision) return false;
      final saved = await store.saveExamSchedule(
        result,
        expectedRevision: revision,
      );
      if (!saved && !_disposed) _error = '账号已更改，请重新同步考试安排';
      return saved;
    } on ExamScheduleException catch (error) {
      if (!_disposed && store.revision == revision) _error = error.message;
      return false;
    } catch (_) {
      if (!_disposed && store.revision == revision) {
        _error = '获取考试安排失败，请稍后重试';
      }
      return false;
    } finally {
      api.close();
      _loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
