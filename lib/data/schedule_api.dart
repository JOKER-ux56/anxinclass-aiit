import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/models/course.dart';
import '../core/models/exam_data.dart';
import '../core/models/schedule_data.dart';
import 'rsa_encryptor.dart';

/// AIIT 教务接口异常。
class ScheduleException implements Exception {
  const ScheduleException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SchedulePausedException extends ScheduleException {
  const SchedulePausedException() : super('当前为系统维护时段，请稍后再试');
}

class ScheduleNetworkException extends ScheduleException {
  const ScheduleNetworkException(super.message);
}

class ScheduleSessionExpiredException extends ScheduleException {
  const ScheduleSessionExpiredException([super.message = '登录状态已失效，请重新登录']);
}

class LoginException extends ScheduleException {
  const LoginException(super.message);
}

class PasswordRejectedException extends LoginException {
  const PasswordRejectedException() : super('学号或密码错误，请在设置中核对后再同步');
}

class ScheduleMaintenanceException extends ScheduleException {
  const ScheduleMaintenanceException([super.message = '教务系统正在维护，请稍后再试']);
}

class ScheduleBusyException extends ScheduleException {
  const ScheduleBusyException([super.message = '正在同步，请稍候']);
}

class CaptchaRejectedException extends LoginException {
  const CaptchaRejectedException() : super('验证码错误');
}

/// 保留给旧版验证码 UI 的占位类型；AIIT 统一身份认证不需要验证码。
class CaptchaChallenge {
  const CaptchaChallenge({required this.uid, required this.imageBytes});
  final String uid;
  final Uint8List imageBytes;
}

/// 安小信（安徽信息工程学院）统一身份认证 + 教务接口。
///
/// 上游 newclass 的 CAS/验证码流程已替换为 AIIT：`in.aiit.edu.cn`。
/// 登录响应的 token 在 `data.token`，字段是下划线命名
/// （`access_token` / `refresh_token`），与安小信原 App 抓包一致。
class ScheduleApi {
  ScheduleApi({http.Client? client}) : _client = client ?? http.Client();

  static const casBase = 'https://in.aiit.edu.cn';
  static const jwBase = 'https://in.aiit.edu.cn/zhxy-csh';
  static const _auth = 'https://in.aiit.edu.cn/zhxy-information/mobile/getToken.do';
  static const _appId = '11111111111111111111111111111111';

  final http.Client _client;
  String _accessToken = '';
  String _refreshToken = '';
  String _userCode = '';
  String _userName = '';
  String _userType = '1';

  bool get hasCookies => _accessToken.isNotEmpty;

  Future<Map<String, dynamic>> _decode(http.Response r, {bool login = false}) async {
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw ScheduleNetworkException('服务暂时不可用（HTTP ${r.statusCode}）');
    }
    late final dynamic raw;
    try {
      raw = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw const ScheduleMaintenanceException('教务返回内容无法识别，请稍后再试');
    }
    if (raw is! Map) throw const ScheduleMaintenanceException('教务返回格式异常');
    final map = Map<String, dynamic>.from(raw);
    if (login) return map;
    final flag = map['flag'];
    final code = '${map['code'] ?? ''}';
    if (flag == false || code == '401' || code == '403' || code == '-1') {
      final msg = '${map['msg'] ?? map['message'] ?? ''}';
      if (msg.contains('登录') || msg.contains('token') || msg.contains('Token') || flag == null) {
        throw ScheduleSessionExpiredException(msg.isEmpty ? '登录状态已失效，请重新登录' : msg);
      }
      throw ScheduleException(msg.isEmpty ? '教务请求失败' : msg);
    }
    return map;
  }

  Future<http.Response> _send(Future<http.Response> Function() run) async {
    try {
      return await run().timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请检查网络后重试');
    } on SocketException {
      throw const ScheduleNetworkException('网络不可用，请检查连接后重试');
    } on http.ClientException {
      throw const ScheduleNetworkException('网络请求失败，请检查连接后重试');
    }
  }

