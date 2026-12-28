import 'ai_homework_parser.dart';

String _text(Object? value) => value == null ? '' : '$value'.trim();

DateTime? parseFifTime(Object? value) {
  if (value == null) return null;
  if (value is int) {
    final milliseconds = value > 100000000000 ? value : value * 1000;
    return DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }
  final raw = '$value'.trim();
  if (raw.isEmpty) return null;
  final numeric = int.tryParse(raw);
  if (numeric != null) {
    final milliseconds = numeric > 100000000000 ? numeric : numeric * 1000;
    return DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }
  final normalized = raw.replaceFirst(' ', 'T');
  return DateTime.tryParse(normalized)?.toLocal();
}

/// AI 课堂里的一条作业通知，只保留阅读所需字段，不包含提交入口。
class AiNotice {
  const AiNotice({
    required this.uid,
    required this.id,
    required this.msgType,
    required this.title,
    required this.summary,
    required this.content,
    required this.sourceName,
    required this.thumbnailUrl,
    required this.images,
    required this.publishedAt,
    required this.dueAt,
    required this.isHomework,
    required this.locallySeen,
    required this.detailLoaded,
    this.teachClassId = '',
  });

  final String uid;
  final String id;
  final String msgType;
  final String title;
  final String summary;
  final String content;
  final String sourceName;
  final String thumbnailUrl;
  final List<String> images;
  final DateTime? publishedAt;
  final DateTime? dueAt;
  final bool isHomework;
  final bool locallySeen;
  final bool detailLoaded;

  /// FIF 的授课班级 ID；详情接口的 classId 参数依赖它。
  final String teachClassId;

  String get key => uid.isNotEmpty ? uid : id;

  bool isUpcomingAt(DateTime now) => dueAt != null && dueAt!.isAfter(now);

  bool isOverdueAt(DateTime now) => dueAt != null && !dueAt!.isAfter(now);

  String get displayTitle {
    final value = title.trim();
    return value.isEmpty ? 'AI课堂作业通知' : value;
  }

  String get preview {
    if (content.trim().isNotEmpty) return content.trim();
    return summary.trim();
  }

  factory AiNotice.fromListJson(Map<String, dynamic> raw, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final uid = _text(raw['msgUid']);
    final id = _text(raw['id'] ?? raw['msgId']);
    final msgType = _text(raw['msgType']);
    final title = htmlToPlainText(_text(raw['msgTitle']));
    final summary = htmlToPlainText(_text(raw['msgShort']));
    final sourceName = _sourceName(msgType, _text(raw['bizSystemDesc']));
    final publishedAt = parseFifTime(
      raw['easyCreateTime'] ?? raw['createTime'],
    );
    final baseText = '$title\n$summary';
    final dueAt = parseDeadline(baseText, reference: publishedAt ?? ref);
    return AiNotice(
      uid: uid,
      id: id,
      msgType: msgType,
      title: title,
      summary: summary,
      content: '',
      sourceName: sourceName,
      thumbnailUrl: _resolveUrl(_text(raw['imgUrl'])),
      images: const [],
      publishedAt: publishedAt,
      dueAt: dueAt,
      isHomework: isHomeworkNotice(
        msgType: msgType,
        title: title,
        summary: summary,
        text: baseText,
        dueAt: dueAt,
      ),
      locallySeen: false,
      detailLoaded: false,
    );
  }

