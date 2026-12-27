import 'dart:typed_data';

import 'idle_classroom.dart';
import 'schedule_api.dart';

typedef ClassroomCaptcha = Future<int?> Function(CaptchaChallenge, String?);

/// AIIT 暂时没有经核验的空教室接口。保留接口供设置页与旧调用方编译，
/// 查询时明确返回不支持，不伪造空闲教室。
class IdleClassroomApi {
  IdleClassroomApi(this.store, this.ask, {dynamic client, this.clock = DateTime.now, dynamic solve});
  final dynamic store;
  final ClassroomCaptcha ask;
  final DateTime Function() clock;

  void close() {}

  Future<ClassroomOptions> loadOptions({required bool date}) async =>
      const ClassroomOptions();

  Future<({List<IdleClassroom> rooms, bool dateConfirmed})> query(DateTime date, String node) async =>
      (rooms: const <IdleClassroom>[], dateConfirmed: false);
}