  /// 统一身份认证登录。密码使用学校公钥 RSA/PKCS#1 加密后提交。
  Future<void> login({
    required String username,
    required String password,
    String? captchaUid,
    String? answer,
  }) async {
    final code = username.trim();
    if (code.isEmpty || password.isEmpty) {
      throw const LoginException('请先填写学号和密码');
    }
    final r = await _send(() => _client.post(
          Uri.parse(_auth),
          headers: const {'Accept': 'application/json'},
          body: <String, String>{
            'userCode': code,
            'password': RsaEncryptor.encryptPassword(password),
          },
        ));
    final map = await _decode(r, login: true);
    final data = map['data'];
    final token = data is Map ? (data['token'] ?? data) : null;
    // 服务端返回 access_token / refresh_token（snake_case）。兼容驼峰形式，
    // 便于导入旧版/测试数据；不能只读 accessToken，否则登录成功也会被判成失败。
    final rawAccess = token is Map ? (token['access_token'] ?? token['accessToken']) : null;
    final accessToken = rawAccess == null ? '' : '$rawAccess';
    if (token is! Map || accessToken.isEmpty) {
      final msg = '${map['msg'] ?? map['message'] ?? '登录失败'}';
      if (msg.contains('密码') || msg.contains('账号') || msg.contains('用户') || msg.contains('不存在')) {
        throw const PasswordRejectedException();
      }
      throw LoginException(msg.isEmpty ? '登录失败，请稍后再试' : msg);
    }
    _accessToken = accessToken;
    _refreshToken = '${token['refresh_token'] ?? token['refreshToken'] ?? ''}';
    _userCode = '${token['userCode'] ?? code}';
    _userName = '${token['userName'] ?? ''}';
    _userType = '${token['userType'] ?? '1'}';
  }

  String exportCookiesJson() => jsonEncode(<String, String>{
        'accessToken': _accessToken,
        'refreshToken': _refreshToken,
        'userCode': _userCode,
        'userName': _userName,
        'userType': _userType,
      });

  void importCookiesJson(String raw) {
    try {
      final value = jsonDecode(raw);
      if (value is! Map) return;
      _accessToken = '${value['accessToken'] ?? ''}';
      _refreshToken = '${value['refreshToken'] ?? ''}';
      _userCode = '${value['userCode'] ?? ''}';
      _userName = '${value['userName'] ?? ''}';
      _userType = '${value['userType'] ?? '1'}';
    } catch (_) {
      // 不兼容的旧版教务 Cookie 直接丢弃。
      _accessToken = '';
    }
  }

  Map<String, String> get _identity => <String, String>{
        'access_token': _accessToken,
        '_userCode': _userCode,
        'userId': _userCode,
        // 安小信客户端先把姓名做一次 URL 编码，表单层还会再编码一次。
        // 这里与参考客户端保持一致（服务端收到的 _userName 是百分号编码后的值）。
        '_userName': Uri.encodeQueryComponent(_userName),
        '_userType': _userType,
        'appId': _appId,
      };

  Future<Map<String, dynamic>> _post(String path, Map<String, String> fields) async {
    if (!hasCookies) throw const ScheduleSessionExpiredException();
    final r = await _send(() => _client.post(
          Uri.parse('$jwBase/$path'),
          headers: const {'Accept': 'application/json'},
          body: <String, String>{...fields, ..._identity},
        ));
    return _decode(r);
  }

  Future<({String year, String term, String week, int totalWeeks})> _currentTerm() async {
    final map = await _post('dict/selectZcList.do', const {'_': ''});
    final data = map['data'];
    final rows = map['rows'];
    if (data is! Map) throw const ScheduleMaintenanceException('未获取到当前教学周，请稍后再试');
    final year = '${data['schoolYear'] ?? ''}';
    final term = '${data['schoolTerm'] ?? ''}';
    final week = '${data['week'] ?? ''}';
    if (year.isEmpty || term.isEmpty || week.isEmpty) {
      throw const ScheduleMaintenanceException('学校尚未发布本学期教学周');
    }
    final total = rows is List ? rows.length : 20;
    return (year: year, term: term, week: week, totalWeeks: total <= 0 ? 20 : total);
  }

