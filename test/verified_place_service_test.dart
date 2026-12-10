import 'package:course_app/services/verified_place_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 홈 '검증된 동네 맛집' 데이터: 태그·순서·걸어서 20분·가까운 곳·코스 시작 (analysis/verified_places)
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const baseLat = 37.5;
  const baseLng = 127.0;
  // 북쪽으로 [meters]만큼 떨어진 위도
  double north(double meters) => baseLat + meters / 111320;

  VerifiedPlace place(
    String name, {
    double meters = 300,
    List<List<Object>> ranks = const [
      ['마포구', '전체', 'L', 1],
    ],
    String chartCategory = '한식',
    String kakaoCategory = '음식점 > 한식',
    String kakaoId = '',
  }) {
    return VerifiedPlace.fromJson({
      'n': name,
      'g': '마포구',
      'a': '서울 마포구 어딘가 1',
      'lat': north(meters),
      'lng': baseLng,
      'c': kakaoCategory,
      'cc': chartCategory,
      'k': kakaoId,
      'r': ranks,
    })!;
  }

  group('태그', () {
    test('구 전체 순위면 현지인 먼저, 없으면 방문객', () {
      final a = place('가', ranks: [
        ['마포구', '전체', 'V', 1],
        ['마포구', '전체', 'L', 4],
      ]);
      expect(a.tag, '현지인 4위');
      expect(a.strongTag, isTrue);

      final b = place('나', ranks: [
        ['마포구', '전체', 'V', 9],
        ['마포구', '한식', 'L', 2],
      ]);
      expect(b.tag, '방문객 9위');
      expect(b.strongTag, isFalse);
    });

    test('종류별 순위만 있으면 그 가게 업종으로', () {
      expect(
        place('빵', chartCategory: '제과점', ranks: [
          ['서대문구', '카페&베이커리', 'L', 2],
        ]).tag,
        '빵집 2위',
      );
      expect(
        place('떡볶이', chartCategory: '분식', ranks: [
          ['서대문구', '기타', 'V', 2],
          ['서대문구', '기타', 'L', 3],
        ]).tag,
        '분식 3위',
      );
      expect(
        place('갈비', ranks: [
          ['서대문구', '한식', 'L', 10],
        ]).tag,
        '한식 10위',
      );
      expect(
        place('샤브', chartCategory: '전문음식점', ranks: [
          ['서대문구', '외국식', 'L', 4],
        ]).tag,
        '외국식 4위',
      );
    });

    test('시트 순위는 구 전체 → 종류별, 같은 목록은 한 번만', () {
      final p = place('감나무집', ranks: [
        ['마포구', '한식', 'L', 1],
        ['마포구', '전체', 'V', 1],
        ['마포구', '전체', 'L', 1],
        ['마포구', '전체', 'L', 3],
      ]);
      expect(p.topRanks().map((r) => r.label), ['마포구 현지인 1위', '마포구 방문객 1위']);
      expect(p.topRanks(5).map((r) => r.label), ['마포구 현지인 1위', '마포구 방문객 1위', '마포구 한식 현지인 1위']);
    });
  });

  group('걸어서 20분 안', () {
    test('구 전체 순위 → 종류별, 현지인 먼저, 높은 순위, 가까운 순', () {
      final places = [
        place('종류별 1위', meters: 100, ranks: [
          ['마포구', '한식', 'L', 1],
        ]),
        place('방문객 1위', meters: 100, ranks: [
          ['마포구', '전체', 'V', 1],
        ]),
        place('현지인 2위', meters: 200, ranks: [
          ['마포구', '전체', 'L', 2],
        ]),
        place('현지인 1위 멀리', meters: 900, ranks: [
          ['마포구', '전체', 'L', 1],
        ]),
        place('현지인 1위 가까이', meters: 300, ranks: [
          ['마포구', '전체', 'L', 1],
        ]),
        place('너무 멂', meters: 1100),
      ];
      final near = VerifiedPlaceService.near(places, lat: baseLat, lng: baseLng);
      expect(near.map((e) => e.place.name), ['현지인 1위 가까이', '현지인 1위 멀리', '현지인 2위', '방문객 1위', '종류별 1위']);
      expect(near.every((e) => e.walkMinutes <= VerifiedPlaceService.walkLimitMinutes), isTrue);
    });

    test('20분 안에 없으면 3km 안에서 가까운 곳 세 곳', () {
      final places = [
        place('1.2km', meters: 1200),
        place('2km', meters: 2000),
        place('1.5km', meters: 1500),
        place('2.5km', meters: 2500),
        place('5km', meters: 5000),
      ];
      expect(VerifiedPlaceService.near(places, lat: baseLat, lng: baseLng), isEmpty);
      final closest = VerifiedPlaceService.closest(places, lat: baseLat, lng: baseLng);
      expect(closest.map((e) => e.place.name), ['1.2km', '1.5km', '2km']);
      expect(VerifiedPlaceService.closest(places, lat: 35.1, lng: 129.0), isEmpty);
    });
  });

  group('업종·코스 시작', () {
    test('목록 업종은 카카오 분류 끝을 읽기 쉽게', () {
      expect(place('a', kakaoCategory: '음식점 > 한식 > 족발,보쌈').categoryLabel, '족발·보쌈');
      expect(place('b', kakaoCategory: '음식점 > 카페 > 커피전문점').categoryLabel, '카페');
      expect(place('c', kakaoCategory: '', chartCategory: '제과점').categoryLabel, '베이커리');
    });

    test('카페는 카페 칸, 나머지는 식사 칸으로 코스를 시작한다', () {
      final cafe = place('카페', chartCategory: '카페기타', kakaoCategory: '음식점 > 카페', kakaoId: '123');
      expect(cafe.isCafeOrBakery, isTrue);
      expect(cafe.toStartPlace().categoryGroupCode, 'CE7');
      expect(cafe.toStartPlace().placeUrl, 'https://place.map.kakao.com/123');

      final meal = place('식당');
      expect(meal.isCafeOrBakery, isFalse);
      expect(meal.toStartPlace().categoryGroupCode, 'FD6');
      expect(meal.toStartPlace().note, contains('마포구 현지인 1위'));
    });

    test('달 표시', () {
      const data = VerifiedPlaceData(month: '2026-10', places: []);
      expect(data.monthLabel, '10월');
      expect(data.fullMonthLabel, '2026년 10월');
    });
  });

  group('앱에 넣은 데이터 (assets/data/verified_places_seoul.json)', () {
    test('읽히고, 체인은 프랜차이즈로 표시되고, 남가좌동에서 걸어서 20분 안 목록이 순서대로 나온다', () async {
      final data = await VerifiedPlaceService.load(bundle: rootBundle);
      expect(data.places.length, greaterThan(1200));
      expect(data.monthLabel, isNotEmpty);

      // 2026-12-08: 체인(프랜차이즈)도 넣는다 (ch: 1). 데이터를 만들 때 체인으로 본 202곳
      expect(data.places.where((p) => p.isChain).length, 202);
      expect(data.places.firstWhere((p) => p.name == '애슐리퀸즈 명지대점').isChain, isTrue);
      // 2026-12-02: 매장이 30곳 안 되는 브랜드는 체인으로 보지 않는다 (김영모과자점 7곳, 하이디라오 14곳)
      expect(data.places.firstWhere((p) => p.name.startsWith('김영모과자점')).isChain, isFalse);
      expect(data.places.firstWhere((p) => p.name.startsWith('하이디라오')).isChain, isFalse);

      // 카카오 남가좌동 대표 좌표
      final near = VerifiedPlaceService.near(data.places, lat: 37.575547, lng: 126.919548);
      expect(near, isNotEmpty);
      for (var i = 1; i < near.length; i++) {
        expect(VerifiedPlaceService.compare(near[i - 1], near[i]), lessThanOrEqualTo(0));
      }
    });

    test('홈 구 순위: 25개 구 모두 현지인 1~5위가 빈칸 없이 나온다 (서대문구 5위는 프랜차이즈)', () async {
      final data = await VerifiedPlaceService.load(bundle: rootBundle);
      final gus = {for (final p in data.places) for (final r in p.ranks) r.gu};
      expect(gus, hasLength(25));
      for (final gu in gus) {
        final top = VerifiedPlaceService.guTop(data.places, gu, lat: 37.5665, lng: 126.978);
        expect([for (final t in top) t.rank.rank], [1, 2, 3, 4, 5], reason: gu);
      }

      // 남가좌동에서 본 서대문구: 전에는 5위 애슐리퀸즈가 체인이라 빠져서 순위가 비었다
      final top = VerifiedPlaceService.guTop(data.places, '서대문구', lat: 37.575547, lng: 126.919548);
      expect(top.first.place.name, '모래내설농탕 본점');
      expect(top.last.place.name, '애슐리퀸즈 명지대점');
      expect(top.last.place.isChain, isTrue);
    });
  });

  group('홈 구 순위 (guTop)', () {
    test('그 구 현지인 전체 목록만 순위대로, 다른 구·방문객·종류별 목록은 빼고, 먼 곳은 km로', () {
      final places = [
        place('삼위', meters: 400, ranks: [
          ['마포구', '전체', 'L', 3],
        ]),
        place('일위', meters: 200, ranks: [
          ['마포구', '전체', 'L', 1],
        ]),
        place('먼이위', meters: 5000, ranks: [
          ['마포구', '전체', 'L', 2],
        ]),
        place('방문객', ranks: [
          ['마포구', '전체', 'V', 1],
        ]),
        place('한식만', ranks: [
          ['마포구', '한식', 'L', 1],
        ]),
        place('옆구', ranks: [
          ['서대문구', '전체', 'L', 1],
        ]),
      ];
      final top = VerifiedPlaceService.guTop(places, '마포구', lat: baseLat, lng: baseLng);
      expect([for (final t in top) t.place.name], ['일위', '먼이위', '삼위']);
      expect(top[0].distanceLabel, startsWith('도보 '));
      expect(top[1].distanceLabel, '5.0km');
      expect(top[1].rank.label, '마포구 현지인 2위');
      expect(VerifiedPlaceService.guTop(places, '마포구', lat: baseLat, lng: baseLng, count: 2), hasLength(2));
    });

    test('ch가 1이면 프랜차이즈', () {
      final chain = VerifiedPlace.fromJson({
        'n': '체인집',
        'g': '마포구',
        'a': '서울 마포구 1',
        'lat': baseLat,
        'lng': baseLng,
        'r': [
          ['마포구', '전체', 'L', 5],
        ],
        'ch': 1,
      })!;
      expect(chain.isChain, isTrue);
      expect(place('동네집').isChain, isFalse);
    });
  });

  group('전국 시도 데이터 (2026-12-09)', () {
    test('시도 파일 이름: 카카오 주소 첫 낱말과 시군구로', () {
      expect(VerifiedPlaceService.sidoOf('서울 마포구 연남동 1', '마포구'), 'seoul');
      expect(VerifiedPlaceService.sidoOf('부산 부산진구 부전동', '부산진구'), 'busan');
      expect(VerifiedPlaceService.sidoOf('경기 수원시 팔달구 남창동', '수원시 팔달구'), 'gyeonggi');
      expect(VerifiedPlaceService.sidoOf('강원특별자치도 춘천시 조양동', '춘천시'), 'gangwon');
      expect(VerifiedPlaceService.sidoOf('전북특별자치도 전주시 완산구 풍남동', '전주시 완산구'), 'jeonbuk');
      expect(VerifiedPlaceService.sidoOf('충남 천안시 서북구 불당동', '천안시 서북구'), 'chungnam');
      expect(VerifiedPlaceService.sidoOf('세종특별자치시 나성동', ''), 'sejong');
      // 광주·전남 통합특별시: 구면 광주, 시·군이면 전남
      expect(VerifiedPlaceService.sidoOf('전남광주통합특별시 동구 충장로1가', '동구'), 'gwangju');
      expect(VerifiedPlaceService.sidoOf('전남광주통합특별시 여수시 중앙동', '여수시'), 'jeonnam');
      expect(VerifiedPlaceService.sidoOf('어딘가 무슨구', '무슨구'), '');
    });

    test('시도 파일이 모두 읽히고, 목록마다 현지인 1~5위가 빈칸 없이 나온다', () async {
      var total = 0;
      for (final sido in VerifiedPlaceService.sidos) {
        final data = await VerifiedPlaceService.load(sido: sido, bundle: rootBundle);
        expect(data.places, isNotEmpty, reason: sido);
        total += data.places.length;
        final gus = {for (final p in data.places) for (final r in p.ranks) r.gu};
        for (final gu in gus) {
          final top = VerifiedPlaceService.guTop(data.places, gu, lat: 36.5, lng: 127.5);
          expect([for (final t in top) t.rank.rank], [1, 2, 3, 4, 5], reason: '$sido $gu');
        }
      }
      expect(total, greaterThan(12000));
    });

    test('카카오가 쓰는 새 구 이름으로 묶인다 (인천 제물포구, 화성시 동탄구)', () async {
      final incheon = await VerifiedPlaceService.load(sido: 'incheon', bundle: rootBundle);
      final gyeonggi = await VerifiedPlaceService.load(sido: 'gyeonggi', bundle: rootBundle);
      expect({for (final p in incheon.places) for (final r in p.ranks) r.gu}, contains('제물포구'));
      expect({for (final p in gyeonggi.places) for (final r in p.ranks) r.gu}, contains('화성시 동탄구'));
    });
  });
}
