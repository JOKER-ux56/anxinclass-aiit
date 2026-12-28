// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, IOException, SocketException;

import 'package:http/http.dart' as http;

import '../../../core/storage/settings_store.dart';
import '../../../data/schedule_api.dart';
import '../domain/ai_homework_parser.dart';
import '../domain/ai_notice.dart';
import 'ai_class_api.dart';

/// 与安小信（安工大）对接的 FIF 智慧教学平台真实接口。
///
/// 调用链：教务会话 → AIIT 统一身份 → FIF studycenter 会话 → 当前学期课程
/// → 课程作业列表；详情再换取 jtzy 令牌后读取 izuoye 学生端接口。
abstract final class FifEndpoints {
  static const String ssoLogin =
      'https://aiitpass.fifedu.com/iplat-pass-aiit/h5/login';
  static const String sttpBase = 'https://sttp.fifedu.com';
  static const String sessionPath = '/studycenter-nh5/';
  static const String mappingPath =
      '/studycenter/mobile/common/getAiktUserIdByMemberId';
  static const String termListPath = '/studycenter/mobile/common/termList';
  static const String courseListPath =
      '/studycenter/mobile/student/myClassroom';
  static const String homeworkListPath =
      '/coursecenter-interaction/izuoye/homework/public/listStudent';
  static const String homeworkUrlPath =
      '/coursecenter-interaction/ai/homework/getHomeworkDetaisIndexUrl';
  static const String izuoyeBase = 'https://izuoye.fifedu.com';
  static const String homeworkDetailPath =
      '/kyxl-homework/oral/cw/public/getTeaWorkDetail';
  static const String aiktAppId = '11111111111111111111111111111111';
}

class _CampusIdentity {
  const _CampusIdentity({
    required this.accessToken,
    required this.userCode,
    required this.userName,
    required this.userType,
  });

  final String accessToken;
  final String userCode;
  final String userName;
  final String userType;
}

class _FifSession {
  const _FifSession({
    required this.token,
    required this.cookieHeader,
    required this.userName,
    required this.studentId,
    required this.schoolId,
  });

  final String token;
  final String cookieHeader;
  final String userName;
  final String studentId;
  final String schoolId;
}

class _Term {
  const _Term(this.year, this.number);

  final String year;
  final String number;
}

class _Course {
  const _Course({
    required this.courseId,
    required this.teachClassId,
    required this.courseName,
  });

  final String courseId;
  final String teachClassId;
  final String courseName;
}

class _MappedUser {
  const _MappedUser({
    required this.id,
    required this.userName,
    required this.schoolId,
  });

  final String id;
  final String userName;
  final String schoolId;
}

class FifClient implements AiClassApi {
  FifClient({
    required SettingsStore settings,
    http.Client? client,
    DateTime Function()? now,
    Duration mappingRetryDelay = const Duration(milliseconds: 600),
  }) : _settings = settings,
       _client = client ?? http.Client(),
       _now = now ?? DateTime.now,
       _mappingRetryDelay = mappingRetryDelay;

  static const Duration _requestTimeout = Duration(seconds: 25);

  final SettingsStore _settings;
  final http.Client _client;
  final DateTime Function() _now;
  final Duration _mappingRetryDelay;
  _FifSession? _session;

  @override
  Future<List<AiNotice>> fetchNotices({
    int maxPages = 8,
    void Function(int loaded)? onProgress,
  }) {
    return _withSession((session) => _fetchAll(session, onProgress));
  }