  String _semester(String year, String term) {
    final y = int.tryParse(year.substring(0, 4)) ?? DateTime.now().year;
    final t = (int.tryParse(term) ?? 1) == 2 ? 2 : 1;
    return '$y-${y + 1}-$t';
  }

  List<ScheduleSlot> _slots() => const [
        ScheduleSlot(label: '1-2节', sections: [1, 2], timeRange: '08:30-10:05'),
        ScheduleSlot(label: '3-4节', sections: [3, 4], timeRange: '10:25-12:00'),
        ScheduleSlot(label: '5-6节', sections: [5, 6], timeRange: '14:00-15:35'),
        ScheduleSlot(label: '7-8节', sections: [7, 8], timeRange: '15:55-17:30'),
        ScheduleSlot(label: '9-10节', sections: [9, 10], timeRange: '19:00-20:35'),
        ScheduleSlot(label: '11-12节', sections: [11, 12], timeRange: '20:45-22:15'),
      ];

  Future<List<({int day, List<Course> courses})>> _weekCourses(
    String year,
    String term,
    int week, {
    required String userCode,
  }) async {
    final map = await _post('mobile/selectStuSelfTimeTable.do', <String, String>{
      'userCode': userCode,
      'xn': year,
      'xq': term,
      'zc': '$week',
    });
    final rows = map['rows'];
    if (rows is! List) return const [];
    final result = <({int day, List<Course> courses})>[];
    for (final row in rows.whereType<Map>()) {
      final day = int.tryParse('${row['xq'] ?? ''}');
      if (day == null || day < 1 || day > 7) continue;
      final courses = <Course>[];
      final list = row['kcVoList'];
      if (list is List) {
        for (final item in list.whereType<Map>()) {
          final name = '${item['kcmc'] ?? ''}'.trim();
          if (name.isEmpty) continue;
          final start = int.tryParse('${item['ksjc'] ?? ''}');
          final end = int.tryParse('${item['jsjc'] ?? ''}') ?? start;
          if (start == null || end == null || start < 1 || end > 14) continue;
          courses.add(Course(
            name: name,
            day: day,
            sections: [for (var s = start; s <= end; s++) s],
            weeks: [week],
            teacher: '${item['teacherName'] ?? ''}'.trim(),
            room: '${item['jsmc'] ?? ''}'.trim(),
            rawPeriod: '$start-$end',
            flag: '${item['kcbh'] ?? ''}'.trim(),
          ));
        }
      }
      result.add((day: day, courses: courses));
    }
    return result;
  }

  /// 读取当前教学周课表。每次刷新会重新探测当前周，跨周自动跟随学校校历。
  Future<ScheduleData> fetchSchedule() async {
    final info = await _currentTerm();
    final week = int.tryParse(info.week) ?? 1;
    final userCode = _userCode;
    final campus = await _weekCourses(info.year, info.term, week, userCode: userCode);
    final notes = <String>[];
    final merged = <String, Course>{};
    for (final day in campus) {
      for (final c in day.courses) {
        merged['`${c.name}|`${c.day}|`${c.sections.join(',')}|`${c.teacher}|`${c.room}'] = c;
      }
    }
    // 教务接口一次只返回一个教学周；首次同步汇总全学期，离线翻周也有课。
    final total = info.totalWeeks.clamp(1, 30);
    for (var w = 1; w <= total; w++) {
      if (w == week) continue;
      try {
        final days = await _weekCourses(info.year, info.term, w, userCode: userCode);
        for (final day in days) {
          for (final c in day.courses) {
            final key = '`${c.name}|`${c.day}|`${c.sections.join(',')}|`${c.teacher}|`${c.room}';
            final old = merged[key];
            merged[key] = old == null ? c : c.copyWith(weeks: [...old.weeks, w]..sort());
          }
        }
      } catch (_) {
        notes.add('第 `$w 周课表未能读取，可稍后手动刷新重试');
      }
    }
    return ScheduleData(
      semester: _semester(info.year, info.term),
      timeModeId: 'aiit',
      weekdays: ScheduleData.weekdayNames,
      slots: _slots(),
      courses: merged.values.toList(growable: false),
      notes: notes,
      fetchedAt: DateTime.now().toUtc(),
      currentWeekHint: week,
      weekCount: info.totalWeeks,
    );
  }

