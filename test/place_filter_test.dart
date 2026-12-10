import 'package:course_app/screens/ai_place_screen.dart';
import 'package:course_app/services/blog_activity_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_filter.dart';
import 'package:flutter_test/flutter_test.dart';

KakaoPlace place(String name, int distance) => KakaoPlace(
      id: name,
      name: name,
      categoryName: '음식점 > 한식 > 육류,고기',
      addressName: '서울 성동구 성수동2가 1',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 127.05,
      y: 37.54,
      distance: distance,
      categoryGroupCode: 'FD6',
    );

/// 토요일(구글 요일 6) [open]~[close]시 영업. hours가 null이면 영업시간 정보 없음
GooglePlace info({double? rating, int count = 100, (int, int)? hours, bool allDay = false}) => GooglePlace(
      id: 'g',
      name: '',
      address: '',
      lat: 0,
      lng: 0,
      rating: rating,
      userRatingCount: count,
      primaryType: '',
      googleMapsUri: '',
      photoNames: const [],
      openPeriods: allDay
          ? const [(0, 0, null, null)]
          : hours == null
              ? null
              : [(6, hours.$1 * 60, 6, hours.$2 * 60)],
    );

void main() {
  // 2026-11-14는 토요일
  final sat18 = DateTime(2026, 11, 14, 18, 0);

  group('영업 상태', () {
    test('영업 중, 1시간 안에 마감, 영업 종료, 정보 없음, 24시간', () {
      expect(openStateAt(info(hours: (11, 22)), sat18).$1, OpenState.open);
      final soon = openStateAt(info(hours: (11, 19)), DateTime(2026, 11, 14, 18, 30));
      expect(soon.$1, OpenState.closingSoon);
      expect(openLabel(soon.$1, soon.$2), '19:00 마감');
      expect(openStateAt(info(hours: (11, 15)), sat18).$1, OpenState.closed);
      expect(openStateAt(info(), sat18).$1, OpenState.unknown);
      expect(openStateAt(null, sat18).$1, OpenState.unknown);
      expect(openStateAt(info(allDay: true), sat18).$1, OpenState.open);
    });

    test('시간을 정하면 문구가 "그 시간"으로', () {
      expect(openLabel(OpenState.open, null, chosen: true), '그 시간 영업');
      expect(openLabel(OpenState.closed, null, chosen: true), '그 시간 영업 안 함');
      expect(openLabel(OpenState.unknown, null), '영업시간 정보 없음');
    });
  });

  group('필터', () {
    final open = PlaceRow(place: place('여는 곳', 300), info: info(rating: 4.4, hours: (11, 22)), checked: true);
    final closed = PlaceRow(place: place('닫은 곳', 200), info: info(rating: 4.6, hours: (11, 15)), checked: true);
    final park = PlaceRow(place: place('공원', 100), info: info(rating: 4.6), checked: true); // 영업시간 없음
    final noRating = PlaceRow(place: place('평점 없는 곳', 150), checked: true);
    final fewReviews = PlaceRow(place: place('리뷰 2개', 120), info: info(rating: 5.0, count: 2), checked: true);
    final far = PlaceRow(place: place('먼 곳', 1500), info: info(rating: 4.1, hours: (11, 22)), checked: true);
    final rows = [open, closed, park, noRating, fewReviews, far];
    List<String> names(List<PlaceRow> r) => [for (final x in r) x.place.name];

    test('영업 중: 닫은 곳만 빼고, 영업시간 모르는 곳은 남기되 뒤로', () {
      final r = applyPlaceFilter(rows, const PlaceFilter(openOnly: true), sat18);
      expect(names(r), isNot(contains('닫은 곳')));
      expect(names(r).take(2), ['여는 곳', '먼 곳']); // 아는 곳 먼저 (가까운 순)
      expect(names(r), containsAll(['공원', '평점 없는 곳']));
    });

    test('시간 정하기: 그 시각에 여는 곳 (토 13시면 닫은 곳도 연다)', () {
      final r = applyPlaceFilter(rows, PlaceFilter(openOnly: true, openAt: DateTime(2026, 11, 14, 13)), sat18);
      expect(names(r), contains('닫은 곳'));
    });

    test('평점 4.0+: 평점 없거나 리뷰 5개 미만은 뺀다', () {
      final r = applyPlaceFilter(rows, const PlaceFilter(minRating: 4.0), sat18);
      expect(names(r), unorderedEquals(['여는 곳', '닫은 곳', '공원', '먼 곳']));
    });

    test('걸어서 10분: 먼 곳은 빠진다', () {
      final r = applyPlaceFilter(rows, const PlaceFilter(maxWalkMinutes: 10), sat18);
      expect(names(r), isNot(contains('먼 곳')));
      expect(names(r), contains('여는 곳'));
    });

    test('정렬: 가까운, 리뷰 많은, 평점 높은, 요즘 뜨는', () {
      expect(names(applyPlaceFilter(rows, PlaceFilter.none, sat18)).first, '공원');
      final trendRows = [
        PlaceRow(place: place('a', 100), recentPosts: 3, checked: true),
        PlaceRow(place: place('b', 200), recentPosts: 30, checked: true),
        PlaceRow(place: place('c', 300), checked: true),
      ];
      expect(names(applyPlaceFilter(trendRows, const PlaceFilter(sort: PlaceSort.trending), sat18)), ['b', 'a', 'c']);
      final rated = applyPlaceFilter(rows, const PlaceFilter(sort: PlaceSort.rating), sat18);
      expect(names(rated).take(2), unorderedEquals(['닫은 곳', '공원'])); // 4.6
      expect(names(rated).last, isIn(['평점 없는 곳', '리뷰 2개'])); // 믿을 평점 없으면 뒤로
    });

    test('켠 조건을 말로', () {
      expect(const PlaceFilter(openOnly: true, minRating: 4.5, maxWalkMinutes: 10).labels(),
          ['영업 중', '평점 4.5+', '걸어서 10분']);
      expect(PlaceFilter(openOnly: true, openAt: sat18).labels(), ['11/14(토) 18:00 영업']);
    });
  });

  group('AI로 넘길 때', () {
    test('앞서 한 말과 첫 인사, 0곳이면 넓혀 찾기 예시', () {
      const from = AiPlaceContext(query: '갈비', areaName: '성수동2가', filters: ['영업 중', '걸어서 10분']);
      expect(from.sentence, '성수동2가 근처 갈비 (영업 중, 걸어서 10분)');
      expect(from.greeting, contains('"갈비"에서 뭘 더 원해요?'));

      const empty = AiPlaceContext(query: '갈비', areaName: '성수동2가', filters: ['걸어서 10분'], empty: true);
      expect(empty.greeting, contains('없었어요'));
      expect(empty.suggestions, contains('걸어서 20분까지 괜찮아'));
      expect(empty.suggestions, isNot(contains('평점 4.0도 괜찮아')));
    });
  });

  test('후기 조각: 태그를 지우고 가게 이름이 든 글만', () {
    final picked = BlogActivityService.pickSnippets([
      '<b>성수 숯불갈비</b> 다녀옴 / 매장 앞 &quot;주차&quot; 가능해서 편했어요',
      '다른 가게 이야기 / 주차 불가',
      '성수숯불갈비 단체석 / 12명도 앉을 수 있는 룸',
    ], core: '성수숯불갈비');
    expect(picked, hasLength(2));
    expect(picked.first, contains('"주차" 가능'));
    expect(picked.first, isNot(contains('<b>')));
  });
}
