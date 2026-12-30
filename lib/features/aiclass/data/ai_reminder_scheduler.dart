import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../domain/ai_reminder.dart';
import '../../sports/domain/sports_attendance_reminder.dart';

/// 系统通知抽象：测试与不支持通知的平台使用 Noop，不接触真实通知栏。
abstract interface class AiReminderScheduler {
  Future<bool> requestPermission();

  Future<bool> notificationsEnabled();

  Future<void> replace(List<AiHomeworkReminder> reminders);
}

class NoopAiReminderScheduler
    implements AiReminderScheduler, SportsAttendanceReminderScheduler {
  const NoopAiReminderScheduler();

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<bool> notificationsEnabled() async => false;

  @override
  Future<void> replace(List<AiHomeworkReminder> reminders) async {}

  @override
  Future<void> replaceSportsReminders(
    List<SportsAttendanceReminder> reminders,
  ) async {}
}

/// 体育考勤截止提醒的独立调度接口，复用同一个本地通知插件和权限状态。
abstract interface class SportsAttendanceReminderScheduler {
  Future<bool> requestPermission();

  Future<bool> notificationsEnabled();

  Future<void> replaceSportsReminders(List<SportsAttendanceReminder> reminders);
}

enum ReminderTestResult { submitted, permissionDenied, channelDisabled }

/// flutter_local_notifications 的本地截止提醒，不依赖推送服务或后台服务器。
class LocalAiReminderScheduler
    implements AiReminderScheduler, SportsAttendanceReminderScheduler {
  LocalAiReminderScheduler({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const String payloadPrefix = 'ai_homework:';
  static const String sportsPayloadPrefix = 'sports_attendance:';
  static const String _channelId = 'ai_homework_deadlines';
  static const String _channelName = '作业截止提醒';
  static const String _sportsChannelId = 'sports_attendance_deadlines';
  static const String _sportsChannelName = '体育考勤截止提醒';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    tzdata.initializeTimeZones();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('ic_ai_homework'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    if (await _plugin.initialize(settings) != true) {
      throw StateError('本地通知插件初始化失败');
    }
    _initialized = true;
  }

  // false 表示系统没有授权。初始化或平台接口异常由调用方显示为提醒暂不可用。
  @override
  Future<bool> requestPermission() async {
    await _ensureInitialized();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await android?.requestNotificationsPermission() ??
          (throw StateError('未能请求通知权限'));
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      return await ios?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
    }
    return false;
  }

  @override
  Future<bool> notificationsEnabled() async {
    await _ensureInitialized();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await android?.areNotificationsEnabled() ??
          (throw StateError('未能读取通知权限'));
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      final options = await ios?.checkPermissions();
      return options?.isEnabled ?? false;
    }
    return false;
  }

  @override
  Future<void> replace(List<AiHomeworkReminder> reminders) async {
    await _ensureInitialized();
    final pending = await _plugin.pendingNotificationRequests();
    for (final request in pending) {
      if (request.payload?.startsWith(payloadPrefix) ?? false) {
        await _plugin.cancel(request.id);
      }
    }
    if (reminders.isEmpty) return;
    final details = _details(sports: false);
    final now = DateTime.now().toUtc();
    for (final reminder in reminders.take(60)) {
      if (!reminder.remindAt.isAfter(now)) continue;
      final scheduled = tz.TZDateTime.from(reminder.remindAt.toUtc(), tz.UTC);
      await _plugin.zonedSchedule(
        reminder.notificationId,
        reminder.title,
        reminder.body,
        scheduled,
        details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: '$payloadPrefix${reminder.noticeKey}',
      );
    }
  }

  @override
  Future<void> replaceSportsReminders(
    List<SportsAttendanceReminder> reminders,
  ) async {
    await _ensureInitialized();
    final pending = await _plugin.pendingNotificationRequests();
    for (final request in pending) {
      if (request.payload?.startsWith(sportsPayloadPrefix) ?? false) {
        await _plugin.cancel(request.id);
      }
    }
    if (reminders.isEmpty) return;
    final details = _details(sports: true);
    final now = DateTime.now().toUtc();
    for (final reminder in reminders.take(60)) {
      if (!reminder.remindAt.isAfter(now)) continue;
      final scheduled = tz.TZDateTime.from(reminder.remindAt.toUtc(), tz.UTC);
      await _plugin.zonedSchedule(
        reminder.notificationId,
        reminder.title,
        reminder.body,
        scheduled,
        details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: '$sportsPayloadPrefix${reminder.taskKey}',
      );
    }
  }

  static NotificationDetails _details({required bool sports}) =>
      NotificationDetails(
        android: AndroidNotificationDetails(
          sports ? _sportsChannelId : _channelId,
          sports ? _sportsChannelName : _channelName,
          channelDescription: sports ? '自主练习考勤截止前的本地提醒' : 'AI 课堂作业截止前的本地提醒',
          icon: 'ic_ai_homework',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

  /// 测试通知遇到瞬时平台异常时的自动重发间隔（共三次尝试）。
  static const List<Duration> testReminderRetryDelays = <Duration>[
    Duration(milliseconds: 400),
    Duration(milliseconds: 1200),
  ];

  /// 用户主动测试。与定时提醒使用相同的通知类别，测试编号与任务编号分开。
  ///
  /// 权限被拒绝或通知类别被关闭时需要用户前往系统设置，直接返回对应结果；
  /// 其它异常仅自动重试两次，仍失败则把最后一次异常交给调用方静默收尾。
  Future<ReminderTestResult> showTestReminder({
    required bool sports,
    List<Duration> retryDelays = testReminderRetryDelays,
  }) async {
    Object? lastError;
    StackTrace? lastStackTrace;
    for (var attempt = 0; ; attempt++) {
      try {
        return await _showTestReminderOnce(sports: sports);
      } catch (error, stackTrace) {
        lastError = error;
        lastStackTrace = stackTrace;
        if (attempt >= retryDelays.length) break;
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
    Error.throwWithStackTrace(lastError, lastStackTrace);
  }

  Future<ReminderTestResult> _showTestReminderOnce({
    required bool sports,
  }) async {
    if (!await notificationsEnabled()) {
      return ReminderTestResult.permissionDenied;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final channels = await android?.getNotificationChannels();
      final id = sports ? _sportsChannelId : _channelId;
      if (channels?.any((c) => c.id == id && c.importance == Importance.none) ??
          false) {
        return ReminderTestResult.channelDisabled;
      }
    }
    await _plugin.show(
      sports ? 8402 : 8401,
      sports ? '体育考勤提醒测试' : '作业提醒测试',
      '你已收到测试通知，原有截止提醒保持不变。',
      _details(sports: sports),
    );
    return ReminderTestResult.submitted;
  }
}
