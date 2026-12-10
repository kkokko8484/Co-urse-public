import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_hours_service.dart';
import 'package:course_app/services/solo_course_reasons.dart';
import 'package:course_app/widgets/kakao_place_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-10 연희김밥(카카오 1565885087): Google에 영업시간이 없어 밤 9시 코스에 '영업시간 확인'으로 들어갔다.
/// 카카오맵 영업시간은 평일 09:00~19:00, 토 09:00~14:00, 일 휴무.
void main() {
  final kimbap = KakaoPlaceHours(periods: [
    for (final d in [1, 2, 3, 4, 5]) (d, 540, d, 1140),
    (6, 540, 6, 840),
  ]);

  test('목 21:00~22:40 칸에는 닫혀 있다', () {
    expect(kimbap.isOpenFor(DateTime(2026, 12, 17, 21, 0), stayMinutes: 100), isFalse);
  });

  test('목 12시 점심, 일요일은 휴무', () {
    expect(kimbap.isOpenFor(DateTime(2026, 12, 17, 12, 0), stayMinutes: 60), isTrue);
    expect(kimbap.isOpenFor(DateTime(2026, 12, 20, 12, 0), stayMinutes: 60), isFalse);
  });

  test('서버 답 읽기', () {
    final got = KakaoHoursService.parse({
      'places': {
        '1565885087': {
          'periods': [
            [4, 540, 4, 1140],
            [6, 0, null, null],
          ],
          'photo': 'https://t1.kakaocdn.net/a.jpg',
        },
        '2': {'periods': null, 'photo': ''},
      },
    });
    expect(got['1565885087']!.periods, [(4, 540, 4, 1140), (6, 0, null, null)]);
    expect(got['1565885087']!.photo, 'https://t1.kakaocdn.net/a.jpg');
    expect(got['2']!.hoursKnown, isFalse);
  });

  group('카카오맵 정보 전부 (2026-12-10)', () {
    final colline = KakaoHoursService.placeOf({
      'rating': 3.8,
      'reviews': 151,
      'strengths': [
        {'name': '분위기', 'count': 40},
        {'name': '맛', 'count': 32},
      ],
      'facilities': {'parking': false, 'pet': true},
      'icons': ['주차장없음', '반려견동반'],
      'notes': [
        {'title': '기타', 'text': '화장실 남녀분리, 매장 내 화장실'},
      ],
      'seats': ['테라스', '단체석'],
      'tags': ['대형카페'],
      'menu': [
        {'name': '아메리카노', 'price': 6000},
        {'name': '빙수', 'price': 12000},
        {'name': '라떼', 'price': 7000},
      ],
      'visitors': [
        for (var d = 0; d < 7; d++) [for (var h = 0; h < 24; h++) h == 14 ? 600 : (h >= 10 ? 100 : -1)],
      ],
      'subway': {'station': '상수역', 'exit': '1', 'minutes': 6},
    });

    test('시설·좌석·안내로 조건을 가린다', () {
      expect(colline.petOk, isTrue);
      expect(colline.parkingOk, isFalse);
      expect(colline.groupSeats, isTrue);
      expect(colline.toiletInside, isTrue);
      expect(colline.spacious, isTrue);
    });

    test('평점 기준·메뉴 가격·붐비는 때', () {
      // 카카오 기준 (2026-12-10): 평점 3.5 이상 + 식사·술집 25개, 카페·활동 15개
      expect(KakaoHoursService.placeOf({'rating': 3.4, 'reviews': 484}).trustedFor('카페'), isFalse);
      expect(KakaoHoursService.placeOf({'rating': 4.6, 'reviews': 484}).trustedFor('카페'), isTrue);
      expect(KakaoHoursService.placeOf({'rating': 4.6, 'reviews': 20}).trustedFor('식사'), isFalse);
      expect(KakaoHoursService.placeOf({'rating': 4.6, 'reviews': 20}).trustedFor('카페'), isTrue);
      expect(colline.medianPrice, 7000);
      expect(colline.busyAt(DateTime(2026, 12, 17, 14, 30)), isTrue);
      expect(colline.busyAt(DateTime(2026, 12, 17, 11, 0)), isFalse);
    });

    test('확인한 정보 줄과 장소 이유', () {
      final facts = CourseApiService.kakaoFacts(
        KakaoHoursService.placeOf({
          'rating': 4.6,
          'reviews': 484,
          'strengths': [
            {'name': '분위기', 'count': 295},
            {'name': '맛', 'count': 254},
          ],
        }),
        withRating: true,
      );
      expect(facts, ['카카오맵 평점 4.6(484)', '카카오맵 리뷰 장점: 분위기·맛']);
      final reasons = SoloCourseReasons.placeReasons([
        const CourseStop(
          category: '카페',
          timeRange: '',
          name: '이도림',
          info: '',
          icon: Icons.place,
          color: Colors.white,
          verified: '카카오맵 평점 4.6(484) · 카카오맵 리뷰 장점: 분위기·맛',
        ),
      ]);
      expect(reasons.single.text, '카카오맵 평점 4.6(리뷰 484개)이고 분위기·맛 평이 많아서 골랐어요');
    });

    test('상세 화면 요일별 영업시간 글', () {
      expect(KakaoPlaceSection.weekLines(const [(4, 540, 4, 1140), (6, 0, null, null)]),
          ['휴무', '휴무', '휴무', '휴무', '09:00~19:00', '휴무', '24시간']);
    });
  });
}

