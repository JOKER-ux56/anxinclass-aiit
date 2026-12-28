import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anxinclass/core/models/course.dart';
import 'package:anxinclass/core/storage/settings_store.dart';
import 'package:anxinclass/features/campus/campus_map.dart';
import 'package:anxinclass/features/campus/campus_places.dart';
import 'package:anxinclass/features/schedule/schedule_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final marker = find.byKey(const ValueKey('campus-marker'));
  final viewer = find.byType(InteractiveViewer);

  test('图面标签位置在图内，名称和别名逐一可查', () {
    expect(campusPlaces, hasLength(25));
    expect(
      campusPlaces.map((p) => (p.x, p.y)).toSet(),
      hasLength(campusPlaces.length),
    );
    for (final place in campusPlaces) {
      expect(place.x, inInclusiveRange(0, 1));
      expect(place.y, inInclusiveRange(0, 1));
      for (final term in place.terms) {
        expect(searchCampusPlaces(term), [place], reason: term);
      }
    }
    expect(searchCampusPlaces('食堂').map((p) => p.name), ['一食堂', '二食堂']);
    expect(searchCampusPlaces('教学楼'), hasLength(4));
    expect(searchCampusPlaces('宿舍'), hasLength(8));
    expect(searchCampusPlaces('第 ２ 教学楼').single.name, '二教');
  });

  test('带房间号只匹配完整的楼名或别名，不猜测未知教室', () {
    expect(matchCampusRoom(' 敏行楼 Ｂ１０１ ')?.name, '敏行楼');
    expect(matchCampusRoom('笃行楼224')?.name, '笃行楼');
    expect(matchCampusRoom('3教-301室')?.name, '三教');
    expect(matchCampusRoom('第 4 教学楼 201')?.name, '四教');
    for (final room in ['', '教', '一教/二教', 'IM201', '1316', '未知楼109', '十一教']) {
      expect(matchCampusRoom(room), isNull, reason: room);
    }
    expect(searchCampusPlaces('一教/二教').map((p) => p.name), ['一教', '二教']);
    expect(searchCampusPlaces('1316').length, greaterThan(1));
    expect(searchCampusPlaces('IM201'), searchCampusPlaces('1316'));
    expect(searchCampusPlaces('未知楼109'), isEmpty);
  });

  testWidgets('搜索别名、选择、平移、旋转和复位时高亮对准绘制区域', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: CampusMapPage()));
    await tester.enterText(find.byType(TextField), '2号教学楼');
    await tester.pumpAndSettle();
    await tester.tap(find.text('二教'));
    await tester.pumpAndSettle();
    void checkMarker() {
      final rect = tester.getRect(viewer);
      final image = tester.getRect(
        find.image(const AssetImage('assets/campus_map.webp')),
      );
      expect(image.width, closeTo(rect.width * 4, .01));
      final scale = image.width / 1280 < image.height / 937
          ? image.width / 1280
          : image.height / 937;
      final expected =
          image.center + const Offset(756 - 640, 708 - 468.5) * scale;
      expect(tester.getCenter(marker), offsetMoreOrLessEquals(expected));
      expect(rect.contains(expected), isTrue);
    }

    checkMarker();
    await tester.drag(viewer, const Offset(-45, 30));
    await tester.pumpAndSettle();
    checkMarker();
    await tester.binding.setSurfaceSize(const Size(844, 390));
    await tester.pumpAndSettle();
    checkMarker();
    await tester.tap(find.byTooltip('复位'));
    await tester.pumpAndSettle();
    expect(marker, findsNothing);
    expect(
      tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!
          .value
          .isIdentity(),
      isTrue,
    );
  });

  testWidgets('收藏持久化、按账号隔离并可移除', (tester) async {
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore()..account = 'first',
    );
    await store.load();
    Future<void> open() async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: const MaterialApp(home: CampusMapPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('我的收藏'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('还没有收藏的地点'), findsOneWidget);
    await tester.tap(find.byTooltip('全部地点'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收藏一教'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await open();
    await tester.tap(find.text('一教'));
    await tester.pumpAndSettle();
    expect(marker, findsOneWidget);
    expect(find.byTooltip('取消收藏一教'), findsOneWidget);
    await store.updateAccount('second');
    await tester.pumpAndSettle();
    await open();
    expect(find.text('还没有收藏的地点'), findsOneWidget);
    await store.updateAccount('first');
    await tester.pumpAndSettle();
    await open();
    await tester.tap(find.byTooltip('取消收藏一教'));
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏的地点'), findsOneWidget);
  });

  testWidgets('课程详情只展示文字信息，不再提供校园地图入口', (tester) async {
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    await store.load();
    final sample = Course(
      name: '测试课程',
      day: 1,
      sections: [1],
      weeks: [1],
      room: '敏行楼B101',
      teacher: '示例教师',
      note: '示例备注',
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCourseDetails(context, sample, 1),
                child: const Text('查看课程'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看课程'));
    await tester.pumpAndSettle();
    expect(find.text('测试课程'), findsOneWidget);
    expect(find.text('敏行楼B101'), findsOneWidget);
    expect(find.text('示例教师'), findsOneWidget);
    expect(find.text('示例备注'), findsOneWidget);
    expect(find.byTooltip('在校园地图中查看'), findsNothing);
    expect(find.byIcon(Icons.map_outlined), findsNothing);
    expect(find.textContaining('校园地图'), findsNothing);
    expect(find.byType(CampusMapPage), findsNothing);
    expect(find.byType(InteractiveViewer), findsNothing);
  });
}
