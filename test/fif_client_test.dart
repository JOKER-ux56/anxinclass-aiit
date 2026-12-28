import 'dart:convert';

import 'package:anxinclass/core/storage/settings_store.dart';
import 'package:anxinclass/features/aiclass/data/ai_class_api.dart';
import 'package:anxinclass/features/aiclass/data/fif_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

String _header(http.BaseRequest request, String name) {
  final lower = name.toLowerCase();
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == lower) return entry.value;
  }
  return '';
}

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// 造一个未过期 JWT（FIF 令牌实际就是 JWT），便于验证会话缓存。
String _jwt({String id = '1'}) {
  String part(Map<String, Object> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'exp': 4102444800, 'jti': id})}.sig';
}

Future<SettingsStore> _settingsWithCampusIdentity({
  String userName = '示例同学',
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final credentials = FakeCredentialStore()
    ..account = 'aiitexample0000'
    ..password = 'synthetic'
    ..cookies = jsonEncode({
      'access_token': 'synthetic-access',
      'userCode': 'aiitexample0000',
      'userName': userName,
      'userType': '1',
    });
  return SettingsStore(prefs, credentials);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 1, 8);

  test('平台不下发 SESSION Cookie 时仍可用令牌完成同步', () async {
    final settings = await _settingsWithCampusIdentity();
    final token = _jwt();
    var mappingCount = 0;
    var termCount = 0;
    var courseCount = 0;

    final client = MockClient((request) async {
      final host = request.url.host;
      final path = request.url.path;
      if (host == 'aiitpass.fifedu.com' &&
          path == '/iplat-pass-aiit/h5/login') {
        return http.Response(
          '',
          302,
          headers: {
            'location':
                'https://sttp.fifedu.com/studycenter-nh5/?token=${Uri.encodeQueryComponent(token)}&app=axx',
          },
        );
      }
      if (host == 'sttp.fifedu.com' && path == '/studycenter-nh5/') {
        expect(request.url.queryParameters['token'], token);
        return http.Response(
          '<html>ok</html>',
          200,
          headers: {
            'set-cookie': 'JSESSIONID=syn-platform-session; Path=/; HttpOnly',
          },
        );
      }
      expect(host, 'sttp.fifedu.com', reason: 'unexpected ${request.url}');
      expect(_header(request, 'authorization'), 'Basic $token');
      expect(_header(request, 'visit-type'), 'mobile');
      expect(
        _header(request, 'cookie'),
        contains('JSESSIONID=syn-platform-session'),
      );
      if (path == FifEndpoints.mappingPath) {
        mappingCount++;
        return _json({
          'code': 200,
          'data': {'id': 'user-1', 'userName': '示例同学', 'schoolId': 'school-1'},
        });
      }
      if (path == FifEndpoints.termListPath) {
        termCount++;
        return _json({
          'status': 'success',
          'data': {
            'dataList': [
              {'year': '2026', 'num': '1', 'selected': '1'},
            ],
          },
        });
      }
      if (path == FifEndpoints.courseListPath) {
        courseCount++;
        return _json({
          'status': 'success',
          'data': {'dataList': <Object>[]},
        });
      }
      return http.Response('unexpected ${request.method} ${request.url}', 404);
    });

    final api = FifClient(settings: settings, client: client, now: () => now);
    try {
      expect(await api.fetchNotices(), isEmpty);
      expect(mappingCount, 1);
      expect(termCount, 1);
      expect(courseCount, 1);
    } finally {
      api.close();
    }
  });

  test('走真实 FIF 会话、当前学期课程、作业列表与两步详情换取', () async {
    final settings = await _settingsWithCampusIdentity();
    final token = _jwt();
    const jtzy = 'jtzy+token/1=';
    final progress = <int>[];
    var ssoCount = 0;
    var mappingCount = 0;
    var termCount = 0;
    var courseCount = 0;
    var homeworkCount = 0;
    var detailEntryCount = 0;
    var detailCount = 0;
    var sessionHops = 0;

    final client = MockClient((request) async {
      final host = request.url.host;
      final path = request.url.path;

      if (host == 'aiitpass.fifedu.com' &&
          path == '/iplat-pass-aiit/h5/login') {
        ssoCount++;
        final query = request.url.queryParameters;
        expect(query['access_token'], 'synthetic-access');
        expect(query['_userCode'], 'aiitexample0000');
        expect(query['code'], 'aiitexample0000');
        expect(query['userCode'], 'aiitexample0000');
        expect(query['_userName'], '示例同学');
        expect(query['_userType'], '1');
        expect(query['appId'], FifEndpoints.aiktAppId);
        expect(query['returnFromIscToAppFunc'], 'ReturnDefault');
        return http.Response(
          '',
          302,
          headers: {
            'location':
                'https://sttp.fifedu.com/studycenter-nh5/?token=${Uri.encodeQueryComponent(token)}&app=axx&redirect_uri=null',
          },
        );
      }

      if (host == 'sttp.fifedu.com' &&
          path.startsWith(FifEndpoints.sessionPath)) {
        sessionHops++;
        if (path == '/studycenter-nh5/') {
          expect(request.url.queryParameters['token'], token);
          expect(request.url.queryParameters['app'], 'axx');
          expect(_header(request, 'cookie'), isEmpty);
          return http.Response(
            '',
            302,
            headers: {
              'location': '/studycenter-nh5/index?from=sso',
              'set-cookie': 'SESSION=syn-cookie-1; Path=/; HttpOnly',
            },
          );
        }
        expect(path, '/studycenter-nh5/index');
        expect(_header(request, 'cookie'), contains('SESSION=syn-cookie-1'));
        return http.Response('<html>ok</html>', 200);
      }

      if (host == 'sttp.fifedu.com' && path == FifEndpoints.mappingPath) {
        expect(request.method, 'POST');
        expect(_header(request, 'authorization'), 'Basic $token');
        expect(_header(request, 'visit-type'), 'mobile');
        expect(_header(request, 'cookie'), contains('SESSION=syn-cookie-1'));
        mappingCount++;
        return _json({
          'code': 200,
          'data': {'id': 'user-1', 'userName': '示例同学', 'schoolId': 'school-1'},
        });
      }

      if (host == 'sttp.fifedu.com' && path == FifEndpoints.termListPath) {
        expect(request.method, 'POST');
        expect(_header(request, 'authorization'), 'Basic $token');
        expect(_header(request, 'visit-type'), 'mobile');
        expect(_header(request, 'cookie'), contains('SESSION=syn-cookie-1'));
        termCount++;
        return _json({
          'status': 'success',
          'data': {
            'dataList': [
              {'year': '2025', 'num': '2', 'selected': '0'},
              {'year': '2026', 'num': '1', 'selected': '1'},
            ],
          },
        });
      }

      if (host == 'sttp.fifedu.com' && path == FifEndpoints.courseListPath) {
        expect(request.method, 'POST');
        expect(_header(request, 'authorization'), 'Basic $token');
        final form = Uri.splitQueryString(request.body);
        expect(form['termYear'], '2026');
        expect(form['term'], '1');
        courseCount++;
        return _json({
          'status': 'success',
          'data': {
            'dataList': [
              {
                'courseId': 'c1',
                'teachClassId': 't1',
                'courseName': '<b>高等数学</b>',
              },
              {'courseId': 'c1', 'teachClassId': 't1', 'courseName': '重复课程应去重'},
              {'courseId': 'c2', 'classId': 't2', 'courseName': '大学英语'},
              {'courseId': '', 'teachClassId': 't3', 'courseName': '无课程号'},
              {'courseId': 'c4', 'teachClassId': '', 'courseName': '无班级号'},
            ],
          },
        });
      }

      if (host == 'sttp.fifedu.com' && path == FifEndpoints.homeworkListPath) {
        expect(request.method, 'GET');
        expect(_header(request, 'authorization'), 'Basic $token');
        expect(_header(request, 'visit-type'), 'mobile');
        expect(_header(request, 'cookie'), contains('SESSION=syn-cookie-1'));
        final query = request.url.queryParameters;
        expect(query['isAll'], '0');
        expect(query['page'], '1');
        expect(query['size'], '1000');
        expect(query['type'], '1');
        expect(query['appKey'], 'aikt');
        expect(query['userName'], '示例同学');
        homeworkCount++;
        if (query['courseId'] == 'c1' && query['teachClassId'] == 't1') {
          return _json({
            'code': 200,
            'data': {
              'dataList': [
                {
                  'dayTime': '2026-12-01',
                  'fileList': [
                    {
                      'id': 'hw-1',
                      'jobTitle': '<b>第一次作业</b>',
                      'typeName': '课后作业',
                      'endTime': '2026-12-20 23:59:00',
                      'startTime': '2026-12-01 08:00:00',
                      'jobState': '1',
                    },
                    {
                      'id': 'hw-2',
                      'jobTitle': '实验报告',
                      'typeName': '实验作业',
                      'endTime': '2026-12-25 18:00:00',
                      'startTime': '2026-12-01 09:00:00',
                    },
                  ],
                },
              ],
            },
          });
        }
        expect(query['courseId'], 'c2');
        expect(query['teachClassId'], 't2');
        return _json({
          'code': 200,
          'data': {
            'dataList': [
              {
                'fileList': [
                  {
                    'id': 'hw-1',
                    'jobTitle': '英语听力',
                    'typeName': '在线作业',
                    'endTime': '2026-12-22 20:00:00',
                    'startTime': '2026-12-02 09:00:00',
                  },
                ],
              },
            ],
          },
        });
      }

      if (host == 'sttp.fifedu.com' && path == FifEndpoints.homeworkUrlPath) {
        expect(request.method, 'GET');
        expect(_header(request, 'authorization'), 'Basic $token');
        expect(_header(request, 'cookie'), contains('SESSION=syn-cookie-1'));
        final query = request.url.queryParameters;
        expect(query['userName'], '示例同学');
        expect(query['appId'], 'akt');
        expect(query['classId'], 't1');
        expect(query['applyType'], '1');
        expect(query['cwId'], 'hw-1');
        detailEntryCount++;
        return _json({
          'status': 200,
          'message': 'success',
          'data':
              'https://izuoye.fifedu.com/course/studentHomework/detail?jtzy=${Uri.encodeQueryComponent(jtzy)}&schoolId=school-1&userId=user-1&cwId=tea-cw-1&uid=uid-1',
        });
      }

      if (host == 'izuoye.fifedu.com' &&
          path == FifEndpoints.homeworkDetailPath) {
        expect(request.method, 'POST');
        expect(_header(request, 'jtzy'), jtzy);
        expect(_header(request, 'authorization'), isEmpty);
        final form = Uri.splitQueryString(request.body);
        expect(form['schoolId'], 'school-1');
        expect(form['userId'], 'user-1');
        expect(form['teaCwId'], 'tea-cw-1');
        expect(form['uid'], 'uid-1');
        expect(form['classId'], 't1');
        expect(form['studentId'], 'user-1');
        detailCount++;
        return _json({
          'code': 200,
          'message': 'success',
          'data': {
            'teaCwId': 'tea-cw-1',
            'cwTitle': '第一次作业',
            'teaCwContent': '<p>请完成 <b>实验报告</b> 并上传。</p><p>截止时间：2026年12月30日 18:00</p><img src="/static/a.png"><img src="https://cdn.example.com/b.png">',
            'showContent': '<p>不应覆盖 teaCwContent</p>',
            'cwStartTimeFormat': '2026-12-01 08:00:00',
            'cwDeadlineFormat': '2026年12月30日 18:00',
            'creatorUserName': '示例老师',
          },
        });
      }

      return http.Response('unexpected ${request.method} ${request.url}', 404);
    });

    final api = FifClient(settings: settings, client: client, now: () => now);
    try {
      final notices = await api.fetchNotices(onProgress: progress.add);

      expect(ssoCount, 1);
      expect(sessionHops, 2);
      expect(mappingCount, 1);
      expect(termCount, 1);
      expect(courseCount, 1);
      expect(homeworkCount, 2);
      expect(progress, [2, 3]);
      expect(notices, hasLength(3));

      final first = notices[0];
      expect(first.uid, 'fif:c1:t1:hw-1');
      expect(first.id, 'hw-1');
      expect(first.title, '第一次作业');
      expect(first.summary, '课后作业');
      expect(first.content, isEmpty);
      expect(first.sourceName, '高等数学');
      expect(first.teachClassId, 't1');
      expect(first.isHomework, isTrue);
      expect(first.detailLoaded, isFalse);
      expect(first.locallySeen, isFalse);
      expect(first.publishedAt, DateTime(2026, 12, 1, 8));
      expect(first.dueAt, DateTime(2026, 12, 20, 23, 59));

      expect(notices[1].uid, 'fif:c1:t1:hw-2');
      expect(notices[1].title, '实验报告');
      expect(notices[1].summary, '实验作业');
      expect(notices[1].dueAt, DateTime(2026, 12, 25, 18));

      final english = notices[2];
      expect(english.uid, 'fif:c2:t2:hw-1');
      expect(english.id, 'hw-1');
      expect(english.title, '英语听力');
      expect(english.sourceName, '大学英语');
      expect(english.teachClassId, 't2');
      expect(english.publishedAt, DateTime(2026, 12, 2, 9));

      final detail = await api.fetchDetail(first);
      expect(detailEntryCount, 1);
      expect(detailCount, 1);
      expect(detail.uid, first.uid);
      expect(detail.id, 'hw-1');
      expect(detail.title, '第一次作业');
      expect(detail.summary, '课后作业');
      expect(detail.sourceName, '高等数学');
      expect(detail.teachClassId, 't1');
      expect(detail.content, contains('请完成 实验报告 并上传。'));
      expect(detail.content, contains('截止时间：2026年12月30日 18:00'));
      expect(detail.images, [
        'https://www.fifedu.com/static/a.png',
        'https://cdn.example.com/b.png',
      ]);
      expect(detail.publishedAt, DateTime(2026, 12, 1, 8));
      expect(detail.dueAt, DateTime(2026, 12, 30, 18));
      expect(detail.detailLoaded, isTrue);
      expect(detail.isHomework, isTrue);
      expect(detail.locallySeen, isFalse);
    } finally {
      api.close();
    }
  });

  test('业务接口 401 时重新走统一身份与映射，随后重试整次同步', () async {
    final settings = await _settingsWithCampusIdentity();
    final token1 = _jwt(id: '1');
    final token2 = _jwt(id: '2');
    var ssoCount = 0;
    var mappingCount = 0;
    var termCount = 0;
    var homeworkCount = 0;
    var failFirstHomework = true;
    final homeworkAuth = <String>[];

    final client = MockClient((request) async {
      final host = request.url.host;
      final path = request.url.path;
      if (host == 'aiitpass.fifedu.com') {
        ssoCount++;
        final token = ssoCount == 1 ? token1 : token2;
        return http.Response(
          '',
          302,
          headers: {
            'location':
                'https://sttp.fifedu.com/studycenter-nh5/?token=${Uri.encodeQueryComponent(token)}&app=axx',
          },
        );
      }
      if (host == 'sttp.fifedu.com' &&
          path.startsWith(FifEndpoints.sessionPath)) {
        return http.Response(
          'ok',
          200,
          headers: {'set-cookie': 'SESSION=syn-cookie-$ssoCount; Path=/'},
        );
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.mappingPath) {
        mappingCount++;
        return _json({
          'code': 200,
          'data': {'id': 'user-1', 'userName': '示例同学', 'schoolId': 'school-1'},
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.termListPath) {
        termCount++;
        return _json({
          'status': 'success',
          'data': {
            'dataList': [
              {'year': '2026', 'num': '1', 'selected': '1'},
            ],
          },
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.courseListPath) {
        return _json({
          'code': 200,
          'data': {
            'dataList': [
              {'courseId': 'c1', 'teachClassId': 't1', 'courseName': '高等数学'},
            ],
          },
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.homeworkListPath) {
        homeworkCount++;
        final auth = _header(request, 'authorization');
        homeworkAuth.add(auth);
        if (failFirstHomework && auth == 'Basic $token1') {
          failFirstHomework = false;
          return http.Response('unauthorized', 401);
        }
        expect(auth, 'Basic $token2');
        return _json({
          'code': 200,
          'data': {
            'dataList': [
              {
                'fileList': [
                  {
                    'id': 'hw-9',
                    'jobTitle': '重试后拿到的作业',
                    'typeName': '课后作业',
                    'endTime': '2026-12-31 23:59:00',
                    'startTime': '2026-12-01 08:00:00',
                  },
                ],
              },
            ],
          },
        });
      }
      return http.Response('unexpected ${request.url}', 404);
    });

    final api = FifClient(settings: settings, client: client, now: () => now);
    try {
      final first = await api.fetchNotices();
      expect(first.single.title, '重试后拿到的作业');
      expect(ssoCount, 2);
      expect(mappingCount, 2);
      expect(termCount, 2);
      expect(homeworkCount, 2);
      expect(homeworkAuth, ['Basic $token1', 'Basic $token2']);

      // 新令牌仍未过期：再次同步不重新换取 SSO。
      final second = await api.fetchNotices();
      expect(second.single.title, '重试后拿到的作业');
      expect(ssoCount, 2);
      expect(mappingCount, 2);
      expect(termCount, 3);
      expect(homeworkCount, 3);
    } finally {
      api.close();
    }
  });

  test('HTTP 200 但信封提示鉴权失效时也会换新会话', () async {
    final settings = await _settingsWithCampusIdentity();
    final token1 = _jwt(id: '1');
    final token2 = _jwt(id: '2');
    var ssoCount = 0;
    var termCount = 0;

    final client = MockClient((request) async {
      final host = request.url.host;
      final path = request.url.path;
      if (host == 'aiitpass.fifedu.com') {
        ssoCount++;
        final token = ssoCount == 1 ? token1 : token2;
        return http.Response(
          '',
          302,
          headers: {
            'location':
                'https://sttp.fifedu.com/studycenter-nh5/?token=${Uri.encodeQueryComponent(token)}&app=axx',
          },
        );
      }
      if (host == 'sttp.fifedu.com' &&
          path.startsWith(FifEndpoints.sessionPath)) {
        return http.Response(
          'ok',
          200,
          headers: {'set-cookie': 'SESSION=syn-cookie-$ssoCount; Path=/'},
        );
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.mappingPath) {
        return _json({
          'code': 200,
          'data': {'id': 'user-1', 'userName': '示例同学', 'schoolId': 'school-1'},
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.termListPath) {
        termCount++;
        if (termCount == 1) {
          return _json({'status': 'error', 'message': 'Token为空，鉴权失败'});
        }
        expect(_header(request, 'authorization'), 'Basic $token2');
        return _json({
          'status': 'success',
          'data': {
            'dataList': [
              {'year': '2026', 'num': '1', 'selected': '1'},
            ],
          },
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.courseListPath) {
        return _json({
          'status': 'success',
          'data': {'dataList': []},
        });
      }
      return http.Response('unexpected ${request.url}', 404);
    });

    final api = FifClient(settings: settings, client: client, now: () => now);
    try {
      final progress = <int>[];
      final notices = await api.fetchNotices(onProgress: progress.add);
      expect(notices, isEmpty);
      expect(progress, [0]);
      expect(ssoCount, 2);
      expect(termCount, 2);
    } finally {
      api.close();
    }
  });

  test('映射接口连续失败三次时用教务姓名降级，不阻塞学期与课程同步', () async {
    final settings = await _settingsWithCampusIdentity();
    final token = _jwt();
    var mappingCount = 0;
    var termCount = 0;
    var courseCount = 0;

    final client = MockClient((request) async {
      final host = request.url.host;
      final path = request.url.path;
      if (host == 'aiitpass.fifedu.com') {
        return http.Response(
          '',
          302,
          headers: {
            'location':
                'https://sttp.fifedu.com/studycenter-nh5/?token=${Uri.encodeQueryComponent(token)}&app=axx',
          },
        );
      }
      if (host == 'sttp.fifedu.com' &&
          path.startsWith(FifEndpoints.sessionPath)) {
        return http.Response(
          'ok',
          200,
          headers: {'set-cookie': 'SESSION=syn-cookie-1; Path=/'},
        );
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.mappingPath) {
        mappingCount++;
        return _json({'code': 500, 'msg': '映射服务繁忙'});
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.termListPath) {
        termCount++;
        return _json({
          'status': 'success',
          'data': {
            'dataList': [
              {'year': '2026', 'num': '1', 'selected': '1'},
            ],
          },
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.courseListPath) {
        courseCount++;
        return _json({
          'code': 200,
          'data': {
            'dataList': [
              {'courseId': 'c1', 'teachClassId': 't1', 'courseName': '高等数学'},
            ],
          },
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.homeworkListPath) {
        expect(request.url.queryParameters['userName'], '示例同学');
        return _json({
          'code': 200,
          'data': {'dataList': []},
        });
      }
      return http.Response('unexpected ${request.url}', 404);
    });

    final api = FifClient(
      settings: settings,
      client: client,
      now: () => now,
      mappingRetryDelay: Duration.zero,
    );
    try {
      final progress = <int>[];
      final notices = await api.fetchNotices(onProgress: progress.add);
      expect(notices, isEmpty);
      expect(progress, [0]);
      expect(mappingCount, 3);
      expect(termCount, 1);
      expect(courseCount, 1);
    } finally {
      api.close();
    }
  });

  test('业务信封返回系统繁忙时抛出服务错误，不复用鉴权错误类型', () async {
    final settings = await _settingsWithCampusIdentity();
    final token = _jwt();
    var ssoCount = 0;
    var termCount = 0;

    final client = MockClient((request) async {
      final host = request.url.host;
      final path = request.url.path;
      if (host == 'aiitpass.fifedu.com') {
        ssoCount++;
        return http.Response(
          '',
          302,
          headers: {
            'location':
                'https://sttp.fifedu.com/studycenter-nh5/?token=${Uri.encodeQueryComponent(token)}&app=axx',
          },
        );
      }
      if (host == 'sttp.fifedu.com' &&
          path.startsWith(FifEndpoints.sessionPath)) {
        return http.Response(
          'ok',
          200,
          headers: {'set-cookie': 'SESSION=syn-cookie-1; Path=/'},
        );
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.mappingPath) {
        return _json({
          'code': 200,
          'data': {'id': 'user-1', 'userName': '示例同学', 'schoolId': 'school-1'},
        });
      }
      if (host == 'sttp.fifedu.com' && path == FifEndpoints.termListPath) {
        termCount++;
        return _json({'code': 500, 'msg': '系统繁忙'});
      }
      return http.Response('unexpected ${request.url}', 404);
    });

    final api = FifClient(settings: settings, client: client, now: () => now);
    try {
      await expectLater(
        api.fetchNotices(),
        throwsA(
          isA<AiClassServiceException>()
              .having((error) => error.message, 'message', '系统繁忙')
              .having((error) => error.code, 'code', 500),
        ),
      );
      expect(ssoCount, 1);
      expect(termCount, 1);
    } finally {
      api.close();
    }
  });
}
