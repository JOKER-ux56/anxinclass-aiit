import 'dart:async';

/// 截止提醒遇到临时错误时的自动重试间隔。
///
/// 首次失败后只在第 2 秒、第 5 秒各重试一次，连首次共尝试三次。第二次
/// 重试仍失败就停止，不循环安排定时器，也不显示重试或失败提示。重试只在
/// 前台页面存活期间持有定时器；权限被拒绝时不会自动弹授权框，仍由用户
/// 点击“开启”发起系统授权。
const List<Duration> defaultReminderRetryDelays = <Duration>[
  Duration(seconds: 2),
  Duration(seconds: 5),
];

/// 管理单个 store 的截止提醒自动重试。
///
/// 同一时间只保留一个定时器；[delays] 的每一项只使用一次。最后一次重试
/// 仍失败即进入静默终态，后续 [schedule] 不再生效；成功或用户主动开启时
/// 调用 [reset] 取消重试，重新获得完整的重试额度。
class ReminderRetryController {
  ReminderRetryController({
    required List<Duration> delays,
    required this.onRetry,
  }) : _delays = List<Duration>.unmodifiable(delays);

  final List<Duration> _delays;
  final Future<void> Function() onRetry;

  Timer? _timer;
  int _attempt = 0;
  bool _recovering = false;
  bool _exhausted = false;
  bool _disposed = false;
  int _generation = 0;

  bool get isRecovering => _recovering;

  /// 已用完自动重试额度且仍未成功；此时不再持有定时器，应保持静默。
  bool get isExhausted => _exhausted;

  void schedule() {
    if (_disposed || _exhausted || _timer != null) return;
    if (_attempt >= _delays.length) {
      _enterSilentState();
      return;
    }
    final delay = _delays[_attempt];
    _attempt++;
    _recovering = true;
    final generation = _generation;
    _timer = Timer(delay, () {
      _timer = null;
      if (_disposed || _exhausted || generation != _generation) return;
      unawaited(_run(generation));
    });
  }

  Future<void> _run(int generation) async {
    try {
      await onRetry();
    } catch (_) {
      // 两个 store 的正常平台异常都会在内部转为自动重试；这里兜底防止
      // 意外异常逃逸成未处理的异步错误，或让恢复状态永久卡住。
      if (!_disposed && generation == _generation) schedule();
    } finally {
      // 回调正常返回但没有 reset 时也不能把“正在恢复”留在界面上。
      if (!_disposed &&
          generation == _generation &&
          _timer == null &&
          _attempt >= _delays.length) {
        _enterSilentState();
      }
    }
  }

  void _enterSilentState() {
    _timer?.cancel();
    _timer = null;
    _exhausted = true;
    _recovering = false;
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _attempt = 0;
    _recovering = false;
    _exhausted = false;
    _generation++;
  }

  void dispose() {
    reset();
    _disposed = true;
  }
}
