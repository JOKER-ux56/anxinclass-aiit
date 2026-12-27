import 'dart:async';

import '../core/models/schedule_data.dart';
import '../core/storage/settings_store.dart';
import '../core/widgets/widget_data.dart';
import 'schedule_api.dart';

/// 安小信课表同步：使用学号+密码换取 AIIT token，不依赖验证码。
class ScheduleService {
  ScheduleService({
    required this.store,
    required this.widgets,
    ScheduleApi Function()? apiFactory,
    this.clock = DateTime.now,
  }) : _apiFactory = apiFactory ?? (() => ScheduleApi());

  final DateTime Function() clock;
  final SettingsStore store;
  final WidgetPublisher widgets;
  final ScheduleApi Function() _apiFactory;

  ScheduleApi? _api;
  RefreshLease? _lease;
  Future<bool>? _daily;

  Future<void> begin() async {
    final revision = store.revision;
    if (_lease != null) throw const ScheduleBusyException();
    final lease = await store.claimRefresh(schedule: true, expectedRevision: revision);
    if (lease == null) throw const ScheduleBusyException();
    _lease = lease;
    try {
      final raw = await store.readScheduleCookies();
      if (revision != store.revision) throw const ScheduleException('教务账号已更改');
      final api = _api = _apiFactory();
      if (raw != null && raw.isNotEmpty) api.importCookiesJson(raw);
    } catch (_) {
      await end();
      rethrow;
    }
  }

  Future<ScheduleData?> trySilentSync() async {
    final api = _requireApi();
    if (!api.hasCookies) return null;
    final lease = _lease!;
    try {
      final data = await api.fetchSchedule();
      await _save(data, api, lease);
      return data;
    } on ScheduleSessionExpiredException {
      return null;
    }
  }

  /// 兼容旧接口：AIIT 同步很短，无需合并每日任务。
  Future<bool> joinDailySync(dynamic Function(ScheduleReviewRequired) ask) async => false;

  /// 每天首次启动时静默刷新当前教学周（必要时用已保存的学号和密码重新登录）。
  Future<bool> maybeDailySilentSync({DateTime? now}) {
    if (!store.isConfigured) return Future.value(false);
    final pending = _daily;
    if (pending != null) return pending;
    return _daily = _dailySync(now ?? clock()).whenComplete(() => _daily = null);
  }

  Future<bool> _dailySync(DateTime current) async {
    final revision = store.revision;
    ScheduleApi? api;
    RefreshLease? lease;
    try {
      lease = await store.claimRefresh(
        schedule: true,
        expectedRevision: revision,
        dailyAt: current,
      );
      if (lease == null || store.passwordRejected) return false;
      if (!await store.markScheduleAutoSyncAttempt(current, lease: lease)) return false;
      final raw = await store.readScheduleCookies();
      if (revision != store.revision) return false;
      api = _apiFactory();
      if (raw != null && raw.isNotEmpty) api.importCookiesJson(raw);
      ScheduleData? data;
      try {
        if (api.hasCookies) data = await api.fetchSchedule();
      } on ScheduleSessionExpiredException {
        data = null;
      }
      if (data == null) {
        await api.login(username: store.account, password: store.password);
        data = await api.fetchSchedule();
      }
      await _save(data, api, lease);
      return true;
    } on PasswordRejectedException {
      if (lease != null) {
        await store.markPasswordRejected(lease);
        await store.reportRefreshError(lease, widgets);
      }
      return false;
    } catch (_) {
      if (lease != null) await store.reportRefreshError(lease, widgets);
      return false;
    } finally {
      api?.close();
      if (lease != null) await store.releaseRefresh(lease);
    }
  }

  Future<void> _checkSession(RefreshLease lease) async {
    if (!await store.ownsRefresh(lease) || store.revision != lease.revision) {
      throw const ScheduleException('账号或同步请求已更改');
    }
  }

  /// 登录安小信统一身份认证并同步当前教学周。
  Future<ScheduleData> loginAndSync() async {
    final api = _requireApi();
    final lease = _lease!;
    try {
      await _checkSession(lease);
      if (store.account.isEmpty || store.password.isEmpty) {
        throw const LoginException('请先填写学号和密码');
      }
      await api.login(username: store.account, password: store.password);
      await _checkSession(lease);
      final data = await api.fetchSchedule();
      await _save(data, api, lease);
      return data;
    } on PasswordRejectedException {
      await store.markPasswordRejected(lease);
      rethrow;
    }
  }

  Future<void> confirm(ScheduleReviewRequired review) =>
      _save(review.incoming, _requireApi(), _lease!, confirmation: review);

  Future<void> reportFailure() async {
    final lease = _lease;
    if (lease != null) await store.reportRefreshError(lease, widgets);
  }

  Future<void> end() async {
    final lease = _lease;
    _lease = null;
    _api?.close();
    _api = null;
    if (lease != null) await store.releaseRefresh(lease);
  }

  ScheduleApi _requireApi() {
    final api = _api;
    if (api == null) throw const ScheduleException('同步会话已结束');
    return api;
  }

  Future<void> _save(
    ScheduleData data,
    ScheduleApi api,
    RefreshLease lease, {
    ScheduleReviewRequired? confirmation,
  }) async {
    await store.saveSchedule(
      data,
      expectedRevision: lease.revision,
      lease: lease,
      confirmation: confirmation,
      cookies: api.exportCookiesJson(),
      publisher: widgets,
    );
    if (!identical(store.originalSchedule, data)) {
      throw const ScheduleException('已有更新课表，已保留当前课表');
    }
  }
}
