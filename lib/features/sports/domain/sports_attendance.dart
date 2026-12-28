/// 体育考勤平台返回的活动状态。
///
/// `checkState` 只用于体育考勤任务，与签到接口的 `checkState` 不是同一语义。
enum SportsAttendanceState { active, completed, unknown }

/// 自主练习考勤任务（只读镜像，数据以学校体育考勤平台为准）。
class SportsAttendanceTask {
  SportsAttendanceTask({
    required String key,
    required String title,
    required this.requiredMinutes,
    required this.completedMinutes,
    required this.state,
    this.deadline,
    this.rawCheckState = '',
  }) : key = key.trim(),
       title = title.trim().isEmpty ? '自主练习任务' : title.trim() {
    if (this.key.isEmpty) throw const FormatException('体育考勤任务缺少标识');
  }

  final String key;
  final String title;
  final int requiredMinutes;
  final int completedMinutes;
  final SportsAttendanceState state;
  final DateTime? deadline;
  final String rawCheckState;

  bool get isActive => state == SportsAttendanceState.active;
  bool get isCompleted => state == SportsAttendanceState.completed;

  int get remainingMinutes {
    final left = requiredMinutes - completedMinutes;
    return left > 0 ? left : 0;
  }

  double get progress {
    if (requiredMinutes <= 0) return completedMinutes > 0 ? 1 : 0;
    final value = completedMinutes / requiredMinutes;
    return value < 0 ? 0 : (value > 1 ? 1 : value);
  }

  String get progressLabel {
    if (requiredMinutes > 0) {
      return '已记录 $completedMinutes/$requiredMinutes 分钟';
    }
    return completedMinutes > 0 ? '已记录 $completedMinutes 分钟' : '';
  }

  Map<String, dynamic> toCacheJson() => {
    'key': key,
    'title': title,
    'requiredMinutes': requiredMinutes,
    'completedMinutes': completedMinutes,
    'state': state.name,
    'deadline': deadline?.millisecondsSinceEpoch,
    'rawCheckState': rawCheckState,
  };

  factory SportsAttendanceTask.fromCacheJson(Map<String, dynamic> json) {
    final deadline = json['deadline'];
    return SportsAttendanceTask(
      key: '${json['key'] ?? ''}',
      title: '${json['title'] ?? ''}',
      requiredMinutes: (json['requiredMinutes'] as num?)?.toInt() ?? 0,
      completedMinutes: (json['completedMinutes'] as num?)?.toInt() ?? 0,
      state: SportsAttendanceState.values.firstWhere(
        (value) => value.name == '${json['state'] ?? ''}',
        orElse: () => SportsAttendanceState.unknown,
      ),
      deadline: deadline is num
          ? DateTime.fromMillisecondsSinceEpoch(deadline.toInt())
          : null,
      rawCheckState: '${json['rawCheckState'] ?? ''}',
    );
  }
}
