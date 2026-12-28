import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anxinclass/core/announcements/announcement.dart';
import 'package:anxinclass/core/announcements/announcement_service.dart';
import 'package:anxinclass/core/announcements/announcement_store.dart';

Map<String, Object?> _notice({
  String id = 'notice-1',
  String title = '升级提醒',
  String body = '请手动升级到正式版。',
  bool important = false,
  Object? publishedAt = '2026-12-28T08:00:00Z',
  Object? expiresAt,
  Object? minVersionCode,
  Object? maxVersionCode,
}) => {
  'id': id,
  'title': title,
  'body': body,
  'important': important,
  'publishedAt': publishedAt,
  'expiresAt': expiresAt,
  'minVersionCode': minVersionCode,
  'maxVersionCode': maxVersionCode,
};

String _document(List<Object?> items) =>
    jsonEncode({'schema': 1, 'announcements': items});

void main() {
  final now = DateTime.utc(2026, 12, 28, 9);

  test('parses the published empty document', () {
    final source = jsonEncode({'schema': 1, 'announcements': <Object>[]});
    expect(parseAnnouncements(source), isEmpty);
  });

  test('skips malformed rows but keeps valid notices', () {
    final result = parseAnnouncements(
      _document([
        _notice(title: '有效公告'),
        null,
        _notice(id: '../bad'),
        _notice(title: '   '),
        _notice(title: 'x' * 61),
        _notice(body: 'x' * 601),
        _notice(publishedAt: 'not-a-date'),
        _notice(minVersionCode: 'abc'),
        _notice(minVersionCode: 22000, maxVersionCode: 21000),
        {..._notice(id: 'notice-2'), 'unexpected': 'ignored'},
      ]),
    );
    expect(result.map((item) => item.id), ['notice-1', 'notice-2']);
  });

  test('rejects unsupported schema, oversized lists and duplicate ids', () {
    expect(
      () => parseAnnouncements(jsonEncode({'schema': 2, 'announcements': []})),
      throwsFormatException,
    );
    expect(() => parseAnnouncements('[]'), throwsFormatException);
    expect(
      () => parseAnnouncements(
        _document([for (var i = 0; i < 51; i++) _notice(id: 'n$i')]),
      ),
      throwsFormatException,
    );
    expect(
      () => parseAnnouncements(_document([_notice(), _notice()])),
      throwsFormatException,
    );
  });

  test('filters by version and expiry, prioritising important then newest', () {
    final all = [
      ...parseAnnouncements(
        _document([
          _notice(id: 'old', publishedAt: '2026-12-20T08:00:00Z'),
          _notice(
            id: 'new',
            publishedAt: '2026-12-27T08:00:00Z',
            minVersionCode: 21002,
          ),
          _notice(
            id: 'important-old',
            important: true,
            publishedAt: '2026-12-01T08:00:00Z',
          ),
          _notice(
            id: 'expired',
            publishedAt: '2026-12-27T09:00:00Z',
            expiresAt: '2026-12-28T09:00:00Z',
          ),
          _notice(
            id: 'future',
            publishedAt: '2026-12-27T10:00:00Z',
            minVersionCode: 22000,
          ),
          _notice(
            id: 'old-only',
            publishedAt: '2026-12-27T11:00:00Z',
            maxVersionCode: 21001,
          ),
        ]),
      ),
    ];
    expect(parseAnnouncements(_document([_notice()])).single.expiresAt, isNull);
    final picked = activeAnnouncements(all, now: now, versionCode: 21002);
    expect(picked.single.id, 'important-old');
    final nonImportant = all.where((a) => !a.important && a.id != 'old-only');
    expect(
      activeAnnouncements(
        nonImportant.toList(),
        now: now,
        versionCode: 21002,
      ).single.id,
      'new',
    );
    expect(
      activeAnnouncements(all, now: now, versionCode: 20999).single.id,
      'important-old',
    );
    expect(
      activeAnnouncements(
        all.where((a) => a.id == 'old' || a.id == 'expired').toList(),
        now: now,
        versionCode: 21002,
      ).single.id,
      'old',
    );
  });

  test(
    'service returns a valid notice without sending account headers',
    () async {
      late http.Request request;
      final client = MockClient((incoming) async {
        request = incoming;
        return http.Response.bytes(
          utf8.encode(_document([_notice(title: '测试公告')])),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final service = AnnouncementService(
        client: client,
        endpoint: Uri.parse('https://example.test/announcements.json'),
        clock: () => now,
      );
      final result = await service.check(versionCode: 21002);
      expect(result.reachable, isTrue);
      expect(result.notice?.title, '测试公告');
      expect(request.headers['User-Agent'], 'anxinclass-announcements/1');
      expect(request.headers['Accept'], 'application/json');
      expect(request.body, isEmpty);
    },
  );

  test(
    'service treats network, status, size and format errors as unavailable',
    () async {
      Future<AnnouncementCheck> run(MockClient client) async {
        final service = AnnouncementService(
          client: client,
          endpoint: Uri.parse('https://example.test/announcements.json'),
          clock: () => now,
        );
        try {
          return await service.check(versionCode: 21002);
        } finally {
          service.close();
        }
      }

      final offline = await run(
        MockClient((_) async => throw http.ClientException('offline')),
      );
      expect(offline.reachable, isFalse);
      expect(offline.notice, isNull);

      final missing = await run(
        MockClient((_) async => http.Response('no', 404)),
      );
      expect(missing.reachable, isFalse);

      final tooLarge = await run(
        MockClient((_) async => http.Response(' ' * (64 * 1024 + 1), 200)),
      );
      expect(tooLarge.reachable, isFalse);

      final badJson = await run(
        MockClient((_) async => http.Response('{', 200)),
      );
      expect(badJson.reachable, isFalse);

      final badUtf8 = await run(
        MockClient((_) async => http.Response.bytes([0xff, 0xfe], 200)),
      );
      expect(badUtf8.reachable, isFalse);

      final empty = await run(
        MockClient((_) async => http.Response(_document([]), 200)),
      );
      expect(empty.reachable, isTrue);
      expect(empty.notice, isNull);
    },
  );

  test('delivery history is deduplicated and bounded', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(await announcementDelivered(prefs, 'a'), isFalse);
    await markAnnouncementDelivered(prefs, 'a');
    await markAnnouncementDelivered(prefs, 'a');
    expect(await announcementDelivered(prefs, 'a'), isTrue);
    expect(prefs.getStringList('announcements.delivered.v1'), ['a']);
    for (var i = 0; i < 140; i++) {
      await markAnnouncementDelivered(prefs, 'n$i');
    }
    final stored = prefs.getStringList('announcements.delivered.v1')!;
    expect(stored.length, 128);
    expect(stored.last, 'n139');
    expect(stored.contains('a'), isFalse);
  });
}
