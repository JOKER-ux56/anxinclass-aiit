import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anxinclass/core/update/apk_installer.dart';
import 'package:anxinclass/core/update/update_settings.dart';
import 'package:anxinclass/core/update/update_source.dart';
import 'package:anxinclass/features/update/update_dialog.dart';
import 'package:anxinclass/features/update/update_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:anxinclass/data/update_service.dart';

Map<String, dynamic> _payload({
  int code = 12,
  String versionName = '1.0.2',
  String notes = 'Automated build',
}) => {
  'versionName': versionName,
  'versionCode': code,
  'apk': 'newclass.apk',
  'sha256': 'a' * 64,
  'size': 84 * 1024 * 1024,
  'publishedAt': '2026-11-25T11:00:00Z',
  'notes': notes,
};

Future<void> _showTask(
  WidgetTester tester,
  Map<String, dynamic> task,
  Future<Object?> Function(MethodCall) handler,
) async {
  SharedPreferences.setMockInitialValues({
    'update.repository': 'example/anxinclass',
  });
  const channel = MethodChannel('newclass/native');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  await tester.pumpWidget(const MaterialApp(home: Scaffold()));
  final download = UpdateDownload.fromMap(task);
  showUpdateDialog(
    tester.element(find.byType(Scaffold)),
    download.info,
    download: download,
  );
  await tester.pumpAndSettle();
}

Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
}

