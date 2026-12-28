import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/announcements/announcement.dart';
import '../../core/announcements/announcement_service.dart';
import '../../core/announcements/announcement_store.dart';
import '../update/update_dialog.dart' show updateDialogOpen;

bool _announcementChecking = false;

/// Foreground companion to the background WorkManager poll. If a notice wins
/// the race and appears here first, it is marked as delivered so the worker
/// does not duplicate it as a system notification.
Future<void> checkAutomaticAnnouncement(BuildContext context) async {
  if (_announcementChecking ||
      updateDialogOpen ||
      kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return;
  }
  _announcementChecking = true;
  final service = AnnouncementService();
  try {
    final versionCode = await service.currentVersionCode();
    if (versionCode == null) return;
    final result = await service.check(versionCode: versionCode);
    final announcement = result.notice;
    if (announcement == null || !context.mounted || updateDialogOpen) return;
    final prefs = await SharedPreferences.getInstance();
    if (await announcementDelivered(prefs, announcement.id)) return;
    if (!context.mounted || updateDialogOpen) return;
    // Claim it as soon as the dialog opens, otherwise a periodic worker
    // running while it is visible could also post a notification.
    final dialog = showAnnouncementDialog(context, announcement);
    await markAnnouncementDelivered(prefs, announcement.id);
    await dialog;
  } catch (_) {
    // Announcement polling is best effort and never blocks startup.
  } finally {
    service.close();
    _announcementChecking = false;
  }
}

Future<void> showAnnouncementDialog(
  BuildContext context,
  Announcement announcement,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(
        announcement.important
            ? Icons.campaign_rounded
            : Icons.info_outline_rounded,
      ),
      title: Text(announcement.title, textAlign: TextAlign.center),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: SelectableText(
            announcement.body,
            style: Theme.of(dialogContext).textTheme.bodyLarge
                ?.copyWith(height: 1.55),
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}
