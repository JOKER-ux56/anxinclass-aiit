import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:anxinclass/data/schedule_api.dart';

void main() {
  test('AIIT 登录读取下划线 token，并按教学周合并课表', () async {
    const accessToken = '0123456789abcdef0123456789abcdef0123';
    const refreshToken = 'fedcba9876543210fedcba9876543210fedc';
    final requests = <http.Request>[];

    final client = MockClient((request) async {
      requests.add(request);
      final path = request.url.path;

      if (path.endsWith('/zhxy-information/mobile/getToken.do')) {
        expect(request.method, 'POST');
        expect(request.url.host, 'in.aiit.edu.cn');
        expect(request.bodyFields['userCode'], 'aiitexample0000');
        final encrypted = request.bodyFields['password']!;
        expect(encrypted, isNot('synthetic-pass'));
        expect(base64Decode(encrypted).length, 128);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'flag': true,
            'rows': <dynamic>[],
            'data': <String, dynamic>{
              'token': <String, dynamic>{
                'access_token': accessToken,
                'refresh_token': refreshToken,
                'userCode': 'aiitexample0000',
                'userName': '张三',
                'userType': '1',
              },
            },
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }

      expect(path.startsWith('/zhxy-csh/'), isTrue,
          reason: '教务请求必须走 /zhxy-csh 前缀，而不是登录页用的 /zhxy-information');
      expect(request.bodyFields['access_token'], accessToken);
      expect(request.bodyFields['_userCode'], 'aiitexample0000');
      expect(request.bodyFields['userId'], 'aiitexample0000');
      expect(request.bodyFields['_userType'], '1');
      expect(request.bodyFields['appId'], '11111111111111111111111111111111');
      expect(request.bodyFields['_userName'], '%E5%BC%A0%E4%B8%89');

      if (path.endsWith('/dict/selectZcList.do')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'flag': true,
            'data': <String, dynamic>{
              'schoolYear': '2026',
              'schoolTerm': '1',
              'week': '2',
            },
            'rows': <dynamic>[
              <String, dynamic>{'zc': '1', 'zcName': '第一周'},
              <String, dynamic>{'zc': '2', 'zcName': '第二周'},
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }

      if (path.endsWith('/mobile/selectStuSelfTimeTable.do')) {
        expect(request.bodyFields['xn'], '2026');
        expect(request.bodyFields['xq'], '1');
        expect(request.bodyFields['userCode'], 'aiitexample0000');
        final week = request.bodyFields['zc'];
        expect(<String>['1', '2'], contains(week));
        return http.Response(
          jsonEncode(<String, dynamic>{
            'flag': true,
            'rows': <dynamic>[
              <String, dynamic>{
                'xq': '1',
                'rq': '09/07',
                'kcVoList': <dynamic>[
                  <String, dynamic>{
                    'kcmc': '高等数学',
                    'ksjc': '1',
                    'jsjc': '2',
                    'jsmc': 'A101',
                    'teacherName': '示例教师',
                    'kcbh': 'MATH101',
                  },
                ],
              },
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }

      return http.Response('unexpected request: $path', 404);
    });

    final api = ScheduleApi(client: client);
    await api.login(
      username: ' aiitexample0000 ',
      password: 'synthetic-pass',
    );
    expect(api.hasCookies, isTrue);

    final saved = jsonDecode(api.exportCookiesJson()) as Map<String, dynamic>;
    expect(saved['accessToken'], accessToken);
    expect(saved['refreshToken'], refreshToken);
    expect(saved['userCode'], 'aiitexample0000');
    expect(saved['userName'], '张三');

    final data = await api.fetchSchedule();
    expect(data.currentWeekHint, 2);
    expect(data.weekCount, 2);
    expect(data.semester, '2026-2027-1');
    expect(data.notes, isEmpty);
    expect(data.courses, hasLength(1));
    final course = data.courses.single;
    expect(course.name, '高等数学');
    expect(course.teacher, '示例教师');
    expect(course.room, 'A101');
    expect(course.day, 1);
    expect(course.sections, <int>[1, 2]);
    expect(course.weeks, <int>[1, 2]);
    expect(requests, hasLength(4));

    // 冷启动不会重新登录：导入持久化 token 后直接携带 access_token 调教务。
    final restored = ScheduleApi(client: client);
    restored.importCookiesJson(api.exportCookiesJson());
    expect(restored.hasCookies, isTrue);
    final restoredData = await restored.fetchSchedule();
    expect(restoredData.courses, hasLength(1));
    expect(restoredData.courses.single.weeks, <int>[1, 2]);
    expect(requests, hasLength(7));
  });
}
