import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../aiclass/ui/reminder_test_button.dart';
import '../sports/data/sports_attendance_store.dart';
import '../sports/domain/sports_attendance.dart';

String _sportsDeadlineLabel(DateTime value) =>
    DateFormat('M月d日 HH:mm').format(value);

String _sportsStatusLabel(SportsAttendanceState state) => switch (state) {
  SportsAttendanceState.active => '进行中',
  SportsAttendanceState.completed => '已完成',
  SportsAttendanceState.unknown => '状态待确认',
};

Future<void> _openSportsPage(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const SportsAttendancePage()));

Future<void> refreshSportsAttendance(
  BuildContext context,
  SportsAttendanceStore sports,
) async {
  await sports.refresh();
  if (!context.mounted) return;
  final error = sports.errorMessage;
  if (error != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }
}

Future<void> enableSportsAttendanceReminders(
  BuildContext context,
  SportsAttendanceStore sports,
) async {
  final enabled = await sports.enableNotifications();
  if (!context.mounted) return;
  final message = switch ((enabled, sports.remindersAvailable)) {
    (true, true) => '体育考勤截止提醒已开启',
    (true, false) => '通知权限已开启，体育考勤截止提醒将自动重试',
    (false, true) => '未获得通知权限，请在系统设置中允许通知',
    (false, false) =>
      sports.remindersRecovering ? '系统通知暂不可用，将自动重试' : '系统通知暂不可用，请检查系统设置',
  };
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// 首页「作业与待办」内的体育考勤区：直接展示进行中的自主练习与消息提醒。
class SportsAttendanceHomeSection extends StatelessWidget {
  const SportsAttendanceHomeSection({super.key, required this.sports});
  final SportsAttendanceStore sports;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final loaded = sports.isLoaded;
    final error = sports.errorMessage;
    final tasks = sports.tasks;
    final active = tasks.where((task) => task.isActive).toList();
    final String subtitle;
    if (!loaded) {
      subtitle = '正在读取体育考勤…';
    } else if (error != null) {
      subtitle = error;
    } else if (tasks.isEmpty) {
      subtitle = '暂无自主练习任务';
    } else {
      subtitle = '进行中 ${sports.activeCount} 项 · 已完成 ${sports.completedCount} 项';
    }
    return Material(
      color: colors.primaryContainer.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: const ValueKey('sports-attendance-home-open'),
                    onTap: () => _openSportsPage(context),
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.directions_run_rounded,
                              size: 18,
                              color: colors.primary,
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      '体育考勤',
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    const SizedBox(width: 1),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 18,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: error != null
                                        ? colors.error
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (sports.isSyncing)
                  const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  IconButton(
                    tooltip: '同步体育考勤',
                    icon: const Icon(Icons.sync_rounded, size: 20),
                    onPressed: () => refreshSportsAttendance(context, sports),
                  ),
              ],
            ),
            if (active.isNotEmpty) ...[
              const SizedBox(height: 4),
              for (final task in active.take(3))
                _SportsHomeTaskTile(task: task),
              if (active.length > 3)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => _openSportsPage(context),
                    child: Text('另有 ${active.length - 3} 项进行中，查看全部'),
                  ),
                ),
            ] else if (loaded && tasks.isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  sports.completedCount == tasks.length
                      ? '自主练习已全部完成'
                      : '暂无进行中的自主练习任务',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            if (loaded) ...[
              const SizedBox(height: 8),
              _SportsReminderHint(sports: sports),
            ],
          ],
        ),
      ),
    );
  }
}

