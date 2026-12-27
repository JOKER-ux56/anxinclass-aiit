import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models/academic_term.dart';
import '../core/models/exam_data.dart';
import '../core/models/schedule_data.dart';
import '../core/storage/settings_store.dart';
import 'schedule_api.dart';

/// 保留上游回调签名；AIIT 统一身份认证不再使用验证码。
typedef AcademicCaptcha = Future<int?> Function(CaptchaChallenge challenge, String? notice);

/// AIIT 成绩与学期课表查询。缓存结构沿用 newclass，便于首页小组件、日历继续复用。
class AcademicService extends ChangeNotifier {
  AcademicService({
    required this.store,
    this.apiFactory,
    this.clock = DateTime.now,
  });

  final SettingsStore store;
  final DateTime Function() clock;
  final ScheduleApi Function()? apiFactory;
  final _live = <String, ({int revision, String id, ExamData data})>{};
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _live.clear();
    super.dispose();
  }

  ExamData? cachedExams(String semester) {
    final cache = store.examCache(semester);
    final live = _live[semester];
    if (live != null &&
        live.revision == store.revision &&
        live.id == cache.id &&
        cache.data != null &&
        live.data.queriedAt.isAtSameMomentAs(cache.data!.queriedAt)) {
      return live.data;
    }
    _live.remove(semester);
    return cache.data;
  }

  Future<void> refreshCache() async {
    await store.reloadExamCache();
    for (final semester in _live.keys.toList()) {
      cachedExams(semester);
    }
    if (!_disposed) notifyListeners();
  }

  /// 查询成绩。传入 captcha 回调表示用户手动刷新；不传表示每日自动查询。
  Future<ExamData?> queryExams(String semester, {AcademicCaptcha? captcha}) async {
    var changed = false;
    final manual = captcha != null;
    final result = await _withLease<ExamData?>(semester, (lease) async {
      if (!manual && lease == null) {
        final cache = store.examCache(semester);
        return SettingsStore.sameExamDay(cache.succeededAt, clock()) ? cachedExams(semester) : null;
      }
      final data = await _query(lease, manual, (api) => api.fetchExams(semester), semester);
      if (data != null && lease != null && !_disposed) {
        _live[semester] = (revision: lease.revision, id: lease.token, data: data);
        changed = true;
      }
      return data;
    }, daily: !manual);
    if (changed && !_disposed) notifyListeners();
    return result;
  }

  Future<ScheduleData> querySchedule(String semester, {int? week, required AcademicCaptcha captcha}) async {
    if (week != null && (week < 1 || week > 53)) {
      throw const ScheduleException('请选择有效的教学周');
    }
    final data = await _withLease<ScheduleData>(
      semester,
      (lease) => _query(lease, true, (api) => api.fetchTermSchedule(semester, week: week), semester),
    );
    return data!;
  }

  Future<T> _withLease<T>(String semester, Future<T> Function(RefreshLease? lease) action, {bool daily = false}) async {
    if (!AcademicTerm.valid(semester)) throw const ScheduleException('请选择有效的学期');
    final revision = store.revision;
    try {
      final lease = await store.claimRefresh(
        schedule: true,
        expectedRevision: revision,
        dailyExams: daily ? (semester: semester, now: clock()) : null,
      );
      final T result;
      try {
        if (_disposed || store.revision != revision) throw _changed;
        result = await action(lease);
      } finally {
        if (lease != null) await store.releaseRefresh(lease);
      }
      if (_disposed || store.revision != revision) throw _changed;
      return result;
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('教务查询失败，请稍后重试');
    }
  }

  static const _changed = ScheduleException('账号或查询请求已更改，请重新查询');

  ScheduleApi _createApi() => apiFactory?.call() ?? ScheduleApi();

  Future<T> _query<T extends Object>(
    RefreshLease? lease,
    bool manual,
    Future<T> Function(ScheduleApi api) fetch,
    String semester,
  ) async {
    if (lease == null) throw const ScheduleBusyException();
    if (store.account.trim().isEmpty || store.password.isEmpty) {
      throw const LoginException('请先在设置中填写学号和密码');
    }
    if (_disposed || store.revision != lease.revision) throw _changed;
    final api = _createApi();
    try {
      final raw = await store.readScheduleCookies();
      if (raw != null && raw.isNotEmpty) api.importCookiesJson(raw);
      T data;
      try {
        if (manual || !api.hasCookies) {
          await api.login(username: store.account, password: store.password);
          if (manual) await _check(lease);
          data = await fetch(api);
        } else {
          if (!await store.markExamAttempt(lease, semester, clock())) throw _changed;
          data = await fetch(api);
        }
      } on ScheduleSessionExpiredException {
        await api.login(username: store.account, password: store.password);
        data = await fetch(api);
      }
      if ((data is ScheduleData && data.semester != semester) ||
          (data is ExamData && data.semester != semester)) {
        throw const ScheduleException('教务返回学期与请求不符，请重新查询');
      }
      if (_disposed ||
          !await store.saveAcademicQuery(
            lease,
            completedAt: clock(),
            signedIn: true,
            cookies: api.hasCookies ? api.exportCookiesJson() : null,
            exams: data is ExamData ? data : null,
          )) {
        throw _changed;
      }
      return data;
    } on PasswordRejectedException {
      await store.markPasswordRejected(lease);
      rethrow;
    } finally {
      api.close();
    }
  }

  Future<void> _check(RefreshLease lease) async {
    if (!await store.ownsRefresh(lease) || _disposed || store.revision != lease.revision) {
      throw _changed;
    }
  }
}