  @override
  Future<AiNotice> fetchDetail(AiNotice notice) async {
    final cwId = notice.id.trim();
    final classId = notice.teachClassId.trim();
    if (cwId.isEmpty || classId.isEmpty) {
      throw const AiClassServiceException('作业信息不完整，请重新同步后再试');
    }
    return _withSession((session) async {
      final entryResponse = await _getSttp(
        FifEndpoints.homeworkUrlPath,
        <String, String>{
          'userName': session.userName,
          'appId': 'akt',
          'classId': classId,
          'applyType': '1',
          'cwId': cwId,
        },
        session,
      );
      _ensureOk(entryResponse);
      final entryData = _tryData(_decodeJson(entryResponse));
      final detailUrl = entryData is String
          ? entryData.trim()
          : entryData is Map
          ? _str(entryData['url']).trim()
          : '';
      if (detailUrl.isEmpty) {
        throw const AiClassServiceException('获取作业详情入口失败');
      }

      final params = _parseQuery(detailUrl);
      final jtzy = (params['jtzy'] ?? '').trim();
      final teaCwId = (params['cwId'] ?? '').trim();
      if (jtzy.isEmpty || teaCwId.isEmpty) {
        throw const AiClassServiceException('作业详情链接缺少访问参数，请重新同步后再试');
      }
      final userId = (params['userId'] ?? '').trim();
      final detailRequest =
          http.Request(
              'POST',
              Uri.parse(
                '${FifEndpoints.izuoyeBase}${FifEndpoints.homeworkDetailPath}',
              ),
            )
            ..headers.addAll(<String, String>{
              'Accept': 'application/json',
              'jtzy': jtzy,
              'Content-Type':
                  'application/x-www-form-urlencoded; charset=utf-8',
            })
            ..body = _formEncode(<String, String>{
              'schoolId': (params['schoolId'] ?? '').trim(),
              'userId': userId,
              'teaCwId': teaCwId,
              'uid': (params['uid'] ?? '').trim(),
              'classId': classId,
              'studentId': userId,
            });
      final detailResponse = await _sendRaw(detailRequest);
      _ensureOk(detailResponse);
      final detailData = _tryData(_decodeJson(detailResponse));
      if (detailData is! Map) {
        throw const AiClassServiceException('获取作业详情失败');
      }
      final data = Map<String, dynamic>.from(detailData);
      final rawHtml = _str(data['teaCwContent']).isNotEmpty
          ? _str(data['teaCwContent'])
          : _str(data['showContent']);
      final content = htmlToPlainText(rawHtml);
      final title = htmlToPlainText(_str(data['cwTitle'])).trim();
      final teacher = htmlToPlainText(_str(data['creatorUserName'])).trim();
      final publishedAt =
          _homeworkTime(
            data['cwStartTimeFormat'] ?? data['cwStartTime'],
            reference: notice.publishedAt ?? _now(),
          ) ??
          notice.publishedAt;
      final dueAt =
          _homeworkTime(
            data['cwDeadlineFormat'] ?? data['cwDeadline'],
            reference: notice.publishedAt ?? _now(),
          ) ??
          notice.dueAt;
      final source = notice.sourceName.trim().isNotEmpty
          ? notice.sourceName.trim()
          : (teacher.isNotEmpty ? teacher : 'AI课堂');
      return notice.copyWith(
        title: title.isNotEmpty ? title : notice.title,
        summary: notice.summary.trim().isEmpty ? teacher : notice.summary,
        content: content,
        sourceName: source,
        images: extractImages(rawHtml),
        publishedAt: publishedAt ?? notice.publishedAt,
        dueAt: dueAt ?? notice.dueAt,
        detailLoaded: true,
      );
    });
  }

  @override
  void close() => _client.close();

  Future<T> _withSession<T>(Future<T> Function(_FifSession) action) async {
    var session = await _ensureSession();
    try {
      return await action(session);
    } on AiClassAuthException {
      _session = null;
      session = await _ensureSession(force: true);
      return action(session);
    }
  }

