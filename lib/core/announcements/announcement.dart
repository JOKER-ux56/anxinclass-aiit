import 'dart:convert';

/// One text-only notice published in the repository's `announcements.json`.
///
/// The remote file is untrusted input: unknown fields are ignored, text is
/// trimmed and capped, and no link or executable content is accepted.
class Announcement {
  const Announcement({
    required this.id,
    required this.title,
    required this.body,
    required this.publishedAt,
    required this.important,
    this.expiresAt,
    this.minVersionCode,
    this.maxVersionCode,
  });

  static final _idPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$');

  final String id;
  final String title;
  final String body;
  final DateTime publishedAt;
  final bool important;
  final DateTime? expiresAt;
  final int? minVersionCode;
  final int? maxVersionCode;

  /// Returns null for malformed or incomplete entries so one bad row cannot
  /// hide the other valid announcements in the same document.
  static Announcement? tryParse(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final title = _cleanText(value['title'], maxLength: 60);
    final body = _cleanText(value['body'], maxLength: 600);
    if (id is! String ||
        !_idPattern.hasMatch(id) ||
        title == null ||
        body == null) {
      return null;
    }
    final expiresAt = _date(value['expiresAt']);
    if (value['expiresAt'] != null && expiresAt == null) return null;
    final publishedAt = _date(value['publishedAt']);
    if (publishedAt == null) return null;
    final minCode = _versionCode(value['minVersionCode']);
    final maxCode = _versionCode(value['maxVersionCode']);
    if ((value['minVersionCode'] != null && minCode == null) ||
        (value['maxVersionCode'] != null && maxCode == null) ||
        (minCode != null && maxCode != null && minCode > maxCode)) {
      return null;
    }
    return Announcement(
      id: id,
      title: title,
      body: body,
      publishedAt: publishedAt,
      important: value['important'] == true,
      expiresAt: expiresAt,
      minVersionCode: minCode,
      maxVersionCode: maxCode,
    );
  }

  bool isActiveAt(DateTime now, int versionCode) {
    final expires = expiresAt;
    if (expires != null && !expires.isAfter(now.toUtc())) return false;
    if (minVersionCode != null && versionCode < minVersionCode!) return false;
    if (maxVersionCode != null && versionCode > maxVersionCode!) return false;
    return true;
  }

  static String? _cleanText(Object? value, {required int maxLength}) {
    if (value is! String) return null;
    final compact = value.replaceAll('\r\n', '\n').trim();
    if (compact.isEmpty || compact.length > maxLength) return null;
    return compact;
  }

  static DateTime? _date(Object? value) {
    if (value == null) return null;
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toUtc();
  }

  static int? _versionCode(Object? value) {
    final parsed = value is int ? value : int.tryParse('$value');
    if (parsed == null || parsed < 0 || parsed > 2147483647) return null;
    return parsed;
  }
}

/// Parses the versioned document served at the public announcement endpoint.
/// A malformed document or duplicate ids reject the whole batch; malformed
/// individual rows are skipped.
List<Announcement> parseAnnouncements(String source) {
  final decoded = jsonDecode(source);
  if (decoded is! Map || decoded['schema'] != 1) {
    throw const FormatException('不支持的公告格式');
  }
  final items = decoded['announcements'];
  if (items is! List || items.length > 50) {
    throw const FormatException('公告列表无效');
  }
  final result = <Announcement>[];
  final ids = <String>{};
  for (final item in items) {
    final announcement = Announcement.tryParse(item);
    if (announcement == null) continue;
    if (!ids.add(announcement.id)) {
      throw const FormatException('公告编号重复');
    }
    result.add(announcement);
  }
  return result;
}

/// Picks the active notice for this build: important notices first, then the
/// newest publication. Only one notice is surfaced per poll so the user never
/// gets a burst of notifications; the remaining ones stay available next poll.
List<Announcement> activeAnnouncements(
  List<Announcement> announcements, {
  required DateTime now,
  required int versionCode,
}) {
  final active = announcements
      .where((item) => item.isActiveAt(now, versionCode))
      .toList(growable: false);
  if (active.isEmpty) return const [];
  final ranked = [...active];
  ranked.sort((a, b) {
    if (a.important != b.important) return a.important ? -1 : 1;
    final compared = b.publishedAt.compareTo(a.publishedAt);
    if (compared != 0) return compared;
    return a.id.compareTo(b.id);
  });
  return [ranked.first];
}
