import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart' show AppVersion;
import '../../core/update/apk_installer.dart';
import '../../core/update/update_settings.dart';
import '../../core/update/update_source.dart';
import '../../data/update_service.dart';
import 'update_dialog.dart';

bool _checking = false;
int _manualRequest = 0;

Future<void> checkAutomaticUpdate(BuildContext context) async {
  if (_checking ||
      updateDialogOpen ||
      (!AppVersion.isIOS && !ApkInstaller.supported)) {
    return;
  }
  _checking = true;
  final request = _manualRequest;
  final service = UpdateService();
  try {
    if (AppVersion.isIOS) {
      final settings = await UpdateSettings.load();
      if (!settings.automatic) return;
      final current = await service.currentVersion();
      final info = await service.fetchIOSLatest(route: settings.route);
      if (request == _manualRequest &&
          context.mounted &&
          settings.shouldPrompt(info.versionCode) &&
          info.availableFor(current)) {
        await showIOSUpdateDialog(context, info, current, settings);
      }
      return;
    }
    // Reconcile work and clean installed/expired packages even with prompts off.
    final task = await ApkInstaller.status();
    final settings = await UpdateSettings.load();
    if (!settings.automatic || task?.active == true) return;
    final current = await service.currentVersion();
    UpdateInfo info;
    UpdateDownload? download = task;
    String? warning;
    if (task?.ready == true) {
      info = _taskInfo(task!, settings);
    } else if (task != null && task.state == 'failed') {
      info = _taskInfo(task, settings);
    } else {
      info = await settings.fetch(service, current);
      if (request != _manualRequest || !context.mounted) return;
      try {
        await ApkInstaller.start(info, settings.source!);
        download = await ApkInstaller.status();
      } on Object catch (error) {
        warning =
            '自动下载未能启动：${error is UpdateException ? error.message : '请稍后重试'}';
      }
      if (request != _manualRequest || !context.mounted) return;
    }
    if (request != _manualRequest ||
        !context.mounted ||
        updateDialogOpen ||
        !settings.shouldPrompt(info.versionCode) ||
        info.versionCode <= current.code) {
      return;
    }
    await showUpdateDialog(
      context,
      info.forUpgradeFrom(current.name),
      download: download,
      warning: warning,
    );
  } catch (_) {
    // Startup checks are best effort. Manual checks report failures.
  } finally {
    service.close();
    _checking = false;
  }
}

UpdateInfo _taskInfo(UpdateDownload task, UpdateSettings settings) {
  final cached = settings.cached;
  return cached != null && task.info.samePackage(cached) ? cached : task.info;
}

/// Used by both Settings and the newclass://update deep link.
Future<void> openUpdateCenter(BuildContext context) =>
    _open(context, history: false);

Future<void> _open(BuildContext context, {required bool history}) async {
  if (updateDialogOpen) return;
  final request = ++_manualRequest;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final service = UpdateService();
  try {
    final settings = await UpdateSettings.load();
    if (AppVersion.isIOS) {
      if (!context.mounted || request != _manualRequest) return;
      if (history) {
        await showIOSHistory(context, settings.route);
        return;
      }
      final current = await service.currentVersion();
      if (!context.mounted || request != _manualRequest) return;
      messenger?.showSnackBar(const SnackBar(content: Text('正在检查更新…')));
      final IOSUpdateInfo info;
      try {
        info = await service.fetchIOSLatest(route: settings.route);
      } finally {
        if (request == _manualRequest && messenger?.mounted == true) {
          messenger!.hideCurrentSnackBar();
        }
      }
      if (context.mounted && request == _manualRequest) {
        await showIOSUpdateDialog(context, info, current, settings);
      }
      return;
    }
    final task = await ApkInstaller.status();
    final current = await service.currentVersion();
    if (!context.mounted || request != _manualRequest) return;
    final settingsSource = settings.source;
    if (!history && task != null && (task.active || task.ready)) {
      await showUpdateDialog(
        context,
        _taskInfo(task, settings).forUpgradeFrom(current.name),
        download: task,
      );
      return;
    }
    UpdateInfo? info = history ? settings.cached : null;
    String? warning;
    if (info == null) {
      messenger?.showSnackBar(const SnackBar(content: Text('正在检查更新…')));
      try {
        // Locally installed builds can be ahead of the published changelog.
        if (history) {
          if (settingsSource == null) {
            throw const UpdateException('尚未配置更新源，请填写 GitHub 仓库（owner/repo）');
          }
          info = await service.fetchLatestFrom(settingsSource);
        } else {
          info = await settings.fetch(service, current);
        }
      } on UpdateException catch (error) {
        if (task == null) {
          rethrow;
        }
        info = _taskInfo(task, settings);
        warning = '${error.message}。显示上次任务';
      } finally {
        if (request == _manualRequest && messenger?.mounted == true) {
          messenger!.hideCurrentSnackBar();
        }
      }
    }
    if (!context.mounted || request != _manualRequest) return;
    if (history) {
      await showReleaseHistory(context, info);
    } else {
      final newer = info.versionCode > current.code;
      await showUpdateDialog(
        context,
        newer ? info.forUpgradeFrom(current.name) : info,
        download: task,
        available: newer,
        warning: warning,
      );
    }
  } catch (error) {
    if (context.mounted && request == _manualRequest) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            error is UpdateException ? error.message : '检查更新失败，请稍后重试',
          ),
        ),
      );
    }
  } finally {
    service.close();
  }
}