  /// 查询指定学期某一周；不指定周次时汇总该学期各教学周。
  Future<ScheduleData> fetchTermSchedule(String semester, {int? week}) async {
    final m = RegExp(r'^(\d{4})-(\d{4})-([12])$').firstMatch(semester);
    if (m == null) throw const ScheduleException('学期格式不正确');
    final year = m.group(1)!;
    final term = m.group(3)!;
    final userCode = _userCode;
    final info = await _currentTerm();
    final current = _semester(info.year, info.term) == semester;
    final int? total = current ? info.totalWeeks : null;
    final Map<String, Course> merged = {};
    final List<int> targets = week != null
        ? [week]
        : [for (var w = 1; w <= (total ?? 20); w++) w];
    var latestWeek = targets.last;
    for (final w in targets) {
      latestWeek = w;
      final days = await _weekCourses(year, term, w, userCode: userCode);
      for (final day in days) {
        for (final c in day.courses) {
          final key = '${c.name}|${c.day}|${c.sections.join(',')}|${c.teacher}|${c.room}';
          final old = merged[key];
          if (old == null) {
            merged[key] = c;
          } else {
            merged[key] = c.copyWith(weeks: [...old.weeks, w]..sort());
          }
        }
      }
    }
    return ScheduleData(
      semester: semester,
      timeModeId: 'aiit',
      weekdays: ScheduleData.weekdayNames,
      slots: _slots(),
      courses: merged.values.toList(growable: false),
      notes: week == null && !current ? const ['历史学期按 1–20 周汇总，以教务系统实际周次为准'] : const [],
      fetchedAt: DateTime.now().toUtc(),
      currentWeekHint: current ? int.tryParse(info.week) : null,
      weekCount: week == null ? (total ?? latestWeek) : latestWeek,
    );
  }

  /// 查询成绩单。返回结构复用上游 ExamData 缓存，单条成绩字段见 [Exam.score]。
  Future<ExamData> fetchExams(String semester) async {
    final m = RegExp(r'^(\d{4})-(\d{4})-([12])$').firstMatch(semester);
    if (m == null) throw const ScheduleException('学期格式不正确');
    final map = await _post('mobile/stuExamScore.do', <String, String>{
      'userCode': _userCode,
      'kkxn': '${m.group(1)}-${m.group(2)}',
      'kkxq': m.group(3)!,
    });
    final rows = map['rows'];
    final exams = <Exam>[];
    if (rows is List) {
      for (final item in rows.whereType<Map>()) {
        final name = '${item['kcmc'] ?? ''}'.trim();
        if (name.isEmpty) continue;
        exams.add(Exam(
          type: '${item['kclb'] ?? ''}'.trim(),
          courseName: name,
          courseCode: '${item['kcdm'] ?? ''}'.trim(),
          teacher: '${item['rkjs'] ?? ''}'.trim(),
          note: '${item['kkbm'] ?? ''}'.trim(),
          session: '${item['ksxz'] ?? ''}'.trim(),
          admissionNo: '${item['xf'] ?? ''}'.trim(),
          examTime: '${item['hdjd'] ?? ''}'.trim(),
          score: '${item['cj'] ?? ''}'.trim(),
        ));
      }
    }
    return ExamData(semester: semester, queriedAt: DateTime.now().toUtc(), exams: exams);
  }

  void close() => _client.close();
}
