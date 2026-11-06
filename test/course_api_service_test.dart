import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 분 → "HH:MM"
String _t(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

List<String> _split(int hour, int hours, List<String> kinds) =>
    CourseApiService.splitMinutes(start: hour * 60, total: hours * 60, kinds: kinds).map(_t).toList();

void main() {
  group('쇼핑할 만한 곳 (카카오 분류 실측값)', () {
    bool shop(String category) => CourseApiService.isShoppingSpot(category);

    test('백화점·복합쇼핑몰·아울렛·소품샵·팝업스토어는 쇼핑 장소', () {
      expect(shop('가정,생활 > 백화점 > 현대백화점'), isTrue);
      expect(shop('가정,생활 > 복합쇼핑몰'), isTrue);
      expect(shop('가정,생활 > 상설할인매장 > 신세계아울렛'), isTrue);
      expect(shop('가정,생활 > 생활용품점 > 인테리어장식판매'), isTrue);
      expect(shop('이벤트 > 팝업스토어'), isTrue);
    });

    test('검색에 섞여 나오는 곳은 쇼핑 장소가 아님', () {
      expect(shop('가정,생활 > 통신판매 > 인터넷쇼핑몰'), isFalse); // "쇼핑몰" 검색의 온라인몰 사무실
      expect(shop('건설,건축 > 건설자재 > 페인트,도장'), isFalse); // 성수페인트백화점
      expect(shop('가정,생활 > 식품판매 > 정육점'), isFalse); // 고기백화점
      expect(shop('가정,생활 > 생활용품점'), isFalse); // 동양백화점
    });
  });

  group('시간 나누기: 식사는 점심·저녁 시간대로', () {
    test('AI 순서(활동 → 카페 → 식사)는 그대로 저녁 17:30', () {
      expect(_split(15, 4, ['활동', '카페', '식사']), ['15:00', '16:00', '17:30', '19:00']);
    });

    test('편집으로 식사가 가운데 오면 저녁 시간대로 옮김 (스크린샷: 활동 → 식사 → 카페)', () {
      // 원래는 식사 16:00~17:30 → 식사를 17:30으로, 대신 60분으로 줄이고 카페 30분
      expect(_split(15, 4, ['활동', '식사', '카페']), ['15:00', '17:30', '18:30', '19:00']);
    });

    test('점심 시간대: 9시 시작이면 식사를 11시 이후로', () {
      expect(_split(9, 4, ['카페', '식사', '활동']), ['09:00', '11:00', '12:30', '13:00']);
    });

    test('이미 시간대 안이거나 식사 시간대가 없으면 그대로', () {
      expect(_split(18, 4, ['카페', '식사', '활동']), ['18:00', '19:30', '21:00', '22:00']);
      expect(_split(14, 3, ['카페', '식사', '활동']), ['14:00', '15:10', '16:15', '17:00']);
    });

    test('식사가 맨 앞이면 옮기지 않음', () {
      expect(_split(15, 4, ['식사', '카페', '활동'])[0], '15:00');
    });
  });

  group('칸 순서: 식사를 식사 시간대로 (AI가 순서를 잘못 정해도)', () {
    List<String> order(int hour, int hours, List<String> o) => CourseApiService.mealInWindow(
          CourseFlowData(mode: FlowMode.solo)
            ..startTime = TimeOfDay(hour: hour, minute: 0)
            ..durationHours = hours,
          o,
        );

    test('15시 시작인데 식사가 맨 앞이면 뒤로 (스크린샷: 브레이크 타임에 식당을 찾던 문제)', () {
      final o = order(15, 4, ['식사', '카페', '활동']);
      expect(o.first, isNot('식사'));
      final bounds = CourseApiService.splitMinutes(start: 15 * 60, total: 240, kinds: o);
      expect(bounds[o.indexOf('식사')], greaterThanOrEqualTo(17 * 60 + 30));
    });

    test('이미 시간대 안이면 그대로', () {
      expect(order(18, 4, ['식사', '카페', '활동']), ['식사', '카페', '활동']);
      expect(order(12, 3, ['식사', '카페', '활동']), ['식사', '카페', '활동']);
    });

    test('식사 시간대에 걸치지 않는 약속이면 그대로', () {
      expect(order(14, 3, ['식사', '카페', '활동']), ['식사', '카페', '활동']);
    });
  });

  group('음식 취향 검색어', () {
    test('아시아는 카카오 업종 이름으로 (상호에 "아시아"가 든 곳만 나오지 않게)', () {
      final terms = CourseApiService.foodSearchTerms('아시아');
      expect(terms, contains('아시아음식'));
      expect(terms, contains('베트남음식'));
      expect(terms, isNot(contains('아시아 맛집')));
    });

    test('다른 음식은 "OO 맛집", "OO"', () {
      expect(CourseApiService.foodSearchTerms('한식'), ['한식 맛집', '한식']);
    });

    test('기타에 직접 적은 음식을 칩보다 먼저 찾는다', () {
      expect(CourseApiService.mainFood(['아시아', '마라탕']), '마라탕');
      expect(CourseApiService.mainFood(['한식', '아시아']), '한식');
    });
  });

  group('코스 구성: 사용자가 고른 칸과 순서 그대로', () {
    CourseFlowData flow(int hour, List<String> picked) => CourseFlowData(mode: FlowMode.solo)
      ..startTime = TimeOfDay(hour: hour, minute: 0)
      ..durationHours = 4
      ..courseSlots.addAll(picked);

    test('고른 2곳만, 고른 순서로 (AI가 3곳을 줘도)', () {
      expect(
        CourseApiService.courseOrder(flow(18, ['카페', '식사']), ['식사', '카페', '활동']),
        ['카페', '식사'],
      );
    });

    test('안 골랐으면 AI 순서 3곳, 식사는 식사 시간대로', () {
      final o = CourseApiService.courseOrder(flow(15, []), ['식사', '카페', '활동']);
      expect(o.length, 3);
      expect(o.first, isNot('식사'));
    });

    test('AI도 실패하고 안 골랐으면 식사 → 카페 → 활동', () {
      expect(CourseApiService.courseOrder(flow(18, []), null), ['식사', '카페', '활동']);
    });

    test('탐색에서 고른 가게 칸이 1번, 칸 수는 고른 만큼', () {
      expect(
        CourseApiService.courseOrder(flow(18, ['식사', '활동']), null, startSlot: '카페'),
        ['카페', '식사'],
      );
      expect(
        CourseApiService.courseOrder(flow(18, ['식사', '카페']), null, startSlot: '카페'),
        ['카페', '식사'],
      );
    });
  });
}