class UpdatePreferences extends StatefulWidget {
  const UpdatePreferences({super.key});
  @override
  State<UpdatePreferences> createState() => _UpdatePreferencesState();
}

class _UpdatePreferencesState extends State<UpdatePreferences> {
  final _settings = UpdateSettings.load();

  Future<void> _clear() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清理安装包？'),
        content: const Text('删除已下载的安装包和未完成的分段。下载中请先取消任务。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    String message = '已清理更新缓存';
    try {
      await ApkInstaller.clear();
    } catch (error) {
      message = error is UpdateException ? error.message : '暂时无法清理';
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<UpdateSettings>(
    future: _settings,
    builder: (context, snapshot) {
      final settings = snapshot.data;
      if (settings == null) return const SizedBox.shrink();
      return ValueListenableBuilder<int>(
        valueListenable: UpdateSettings.changes,
        builder: (context, _, _) => Column(
          children: [
            SwitchListTile(
              title: Text(ApkInstaller.supported ? '自动检查并下载更新' : '自动检查更新'),
              subtitle: Text(
                ApkInstaller.supported
                    ? '启动或回到应用时检查新版本并后台下载，安装前由系统确认'
                    : '启动时提醒新版本，手动检查不受影响',
              ),
              value: settings.automatic,
              onChanged: settings.setAutomatic,
            ),
            if (settings.skipped != null)
              ListTile(
                title: Text('已跳过构建 ${settings.skipped}'),
                subtitle: const Text('点按恢复提醒'),
                onTap: () => settings.skip(null),
              ),
            if (ApkInstaller.supported)
              ListTile(
                title: const Text('更新源'),
                subtitle: Text(_sourceLabel(settings)),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _editSource(settings),
              )
            else
              ListTile(
                title: const Text('更新线路'),
                subtitle: Text(settings.route.label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => chooseUpdateRoute(context, settings),
              ),
            ListTile(
              title: const Text('完整更新历史'),
              trailing: const Icon(Icons.history_rounded),
              onTap: () => _open(context, history: true),
            ),
            if (ApkInstaller.supported)
              ListTile(
                title: const Text('清理更新缓存'),
                trailing: const Icon(Icons.delete_outline_rounded),
                onTap: _clear,
              ),
          ],
        ),
      );
    },
  );

  String _sourceLabel(UpdateSettings settings) {
    final repository = settings.repository;
    if (repository == null) return '未配置，点按填写 GitHub 仓库';
    return settings.repositoryOverride == null
        ? '$repository · 内置'
        : repository;
  }

  Future<void> _editSource(UpdateSettings settings) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _RepositoryDialog(
        initial: settings.repository ?? '',
        builtIn: UpdateSource.builtIn?.repository,
      ),
    );
    if (value == null || !mounted) return;
    String message;
    try {
      await settings.selectRepository(value.isEmpty ? null : value);
      message = value.isEmpty ? '已清除自定义更新源' : '更新源已保存';
    } on Object catch (error) {
      message = error is UpdateException ? error.message : '保存更新源失败';
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

class _RepositoryDialog extends StatefulWidget {
  const _RepositoryDialog({required this.initial, required this.builtIn});
  final String initial;
  final String? builtIn;

  @override
  State<_RepositoryDialog> createState() => _RepositoryDialogState();
}

class _RepositoryDialogState extends State<_RepositoryDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _formatError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final value = _controller.text.trim();
    if (value.isNotEmpty && !UpdateSource.isValidRepository(value)) {
      setState(
        () => _formatError = '格式应为 owner/repo，例如 your-name/anxinclass',
      );
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('更新源'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '填写发布安小信安装包的 GitHub 仓库，应用会从该仓库的 latest Release 获取更新。',
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _controller,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: 'GitHub 仓库',
            hintText: 'owner/repo',
            helperText: widget.builtIn == null
                ? '留空将清除自定义更新源'
                : '留空使用内置源 ${widget.builtIn}',
            helperMaxLines: 2,
            errorText: _formatError,
            errorMaxLines: 2,
          ),
          onChanged: (_) {
            if (_formatError != null) {
              setState(() => _formatError = null);
            }
          },
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('保存')),
    ],
  );
}

class UpdateSettingsPage extends StatelessWidget {
  const UpdateSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('应用更新')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Card(child: const UpdatePreferences()),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: FilledButton.icon(
              onPressed: () => openUpdateCenter(context),
              icon: const Icon(Icons.system_update_alt_rounded),
              label: const Text('立即检查更新'),
            ),
          ),
        ],
      ),
    ),
  );
}
