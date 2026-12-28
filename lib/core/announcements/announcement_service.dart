import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../app_version.dart';
import '../update/update_source.dart';
import 'announcement.dart';

/// Result of one best-effort poll. A network or format failure is deliberately
/// distinct from a valid document that simply has no active notice.
class AnnouncementCheck {
  const AnnouncementCheck.available(this.notice) : reachable = true;
  const AnnouncementCheck.unavailable() : notice = null, reachable = false;

  final Announcement? notice;
  final bool reachable;
}

/// Reads the public, text-only announcement document from this project's
/// repository. It sends no account, device or campus data to the endpoint.
///
/// Set `ANXIN_ANNOUNCEMENT_URL` at build time to use a different HTTPS JSON
/// endpoint with the same schema (for example a self-hosted static file).
class AnnouncementService {
  AnnouncementService({
    http.Client? client,
    Uri? endpoint,
    this.timeout = const Duration(seconds: 12),
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _endpoint = endpoint ?? defaultEndpoint,
       _clock = clock ?? DateTime.now;

  static const _fallbackRepository = 'JOKER-ux56/anxinclass-aiit';
  static const _maxBytes = 64 * 1024;
  static const _channel = MethodChannel('newclass/native');
  static const _embeddedVersionCode = int.fromEnvironment(
    'FLUTTER_BUILD_NUMBER',
  );

  /// Optional override, e.g.
  /// `--dart-define=ANXIN_ANNOUNCEMENT_URL=https://example.com/announcements.json`.
  static const _configuredUrl = String.fromEnvironment(
    'ANXIN_ANNOUNCEMENT_URL',
  );

  static Uri get defaultEndpoint {
    final configured = Uri.tryParse(_configuredUrl.trim());
    if (configured != null &&
        configured.isAbsolute &&
        configured.scheme == 'https') {
      return configured;
    }
    final repository = UpdateSource.builtIn?.repository ?? _fallbackRepository;
    return Uri.https(
      'raw.githubusercontent.com',
      '/$repository/main/announcements.json',
    );
  }

  final http.Client _client;
  final bool _ownsClient;
  final Uri _endpoint;
  final Duration timeout;
  final DateTime Function() _clock;

  /// Flutter embeds the build number at compile time, including in the
  /// WorkManager isolate where the main activity's native bridge is absent.
  /// The native lookup remains a fallback for builds without that define.
  /// Returns null when neither source is available, skipping the poll rather
  /// than showing a notice to the wrong version.
  Future<int?> currentVersionCode() async {
    if (_embeddedVersionCode > 0) return _embeddedVersionCode;
    try {
      if (AppVersion.isIOS) return (await AppVersion.iosBundle()).code;
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
        return null;
      }
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'appVersion',
      );
      final value = result?['code'];
      final code = value is num ? value.toInt() : int.tryParse('$value') ?? 0;
      return code > 0 ? code : null;
    } catch (_) {
      return null;
    }
  }

  /// Fetches and validates the document, then selects at most one active
  /// notice for [versionCode]. Never throws for network/parse failures.
  Future<AnnouncementCheck> check({required int versionCode}) async {
    try {
      final response = await _client
          .get(
            _endpoint,
            headers: const {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
              'User-Agent': 'anxinclass-announcements/1',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        return const AnnouncementCheck.unavailable();
      }
      if (response.bodyBytes.length > _maxBytes) {
        return const AnnouncementCheck.unavailable();
      }
      final source = utf8.decode(response.bodyBytes);
      final all = parseAnnouncements(source);
      final active = activeAnnouncements(
        all,
        now: _clock(),
        versionCode: versionCode,
      );
      return AnnouncementCheck.available(active.isEmpty ? null : active.first);
    } catch (_) {
      return const AnnouncementCheck.unavailable();
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
