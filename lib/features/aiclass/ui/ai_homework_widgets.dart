import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ui/app_ui.dart';
import '../domain/ai_notice.dart';

String aiPublishedLabel(DateTime? value, DateTime now) {
  if (value == null) return '';
  final local = value.toLocal();
  final current = now.toLocal();
  if (DateUtils.isSameDay(local, current)) {
    return '今天 ${DateFormat('HH:mm').format(local)}';
  }
  if (local.year == current.year) {
    return DateFormat('M月d日 HH:mm').format(local);
  }
  return DateFormat('yyyy年M月d日 HH:mm').format(local);
}

String formatAiDateTime(DateTime value) {
  final local = value.toLocal();
  final now = DateTime.now();
  if (local.year == now.year) {
    return DateFormat('M月d日 HH:mm').format(local);
  }
  return DateFormat('yyyy年M月d日 HH:mm').format(local);
}

/// 作业通知的截止状态；普通通知不显示标签。
class AiDueBadge extends StatelessWidget {
  const AiDueBadge({super.key, required this.notice, required this.now});

  final AiNotice notice;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final due = notice.dueAt?.toLocal();
    if (due == null) {
      if (!notice.isHomework) return const SizedBox.shrink();
      return StatusBadge(
        label: '作业通知',
        background: colors.primaryContainer,
        foreground: colors.onPrimaryContainer,
      );
    }
    final time = formatAiDateTime(due);
    if (!due.isAfter(now.toLocal())) {
      return StatusBadge(
        label: '已截止 · $time',
        background: colors.errorContainer,
        foreground: colors.onErrorContainer,
      );
    }
    if (due.difference(now.toLocal()) <= const Duration(hours: 24)) {
      return StatusBadge(
        label: '即将截止 · $time',
        background: colors.tertiaryContainer,
        foreground: colors.onTertiaryContainer,
      );
    }
    return StatusBadge(
      label: '截止 $time',
      background: colors.secondaryContainer,
      foreground: colors.onSecondaryContainer,
    );
  }
}

class AiNoticeImageView extends StatelessWidget {
  const AiNoticeImageView({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: colors.surfaceContainerHighest.withValues(alpha: .45),
        child: InkWell(
          onTap: () => showAiImageViewer(context, url),
          child: Image.network(
            url,
            width: double.infinity,
            fit: BoxFit.contain,
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              final total = progress.expectedTotalBytes;
              return SizedBox(
                height: 220,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          value: total == null
                              ? null
                              : progress.cumulativeBytesLoaded / total,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '正在加载图片',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              );
            },
            errorBuilder: (context, error, stackTrace) => SizedBox(
              height: 168,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.broken_image_outlined,
                      color: colors.onSurfaceVariant,
                      size: 30,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '图片加载失败',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showAiImageViewer(BuildContext context, String url) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black,
    builder: (dialogContext) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: Center(
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return const SizedBox.square(
                        dimension: 30,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white70,
                        ),
                      );
                    },
                    errorBuilder: (context, error, stackTrace) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white70,
                          size: 36,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '图片加载失败',
                          style: Theme.of(dialogContext).textTheme.bodyMedium
                              ?.copyWith(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: '关闭图片',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
