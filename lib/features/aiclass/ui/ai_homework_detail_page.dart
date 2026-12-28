import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/ui/app_ui.dart';
import '../data/ai_class_api.dart';
import '../data/ai_class_store.dart';
import '../domain/ai_notice.dart';
import 'ai_homework_widgets.dart';

/// 通知详情：按 key 读取最新内容与原文图片，并写入本机已读状态。
class AiHomeworkDetailPage extends StatefulWidget {
  const AiHomeworkDetailPage({
    super.key,
    required this.noticeKey,
    this.now = DateTime.now,
  });

  final String noticeKey;
  final DateTime Function() now;

  @override
  State<AiHomeworkDetailPage> createState() => _AiHomeworkDetailPageState();
}

class _AiHomeworkDetailPageState extends State<AiHomeworkDetailPage> {
  AiClassStore? _store;
  bool _started = false;
  bool _loading = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = context.read<AiClassStore>();
  }

  void _maybeStart() {
    if (_started) return;
    final store = _store;
    if (store == null) return;
    final notice = _find(store);
    if (notice == null) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_load(store, notice));
    });
  }

  AiNotice? _find(AiClassStore store) {
    for (final item in store.messages) {
      if (item.key == widget.noticeKey) return item;
    }
    return null;
  }

  Future<void> _load(AiClassStore store, AiNotice notice) async {
    if (_loading) return;
    unawaited(store.markSeen(notice));
    if (notice.detailLoaded) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await store.loadDetail(notice);
      if (!mounted) return;
      setState(() => _loading = false);
    } on AiClassException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取通知详情失败，请稍后重试';
      });
    }
  }

  void _retry(AiClassStore store) {
    final notice = _find(store);
    if (notice == null || _loading) return;
    unawaited(_load(store, notice));
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AiClassStore>();
    final notice = _find(store);
    if (notice == null && !_loading) {
      _started = false;
    }
    _maybeStart();
    return Scaffold(
      appBar: AppBar(title: const Text('通知详情')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: notice == null
                ? _missing(context)
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                    children: _content(context, store, notice),
                  ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    AiClassStore store,
    AiNotice notice,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final now = widget.now();
    final content = notice.content.trim();
    final summary = notice.summary.trim();
    final body = notice.detailLoaded
        ? (content.isNotEmpty ? content : summary)
        : summary;
    final images = notice.images.isNotEmpty
        ? notice.images
        : (notice.detailLoaded && notice.thumbnailUrl.isNotEmpty
              ? [notice.thumbnailUrl]
              : const <String>[]);
    final source = notice.sourceName.trim();
    final published = aiPublishedLabel(notice.publishedAt, now);
    final meta = [source, published].where((part) => part.isNotEmpty).join(' · ');
    final due = notice.dueAt?.toLocal();
    final hasDetails = notice.detailLoaded;
    return [
      if (meta.isNotEmpty) ...[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(
              Icons.campaign_outlined,
              size: 17,
              color: colors.onSurfaceVariant,
            ),
            Text(
              meta,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
      ],
      Text(
        notice.displayTitle,
        style: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          height: 1.35,
        ),
      ),
      if (notice.isHomework || notice.dueAt != null) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AiDueBadge(notice: notice, now: now),
            if (notice.isHomework && due != null)
              Text(
                '截止时间 ${DateFormat('yyyy年M月d日 HH:mm').format(due)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ],
      const SizedBox(height: 20),
      Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.article_outlined,
                    size: 19,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '通知正文',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (body.isNotEmpty)
                Text(
                  body,
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.75),
                )
              else if (hasDetails)
                Text(
                  images.isEmpty ? '这条通知没有更多正文。' : '这条通知没有文字正文，请查看原文图片。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.5,
                  ),
                )
              else
                Text(
                  '正在读取通知正文…',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              if (_loading) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    const SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '正在加载通知全文…',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      if (_error case final error?) ...[
        const SizedBox(height: 12),
        _DetailError(
          message: error,
          onRetry: () => _retry(store),
        ),
      ],
      if (images.isNotEmpty) ...[
        const SizedBox(height: 22),
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Row(
            children: [
              Icon(
                Icons.image_outlined,
                size: 19,
                color: colors.primary,
              ),
              const SizedBox(width: 8),
              Text(
                '原文图片',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${images.length} 张',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        for (final (index, url) in images.indexed) ...[
          if (index > 0) const SizedBox(height: 12),
          AiNoticeImageView(
            key: ValueKey('ai-image-$index-$url'),
            url: url,
          ),
        ],
      ],
      if (notice.isHomework && due != null) ...[
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                store.notificationsEnabled
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_none_outlined,
                size: 19,
                color: store.notificationsEnabled
                    ? colors.tertiary
                    : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  store.notificationsEnabled
                      ? '已开启本机截止提醒：截止前 1 天、2 小时、30 分钟'
                      : '开启系统通知后，将在截止前 1 天、2 小时、30 分钟提醒',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 20),
      Center(
        child: Text(
          '内容来自 AI 课堂 · 仅支持阅读通知',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ),
    ];
  }

  Widget _missing(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 32),
      children: [
        Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: colors.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 30, 24, 26),
            child: Column(
              children: [
                IconBadge(
                  icon: Icons.notifications_off_outlined,
                  size: 56,
                  iconSize: 27,
                  radius: 19,
                  color: colors.onSurfaceVariant,
                  background: colors.surfaceContainerHighest.withValues(alpha: .6),
                ),
                const SizedBox(height: 16),
                Text(
                  '通知已不存在',
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  '这条通知可能已在同步后更新，请返回列表重试。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.5,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('返回列表'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DetailError extends StatelessWidget {
  const _DetailError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = colors.onErrorContainer;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            Icons.error_outline_rounded,
            color: foreground,
            size: 20,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '通知详情加载失败',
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
            onPressed: onRetry,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
