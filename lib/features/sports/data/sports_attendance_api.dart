import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../core/storage/settings_store.dart';
import '../../../data/schedule_api.dart';
import '../domain/sports_attendance.dart';

class SportsAttendanceException implements Exception {
  const SportsAttendanceException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SportsAttendanceAuthException extends SportsAttendanceException {
  const SportsAttendanceAuthException(super.message);
}

abstract interface class SportsAttendanceApi {
  Future<List<SportsAttendanceTask>> fetchTasks();

  /// 统一身份认证失效时，用当前已保存的教务账号密码重新换取 token。
  Future<void> refreshSession();

  void close();
}

/// 只读调用学校体育考勤平台：年级识别 + 自主练习考勤任务。
///
/// 不调用签到、上传、跑步开始/结束等任何写接口。
class SportsAttendanceClient implements SportsAttendanceApi {
  SportsAttendanceClient({
    required SettingsStore settings,
    http.Client? client,
    ScheduleApi? scheduleApi,
    this.baseUrl = defaultBaseUrl,
  }) : _settings = settings,
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _scheduleApi = scheduleApi ?? ScheduleApi(client: client);

  static const String defaultBaseUrl = 'http://sports.aiit.edu.cn:8082';
  static const Duration _timeout = Duration(seconds: 20);

  final SettingsStore _settings;
  final http.Client _client;
  final bool _ownsClient;
  final ScheduleApi _scheduleApi;
  final String baseUrl;

  @override
  Future<List<SportsAttendanceTask>> fetchTasks() async {
    final auth = await _authParams();
    final gradeResponse = await _post(
      'mobile/sportApp/checkDsStudent.do',
      auth,
    );
    _requireSuccess(gradeResponse, fallback: '获取体育年级信息失败');
    final grade = _lookupString(gradeResponse, const ['result', 'msg']).trim();
    if (!grade.contains('大一大二')) {
      // 大三大四没有自主练习考勤任务；不请求任务接口。
      return const [];
    }
    final response = await _post('mobile/auto/clubInfo.do', {
      ...auth,
      'grade': grade,
    });
    _requireSuccess(response, fallback: '获取体育考勤任务失败');
    final rawRows = _lookup(response, 'rows');
    if (rawRows == null) return const [];
    if (rawRows is! List) {
      throw const SportsAttendanceException('体育考勤任务格式异常');
    }
    final tasks = <SportsAttendanceTask>[];
    final usedKeys = <String>{};
    for (final raw in rawRows) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final task = _parseTask(row);
      if (task == null || !usedKeys.add(task.key)) continue;
      tasks.add(task);
    }
    return List.unmodifiable(tasks);
  }