void main() {
  test('parses update metadata and builds proxy URLs', () {
    final info = UpdateInfo.fromJson(_payload());
    expect(info.versionName, '1.0.2');
    expect(info.versionCode, 12);
    expect(info.apk, 'newclass.apk');
    expect(info.sizeMb, closeTo(84, 0.01));
    expect(
      info.downloadUrl,
      'https://v4.gh-proxy.org/https://github.com/adnogpu/newclass/releases/download/latest/newclass.apk',
    );
    expect(UpdateRoute.cdn.asset(info.apk).host, 'cdn.gh-proxy.org');
  });

  test('rejects unsafe or incomplete metadata', () {
    expect(
      () => UpdateInfo.fromJson({..._payload(), 'apk': '../evil.apk'}),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => UpdateInfo.fromJson({..._payload(), 'sha256': 'abc'}),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => UpdateInfo.fromJson({..._payload(), 'versionCode': 0}),
      throwsA(isA<UpdateException>()),
    );
  });

  test('compares version codes', () {
    expect(UpdateService.isNewer(12, 3), isTrue);
    expect(UpdateService.isNewer(3, 3), isFalse);
    expect(UpdateService.isNewer(2, 3), isFalse);
  });

  test('compares dotted version names', () {
    expect(UpdateService.compareVersionNames('1.1.2', '1.1.1'), greaterThan(0));
    expect(UpdateService.compareVersionNames('1.1', '1.1.0'), 0);
    expect(
      UpdateService.compareVersionNames('1.10.0', '1.9.9'),
      greaterThan(0),
    );
    expect(
      UpdateService.compareVersionNames('v1.0.2', '1.0.1'),
      greaterThan(0),
    );
  });

  test('combines every release between installed and latest versions', () {
    final info = UpdateInfo.fromJson({
      ..._payload(code: 30, versionName: '1.1.2', notes: 'latest fix'),
      'history': [
        {'versionName': '1.1.2', 'notes': 'latest fix'},
        {'versionName': '1.1.1', 'notes': 'middle fix'},
        {'versionName': '1.1.0', 'notes': 'old feature'},
        {'versionName': '1.0.13', 'notes': 'already installed'},
      ],
    });

    final upgrade = info.forUpgradeFrom('1.1.0');
    expect(upgrade.notes, contains('## 1.1.2'));
    expect(upgrade.notes, contains('latest fix'));
    expect(upgrade.notes, contains('## 1.1.1'));
    expect(upgrade.notes, contains('middle fix'));
    expect(upgrade.notes, isNot(contains('old feature')));
    expect(upgrade.notes, isNot(contains('already installed')));
    expect(upgrade.publishedAt, DateTime.utc(2026, 11, 25, 11));
  });

  test('keeps latest notes unchanged for a single-version upgrade', () {
    final info = UpdateInfo.fromJson({
      ..._payload(code: 30, versionName: '1.1.2', notes: 'latest fix'),
      'history': [
        {'versionName': '1.1.2', 'notes': 'latest fix'},
        {'versionName': '1.1.1', 'notes': 'middle fix'},
      ],
    });

    final upgrade = info.forUpgradeFrom('1.1.1');
    expect(upgrade.notes, 'latest fix');
    expect(upgrade.notes, isNot(contains('## 1.1.2')));
  });

  test('keeps latest notes when the installed version is unknown', () {
    final info = UpdateInfo.fromJson({
      ..._payload(versionName: '1.1.2'),
      'history': [
        {'versionName': '1.1.1', 'notes': 'middle fix'},
      ],
    });
    expect(info.forUpgradeFrom('').notes, 'Automated build');
  });

  test('falls back to top-level notes when history is unavailable', () {
    final info = UpdateInfo.fromJson(
      _payload(versionName: '1.1.2', notes: 'fallback notes'),
    );
    expect(info.forUpgradeFrom('1.0.13').notes, 'fallback notes');
  });

  test('fetches version.json through gh-proxy first', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'v4.gh-proxy.org');
      return http.Response(
        jsonEncode(_payload()),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final service = UpdateService(client: client);
    final info = await service.fetchLatest();
    expect(info.versionCode, 12);
    service.close();
  });

  const hosts = [
    'v4.gh-proxy.org',
    'gh-proxy.org',
    'v6.gh-proxy.org',
    'cdn.gh-proxy.org',
  ];

  test('metadata and package use exactly four routes in order', () async {
    final calls = <String>[];
    final service = UpdateService(
      client: MockClient((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.url.scheme, 'https');
        expect(
          request.url.path,
          '/https://github.com/adnogpu/newclass/releases/download/latest/version.json',
        );
        calls.add(request.url.host);
        return switch (calls.length) {
          1 => http.Response('down', 502),
          2 => http.Response('<html>', 200),
          3 => http.Response(jsonEncode(_payload(code: 3)), 200),
          _ => http.Response(jsonEncode(_payload(code: 13)), 200),
        };
      }),
    );
    addTearDown(service.close);
    expect((await service.fetchLatest(minimumCode: 12)).versionCode, 13);
    expect(calls, hosts);
    expect(
      UpdateRoute.automatic.candidates.map((e) => e.asset('newclass.apk').host),
      hosts,
    );
  });

  test('untrusted redirects fail closed and manual mode stays on its selected host', () async {
    final calls = <String>[];
    final service = UpdateService(
      client: MockClient((request) async {
        calls.add(request.url.host);
        return http.Response(
          'redirect',
          302,
          headers: {'location': 'https://example.invalid/version.json'},
        );
      }),
    );
    addTearDown(service.close);
    await expectLater(service.fetchLatest(), throwsA(isA<UpdateException>()));
    expect(calls, hosts);
    calls.clear();
    await expectLater(
      service.fetchLatest(route: UpdateRoute.ipv6),
      throwsA(isA<UpdateException>()),
    );
    expect(calls, ['v6.gh-proxy.org']);
  });

  test(
    'stale versions, mixed metadata and invalid sizes are rejected',
    () async {
      for (final value in [null, 0, -5, 4.3, 1 << 40]) {
        expect(
          () => UpdateInfo.fromJson({..._payload(), 'size': value}),
          throwsA(isA<UpdateException>()),
        );
      }
      final cached = UpdateInfo.fromJson(_payload());
      var calls = 0;
      final service = UpdateService(
        client: MockClient((request) async {
          calls++;
          return http.Response(
            jsonEncode(switch (calls) {
              1 => _payload(code: 11),
              2 => {..._payload(), 'size': 3456},
              3 => {..._payload(), 'sha256': 'b' * 64},
              _ => _payload(code: 14),
            }),
            200,
          );
        }),
      );
      addTearDown(service.close);
      expect((await service.fetchLatest(cached: cached)).versionCode, 14);
      expect(calls, 4);
    },
  );

  test('full history survives cache and differential view', () {
    final info = UpdateInfo.fromJson({
      ..._payload(),
      'history': [
        {'versionName': '1.0.1', 'notes': 'prior'},
        {'versionName': '1.0.0', 'notes': 'original'},
        {'versionName': '1.0.1', 'notes': 'duplicate'},
      ],
    });
    final view = UpdateInfo.fromJson(info.toJson()).forUpgradeFrom('1.0.0');
    expect(view.notes, isNot(contains('original')));
    expect(view.fullHistory, contains('original'));
    expect(view.fullHistory, isNot(contains('duplicate')));
    expect('Automated build'.allMatches(view.fullHistory), hasLength(1));
  });

  test(
    'skip is per build, automatic and route choices persist separately',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await UpdateSettings.load();
      expect(settings.shouldPrompt(12), isTrue);
      await settings.skip(12);
      await settings.select(UpdateRoute.cdn);
      expect(settings.shouldPrompt(12), isFalse);
      expect(settings.shouldPrompt(13), isTrue);
      await settings.setAutomatic(false);
      final restored = await UpdateSettings.load();
      expect(restored.shouldPrompt(13), isFalse);
      expect(restored.route, UpdateRoute.cdn);
      await restored.skip(null);
      await restored.setAutomatic(true);
      expect(restored.shouldPrompt(12), isTrue);
    },
  );

  test('restored task computes progress and time from native snapshot', () {
    final task = UpdateDownload.fromMap({
      ..._payload(),
      'state': 'downloading',
      'received': 42 << 20,
      'speed': 2 << 20,
    });
    expect(task.active, isTrue);
    expect(task.progress, .5);
    expect(task.remainingSeconds, 21);
  });

  testWidgets(
    'background, resume, cancel and retry retain the selected route',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'update.route': 'v6.gh-proxy.org',
        'update.repository': 'example/anxinclass',
        'update.release': jsonEncode(_payload()),
      });
      const channel = MethodChannel('newclass/native');
      var state = 'downloading';
      var starts = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        switch (call.method) {
          case 'appVersion':
            return {'code': 10, 'name': '1.0.0'};
          case 'updateStatus':
            return {
              ..._payload(),
              'host': 'v6.gh-proxy.org',
              'state': state,
              'received': 42 << 20,
              'speed': 2 << 20,
            };
          case 'cancelUpdate':
            state = 'cancelled';
            return null;
          case 'startUpdate':
            starts++;
            expect(
              call.arguments['url'],
              'https://github.com/example/anxinclass/releases/latest/download/newclass.apk',
            );
            expect(call.arguments.containsKey('route'), isFalse);
            expect(call.arguments['sha256'], 'a' * 64);
            state = 'queued';
            return null;
          default:
            fail('Unexpected ${call.method}');
        }
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: UpdatePreferences())),
      );
      await tester.pumpAndSettle();
      Future<void> open() =>
          openUpdateCenter(tester.element(find.byType(UpdatePreferences)));
      var dialog = open();
      await tester.pumpAndSettle();
      expect(find.textContaining('2.0 MB/s'), findsOneWidget);
      expect(find.textContaining('21 秒'), findsOneWidget);
      await tester.tap(find.text('后台下载'));
      await tester.pumpAndSettle();
      await dialog;
      expect(state, 'downloading');
      dialog = open();
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消下载'));
      await tester.pumpAndSettle();
      expect(state, 'cancelled');
      await tester.tap(find.text('重试下载'));
      await tester.pumpAndSettle();
      expect(starts, 1);
      expect(find.textContaining('等待网络或系统调度'), findsOneWidget);
      await tester.tap(find.text('后台下载'));
      await tester.pumpAndSettle();
      await dialog;
    },
  );

  testWidgets(
    'launch, cancellation and retry require installed version evidence',
    (tester) async {
      final task = {..._payload(), 'state': 'ready', 'received': 84 << 20};
      final calls = <String>[];
      var code = 10;
      await _showTask(tester, task, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'installApk':
            expect(call.arguments['sha256'], task['sha256']);
            return null;
          case 'appVersion':
            return {'code': code, 'name': code == 12 ? '1.0.2' : '1.0.0'};
          case 'updateStatus':
            return code == 12 ? null : task;
          default:
            fail('Unexpected ${call.method}');
        }
      });
      await tester.tap(find.text('立即安装'));
      await tester.pumpAndSettle();
      expect(calls, ['installApk']);
      expect(find.text('更新已完成'), findsNothing);
      expect(find.textContaining('返回后将检查安装结果'), findsOneWidget);
      await _resume(tester);
      expect(calls, ['installApk', 'appVersion', 'updateStatus']);
      expect(find.textContaining('安装未完成或已取消'), findsOneWidget);
      await tester.tap(find.text('重试安装'));
      await tester.pumpAndSettle();
      code = 12;
      await _resume(tester);
      expect(find.text('更新已完成'), findsOneWidget);
      expect(find.text('重试安装'), findsNothing);
      expect(calls.where((name) => name == 'installApk'), hasLength(2));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('restored attempt and permission settings never auto-install', (
    tester,
  ) async {
    final task = {..._payload(), 'state': 'ready', 'installAttempted': true};
    var launches = 0;
    await _showTask(tester, task, (call) async {
      if (call.method == 'updateStatus') return task;
      if (call.method == 'installApk') {
        launches++;
        throw PlatformException(code: 'permission', message: '请允许安装此来源的应用');
      }
      fail('Unexpected ${call.method}');
    });
    expect(launches, 0);
    await tester.tap(find.text('重试安装'));
    await tester.pumpAndSettle();
    await _resume(tester);
    expect(launches, 1);
    expect(find.text('请允许安装此来源的应用'), findsOneWidget);
    expect(find.text('重试安装'), findsOneWidget);
    expect(find.text('更新已完成'), findsNothing);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
  });

  testWidgets('missing job alone never confirms installation', (tester) async {
    await _showTask(tester, {..._payload(), 'state': 'ready'}, (call) async {
      if (call.method == 'appVersion') return {'code': 10, 'name': '1.0.0'};
      return null;
    });
    await tester.tap(find.text('立即安装'));
    await tester.pumpAndSettle();
    await _resume(tester);
    expect(find.text('更新已完成'), findsNothing);
    expect(find.text('重试下载'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'unreadable signatures never launch installer or browser fallback',
    (tester) async {
      final task = {
        ..._payload(notes: 'https://example.invalid/untrusted.apk'),
        'state': 'failed',
        'archiveError': 'SIGNERS_UNAVAILABLE',
        'error': '无法读取签名',
      };
      final calls = <String>[];
      await _showTask(tester, task, (call) async {
        calls.add(call.method);
        if (call.method == 'startUpdate') {
          expect(
            call.arguments['url'],
            'https://github.com/example/anxinclass/releases/latest/download/newclass.apk',
          );
          return null;
        }
        if (call.method == 'appVersion') return {'code': 13, 'name': '1.0.3'};
        if (call.method == 'updateStatus') return null;
        fail('Unexpected ${call.method}');
      });
      expect(calls, isEmpty);
      expect(find.text('立即安装'), findsNothing);
      expect(find.text('用浏览器打开官网下载页'), findsNothing);
      await tester.tap(find.text('重试下载'));
      await tester.pumpAndSettle();
      expect(calls, ['startUpdate', 'updateStatus']);
      expect(calls, isNot(contains('installApk')));
      expect(find.text('下载更新'), findsOneWidget);
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'offline metadata failure reports the source without opening a browser',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'update.repository': 'example/anxinclass',
      });
      const channel = MethodChannel('newclass/native');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'updateStatus') return null;
        if (call.method == 'appVersion') return {'code': 10, 'name': '1.0.0'};
        fail('Unexpected ${call.method}');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final check = http.runWithClient(
        () => openUpdateCenter(tester.element(find.byType(Scaffold))),
        () => MockClient((_) async => throw http.ClientException('offline')),
      );
      await tester.pumpAndSettle();
      await check;
      expect(find.text('官网下载'), findsNothing);
      expect(find.text('用浏览器打开官网下载页'), findsNothing);
      expect(
        find.text('无法检查更新，请检查网络、代理或更新源（example/anxinclass）'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'install-time signer conflict replaces the previously ready task',
    (tester) async {
      final task = {..._payload(), 'state': 'ready'};
      await _showTask(tester, task, (call) async {
        if (call.method == 'installApk') {
          throw PlatformException(code: 'update', message: '安装已停止');
        }
        if (call.method == 'updateStatus') {
          return {
            ...task,
            'state': 'failed',
            'archiveError': 'SIGNERS_DIFFER',
            'error': '签名不同，勿卸载原应用',
          };
        }
        fail('Unexpected ${call.method}');
      });
      await tester.tap(find.text('立即安装'));
      await tester.pumpAndSettle();
      expect(find.text('签名不同，勿卸载原应用'), findsOneWidget);
      expect(find.text('重试安装'), findsNothing);
      expect(find.text('用浏览器打开官网下载页'), findsNothing);
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
    },
  );

  for (final reason in ['SIGNERS_DIFFER', 'PACKAGE']) {
    testWidgets('$reason blocks install and browser fallback', (tester) async {
      await _showTask(tester, {
        ..._payload(),
        'state': 'failed',
        'archiveError': reason,
        'error': '已停止安装，勿卸载原应用',
      }, (call) async => fail('Unexpected ${call.method}'));
      expect(find.textContaining('勿卸载原应用'), findsOneWidget);
      expect(find.text('立即安装'), findsNothing);
      expect(find.text('重试下载'), findsNothing);
      expect(find.text('用浏览器打开官网下载页'), findsNothing);
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
    });
  }

  group('GitHub repository update source', () {
    test('accepts only explicit owner/repo pairs', () {
      expect(UpdateSource.isValidRepository('example/anxinclass'), isTrue);
      expect(UpdateSource.isValidRepository('a-1/release.v2_rc'), isTrue);
      for (final invalid in [
        '',
        'example',
        'example/anxinclass/extra',
        'https://github.com/example/anxinclass',
        'example/..',
        'example/notes..old',
        'example/anxinclass?tab=readme',
        '-example/anxinclass',
        'example/-anxinclass',
        'example/anxin class',
      ]) {
        expect(
          UpdateSource.isValidRepository(invalid),
          isFalse,
          reason: invalid,
        );
      }
    });

    test('builds latest-release permalinks on github.com only', () {
      const source = UpdateSource('example/anxinclass');
      expect(
        source.metadataUri.toString(),
        'https://github.com/example/anxinclass/releases/latest/download/version.json',
      );
      expect(
        source.apkUri('newclass.apk').toString(),
        'https://github.com/example/anxinclass/releases/latest/download/newclass.apk',
      );
      expect(() => source.apkUri('../other.apk'), throwsArgumentError);
    });

    test(
      'persists a trimmed repository and keeps the old value on errors',
      () async {
        SharedPreferences.setMockInitialValues({});
        final settings = await UpdateSettings.load();
        expect(settings.source, isNull);
        await settings.selectRepository('  example/anxinclass  ');
        expect(settings.repository, 'example/anxinclass');
        expect(settings.source!.apkUri('newclass.apk').host, 'github.com');
        await expectLater(
          settings.selectRepository('not a repository'),
          throwsA(
            isA<UpdateException>().having(
              (error) => error.message,
              'message',
              '仓库格式应为 owner/repo',
            ),
          ),
        );
        expect(settings.repository, 'example/anxinclass');
        await settings.selectRepository('');
        expect(settings.source, isNull);
      },
    );

    test(
      'reads metadata directly from the configured GitHub repository',
      () async {
        SharedPreferences.setMockInitialValues({});
        final service = UpdateService(
          client: MockClient((request) async {
            expect(request.method, 'GET');
            expect(request.url.host, 'github.com');
            expect(
              request.url.path,
              '/example/anxinclass/releases/latest/download/version.json',
            );
            expect(request.url.queryParameters, contains('_t'));
            return http.Response(
              jsonEncode(_payload()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
        try {
          final info = await service.fetchLatestFrom(
            const UpdateSource('example/anxinclass'),
          );
          expect(info.versionCode, 12);
          expect(info.sha256, 'a' * 64);
        } finally {
          service.close();
        }
      },
    );

    test(
      'follows signed GitHub asset redirects without rewriting metadata',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requested = <Uri>[];
        final service = UpdateService(
          client: MockClient((request) async {
            requested.add(request.url);
            expect(request.followRedirects, isFalse);
            expect(request.method, 'GET');
            if (requested.length == 1) {
              expect(request.url.host, 'github.com');
              expect(request.url.queryParameters, contains('_t'));
              return http.Response(
                '',
                302,
                headers: {
                  'location': 'https://release-assets.githubusercontent.com/github-production-release-asset/123/version.json?sig=abc%2Fdef&expires=42',
                },
              );
            }
            return http.Response(
              jsonEncode(_payload()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
        addTearDown(service.close);
        final info = await service.fetchLatestFrom(
          const UpdateSource('example/anxinclass'),
        );
        expect(info.versionCode, 12);
        expect(requested, hasLength(2));
        expect(
          requested.last.toString(),
          'https://release-assets.githubusercontent.com/github-production-release-asset/123/version.json?sig=abc%2Fdef&expires=42',
        );
      },
    );

    test('rejects untrusted-host and looping metadata redirects', () async {
      for (final location in [
        'http://release-assets.githubusercontent.com/version.json',
        'https://release-assets.githubusercontent.com.evil.example/version.json',
        'https://github.com@evil.example/version.json',
        'https://github.com:8443/version.json',
        'file:///version.json',
        '',
      ]) {
        var calls = 0;
        final service = UpdateService(
          client: MockClient((request) async {
            calls++;
            expect(request.url.host, 'github.com');
            return http.Response('', 302, headers: {'location': location});
          }),
        );
        await expectLater(
          service.fetchLatestFrom(const UpdateSource('example/anxinclass')),
          throwsA(
            isA<UpdateException>().having(
              (error) => error.message,
              'message',
              '更新信息异常',
            ),
          ),
          reason: location,
        );
        expect(calls, 1, reason: location);
        service.close();
      }

      var redirectCalls = 0;
      final loop = UpdateService(
        client: MockClient((request) async {
          redirectCalls++;
          return http.Response(
            '',
            302,
            headers: {
              'location':
                  'https://github.com/example/anxinclass/releases/latest/download/version.json?hop=$redirectCalls',
            },
          );
        }),
      );
      addTearDown(loop.close);
      await expectLater(
        loop.fetchLatestFrom(const UpdateSource('example/anxinclass')),
        throwsA(isA<UpdateException>()),
      );
      // Five redirects may be followed; the sixth redirect response is refused.
      expect(redirectCalls, 6);
    });

    test(
      'rejects a rollback or changed digest for the cached version',
      () async {
        final cached = UpdateInfo.fromJson(
          _payload(code: 13, versionName: '1.0.3'),
        );
        final source = const UpdateSource('example/anxinclass');
        Future<UpdateInfo> fetch(Map<String, dynamic> latest, UpdateInfo old) {
          final service = UpdateService(
            client: MockClient(
              (_) async => http.Response(jsonEncode(latest), 200),
            ),
          );
          return service
              .fetchLatestFrom(source, cached: old)
              .whenComplete(service.close);
        }

        for (final latest in [
          _payload(),
          {..._payload(code: 13, versionName: '1.0.3'), 'sha256': 'b' * 64},
        ]) {
          await expectLater(
            fetch(latest, cached),
            throwsA(
              isA<UpdateException>().having(
                (error) => error.message,
                'message',
                '更新源返回的版本与当前记录不一致',
              ),
            ),
          );
        }
      },
    );

    testWidgets('saves and clears the repository in update settings', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const MaterialApp(home: UpdateSettingsPage()));
      await tester.pumpAndSettle();
      expect(find.text('应用更新'), findsOneWidget);
      expect(find.text('未配置，点按填写 GitHub 仓库'), findsOneWidget);
      await tester.tap(find.text('更新源'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'bad source');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        find.text('格式应为 owner/repo，例如 your-name/anxinclass'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '  example/anxinclass  ');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('update.repository'), 'example/anxinclass');
      expect(find.text('example/anxinclass'), findsOneWidget);
      await tester.tap(find.text('更新源'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(prefs.getString('update.repository'), isNull);
      expect(find.text('未配置，点按填写 GitHub 仓库'), findsOneWidget);
    });

    testWidgets(
      'automatic checks download a newer build without installing it',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'update.repository': 'example/anxinclass',
        });
        final calls = <MethodCall>[];
        MethodCall? startCall;
        var queued = false;
        const channel = MethodChannel('newclass/native');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'updateStatus':
              return queued
                  ? {..._payload(), 'state': 'queued', 'received': 0}
                  : null;
            case 'appVersion':
              return {'code': 10, 'name': '1.0.0'};
            case 'startUpdate':
              startCall = call;
              queued = true;
              return null;
            default:
              fail('Unexpected ${call.method}');
          }
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: UpdatePreferences())),
        );
        await tester.pumpAndSettle();
        var metadataRequests = 0;
        Uri? requestedMetadata;
        final checking = http.runWithClient(
          () => checkAutomaticUpdate(
            tester.element(find.byType(UpdatePreferences)),
          ),
          () => MockClient((request) async {
            metadataRequests++;
            requestedMetadata = request.url;
            return http.Response(
              jsonEncode(_payload()),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
        await tester.pumpAndSettle();
        expect(metadataRequests, 1);
        expect(requestedMetadata?.host, 'github.com');
        expect(
          requestedMetadata?.path,
          '/example/anxinclass/releases/latest/download/version.json',
        );
        expect(
          startCall?.arguments['url'],
          'https://github.com/example/anxinclass/releases/latest/download/newclass.apk',
        );
        expect(startCall?.arguments['sha256'], 'a' * 64);
        expect(startCall?.arguments['size'], 84 << 20);
        expect(find.text('发现新版本'), findsOneWidget);
        expect(find.text('1.0.2'), findsOneWidget);
        expect(find.textContaining('等待网络或系统调度'), findsOneWidget);
        expect(calls.map((call) => call.method), [
          'updateStatus',
          'appVersion',
          'startUpdate',
          'updateStatus',
        ]);
        expect(calls.where((call) => call.method == 'installApk'), isEmpty);
        await tester.tap(find.text('后台下载'));
        await tester.pumpAndSettle();
        await checking;
      },
    );
  });

  testWidgets(
    'update center opens offline even with automatic checks off and never installs unprompted',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'update.automatic': false,
        'update.repository': 'example/anxinclass',
        'update.skipped': 12,
        'update.release': jsonEncode(_payload()),
      });
      final calls = <String>[];
      const channel = MethodChannel('newclass/native');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return switch (call.method) {
          'appVersion' => {'code': 10, 'name': '1.0.0'},
          'updateStatus' => {
            ..._payload(),
            'state': 'ready',
            'received': 84 << 20,
          },
          _ => null,
        };
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: UpdatePreferences())),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(UpdatePreferences));
      await checkAutomaticUpdate(context);
      expect(calls, ['updateStatus']);
      if (!context.mounted) fail('Missing settings');
      final dialog = openUpdateCenter(context);
      await tester.pumpAndSettle();
      expect(find.text('立即安装'), findsOneWidget);
      expect(calls, isNot(contains('installApk')));
      await tester.tap(find.text('立即安装'));
      await tester.pumpAndSettle();
      expect(calls, contains('installApk'));
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      await dialog;
    },
  );
}