class _SportsHomeTaskTile extends StatelessWidget {
  const _SportsHomeTaskTile({required this.task});
  final SportsAttendanceTask task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final deadline = task.deadline;
    final progress = task.progressLabel;
    final remaining = task.isActive && task.remainingMinutes > 0
        ? '还需 ${task.remainingMinutes} 分钟'
        : '';
    return Padding(
      padding: const EdgeInsets.only(top: 6, right: 6),
      child: Material(
        color: colors.surface.withValues(alpha: 0.84),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showSportsAttendanceReadOnlyDialog(
            context,
            title: task.title,
            progress: progress,
            status: _sportsStatusLabel(task.state),
            deadline: deadline,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (task.requiredMinutes > 0) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: task.progress,
                      minHeight: 5,
                      backgroundColor: colors.surfaceContainerHighest,
                    ),
                  ),
                ],
                if (progress.isNotEmpty || remaining.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (progress.isNotEmpty)
                        Text(
                          progress,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      if (remaining.isNotEmpty)
                        Text(
                          remaining,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 3),
                Text(
                  deadline == null
                      ? '截止待定'
                      : '截止 ${_sportsDeadlineLabel(deadline)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SportsReminderHint extends StatelessWidget {
  const _SportsReminderHint({required this.sports});
  final SportsAttendanceStore sports;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final silent = sports.remindersSilent;
    final enabled = sports.notificationsEnabled && !silent;
    final blocked = !sports.remindersAvailable && !silent;
    final recovering = sports.remindersRecovering;
    final withDeadline =
        sports.tasks
            .where((task) => task.isActive && task.deadline != null)
            .toList()
          ..sort((a, b) => a.deadline!.compareTo(b.deadline!));
    final next = withDeadline.firstOrNull;
    final String message;
    if (blocked) {
      message = enabled
          ? '通知权限已开启，正在自动恢复体育考勤提醒'
          : recovering
          ? '系统通知暂不可用，正在自动重试'
          : '系统通知暂不可用';
    } else if (enabled) {
      message = '消息提示已开启 · 截止前1天、2小时、30分钟提醒';
    } else if (next != null) {
      message =
          '消息提示：${next.title}将于 ${_sportsDeadlineLabel(next.deadline!)} 截止';
    } else {
      message = '开启消息提示，及时收到自主练习截止提醒';
    }
    final actionLabel = enabled || blocked ? null : '开启提醒';
    final background = blocked
        ? colors.errorContainer
        : colors.surface.withValues(alpha: 0.72);
    final foreground = blocked
        ? colors.onErrorContainer
        : colors.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: blocked
              ? colors.error.withValues(alpha: 0.3)
              : colors.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 3, 4, 3),
        child: Row(
          children: [
            Icon(
              enabled
                  ? (blocked
                        ? Icons.notifications_off_outlined
                        : Icons.notifications_active_outlined)
                  : Icons.notifications_none_rounded,
              size: 18,
              color: blocked ? colors.error : colors.primary,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: foreground),
              ),
            ),
            if (actionLabel != null)
              TextButton(
                onPressed: () =>
                    enableSportsAttendanceReminders(context, sports),
                child: Text(actionLabel),
              )
            else
              const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }
}

class SportsAttendancePage extends StatelessWidget {
  const SportsAttendancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final sports = context.watch<SportsAttendanceStore>();
    final tasks = sports.tasks;
    final silent = sports.remindersSilent;
    final active = sports.notificationsEnabled && sports.remindersAvailable;
    final blocked = !sports.remindersAvailable && !silent;
    return Scaffold(
      appBar: AppBar(
        title: const Text('体育考勤'),
        actions: [
          IconButton(
            tooltip: active
                ? '截止提醒已开启'
                : blocked
                ? '正在自动恢复截止提醒'
                : '开启截止提醒',
            icon: Icon(
              active
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_none_rounded,
            ),
            onPressed: active || blocked
                ? null
                : () => enableSportsAttendanceReminders(context, sports),
          ),
          IconButton(
            tooltip: '同步体育考勤',
            icon: sports.isSyncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
            onPressed: sports.isSyncing
                ? null
                : () => refreshSportsAttendance(context, sports),
          ),
        ],
      ),
      body: !sports.isLoaded
          ? const Center(child: Text('正在读取体育考勤…'))
          : RefreshIndicator(
              onRefresh: () => refreshSportsAttendance(context, sports),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                children: [
                  _SportsStatusCard(sports: sports),
                  if (sports.errorMessage != null) ...[
                    const SizedBox(height: 12),
                    _SportsErrorCard(sports: sports),
                  ],
                  const SizedBox(height: 16),
                  if (tasks.isEmpty)
                    _SportsEmptyState(sports: sports)
                  else ...[
                    if (tasks.any((task) => task.isActive)) ...[
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 0, 4, 6),
                        child: Text('进行中'),
                      ),
                      for (final task in tasks.where((task) => task.isActive))
                        _SportsTaskCard(task: task),
                    ],
                    if (tasks.any((task) => !task.isActive)) ...[
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          4,
                          tasks.any((task) => task.isActive) ? 16 : 0,
                          4,
                          6,
                        ),
                        child: const Text('其他任务'),
                      ),
                      for (final task in tasks.where((task) => !task.isActive))
                        _SportsTaskCard(task: task),
                    ],
                  ],
                ],
              ),
            ),
    );
  }
}