  Future<_FifSession> _ensureSession({bool force = false}) async {
    if (!force) {
      final cached = _session;
      if (cached != null && _tokenStillFresh(cached.token)) return cached;
    }
    var identity = await _readCampusIdentity();
    if (identity == null) {
      await _renewCampusSession();
      identity = await _readCampusIdentity();
      if (identity == null) {
        throw const AiClassAuthException('教务登录已失效，请重新登录');
      }
    }
    try {
      final session = await _exchangeFifToken(identity);
      _session = session;
      return session;
    } on AiClassAuthException {
      await _renewCampusSession();
      final renewed = await _readCampusIdentity();
      if (renewed == null) {
        throw const AiClassAuthException('教务登录已失效，请重新登录');
      }
      final session = await _exchangeFifToken(renewed);
      _session = session;
      return session;
    }
  }

  Future<void> _renewCampusSession() async {
    final username = _settings.account.trim();
    final password = _settings.password;
    if (username.isEmpty || password.isEmpty) {
      throw const AiClassAuthException('教务登录已失效，请重新登录');
    }
    try {
      final api = ScheduleApi(client: _client);
      await api.login(username: username, password: password);
      await _settings.saveScheduleCookies(api.exportCookiesJson());
    } catch (_) {
      throw const AiClassAuthException('教务登录已失效，请重新登录');
    }
  }

  Future<_CampusIdentity?> _readCampusIdentity() async {
    Map<String, dynamic> cookies = const <String, dynamic>{};
    try {
      final raw = await _settings.readScheduleCookies();
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) cookies = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
    String pick(String first, String second) {
      final a = _str(cookies[first]).trim();
      return a.isNotEmpty ? a : _str(cookies[second]).trim();
    }

    final accessToken = pick('accessToken', 'access_token');
    final userCode = pick('userCode', 'user_code');
    if (accessToken.isEmpty || userCode.isEmpty) return null;
    final userName = pick('userName', 'user_name');
    final userType = pick('userType', 'user_type');
    return _CampusIdentity(
      accessToken: accessToken,
      userCode: userCode,
      userName: userName,
      userType: userType.isEmpty ? '1' : userType,
    );
  }

