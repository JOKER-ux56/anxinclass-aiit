import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/models/exam_schedule.dart';
import '../core/security/cas_des_cipher.dart';

/// 学校门户考试安排接口异常（消息可直接展示给用户）。
class ExamScheduleException implements Exception {
  const ExamScheduleException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ExamPortalAuthException extends ExamScheduleException {
  const ExamPortalAuthException(super.message);
}

class _PortalCookie {
  const _PortalCookie(this.name, this.value, this.path);
  final String name;
  final String value;
  final String path;
}

class _PortalResponse {
  const _PortalResponse(
    this.statusCode,
    this.headers,
    this.bodyBytes,
    this.uri,
  );
  final int statusCode;
  final Map<String, String> headers;
  final Uint8List bodyBytes;
  final Uri uri;

  String get text => utf8.decode(bodyBytes, allowMalformed: true);
  String get contentType => _header(headers, 'content-type') ?? '';
  bool get looksLikeJson {
    final trimmed = text.trimLeft();
    return trimmed.startsWith('{') || trimmed.startsWith('[');
  }
}

String? _header(Map<String, String> headers, String name) {
  final wanted = name.toLowerCase();
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == wanted) return entry.value;
  }
  return null;
}

/// 安小信「考试信息」门户排考接口。
///
/// 页面：`https://in.aiit.edu.cn/zhxy-portal/service-hall/student/exam-info.do`
/// 数据：`https://in.aiit.edu.cn/zhxy-portal/portal/selectExamInformation.do`
///
/// 这一族接口不认移动端 `access_token`，需要先用统一身份认证账号密码登录
/// `uaac-server/login` 换取 `Path=/zhxy-portal` 的 JSESSIONID，再带 Cookie 查询。
class ExamScheduleApi {
  ExamScheduleApi({http.Client? client, DateTime Function()? clock})
    : _client = client ?? http.Client(),
      _clock = clock ?? DateTime.now;

  static const pageUrl =
      'https://in.aiit.edu.cn/zhxy-portal/service-hall/student/exam-info.do';
  static const apiUrl =
      'https://in.aiit.edu.cn/zhxy-portal/portal/selectExamInformation.do';
  static const casLoginUrl = 'https://in.aiit.edu.cn/uaac-server/login';
  static const _timeout = Duration(seconds: 25);

  final http.Client _client;
  final DateTime Function() _clock;
  final _cookies = <_PortalCookie>[];

