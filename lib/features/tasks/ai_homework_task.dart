import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../aiclass/domain/ai_notice.dart';
import 'task_model.dart';

const _aiHomeworkPrefix = 'ai-homework:';

/// Stable task identity derived from the original AI Classroom notice key.
/// Notifications and tasks stay in separate stores; sharing this key is enough
/// to make repeated list, detail and background imports idempotent.
String aiHomeworkTaskId(String noticeKey) =>
    '$_aiHomeworkPrefix${sha256.convert(utf8.encode(noticeKey.trim()))}';

TaskItem aiHomeworkTask(AiNotice notice, {required DateTime syncedAt}) {
  final source = notice.sourceName.trim();
  final due = notice.dueAt;
  return TaskItem(
    id: aiHomeworkTaskId(notice.key),
    title: notice.displayTitle,
    due: due ?? syncedAt,
    dueKnown: due != null,
    origin: TaskOrigin.aiClassroom,
    sourceName: source.isEmpty ? 'AI课堂' : source,
  );
}
