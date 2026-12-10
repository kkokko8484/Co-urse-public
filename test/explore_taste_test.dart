import 'package:course_app/models/models.dart';
import 'package:course_app/screens/course_screen.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/explore_taste.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 탐색 탭 '내 취향 맞춤 | 모든 가게'와 '리뷰 많은 순' (2026-12-08 사용자 요청)
void main() {
  KakaoPlace place(String id, String name, String category, int distance) => KakaoPlace(
        id: id,
        name: name,
        categoryName: category,
        addressName: '서울 성동구',
        roadAddressName: '',
        phone: '',
        placeUrl: '',
        x: 127.05,
        y: 37.54,
        distance: distance,
        categoryGroupCode: category.startsWith('음식점 > 카페') ? 'CE7' : 'FD6',
      );

  group('찾을 것 (ExploreTaste)', () {
    const taste = UserPreferences(
      foodTypes: ['국물요리', '면요리', '일식', '마라탕'],
      conditions: ['카페:디저트 맛집', '술집:단체석'],
      activities: ['클라이밍', '전시'],
    );

    test('맛집: 순위가 높은 음식일수록 많이 찾고, 기준 한 줄을 보여 준다', () {
      final s = ExploreTaste.searchFor('맛집', taste)!;
      expect(s.queries, [('국밥', 5), ('칼국수', 5), ('일식 맛집', 6), ('마라탕 맛집', 3)]);
      expect(s.basis, '한식(국물요리, 면요리) · 일식 · 마라탕 기준');
      expect(s.fits!(place('1', '청진옥', '음식점 > 한식 > 해장국', 100)), isTrue);
      expect(s.fits!(place('2', '고등어 정식', '음식점 > 한식 > 해물,생선', 100)), isFalse);
    });

    test('카페·디저트는 카페 조건, 술집은 업종으로 가를 수 있는 조건만, 놀거리는 활동', () {
      expect(ExploreTaste.searchFor('카페', taste)!.queries, [('디저트카페', 8), ('베이커리', 8)]);
      expect(ExploreTaste.searchFor('디저트', taste)!.basis, '디저트 기준');
      // 단체석은 후기로 보는 조건이라 가게 종류를 가를 수 없다
      expect(ExploreTaste.searchFor('술집', taste), isNull);
      expect(ExploreTaste.searchFor('디저트', const UserPreferences(foodTypes: ['한식'])), isNull);
      expect(ExploreTaste.noneLine('디저트'), '디저트 취향은 설문에 없어서 모든 가게를 보여 드려요');
      final play = ExploreTaste.searchFor('놀거리', taste)!;
      expect(play.queries.map((q) => q.$1), ['클라이밍', '전시']);
      expect(play.basis, '클라이밍 · 전시 기준');
      expect(ExploreTaste.searchFor('공원', taste), isNull);
    });

    test('전체는 음식 둘 + 카페 + 활동을 섞는다', () {
      final s = ExploreTaste.searchFor('전체', taste)!;
      expect(s.queries.map((q) => q.$1), ['국밥', '칼국수', '디저트카페', '클라이밍', '전시']);
      expect(s.basis, '한식(국물요리, 면요리) · 일식 · 마라탕 · 카페 디저트 · 클라이밍 · 전시 기준');
      expect(ExploreTaste.searchFor('전체', const UserPreferences()), isNull);
    });

    test('못 먹는 음식에 걸리는 곳은 맞춤에서 뺀다', () {
      const seafood = UserPreferences(dietaryRestrictions: ['해산물']);
      expect(ExploreTaste.clashesWithDiet(place('1', '바다횟집', '음식점 > 한식 > 해물,생선 > 회', 100), seafood), isTrue);
      expect(ExploreTaste.clashesWithDiet(place('2', '청진옥', '음식점 > 한식 > 해장국', 100), seafood), isFalse);
    });
  });

  group('탐색 화면', () {
    tearDown(CourseApiServiceLocation.clear);

    final byQuery = <String, List<KakaoPlace>>{
      // 모든 가게 ('맛집' 검색): 카페가 섞여 나온다
      '맛집': [place('a', '동네카페', '음식점 > 카페', 50), place('b', '청진옥', '음식점 > 한식 > 해장국', 300)],
      '국밥': [
        place('b', '청진옥', '음식점 > 한식 > 해장국', 300),
        place('c', '순대국 명가', '음식점 > 한식 > 순대', 200),
        place('d', '고등어 정식', '음식점 > 한식 > 해물,생선', 100),
      ],
      '일식 맛집': [place('e', '스시이도', '음식점 > 일식 > 초밥,롤', 400)],
    };
    final asked = <String>[];

    Future<void> pump(WidgetTester tester, UserPreferences? taste, {Map<String, int> reviews = const {}}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      asked.clear();
      CourseApiServiceLocation.setLocation(
        const SelectedLocation(displayName: '성수', address: '', x: 127.05, y: 37.54),
      );
      await tester.pumpWidget(MaterialApp(
        home: CourseScreen(
          watchTaste: () => Stream.value(taste),
          searchKeyword: (query, {required size, required x, required y}) async {
            asked.add(query);
            return byQuery[query] ?? const [];
          },
          reviewCountsOf: (places) async => {
            for (final p in places)
              if (reviews[p.id] case final n?) p.id: n,
          },
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('맛집').first);
      await tester.pumpAndSettle();
    }

    testWidgets('맛집: 내 취향 맞춤이 기본, 고른 음식 가게만 (다른 종류·카페는 빼고)', (tester) async {
      await pump(tester, const UserPreferences(foodTypes: ['국물요리', '일식']));

      expect(find.text('내 취향 맞춤'), findsOneWidget);
      expect(find.text('모든 가게'), findsOneWidget);
      expect(find.text('한식(국물요리) · 일식 기준'), findsOneWidget);
      expect(asked, containsAll(['국밥', '일식 맛집']));
      expect(find.text('청진옥'), findsOneWidget);
      expect(find.text('순대국 명가'), findsOneWidget);
      expect(find.text('스시이도'), findsOneWidget);
      expect(find.text('고등어 정식'), findsNothing);
      expect(find.text('동네카페'), findsNothing);

      // 모든 가게: 예전처럼 '맛집' 검색 그대로
      await tester.tap(find.text('모든 가게'));
      await tester.pumpAndSettle();
      expect(find.text('동네카페'), findsOneWidget);
      expect(find.text('한식(국물요리) · 일식 기준'), findsNothing);
    });

    testWidgets("'가까운 순'을 누르면 리뷰 많은 순으로 바꿀 수 있다", (tester) async {
      await pump(tester, const UserPreferences(foodTypes: ['국물요리', '일식']), reviews: {'b': 1234, 'e': 80});

      double y(String name) => tester.getTopLeft(find.text(name)).dy;
      // 가까운 순: 순대국 명가(200m) → 청진옥(300m) → 스시이도(400m)
      expect(y('순대국 명가'), lessThan(y('청진옥')));

      await tester.tap(find.text('가까운 순'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('리뷰 많은 순'));
      await tester.pumpAndSettle();

      expect(find.text('리뷰 많은 순'), findsOneWidget);
      // 청진옥(1,234) → 스시이도(80) → 순대국 명가(모름)
      expect(y('청진옥'), lessThan(y('스시이도')));
      expect(y('스시이도'), lessThan(y('순대국 명가')));
      expect(find.textContaining('리뷰 1,234'), findsOneWidget);
    });

    testWidgets('취향이 없으면(로그아웃·저장 안 함) 스위치 없이 모든 가게', (tester) async {
      await pump(tester, null);

      expect(find.text('내 취향 맞춤'), findsNothing);
      expect(find.text('동네카페'), findsOneWidget);
      expect(find.text('가까운 순'), findsOneWidget);
    });

    testWidgets('디저트는 설문에 취향이 없으면 모든 가게로 보여 주고 까닭을 한 줄로', (tester) async {
      await pump(tester, const UserPreferences(foodTypes: ['한식']));
      await tester.tap(find.text('디저트'));
      await tester.pumpAndSettle();

      expect(find.text('내 취향 맞춤'), findsOneWidget);
      expect(find.text('디저트 취향은 설문에 없어서 모든 가게를 보여 드려요'), findsOneWidget);
    });
  });
}
