import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/exam_schedule.dart';
import '../../data/exam_schedule_service.dart';

/// 安小信门户「考试信息」：当前学期的考试时间、考场与座位。
class ExamSchedulePage extends StatefulWidget {
  const ExamSchedulePage({super.key, this.now = DateTime.now});

  final DateTime Function() now;

  @override
  State<ExamSchedulePage> createState() => _ExamSchedulePageState();
}

class _ExamSchedulePageState extends State<ExamSchedulePage> {
  ExamScheduleService? _service;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final service = context.read<ExamScheduleService>();
    if (identical(_service, service)) return;
    _service = service;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          service.snapshot != null ||
          service.loading ||
          service.error != null) {
        return;
      }
      unawaited(_refresh());
    });
  }

  Future<bool> _refresh({bool announce = false}) async {
    final service = _service;
    if (service == null) return false;
    final ok = await service.refresh();
    if (!mounted) return ok;
    if (announce) {
      final message = ok ? '考试安排已更新' : (service.error ?? '同步未完成，请稍后重试');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    final service = context.watch<ExamScheduleService>();
    final snapshot = service.snapshot;
    final now = widget.now();
    return Scaffold(
      appBar: AppBar(
        title: const Text('考试安排'),
        actions: [
          IconButton(
            tooltip: '同步学校排考',
            onPressed: service.loading ? null : () => _refresh(announce: true),
            icon: service.loading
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
              onRefresh: () => _refresh(),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: snapshot == null
                    ? [_firstLoad(service)]
                    : _content(context, service, snapshot, now),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _firstLoad(ExamScheduleService service) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final failed = service.error != null;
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
                color: failed ? colors.errorContainer : colors.primaryContainer,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(
                failed
                    ? Icons.event_busy_rounded
                    : Icons.event_available_rounded,
                size: 30,
                color: failed
                    ? colors.onErrorContainer
                    : colors.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              failed ? '暂时无法获取考试安排' : '正在读取考试安排',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              failed ? service.error! : '正在通过学校门户查询本学期考试时间、考场与座位',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            if (!failed && service.loading) ...[
              const SizedBox(height: 22),
              const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
            ],
            if (failed) ...[
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: service.loading
                    ? null
                    : () => _refresh(announce: true),
                icon: const Icon(Icons.sync_rounded),
                label: const Text('重新同步'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    ExamScheduleService service,
    ExamScheduleSnapshot snapshot,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final partition = partitionExamSchedule(snapshot, now);
    final fetched = snapshot.fetchedAt.toLocal();
    return [
      if (service.error case final error?) ...[
        _RefreshErrorBanner(
          message: error,
          busy: service.loading,
          onRetry: () => _refresh(announce: true),
        ),
        const SizedBox(height: 14),
      ],
      _HeroCard(snapshot: snapshot, partition: partition, now: now),
      const SizedBox(height: 26),
      _SectionTitle(title: '待考安排', trailing: '${partition.upcoming.length} 场'),
      const SizedBox(height: 10),
      if (partition.upcoming.isEmpty)
        _EmptyUpcoming(hasAny: snapshot.items.isNotEmpty)
      else
        for (var i = 0; i < partition.upcoming.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _ExamCard(item: partition.upcoming[i], now: now, showStatus: true),
        ],
      if (partition.past.isNotEmpty) ...[
        const SizedBox(height: 18),
        _PastExams(
          key: PageStorageKey(
            'past-exams-${snapshot.fetchedAt.toIso8601String()}',
          ),
          items: partition.past,
          now: now,
        ),
      ],
      const SizedBox(height: 26),
      Center(
        child: Text(
          '更新于 ${DateFormat('M月d日 HH:mm').format(fetched)} · 下拉可重新同步',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ),
    ];
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.snapshot,
    required this.partition,
    required this.now,
  });

  final ExamScheduleSnapshot snapshot;
  final ExamSchedulePartition partition;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = colors.onPrimary;
    final next = partition.next;
    final dark = theme.brightness == Brightness.dark;
    final endColor = Color.lerp(
      colors.primary,
      dark ? Colors.white : Colors.black,
      dark ? .16 : .2,
    )!;
    final term = snapshot.termLabel.isEmpty ? '本学期考试' : snapshot.termLabel;

    Widget meta(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: foreground.withValues(alpha: .86)),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: foreground.withValues(alpha: .92),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );

    final time = next == null ? '' : examTimeRange(next);
    final place = next == null
        ? ''
        : [next.campus, next.room].where((s) => s.isNotEmpty).join(' · ');
    final title = next == null
        ? ''
        : (next.courseName.isNotEmpty
              ? next.courseName
              : (next.examName.isNotEmpty ? next.examName : '待考课程'));

    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.primary, endColor],
        ),
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: dark ? .16 : .22),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.event_note_rounded, size: 18, color: foreground),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  term,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (next != null) ...[
            Text(
              examCountdownLabel(next, now),
              style: theme.textTheme.headlineSmall?.copyWith(
                color: foreground,
                fontSize: 34,
                height: 1.08,
                fontWeight: FontWeight.w800,
                letterSpacing: -.8,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w700,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 8,
              children: [
                meta(
                  Icons.calendar_today_rounded,
                  [
                    examDateLabel(next),
                    examWeekdayLabel(next),
                  ].where((s) => s.isNotEmpty).join(' '),
                ),
                if (time.isNotEmpty) meta(Icons.schedule_rounded, time),
                if (place.isNotEmpty) meta(Icons.place_outlined, place),
                if (next.seatNumber.isNotEmpty)
                  meta(Icons.event_seat_outlined, '${next.seatNumber} 号座'),
              ],
            ),
          ] else ...[
            Text(
              '暂无待考安排',
              style: theme.textTheme.headlineSmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              snapshot.items.isEmpty ? '学校门户暂未发布本学期考试' : '当前学期的考试均已结束',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: foreground.withValues(alpha: .88),
              ),
            ),
          ],
          if (snapshot.items.isNotEmpty) ...[
            const SizedBox(height: 18),
            Divider(
              height: 1,
              color: foreground.withValues(alpha: .2),
              thickness: 1,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 18,
              runSpacing: 6,
              children: [
                for (final label in [
                  '待考 ${partition.upcoming.length} 场',
                  '今日 ${partition.todayCount} 场',
                  '已结束 ${partition.past.length} 场',
                ])
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: foreground.withValues(alpha: .9),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.titleLarge),
          ),
        ),
        if (trailing case final text?)
          Text(
            text,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    );
  }
}

class _EmptyUpcoming extends StatelessWidget {
  const _EmptyUpcoming({required this.hasAny});
  final bool hasAny;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        children: [
          Icon(
            Icons.free_cancellation_outlined,
            size: 30,
            color: colors.primary,
          ),
          const SizedBox(height: 10),
          Text('暂无待考课程', style: theme.textTheme.titleMedium),
          const SizedBox(height: 5),
          Text(
            hasAny ? '所有已公布的考试都已结束' : '学校发布考试后会显示在这里',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({
    required this.item,
    required this.now,
    required this.showStatus,
  });

  final ExamScheduleItem item;
  final DateTime now;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final today = showStatus && examDaysLeft(item, now) == 0;
    final title = item.courseName.isNotEmpty
        ? item.courseName
        : (item.examName.isNotEmpty ? item.examName : '未命名考试');
    final showExamName = item.examName.isNotEmpty && item.examName != title;
    final time = examTimeRange(item);
    final location = [
      item.campus,
      item.room,
    ].where((s) => s.isNotEmpty).join(' · ');
    final muted = colors.onSurfaceVariant;

    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 17, color: today ? colors.primary : muted),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurface,
                height: 1.35,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: today
          ? Color.alphaBlend(
              colors.primaryContainer.withValues(alpha: .5),
              colors.surfaceContainerLowest,
            )
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(
          color: today
              ? colors.primary.withValues(alpha: .35)
              : colors.outlineVariant.withValues(alpha: .55),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _DateBadge(item: item, highlighted: today),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                          ),
                        ),
                      ),
                      if (showStatus) ...[
                        const SizedBox(width: 8),
                        _CountdownPill(item: item, now: now),
                      ],
                    ],
                  ),
                  if (showExamName)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        item.examName,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  if (time.isNotEmpty) line(Icons.schedule_rounded, time),
                  if (location.isNotEmpty) line(Icons.place_outlined, location),
                  if (item.seatNumber.isNotEmpty)
                    line(Icons.event_seat_outlined, '${item.seatNumber} 号座'),
                  if (item.classes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 9),
                      child: Text(
                        item.classes,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                          height: 1.35,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateBadge extends StatelessWidget {
  const _DateBadge({required this.item, required this.highlighted});

  final ExamScheduleItem item;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = highlighted ? colors.onPrimary : colors.onSurface;
    final date = examDateLabel(item);
    final weekday = examWeekdayLabel(item);
    final known = item.startTime != null;
    return Container(
      width: 66,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
      decoration: BoxDecoration(
        color: highlighted ? colors.primary : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              date,
              style: theme.textTheme.titleMedium?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ),
              maxLines: 1,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            known ? weekday : '日期未定',
            style: theme.textTheme.labelSmall?.copyWith(
              color: foreground.withValues(alpha: .8),
              fontWeight: FontWeight.w600,
              fontSize: known ? null : 10,
            ),
            maxLines: 1,
          ),
        ],
      ),
    );
  }
}

