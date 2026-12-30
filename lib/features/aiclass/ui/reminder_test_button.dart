import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../data/ai_reminder_scheduler.dart';

/// 只在主动点击时发送一条本机通知，不改动已经安排的截止提醒。
///
/// 瞬时平台异常由调度器自动重发两次（共三次尝试）；仍失败时静默收尾，
/// 不弹失败消息。权限被拒绝或通知类别关闭时仍提示用户前往系统设置。
class ReminderTestButton extends StatelessWidget {
  const ReminderTestButton({super.key, required this.sports});

  final bool sports;
  static final _tester = LocalAiReminderScheduler();

  Future<void> _send(BuildContext context) async {
    final channel = sports ? '体育考勤截止提醒' : '作业截止提醒';
    try {
      final result = await _tester.showTestReminder(sports: sports);
      final message = switch (result) {
        ReminderTestResult.submitted => '已请求发送测试提醒，请查看手机通知栏',
        ReminderTestResult.permissionDenied => '请在系统设置中允许安小信课表发送通知',
        ReminderTestResult.channelDisabled => '请在系统通知设置中开启“$channel”类别',
      };
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const SizedBox.shrink();
    }
    return TextButton.icon(
      onPressed: () => _send(context),
      icon: const Icon(Icons.notifications_outlined, size: 18),
      label: const Text('测试提醒'),
    );
  }
}
