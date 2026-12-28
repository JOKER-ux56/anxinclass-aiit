import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import '../../core/widgets/planner_bridge.dart';
import '../aiclass/domain/ai_notice.dart';
import '../schedule/cat_profile.dart';
import 'ai_homework_task.dart';
import 'sports_attendance_task.dart';
import 'task_images.dart';
import 'task_model.dart';
import '../sports/domain/sports_attendance.dart';

typedef TaskSession = ({String key, int revision});

bool _rolloverWeekly(List<TaskItem> list, DateTime now) {
  var changed = false;
  // Leave an overdue occurrence actionable. Once another week falls due,
  // detach the missed one from the recurring series.
  for (var i = 0; i < list.length; i++) {
    var task = list[i];
    if (!task.weekly) continue;
    while (task.due.isBefore(now)) {
      final next = task.nextWeek();
      if (next.due.isAfter(now)) break;
      list.add(task.occurrence());
      list[i] = task = next;
      changed = true;
    }
  }
  return changed;
}

void _sortTasks(List<TaskItem> list) {
  list.sort((a, b) {
    if (a.done != b.done) return a.done ? 1 : -1;
    final order = a.done
        ? b.completedAt!.compareTo(a.completedAt!)
        : a.due.compareTo(b.due);
    if (order != 0) return order;
    final priority = b.priority.index.compareTo(a.priority.index);
    return priority == 0 ? a.id.compareTo(b.id) : priority;
  });
}

class TaskStore extends ChangeNotifier {
  TaskStore(
    this.settings, {
    this.publish = publishTasks,
    this.clock = DateTime.now,
    TaskImages? attachments,
  }) : images = attachments ?? _images;

  static final _instances = Expando<TaskStore>();
  static final _images = TaskImages();
  static const _prefix = 'tasks.v1.';
  static TaskStore of(SettingsStore settings) =>
      _instances[settings] ??= TaskStore(settings);

  final SettingsStore settings;
  final Future<void> Function(List<Map<String, dynamic>>) publish;
  final DateTime Function() clock;
  final TaskImages images;
  TaskSession? _loaded;
  List<TaskItem> _items = const [];
  bool _failed = false;
  Future<void>? _loading;

  TaskSession get session => (
    key: settings.isConfigured
        ? '$_prefix${sha256.convert(utf8.encode(settings.account.trim()))}'
        : '',
    revision: settings.revision,
  );
  bool get ready => _loaded == session;
  bool get failed => ready && _failed;
  List<TaskItem> get items => ready ? _items : const [];

  Future<void> ensureLoaded() async {
    while (!ready) {
      await (_loading ??= sync().whenComplete(() => _loading = null));
    }
  }

