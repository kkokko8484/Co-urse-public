import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/member_alias.dart';
import 'package:course_app/widgets/slot_rank_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 모임 설문 '중요한 순서대로 눌러 주세요' (칸 순위, 2026-12-09)
void main() {
  const course = ['식사', '카페', '활동'];

  group('칸 순위 무게 slotFactor', () {
    test('순위를 안 골랐으면 모든 칸이 1 (지금까지와 같다)', () {
      for (final slot in course) {
        expect(GroupRecommendService.slotFactor(const [], slot, course), 1.0);
      }
    });

    test('1순위 3 : 2순위 2 : 3순위 1, 칸끼리 평균이 1', () {
      const ranks = ['카페', '활동', '식사'];
      expect(GroupRecommendService.slotFactor(ranks, '카페', course), closeTo(1.5, 1e-9));
      expect(GroupRecommendService.slotFactor(ranks, '활동', course), closeTo(1.0, 1e-9));
      expect(GroupRecommendService.slotFactor(ranks, '식사', course), closeTo(0.5, 1e-9));
    });

    test('하나만 골랐으면 그 칸 3, 나머지 1로 보고 평균 1이 되게', () {
      const ranks = ['카페'];
      expect(GroupRecommendService.slotFactor(ranks, '카페', course), closeTo(1.8, 1e-9));
      expect(GroupRecommendService.slotFactor(ranks, '식사', course), closeTo(0.6, 1e-9));
      expect(GroupRecommendService.slotFactor(ranks, '활동', course), closeTo(0.6, 1e-9));
    });

    test('코스에 없는 칸의 순위는 빼고 다시 센다 (술집이 다른 칸으로 바뀐 경우)', () {
      const ranks = ['술집', '카페'];
      expect(GroupRecommendService.slotFactor(ranks, '카페', course), closeTo(1.8, 1e-9));
    });

    test('공통 조건(칸 없음)이나 코스에 없는 칸은 1', () {
      const ranks = ['카페', '활동', '식사'];
      expect(GroupRecommendService.slotFactor(ranks, null, course), 1.0);
      expect(GroupRecommendService.slotFactor(ranks, '술집', course), 1.0);
    });
  });

  group('만족도에 반영', () {
    // 음식은 맞지만 활동이 안 맞는 코스 A, 음식은 안 맞지만 활동이 맞는 코스 B
    final courseA = <SatisfactionStop>[
      (slot: '식사', category: '음식점 > 일식 > 초밥,롤', name: '스시집', price: null, busy: false, verified: ''),
      (slot: '카페', category: '음식점 > 카페', name: '동네카페', price: null, busy: false, verified: ''),
      (slot: '활동', category: '문화,예술 > 미술관', name: '작은 미술관', price: null, busy: false, verified: ''),
    ];
    final courseB = <SatisfactionStop>[
      (slot: '식사', category: '음식점 > 한식 > 육류,고기', name: '고깃집', price: null, busy: false, verified: ''),
      (slot: '카페', category: '음식점 > 카페', name: '동네카페', price: null, busy: false, verified: ''),
      (slot: '활동', category: '가정,생활 > 여가시설 > 방탈출카페', name: '방탈출 안국점', price: null, busy: false, verified: ''),
    ];
    const plain = MemberTaste(foods: ['일식'], activities: ['방탈출']);
    const activityFirst = MemberTaste(foods: ['일식'], activities: ['방탈출'], slotRanks: ['활동', '식사', '카페']);
    const mealFirst = MemberTaste(foods: ['일식'], activities: ['방탈출'], slotRanks: ['식사', '활동', '카페']);

    double sat(MemberTaste t, List<SatisfactionStop> c) =>
        GroupRecommendService.memberSatisfaction(t, c, walkMinutes: 10);

    test('전제: A는 음식만, B는 활동만 맞는다', () {
      expect(GroupRecommendService.activityFit(['방탈출'], courseB[2].category, courseB[2].name), 1.0);
      expect(GroupRecommendService.activityFit(['방탈출'], courseA[2].category, courseA[2].name), lessThan(1.0));
      expect(GroupRecommendService.matchedFood(['일식'], courseA[0].category, courseA[0].name), '일식');
      expect(GroupRecommendService.matchedFood(['일식'], courseB[0].category, courseB[0].name), isNull);
    });

    test('순위를 안 골랐으면 지금 무게 그대로 (음식 0.4가 활동 0.25보다 커서 A가 낫다)', () {
      expect(sat(plain, courseA), greaterThan(sat(plain, courseB)));
      expect(sat(const MemberTaste(foods: ['일식'], activities: ['방탈출'], slotRanks: []), courseA), sat(plain, courseA));
    });

    test('활동을 1순위로 두면 활동이 맞는 B가 낫다', () {
      expect(sat(activityFirst, courseB), greaterThan(sat(activityFirst, courseA)));
    });

    test('식사를 1순위로 두면 음식이 맞는 A가 낫다', () {
      expect(sat(mealFirst, courseA), greaterThan(sat(mealFirst, courseB)));
    });

    test('식사·카페·활동을 다 매기면 1순위 0.45 · 2순위 0.3 · 3순위 0.15 무게', () {
      // 활동 > 식사 > 카페, 카페 몫은 없음(조건 없음): A = (0.3×1 + 0.45×활동) / 0.75
      final actA = GroupRecommendService.activityFit(['방탈출'], courseA[2].category, courseA[2].name);
      expect(sat(activityFirst, courseA), closeTo((0.3 * 1.0 + 0.45 * actA) / 0.75, 1e-9));
    });

    test('자리 조건도 그 조건이 걸린 칸의 무게를 따른다', () {
      const cafeFirst = MemberTaste(foods: ['일식'], conditions: ['카페:디저트 맛집'], slotRanks: ['카페']);
      const cafeLast = MemberTaste(foods: ['일식'], conditions: ['카페:디저트 맛집'], slotRanks: ['식사', '활동', '카페']);
      final condition = GroupRecommendService.conditionScore(cafeFirst, courseA);
      // 전제: A의 동네카페는 디저트 맛집인지 모른다 (후기 없음)
      expect(condition, lessThan(1.0));
      // A는 음식이 맞으니(1.0), 카페를 1순위로 둔 사람은 카페 조건이 덜 맞는 만큼 만족도가 더 낮다
      expect(sat(cafeFirst, courseA), lessThan(sat(cafeLast, courseA)));
    });
  });

  group('저장', () {
    test('응답의 칸 순위는 아는 칸만, 겹치면 앞의 것만, 3순위까지', () {
      expect(GroupSurveyAnswer.slotRanksFrom(['카페', '노래방', '카페', '식사', '활동', '술집']), ['카페', '식사', '활동']);
      expect(GroupSurveyAnswer.slotRanksFrom(null), isEmpty);
      expect(GroupSurveyAnswer.slotRanksFrom('카페'), isEmpty);
    });

    test('의견 받기 재료(취향)에 칸 순위도 저장하고 읽는다. 예전 재료는 빈 순위', () {
      const taste = MemberTaste(foods: ['일식'], slotRanks: ['카페', '활동']);
      final back = GroupConsensus.tasteFromMap(GroupConsensus.tasteToMap(taste));
      expect(back.slotRanks, ['카페', '활동']);
      expect(GroupConsensus.tasteFromMap({'foods': ['일식']}).slotRanks, isEmpty);
    });

    test('AI에게 가는 참여자 줄: 순위를 골랐을 때만 칸 순서가 붙는다', () {
      final alias = MemberAlias(const ['u1'], const {'u1': '하린'});
      List<String> foodsOf(GroupSurveyAnswer a) => a.preferences.foodTypes;
      const prefs = UserPreferences(foodTypes: ['일식']);
      final without = GroupRecommendService.memberLine(
          const GroupSurveyAnswer(userId: 'u1', preferences: prefs, note: ''), foodsOf, alias, null);
      final withRanks = GroupRecommendService.memberLine(
          const GroupSurveyAnswer(userId: 'u1', preferences: prefs, note: '', slotRanks: ['카페', '활동', '식사']),
          foodsOf,
          alias,
          null);
      expect(without, isNot(contains('칸 순서')));
      expect(withRanks, contains('중요한 칸 순서 카페 > 활동 > 식사'));
    });

    test('설문에 보일 순위는 이번 코스에 있는 칸만', () {
      expect(SlotRankPicker.tidy(['술집', '카페', '식사'], course), ['카페', '식사']);
      expect(SlotRankPicker.asks(const ['식사']), isFalse);
      expect(SlotRankPicker.asks(course), isTrue);
    });
  });

  group('설문 칩', () {
    Future<List<String>> pump(WidgetTester tester, List<String> slots, List<String> start,
        Future<void> Function(List<String> Function()) act) async {
      var ranks = List.of(start);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SlotRankPicker(
              slots: slots,
              ranks: ranks,
              onChanged: (next) => setState(() => ranks = next),
            ),
          ),
        ),
      ));
      await act(() => ranks);
      return ranks;
    }

    testWidgets('누른 순서가 1·2·3순위, 다시 누르면 빠지고 뒤 순위가 당겨진다', (tester) async {
      final ranks = await pump(tester, course, const [], (read) async {
        await tester.tap(find.byKey(const ValueKey('slot-rank-카페')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('slot-rank-활동')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('slot-rank-식사')));
        await tester.pump();
        expect(read(), ['카페', '활동', '식사']);
        expect(find.bySemanticsLabel('1순위 카페'), findsOneWidget);
        expect(find.bySemanticsLabel('3순위 식사'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('slot-rank-카페')));
        await tester.pump();
      });
      expect(ranks, ['활동', '식사']);
      expect(find.bySemanticsLabel('1순위 활동'), findsOneWidget);
      expect(find.text('중요한 순서대로 눌러 주세요'), findsNothing); // 제목은 설문 화면이 단다
      expect(find.text('1순위일수록 내 취향에 가장 맞는 장소로 골라요.'), findsOneWidget);
    });

    testWidgets('술집까지 4칸이어도 3순위까지만', (tester) async {
      final ranks = await pump(tester, const ['식사', '카페', '활동', '술집'], const ['식사', '카페', '활동'], (read) async {
        await tester.tap(find.byKey(const ValueKey('slot-rank-술집')));
        await tester.pump();
      });
      expect(ranks, ['식사', '카페', '활동']);
      expect(find.textContaining('3순위까지 고를 수 있어요'), findsOneWidget);
    });
  });
}