class _CountdownPill extends StatelessWidget {
  const _CountdownPill({required this.item, required this.now});

  final ExamScheduleItem item;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final days = examDaysLeft(item, now);
    final today = days == 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: today ? colors.primary : colors.secondaryContainer,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        examCountdownLabel(item, now),
        style: theme.textTheme.labelSmall?.copyWith(
          color: today ? colors.onPrimary : colors.onSecondaryContainer,
          fontWeight: FontWeight.w700,
          height: 1.25,
        ),
      ),
    );
  }
}

class _PastExams extends StatelessWidget {
  const _PastExams({super.key, required this.items, required this.now});

  final List<ExamScheduleItem> items;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 18),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          iconColor: colors.onSurfaceVariant,
          collapsedIconColor: colors.onSurfaceVariant,
          title: Text('已结束', style: theme.textTheme.titleMedium),
          subtitle: Text(
            '${items.length} 场',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _ExamCard(item: items[i], now: now, showStatus: false),
            ],
          ],
        ),
      ),
    );
  }
}

class _RefreshErrorBanner extends StatelessWidget {
  const _RefreshErrorBanner({
    required this.message,
    required this.busy,
    required this.onRetry,
  });

  final String message;
  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: colors.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onErrorContainer,
                height: 1.35,
              ),
            ),
          ),
          TextButton(
            onPressed: busy ? null : onRetry,
            style: TextButton.styleFrom(
              foregroundColor: colors.onErrorContainer,
            ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
