import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'announcement.dart';

/// Posts one system notification for a background announcement poll.
/// Returns false when permission is missing or posting fails, so the caller
/// leaves the notice unmarked and can show it in-app later.
class AnnouncementNotifier {
  AnnouncementNotifier({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const _channelId = 'app_announcements';
  static const _notificationId = 0x414e;

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('ic_announcement'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    await _plugin.initialize(settings);
    _initialized = true;
  }

  Future<bool> _enabled() async {
    if (Platform.isAndroid) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await android?.areNotificationsEnabled() ?? false;
    }
    if (Platform.isIOS) {
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      return (await ios?.checkPermissions())?.isEnabled ?? false;
    }
    return false;
  }

  Future<bool> show(Announcement announcement) async {
    try {
      await _ensureInitialized();
      if (!await _enabled()) return false;
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          '应用公告',
          channelDescription: '来自开发者的版本公告与重要通知',
          icon: 'ic_announcement',
          importance: Importance.high,
          priority: Priority.high,
          styleInformation: BigTextStyleInformation(announcement.body),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );
      await _plugin.show(
        _notificationId,
        announcement.title,
        announcement.body,
        details,
        payload: 'announcement:${announcement.id}',
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