  bool _tokenStillFresh(String token) {
    try {
      final parts = token.split('.');
      if (parts.length < 2) return false;
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is! Map) return false;
      final exp = payload['exp'];
      final seconds = exp is int ? exp : int.tryParse(_str(exp));
      if (seconds == null) return false;
      final expiry = DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      );
      return expiry.isAfter(_now().toUtc().add(const Duration(seconds: 30)));
    } catch (_) {
      return false;
    }
  }

  Future<_FifSession> _exchangeFifToken(_CampusIdentity identity) async {
    final loginUri = Uri.parse(FifEndpoints.ssoLogin).replace(
      queryParameters: <String, String>{
        'access_token': identity.accessToken,
        '_userCode': identity.userCode,
        'code': identity.userCode,
        'userCode': identity.userCode,
        '_userName': identity.userName,
        '_userType': identity.userType,
        'appId': FifEndpoints.aiktAppId,
        'returnFromIscToAppFunc': 'ReturnDefault',
      },
    );
    final loginRequest = http.Request('GET', loginUri)
      ..followRedirects = false
      ..headers.addAll(const <String, String>{
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      });
    final loginResponse = await _sendRaw(loginRequest);
    _ensureSsoStatus(loginResponse);
    final location = (loginResponse.headers['location'] ?? '').trim();
    final token =
        Uri.tryParse(location)?.queryParameters['token']?.trim() ?? '';
    if (token.isEmpty) {
      throw const AiClassAuthException('无法获取 AI 课堂令牌，请重新登录');
    }

    var next = Uri.parse(
      '${FifEndpoints.sttpBase}${FifEndpoints.sessionPath}',
    ).replace(queryParameters: <String, String>{'token': token, 'app': 'axx'});
    final cookies = <String, String>{};
    var finished = false;
    for (var hop = 0; hop < 10; hop++) {
      final request = http.Request('GET', next)
        ..followRedirects = false
        ..headers.addAll(<String, String>{
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          if (cookies.isNotEmpty) 'Cookie': _cookieHeader(cookies),
        });
      final response = await _sendRaw(request);
      _collectCookies(response, cookies);
      final code = response.statusCode;
      if (code >= 500) {
        throw AiClassServiceException('AI 课堂服务暂时不可用（$code）', code: code);
      }
      if (code >= 400) {
        throw const AiClassAuthException('建立 AI 课堂会话失败，请重新登录');
      }
      if (code >= 300) {
        final redirect = (response.headers['location'] ?? '').trim();
        if (redirect.isEmpty) {
          throw const AiClassAuthException('AI 课堂会话重定向异常，请重新登录');
        }
        next = next.resolve(redirect);
        continue;
      }
      if (code >= 200 && code < 300) {
        finished = true;
        break;
      }
      throw const AiClassAuthException('建立 AI 课堂会话失败，请重新登录');
    }
    if (!finished) {
      throw const AiClassAuthException('AI 课堂会话重定向过多，请重新登录');
    }

    final mapped = await _fetchUserMapping(token, cookies);
    final mappedName = mapped?.userName.trim() ?? '';
    final fallbackName = identity.userName.trim().isNotEmpty
        ? identity.userName.trim()
        : identity.userCode;
    return _FifSession(
      token: token,
      cookieHeader: _cookieHeader(cookies),
      userName: mappedName.isNotEmpty ? mappedName : fallbackName,
      studentId: mapped?.id.trim() ?? '',
      schoolId: mapped?.schoolId.trim() ?? '',
    );
  }

  Future<_MappedUser?> _fetchUserMapping(
    String token,
    Map<String, String> cookies,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final request = http.Request(
          'POST',
          Uri.parse('${FifEndpoints.sttpBase}${FifEndpoints.mappingPath}'),
        );
        _applySttpHeaders(request, token, cookies, form: true);
        request.body = '';
        final response = await _sendRaw(request);
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw const AiClassAuthException('登录已失效，请重新登录');
        }
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final data = _tryData(_decodeJson(response));
          if (data is Map) {
            final map = Map<String, dynamic>.from(data);
            return _MappedUser(
              id: _str(map['id']).trim(),
              userName: _str(map['userName']).trim(),
              schoolId: _str(map['schoolId']).trim(),
            );
          }
        }
      } on AiClassAuthException {
        rethrow;
      } on AiClassServiceException {
        // 兼容映射接口偶发不可用：重试后仍失败则用教务姓名降级继续。
      }
      if (attempt < 2) {
        await Future<void>.delayed(_mappingRetryDelay * (attempt + 1));
      }
    }
    return null;
  }

  Future<List<AiNotice>> _fetchAll(
    _FifSession session,
    void Function(int loaded)? onProgress,
  ) async {
    final term = await _fetchCurrentTerm(session);
    final courses = await _fetchCourses(session, term);
    if (courses.isEmpty) {
      onProgress?.call(0);
      return const <AiNotice>[];
    }
    final result = <AiNotice>[];
    for (final course in courses) {
      result.addAll(await _fetchHomeworkList(session, course));
      onProgress?.call(result.length);
    }
    return result;
  }

  Future<_Term> _fetchCurrentTerm(_FifSession session) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final response = await _postForm(
        FifEndpoints.termListPath,
        const <String, String>{},
        session,
      );
      _ensureOk(response);
      final data = _tryData(_decodeJson(response));
      final rawList = data is Map ? data['dataList'] : null;
      if (rawList is List && rawList.isNotEmpty) {
        final terms = rawList.whereType<Map>().toList();
        if (terms.isEmpty) {
          throw const AiClassServiceException('当前学期信息不完整，请稍后重试');
        }
        Map<dynamic, dynamic> picked = terms.first;
        for (final term in terms) {
          if (_isSelected(term['selected'])) {
            picked = term;
            break;
          }
        }
        final year = _str(picked['year']).trim();
        final number = _str(picked['num']).trim();
        if (year.isEmpty || number.isEmpty) {
          throw const AiClassServiceException('当前学期信息不完整，请稍后重试');
        }
        return _Term(year, number);
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    throw const AiClassServiceException('无法获取当前学期，请稍后重试');
  }

  Future<List<_Course>> _fetchCourses(_FifSession session, _Term term) async {
    final response = await _postForm(
      FifEndpoints.courseListPath,
      <String, String>{'termYear': term.year, 'term': term.number},
      session,
    );
    _ensureOk(response);
    final data = _tryData(_decodeJson(response));
    final rawList = data is Map ? data['dataList'] : null;
    if (rawList is! List) return const <_Course>[];
    final seen = <String>{};
    final courses = <_Course>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final courseId = _str(raw['courseId']).trim();
      var teachClassId = _str(raw['teachClassId']).trim();
      if (teachClassId.isEmpty) {
        teachClassId = _str(raw['classId']).trim();
      }
      if (courseId.isEmpty || teachClassId.isEmpty) continue;
      if (!seen.add('$courseId|$teachClassId')) continue;
      final name = htmlToPlainText(_str(raw['courseName'])).trim();
      courses.add(
        _Course(
          courseId: courseId,
          teachClassId: teachClassId,
          courseName: name.isEmpty ? 'AI课堂' : name,
        ),
      );
    }
    return courses;
  }

  Future<List<AiNotice>> _fetchHomeworkList(
    _FifSession session,
    _Course course,
  ) async {
    final response = await _getSttp(
      FifEndpoints.homeworkListPath,
      <String, String>{
        'courseId': course.courseId,
        'teachClassId': course.teachClassId,
        'isAll': '0',
        'page': '1',
        'size': '1000',
        'type': '1',
        'appKey': 'aikt',
        'userName': session.userName,
      },
      session,
    );
    _ensureOk(response);
    final data = _tryData(_decodeJson(response));
    if (data == null) return const <AiNotice>[];
    final Object? groups = data is Map
        ? data['dataList']
        : data is List
        ? data
        : null;
    if (groups is! List) return const <AiNotice>[];
    final result = <AiNotice>[];
    for (final group in groups) {
      if (group is! Map) continue;
      final files = group['fileList'];
      if (files is List) {
        for (final item in files) {
          final notice = _mapHomework(item, course);
          if (notice != null) result.add(notice);
        }
      } else if (group.containsKey('jobTitle') || group.containsKey('id')) {
        final notice = _mapHomework(group, course);
        if (notice != null) result.add(notice);
      }
    }
    return result;
  }

  AiNotice? _mapHomework(Object? raw, _Course course) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    if (_str(map['id']).trim().isEmpty) return null;
    return AiNotice.fromHomeworkJson(
      map,
      courseId: course.courseId,
      teachClassId: course.teachClassId,
      courseName: course.courseName,
      now: _now(),
    );
  }

  Future<http.Response> _getSttp(
    String path,
    Map<String, String> query,
    _FifSession session,
  ) {
    final request = http.Request(
      'GET',
      Uri.parse('${FifEndpoints.sttpBase}$path')
          .replace(queryParameters: query),
    );
    _applySttpHeaders(request, session.token, _cookieMap(session.cookieHeader));
    return _sendRaw(request);
  }

  Future<http.Response> _postForm(
    String path,
    Map<String, String> fields,
    _FifSession session,
  ) {
    final request = http.Request(
      'POST',
      Uri.parse('${FifEndpoints.sttpBase}$path'),
    );
    _applySttpHeaders(
      request,
      session.token,
      _cookieMap(session.cookieHeader),
      form: true,
    );
    request.body = _formEncode(fields);
    return _sendRaw(request);
  }

  void _applySttpHeaders(
    http.Request request,
    String token,
    Map<String, String> cookies, {
    bool form = false,
  }) {
    request.headers.addAll(<String, String>{
      'Accept': 'application/json',
      'Authorization': 'Basic ${token.trim()}',
      'Visit-Type': 'mobile',
      if (cookies.isNotEmpty) 'Cookie': _cookieHeader(cookies),
      if (form)
        'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8',
    });
  }

  Future<http.Response> _sendRaw(http.BaseRequest request) async {
    try {
      final streamed = await _client.send(request).timeout(_requestTimeout);
      return await http.Response.fromStream(streamed).timeout(_requestTimeout);
    } on TimeoutException {
      throw const AiClassNetworkException('请求超时，请检查网络后重试');
    } on SocketException {
      throw const AiClassNetworkException('网络连接失败，请稍后重试');
    } on http.ClientException {
      throw const AiClassNetworkException('网络连接失败，请稍后重试');
    } on IOException {
      throw const AiClassNetworkException('网络连接失败，请稍后重试');
    }
  }

  void _ensureSsoStatus(http.Response response) {
    final code = response.statusCode;
    final location = (response.headers['location'] ?? '').trim();
    if (code >= 500) {
      throw AiClassServiceException('AI 课堂登录服务暂时不可用（$code）', code: code);
    }
    if (code >= 400 || code < 200 || location.isEmpty) {
      throw const AiClassAuthException('AI 课堂登录失败，请重新登录教务账号');
    }
  }

  void _ensureOk(http.Response response) {
    final code = response.statusCode;
    if (code >= 200 && code < 300) return;
    if (code == 401 || code == 403) {
      throw const AiClassAuthException('登录已失效，请重新登录');
    }
    if (code >= 500) {
      throw AiClassServiceException('AI 课堂服务暂时不可用（$code）', code: code);
    }
    throw AiClassServiceException('AI 课堂请求失败（$code）', code: code);
  }

  Object? _decodeJson(http.Response response) {
    if (response.bodyBytes.isEmpty) {
      throw const AiClassServiceException('AI 课堂返回了空内容');
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const AiClassServiceException('AI 课堂返回内容无法解析');
    }
  }

  Object? _tryData(Object? decoded) {
    if (decoded is! Map) {
      throw const AiClassServiceException('AI 课堂返回内容无法解析');
    }
    final map = Map<String, dynamic>.from(decoded);
    final data = map['data'];
    if (data != null) return data;
    if (_isEnvelopeFailure(map)) _throwEnvelopeError(map);
    return null;
  }

  bool _isEnvelopeFailure(Map<String, dynamic> map) {
    final message = _messageOf(map);
    if (map['success'] == false) return true;
    if (message.isNotEmpty && !_isSuccessMessage(message)) return true;
    final status = map['status'] ?? map['code'];
    if (status == null) return false;
    final norm = _str(status).trim().toLowerCase();
    return !const <String>{'0', '200', 'success', 'true', 'ok'}.contains(norm);
  }

  bool _isSuccessMessage(String message) {
    final norm = message.trim().toLowerCase();
    return const <String>{'success', 'ok', '成功', '操作成功'}.contains(norm);
  }

  String _messageOf(Map<dynamic, dynamic> map) {
    for (final key in const <String>[
      'msg',
      'message',
      'errorMsg',
      'errorMessage',
      'info',
      'error',
    ]) {
      final value = _str(map[key]).trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  Never _throwEnvelopeError(Map<dynamic, dynamic> map) {
    final status = map['status'] ?? map['code'];
    final statusText = _str(status).trim().toLowerCase();
    final message = _messageOf(map);
    final authStatus =
        status == 401 ||
        status == 403 ||
        status == -1 ||
        statusText == '401' ||
        statusText == '403' ||
        statusText == '-1' ||
        statusText == 'unauthorized';
    if (authStatus || _looksLikeAuth(message)) {
      throw AiClassAuthException(
        message.isNotEmpty && !_isSuccessMessage(message)
            ? message
            : '登录已失效，请重新登录',
      );
    }
    final code = status is int ? status : int.tryParse(_str(status));
    throw AiClassServiceException(
      message.isNotEmpty && !_isSuccessMessage(message)
          ? message
          : 'AI 课堂请求失败，请稍后重试',
      code: code,
    );
  }

  bool _looksLikeAuth(String message) {
    final lower = message.trim().toLowerCase();
    if (lower.isEmpty) return false;
    const words = <String>[
      '登录',
      '鉴权',
      '认证失败',
      'token',
      'unauthorized',
      'invalid token',
      'expired',
      '会话过期',
      '会话失效',
      '未授权',
      '无效用户',
      '用户信息失效',
    ];
    return words.any(lower.contains);
  }
}

String _str(Object? value) => value == null ? '' : '$value';

bool _isSelected(Object? value) {
  if (value == true || value == 1) return true;
  final text = _str(value).trim().toLowerCase();
  return text == '1' || text == 'true';
}

String _formEncode(Map<String, String> fields) {
  if (fields.isEmpty) return '';
  return fields.entries
      .map(
        (entry) =>
            '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
      )
      .join('&');
}

Map<String, String> _cookieMap(String header) {
  final result = <String, String>{};
  for (final part in header.split(';')) {
    final index = part.indexOf('=');
    if (index <= 0) continue;
    final name = part.substring(0, index).trim();
    final value = part.substring(index + 1).trim();
    if (name.isNotEmpty && value.isNotEmpty) result[name] = value;
  }
  return result;
}

String _cookieHeader(Map<String, String> cookies) =>
    cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');

void _collectCookies(http.Response response, Map<String, String> jar) {
  final values = response.headersSplitValues['set-cookie'];
  if (values == null) return;
  for (final raw in values) {
    final parts = raw.split(';');
    final first = parts.first;
    final index = first.indexOf('=');
    if (index <= 0) continue;
    final name = first.substring(0, index).trim();
    final value = first.substring(index + 1).trim();
    var expired = false;
    for (final attr in parts.skip(1)) {
      final eq = attr.indexOf('=');
      final key = (eq < 0 ? attr : attr.substring(0, eq)).trim().toLowerCase();
      final attrValue = eq < 0 ? '' : attr.substring(eq + 1).trim();
      if (key == 'max-age') {
        final seconds = int.tryParse(attrValue);
        if (seconds != null && seconds <= 0) expired = true;
      } else if (key == 'expires') {
        try {
          final at = HttpDate.parse(attrValue);
          if (!at.isAfter(DateTime.now())) expired = true;
        } catch (_) {}
      }
    }
    if (expired || value.isEmpty) {
      jar.remove(name);
    } else {
      jar[name] = value;
    }
  }
}

Map<String, String> _parseQuery(String raw) {
  final text = raw.trim();
  String query = '';
  final uri = Uri.tryParse(text);
  if (uri != null) {
    query = uri.query;
  }
  if (query.isEmpty) {
    final index = text.indexOf('?');
    if (index < 0) return const <String, String>{};
    query = text.substring(index + 1).split('#').first;
  }
  final result = <String, String>{};
  for (final pair in query.split('&')) {
    if (pair.isEmpty) continue;
    final eq = pair.indexOf('=');
    final name = eq < 0 ? pair : pair.substring(0, eq);
    final value = eq < 0 ? '' : pair.substring(eq + 1);
    result[_decodeQueryPart(name)] = _decodeQueryPart(value);
  }
  return result;
}

String _decodeQueryPart(String raw) {
  try {
    return Uri.decodeQueryComponent(raw.replaceAll('+', '%2B'));
  } catch (_) {
    return raw;
  }
}

DateTime? _homeworkTime(Object? value, {DateTime? reference}) {
  final parsed = parseFifTime(value);
  if (parsed != null) return parsed;
  final raw = _str(value).trim();
  if (raw.isEmpty) return null;
  return parseDeadline('截止时间：$raw', reference: reference);
}