  /// 把 FIF「我的课堂 → 当前学期 → 课程作业」列表项转成只读作业模型。
  factory AiNotice.fromHomeworkJson(
    Map<String, dynamic> raw, {
    required String courseId,
    required String teachClassId,
    required String courseName,
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final id = _text(raw['id']);
    final title = htmlToPlainText(_text(raw['jobTitle']));
    final typeName = htmlToPlainText(_text(raw['typeName']));
    final publishedAt = parseFifTime(raw['startTime']);
    final dueAt = _homeworkTime(
      raw['endTime'] ?? raw['cwDeadlineFormat'] ?? raw['cwDeadline'],
      reference: publishedAt ?? ref,
    );
    final course = htmlToPlainText(courseName);
    final cid = courseId.trim();
    final tid = teachClassId.trim();
    return AiNotice(
      uid: 'fif:$cid:$tid:$id',
      id: id,
      msgType: 'homework',
      title: title.isNotEmpty ? title : '未命名作业',
      summary: typeName,
      content: '',
      sourceName: course.isNotEmpty ? course : 'AI课堂',
      thumbnailUrl: '',
      images: const [],
      publishedAt: publishedAt,
      dueAt: dueAt,
      isHomework: true,
      locallySeen: false,
      detailLoaded: false,
      teachClassId: tid,
    );
  }

  factory AiNotice.fromDetailJson(
    Map<String, dynamic> raw, {
    AiNotice? existing,
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final uid = _text(raw['msgUid'] ?? raw['uid']);
    final id = _text(raw['id'] ?? raw['msgId']);
    final msgType = _text(raw['msgType']).isNotEmpty
        ? _text(raw['msgType'])
        : (existing?.msgType ?? '');
    final title = htmlToPlainText(_text(raw['msgTitle']));
    final summary = htmlToPlainText(_text(raw['msgShort']));
    final rawHtml = _text(raw['msgText'] ?? raw['content']);
    final content = htmlToPlainText(rawHtml);
    final sourceName = _sourceName(msgType, _text(raw['bizSystemDesc']));
    final publishedAt =
        parseFifTime(raw['easyCreateTime'] ?? raw['createTime']) ??
        existing?.publishedAt;
    final effectiveTitle = title.isNotEmpty ? title : (existing?.title ?? '');
    final effectiveSummary = summary.isNotEmpty
        ? summary
        : (existing?.summary ?? '');
    final text = [
      effectiveTitle,
      effectiveSummary,
      content,
    ].where((part) => part.trim().isNotEmpty).join('\n');
    final dueAt =
        parseDeadline(text, reference: publishedAt ?? ref) ?? existing?.dueAt;
    final images = extractImages(rawHtml);
    return AiNotice(
      uid: uid.isNotEmpty ? uid : (existing?.uid ?? ''),
      id: id.isNotEmpty ? id : (existing?.id ?? ''),
      msgType: msgType,
      title: effectiveTitle,
      summary: effectiveSummary,
      content: content,
      sourceName: sourceName.isNotEmpty
          ? sourceName
          : (existing?.sourceName ?? 'AI课堂'),
      thumbnailUrl: _resolveUrl(_text(raw['imgUrl'])).isNotEmpty
          ? _resolveUrl(_text(raw['imgUrl']))
          : (existing?.thumbnailUrl ?? ''),
      images: images,
      publishedAt: publishedAt,
      dueAt: dueAt,
      isHomework: isHomeworkNotice(
        msgType: msgType,
        title: effectiveTitle,
        summary: effectiveSummary,
        text: text,
        dueAt: dueAt,
      ),
      locallySeen: existing?.locallySeen ?? false,
      detailLoaded: true,
    );
  }

  factory AiNotice.fromCacheJson(Map<String, dynamic> raw) {
    final images = raw['images'];
    return AiNotice(
      uid: _text(raw['uid']),
      id: _text(raw['id']),
      msgType: _text(raw['msgType']),
      title: _text(raw['title']),
      summary: _text(raw['summary']),
      content: _text(raw['content']),
      sourceName: _text(raw['sourceName']),
      thumbnailUrl: _text(raw['thumbnailUrl']),
      images: images is List
          ? images.whereType<String>().where((url) => url.isNotEmpty).toList()
          : const [],
      publishedAt: parseFifTime(raw['publishedAt']),
      dueAt: parseFifTime(raw['dueAt']),
      isHomework: raw['isHomework'] == true,
      locallySeen: raw['locallySeen'] == true,
      detailLoaded: raw['detailLoaded'] == true,
      teachClassId: _text(raw['teachClassId']),
    );
  }

  Map<String, dynamic> toCacheJson() => <String, dynamic>{
    'uid': uid,
    'id': id,
    'msgType': msgType,
    'title': title,
    'summary': summary,
    'content': content,
    'sourceName': sourceName,
    'thumbnailUrl': thumbnailUrl,
    'images': images,
    'publishedAt': publishedAt?.toIso8601String(),
    'dueAt': dueAt?.toIso8601String(),
    'isHomework': isHomework,
    'locallySeen': locallySeen,
    'detailLoaded': detailLoaded,
    'teachClassId': teachClassId,
  };

  AiNotice copyWith({
    String? title,
    String? summary,
    String? content,
    String? sourceName,
    String? thumbnailUrl,
    List<String>? images,
    DateTime? publishedAt,
    DateTime? dueAt,
    bool? isHomework,
    bool? locallySeen,
    bool? detailLoaded,
    String? teachClassId,
  }) {
    return AiNotice(
      uid: uid,
      id: id,
      msgType: msgType,
      title: title ?? this.title,
      summary: summary ?? this.summary,
      content: content ?? this.content,
      sourceName: sourceName ?? this.sourceName,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      images: images ?? this.images,
      publishedAt: publishedAt ?? this.publishedAt,
      dueAt: dueAt ?? this.dueAt,
      isHomework: isHomework ?? this.isHomework,
      locallySeen: locallySeen ?? this.locallySeen,
      detailLoaded: detailLoaded ?? this.detailLoaded,
      teachClassId: teachClassId ?? this.teachClassId,
    );
  }
}

DateTime? _homeworkTime(Object? value, {DateTime? reference}) {
  final parsed = parseFifTime(value);
  if (parsed != null) return parsed;
  final raw = _text(value);
  if (raw.isEmpty) return null;
  return parseDeadline('截止时间：$raw', reference: reference);
}

String _sourceName(String msgType, String raw) {
  final value = htmlToPlainText(raw).trim();
  if (value.isNotEmpty) return value;
  return switch (msgType) {
    '3' => '通知',
    '1' => '任务',
    _ => 'AI课堂',
  };
}

String _resolveUrl(String raw) {
  if (raw.isEmpty || raw.startsWith('data:')) return '';
  var value = raw.startsWith('//') ? 'https:$raw' : raw;
  final uri = Uri.tryParse(value);
  if (uri == null) return '';
  if (!uri.hasScheme) {
    value = Uri.parse('https://www.fifedu.com/').resolveUri(uri).toString();
  }
  final resolved = Uri.tryParse(value);
  if (resolved == null ||
      (resolved.scheme != 'http' && resolved.scheme != 'https')) {
    return '';
  }
  return value.length > 1800 ? '' : value;
}
