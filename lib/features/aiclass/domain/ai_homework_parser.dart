import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// 将 AI 课堂消息里的 HTML 转成适合阅读和保存的纯文本。
String htmlToPlainText(String input) {
  if (input.trim().isEmpty) return '';
  final fragment = html_parser.parseFragment(
    input.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
  );
  final out = StringBuffer();
  const skip = {'script', 'style', 'head', 'title', 'button'};
  const block = {
    'p', 'div', 'section', 'article', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
    'ul', 'ol', 'li', 'table', 'thead', 'tbody', 'tfoot', 'tr', 'blockquote',
    'pre', 'hr', 'figure', 'figcaption', 'dl', 'dt', 'dd',
  };

  void lineBreak() {
    if (out.isEmpty) return;
    final value = out.toString();
    if (!value.endsWith('\n')) out.write('\n');
  }

  void visit(dom.Node node) {
    if (node is dom.Text) {
      final text = node.data
          .replaceAll('\u00a0', ' ')
          .replaceAll('\u200b', '')
          .replaceAll(RegExp(r'[ \t]+'), ' ');
      out.write(text);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName ?? '';
    if (skip.contains(tag)) return;
    if (tag == 'br') {
      out.write('\n');
      return;
    }
    final isBlock = block.contains(tag);
    if (isBlock) lineBreak();
    if (tag == 'li') out.write('• ');
    for (final child in node.nodes) {
      visit(child);
    }
    if (tag == 'td' || tag == 'th') out.write('  ');
    if (isBlock) lineBreak();
  }

  for (final child in fragment.nodes) {
    visit(child);
  }

  final lines = out.toString().split('\n').map((line) {
    return line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
  });
  final clean = StringBuffer();
  var blankLines = 0;
  for (final line in lines) {
    if (line.isEmpty) {
      blankLines++;
      if (blankLines > 1) continue;
    } else {
      blankLines = 0;
    }
    if (clean.isNotEmpty) clean.write('\n');
    clean.write(line);
  }
  return clean.toString().trim();
}

/// 提取正文图片，统一为可访问的 HTTP(S) 地址。
List<String> extractImages(String html) {
  if (html.trim().isEmpty) return const [];
  dom.DocumentFragment fragment;
  try {
    fragment = html_parser.parseFragment(html);
  } catch (_) {
    return const [];
  }
  final base = Uri.parse('https://www.fifedu.com/');
  final seen = <String>{};
  final result = <String>[];
  for (final image in fragment.querySelectorAll('img')) {
    var raw = '';
    for (final key in const ['src', 'data-src', 'data-original']) {
      final candidate = (image.attributes[key] ?? '').trim();
      if (candidate.isEmpty || candidate.startsWith('data:')) continue;
      raw = candidate;
      break;
    }
    if (raw.isEmpty) continue;
    if (raw.startsWith('//')) raw = 'https:$raw';
    var uri = Uri.tryParse(raw);
    if (uri == null) continue;
    if (!uri.hasScheme) {
      uri = base.resolveUri(uri);
      raw = uri.toString();
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') continue;
    if (raw.length > 1800) continue;
    if (seen.add(raw)) result.add(raw);
    if (result.length >= 12) break;
  }
  return result;
}

String _normalizeDeadlineText(String input) {
  final out = StringBuffer();
  for (final rune in input.runes) {
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      out.writeCharCode(rune - 0xFF10 + 0x30);
      continue;
    }
    out.writeCharCode(switch (rune) {
      0xFF1A => 0x3A, // ：
      0xFF0D => 0x2D, // －
      0xFF0F => 0x2F, // ／
      0xFF0E => 0x2E, // ．
      0x3000 || 0x00A0 => 0x20,
      _ => rune,
    });
  }
  return out.toString();
}

class _DateCandidate {
  const _DateCandidate(this.start, this.end, this.day);
  final int start;
  final int end;
  final DateTime day;
}

DateTime? _validDay(int year, int month, int day) {
  if (year < 2020 || year > 2100 || month < 1 || month > 12 || day < 1) {
    return null;
  }
  final value = DateTime(year, month, day);
  if (value.year != year || value.month != month || value.day != day) {
    return null;
  }
  return value;
}

List<_DateCandidate> _dateCandidates(String text, DateTime reference) {
  final candidates = <_DateCandidate>[];
  final explicit = RegExp(r'(?<!\d)(20\d{2})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日?');
  final separated = RegExp(r'(?<!\d)(20\d{2})\s*[./\-]\s*(\d{1,2})\s*[./\-]\s*(\d{1,2})(?!\d)');
  for (final pattern in [explicit, separated]) {
    for (final match in pattern.allMatches(text)) {
      final day = _validDay(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
      );
      if (day != null) {
        candidates.add(_DateCandidate(match.start, match.end, day));
      }
    }
  }
  final monthDay = RegExp(r'(?<!\d)(\d{1,2})\s*月\s*(\d{1,2})\s*日?');
  final today = DateTime(reference.year, reference.month, reference.day);
  for (final match in monthDay.allMatches(text)) {
    final overlaps = candidates.any(
      (candidate) => match.start < candidate.end && match.end > candidate.start,
    );
    if (overlaps) continue;
    final month = int.parse(match.group(1)!);
    final dayNumber = int.parse(match.group(2)!);
    var year = reference.year;
    var day = _validDay(year, month, dayNumber);
    if (day == null) continue;
    if (day.isBefore(today.subtract(const Duration(days: 30)))) {
      year++;
      day = _validDay(year, month, dayNumber);
      if (day == null) continue;
    }
    candidates.add(_DateCandidate(match.start, match.end, day));
  }
  candidates.sort((a, b) => a.start.compareTo(b.start));
  return candidates;
}

DateTime _applyTime(DateTime day, String afterDate) {
  final time = RegExp(
    r'^\s*T?\s*(?:[（(][^）)]{0,12}[）)])?\s*(?:[（(]\s*)?'
    r'(上午|下午|晚上|中午|凌晨|早上)?\s*(\d{1,2})\s*[:时点]\s*'
    r'(?:(\d{1,2})\s*分?|(半))?(?:\s*[:：]\s*(\d{1,2})\s*秒?)?',
  ).firstMatch(afterDate);
  if (time == null) return DateTime(day.year, day.month, day.day, 23, 59, 59);
  final period = time.group(1) ?? '';
  var hour = int.parse(time.group(2)!);
  final minute =
      int.tryParse(time.group(3) ?? '') ?? (time.group(4) == '半' ? 30 : 0);
  final second = int.tryParse(time.group(5) ?? '') ?? 0;
  if (period == '下午' || period == '晚上') {
    if (hour < 12) hour += 12;
    if (period == '晚上' && hour == 24) hour = 0;
  } else if (period == '中午') {
    if (hour >= 1 && hour < 11) hour += 12;
  } else if (period == '凌晨' || period == '早上') {
    if (hour == 12) hour = 0;
  }
  if (hour == 24 && minute == 0 && second == 0) hour = 0;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 59) {
    return DateTime(day.year, day.month, day.day, 23, 59, 59);
  }
  final value = DateTime(day.year, day.month, day.day, hour, minute, second);
  return value;
}

