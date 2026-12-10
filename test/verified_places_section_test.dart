import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/verified_place_service.dart';
import 'package:course_app/widgets/verified_places_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 홈 '검증된 동네 맛집' 칸: 위치 없음 → 위치 고르기, 위치 있음 → 그 구 현지인 1~5위 + 근처 보기, 시트, 서울 밖
/// (2026-12-08 사용자 결정 '구 순위 1~5위 그대로', 프랜차이즈도 넣고 표시)
void main() {
  const baseLat = 37.5;
  const baseLng = 127.0;
  double north(double meters) => baseLat + meters / 111320;

  VerifiedPlace place(String name, double meters, int rank, {String cc = '한식', String gu = '테스트구', bool chain = false}) =>
      VerifiedPlace.fromJson({
        'n': name,
        'g': gu,
        'a': '서울 $gu 테스트로 $rank',
        'lat': north(meters),
        'lng': baseLng,
        'c': cc == '카페기타' ? '음식점 > 카페' : '음식점 > 한식 > 갈비',
        'cc': cc,
        'k': '$name$rank',
        'r': [
          [gu, '전체', 'L', rank],
        ],
        if (chain) 'ch': 1,
      })!;

  final data = VerifiedPlaceData(month: '2026-10', places: [
    place('첫째집', 200, 1),
    place('둘째집', 300, 2),
    place('셋째카페', 400, 3, cc: '카페기타'),
    place('넷째체인', 500, 4, chain: true),
    // 구 순위에는 들지만 걸어서 20분이 넘는 곳 (근처 목록에는 없다)
    place('다섯째먼집', 5000, 5),
    // 걸어서 20분 안이지만 옆 구 목록에만 오른 곳 (구 순위에는 없다)
    place('옆구집', 250, 1, gu: '옆구'),
  ]);

  const inSeoul = VerifiedArea(gu: '테스트구', dong: '테스트동', sido: 'seoul');

  /// 읽은 시도 파일 이름 (테스트마다 비운다)
  final askedSidos = <String>[];

  Future<void> pumpSection(
    WidgetTester tester, {
    VoidCallback? onSelect,
    VerifiedArea? area = inSeoul,
    bool areaFails = false,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: VerifiedPlacesSection(
            onSelectLocation: onSelect ?? () {},
            loadData: (sido) async {
              askedSidos.add(sido);
              return data;
            },
            resolveArea: (_, __) async {
              if (areaFails) throw Exception('연결 안 됨');
              return area;
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  void setLocation(double lat, double lng) => CourseApiServiceLocation.setLocation(
        SelectedLocation(displayName: '테스트역', address: '서울 테스트구 테스트로 1', x: lng, y: lat),
      );

  tearDown(() {
    CourseApiServiceLocation.clear();
    askedSidos.clear();
  });

  testWidgets('위치가 없으면 위치를 고르게 하고, 고르면 바로 그 구 순위가 나온다', (tester) async {
    CourseApiServiceLocation.clear();
    var asked = 0;
    await pumpSection(tester, onSelect: () => asked++);

    expect(find.text('어디서 만날지 정해 주세요'), findsOneWidget);
    await tester.tap(find.text('위치 고르기'));
    expect(asked, 1);

    // 홈 위쪽에서 위치를 고르면(기준 위치가 바뀌면) 칸이 따라 바뀐다.
    setLocation(baseLat, baseLng);
    await tester.pumpAndSettle();
    expect(find.text('어디서 만날지 정해 주세요'), findsNothing);
    expect(find.text('테스트구 현지인이 많이 찾은 곳 1~5위'), findsOneWidget);
    expect(find.text('첫째집'), findsOneWidget);
  });

  testWidgets('구 현지인 1~5위를 순서대로: 숫자, 프랜차이즈 표시, 먼 곳은 km, 옆 구 목록은 빼고', (tester) async {
    setLocation(baseLat, baseLng);
    await pumpSection(tester);

    final names = ['첫째집', '둘째집', '셋째카페', '넷째체인', '다섯째먼집'];
    for (final name in names) {
      expect(find.text(name), findsOneWidget);
    }
    // 화면 위에서 아래로 1~5위 순서
    final ys = [for (final name in names) tester.getTopLeft(find.text(name)).dy];
    expect([...ys]..sort(), ys);
    for (var rank = 1; rank <= 5; rank++) {
      expect(find.text('$rank'), findsOneWidget);
    }
    expect(find.text('옆구집'), findsNothing);
    expect(find.text('프랜차이즈'), findsOneWidget);
    expect(find.textContaining('5.0km'), findsOneWidget);
    expect(find.text('10월 기준 · ${VerifiedPlaceService.attribution}'), findsOneWidget);
  });

  testWidgets('누르면 시트: 동네 가게는 체인점이 아니에요, 프랜차이즈는 그렇다고 알린다', (tester) async {
    setLocation(baseLat, baseLng);
    await pumpSection(tester);

    await tester.tap(find.text('첫째집'));
    await tester.pumpAndSettle();
    expect(find.text('왜 검증된 곳인가요?'), findsOneWidget);
    expect(find.text('체인점이 아니에요'), findsOneWidget);
    expect(find.text('프랜차이즈 가게예요'), findsNothing);
    expect(find.text('테스트구 현지인'), findsOneWidget);
    expect(find.text('이 장소로 코스 짜기'), findsOneWidget);

    // 2026-12-03: 누르면 시트가 닫히고 누구와 정할지 고르는 아래 창이 뜬다 (고른 뒤에 로그인을 확인한다)
    await tester.tap(find.text('이 장소로 코스 짜기'));
    await tester.pumpAndSettle();
    expect(find.text('왜 검증된 곳인가요?'), findsNothing);
    expect(find.text('상황에 맞는 코스 추천받기'), findsOneWidget);
    expect(find.text('친구들과 함께 코스 만들기'), findsOneWidget);
  });

  testWidgets('프랜차이즈 시트', (tester) async {
    setLocation(baseLat, baseLng);
    await pumpSection(tester);

    await tester.tap(find.text('넷째체인'));
    await tester.pumpAndSettle();
    expect(find.text('프랜차이즈 가게예요'), findsOneWidget);
    expect(find.text('체인점이 아니에요'), findsNothing);
  });

  testWidgets('근처 보기: 걸어서 20분 안 목록을 전체·식사·카페·빵으로 나눠 본다', (tester) async {
    setLocation(baseLat, baseLng);
    await pumpSection(tester);

    await tester.tap(find.text('테스트동 근처 5곳 보기'));
    await tester.pumpAndSettle();
    expect(find.text('전체 5'), findsOneWidget);
    expect(find.text('옆구집'), findsOneWidget);
    expect(find.text('다섯째먼집'), findsNothing);

    await tester.tap(find.text('카페·빵 1'));
    await tester.pumpAndSettle();
    expect(find.text('셋째카페'), findsOneWidget);
    expect(find.text('첫째집'), findsNothing);
  });

  testWidgets('구를 못 찾으면 예전처럼 걸어서 20분 안 가게를 순위대로', (tester) async {
    setLocation(baseLat, baseLng);
    await pumpSection(tester, areaFails: true);

    expect(find.text('테스트역 근처 · 걸어서 20분 안'), findsOneWidget);
    expect(find.text('첫째집'), findsOneWidget);
    expect(find.text('다섯째먼집'), findsNothing);
  });

  testWidgets('서울 밖이면 그 시도 데이터에서 구 순위를 보여 준다 (2026-12-09 전국)', (tester) async {
    setLocation(baseLat, baseLng);
    await pumpSection(tester, area: const VerifiedArea(gu: '테스트구', dong: '우동', sido: 'busan'));

    expect(askedSidos, ['busan']);
    // 서울 밖 광역시는 같은 구 이름이 많아 도시 이름을 붙인다
    expect(find.text('부산 테스트구 현지인이 많이 찾은 곳 1~5위'), findsOneWidget);
  });

  testWidgets('준비 안 된 지역이면 데이터를 읽지 않고 다른 위치를 고르게 한다', (tester) async {
    setLocation(35.1, 129.0);
    await pumpSection(tester, area: const VerifiedArea(gu: '어딘가구', dong: '어딘동', sido: ''));

    expect(askedSidos, isEmpty);
    expect(find.text('이 지역은 아직 준비 중이에요'), findsOneWidget);
    expect(find.text('다른 위치 고르기'), findsOneWidget);
  });
}
