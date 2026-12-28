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
    await _plugin.initialize(settings);
    _initialized = true;
  }

  @override
  Future<bool> requestPermission() async {
    try {
      await _ensureInitialized();
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        return await android?.requestNotificationsPermission() ?? false;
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
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> notificationsEnabled() async {
    try {
      await _ensureInitialized();
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        return await android?.areNotificationsEnabled() ?? false;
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
    } catch (_) {
      return false;
    }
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
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: 'AI 课堂作业截止前的本地提醒',
        icon: 'ic_ai_homework',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.reminder,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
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
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        _sportsChannelId,
        _sportsChannelName,
        channelDescription: '自主练习考勤截止前的本地提醒',
        icon: 'ic_ai_homework',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.reminder,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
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
}