/// 从通知文本中识别截止时间。没有明确的截止语义时返回 null，避免把活动时间当截止时间。
DateTime? parseDeadline(String input, {DateTime? reference}) {
  if (input.trim().isEmpty) return null;
  final text = _normalizeDeadlineText(input);
  final ref = reference ?? DateTime.now();
  final dates = _dateCandidates(text, ref);
  if (dates.isEmpty) return null;

  final keywords = <(RegExp, int)>[
    (RegExp(r'提交截止时间|提交截止日期|提交截止'), 130),
    (RegExp(r'截止提交|截止时间|截止日期|截止至|截止到'), 118),
    (RegExp(r'截止'), 100),
    (RegExp(r'截至'), 98),
    (RegExp(r'deadline|ddl', caseSensitive: false), 92),
    (RegExp(r'到期时间|到期日'), 86),
    (RegExp(r'到期'), 74),
    (RegExp(r'前提交|之前提交|前完成|之前完成|前上交|之前上交'), 80),
    (RegExp(r'结束时间'), 58),
  ];

  var bestScore = -1000.0;
  DateTime? best;
  for (final (pattern, weight) in keywords) {
    for (final keyword in pattern.allMatches(text)) {
      for (final date in dates) {
        var score = -1000.0;
        if (date.start >= keyword.end) {
          final gap = date.start - keyword.end;
          final between = text.substring(keyword.end, date.start);
          if (gap <= 60 && !RegExp(r'[。；;]').hasMatch(between)) {
            score = weight - gap * 0.6;
          }
        } else if (date.end <= keyword.start) {
          final gap = keyword.start - date.end;
          if (gap <= 12) score = weight - 4.0 - gap;
        }
        if (score <= bestScore) continue;
        bestScore = score;
        final tail = text.substring(date.end, (date.end + 32).clamp(0, text.length));
        best = _applyTime(date.day, tail);
      }
    }
  }
  return bestScore > 0 ? best : null;
}

bool isHomeworkNotice({
  required String msgType,
  required String title,
  required String summary,
  required String text,
  DateTime? dueAt,
}) {
  final primary = '$title\n$summary';
  final subject = RegExp(
    r'作业|实验报告|大作业|课程报告|课程设计|实验任务|上机实验|课后练习|平时练习|习题|报告提交|论文',
  );
  if (subject.hasMatch(primary)) return true;
  if (msgType == '1' && subject.hasMatch(text)) return true;
  return dueAt != null &&
      subject.hasMatch(text) &&
      RegExp(r'提交|上交|完成').hasMatch(text);
}
