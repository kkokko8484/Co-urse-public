import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/hot_place_service.dart';
import 'package:course_app/widgets/hot_place_sheet.dart';
import 'package:course_app/widgets/hot_places_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 홈 '요즘 뜨는 곳': 읽기 실패와 다시 시도(L15), 가까운 동네 핀(L19), 시트 안 안내(L16), 확인 줄(L20)
void main() {
  void usePhoneSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Map<String, dynamic> hot(String id, {String review = 'auto', Map<String, dynamic> extra = const {}}) => {
        'kakaoId': id,
        'name': '가게 $id',
        'category': '디저트카페',
        'group': '카페',
        'address': '서울 마포구 연남동 239-39',
        'roadAddress': '서울 마포구 성미산로 170',
        'phone': '',
        'placeUrl': 'http://place.map.kakao.com/$id',
        'lat': 37.56414,
        'lng': 126.9246,
        'recent': 121,
        'prior': 34,
        'ratio': 7.1,
        'isNew': false,
        'weekly': [5, 1, 3, 2, 5, 2, 1, 15, 24, 39, 32, 24],
        'burst': 0.33,
        'strictShare': 1.0,
        'sponsoredShare': 0.1,
        'branches': 7,
        'googlePlaceId': 'ChIJabc',
        'review': review,
        'reasons': const <String>[],
        ...extra,
      };

  HotArea area(String code, String short, double lat, double lng,
          {List<Map<String, dynamic>> rising = const [], List<Map<String, dynamic>> popular = const []}) =>
      HotArea.fromMap(code, {
        'code': code,
        'name': '$short 일대',
        'short': short,
        'gu': '마포구',
        'center': {'lat': lat, 'lng': lng},
        'baseDate': '2026-11-24',
        'rising': rising,
        'popular': popular,
        'popularMonth': '2026-10',
      })!;

  group('요즘 뜨는 곳 칸', () {
    tearDown(() {
      HotPlaceService.debugSetAreas(null);
      CourseApiServiceLocation.clear();
    });

    Future<void> pumpSection(WidgetTester tester) async {
      usePhoneSize(tester);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: HotPlacesSection())),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets("처음 읽기에 실패하면 '불러오지 못했어요'와 [다시 시도], 다시 시도하면 불러온다 (L15)", (tester) async {
      // 테스트에는 Firebase가 없어서 첫 읽기는 실패한다.
      HotPlaceService.debugSetAreas(null);
      await pumpSection(tester);

      expect(find.text('불러오지 못했어요'), findsOneWidget);
      expect(find.text('동네별로 요즘 뜨는 곳을 모으고 있어요'), findsNothing);

      HotPlaceService.debugSetAreas([area('yn', '연남', 37.5626, 126.9250, rising: [hot('1')])]);
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();

      expect(find.text('불러오지 못했어요'), findsNothing);
      expect(find.text('가게 1'), findsOneWidget);
    });

    testWidgets("기준 위치에서 3km 안에 동네가 없으면 '가까운 동네' 핀을 붙이지 않는다 (L19)", (tester) async {
      HotPlaceService.debugSetAreas([
        area('yn', '연남', 37.5626, 126.9250, rising: [hot('1')]),
        area('ss', '성수', 37.5446, 127.0557, rising: [hot('2')]),
      ]);
      // 부산 해운대
      CourseApiServiceLocation.setLocation(
        const SelectedLocation(displayName: '해운대구 우동', address: '', x: 129.1586, y: 35.1631),
      );
      await pumpSection(tester);
      expect(find.text('가게 1'), findsNothing); // 맨 앞(선택된) 동네는 성수
      expect(find.text('가게 2'), findsOneWidget);
      expect(find.byIcon(Icons.location_on_rounded), findsNothing);

      // 홍대입구역 → 연남(약 600m)에 핀
      CourseApiServiceLocation.setLocation(
        const SelectedLocation(displayName: '홍대입구역', address: '', x: 126.9245, y: 37.5575),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.location_on_rounded), findsOneWidget);
    });
  });

  group('요즘 뜨는 곳 시트', () {
    Future<void> openSheet(WidgetTester tester, void Function(BuildContext context) show) async {
      // 테스트 글꼴은 글자마다 정사각형이라 실제(Pretendard)보다 넓다. 숫자 칸이 넘치지 않게 넓은 화면에서 본다.
      tester.view.physicalSize = const Size(1800, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(onPressed: () => show(context), child: const Text('열기')),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
    }

    testWidgets('팀원 확인으로 통과한 곳은 기준을 넘은 줄을 사실대로 보여 준다 (L20)', (tester) async {
      final a = area('yn', '연남', 37.5626, 126.9250, rising: [
        hot('x', review: 'approved', extra: {
          'burst': 0.72,
          'sponsoredShare': 0.4,
          'googlePlaceId': '',
          'reasons': ['구글에 없어요', '한 주에 몰렸어요', '협찬 문구가 많아요'],
        }),
      ]);
      await openSheet(tester, (context) => showHotPlaceSheet(context, area: a, place: a.rising.first));

      expect(find.text('최근 한 주에 글이 몰렸어요'), findsOneWidget);
      expect(find.text('한 주에 몰리지 않았어요'), findsNothing);
      expect(find.text('협찬 문구가 있는 글이 약 40%예요'), findsOneWidget);
      expect(find.text('구글 지도에서 찾지 못했어요'), findsOneWidget);
      expect(find.textContaining('구글 확인은 서버가 집계할 때 했어요'), findsNothing);
      expect(find.text('팀원이 한 번 더 확인했어요'), findsOneWidget);
      expect(find.text('블로그 글을 직접 열어 봤어요'), findsOneWidget);
    });

    testWidgets('자동 통과한 곳은 기준 안쪽 문구 그대로', (tester) async {
      final a = area('yn', '연남', 37.5626, 126.9250, rising: [hot('y')]);
      await openSheet(tester, (context) => showHotPlaceSheet(context, area: a, place: a.rising.first));

      expect(find.text('한 주에 몰리지 않았어요'), findsOneWidget);
      expect(find.text('협찬 문구가 있는 글은 약 10%예요'), findsOneWidget);
      expect(find.text('최근 한 주에 글이 몰렸어요'), findsNothing);
      expect(find.text('팀원이 한 번 더 확인했어요'), findsNothing);
    });

    testWidgets('시트 안에서 띄운 안내는 시트에 가려지지 않고 시트 위에 뜬다 (L16)', (tester) async {
      final a = area('yn', '연남', 37.5626, 126.9250, popular: [
        // 열 수 없는 주소 → '페이지를 열지 못했어요'
        {'name': '식당', 'kakaoId': 'p1', 'lat': 37.56, 'lng': 126.92, 'localRank': 1, 'placeUrl': 'http://['},
      ]);
      await openSheet(tester, (context) => showPopularPlaceSheet(context, area: a, place: a.popular.first));

      await tester.tap(find.text('카카오맵에서 보기'));
      await tester.pumpAndSettle();

      final message = find.text('페이지를 열지 못했어요');
      expect(message, findsOneWidget);
      expect(find.descendant(of: find.byType(BottomSheet), matching: message), findsOneWidget);
      // 안내가 떠 있어도 시트 버튼은 그대로 누를 수 있다
      expect(find.text('이 장소로 코스 짜기').hitTestable(), findsOneWidget);
    });
  });
}
