import 'dart:convert';
import 'dart:math' as math;

import 'package:course_app/models/models.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/group_request_pick.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/cafe_seating.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:course_app/services/tmap_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-08 시연 P01 (홍대 토 14시): 모임 'AI에게 수정 요청하기'에서 카페 칸에 '디저트 맛집' 칩을 고르면
/// 후보 1등이 설빙(전국 매장이 많은 체인)이라 합친 코스의 카페가 설빙이 됐다. 칩은 종류를 고른 것이라
/// 처음 코스처럼 체인을 피한다 ([CourseApiService.groupWordsPool]의 chainRule). 체인뿐이면 칸이 비지 않게 남긴다.

const double _meterPerDegree = 6371000 * math.pi / 180;

(double, double) _at((double, double) base, {double north = 0}) => (base.$1, base.$2 + north / _meterPerDegree);

double _distance((double, double) a, (double, double) b) {
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.$2 - a.$2);
  final dLng = rad(b.$1 - a.$1);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.$2)) * math.cos(rad(b.$2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * 6371000 * math.asin(math.sqrt(h));
}

class _Spot {
  final String name;
  final String category;
  final (double, double) at;
  final Set<String> queries;
  final int rank;

  const _Spot(this.name, this.category, this.at, {this.queries = const {}, this.rank = 0});

  Map<String, dynamic> toJson() => {
        'id': name,
        'place_name': name,
        'category_name': category,
        'address_name': '서울 마포구 테스트동 1',
        'road_address_name': '서울 마포구 테스트로 1',
        'phone': '',
        'place_url': '',
        'x': '${at.$1}',
        'y': '${at.$2}',
        'distance': '0',
        'category_group_code': 'CE7',
      };
}

/// 가짜 카카오 키워드 검색: 검색어에 맞고 반경 안인 가게를 순서대로
class _FakeKakao {
  final List<_Spot> spots;

  _FakeKakao(this.spots);

  Future<http.Response> handle(http.Request request) async {
    final params = request.url.queryParameters;
    final query = params['query'] ?? '';
    final x = double.tryParse(params['x'] ?? '');
    final y = double.tryParse(params['y'] ?? '');
    final radius = double.tryParse(params['radius'] ?? '') ?? 20000;
    final hits = [
      for (final s in spots)
        if ((s.queries.isEmpty || s.queries.contains(query)) &&
            (x == null || y == null || _distance((x, y), s.at) <= radius))
          s,
    ]..sort((a, b) => a.rank.compareTo(b.rank));
    return http.Response(
      jsonEncode({'documents': [for (final s in hits) s.toJson()]}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Future<T> run<T>(Future<T> Function() body) => http.runWithClient(body, () => MockClient(handle));
}

class _FakeAi extends AiCourseService {
  @override
  Future<AiCoursePlan?> plan(CourseFlowData data, {required int maxStops}) async => null;
}

class _FakeTmap extends TmapService {
  @override
  Future<TmapWalkRoute?> pedestrianRoute({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    String startName = '출발지',
    String endName = '도착지',
  }) async =>
      null;
}

/// 가짜 Google: 모든 가게가 영업 중, 평점·리뷰는 [ratings] (없으면 4.2점 50개)
class _FakePlaceInfo extends PlaceInfoService {
  final Map<String, (double, int)> ratings;

  _FakePlaceInfo([this.ratings = const {}]);

  GooglePlace _of(String name) {
    final (rating, reviews) = ratings[name] ?? (4.2, 50);
    return GooglePlace(
      id: 'g-$name',
      name: name,
      address: '',
      lat: 0,
      lng: 0,
      rating: rating,
      userRatingCount: reviews,
      primaryType: 'cafe',
      googleMapsUri: '',
      photoNames: const [],
      businessStatus: 'OPERATIONAL',
    );
  }

  @override
  Future<GooglePlace?> lookup(KakaoPlace place) async => _of(place.name);

  @override
  Future<Map<String, GooglePlace?>> lookupAll(List<KakaoPlace> places) async => {
        for (final p in places) PlaceInfoService.keyOf(p): _of(p.name),
      };
}

const _dessert = '음식점 > 카페 > 테마카페 > 디저트카페';
const _coffee = '음식점 > 카페 > 커피전문점';
const base = (126.9246, 37.5571);

CourseFlowData _groupFlow({String? cafeKind}) => CourseFlowData(mode: FlowMode.friends)
  ..date = DateTime(2026, 12, 12)
  ..startTime = const TimeOfDay(hour: 14, minute: 0)
  ..durationHours = 4
  ..maxWalkMinutes = 15
  ..meetingLocation = SelectedLocation(displayName: '홍대입구역', address: '', x: base.$1, y: base.$2)
  ..cafeKind = cafeKind;

void main() {
  late DebugPrintCallback originalPrint;

  setUp(() {
    CourseApiService.resetHistory();
    originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    // 디저트카페는 앉을 자리 후기가 있어야 카페 칸에 넣는다 (2026-12-05). 여기서는 모두 앉을 수 있다고 둔다
    PlaceConditionService.debugSeats =
        (place) async => const SeatEvidence(SeatVerdict.yes, quote: '…좌석이 넉넉…', yesBlogs: 2);
  });

  tearDown(() {
    debugPrint = originalPrint;
    PlaceConditionService.debugSeats = null;
  });

  CourseApiService api([Map<String, (double, int)> more = const {}]) => CourseApiService(
        ai: _FakeAi(),
        tmap: _FakeTmap(),
        // 체인이 평점·리뷰가 더 좋아도 (설빙이 앞에 섰던 시연과 같게)
        placeInfo: _FakePlaceInfo({'설빙 홍대입구역점': (4.5, 900), ...more}),
      );

  Future<List<String>> pool(List<_Spot> spots,
      {bool chainRule = true, String? cafeKind, RequestPick? pick, Map<String, (double, int)> ratings = const {}}) async {
    final want = pick ?? const RequestPick('카페', '디저트 맛집');
    final found = await _FakeKakao(spots).run(() => api(ratings).groupWordsPool(
          '카페',
          _groupFlow(cafeKind: cafeKind),
          center: SelectedLocation(displayName: '', address: '', x: base.$1, y: base.$2),
          radius: 800,
          time: '15:30 ~ 16:30',
          queries: want.queries(),
          keep: (p) => want.matches(p.categoryName, p.name),
          chainRule: chainRule,
        ));
    return [for (final (place, _) in found.places) place.name];
  }

  final spots = [
    _Spot('설빙 홍대입구역점', _dessert, _at(base, north: 100), queries: {'디저트카페'}, rank: 0),
    _Spot('소과당', _dessert, _at(base, north: 200), queries: {'디저트카페'}, rank: 1),
    _Spot('모모제과', '음식점 > 간식 > 제과,베이커리', _at(base, north: 250), queries: {'베이커리'}, rank: 2),
    // 디저트카페로 찾았지만 업종은 커피전문점 (디저트 맛집 칩에 맞지 않는다)
    _Spot('동네커피', _coffee, _at(base, north: 150), queries: {'디저트카페'}, rank: 3),
  ];

  test('디저트 맛집 칩: 체인 아닌 디저트 가게가 있으면 설빙은 후보에서 뺀다', () async {
    final names = await pool(spots);
    expect(names, isNot(contains('설빙 홍대입구역점')));
    expect(names, containsAll(['소과당', '모모제과']));
  });

  test('칩에 맞지 않는 곳(커피전문점)은 확인하기 전에 거른다', () async {
    final names = await pool(spots);
    expect(names, isNot(contains('동네커피')));
  });

  test('체인뿐이면 칸이 비지 않게 체인도 남긴다', () async {
    final names = await pool([spots[0], spots[3]]);
    expect(names, ['설빙 홍대입구역점']);
  });

  test('카페 종류로 프랜차이즈를 고른 모임은 체인을 피하지 않는다', () async {
    final names = await pool(spots, cafeKind: '프랜차이즈');
    expect(names, contains('설빙 홍대입구역점'));
  });

  test('체인 규칙을 켜지 않으면 (말로 브랜드를 바란 경우) 체인도 그대로 후보', () async {
    final names = await pool(spots, chainRule: false);
    expect(names, contains('설빙 홍대입구역점'));
  });

  // 2026-12-10 사용자 결정 ("'검증된'이라고 했으면 리뷰가 좀 있어야 한다, 업종에 치우치지 마").
  // 명지전문대 모임: 리뷰 없는 디저트카페(요거트퍼플)가 카페 칸에, 리뷰 없는 레코드 가게가 의견 요청으로 활동 칸에 들어갔다.
  group('리뷰가 약한 곳 (Google 리뷰 5개 미만 + 최근 블로그 글 3개 미만)', () {
    const noReviews = (0.0, 0);

    test('의견 요청 예비 장소: 리뷰가 약한 곳은 검증된 곳이 있으면 뺀다', () async {
      final names = await pool(spots, ratings: {'소과당': noReviews});
      expect(names, isNot(contains('소과당')));
      expect(names, contains('모모제과'));
    });

    test('의견 요청 예비 장소: 리뷰가 약한 곳뿐이면 비운다 (검증된 처음 코스 장소를 바꾸지 않게)', () async {
      final names = await pool([spots[1]], ratings: {'소과당': noReviews});
      expect(names, isEmpty);
    });

    Future<List<String>> slotPool(List<_Spot> spots, Map<String, (double, int)> ratings) async {
      final found = await _FakeKakao(spots).run(() => api(ratings).groupSlotPool(
            '카페',
            null,
            _groupFlow(),
            center: SelectedLocation(displayName: '', address: '', x: base.$1, y: base.$2),
            radii: const [800],
            time: '15:30 ~ 16:30',
          ));
      return [for (final (place, _) in found.places) place.name];
    }

    final cafes = [
      _Spot('리뷰없는 디저트', _dessert, _at(base, north: 100), rank: 0),
      _Spot('골목커피', _coffee, _at(base, north: 200), rank: 1),
    ];

    test('처음 코스 후보: 검증된 카페가 있으면 리뷰 없는 디저트카페는 업종이 더 맞아도 뺀다', () async {
      final names = await slotPool(cafes, {'리뷰없는 디저트': noReviews});
      expect(names, isNot(contains('리뷰없는 디저트')));
      expect(names, contains('골목커피'));
    });

    test('처음 코스 후보: 평점 4.0 미만이거나 리뷰가 적은 카페는 평점·리뷰 기준을 넘는 카페가 있으면 뺀다', () async {
      final names = await slotPool([
        ...cafes.skip(1),
        _Spot('평점 낮은 카페', _coffee, _at(base, north: 150), rank: 2),
        _Spot('리뷰 적은 카페', _coffee, _at(base, north: 250), rank: 3),
      ], {'골목커피': (4.3, 40), '평점 낮은 카페': (3.3, 900), '리뷰 적은 카페': (4.6, 12)});
      expect(names, ['골목커피']);
    });

    test('처음 코스 후보: 기준을 넘는 곳이 없으면 한 단계 내려가 검증된 곳을 쓴다 (리뷰 없는 곳은 그래도 뺀다)', () async {
      final names = await slotPool([
        ...cafes,
        _Spot('평점 낮은 카페', _coffee, _at(base, north: 150), rank: 2),
      ], {'리뷰없는 디저트': noReviews, '골목커피': (3.9, 300), '평점 낮은 카페': (3.7, 80)});
      expect(names, containsAll(['골목커피', '평점 낮은 카페']));
      expect(names, isNot(contains('리뷰없는 디저트')));
    });

    test('처음 코스 후보: 리뷰가 약한 곳뿐이면 칸이 비지 않게 남긴다', () async {
      final names = await slotPool([cafes[0]], {'리뷰없는 디저트': noReviews});
      expect(names, ['리뷰없는 디저트']);
    });

    // 2026-12-10 남가좌동 모임: 한 사람이 고른 문구·굿즈에 맞는 곳이 리뷰 없는 문구점뿐이라 그대로 활동 칸에 들어갔다
    test('처음 코스 후보: 고른 활동에 맞는 곳이 리뷰 없는 곳뿐이면 다른 검증된 활동으로 넘어간다', () async {
      final flow = _groupFlow();
      flow.activities.add('문구·굿즈');
      final found = await _FakeKakao([
        _Spot('월드콜렉션', '가정,생활 > 문구,사무용품 > 디자인문구', _at(base, north: 100), rank: 0),
        _Spot('동네책방', '문화,예술 > 도서 > 서점', _at(base, north: 200), rank: 1),
      ]).run(() => api({'월드콜렉션': noReviews, '동네책방': (4.5, 300)}).groupSlotPool(
            '활동',
            null,
            flow,
            center: SelectedLocation(displayName: '', address: '', x: base.$1, y: base.$2),
            radii: const [800],
            time: '15:30 ~ 16:30',
          ));
      final names = [for (final (place, _) in found.places) place.name];
      expect(names, isNot(contains('월드콜렉션')));
      expect(names, contains('동네책방'));
    });

    // 같은 날 이어서 "애매한 곳도 빼": 리뷰는 있지만 평점·리뷰 기준(활동 4.0점·30개)에 못 미치는 곳도 모임이면 뺀다
    test('처음 코스 후보: 고른 활동에 맞는 곳이 기준 미달이면 기준을 넘는 다른 활동으로 넘어간다', () async {
      final flow = _groupFlow();
      flow.activities.add('문구·굿즈');
      final found = await _FakeKakao([
        _Spot('애매한문구', '가정,생활 > 문구,사무용품 > 디자인문구', _at(base, north: 100), rank: 0),
        _Spot('동네책방', '문화,예술 > 도서 > 서점', _at(base, north: 200), rank: 1),
      ]).run(() => api({'애매한문구': (3.3, 15), '동네책방': (4.5, 300)}).groupSlotPool(
            '활동',
            null,
            flow,
            center: SelectedLocation(displayName: '', address: '', x: base.$1, y: base.$2),
            radii: const [800],
            time: '15:30 ~ 16:30',
          ));
      final names = [for (final (place, _) in found.places) place.name];
      expect(names, isNot(contains('애매한문구')));
      expect(names, contains('동네책방'));
    });
  });
}
