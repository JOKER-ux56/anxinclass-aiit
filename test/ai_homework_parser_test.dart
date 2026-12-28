import 'package:anxinclass/features/aiclass/domain/ai_homework_parser.dart';
import 'package:anxinclass/features/aiclass/domain/ai_notice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('htmlToPlainText', () {
    test('保留段落、换行、列表与表格文字并去掉脚本样式', () {
      const html = '<h3>作业</h3><p>第一行<br>第二行</p>'
          '<script>alert(1)</script><style>.x{color:red}</style>'
          '<ul><li>甲&nbsp;项</li><li>乙\u200b项</li></ul>'
          '<table><tr><td>课程</td><td>作业</td></tr></table>';
      expect(
        htmlToPlainText(html),
        '作业\n第一行\n第二行\n• 甲 项\n• 乙项\n课程 作业',
      );
    });

    test('空白与纯样式输入返回空字符串', () {
      expect(htmlToPlainText(' \n '), '');
      expect(htmlToPlainText('<div><span></span></div>'), '');
    });
  });

  group('extractImages', () {
    test('优先真实地址、解析相对路径、去重并过滤非法协议', () {
      const html = '<img src="data:image/gif;base64,AAAA" '
          'data-src="//cdn.example.com/a.png">'
          '<img src="/img/b.png">'
          '<img src="https://cdn.example.com/a.png">'
          '<img src="javascript:alert(1)">'
          '<img data-original="images/c.png">'
          '<img src="   ">';
      expect(extractImages(html), [
        'https://cdn.example.com/a.png',
        'https://www.fifedu.com/img/b.png',
        'https://www.fifedu.com/images/c.png',
      ]);
    });

    test('最多保留 12 张图片', () {
      final html = List.generate(
        15,
        (index) => '<img src="https://cdn.example.com/$index.png">',
      ).join();
      expect(extractImages(html), hasLength(12));
    });
  });

  group('parseDeadline', () {
    final reference = DateTime(2026, 5, 20, 9);

    test('解析全角日期时间与截止语义', () {
      final due = parseDeadline(
        '提交截止时间：２０２６年６月１日　２３：５９前',
        reference: reference,
      );
      expect(due, DateTime(2026, 6, 1, 23, 59));
    });

    test('解析中文下午、点半与仅日期默认日末', () {
      expect(
        parseDeadline(
          '作业截止到2026-06-02（周二）下午3点半',
          reference: reference,
        ),
        DateTime(2026, 6, 2, 15, 30),
      );
      expect(
        parseDeadline('请于6月1日前提交实验报告', reference: reference),
        DateTime(2026, 6, 1, 23, 59, 59),
      );
    });

    test('无明确截止语义或无效日期时返回 null', () {
      expect(
        parseDeadline('6月1日 10:00 活动开始，请按时参加', reference: reference),
        isNull,
      );
      expect(parseDeadline('截止：2026年2月30日', reference: reference), isNull);
      expect(parseDeadline('截止：2026年13月1日', reference: reference), isNull);
      expect(parseDeadline('请按时完成作业', reference: reference), isNull);
    });

    test('从多个时间中挑选与截止关键词最近的日期', () {
      final due = parseDeadline(
        '活动时间：2026年6月1日 10:00；截止时间：2026年6月2日 18:00',
        reference: reference,
      );
      expect(due, DateTime(2026, 6, 2, 18));
    });

    test('跨年时无年份日期归到下一年', () {
      expect(
        parseDeadline(
          '截止：1月5日 18:00',
          reference: DateTime(2026, 12, 20),
        ),
        DateTime(2027, 1, 5, 18),
      );
    });
  });

  group('isHomeworkNotice', () {
    test('标题命中作业主题，或任务通知正文命中并带截止', () {
      expect(
        isHomeworkNotice(
          msgType: '3',
          title: '高等数学作业',
          summary: '',
          text: '',
        ),
        isTrue,
      );
      expect(
        isHomeworkNotice(
          msgType: '1',
          title: '课程提醒',
          summary: '',
          text: '请完成第三章实验报告',
        ),
        isTrue,
      );
      expect(
        isHomeworkNotice(
          msgType: '1',
          title: '课程提醒',
          summary: '',
          text: '请完成第三章实验报告并提交',
          dueAt: DateTime(2026, 6, 1),
        ),
        isTrue,
      );
      expect(
        isHomeworkNotice(
          msgType: '3',
          title: '调课通知',
          summary: '明天停课',
          text: '明天停课',
          dueAt: DateTime(2026, 6, 1),
        ),
        isFalse,
      );
    });
  });

  group('AiNotice', () {
    final published = DateTime.utc(2026, 5, 30, 4);
    final listJson = <String, dynamic>{
      'msgUid': 'uid-1001',
      'id': 'id-1001',
      'msgType': '3',
      'msgTitle': '<b>高等数学</b> 作业通知',
      'msgShort': '请在2026年6月1日23:59前提交实验报告',
      'bizSystemDesc': 'AI课堂',
      'imgUrl': '//cdn.example.com/thumb.png',
      'easyCreateTime': published.millisecondsSinceEpoch,
    };

    test('列表摘要解析标题、来源、缩略图与截止时间', () {
      final notice = AiNotice.fromListJson(
        listJson,
        now: DateTime(2026, 5, 30),
      );
      expect(notice.key, 'uid-1001');
      expect(notice.displayTitle, '高等数学 作业通知');
      expect(notice.sourceName, 'AI课堂');
      expect(notice.thumbnailUrl, 'https://cdn.example.com/thumb.png');
      expect(notice.publishedAt?.isAtSameMomentAs(published), isTrue);
      expect(notice.dueAt, DateTime(2026, 6, 1, 23, 59));
      expect(notice.isHomework, isTrue);
      expect(notice.content, isEmpty);
      expect(notice.images, isEmpty);
      expect(notice.detailLoaded, isFalse);
    });

    test('详情解析纯文本和图片，并回退到已有标题与发布信息', () {
      final existing = AiNotice.fromListJson(
        listJson,
        now: DateTime(2026, 5, 30),
      );
      final detail = AiNotice.fromDetailJson(
        <String, dynamic>{
          'msgUid': 'uid-1001',
          'msgText': '<p>请完成第三章习题。</p>'
              '<p>提交截止时间：2026年6月1日23:59</p>'
              '<img src="/img/fig1.png">',
          'bizSystemDesc': '数学教研组',
        },
        existing: existing,
        now: DateTime(2026, 5, 30),
      );
      expect(detail.title, existing.title);
      expect(detail.publishedAt, existing.publishedAt);
      expect(detail.sourceName, '数学教研组');
      expect(
        detail.content,
        '请完成第三章习题。\n提交截止时间：2026年6月1日23:59',
      );
      expect(detail.images, ['https://www.fifedu.com/img/fig1.png']);
      expect(detail.dueAt, DateTime(2026, 6, 1, 23, 59));
      expect(detail.isHomework, isTrue);
      expect(detail.detailLoaded, isTrue);
      expect(detail.locallySeen, isFalse);
    });

    test('缓存序列化保留已加载详情、图片与本地已读', () {
      final detail = AiNotice.fromDetailJson(
        <String, dynamic>{
          'msgUid': 'uid-1001',
          'msgTitle': '实验报告',
          'msgText': '<p>完成实验并提交</p><img src="https://cdn.example.com/a.png">',
          'msgType': '3',
        },
        now: DateTime(2026, 5, 30),
      ).copyWith(locallySeen: true);
      final restored = AiNotice.fromCacheJson(detail.toCacheJson());
      expect(restored.key, detail.key);
      expect(restored.title, detail.title);
      expect(restored.content, detail.content);
      expect(restored.images, detail.images);
      expect(restored.isHomework, isTrue);
      expect(restored.locallySeen, isTrue);
      expect(restored.detailLoaded, isTrue);
    });
  });
}
