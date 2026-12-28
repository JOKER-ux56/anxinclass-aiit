import 'package:shared_preferences/shared_preferences.dart';

const _deliveredKey = 'announcements.delivered.v1';
const _maxDeliveredIds = 128;

Future<bool> announcementDelivered(SharedPreferences prefs, String id) async =>
    prefs.getStringList(_deliveredKey)?.contains(id) ?? false;

/// Remembers a notice only after it was actually shown. IDs older than the
/// bounded history are forgotten; publishers should use a fresh id when they
/// materially change an announcement.
Future<void> markAnnouncementDelivered(
  SharedPreferences prefs,
  String id,
) async {
  final previous = List<String>.from(
    prefs.getStringList(_deliveredKey) ?? const <String>[],
  )..remove(id);
  previous.add(id);
  if (previous.length > _maxDeliveredIds) {
    previous.removeRange(0, previous.length - _maxDeliveredIds);
  }
  await prefs.setStringList(_deliveredKey, previous);
}