  Future<Map<String, String>> _authParams() async {
    final raw = await _settings.readScheduleCookies();
    if (raw == null || raw.trim().isEmpty) {
      throw const SportsAttendanceAuthException('请先登录教务账号，再同步体育考勤');
    }
    Map<String, dynamic> cookies;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException();
      cookies = Map<String, dynamic>.from(decoded);
    } catch (_) {
      throw const SportsAttendanceAuthException('登录信息已失效，请重新登录');
    }
    final accessToken = '${cookies['accessToken'] ?? ''}'.trim();
    final userCode = '${cookies['userCode'] ?? ''}'.trim();
    final userName = '${cookies['userName'] ?? ''}'.trim();
    final rawUserType = '${cookies['userType'] ?? ''}'.trim();
    final userType = rawUserType.isEmpty ? '1' : rawUserType;
    if (accessToken.isEmpty || userCode.isEmpty) {
      throw const SportsAttendanceAuthException('登录信息已失效，请重新登录');
    }
    return <String, String>{
      'studentCode': userCode,
      'accessToken': accessToken,
      'access_token': accessToken,
      'userCode': userCode,
      '_userCode': userCode,
      'xh': userCode,
      'userName': userName,
      '_userType[0]': userType,
      '_userType[1]': userType,
    };
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, String> params,
  ) async {
    late final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$baseUrl/$path'),
            headers: const {'Accept': 'application/json'},
            body: params,
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw const SportsAttendanceException('体育考勤平台连接超时，请稍后重试');
    } on SocketException {
      throw const SportsAttendanceException('网络不可用，请检查连接后重试');
    } on http.ClientException {
      throw const SportsAttendanceException('体育考勤平台请求失败，请稍后重试');
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw SportsAttendanceAuthException(
        '登录状态已失效（HTTP ${response.statusCode}），请重新登录',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SportsAttendanceException(
        '体育考勤平台暂时不可用（HTTP ${response.statusCode}）',
      );
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 下面统一给出可读错误。
    }
    throw const SportsAttendanceException('体育考勤平台返回内容无法识别');
  }

  void _requireSuccess(
    Map<String, dynamic> response, {
    required String fallback,
  }) {
    final flag = _lookup(response, 'flag');
    if (flag == null) return;
    final success = flag is bool
        ? flag
        : '${flag.toString()}'.toLowerCase() == 'true';
    if (success) return;
    final message = _lookupString(response, const ['result', 'msg', 'message']);
    final text = message.isEmpty ? fallback : message;
    if (_looksLikeAuthFailure(text)) {
      throw SportsAttendanceAuthException(text);
    }
    throw SportsAttendanceException(text);
  }

  bool _looksLikeAuthFailure(String message) {
    final lower = message.toLowerCase();
    return lower.contains('token') ||
        lower.contains('unauthorized') ||
        lower.contains('authorization') ||
        message.contains('登录') ||
        message.contains('失效') ||
        message.contains('过期') ||
        message.contains('认证') ||
        message.contains('未授权');
  }

  SportsAttendanceTask? _parseTask(Map<String, dynamic> row) {
    final autoId = _string(row, const ['autoId', 'auto_id', 'id']);
    final name = _string(row, const ['name', 'title', 'taskName']);
    final rawStart = _string(row, const ['startDate', 'start_date']);
    final rawEnd = _string(row, const ['endDate', 'end_date']);
    final required = _int(row, const ['requiredTime', 'required_time']);
    final completed = _int(row, const ['completeTime', 'completedTime']);
    final rawState = _string(row, const ['checkState', 'check_state']);
    final title = name.isEmpty ? '自主练习任务' : name;
    final fallbackKey =
        '$title|$rawStart|$rawEnd|${_string(row, const ['memberId'])}';
    final key = autoId.isEmpty ? fallbackKey : autoId;
    if (key.trim().isEmpty) return null;
    final deadline = _parseDateTime(rawEnd) ?? _parseDateTime(rawStart);
    return SportsAttendanceTask(
      key: key,
      title: title,
      requiredMinutes: required < 0 ? 0 : required,
      completedMinutes: completed < 0 ? 0 : completed,
      state: switch (rawState.trim()) {
        '1' => SportsAttendanceState.active,
        '2' => SportsAttendanceState.completed,
        _ => SportsAttendanceState.unknown,
      },
      deadline: deadline,
      rawCheckState: rawState,
    );
  }

  static DateTime? _parseDateTime(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final match = RegExp(
      r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?$',
    ).firstMatch(text);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.tryParse(match.group(6) ?? '') ?? 0;
    final value = DateTime(year, month, day, hour, minute, second);
    if (value.year != year ||
        value.month != month ||
        value.day != day ||
        value.hour != hour ||
        value.minute != minute ||
        value.second != second) {
      return null;
    }
    return value;
  }

  static dynamic _lookup(Map<String, dynamic> map, String key) {
    final own = map[key];
    if (own != null) return own;
    final data = map['data'];
    if (data is Map) {
      final nested = data[key];
      if (nested != null) return nested;
    }
    return null;
  }

  static String _lookupString(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = _lookup(map, key);
      if (value == null) continue;
      final text = '$value'.trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  static String _string(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value == null) continue;
      final text = '$value'.trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  static int _int(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is num) return value.round();
      if (value is String) {
        final parsed = num.tryParse(value.trim());
        if (parsed != null) return parsed.round();
      }
    }
    return 0;
  }

  @override
  Future<void> refreshSession() async {
    final username = _settings.account.trim();
    final password = _settings.password;
    if (username.isEmpty || password.isEmpty) {
      throw const SportsAttendanceAuthException('请先在设置中登录教务账号');
    }
    try {
      await _scheduleApi.login(username: username, password: password);
      await _settings.saveScheduleCookies(_scheduleApi.exportCookiesJson());
    } on ScheduleException catch (error) {
      throw SportsAttendanceAuthException(error.message);
    } catch (_) {
      throw const SportsAttendanceAuthException('重新登录失败，请稍后重试');
    }
  }

  @override
  void close() {
    if (_ownsClient) _client.close();
  }
}
