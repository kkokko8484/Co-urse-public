import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/review_summary_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-24 버그 점검: 추천 엔진의 순수 로직 (네트워크 없이)
void main() {
  CourseFlowData flow({
    int hour = 18,
    int minute = 0,
    int hours = 4,
    List<String> slots = const [],
  }) =>
      CourseFlowData(mode: FlowMode.solo)
        ..date = DateTime(2026, 12, 5)
        ..startTime = TimeOfDay(hour: hour, minute: minute)
        ..durationHours = hours
        ..courseSlots.addAll(slots);

  group('M4. 방문 시각: 시간대가 비면 시작 시각을 분까지, 다음 날로 넘기지 않는다', () {
    test('18:30 시작에 시간대가 비어 있으면 같은 날 18:30 (전에는 다음 날 18:00)', () {
      final at = CourseApiService().visitTimeFor(flow(hour: 18, minute: 30), '');
      expect(at, DateTime(2026, 12, 5, 18, 30));
    });

    test('시간대가 있으면 그 시각, 시작보다 이르면 자정을 넘긴 다음 날', () {
      final api = CourseApiService();
      expect(api.visitTimeFor(flow(hour: 18, minute: 30), '19:40 ~ 21:00'), DateTime(2026, 12, 5, 19, 40));
      expect(api.visitTimeFor(flow(hour: 22), '00:30 ~ 01:30'), DateTime(2026, 12, 6, 0, 30));
    });
  });

  group('L1. 밤 활동 판단은 활동 칸의 실제 계획 시각으로', () {
    test('활동이 1번이면 17시 시작 활동은 낮 (전에는 늘 75% 지점이라 20시 = 밤으로 봤다)', () {
      final queries = CourseApiService().defaultQueries('활동', flow(hour: 17, slots: ['활동', '식사']));
      expect(queries, contains('가볼만한곳'));
      expect(queries, isNot(contains('야경')));
    });

    // 2026-11-25: 밤 검색어 '야경'은 카카오 결과가 없어서 빼고, 밤에 할 수 있는 보드게임카페·볼링장을 쓴다
    test('식사 → 카페 → 활동이면 18시 시작 4시간의 활동(21시)은 밤', () {
      final queries = CourseApiService().defaultQueries('활동', flow(hour: 18, slots: ['식사', '카페', '활동']));
      expect(queries, contains('보드게임카페'));
      expect(queries, isNot(contains('전시회')));
      expect(queries, isNot(contains('야경')));
    });

    test('코스 구성에 활동이 없어도 들어갈 자리(술집 앞)로 본다', () {
      // 식사 → 술집이면 활동은 그 사이: 21시 시작 3시간 → 활동은 밤
      final queries = CourseApiService().defaultQueries('활동', flow(hour: 21, hours: 3, slots: ['식사', '술집']));
      expect(queries, contains('보드게임카페'));
      expect(queries, isNot(contains('가볼만한곳')));
    });
  });

  group('M11. 직접 찾기 칩: 설문에서 고른 것을 앞에', () {
    test('활동 칸: 고른 활동(야경)을 맨 앞, 기본 칩은 뒤에', () {
      final data = flow()..activities.addAll(['야경', '전시']);
      final kinds = CourseApiService.editSearchKinds('활동', data);
      expect(kinds.map((k) => k.$1).take(2), ['야경', '전시']);
      // '야경'은 카카오 결과가 없어서 전망대·이름난 명소(가볼만한곳)로 찾는다 (2026-11-25)
      expect(kinds.first.$2, containsAll(['전망대', '가볼만한곳']));
      expect(kinds.map((k) => k.$1), containsAll(['놀거리', '공원']));
      // 이름이 같은 칩은 한 번만 (기본 '전시' 칩은 설문 칩으로)
      expect(kinds.where((k) => k.$1 == '전시').length, 1);
    });

    test('식사 칸: 고른 음식 칩 (먹기 싫은 음식은 빼고) 뒤에 음식점', () {
      final data = flow()..foodTypes.addAll(['한식', '일식']);
      final kinds = CourseApiService.editSearchKinds('식사', data);
      expect(kinds.map((k) => k.$1), ['한식', '일식', '음식점']);
      expect(kinds.first.$2, ['한식 맛집', '한식']);
    });

    test('카페 칸: 프랜차이즈를 골랐으면 맨 앞에 프랜차이즈 (2026-12-03: 커피·디저트 → 동네 카페·프랜차이즈)', () {
      final franchise = CourseApiService.editSearchKinds('카페', flow()..cafeKind = '프랜차이즈');
      expect(franchise.map((k) => k.$1), ['프랜차이즈', '카페', '디저트', '북카페']);
      expect(franchise.first.$3, '카페');
      // 동네 카페·상관없음은 기본 칩 그대로 (디저트 칩으로 디저트 가게도 찾을 수 있다)
      final local = CourseApiService.editSearchKinds('카페', flow()..cafeKind = '동네');
      expect(local.map((k) => k.$1), ['카페', '디저트', '북카페']);
      expect(CourseApiService.editSearchKinds('카페', flow()), CourseApiService.slotSearches['카페']);
    });

    test('고른 게 없으면 예전 기본 칩 그대로', () {
      expect(CourseApiService.editSearchKinds('활동', flow()), CourseApiService.slotSearches['활동']);
      expect(CourseApiService.editSearchKinds('술집', flow()), CourseApiService.slotSearches['술집']);
    });
  });

  group('L2. 빠진 칸 안내: 검색 실패면 연결 문제로', () {
    test('검색이 실패했으면 "근처에 없음" 대신 연결 안내', () {
      final notice = CourseApiService.missingSlotsNotice(['카페'], 20, searchFailed: true);
      expect(notice, contains('연결'));
      expect(notice, contains('카페를'));
      expect(CourseApiService.missingSlotsNotice(['활동'], 20, searchFailed: true), contains('활동을'));
      expect(CourseApiService.missingSlotsNotice([], 20, searchFailed: true), isEmpty);
    });
  });

  group('후기 요약: 메모가 붙은 상황 라벨', () {
    test('"생일 (엄마)"·"기타 (동호회 정모)"는 괄호 앞 상황 이름으로 본다', () {
      expect(ReviewSummaryService.situationKind('생일 (엄마)'), '생일');
      expect(ReviewSummaryService.situationKind('기타 (동호회 정모)'), '기타');
      expect(ReviewSummaryService.situationKind('기념일'), '기념일');
      expect(ReviewSummaryService.situationKind(null), '');
    });
  });

  // 2026-12-07 사용자 의견: 장소마다 AI 요약이 화장실 얘기만 나왔다 (매장 안 화장실을 고르면 '가게 + 화장실'로 찾고 화장실부터 요약)
  group('후기 요약: 주차·화장실은 맨 뒤 주제', () {
    test('공통 조건만 골랐어도 요약은 좌석·분위기부터, 화장실·주차는 맨 뒤', () {
      const ctx = ReviewContext(withWhom: ['혼자'], conditions: ['매장 안 화장실', '주차']);
      final cafe = ReviewSummaryService.focusTopics(ctx, '디저트');
      expect(cafe.first, '좌석');
      expect(cafe.sublist(cafe.length - 2), ['화장실', '주차']);
      final meal = ReviewSummaryService.focusTopics(
        const ReviewContext(conditions: ['매장 안 화장실', '식사:룸']),
        '식사',
      );
      expect(meal.first, '좌석');
      expect(meal.last, '화장실');
      // 활동 칸은 공통 조건을 보지 않는다
      expect(ReviewSummaryService.focusTopics(ctx, '활동'), isNot(contains('화장실')));
    });
  });
}
