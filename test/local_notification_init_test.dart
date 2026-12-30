import 'package:anxinclass/features/aiclass/data/ai_reminder_scheduler.dart';
import 'package:anxinclass/features/aiclass/ui/reminder_test_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ReminderTestHost extends StatefulWidget {
  const _ReminderTestHost({super.key});

  @override
  State<_ReminderTestHost> createState() => _ReminderTestHostState();
}

class _ReminderTestHostState extends State<_ReminderTestHost> {
  Key _buttonKey = UniqueKey();

  void resetButton() => setState(() => _buttonKey = UniqueKey());

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: KeyedSubtree(
            key: _buttonKey,
            child: const ReminderTestButton(sports: false),
          ),
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('手动测试复用两种截止提醒的通知类别，不覆盖定时任务并识别单独关闭的类别', () async {
    final scheduler = LocalAiReminderScheduler();
    final sent = <int, String>{};
    var granted = false;
    var blockSports = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
          return granted;
        case 'getNotificationChannels':
          return [
            if (blockSports)
              {
                'id': 'sports_attendance_deadlines',
                'name': '体育考勤截止提醒',
                'showBadge': true,
                'importance': 0,
                'bypassDnd': false,
                'playSound': true,
                'enableLights': false,
                'enableVibration': false,
                'ledColor': 0,
              },
          ];
        case 'show':
          final details = call.arguments['platformSpecifics'];
          expect(details['icon'], 'ic_ai_homework');
          sent[call.arguments['id'] as int] = details['channelId'] as String;
          return null;
        default:
          fail('不应调用 ${call.method}');
      }
    });
    expect(
      await scheduler.showTestReminder(sports: false),
      ReminderTestResult.permissionDenied,
    );
    granted = true;
    blockSports = true;
    expect(
      await scheduler.showTestReminder(sports: true),
      ReminderTestResult.channelDisabled,
    );
    expect(sent, isEmpty);
    expect(
      await scheduler.showTestReminder(sports: false),
      ReminderTestResult.submitted,
    );
    blockSports = false;
    expect(
      await scheduler.showTestReminder(sports: true),
      ReminderTestResult.submitted,
    );
    expect(sent, {
      8401: 'ai_homework_deadlines',
      8402: 'sports_attendance_deadlines',
    });
  });

  for (final method in [
    'areNotificationsEnabled',
    'requestNotificationsPermission',
  ]) {
    test('$method 保留图标初始化错误，重试成功后返回真实权限状态', () async {
      final scheduler = LocalAiReminderScheduler();
      final check = method == 'areNotificationsEnabled'
          ? scheduler.notificationsEnabled
          : scheduler.requestPermission;
      final calls = <String>[];
      var iconAvailable = false;
      var granted = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'initialize') {
          expect(call.arguments, containsPair('defaultIcon', 'ic_ai_homework'));
          if (!iconAvailable) throw PlatformException(code: 'invalid_icon');
          return true;
        }
        expect(call.method, method);
        return granted;
      });

      await expectLater(
        check(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'invalid_icon',
          ),
        ),
      );
      expect(calls, ['initialize']);

      iconAvailable = true;
      expect(await check(), isTrue);
      granted = false;
      expect(await check(), isFalse);
      expect(calls, ['initialize', 'initialize', method, method]);
    });
  }

  test('测试提醒遇到临时平台异常时自动重发，成功后不再发送', () async {
    final scheduler = LocalAiReminderScheduler();
    var attempts = 0;
    final sent = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
          return true;
        case 'getNotificationChannels':
          return [];
        case 'show':
          attempts++;
          if (attempts < 3) throw PlatformException(code: 'temporary');
          sent.add(call.arguments['id'] as int);
          return null;
        default:
          fail('不应调用 ${call.method}');
      }
    });

    final result = await scheduler.showTestReminder(
      sports: false,
      retryDelays: const [Duration.zero, Duration.zero],
    );

    expect(result, ReminderTestResult.submitted);
    expect(attempts, 3);
    expect(sent, [8401]);
  });

  test('测试提醒两次自动重发仍失败时，共尝试三次后把异常交给调用方静默收尾', () async {
    final scheduler = LocalAiReminderScheduler();
    var attempts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
          return true;
        case 'getNotificationChannels':
          return [];
        case 'show':
          attempts++;
          throw PlatformException(code: 'temporary');
        default:
          fail('不应调用 ${call.method}');
      }
    });

    await expectLater(
      scheduler.showTestReminder(sports: true),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'temporary'),
      ),
    );
    expect(attempts, 3);

    // 即使等待更久也不会自行发起第四次发送。
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(attempts, 3);
  });

  testWidgets('主动测试提醒重发两次仍失败时静默；权限关闭仍提示前往系统设置', (tester) async {
    var attempts = 0;
    var granted = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
          return granted;
        case 'getNotificationChannels':
          return [];
        case 'show':
          attempts++;
          throw PlatformException(code: 'temporary');
        default:
          fail('不应调用 ${call.method}');
      }
    });
    final hostKey = GlobalKey<_ReminderTestHostState>();
    await tester.pumpWidget(_ReminderTestHost(key: hostKey));
    await tester.tap(find.text('测试提醒'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(attempts, 2);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();
    expect(attempts, 3);

    // 三次都失败后面板保持安静，不出现重试失败或要求检查设置的提示。
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SnackBar), findsNothing);
    expect(find.textContaining('未送达'), findsNothing);
    expect(find.textContaining('重试'), findsNothing);
    expect(find.textContaining('检查系统'), findsNothing);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(attempts, 3);
    expect(find.byType(SnackBar), findsNothing);

    // 主动测试得到的权限关闭提示仍保留，方便用户去系统设置开启。
    granted = false;
    hostKey.currentState!.resetButton();
    await tester.pump();
    await tester.tap(find.text('测试提醒'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(attempts, 3);
    expect(find.text('请在系统设置中允许安小信课表发送通知'), findsOneWidget);
    await tester.pumpAndSettle();
    // testWidgets 在全局 tearDown 前校验平台覆盖值，需在用例内恢复。
    debugDefaultTargetPlatformOverride = null;
  });
}
