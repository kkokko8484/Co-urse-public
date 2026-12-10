import 'package:course_app/data/seoul_areas.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/screens/course_screen.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/widgets/area_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 폰 크기 (390 x 844)
void usePhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<List<AreaSearchResult>> _noSearch(String query) async => const [];
Future<SelectedLocation?> _noLocate(BuildContext context) async => null;

/// 버튼 하나로 '동네 고르기' 창을 띄운다. 창이 돌려준 값은 [picked]에 쌓인다.
Future<List<SelectedLocation?>> openSheet(
  WidgetTester tester, {
  SelectedLocation? current,
  AreaSearch search = _noSearch,
  CurrentLocationPicker locate = _noLocate,
}) async {
  usePhoneSize(tester);
  final picked = <SelectedLocation?>[];
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async {
              picked.add(await showModalBottomSheet<SelectedLocation>(
                context: context,
                isScrollControlled: true,
                builder: (_) => AreaPickerSheet(current: current, search: search, locate: locate),
              ));
            },
            child: const Text('열기'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('열기'));
  await tester.pumpAndSettle();
  return picked;
}

double scrollOffset(WidgetTester tester) =>
    tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView)).controller!.offset;

void main() {
  group('동네 고르기 창', () {
    testWidgets('권역 탭 5개와 동네 칩이 있고, 칩을 누르면 그 동네를 돌려준다', (tester) async {
      final picked = await openSheet(tester);

      expect(find.text('동네 고르기'), findsOneWidget);
      for (final region in SeoulRegion.values) {
        // 탭 하나 + 권역 제목 하나
        expect(find.text(region.label), findsNWidgets(2), reason: region.label);
      }
      for (final area in seoulAreas) {
        expect(find.text(area.name), findsOneWidget, reason: area.name);
      }

      await tester.tap(find.text('광장시장'));
      await tester.pumpAndSettle();

      final area = seoulAreaNamed('광장시장')!;
      expect(picked.single?.displayName, '광장시장');
      expect(picked.single?.x, area.lng);
      expect(picked.single?.y, area.lat);
    });

    testWidgets('지역 칩으로 서울 밖을 고르면 도시별 동네가 나오고, 고르면 그 동네를 돌려준다 (2026-12-09 전국)', (tester) async {
      final picked = await openSheet(tester);
      // 지역 칩은 옆으로 밀어서 본다 (앞쪽 몇 개만 화면에)
      expect(find.text('서울'), findsOneWidget);
      expect(find.text('경기·인천'), findsOneWidget);

      await tester.tap(find.text('경기·인천'));
      await tester.pumpAndSettle();
      expect(find.text('도심'), findsNothing);
      expect(find.text('인천'), findsOneWidget);
      expect(find.text('수원'), findsOneWidget);

      await tester.tap(find.text('행궁동'));
      await tester.pumpAndSettle();
      expect(picked.single?.displayName, '행궁동');
      expect(picked.single?.address, '경기 수원시 팔달구');
    });

    testWidgets('지금 위치가 서울 밖이면 그 지역부터 연다', (tester) async {
      await openSheet(tester, current: seoulAreaNamed('황리단길')!.toLocation());
      expect(find.text('경주'), findsOneWidget);
      expect(find.text('도심'), findsNothing);
    });

    testWidgets('지금 동네가 목록에 있으면 그 권역까지 내려가 체크해 둔다', (tester) async {
      await openSheet(tester, current: seoulAreaNamed('성수')!.toLocation());

      expect(scrollOffset(tester), greaterThan(0));
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    testWidgets('탭을 누르면 그 권역으로 내려간다', (tester) async {
      await openSheet(tester);
      expect(scrollOffset(tester), 0);

      await tester.tap(find.text('동남').first);
      await tester.pumpAndSettle();

      expect(scrollOffset(tester), greaterThan(0));
    });

    testWidgets('검색어를 치면 결과를 보여 주고, 고르면 그곳을 돌려준다', (tester) async {
      const mangwon = SelectedLocation(displayName: '망원동', address: '서울 마포구 망원동', x: 126.904, y: 37.556);
      final picked = await openSheet(
        tester,
        search: (query) async => const [
          AreaSearchResult(name: '망원동', detail: '동네 · 서울 마포구', icon: Icons.location_on_outlined, location: mangwon),
        ],
      );

      await tester.enterText(find.byType(TextField), '망원');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.text('동네 · 서울 마포구'), findsOneWidget);
      expect(find.text('도심'), findsNothing); // 검색하는 동안 권역 목록은 숨긴다

      await tester.tap(find.text('동네 · 서울 마포구'));
      await tester.pumpAndSettle();
      expect(picked.single?.displayName, '망원동');
    });

    testWidgets('검색이 안 되면 안내를 보여 주고, 지우면 권역 목록으로 돌아온다', (tester) async {
      await openSheet(tester, search: (query) async => throw Exception('network'));

      await tester.enterText(find.byType(TextField), '망원');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.textContaining('검색하지 못했어요'), findsOneWidget);

      await tester.tap(find.byTooltip('검색어 지우기'));
      await tester.pumpAndSettle();
      expect(find.text('도심'), findsNWidgets(2));
    });

    testWidgets("'내 주변으로 보기'는 받은 위치를 돌려준다", (tester) async {
      const here = SelectedLocation(displayName: '성동구 성수동2가', address: '', x: 127.05, y: 37.54);
      final picked = await openSheet(tester, locate: (context) async => here);

      await tester.tap(find.text('내 주변으로 보기'));
      await tester.pumpAndSettle();
      expect(picked.single?.displayName, '성동구 성수동2가');
    });
  });

  group("'내 주변' 실패 안내", () {
    testWidgets('권한·위치 서비스 문제가 아니면 오류 원문 대신 정해진 한국어 문구를 보여 준다 (L17)', (tester) async {
      usePhoneSize(tester);
      // 위치 플러그인이 영어 오류(좌표가 든 요청 주소 포함)를 던지는 경우
      const geolocator = MethodChannel('flutter.baseflow.com/geolocator');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        geolocator,
        (call) async => throw PlatformException(
          code: 'UNKNOWN',
          message: 'Failed host lookup: https://dapi.kakao.com/v2/local/geo/coord2address.json?x=127.05&y=37.54',
        ),
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(geolocator, null));
      final results = <SelectedLocation?>[];
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async => results.add(await pickCurrentLocation(context)),
                child: const Text('위치 받기'),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('위치 받기'));
      await tester.pumpAndSettle();

      expect(find.text('현재 위치를 가져오지 못했어요.\n잠시 후 다시 시도하거나 동네를 직접 골라 주세요.'), findsOneWidget);
      expect(find.textContaining('Exception'), findsNothing);
      expect(find.textContaining('Failed host lookup'), findsNothing);
      expect(find.textContaining('dapi.kakao.com'), findsNothing);

      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();
      expect(results, [null]);
    });
  });

  group('탐색 탭 동네 고르기', () {
    tearDown(CourseApiServiceLocation.clear);

    testWidgets('위치가 없으면 종류 칩 밑에 동네 칩을 펼쳐 둔다', (tester) async {
      usePhoneSize(tester);
      CourseApiServiceLocation.clear();
      await tester.pumpWidget(const MaterialApp(home: CourseScreen()));
      await tester.pumpAndSettle();

      expect(find.text('어디 근처를 볼까요?'), findsOneWidget);
      expect(find.text('내 주변'), findsOneWidget);
      for (final name in featuredAreaNames) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(find.text('다른 동네'), findsOneWidget);
      expect(find.text('가까운 순'), findsNothing);
      // 종류 칩이 동네보다 위에 있다
      expect(tester.getTopLeft(find.text('맛집')).dy, lessThan(tester.getTopLeft(find.text('어디 근처를 볼까요?')).dy));
    });

    testWidgets("동네를 고른 뒤엔 '○○ 주변' 한 줄로 접고, 누르면 그 자리에서 펼친다", (tester) async {
      usePhoneSize(tester);
      CourseApiServiceLocation.setLocation(seoulAreaNamed('성수')!.toLocation());
      await tester.pumpWidget(const MaterialApp(home: CourseScreen()));
      await tester.pumpAndSettle();

      expect(find.text('성수 주변'), findsOneWidget);
      expect(find.text('가까운 순'), findsOneWidget);
      expect(find.text('다른 동네'), findsNothing);

      await tester.tap(find.text('성수 주변'));
      await tester.pumpAndSettle();
      expect(find.text('다른 동네'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget); // 지금 동네(성수)에 체크

      await tester.tap(find.text('성수 주변'));
      await tester.pumpAndSettle();
      expect(find.text('다른 동네'), findsNothing);
    });

    testWidgets('목록에 없는 지금 위치는 체크된 칩으로 맨 앞에 보여 준다', (tester) async {
      usePhoneSize(tester);
      CourseApiServiceLocation.setLocation(
        const SelectedLocation(displayName: '성동구 성수동2가', address: '', x: 127.05, y: 37.54),
      );
      await tester.pumpWidget(const MaterialApp(home: CourseScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('성동구 성수동2가 주변'));
      await tester.pumpAndSettle();
      expect(find.text('성동구 성수동2가'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });
  });
}
