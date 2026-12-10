import 'package:course_app/data/dummy_data.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/kakao_hours_service.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-10 사용자 요청: 구글 대신 카카오맵 정보만, 설문은 카카오맵 키워드(분위기·좌석·함께 간 사람·방문 목적)로
void main() {
  const cafe = KakaoPlaceHours(
    rating: 4.6,
    reviews: 484,
    photos: ['https://t1.kakaocdn.net/a.jpg', 'https://t1.kakaocdn.net/b.jpg'],
    moods: ['아늑한', '세련된', '편안한'],
    purposes: ['디저트 구매', '카공'],
    companions: ['친구·지인', '가족', '연인·데이트 커플'],
    seats: ['테라스', '단체석'],
    icons: ['주차장없음', '포장가능', '예약가능'],
    menu: [('아메리카노', 5000), ('케이크', 8000), ('라떼', 6000)],
    periods: [(4, 540, 4, 1260)],
  );

  group('카카오맵 키워드로 조건 가르기', () {
    test('분위기·방문 목적·좌석·시설', () {
      expect(PlaceConditions.kakaoVerdict('아늑한', cafe), ConditionVerdict.yes);
      expect(PlaceConditions.kakaoVerdict('콘센트·카공', cafe), ConditionVerdict.yes);
      expect(PlaceConditions.kakaoVerdict('디저트 맛집', cafe), ConditionVerdict.yes);
      expect(PlaceConditions.kakaoVerdict('테라스', cafe), ConditionVerdict.yes);
      expect(PlaceConditions.kakaoVerdict('단체석', cafe), ConditionVerdict.yes);
      expect(PlaceConditions.kakaoVerdict('예약가능', cafe), ConditionVerdict.yes);
      expect(PlaceConditions.kakaoVerdict('주차', cafe), ConditionVerdict.no);
      // 적혀 있지 않으면 모름 (빼지 않는다)
      expect(PlaceConditions.kakaoVerdict('조용한', cafe), isNull);
      expect(PlaceConditions.kakaoVerdict('루프탑', cafe), isNull);
    });

    test('칩에는 카카오맵 말로, 저장 값은 그대로', () {
      expect(PlaceConditions.shown('룸'), '프라이빗룸');
      expect(PlaceConditions.shown('왁자지껄'), '활기찬');
      expect(PlaceConditions.shown('콘센트·카공'), '카공');
      expect(PlaceConditions.shown('아늑한'), '아늑한');
      expect(PlaceConditions.sanitize(['카페:아늑한', '반려견동반', '식사:룸']), ['카페:아늑한', '반려견동반', '식사:룸']);
      expect(OptionSets.withWhomShown('친구'), '친구·지인');
      expect(OptionSets.withWhomShown('가족'), '가족');
    });

    test('함께 간 사람·많이 가는 때가 약속과 맞는지', () {
      expect(PlaceConditions.kakaoFitsCompany(cafe, withWhom: ['연인'], situation: ''), isTrue);
      expect(PlaceConditions.kakaoFitsCompany(cafe, withWhom: ['혼자'], situation: ''), isTrue); // 카공
      expect(PlaceConditions.kakaoFitsCompany(cafe, withWhom: ['비즈니스 미팅'], situation: ''), isFalse);
      expect(PlaceConditions.kakaoFitsCompany(cafe, withWhom: ['비즈니스 미팅'], situation: '축하할 날'), isFalse);
    });
  });

  test('카카오맵 정보 → 장소 정보 모양 (평점·사진·가격·영업시간)', () {
    final g = PlaceInfoService.fromKakao('123', cafe, name: '콜린', lat: 37.5, lng: 127.0);
    expect(g.id, 'kakao:123');
    expect(g.rating, 4.6);
    expect(g.userRatingCount, 484);
    expect(g.photoNames.length, 2);
    expect(g.priceStart, 1); // 메뉴 중간값 6,000원 → 1인 ~1만원
    expect(g.priceEnd, 10000);
    expect(g.weekdayHours.firstWhere((l) => l.startsWith('목요일')), '목요일: 09:00~21:00');
    expect(g.weekdayHours.firstWhere((l) => l.startsWith('월요일')), '월요일: 휴무일');
    expect(PlaceInfoService.isTrusted(g, '카페'), isTrue);
    expect(PlaceInfoService.trustedRating, 3.5);
  });

  test('모임 "이 장소로 코스 짜기": 고른 가게는 1번 후보 하나', () {
    const start = StartPlace(
      id: '1565885087',
      name: '연희김밥',
      categoryName: '음식점 > 분식 > 김밥',
      categoryGroupCode: 'FD6',
      addressName: '',
      roadAddressName: '서울 서대문구 수색로2길 39',
      phone: '',
      placeUrl: 'http://place.map.kakao.com/1565885087',
      x: 126.91,
      y: 37.57,
    );
    final pinned = GroupRecommendService.pinnedPlaceOf(start.copyWith(away: true))!;
    expect(pinned.id, '1565885087');
    expect(pinned.name, '연희김밥');
    expect(GroupRecommendService.pinnedPlaceOf(null), isNull);
    final pool = GroupRecommendService.poolPlaceOf('식사', pinned, GroupRecommendService.pinnedVerified, rank: 0);
    expect(pool.placeId, '1565885087');
    expect(start.copyWith(away: true).away, isTrue);
  });

  test('분위기 키워드: 태그(#감성카페)와 비슷한 말(세련된)도 본다', () {
    const k = KakaoPlaceHours(moods: ['세련된', '모던한'], tags: ['감성카페']);
    expect(PlaceConditions.kakaoVerdict('감성적인', k), ConditionVerdict.yes);
    expect(PlaceConditions.kakaoVerdict('고급스러운', k), ConditionVerdict.yes);
    expect(PlaceConditions.kakaoVerdict('조용한', k), isNull);
  });
}
