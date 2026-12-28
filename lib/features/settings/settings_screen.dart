import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_version.dart';
import '../../core/models/schedule_data.dart';
import '../../core/ui/app_ui.dart';
import '../../core/storage/settings_store.dart';
import '../../theme/appearance.dart';
import '../backup/backup.dart';
import '../schedule/cat_profile.dart';
import '../schedule/home_layout.dart';
import '../schedule/schedule_preferences.dart';
import '../update/update_preferences.dart';
import '../wallpaper/wallpaper.dart';
import 'diagnostics.dart';
import 'cache_management.dart';
import 'diagnostic_report.dart';
import 'about_page.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final Future<String> _versionLabel = AppVersion.label();
  bool _loggingOut = false;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final start = store.semesterStart;
    const separator = Divider(indent: 66, endIndent: 16);
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          const PageHeader(title: '设置'),
          const SizedBox(height: 20),
          _SettingsPanel(
            title: '教务登录',
            children: [
              _SettingsRow(
                icon: Icons.badge_outlined,
                label: '教务账号',
                value: store.account,
                onTap: () => _editAccount(context, store),
              ),
              separator,
              _SettingsRow(
                icon: Icons.lock_outline_rounded,
                label: '密码',
                value: store.password.isEmpty ? '' : '••••••••',
                onTap: () => _editPassword(context, store),
              ),
              separator,
              _SettingsRow(
                icon: Icons.logout_rounded,
                label: '退出登录',
                accent: scheme.error,
                labelColor: scheme.error,
                value: _loggingOut ? '正在退出…' : null,
                onTap: _loggingOut ? () {} : _confirmLogout,
              ),
            ],
          ),
          const SizedBox(height: 22),
          _SettingsPanel(
            title: '学期',
            children: [
              _SettingsRow(
                icon: Icons.calendar_today_outlined,
                accent: scheme.secondary,
                label: '开学日期',
                value: start == null
                    ? ''
                    : DateFormat('yyyy.MM.dd').format(start),
                onTap: () => _pickSemesterStart(context, store),
              ),
              _SemesterInfo(schedule: store.schedule),
            ],
          ),
          const SizedBox(height: 22),
          const AppearancePreferences(),
          const SizedBox(height: 22),
          _SettingsPanel(
            title: '个性化与课表',
            children: [
              _SettingsRow(
                icon: Icons.dashboard_customize_outlined,
                label: '自定义今日主页',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const HomeLayoutPage(),
                  ),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.tune_rounded,
                label: '课表偏好与学期存档',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const SchedulePreferencesPage(),
                  ),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.wallpaper_outlined,
                label: '背景与课表壁纸',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const WallpaperPage(),
                  ),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.pets_outlined,
                label: '猫咪小屋',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const CatProfilePage(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _SettingsPanel(
            title: '数据与诊断',
            children: [
              _SettingsRow(
                icon: Icons.qr_code_rounded,
                label: '备份与恢复',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const BackupPage()),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.cleaning_services_outlined,
                label: '缓存管理',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const CacheManagementPage(),
                  ),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.article_outlined,
                label: '导出诊断报告',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const DiagnosticReportPage(),
                  ),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.monitor_heart_outlined,
                label: '后台运行与刷新诊断',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const DiagnosticsPage(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          _SettingsPanel(
            title: '应用版本',
            children: [
              FutureBuilder<String>(
                future: _versionLabel,
                builder: (context, snapshot) => _SettingsRow(
                  icon: Icons.info_outline_rounded,
                  label: '当前版本',
                  value: snapshot.data ?? 'newclass',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => const AboutPage()),
                  ),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.system_update_alt_rounded,
                label: '应用更新',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const UpdateSettingsPage(),
                  ),
                ),
              ),
              separator,
              _SettingsRow(
                icon: Icons.info_outline_rounded,
                label: '关于安小信课表',
                value: '开源项目改编',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const AboutPage()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmLogout() async {
    if (_loggingOut) return;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _SettingsSheet(
        title: '要退出当前教务账号吗？',
        icon: Icons.logout_rounded,
        action: '确认退出',
        onPressed: () => Navigator.of(sheetContext).pop(true),
        child: const Text('退出后将清除本机保存的教务密码、会话与当前显示的数据，重新登录后才能同步。'),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loggingOut = true);
    try {
      await context.read<SettingsStore>().logout();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loggingOut = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('退出登录失败，请重试')));
    }
  }

  Future<void> _editAccount(BuildContext context, SettingsStore store) async {
    final initial = store.account;
    final revision = store.revision;
    var account = initial;
    var password = '';
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => StatefulBuilder(
        builder: (sheet, refresh) {
          bool valid() =>
              account.isNotEmpty &&
              account != initial &&
              password.trim().isNotEmpty;
          void submit() {
            if (valid()) Navigator.pop(sheet, true);
          }

          return _SettingsSheet(
            title: '切换教务账号',
            icon: Icons.badge_outlined,
            onPressed: valid() ? submit : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: initial,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '教务账号'),
                  onChanged: (value) => refresh(() => account = value.trim()),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '新账号密码'),
                  onChanged: (value) => refresh(() => password = value),
                  onFieldSubmitted: (_) => submit(),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      if (store.revision != revision) throw StateError('教务账号已更改');
      await store.updateAccount(account, password: password);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('切换账号失败，请重试')));
      }
    }
  }

  Future<void> _editPassword(BuildContext context, SettingsStore store) async {
    final value = await _showTextEditor(
      context,
      title: '密码',
      initial: '',
      obscure: true,
      hint: '输入新密码',
      validator: (value) => value.isEmpty ? '请输入密码' : null,
    );
    if (value == null || !context.mounted) return;
    await store.updatePassword(value);
  }

  Future<void> _pickSemesterStart(
    BuildContext context,
    SettingsStore store,
  ) async {
    final now = DateTime.now();
    final initial = store.semesterStart ?? SemesterCalendar.mondayOf(now);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: '开学日期',
    );
    if (picked == null || !context.mounted) return;
    await store.setSemesterStart(picked);
  }

  Future<String?> _showTextEditor(
    BuildContext context, {
    required String title,
    required String initial,
    String? hint,
    bool obscure = false,
    bool numeric = false,
    required String? Function(String value) validator,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TextEditSheet(
        title: title,
        initial: initial,
        hint: hint,
        obscure: obscure,
        numeric: numeric,
        validator: validator,
      ),
    );
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 3, bottom: 12),
        child: SectionLabel(text: title),
      ),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ],
  );
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    this.value,
    required this.onTap,
    this.accent,
    this.labelColor,
  });

  final IconData icon;
  final String label;
  final String? value;
  final VoidCallback onTap;
  final Color? accent;
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = accent ?? scheme.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
        child: Row(
          children: [
            IconBadge(
              icon: icon,
              size: 38,
              radius: 12,
              color: color,
              background: color.withValues(alpha: 0.1),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 2,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: labelColor,
                    ),
                  ),
                  if (value case final value?)
                    Text(
                      value.isEmpty ? '未设置' : value,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 19, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

class _SemesterInfo extends StatelessWidget {
  const _SemesterInfo({required this.schedule});

  final ScheduleData? schedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = schedule;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: DefaultTextStyle(
          style: theme.textTheme.bodySmall!.copyWith(
            color: scheme.onSurfaceVariant,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('学期首日所在周为课表第 1 周'),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 10,
                runSpacing: 4,
                children: [
                  if (data != null && data.semester.isNotEmpty)
                    Text('学期 ${data.semester}'),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.sync_rounded,
                        size: 15,
                        color: data == null ? scheme.outline : scheme.secondary,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          data == null
                              ? '课表未同步'
                              : '同步于 ${DateFormat('M-d HH:mm').format(data.fetchedAt)}',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet({
    required this.title,
    required this.icon,
    required this.child,
    required this.onPressed,
    this.action = '保存',
  });

  final String title;
  final IconData icon;
  final Widget child;
  final VoidCallback? onPressed;
  final String action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconBadge(icon: icon, size: 36, radius: 11),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              child,
              const SizedBox(height: 20),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 12,
                overflowSpacing: 6,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  PrimaryButton(label: action, onPressed: onPressed),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextEditSheet extends StatefulWidget {
  const _TextEditSheet({
    required this.title,
    required this.initial,
    required this.obscure,
    required this.numeric,
    required this.validator,
    this.hint,
  });

  final String title;
  final String initial;
  final String? hint;
  final bool obscure;
  final bool numeric;
  final String? Function(String value) validator;

  @override
  State<_TextEditSheet> createState() => _TextEditSheetState();
}

class _TextEditSheetState extends State<_TextEditSheet> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _valid => widget.validator(_controller.text) == null;

  void _submit() {
    final error = widget.validator(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsSheet(
      title: widget.title,
      icon: widget.obscure
          ? Icons.lock_outline_rounded
          : widget.numeric
          ? Icons.meeting_room_outlined
          : Icons.badge_outlined,
      onPressed: _valid ? _submit : null,
      child: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: widget.obscure,
        keyboardType: widget.numeric ? TextInputType.number : null,
        inputFormatters: widget.numeric
            ? [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ]
            : null,
        decoration: InputDecoration(
          hintText: widget.hint,
          errorText: _error,
          errorMaxLines: 3,
        ),
        onChanged: (value) => setState(() {
          if (_error != null) _error = widget.validator(value);
        }),
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}
