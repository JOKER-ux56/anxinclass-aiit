import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/ui/app_ui.dart';
import '../data/ai_class_store.dart';
import '../domain/ai_notice.dart';
import 'ai_homework_detail_page.dart';
import 'ai_homework_widgets.dart';
import 'reminder_test_button.dart';

/// AI 课堂作业：只读同步课堂通知和作业截止时间，不包含提交入口。
class AiHomeworkPage extends StatefulWidget {
  const AiHomeworkPage({super.key, this.now = DateTime.now});

  final DateTime Function() now;

  @override
  State<AiHomeworkPage> createState() => _AiHomeworkPageState();
}

enum _NoticeFilter { all, homework, unread }

class _AiHomeworkPageState extends State<AiHomeworkPage> {
  AiClassStore? _store;
  _NoticeFilter _filter = _NoticeFilter.all;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = context.read<AiClassStore>();
    if (identical(store, _store)) return;
    _store = store;
    if (!store.isLoaded) unawaited(store.initialize());
  }

  Future<void> _refresh({bool announce = false}) async {
    final store = _store;
    if (store == null) return;
    await store.refresh();
    if (!mounted) return;
    if (!announce) return;
    final error = store.errorMessage;
    _message(error == null ? 'AI 课堂通知已更新' : '同步未完成：$error');
  }

  Future<void> _enableReminders() async {
    final store = _store;
    if (store == null) return;
    final enabled = await store.enableNotifications();
    if (!mounted) return;
    if (enabled) {
      _message(store.remindersAvailable ? '截止提醒已开启' : '通知权限已开启，截止提醒将自动重试');
    } else {
      _message(
        store.remindersAvailable
            ? '未获得通知权限，请在系统设置中开启'
            : store.remindersRecovering
            ? '系统通知暂不可用，将自动重试'
            : '系统通知暂不可用，请检查系统设置',
      );
    }
  }

  Future<void> _markAllRead() async {
    final store = _store;
    if (store == null || store.unreadCount == 0) return;
    AppHaptics.tap();
    await store.markAllSeen();
    if (mounted) _message('已全部标为已读');
  }

  void _openDetail(AiClassStore store, AiNotice notice) {
    AppHaptics.tap();
    unawaited(store.markSeen(notice));
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AiHomeworkDetailPage(noticeKey: notice.key, now: widget.now),
      ),
    );
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AiClassStore>();
    final now = widget.now();
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 课堂作业'),
        actions: [
          IconButton(
            tooltip: '同步作业通知',
            onPressed: store.isSyncing ? null : () => _refresh(announce: true),
            icon: store.isSyncing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                key: const PageStorageKey('ai-homework'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: store.isLoaded
                    ? _content(store, now)
                    : [_firstLoad()],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _firstLoad() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(top: 18),
      color: colors.surfaceContainerLow,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 34, 24, 30),
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(
                Icons.assignment_outlined,
                size: 30,
                color: colors.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 18),
            Text('正在读取 AI 课堂通知', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '同步教务会话，获取作业通知、截止时间与课堂提醒',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 22),
            const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _content(AiClassStore store, DateTime now) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final all = store.messages;
    final filtered = switch (_filter) {
      _NoticeFilter.all => all,
      _NoticeFilter.homework => all.where((item) => item.isHomework).toList(),
      _NoticeFilter.unread => all.where((item) => !item.locallySeen).toList(),
    };
    final upcoming =
        all
            .where(
              (item) =>
                  item.isHomework &&
                  item.dueAt != null &&
                  item.dueAt!.isAfter(now),
            )
            .toList()
          ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    final nextDue = upcoming.isEmpty ? null : upcoming.first;
    final lastSync = store.lastSyncAt?.toLocal();
    return [
      _OverviewCard(
        homeworkCount: all.where((item) => item.isHomework).length,
        upcomingCount: upcoming.length,
        unreadCount: store.unreadCount,
        nextDue: nextDue,
      ),
      const SizedBox(height: 12),
      _ReminderCard(
        enabled: store.notificationsEnabled,
        available: store.remindersAvailable,
        recovering: store.remindersRecovering,
        silent: store.remindersSilent,
        onEnable: _enableReminders,
      ),
      if (store.errorMessage case final error?) ...[
        const SizedBox(height: 12),
        _SyncErrorBanner(
          message: error,
          expired: store.authRequired,
          busy: store.isSyncing,
          onRetry: () => _refresh(announce: true),
        ),
      ],
      const SizedBox(height: 20),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _filterChip('全部', _NoticeFilter.all, all.length),
          _filterChip(
            '作业',
            _NoticeFilter.homework,
            all.where((item) => item.isHomework).length,
          ),
          _filterChip('未读', _NoticeFilter.unread, store.unreadCount),
        ],
      ),
      const SizedBox(height: 14),
      SectionLabel(
        text: '课堂通知',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${filtered.length} 条',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 2),
            TextButton(
              onPressed: store.unreadCount == 0 ? null : _markAllRead,
              child: const Text('全部已读'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      if (filtered.isEmpty)
        _EmptyNotices(
          filter: _filter,
          hasAny: all.isNotEmpty,
          configured: store.isConfigured,
        )
      else
        for (final (index, notice) in filtered.indexed) ...[
          if (index > 0) const SizedBox(height: 10),
          _NoticeCard(
            key: ValueKey('ai-notice-${notice.key}'),
            notice: notice,
            now: now,
            onTap: () => _openDetail(store, notice),
          ),
        ],
      const SizedBox(height: 22),
      Center(
        child: Text(
          lastSync == null
              ? '下拉可同步 AI 课堂通知'
              : '更新于 ${DateFormat('M月d日 HH:mm').format(lastSync)} · 下拉可重新同步',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ),
    ];
  }

  Widget _filterChip(String label, _NoticeFilter filter, int count) {
    return ChoiceChip(
      label: Text('$label $count'),
      selected: _filter == filter,
      onSelected: (_) {
        if (_filter == filter) return;
        AppHaptics.tap();
        setState(() => _filter = filter);
      },
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.homeworkCount,
    required this.upcomingCount,
    required this.unreadCount,
    required this.nextDue,
  });

  final int homeworkCount;
  final int upcomingCount;
  final int unreadCount;
  final AiNotice? nextDue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = colors.onPrimaryContainer;
    final due = nextDue?.dueAt?.toLocal();
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colors.primaryContainer,
              Color.lerp(
                colors.primaryContainer,
                colors.secondaryContainer,
                .6,
              )!,
            ],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBadge(
                    icon: Icons.auto_awesome_outlined,
                    size: 44,
                    iconSize: 23,
                    radius: 14,
                    color: colors.primary,
                    background: colors.primary.withValues(alpha: .12),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'AI 课堂',
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: foreground,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '作业通知与截止时间',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: foreground.withValues(alpha: .78),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _Metric(value: '$homeworkCount', label: '作业通知'),
                  ),
                  _MetricDivider(color: foreground),
                  Expanded(
                    child: _Metric(value: '$upcomingCount', label: '待截止'),
                  ),
                  _MetricDivider(color: foreground),
                  Expanded(
                    child: _Metric(value: '$unreadCount', label: '未读'),
                  ),
                ],
              ),
              if (nextDue != null && due != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Divider(
                    height: 1,
                    color: foreground.withValues(alpha: .14),
                  ),
                ),
                Row(
                  children: [
                    Icon(Icons.event_outlined, size: 18, color: foreground),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '最近截止 · ${nextDue!.displayTitle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: foreground,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      formatAiDateTime(due),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: foreground.withValues(alpha: .86),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: theme.textTheme.headlineSmall?.copyWith(
            color: colors.onPrimaryContainer,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onPrimaryContainer.withValues(alpha: .76),
          ),
        ),
      ],
    );
  }
}

