import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart';
import '../../core/ui/app_ui.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('关于安小信课表')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  color: scheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
                    child: Column(
                      children: [
                        IconBadge(
                          icon: Icons.auto_stories_rounded,
                          size: 72,
                          radius: 24,
                          color: scheme.primary,
                          background: scheme.surfaceContainerLowest,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '安小信课表',
                          style: theme.textTheme.headlineMedium?.copyWith(
                            color: scheme.onPrimaryContainer,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '安徽信息工程学院 · 课表与学习助手',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FutureBuilder<String>(
                          future: AppVersion.label(),
                          builder: (context, snapshot) => Text(
                            snapshot.data ?? '安小信课表',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const SectionLabel(text: '适配与来源'),
                const SizedBox(height: 10),
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      const _AboutRow(
                        icon: Icons.school_outlined,
                        label: '适用学校',
                        value: '安徽信息工程学院',
                      ),
                      const Divider(indent: 66, endIndent: 16),
                      const _AboutRow(
                        icon: Icons.code_rounded,
                        label: '开源上游',
                        value: 'adnogpu/newclass',
                      ),
                      const Divider(indent: 66, endIndent: 16),
                      const _AboutRow(
                        icon: Icons.gavel_outlined,
                        label: '上游许可证',
                        value: 'MIT License',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 17),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('关于这个版本', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text(
                          '安小信课表是基于 NewClass 开源项目改编的安徽信息工程学院适配版本，提供教务课表、考试安排、成绩与学习待办等功能。它不代表学校官方，也不保证第三方教务接口长期不变。',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.55,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '上游项目地址：https://github.com/adnogpu/newclass\n请遵循原项目的 MIT 许可证。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Center(
                  child: Text(
                    '学生独立开发 · 非官方应用',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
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

class _AboutRow extends StatelessWidget {
  const _AboutRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        children: [
          IconBadge(
            icon: icon,
            size: 38,
            radius: 12,
            color: scheme.primary,
            background: scheme.primary.withValues(alpha: 0.1),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: theme.textTheme.titleMedium)),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
