import 'package:course_app/models/models.dart';
import 'package:course_app/services/hot_place_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 홈 '요즘 뜨는 곳': 서버가 저장한 동네 문서 읽기, 보여 줄 곳 거르기, 동네 순서, 글자 (docs/specs/home_hot_places.md)
void main() {
  Map<String, dynamic> hot(String id, {String review = 'auto', double? ratio = 7.1, bool isNew = false, int recent = 121}) => {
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
        'recent': recent,
        'prior': 34,
        'ratio': ratio,
        'isNew': isNew,
        'weekly': [5, 1, 3, 2, 5, 2, 1, 15, 24, 39, 32, 24],
        'burst': 0.33,
        'strictShare': 1.0,
        'sponsoredShare': 0.1,
        'branches': 7,
        'googlePlaceId': 'ChIJabc',
        'review': review,
        'reasons': review == 'pending' ? ['구글 리뷰가 적어요'] : [],
      };

  Map<String, dynamic> area(String code, double lat, double lng, {List<Map<String, dynamic>> rising = const [], List<Map<String, dynamic>> popular = const []}) => {
        'code': code,
        'name': '동네 $code',
        'short': code,
        'gu': '마포구',
        'center': {'lat': lat, 'lng': lng},
        'baseDate': '2026-11-24',
        'rising': rising,
        'popular': popular,
        'popularMonth': '2026-10',
      };

  test('뜨는 곳 읽기: 숫자·주별 글 수·구글 id, 이름이나 좌표가 없으면 null', () {
    final p = HotPlace.fromMap(hot('1'))!;
    expect(p.name, '가게 1');
    expect(p.recent, 121);
    expect(p.usual, 17);
    expect(p.weekly.length, 12);
    expect(p.googlePlaceId, 'ChIJabc');
    expect(p.sponsoredShare, 0.1);
    expect(HotPlace.fromMap({...hot('2'), 'name': ''}), isNull);
    expect(HotPlace.fromMap({...hot('3'), 'lat': null}), isNull);
    expect(HotPlace.fromMap({...hot('4'), 'googlePlaceId': ''})!.googlePlaceId, isNull);
  });

  test('자동 통과·팀원 확인만 보여 준다', () {
    expect(HotPlace.fromMap(hot('a', review: 'auto'))!.visible, isTrue);
    expect(HotPlace.fromMap(hot('b', review: 'approved'))!.visible, isTrue);
    expect(HotPlace.fromMap(hot('c', review: 'pending'))!.visible, isFalse);
    expect(HotPlace.fromMap(hot('d', review: 'rejected'))!.visible, isFalse);
  });

  test("알약 글자: '평소의 N배', 평소 글이 없거나 새로 생겼으면 '새로 생긴 곳'", () {
    expect(HotPlace.fromMap(hot('a'))!.trendLabel, '평소의 7.1배');
    expect(HotPlace.fromMap(hot('b', ratio: 1.35))!.trendLabel, '평소의 1.4배');
    expect(HotPlace.fromMap(hot('c', ratio: null))!.trendLabel, '새로 생긴 곳');
    expect(HotPlace.fromMap(hot('d', isNew: true))!.trendLabel, '새로 생긴 곳');
  });

  test('여기서 코스 만들기: 카페는 CE7, 1번 장소 설명에 글 수', () {
    final start = HotPlace.fromMap(hot('a'))!.toStartPlace();
    expect(start.categoryGroupCode, 'CE7');
    expect(start.categoryName.split('>').last.trim(), '디저트카페');
    expect(start.note, contains('121'));
    final food = HotPlace.fromMap({...hot('b'), 'group': '음식점', 'category': '일본식라면'})!.toStartPlace();
    expect(food.categoryGroupCode, 'FD6');
  });

  test('많이 찾아가는 곳 순위 글자', () {
    PopularPlace pop(int? local, int? visitor) => PopularPlace.fromMap({
          'name': '식당',
          'lat': 37.56,
          'lng': 126.92,
          'localRank': local,
          'visitorRank': visitor,
        })!;
    expect(pop(1, 1).rankLabel, '현지인·외지인 1위');
    expect(pop(1, 2).rankLabel, '현지인 1위');
    expect(pop(2, 1).rankLabel, '외지인 1위');
    expect(pop(null, 6).rankLabel, '외지인 6위');
    expect(pop(3, null).rankLabel, '현지인 3위');
  });

  test('동네 문서 읽기: 보여 줄 곳, 기준일·순위 달 글자, 많이 찾아가는 곳은 순위 순', () {
    final a = HotArea.fromMap('POI064', {
      ...area('성수', 37.5446, 127.0557, rising: [hot('a'), hot('b', review: 'pending'), hot('c', review: 'approved')]),
      'popular': [
        {'name': '앤더슨씨', 'lat': 37.5445, 'lng': 127.0539, 'visitorRank': 6},
        {'name': 'RSG 성수', 'lat': 37.5426, 'lng': 127.0599, 'localRank': 1, 'visitorRank': 2},
      ],
    })!;
    expect(a.shown.map((p) => p.kakaoId), ['a', 'c']);
    expect(a.baseLabel, '11월 24일 기준');
    expect(a.popularMonthLabel, '10월');
    expect(a.popular.first.name, 'RSG 성수');
    expect(HotArea.fromMap('x', {'name': '좌표 없음'}), isNull);
  });

  test('많이 찾아가는 곳에서 위 카드에 이미 나온 가게는 뺀다', () {
    final a = HotArea.fromMap('POI068', {
      ...area('성수', 37.5446, 127.0557, rising: [hot('etf'), hot('pending', review: 'pending')]),
      'popular': [
        {'name': 'ETF베이커리 성수', 'kakaoId': 'etf', 'lat': 37.5446, 'lng': 127.05, 'visitorRank': 9},
        {'name': '대기 중인 가게', 'kakaoId': 'pending', 'lat': 37.5446, 'lng': 127.05, 'visitorRank': 7},
        {'name': 'RSG 성수', 'kakaoId': 'rsg', 'lat': 37.5426, 'lng': 127.0599, 'localRank': 1},
      ],
    })!;
    // 카드에 나온 'etf'만 빠지고, 카드에 안 나온(사람 확인 대기) 가게는 남는다
    expect(a.popularShown.map((p) => p.kakaoId), ['rsg', 'pending']);
  });

  test('동네 순서: 기준 위치에서 가장 가까운 동네가 맨 앞, 나머지는 보여 줄 곳이 많은 순, 빈 동네는 뺀다', () {
    final yeonnam = HotArea.fromMap('yn', area('연남동', 37.5626, 126.9250, rising: [hot('1')]))!;
    final seongsu = HotArea.fromMap('ss', area('성수', 37.5446, 127.0557, rising: [hot('2'), hot('3'), hot('4')]))!;
    final ikseon = HotArea.fromMap('ik', area('익선동', 37.5744, 126.9896, rising: [hot('5'), hot('6')]))!;
    final empty = HotArea.fromMap('em', area('빈 동네', 37.55, 126.93))!;

    // 홍대입구역 근처 → 연남동이 맨 앞, 그다음 성수(3곳), 익선동(2곳)
    final near = HotPlaceService.order([seongsu, ikseon, empty, yeonnam], lat: 37.5575, lng: 126.9245);
    expect(near.map((a) => a.short), ['연남동', '성수', '익선동']);

    // 기준 위치가 없으면 보여 줄 곳이 많은 순
    final none = HotPlaceService.order([yeonnam, ikseon, seongsu]);
    expect(none.map((a) => a.short), ['성수', '익선동', '연남동']);
  });

  test("'가까운 동네' 핀: 3km 안에서 가장 가까운 동네만, 멀거나 기준 위치가 없으면 없음 (L19)", () {
    final yeonnam = HotArea.fromMap('yn', area('연남동', 37.5626, 126.9250, rising: [hot('1')]))!;
    final seongsu = HotArea.fromMap('ss', area('성수', 37.5446, 127.0557, rising: [hot('2')]))!;
    final areas = [seongsu, yeonnam];

    // 홍대입구역 근처 → 연남동(약 600m)
    expect(HotPlaceService.nearAreaCode(areas, lat: 37.5575, lng: 126.9245), yeonnam.code);
    // 부산 해운대 → 가장 가까운 동네도 300km 넘게 떨어져 있다
    expect(HotPlaceService.nearAreaCode(areas, lat: 35.1631, lng: 129.1636), isNull);
    // 서울 안이어도 3km 넘게 떨어져 있으면 핀이 없다 (노원역 → 성수 약 12km)
    expect(HotPlaceService.nearAreaCode(areas, lat: 37.6559, lng: 127.0619), isNull);
    expect(HotPlaceService.nearAreaCode(areas), isNull);
    expect(HotPlaceService.nearAreaCode(const [], lat: 37.5575, lng: 126.9245), isNull);
  });

  test('서버에서 받은 동네 목록만 오늘 것으로 기억한다. 비었거나 기기 캐시에서 왔으면 다음에 다시 읽는다 (L15)', () {
    final areas = [HotArea.fromMap('yn', area('연남동', 37.5626, 126.9250, rising: [hot('1')]))!];
    expect(HotPlaceService.shouldRememberForToday(areas, fromCache: false), isTrue);
    expect(HotPlaceService.shouldRememberForToday(areas, fromCache: true), isFalse);
    expect(HotPlaceService.shouldRememberForToday(const [], fromCache: false), isFalse);
    expect(HotPlaceService.shouldRememberForToday(const [], fromCache: true), isFalse);
  });

  test('사람 확인 기준: 한 주에 60% 이상 몰림, 협찬 문구 30% 이상 (서버 reasons도 본다) (L20)', () {
    final calm = HotPlace.fromMap(hot('a'))!;
    expect(calm.bursty, isFalse);
    expect(calm.manySponsored, isFalse);

    final approved = HotPlace.fromMap({
      ...hot('b', review: 'approved'),
      'burst': 0.72,
      'sponsoredShare': 0.4,
    })!;
    expect(approved.bursty, isTrue);
    expect(approved.manySponsored, isTrue);

    // 협찬 비율을 확인하지 못했으면(null) 많다고 하지 않는다
    expect(HotPlace.fromMap({...hot('c'), 'sponsoredShare': null})!.manySponsored, isFalse);
    // 숫자가 경계 아래로 반올림돼 있어도 서버가 남긴 이유가 있으면 그대로 따른다
    final byReason = HotPlace.fromMap({
      ...hot('d', review: 'approved'),
      'burst': 0.59,
      'reasons': ['한 주에 몰렸어요'],
    })!;
    expect(byReason.bursty, isTrue);
  });

  test('같은 날 읽은 동네 목록은 다시 읽지 않는다', () async {
    final areas = [HotArea.fromMap('yn', area('연남동', 37.5626, 126.9250, rising: [hot('1')]))!];
    HotPlaceService.debugSetAreas(areas);
    // Firestore 없이도 오늘 넣어 둔 목록을 그대로 돌려준다
    expect(await HotPlaceService().loadAreas(), same(areas));
    HotPlaceService.debugSetAreas(null);
  });

  test('도보 시간: 2km 안이면 앱 공통 규칙으로, 멀면 null', () {
    const hongdae = SelectedLocation(displayName: '홍대입구역', address: '', x: 126.924467, y: 37.557527);
    // 버터앤쉘터 연남점까지 직선 약 736m → 736 × 1.3 ÷ 67 ≈ 14분
    expect(HotPlaceService.walkMinutes(hongdae, 37.56414, 126.9246), 14);
    // 성수는 10km 넘게 떨어져 있다
    expect(HotPlaceService.walkMinutes(hongdae, 37.5446, 127.0557), isNull);
    expect(HotPlaceService.walkMinutes(null, 37.56, 126.92), isNull);
  });
}