  /// 使用学号和统一身份认证密码登录门户并读取当前学期考试安排。
  Future<ExamScheduleSnapshot> loginAndFetch({
    required String username,
    required String password,
  }) async {
    final code = username.trim();
    if (code.isEmpty || password.isEmpty) {
      throw const ExamPortalAuthException('请先在设置中填写学号和密码');
    }
    _cookies.clear();
    try {
      final sessionId = await _portalLogin(code, password);
      return await _fetchSchedule(sessionId);
    } on ExamScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ExamScheduleException('连接超时，请检查网络后重试');
    } on SocketException {
      throw const ExamScheduleException('网络不可用，请检查连接后重试');
    } on HandshakeException {
      throw const ExamScheduleException('网络安全连接失败，请稍后重试');
    } on http.ClientException {
      throw const ExamScheduleException('网络请求失败，请检查连接后重试');
    } on FormatException {
      throw const ExamScheduleException('学校门户返回内容无法识别，请稍后重试');
    } catch (_) {
      throw const ExamScheduleException('获取考试安排失败，请稍后重试');
    }
  }

  Future<String> _portalLogin(String username, String password) async {
    final service = Uri.encodeQueryComponent(pageUrl);
    final loginUri = Uri.parse('$casLoginUrl?service=$service');
    final loginPage = await _request(
      'GET',
      loginUri,
      headers: const {'Accept': 'text/html,application/xhtml+xml'},
    );
    if (loginPage.statusCode != 200) {
      throw ExamScheduleException('门户认证服务暂不可用（HTTP ${loginPage.statusCode}）');
    }
    final html = loginPage.text;
    final lt = _hiddenValue(html, 'lt');
    final action = _loginFormAction(html);
    if (lt == null || lt.isEmpty || action == null || action.isEmpty) {
      throw const ExamScheduleException('无法解析门户登录信息，请稍后重试');
    }
    final execution = _hiddenValue(html, 'execution');
    final resolvedAction = _decodeHtml(action);
    final postUri = loginPage.uri.resolve(resolvedAction);
    final encrypted = CasDesCipher.encryptPortalPassword(password);
    final response = await _request(
      'POST',
      postUri,
      headers: {'Referer': loginPage.uri.toString()},
      form: <String, String>{
        'lt': lt,
        'execution': (execution == null || execution.isEmpty)
            ? 'e1s1'
            : execution,
        '_eventId': 'submit',
        'platform': '',
        'isRemember': '',
        'loginType': 'LOGINNAME',
        'username': username,
        'password': encrypted,
      },
    );
    final sessionId = _portalSessionId();
    if (sessionId != null && sessionId.isNotEmpty) return sessionId;

    final tip = RegExp(
      r'''id\s*=\s*["']tip["'][^>]*>([^<]+)<''',
      caseSensitive: false,
    ).firstMatch(response.text)?.group(1)?.trim();
    throw ExamPortalAuthException(_authMessage(tip ?? ''));
  }

  String _authMessage(String tip) {
    if (tip.contains('密码')) return '统一身份认证密码错误，请在设置中更新后重试';
    if (tip.contains('账号') || tip.contains('用户') || tip.contains('不存在')) {
      return '学号或密码有误，请在设置中核对后重试';
    }
    if (tip.contains('锁定') || tip.contains('冻结')) {
      return '统一身份认证账号已被限制，请稍后重试或联系学校';
    }
    return '统一身份认证未通过，请核对学号和密码';
  }

  String? _hiddenValue(String html, String name) {
    final tag = RegExp(
      '<input[^>]*name\\s*=\\s*["\']$name["\'][^>]*>',
      caseSensitive: false,
    ).firstMatch(html);
    if (tag == null) return null;
    return RegExp(
      r'''value\s*=\s*["']([^"']*)["']''',
      caseSensitive: false,
    ).firstMatch(tag.group(0)!)?.group(1);
  }

  String? _loginFormAction(String html) {
    final form = RegExp(
      r'''<form[^>]*id\s*=\s*["']loginForm["'][^>]*>''',
      caseSensitive: false,
    ).firstMatch(html);
    if (form == null) return null;
    return RegExp(
      r'''action\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(form.group(0)!)?.group(1);
  }

  String _decodeHtml(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&#38;', '&')
      .replaceAll('&#x26;', '&');

  Future<ExamScheduleSnapshot> _fetchSchedule(String sessionId) async {
    final uri = Uri.parse('$apiUrl?_=${_clock().millisecondsSinceEpoch}');
    final response = await _request(
      'GET',
      uri,
      headers: {
        'Cookie': 'JSESSIONID=$sessionId',
        'X-Requested-With': 'XMLHttpRequest',
        'Referer': pageUrl,
        'Accept': 'application/json, text/plain, */*',
      },
    );
    if (const {302, 401, 403, 500}.contains(response.statusCode)) {
      throw const ExamScheduleException('门户会话已失效，请重试同步');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ExamScheduleException('查询考试安排失败（HTTP ${response.statusCode}）');
    }
    if (!response.looksLikeJson) {
      throw const ExamScheduleException('门户会话已失效，请重试同步');
    }
    final decoded = jsonDecode(response.text);
    if (decoded is! Map) {
      throw const ExamScheduleException('学校门户返回内容无法识别，请稍后重试');
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['flag'] != true) {
      final msg = '${map['msg'] ?? map['message'] ?? ''}'.trim();
      throw ExamScheduleException(
        msg.isEmpty || msg.length > 60 ? '学校暂未返回考试安排，请稍后重试' : msg,
      );
    }
    final data = map['data'] is Map
        ? Map<String, dynamic>.from(map['data'] as Map)
        : const <String, dynamic>{};
    final rows = map['rows'] is List ? map['rows'] as List : const <dynamic>[];
    final items = <ExamScheduleItem>[];
    for (final raw in rows) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      String text(String key) => '${row[key] ?? ''}'.trim();
      final item = ExamScheduleItem(
        courseName: text('kcmc'),
        examName: text('ksmc'),
        timeRaw: text('ksrq'),
        campus: text('xq'),
        room: text('ksdd'),
        seatNumber: text('kszwh'),
        classes: text('bjxx'),
      );
      if ([
        item.courseName,
        item.examName,
        item.timeRaw,
        item.room,
        item.seatNumber,
      ].every((value) => value.isEmpty)) {
        continue;
      }
      items.add(item);
    }
    return ExamScheduleSnapshot(
      schoolYear: '${data['xn'] ?? ''}'.trim(),
      semester: '${data['xq'] ?? ''}'.trim(),
      items: List.unmodifiable(items),
      fetchedAt: _clock().toUtc(),
    );
  }

  Future<_PortalResponse> _request(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Map<String, String>? form,
    int redirects = 0,
  }) async {
    if (redirects > 8) {
      throw const ExamScheduleException('门户登录跳转次数过多，请稍后重试');
    }
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers.addAll(<String, String>{
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 15; Mobile) AppleWebKit/537.36 '
          'Chrome/131.0 Mobile Safari/537.36',
      'Accept': '*/*',
      'Accept-Language': 'zh-CN,zh;q=0.9',
    });
    if (headers != null) request.headers.addAll(headers);
    final cookie = _cookieHeader(uri);
    if (cookie.isNotEmpty && !request.headers.containsKey('Cookie')) {
      request.headers['Cookie'] = cookie;
    }
    if (form != null) request.bodyFields = form;

    final streamed = await _client.send(request).timeout(_timeout);
    final response = await http.Response.fromStream(streamed).timeout(_timeout);
    _storeCookies(response.headers);
    final result = _PortalResponse(
      response.statusCode,
      response.headers,
      response.bodyBytes,
      uri,
    );
    if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
      final location = _header(response.headers, 'location');
      if (location == null || location.isEmpty) return result;
      final next = uri.resolve(location);
      final toGet =
          response.statusCode == 303 ||
          ((response.statusCode == 301 || response.statusCode == 302) &&
              method != 'GET');
      return _request(
        toGet ? 'GET' : method,
        next,
        headers: headers,
        form: toGet ? null : form,
        redirects: redirects + 1,
      );
    }
    return result;
  }

  void _storeCookies(Map<String, String> headers) {
    final raw = _header(headers, 'set-cookie');
    if (raw == null || raw.isEmpty) return;
    final starts = RegExp(
      'JSESSIONID=',
      caseSensitive: false,
    ).allMatches(raw).toList();
    for (var i = 0; i < starts.length; i++) {
      final begin = starts[i].end;
      final end = i + 1 < starts.length ? starts[i + 1].start : raw.length;
      final segment = raw.substring(begin, end);
      final value = segment.split(';').first.trim();
      if (value.isEmpty || value.contains(' ')) continue;
      final path =
          RegExp(
            r'(?:^|;)\s*Path=([^;,\s]+)',
            caseSensitive: false,
          ).firstMatch(segment)?.group(1) ??
          '/';
      _cookies.removeWhere(
        (c) => c.name.toUpperCase() == 'JSESSIONID' && c.path == path,
      );
      _cookies.add(_PortalCookie('JSESSIONID', value, path));
    }
  }

  String _cookieHeader(Uri uri) {
    if (uri.host != 'in.aiit.edu.cn') return '';
    return [
      for (final cookie in _cookies)
        if (cookie.path == '/' || uri.path.startsWith(cookie.path))
          '${cookie.name}=${cookie.value}',
    ].join('; ');
  }

  String? _portalSessionId() {
    for (final cookie in _cookies.reversed) {
      if (cookie.name.toUpperCase() == 'JSESSIONID' &&
          cookie.path.startsWith('/zhxy-portal')) {
        return cookie.value;
      }
    }
    return null;
  }

  void close() => _client.close();
}