class _MetricDivider extends StatelessWidget {
  const _MetricDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 34,
      margin: const EdgeInsets.symmetric(horizontal: 12),
      color: color.withValues(alpha: .14),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  const _ReminderCard({
    required this.enabled,
    required this.available,
    required this.recovering,
    required this.silent,
    required this.onEnable,
  });

  final bool enabled;
  final bool available;
  final bool recovering;
  final bool silent;
  final VoidCallback onEnable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = enabled && available;
    final showAttention = !available && !silent;
    final accent = active ? colors.tertiary : colors.onSurfaceVariant;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconBadge(
                  icon: active
                      ? Icons.notifications_active_outlined
                      : Icons.notifications_none_outlined,
                  size: 42,
                  iconSize: 21,
                  radius: 13,
                  color: accent,
                  background: accent.withValues(alpha: .12),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '截止提醒',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        active
                            ? '已开启 · 截止前 1 天、2 小时、30 分钟'
                            : '作业截止前 1 天、2 小时、30 分钟提醒',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (active)
                  StatusBadge(
                    label: '已开启',
                    background: colors.tertiaryContainer,
                    foreground: colors.onTertiaryContainer,
                  )
                else if (recovering || (enabled && showAttention))
                  StatusBadge(
                    label: '正在恢复',
                    background: colors.secondaryContainer,
                    foreground: colors.onSecondaryContainer,
                  )
                else
                  FilledButton.tonal(
                    onPressed: onEnable,
                    child: const Text('开启'),
                  ),
              ],
            ),
            if (enabled && !silent)
              const Align(
                alignment: Alignment.centerRight,
                child: ReminderTestButton(sports: false),
              ),
            if (showAttention) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      enabled
                          ? '通知权限已开启，正在自动恢复截止提醒'
                          : recovering
                          ? '系统通知暂不可用，正在自动重试'
                          : '系统通知暂不可用',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SyncErrorBanner extends StatelessWidget {
  const _SyncErrorBanner({
    required this.message,
    required this.expired,
    required this.busy,
    required this.onRetry,
  });

  final String message;
  final bool expired;
  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = colors.onErrorContainer;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 10, 13),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            expired ? Icons.lock_clock_outlined : Icons.cloud_off_outlined,
            color: foreground,
            size: 21,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  expired ? '登录状态已失效' : '同步未完成',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: foreground,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: foreground),
            onPressed: busy ? null : onRetry,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    super.key,
    required this.notice,
    required this.now,
    required this.onTap,
  });

  final AiNotice notice;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = notice.isHomework ? colors.primary : colors.secondary;
    final preview = notice.preview;
    final published = aiPublishedLabel(notice.publishedAt, now);
    final source = notice.sourceName.trim();
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 15, 12, 15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  IconBadge(
                    icon: notice.isHomework
                        ? Icons.assignment_outlined
                        : Icons.campaign_outlined,
                    size: 42,
                    iconSize: 21,
                    radius: 13,
                    color: accent,
                    background: accent.withValues(alpha: .12),
                  ),
                  if (!notice.locallySeen)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colors.surfaceContainerLow,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            notice.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: notice.locallySeen
                                  ? FontWeight.w500
                                  : FontWeight.w700,
                              height: 1.35,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: colors.outline,
                          ),
                        ),
                      ],
                    ),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ],
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (notice.isHomework || notice.dueAt != null)
                          AiDueBadge(notice: notice, now: now),
                        if (source.isNotEmpty || published.isNotEmpty)
                          Text(
                            [
                              source,
                              published,
                            ].where((part) => part.isNotEmpty).join(' · '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyNotices extends StatelessWidget {
  const _EmptyNotices({
    required this.filter,
    required this.hasAny,
    required this.configured,
  });

  final _NoticeFilter filter;
  final bool hasAny;
  final bool configured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (title, detail, icon) = !hasAny
        ? (
            configured ? '暂无 AI 课堂通知' : '登录教务账号后同步',
            configured ? '下拉刷新，或稍后重新同步作业通知' : '请在设置中登录教务账号，再回到这里查看课堂通知',
            configured ? Icons.assignment_outlined : Icons.lock_outline_rounded,
          )
        : switch (filter) {
            _NoticeFilter.homework => (
              '暂时没有作业通知',
              '切换到“全部”查看其他课堂通知',
              Icons.assignment_outlined,
            ),
            _NoticeFilter.unread => (
              '没有未读通知',
              '全部课堂通知都已阅读',
              Icons.mark_email_read_outlined,
            ),
            _ => ('暂无 AI 课堂通知', '下拉刷新，或稍后重新同步作业通知', Icons.assignment_outlined),
          };
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 30, 24, 30),
        child: Column(
          children: [
            IconBadge(
              icon: icon,
              size: 52,
              iconSize: 25,
              radius: 18,
              color: colors.onSurfaceVariant,
              background: colors.surfaceContainerHighest.withValues(alpha: .6),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              detail,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