class _SportsStatusCard extends StatelessWidget {
  const _SportsStatusCard({required this.sports});
  final SportsAttendanceStore sports;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final last = sports.lastSyncAt;
    final lastLabel = last == null
        ? '尚未同步'
        : '上次同步 ${DateFormat('M月d日 HH:mm').format(last.toLocal())}';
    final active = sports.notificationsEnabled && sports.remindersAvailable;
    final silent = sports.remindersSilent;
    final blocked = !sports.remindersAvailable && !silent;
    final reminderLabel = blocked ? '正在恢复' : (active ? '截止提醒已开启' : '开启截止提醒');
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.directions_run_rounded, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '自主练习',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(lastLabel, style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '数据来自学校体育考勤平台，这里只同步查看；实际打卡与修改请前往原平台。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (blocked) ...[
              const SizedBox(height: 8),
              Text(
                sports.notificationsEnabled
                    ? '通知权限已开启，正在自动恢复体育考勤提醒。'
                    : sports.remindersRecovering
                    ? '系统通知暂不可用，正在自动重试。'
                    : '系统通知状态暂不可用。',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ],
            const SizedBox(height: 6),
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: active || blocked
                      ? null
                      : () => enableSportsAttendanceReminders(context, sports),
                  icon: Icon(
                    active
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_none_rounded,
                    size: 18,
                  ),
                  label: Text(reminderLabel),
                ),
                if (sports.notificationsEnabled && !silent)
                  const ReminderTestButton(sports: true),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SportsErrorCard extends StatelessWidget {
  const _SportsErrorCard({required this.sports});
  final SportsAttendanceStore sports;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: colors.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${sports.errorMessage ?? '同步失败'}${sports.authRequired ? '，请到设置重新登录教务账号' : ''}',
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: sports.isSyncing
                  ? null
                  : () => refreshSportsAttendance(context, sports),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SportsEmptyState extends StatelessWidget {
  const _SportsEmptyState({required this.sports});
  final SportsAttendanceStore sports;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 24),
      child: Column(
        children: [
          const Icon(Icons.task_alt_rounded, size: 44),
          const SizedBox(height: 12),
          const Text('暂无自主练习考勤任务'),
          const SizedBox(height: 6),
          Text(
            '仅大一、大二学生账号会显示自主练习任务。',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: sports.isSyncing
                ? null
                : () => refreshSportsAttendance(context, sports),
            icon: const Icon(Icons.sync_rounded, size: 18),
            label: const Text('重新同步'),
          ),
        ],
      ),
    );
  }
}

class _SportsTaskCard extends StatelessWidget {
  const _SportsTaskCard({required this.task});
  final SportsAttendanceTask task;

  Color _statusColor(BuildContext context) => switch (task.state) {
    SportsAttendanceState.active => Theme.of(context).colorScheme.primary,
    SportsAttendanceState.completed => Theme.of(context).colorScheme.tertiary,
    SportsAttendanceState.unknown => Theme.of(
      context,
    ).colorScheme.onSurfaceVariant,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final statusColor = _statusColor(context);
    final deadline = task.deadline;
    final progressText = task.progressLabel;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showSportsAttendanceReadOnlyDialog(
          context,
          title: task.title,
          progress: progressText,
          status: _sportsStatusLabel(task.state),
          deadline: deadline,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      task.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        _sportsStatusLabel(task.state),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: statusColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (task.requiredMinutes > 0) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: task.progress,
                    minHeight: 6,
                    backgroundColor: colors.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  if (progressText.isNotEmpty)
                    Expanded(
                      child: Text(
                        progressText,
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  else
                    const Spacer(),
                  if (task.isActive && task.remainingMinutes > 0)
                    Text(
                      '还需 ${task.remainingMinutes} 分钟',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                deadline == null
                    ? '未返回截止日期'
                    : '截止 ${_sportsDeadlineLabel(deadline)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showSportsAttendanceReadOnlyDialog(
  BuildContext context, {
  required String title,
  required String progress,
  required String status,
  DateTime? deadline,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('状态：$status'),
          if (progress.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(progress),
          ],
          if (deadline != null) ...[
            const SizedBox(height: 6),
            Text('截止：${_sportsDeadlineLabel(deadline)}'),
          ],
          const SizedBox(height: 14),
          const Text('该任务由体育考勤平台管理，完成打卡或修改数据请前往学校体育考勤平台。'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 从本地待办镜像打开只读详情时复用。
Future<void> showSportsAttendanceMirrorDialog(
  BuildContext context, {
  required String title,
  required String progress,
  required bool done,
  required bool dueKnown,
  required DateTime due,
}) {
  final deadline = dueKnown ? due : null;
  final status = done ? '已完成' : '进行中';
  return showSportsAttendanceReadOnlyDialog(
    context,
    title: title,
    progress: progress,
    status: status,
    deadline: deadline,
  );
}