  static List<TaskItem> _read(SharedPreferences prefs, String key) {
    if (key.isEmpty || !prefs.containsKey(key)) return [];
    final data = jsonDecode(prefs.getString(key)!) as List;
    return data
        .map((e) => TaskItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _clean(SharedPreferences prefs) async {
    if (!images.supported) return;
    final referenced = <String>{};
    try {
      for (final key in prefs.getKeys().where(
        (key) => key.startsWith(_prefix),
      )) {
        for (final task in _read(prefs, key)) {
          referenced.addAll(task.attachments);
        }
      }
    } catch (_) {
      // A damaged account might still own images. Keep its data recoverable.
      return;
    }
    await images.clean(referenced);
  }

  Future<void> discardDraft(Iterable<String> names) async {
    if (names.isEmpty) return;
    images.release(names);
    try {
      await withCacheLock(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        await _clean(prefs);
      });
    } catch (_) {
      // Retry abandoned copies on resume.
    }
  }

  Future<void> sync() async {
    try {
      await _update();
    } catch (_) {
      // Never show or publish the last account's data after a read failure.
      _loaded = session;
      _items = const [];
      _failed = true;
      notifyListeners();
      await publish(const []);
    }
  }

  Future<void> save(TaskSession owner, TaskItem item, {TaskItem? original}) {
    if (item.origin == TaskOrigin.sportsAttendance ||
        original?.origin == TaskOrigin.sportsAttendance) {
      return Future.error(StateError('体育考勤任务为只读，请在学校体育平台完成'));
    }
    return _update(
      owner: owner,
      original: original,
      change: (list) {
        if ((original != null && original.id != item.id) ||
            list.any((e) => e.id == item.id) ||
            item.images.any((name) => !TaskImages.valid(name)) ||
            item.documents.any((name) => !TaskImages.validDocument(name))) {
          throw StateError('待办数据无效');
        }
        list.add(item);
      },
    );
  }

  Future<void> delete(TaskSession owner, TaskItem original) {
    if (original.origin == TaskOrigin.aiClassroom) {
      return Future.error(StateError('AI课堂作业不可删除'));
    }
    if (original.origin == TaskOrigin.sportsAttendance) {
      return Future.error(StateError('体育考勤任务为只读，请在学校体育平台完成'));
    }
    return _update(owner: owner, original: original, change: (_) {});
  }

  Future<void> postpone(TaskSession owner, TaskItem original, DateTime due) =>
      save(owner, original.postponed(due), original: original);

  Future<void> toggle(TaskSession owner, TaskItem original) async {
    if (original.origin == TaskOrigin.sportsAttendance) {
      throw StateError('体育考勤任务为只读，请在学校体育平台完成');
    }
    late TaskItem completed;
    await _update(
      owner: owner,
      original: original,
      change: (list) {
        completed = original.occurrence(
          completed: original.done ? null : clock(),
        );
        list.add(completed);
        if (original.weekly) list.add(original.nextWeek());
      },
    );
    if (owner == session && !original.done) {
      try {
        // Archive IDs survive reopening. The active weekly ID is reused.
        await rewardTask(settings, completed.occurrence());
      } catch (_) {
        // The task was already committed. Reward failures are independent.
      }
    }
  }

  /// 用体育考勤平台的完整快照覆盖本账号的体育任务镜像。
  ///
  /// 仅影响 `sportsAttendance` 来源：本地待办和 AI 课堂作业保持原样；
  /// 平台移除的任务随之移除，完成状态与进度始终以平台返回为准。
  Future<void> importSportsAttendance(
    Iterable<SportsAttendanceTask> tasks, {
    TaskSession? owner,
  }) => withCacheLock(() async {
    final current = session;
    if (current.key.isEmpty || (owner != null && owner != current)) {
      throw StateError('账号已变化');
    }
    if (_loaded != null && _loaded!.key != current.key) {
      await publish(const []);
    }
    final now = clock();
    final incoming = <String, SportsAttendanceTask>{};
    for (final task in tasks) {
      final key = task.key.trim();
      if (key.isEmpty) continue;
      incoming.putIfAbsent(key, () => task);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final before = _read(prefs, current.key);
    final previousSports = <String, TaskItem>{
      for (final task in before)
        if (task.origin == TaskOrigin.sportsAttendance) task.id: task,
    };
    final next = <TaskItem>[
      for (final task in before)
        if (task.origin != TaskOrigin.sportsAttendance) task,
    ];
    for (final item in incoming.values) {
      final id = sportsAttendanceTaskId(item.key);
      next.add(
        sportsAttendanceTask(item, syncedAt: now, previous: previousSports[id]),
      );
    }
    _sortTasks(next);
    final changed = jsonEncode(next) != jsonEncode(before);
    if (changed && !await prefs.setString(current.key, jsonEncode(next))) {
      throw StateError('保存失败');
    }
    _items = List.unmodifiable(next);
    _loaded = current;
    _failed = false;
    notifyListeners();
    await publish([
      for (final task in _items)
        if (!task.done) task.projection(),
    ]);
  });

  /// Mirrors AI Classroom homework into this account's tasks. Existing local
  /// edits, priorities, subtasks and completion state always win; the only
  /// automatic update is filling in a previously unknown deadline once the
  /// AI notice detail supplies it.
  Future<void> importAiHomework(
    Iterable<AiNotice> notices, {
    TaskSession? owner,
  }) => withCacheLock(() async {
    final current = session;
    if (current.key.isEmpty || (owner != null && owner != current)) {
      throw StateError('账号已变化');
    }
    if (_loaded != null && _loaded!.key != current.key) {
      await publish(const []);
    }
    final now = clock();
    final incoming = <String, TaskItem>{};
    for (final notice in notices) {
      if (!notice.isHomework || notice.key.trim().isEmpty) continue;
      final candidate = aiHomeworkTask(notice, syncedAt: now);
      final prior = incoming[candidate.id];
      if (prior == null || (!prior.dueKnown && candidate.dueKnown)) {
        incoming[candidate.id] = candidate;
      }
    }
    if (incoming.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final list = _read(prefs, current.key);
    var changed = false;
    for (final candidate in incoming.values) {
      final index = list.indexWhere((task) => task.id == candidate.id);
      if (index < 0) {
        list.add(candidate);
        changed = true;
        continue;
      }
      final existing = list[index];
      if (existing.origin == TaskOrigin.aiClassroom &&
          !existing.dueKnown &&
          !existing.done &&
          candidate.dueKnown) {
        list[index] = existing.withKnownDeadline(candidate.due);
        changed = true;
      }
    }
    if (!changed && ready && !_failed) return;
    changed = _rolloverWeekly(list, now) || changed;
    _sortTasks(list);
    if (changed && !await prefs.setString(current.key, jsonEncode(list))) {
      throw StateError('保存失败');
    }
    _items = List.unmodifiable(list);
    _loaded = current;
    _failed = false;
    notifyListeners();
    await publish([
      for (final task in _items)
        if (!task.done) task.projection(),
    ]);
  });

  // Serialize reads, writes and projection with account changes. Check both
  // the editor's session and the original version to prevent stale/double taps.
  Future<void> _update({
    TaskSession? owner,
    TaskItem? original,
    void Function(List<TaskItem>)? change,
  }) => withCacheLock(() async {
    final current = session;
    if (owner != null && (owner != current || current.key.isEmpty)) {
      throw StateError('账号已变化');
    }
    if (_loaded != null &&
        _loaded!.key != current.key &&
        current.key.isNotEmpty) {
      await publish(const []);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final list = _read(prefs, current.key);
    if (original != null) {
      final index = list.indexWhere((task) => task.id == original.id);
      if (index < 0 || jsonEncode(list[index]) != jsonEncode(original)) {
        throw StateError('待办已更新');
      }
      list.removeAt(index);
    }
    change?.call(list);
    var changed = change != null;
    final now = clock();
    changed = _rolloverWeekly(list, now) || changed;
    _sortTasks(list);
    if (changed && !await prefs.setString(current.key, jsonEncode(list))) {
      throw StateError('保存失败');
    }
    _items = List.unmodifiable(list);
    _loaded = current;
    _failed = false;
    notifyListeners();
    await publish([
      for (final task in list)
        if (!task.done) task.projection(),
    ]);
    if (change == null || original?.attachments.isNotEmpty == true) {
      await _clean(prefs);
    }
  });
}
