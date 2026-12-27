import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:anxinclass/data/exam_schedule_api.dart';

String _loginPage({String tip = ''}) =>
    '''
<!doctype html>
<html><body>
<div id="tip">$tip</div>
<form id="loginForm" method="post"
      action="/uaac-server/login?service=https%3A%2F%2Fin.aiit.edu.cn%2Fzhxy-portal%2Fservice-hall%2Fstudent%2Fexam-info.do&amp;from=portal">
  <input type="hidden" name="lt" value="LT-synthetic-token-123">
  <input type="hidden" name="execution" value="e1s1">
  <input id="inputAId" name="username" value="">
  <input id="inputPass" type="password" name="password" value="">
</form>
</body></html>
''';

void main() {
  final now = DateTime.utc(2026, 12, 27, 13, 21, 5);
  const account = 'aiitexample0000';
  const password = 'Abc@2026!';
  const encryptedPassword = '73205483F6FC6227A78224935549E25DD2CA90472E2191EF';

  test('CAS 登录加密密码，带门户 JSESSIONID 读取排考并解析', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/uaac-server/login' && request.method == 'GET') {
        expect(request.url.host, 'in.aiit.edu.cn');
        expect(request.url.queryParameters['service'], ExamScheduleApi.pageUrl);
        return http.Response(
          _loginPage(),
          200,
          headers: {
            'content-type': 'text/html; charset=utf-8',
            'set-cookie': 'JSESSIONID=CAS-SESSION; Path=/uaac-server; HttpOnly',
          },
        );
      }
      if (request.url.path == '/uaac-server/login' &&
          request.method == 'POST') {
        expect(request.headers['referer'], contains('/uaac-server/login'));
        expect(request.headers['cookie'], contains('JSESSIONID=CAS-SESSION'));
        expect(request.url.queryParameters['service'], ExamScheduleApi.pageUrl);
        expect(request.url.queryParameters['from'], 'portal');
        expect(request.bodyFields['lt'], 'LT-synthetic-token-123');
        expect(request.bodyFields['execution'], 'e1s1');
        expect(request.bodyFields['_eventId'], 'submit');
        expect(request.bodyFields['loginType'], 'LOGINNAME');
        expect(request.bodyFields['username'], account);
        expect(request.bodyFields['password'], encryptedPassword);
        return http.Response(
          '',
          302,
          headers: {
            'location': '/zhxy-portal/index.html',
            'set-cookie':
                'JSESSIONID=PORTAL-SESSION; Path=/zhxy-portal; HttpOnly',
          },
        );
      }
      if (request.url.path == '/zhxy-portal/index.html') {
        expect(request.method, 'GET');
        expect(
          request.headers['cookie'],
          contains('JSESSIONID=PORTAL-SESSION'),
        );
        return http.Response('portal', 200);
      }
      if (request.url.path == '/zhxy-portal/portal/selectExamInformation.do') {
        expect(request.method, 'GET');
        expect(
          request.url.queryParameters['_'],
          '${now.millisecondsSinceEpoch}',
        );
        expect(request.headers['cookie'], 'JSESSIONID=PORTAL-SESSION');
        expect(request.headers['x-requested-with'], 'XMLHttpRequest');
        expect(request.headers['referer'], ExamScheduleApi.pageUrl);
        return http.Response(
          jsonEncode({
            'flag': true,
            'data': {'xn': '2026-2027', 'xq': '1'},
            'rows': [
              {
                'kcmc': '数据结构',
                'ksmc': '期末考试',
                'ksrq': '2026-12-29 09:00-11:00',
                'xq': '西校区',
                'ksdd': 'A101',
                'kszwh': '12',
                'bjxx': '软件工程2401班',
              },
              {
                'kcmc': '',
                'ksmc': '',
                'ksrq': '',
                'xq': '',
                'ksdd': '',
                'kszwh': '',
                'bjxx': '',
              },
              {
                'kcmc': '大学英语',
                'ksmc': '口语考试',
                'ksrq': '时间另行通知',
                'xq': '东校区',
                'ksdd': '语音室2',
                'kszwh': '5',
                'bjxx': '',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      fail('未预期的请求：${request.method} ${request.url}');
    });

    final api = ExamScheduleApi(client: client, clock: () => now);
    try {
      final snapshot = await api.loginAndFetch(
        username: account,
        password: password,
      );
      expect(snapshot.schoolYear, '2026-2027');
      expect(snapshot.semester, '1');
      expect(snapshot.termLabel, '2026-2027 第一学期');
      expect(snapshot.fetchedAt, now);
      expect(snapshot.items, hasLength(2));
      final first = snapshot.items.first;
      expect(first.courseName, '数据结构');
      expect(first.examName, '期末考试');
      expect(first.timeRaw, '2026-12-29 09:00-11:00');
      expect(first.campus, '西校区');
      expect(first.room, 'A101');
      expect(first.seatNumber, '12');
      expect(first.classes, '软件工程2401班');
      expect(first.startTime, DateTime.utc(2026, 12, 29, 9));
      expect(first.endTime, DateTime.utc(2026, 12, 29, 11));
      expect(snapshot.items.last.startTime, isNull);
      expect(requests, hasLength(4));
    } finally {
      api.close();
    }
  });

  test('统一身份认证拒绝时给出密码提示且不查询排考', () async {
    var count = 0;
    final client = MockClient((request) async {
      count++;
      if (request.method == 'GET') {
        return http.Response(_loginPage(), 200);
      }
      return http.Response(
        _loginPage(tip: '用户名或密码不正确'),
        200,
        headers: const {'content-type': 'text/html; charset=utf-8'},
      );
    });
    final api = ExamScheduleApi(client: client, clock: () => now);
    try {
      await expectLater(
        api.loginAndFetch(username: account, password: 'wrong-password'),
        throwsA(
          isA<ExamPortalAuthException>().having(
            (e) => e.message,
            'message',
            contains('密码错误'),
          ),
        ),
      );
      expect(count, 2);
    } finally {
      api.close();
    }
  });

  test('门户 flag=false 时不把空数据当成成功', () async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/uaac-server/login') {
        return http.Response(_loginPage(), 200);
      }
      if (request.method == 'POST') {
        return http.Response(
          '',
          302,
          headers: {
            'location': '/zhxy-portal/index.html',
            'set-cookie': 'JSESSIONID=PORTAL-SESSION; Path=/zhxy-portal',
          },
        );
      }
      if (request.url.path.endsWith('selectExamInformation.do')) {
        return http.Response(
          jsonEncode({'flag': false, 'msg': '当前无考试安排'}),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('portal', 200);
    });
    final api = ExamScheduleApi(client: client, clock: () => now);
    try {
      await expectLater(
        api.loginAndFetch(username: account, password: password),
        throwsA(
          isA<ExamScheduleException>().having(
            (e) => e.message,
            'message',
            '当前无考试安排',
          ),
        ),
      );
    } finally {
      api.close();
    }
  });

  test('排考接口返回登录页或非 JSON 时提示会话失效', () async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/uaac-server/login') {
        return http.Response(_loginPage(), 200);
      }
      if (request.method == 'POST') {
        return http.Response(
          '',
          302,
          headers: {
            'location': '/zhxy-portal/index.html',
            'set-cookie': 'JSESSIONID=PORTAL-SESSION; Path=/zhxy-portal',
          },
        );
      }
      if (request.url.path.endsWith('selectExamInformation.do')) {
        return http.Response(_loginPage(), 200);
      }
      return http.Response('portal', 200);
    });
    final api = ExamScheduleApi(client: client, clock: () => now);
    try {
      await expectLater(
        api.loginAndFetch(username: account, password: password),
        throwsA(
          isA<ExamScheduleException>().having(
            (e) => e.message,
            'message',
            contains('会话已失效'),
          ),
        ),
      );
    } finally {
      api.close();
    }
  });
}
