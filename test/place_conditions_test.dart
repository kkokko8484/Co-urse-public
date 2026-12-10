import 'dart:convert';

import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/screens/preference_screen.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:course_app/widgets/primary_button.dart';
import 'package:course_app/widgets/selectable_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-03 설문 바꾸기 3단계: 모든 칸 공통 '분위기' → 칸별 자리 조건
/// (reports/설문 바꾸기 회의 분석 2026-12-03.md 6장 3번·8장 실측)
ConditionPost _post(String title, String contents, {String blog = '블로그'}) =>
    (title: title, contents: contents, blog: blog);

KakaoPlace _place(String name, {String category = '음식점 > 한식', String address = '서울 성동구 성수동2가 1'}) => KakaoPlace(
      id: name,
      name: name,
      categoryName: category,
      addressName: address,
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 127.05,
      y: 37.54,
      distance: 0,
    );

void main() {
  group('저장 값', () {
    test('아는 값만, 칸마다 하나만, 겹치지 않게', () {
      expect(
        PlaceConditions.sanitize(['식사:단체석', '식사:룸', '카페:콘센트·카공', '주차', '주차', '조용한', '활동:단체석', '카페:없는조건']),
        ['식사:단체석', '카페:콘센트·카공', '주차'],
      );
    });

    test('칸 조건·공통 조건 읽기', () {
      const conditions = ['식사:단체석', '술집:조용한 바', '주차', '매장 안 화장실'];
      expect(PlaceConditions.forSlot(conditions, '식사'), '단체석');
      expect(PlaceConditions.forSlot(conditions, '카페'), isNull);
      expect(PlaceConditions.labelsFor(conditions, '식사'), ['단체석', '주차', '매장 안 화장실']);
      expect(PlaceConditions.labelsFor(conditions, '카페'), ['주차', '매장 안 화장실']);
      // 활동 칸은 조건을 보지 않는다 (공원·거리처럼 가게가 아닌 곳이 많다)
      expect(PlaceConditions.labelsFor(conditions, '활동'), isEmpty);
      expect(PlaceConditions.describe(conditions), '식사 단체석, 술집 조용한 바, 주차, 매장 안 화장실');
    });

    test("저장된 취향: 예전 '분위기'는 읽지 않고, 자리 조건은 아는 값만", () {
      final prefs = UserPreferences.fromMap({
        'foodTypes': ['한식'],
        'moods': ['조용한', '아늑한'],
        'conditions': ['식사:단체석', '식사:룸', '주차', '조용한'],
      });
      expect(prefs.conditions, ['식사:단체석', '주차']);
      expect(prefs.toMap().containsKey('moods'), isFalse);
      expect(prefs.toMap()['conditions'], ['식사:단체석', '주차']);
      expect(prefs.summaryLines.first, '한식 · 식사 단체석, 주차');

      final flow = CourseFlowData(mode: FlowMode.solo)..applyPreferences(prefs);
      expect(flow.conditions, ['식사:단체석', '주차']);
      expect(flow.toPreferences().conditions, ['식사:단체석', '주차']);
      expect(ReviewContext.fromFlow(flow).conditions, ['식사:단체석', '주차']);
    });

    // 2026-12-07 사용자 의견: 혼자 코스 식사 이유가 "단체석이 있어 혼자 편하게 식사하기 좋은 곳"
    test('혼자면 엔진·AI·후기 요약은 단체석을 뺀 조건을 쓰고, 저장 값(내 취향)은 그대로', () {
      final solo = CourseFlowData(mode: FlowMode.solo)
        ..withWhom.add('혼자')
        ..conditions.addAll(['식사:단체석', '술집:단체석', '카페:콘센트·카공', '매장 안 화장실']);
      expect(solo.activeConditions, ['카페:콘센트·카공', '매장 안 화장실']);
      expect(ReviewContext.fromFlow(solo).conditions, ['카페:콘센트·카공', '매장 안 화장실']);
      expect(solo.toPreferences().conditions, containsAll(['식사:단체석', '술집:단체석']));
      // (매장 안 화장실은 기본 편의라 AI에게 바라는 것으로 전하지 않는다, 아래 'AI에게 주는 말')
      expect(AiCourseService.conditionWish(solo.activeConditions, ['식사', '카페']), '카페 콘센트·카공');

      final friends = CourseFlowData(mode: FlowMode.solo)
        ..withWhom.add('친구')
        ..conditions.add('식사:단체석');
      expect(friends.activeConditions, ['식사:단체석']);
    });
  });

  group('후기로 판단 (블로그 제목에 가게 이름이 있는 글만)', () {
    test('된다는 블로그만 있으면 yes, 근거로 짧은 인용', () {
      final e = PlaceConditions.judge('단체석', [
        _post('<b>성수갈비</b> 회식 후기', '고기가 맛있고 단체석 완비되어 있어서 회식하기 좋아요'),
      ], core: '성수갈비');
      expect(e.verdict, ConditionVerdict.yes);
      expect(e.quote, contains('단체석 완비'));
      expect(e.quote, isNot(contains('·')));
      expect(PlaceConditions.evidenceText(e), startsWith('단체석 있다는 후기 "'));
    });

    test('안 된다는 블로그만 있으면 no, 둘 다 있으면 mixed (같은 블로그는 한 번만 센다)', () {
      final no = PlaceConditions.judge('주차', [
        _post('성수갈비 솔직후기', '주차는 불가하니 대중교통 이용하세요', blog: 'a'),
        _post('성수갈비 재방문', '역시 주차 불가', blog: 'a'),
      ], core: '성수갈비');
      expect(no.verdict, ConditionVerdict.no);
      expect(no.blogs, 1);
      expect(PlaceConditions.evidenceText(no), startsWith('주차 안 된다는 후기'));

      final mixed = PlaceConditions.judge('주차', [
        _post('성수갈비 후기', '주차 가능해서 편했어요', blog: 'a'),
        _post('성수갈비 방문', '주차 공간이 없어서 근처 공영주차장 이용', blog: 'b'),
      ], core: '성수갈비');
      expect(mixed.verdict, ConditionVerdict.mixed);
      expect(PlaceConditions.evidenceText(mixed), '주차 후기 엇갈림');
    });

    test('제목에 가게 이름이 없거나 모음·일기 글이면 근거로 쓰지 않는다', () {
      final e = PlaceConditions.judge('콘센트·카공', [
        _post('성수 카페 투어', '모모카페 콘센트 많아요'),
        _post('성수 카공 카페 5곳 모음', '모모카페 콘센트 자리마다 있음'),
        _post('12월 일상 기록', '모모카페 카공하기 좋다'),
      ], core: '모모카페');
      expect(e.verdict, ConditionVerdict.unknown);
    });

    test('콘센트·카공은 두 표현 목록을 같이 본다', () {
      expect(
        PlaceConditions.judge('콘센트·카공', [_post('모모카페 후기', '조용해서 카공하기 좋아요')], core: '모모카페').verdict,
        ConditionVerdict.yes,
      );
      expect(
        PlaceConditions.judge('콘센트·카공', [_post('모모카페 후기', '노트북 사용 금지라서 아쉬웠어요')], core: '모모카페').verdict,
        ConditionVerdict.no,
      );
    });

    test("룸: 쇼룸·티룸은 '룸'으로 세지 않는다", () {
      expect(
        PlaceConditions.judge('룸', [_post('모모식당 방문', '옆 건물 쇼룸 구경하고 왔어요')], core: '모모식당').verdict,
        ConditionVerdict.unknown,
      );
      expect(
        PlaceConditions.judge('룸', [_post('모모식당 상견례', '프라이빗 룸 예약해서 조용했어요')], core: '모모식당').verdict,
        ConditionVerdict.yes,
      );
    });

    test('지점 이름이 붙은 가게는 글에 그 동네 말이 있어야 쓴다 (같은 이름 다른 가게 글 막기)', () {
      final place = _place('스타벅스 성수역점', category: '음식점 > 카페 > 커피전문점 > 스타벅스');
      final area = PlaceConditions.areaWordsFor(place);
      expect(area, containsAll(['성수', '성수동']));
      final otherBranch = PlaceConditions.judge('주차', [_post('스타벅스 강남점', '주차 가능')],
          core: '스타벅스', area: area);
      expect(otherBranch.verdict, ConditionVerdict.unknown);
      final sameBranch = PlaceConditions.judge('주차', [_post('스타벅스 성수역점', '주차 가능')],
          core: '스타벅스', area: area);
      expect(sameBranch.verdict, ConditionVerdict.yes);
      // 이름이 길고 지점이 없으면 동네 말을 따로 보지 않는다
      expect(PlaceConditions.areaWordsFor(_place('성수동 숯불갈비집')), isEmpty);
    });
  });

  group('업종으로 판단', () {
    test('왁자지껄·조용한 바·디저트 맛집', () {
      expect(PlaceConditions.fitsByCategory('식사', '왁자지껄', '음식점 > 한식 > 육류,고기 > 곱창,막창'), isTrue);
      expect(PlaceConditions.fitsByCategory('식사', '왁자지껄', '음식점 > 일식 > 초밥,롤'), isFalse);
      expect(PlaceConditions.fitsByCategory('술집', '왁자지껄', '음식점 > 술집 > 호프,요리주점'), isTrue);
      expect(PlaceConditions.fitsByCategory('술집', '조용한 바', '음식점 > 술집 > 와인바'), isTrue);
      expect(PlaceConditions.fitsByCategory('술집', '조용한 바', '음식점 > 술집 > 칵테일바'), isTrue);
      expect(PlaceConditions.fitsByCategory('술집', '조용한 바', '음식점 > 술집 > 실내포장마차'), isFalse);
      expect(PlaceConditions.fitsByCategory('카페', '디저트 맛집', '음식점 > 카페 > 디저트카페'), isTrue);
      expect(PlaceConditions.fitsByCategory('카페', '디저트 맛집', '음식점 > 카페 > 커피전문점'), isFalse);
      // 후기로 보는 조건은 null
      expect(PlaceConditions.fitsByCategory('식사', '단체석', '음식점 > 한식'), isNull);
    });

    test('그 종류를 더 찾을 검색어 (식사 왁자지껄은 고른 음식이 없을 때만)', () {
      expect(PlaceConditions.extraQueries('카페', '디저트 맛집'), ['디저트카페', '베이커리']);
      expect(PlaceConditions.extraQueries('술집', '조용한 바'), ['와인바', '칵테일바']);
      expect(PlaceConditions.extraQueries('식사', '왁자지껄'), ['고깃집', '곱창']);
      expect(PlaceConditions.extraQueries('식사', '왁자지껄', hasFood: true), isEmpty);
      expect(PlaceConditions.extraQueries('식사', '단체석'), isEmpty);
    });

    test('술집 기본 검색어는 술집 자리 조건을 따른다', () {
      final quiet = CourseFlowData(mode: FlowMode.solo)
        ..courseSlots.addAll(['식사', '술집'])
        ..conditions.add('술집:조용한 바');
      expect(CourseApiService().defaultQueries('술집', quiet).take(2), ['와인바', '칵테일바']);
      final lively = CourseFlowData(mode: FlowMode.solo)..conditions.add('술집:왁자지껄');
      expect(CourseApiService().defaultQueries('술집', lively).take(2), ['호프', '포차']);
      final none = CourseFlowData(mode: FlowMode.solo);
      expect(CourseApiService().defaultQueries('술집', none), ['술집', '이자카야', '와인바']);
    });
  });

  group('확인한 정보 줄로 주고받기 (AI·모임 만족도·화면이 같은 말을 읽는다)', () {
    const verified = '평점 4.4(210) · 보통 가격(1인 2~3만원) · 단체석 있다는 후기 "…단체석 완비…" · 주차 안 된다는 후기 "…주차 불가…" · 매장 안 화장실 후기 엇갈림';

    test('근거 다시 읽기', () {
      expect(PlaceConditions.verdictsIn(verified), {
        '단체석': ConditionVerdict.yes,
        '주차': ConditionVerdict.no,
        '매장 안 화장실': ConditionVerdict.mixed,
      });
    });

    test('근거만 따로, 나머지는 그대로', () {
      expect(PlaceConditions.evidenceParts(verified), [
        '단체석 있다는 후기 "…단체석 완비…"',
        '주차 안 된다는 후기 "…주차 불가…"',
        '매장 안 화장실 후기 엇갈림',
      ]);
      expect(PlaceConditions.withoutEvidence(verified), '평점 4.4(210) · 보통 가격(1인 2~3만원)');
    });

    // 2026-12-07 사용자 의견: 코스의 장소마다 밑에 화장실 얘기만 줄지어 나왔다
    test('장소 카드는 칸 조건 근거만 (주차·매장 안 화장실 근거는 빼고, 확인한 정보 줄에도 새지 않는다)', () {
      expect(PlaceConditions.evidenceParts(verified, withCommon: false), ['단체석 있다는 후기 "…단체석 완비…"']);
      expect(
        PlaceConditions.evidenceParts('화장실이 매장 밖이라는 후기 "…건물 내 공용…" · 주차 된다는 후기 · 매장 안 화장실이라는 후기',
            withCommon: false),
        isEmpty,
      );
      expect(PlaceConditions.withoutEvidence('보통 가격 · 화장실이 매장 밖이라는 후기 "…건물 내 공용…"'), '보통 가격');
    });

    test('줄 세우기 점수: 맞음 0 · 모름 1 · 안 맞음 2를 더해 3까지', () {
      expect(PlaceConditions.rank([]), 0);
      expect(PlaceConditions.rank([ConditionVerdict.yes, ConditionVerdict.yes]), 0);
      expect(PlaceConditions.rank([ConditionVerdict.unknown]), 1);
      expect(PlaceConditions.rank([ConditionVerdict.no]), 2);
      expect(PlaceConditions.rank([ConditionVerdict.no, ConditionVerdict.mixed, ConditionVerdict.no]), 3);
    });
  });

  group('AI에게 주는 말', () {
    test('코스에 있는 칸의 조건만 전한다', () {
      const conditions = ['식사:단체석', '술집:조용한 바', '주차'];
      expect(AiCourseService.conditionWish(conditions, ['식사', '카페']), '식사 단체석 / 식사·카페·술집 모두: 주차');
      expect(AiCourseService.conditionWish(conditions, ['식사', '술집']), '식사 단체석, 술집 조용한 바 / 식사·카페·술집 모두: 주차');
      expect(AiCourseService.conditionWish(const [], ['식사']), isNull);
      expect(AiCourseService.conditionWish(const ['주차'], ['활동']), isNull);
    });

    test('기획: 후기로 보는 조건은 검색어에 넣지 말고, 업종 조건은 검색어 예로', () {
      final rule = AiCourseService.conditionQueryRule(const ['식사:단체석', '술집:조용한 바'], const ['식사', '술집']);
      expect(rule, contains('검색어에 넣지 마'));
      expect(rule, contains('"와인바", "칵테일바"'));
      expect(AiCourseService.conditionQueryRule(const [], const ['식사', '카페']), isEmpty);
      // 조건이 없어도 술집 칸이 있으면 술집 검색어 예는 준다 (예전 '분위기에 맞게' 줄 대신)
      expect(AiCourseService.conditionQueryRule(const [], const ['식사', '술집']), contains('술집 칸(2차) 검색어 예'));
    });

    test('고르기: 된다는 후기 먼저, 안 된다는 후기는 피하고, 근거 없이 조건을 말하지 않게', () {
      final rules = AiCourseService.conditionPickRules(const ['식사:단체석', '카페:디저트 맛집', '주차'], const ['식사', '카페']);
      expect(rules, contains('"단체석 있다는 후기"가 붙은 곳을 먼저'));
      expect(rules, contains('"단체석 없다는 후기"가 붙은 곳은 다른 후보가 있으면 고르지 마'));
      expect(rules, contains('케이크·빵이 맛있는 디저트 카페·베이커리'));
      expect(rules, contains('"주차 된다는 후기"'));
      expect(rules, contains('근거 없이 된다고 쓰지 마'));
      expect(AiCourseService.conditionPickRules(const [], const ['식사']), isEmpty);
    });

    // 2026-12-07 사용자 의견: 코스 장소마다 AI 한 줄이 "화장실 접근성이 좋고…", "매장 안 화장실이 편리함"이었다
    test('매장 안 화장실: 바라는 것으로 전하지 않고, 화장실이 매장 밖인 곳만 피하게, 이유에는 쓰지 말라고', () {
      expect(AiCourseService.conditionWish(const ['매장 안 화장실', '주차'], ['식사']), '식사·카페·술집 모두: 주차');
      expect(AiCourseService.conditionWish(const ['매장 안 화장실'], ['식사', '카페']), isNull);

      final rules = AiCourseService.conditionPickRules(const ['매장 안 화장실'], const ['식사', '카페']);
      expect(rules, contains('"매장 안 화장실"은 있는 게 당연한 기본 편의라 이것 때문에 고르지 마'));
      expect(rules, contains('"${PlaceConditions.noPhrase('매장 안 화장실')}"가 붙은 곳만 다른 후보가 있으면 고르지 마'));
      // 있다는 후기는 AI에게 보여 주지 않으니 '먼저 골라'라고 하지 않는다 (전에는 두 말이 엇갈렸다)
      expect(rules, isNot(contains('"${PlaceConditions.yesPhrase('매장 안 화장실')}"가 붙은 곳을 먼저')));
      expect(rules, isNot(contains('다른 장점이 없을 때만')));
      // 주차는 그대로 '된다는 후기 먼저'
      expect(AiCourseService.conditionPickRules(const ['주차'], const ['식사']), contains('"주차 된다는 후기"가 붙은 곳을 먼저'));

      expect(AiCourseService.noRestroomReasonRule, contains('이유에 화장실 얘기는 쓰지 마'));
      expect(CourseApiService.mentionsAny('맛있는 디저트가 있고 매장 안 화장실이 편리함', CourseApiService.notInReasons), isTrue);
      expect(CourseApiService.mentionsAny('혼자 차분히 책을 구경하기 좋은 대형 서점', CourseApiService.notInReasons), isFalse);
    });
  });

  group('모임: 칸마다 가장 많이 고른 것 하나, 공통 조건은 한 명이라도', () {
    GroupSurveyAnswer answer(String id, List<String> conditions) =>
        GroupSurveyAnswer(userId: id, preferences: UserPreferences(conditions: conditions), note: '');

    test('주인공 2배, 같으면 먼저 나온 사람(주인공 → 방장 → 응답 순), 코스에 없는 칸은 뺀다', () {
      final people = [
        answer('honoree', ['식사:룸', '술집:조용한 바']),
        answer('a', ['식사:단체석', '주차']),
        answer('b', ['식사:단체석', '카페:콘센트·카공']),
        answer('c', ['식사:단체석', '매장 안 화장실', '주차']),
      ];
      double weight(GroupSurveyAnswer a) => a.userId == 'honoree' ? 2.0 : 1.0;
      expect(
        GroupRecommendService.mergeConditions(people, const ['식사', '카페'], weight),
        ['식사:단체석', '카페:콘센트·카공', '주차', '매장 안 화장실'],
      );
      // 단체석 3표 vs 룸 2점(주인공) → 단체석. 주인공과 한 사람만이면 룸 2점 vs 단체석 1표 → 룸
      expect(GroupRecommendService.mergeConditions(people.take(2).toList(), const ['식사'], weight), ['식사:룸', '주차']);
    });
  });

  group('설문 화면 (혼자): 칸마다 하나, 공통은 여러 개, 고르지 않아도 된다', () {
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(360 * 3, 780 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }

    Future<void> tap(WidgetTester tester, String text) async {
      // 음식 대분류 칩은 순위 번호가 붙는 칩이라 키로 찾는다 (2026-12-08 음식 세분화)
      final food = find.byKey(ValueKey('food-group-$text'));
      final target = food.evaluate().isNotEmpty ? food : find.widgetWithText(SelectableChip, text).last;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    // 2026-12-08: 음식은 누른 순서가 순위인 칩(FoodPicker)이다
    Future<void> tapFood(WidgetTester tester, String group) async {
      final target = find.byKey(ValueKey('food-chip-$group'));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    List<String> selected(WidgetTester tester) => [
          for (final chip in tester.widgetList<SelectableChip>(find.byType(SelectableChip)))
            if (chip.selected) chip.label,
        ];

    Future<CourseFlowData> pump(
      WidgetTester tester,
      List<String> slots, {
      List<String> conditions = const [],
      List<String> who = const [],
    }) async {
      phone(tester);
      final data = CourseFlowData(mode: FlowMode.solo)
        ..courseSlots.addAll(slots)
        ..conditions.addAll(conditions)
        ..withWhom.addAll(who);
      await tester.pumpWidget(MaterialApp(home: PreferenceScreen(data: data, stepIndex: 5, stepTotal: 6)));
      await tester.pumpAndSettle();
      return data;
    }

    testWidgets('코스에 있는 칸만 묻고, 칸마다 하나만 (다시 누르면 풀린다)', (tester) async {
      final data = await pump(tester, ['식사', '카페']);
      expect(find.text('자리 조건'), findsOneWidget);
      // 예전 '분위기' 질문은 없다 (우선순위의 '분위기' 칩은 그대로)
      expect(find.widgetWithText(SectionTitle, '분위기'), findsNothing);
      // 술집 칸이 없으면 술집 조건(루프탑)은 없다. 칩은 카카오맵 말로 보인다 (2026-12-10: 룸 → 프라이빗룸, 콘센트·카공 → 카공)
      expect(find.widgetWithText(SelectableChip, '루프탑'), findsNothing);

      await tap(tester, '단체석');
      await tap(tester, '프라이빗룸');
      await tap(tester, '카공');
      await tap(tester, '주차');
      await tap(tester, '매장 안 화장실');
      await tap(tester, '매장 안 화장실');
      expect(selected(tester), containsAll(['프라이빗룸', '카공', '주차']));
      expect(selected(tester), isNot(contains('단체석')));
      expect(selected(tester), isNot(contains('매장 안 화장실')));
      // 고른 조건의 뜻 한 줄
      expect(find.textContaining('룸·별실이 있다는 후기가 있는 곳', findRichText: true), findsOneWidget);

      // 자리 조건은 고르지 않아도 다음으로 갈 수 있다 (음식·우선순위·예산만 필수)
      await tapFood(tester, '한식');
      await tap(tester, '맛집');
      await tap(tester, '1~2만원');
      final next = find.widgetWithText(PrimaryButton, '다음');
      expect(tester.widget<PrimaryButton>(next).onPressed, isNotNull);
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(data.conditions, ['식사:룸', '카페:콘센트·카공', '주차']);
    });

    testWidgets('술집 칸을 골랐으면 술집 조건도 묻고, 활동만이면 묻지 않는다', (tester) async {
      await pump(tester, ['식사', '술집']);
      expect(find.widgetWithText(SelectableChip, '루프탑'), findsOneWidget);
      expect(find.widgetWithText(SelectableChip, '테라스'), findsNothing);

      await pump(tester, ['활동']);
      expect(find.text('자리 조건'), findsNothing);
    });

    testWidgets('저장된 조건을 고른 채로 연다', (tester) async {
      await pump(tester, ['식사', '카페'], conditions: ['카페:디저트 맛집', '주차']);
      expect(selected(tester), containsAll(['디저트', '주차']));
    });

    testWidgets('혼자면 단체석 칩·뜻 한 줄을 숨기고, 내 취향에서 온 단체석은 지우지 않는다 (엔진은 쓰지 않는다)', (tester) async {
      final data = await pump(tester, ['식사', '술집'], conditions: ['식사:단체석'], who: ['혼자']);
      expect(find.widgetWithText(SelectableChip, '단체석'), findsNothing);
      expect(find.widgetWithText(SelectableChip, '프라이빗룸'), findsOneWidget);
      expect(find.widgetWithText(SelectableChip, '루프탑'), findsOneWidget);
      expect(find.textContaining('여럿이 앉을 자리가 있다는 후기', findRichText: true), findsNothing);

      await tapFood(tester, '한식');
      await tap(tester, '맛집');
      await tap(tester, '1~2만원');
      final next = find.widgetWithText(PrimaryButton, '다음');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(data.conditions, ['식사:단체석']);
      expect(data.activeConditions, isEmpty);
    });

    testWidgets('혼자가 아니면 단체석 칩이 그대로 보인다', (tester) async {
      await pump(tester, ['식사'], who: ['친구']);
      expect(find.widgetWithText(SelectableChip, '단체석'), findsOneWidget);
    });
  });

  // 2026-12-03: 넓은 자리·매장 안 화장실은 정해 둔 표현으로는 절반쯤만 맞아서(실측 8.2) AI가 후기 조각을 읽는다
  group('넓은 자리·매장 안 화장실은 AI가 후기를 읽는다', () {
    setUp(PlaceConditionService.clearCache);
    tearDown(PlaceConditionService.clearCache);

    test('AI가 실패했을 때 쓰는 화장실 표현은 매장 안인지만 본다', () {
      ConditionVerdict toilet(String text) =>
          PlaceConditions.judge('매장 안 화장실', [_post('모모카페 후기', text)], core: '모모카페').verdict;
      expect(toilet('화장실은 매장 안에 있어서 편해요'), ConditionVerdict.yes);
      expect(toilet('내부 화장실이라 좋았어요'), ConditionVerdict.yes);
      expect(toilet('화장실은 건물 공용이라 비밀번호 필요'), ConditionVerdict.no);
      expect(toilet('화장실은 매장 밖에 있어요'), ConditionVerdict.no);
      expect(toilet('상가 화장실을 써야 해요'), ConditionVerdict.no);
      // 남녀 공용은 매장 안일 수 있다. 깨끗하다는 말만으로는 위치를 모른다
      expect(toilet('화장실은 남녀 공용이에요'), ConditionVerdict.unknown);
      expect(toilet('남녀 공용 화장실 하나'), ConditionVerdict.unknown);
      expect(toilet('화장실도 깨끗하고 좋아요'), ConditionVerdict.unknown);
      // 실제 글 시험(12/03)에서 표현이 놓친 꼴: 매장 안의 (남녀) 공용 화장실, '화장실: …' 정보 줄
      expect(toilet('매장 내부 공용 화장실 위치'), ConditionVerdict.yes);
      expect(toilet('매장안 화장실 (남/녀 공용화장실)'), ConditionVerdict.yes);
      expect(toilet('화장실: 매장 안, 남녀 분리'), ConditionVerdict.yes);
      expect(toilet('화장실: 외부'), ConditionVerdict.no);
      expect(toilet('아메리카노! 공용 화장실 비번 안내'), ConditionVerdict.no);
      expect(PlaceConditions.yesPhrase('매장 안 화장실'), '매장 안 화장실이라는 후기');
      expect(PlaceConditions.noPhrase('매장 안 화장실'), '화장실이 매장 밖이라는 후기');
    });

    test('AI에게는 근거로 쓸 수 있는 글의 조건 말 앞뒤만, 블로그마다 하나, 4개까지', () {
      final posts = [
        _post('모모카페 성수 후기', '${'가' * 120} 매장이 정말 넓고 좌석도 많아요 ${'나' * 120}', blog: 'a'),
        _post('모모카페 재방문', '여전히 넓어요', blog: 'a'), // 같은 블로그
        _post('성수 카페 5곳 모음', '모모카페 넓어요', blog: 'b'), // 모음 글
        _post('다른카페 후기', '넓어요', blog: 'c'), // 제목에 가게 이름 없음
        _post('모모카페', '커피가 맛있어요', blog: 'd'), // 조건 말 없음
        for (final b in ['e', 'f', 'g', 'h']) _post('모모카페 $b', '아담하지만 좌석이 넉넉해요', blog: b),
      ];
      final snippets = PlaceConditions.snippetsFor('넓은 자리', posts, core: '모모카페');
      expect(snippets, hasLength(4));
      expect(snippets.first, startsWith('모모카페 성수 후기 / …'));
      expect(snippets.first, contains('매장이 정말 넓고 좌석도 많아요'));
      expect(snippets.first, endsWith('…'));
      expect(snippets.first.length, lessThan(240));
      expect(snippets.skip(1), everyElement(startsWith('모모카페 ')));
      // 주차·단체석처럼 표현으로 잘 맞는 조건은 AI에게 읽히지 않는다
      expect(PlaceConditions.aiRead, {'넓은 자리', '매장 안 화장실'});
    });

    test('AI에게 주는 부탁: 후보 번호·조각 번호, 나온 조건의 뜻만', () {
      final prompt = PlaceConditions.aiPrompt([
        (name: '모모카페', kind: '카페', label: '넓은 자리', snippets: ['모모카페 / 매장이 넓어요', '모모카페 / 좁아요']),
        (name: '성수갈비', kind: '육류,고기', label: '넓은 자리', snippets: ['성수갈비 / 홀이 넓어요']),
      ]);
      expect(prompt, contains('c0. 모모카페 (카페) — 넓은 자리'));
      expect(prompt, contains('  2) 모모카페 / 좁아요'));
      expect(prompt, contains('c1. 성수갈비 (육류,고기) — 넓은 자리'));
      expect(prompt, contains('- 넓은 자리: '));
      expect(prompt, isNot(contains('- 매장 안 화장실: ')));
      expect(prompt, contains('그대로 옮겨'));
    });

    test('AI 답: 근거 말이 조각에 정말 있을 때만 된다·안 된다를 믿는다', () {
      final items = <AiConditionItem>[
        (name: '모모카페', kind: '카페', label: '넓은 자리', snippets: ['모모카페 / 매장이 정말 넓고 좌석도 많아요', '모모카페 / 테이블이 넓어요']),
        (name: '성수갈비', kind: '한식', label: '매장 안 화장실', snippets: ['성수갈비 / 화장실은 건물 2층 공용이에요']),
        (name: '라라카페', kind: '카페', label: '넓은 자리', snippets: ['라라카페 / 넓은 창이 예뻐요']),
        (name: '소소카페', kind: '카페', label: '넓은 자리', snippets: ['소소카페 / 아담해요']),
      ];
      final read = PlaceConditions.parseAi({
        'answers': [
          {'id': 'c0', 'verdict': '된다', 'post': 1, 'quote': '매장이 정말 넓고  좌석도 많아요'}, // 띄어쓰기만 다름
          {'id': 'c1', 'verdict': '안 된다', 'post': 1, 'quote': '화장실은 건물 밖에 있어요'}, // 조각에 없는 말
          {'id': 'c2', 'verdict': '모름', 'post': 0, 'quote': ''},
          {'id': 'c3', 'verdict': '엇갈림'}, // 조각이 하나면 엇갈릴 수 없다
          {'id': 'c9', 'verdict': '된다', 'quote': '넓어요'}, // 없는 후보
          {'id': 'c0', 'verdict': '안 된다', 'quote': '테이블이 넓어요'}, // 같은 후보 두 번 → 처음 것
        ],
      }, items);
      expect(read.keys, unorderedEquals([0, 2]));
      expect(read[0]!.verdict, ConditionVerdict.yes);
      expect(read[0]!.quote, '…매장이 정말 넓고 좌석도 많아요…');
      expect(PlaceConditions.evidenceText(read[0]!), '넓다는 후기 "…매장이 정말 넓고 좌석도 많아요…"');
      expect(read[2]!.verdict, ConditionVerdict.unknown);
      // 너무 짧은 말은 근거로 쓰지 않는다
      expect(PlaceConditions.verifiedQuote('넓다', ['넓다']), isNull);
    });

    // 가게 이름 → 조건어 → 블로그 글
    MockClient blogs(Map<String, Map<String, String>> byName, List<String> queries) => MockClient((request) async {
          final q = request.url.queryParameters['query']!;
          queries.add(q);
          final name = q.split(' ').first;
          final word = q.split(' ').last;
          final text = byName[name]?[word];
          final docs = [
            if (text != null) {'title': '$name 후기', 'contents': text, 'blogname': '$name-$word'},
          ];
          return http.Response(jsonEncode({'documents': docs}), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        });

    test('후보 확인: 블로그 검색 뒤 넓은 자리만 모아 AI 한 번, 주차는 표현으로, 다시 물으면 기억한 판단', () async {
      final queries = <String>[];
      final client = blogs({
        // 표현으로는 '넓은 편' → 된다지만, 테이블 얘기라 AI는 모른다고 본다
        '모모카페': {'넓은': '테이블이 넓은 편이고 창이 커요', '주차': '주차 불가라서 대중교통 추천'},
        // 표현으로는 '아담' → 안 된다지만, AI는 자리가 많다는 말을 근거로 된다고 본다
        '라라카페': {'넓은': '입구는 아담하지만 2층까지 있어 자리가 많아요', '주차': '주차 불가라서 대중교통 추천'},
      }, queries);
      final prompts = <String>[];
      final service = PlaceConditionService(
        apiKey: 'test',
        ai: (prompt, schema, system) async {
          prompts.add(prompt);
          return {
            'answers': [
              {'id': 'c0', 'verdict': '모름'},
              {'id': 'c1', 'verdict': '된다', 'post': 1, 'quote': '2층까지 있어 자리가 많아요'},
            ],
          };
        },
      );
      final places = [_place('모모카페', category: '음식점 > 카페'), _place('라라카페', category: '음식점 > 카페')];
      Future<List<List<ConditionEvidence>>> check() =>
          http.runWithClient(() => service.checkPlaces(places, ['넓은 자리', '주차', '디저트 맛집']), () => client);

      final result = await check();
      expect(queries, hasLength(4), reason: '가게 2곳 × 후기로 보는 조건 2개 (디저트 맛집은 업종으로)');
      expect(prompts, hasLength(1));
      expect(prompts.single, contains('c0. 모모카페 (카페) — 넓은 자리'));
      expect(prompts.single, contains('c1. 라라카페 (카페) — 넓은 자리'));
      expect(prompts.single, isNot(contains('주차')));
      expect([for (final e in result[0]) e.verdict], [ConditionVerdict.unknown, ConditionVerdict.no]);
      expect([for (final e in result[1]) e.verdict], [ConditionVerdict.yes, ConditionVerdict.no]);
      expect(PlaceConditions.evidenceText(result[1][0]), '넓다는 후기 "…2층까지 있어 자리가 많아요…"');

      // 같은 가게를 다시 확인하면 검색도 AI도 다시 하지 않는다
      final again = await check();
      expect(queries, hasLength(4));
      expect(prompts, hasLength(1));
      expect(again[1][0].verdict, ConditionVerdict.yes);
    });

    test('AI가 실패하거나 근거를 지어내면 표현으로 판단하고, 실패한 판단은 기억하지 않는다', () async {
      final queries = <String>[];
      final client = blogs({
        '소소카페': {'화장실': '화장실은 건물 공용이라 비밀번호를 받아야 해요'},
      }, queries);
      final places = [_place('소소카페', category: '음식점 > 카페')];
      Future<ConditionEvidence> check(ConditionAi ai) async =>
          (await http.runWithClient(
            () => PlaceConditionService(apiKey: 'test', ai: ai).checkPlaces(places, ['매장 안 화장실']),
            () => client,
          ))[0][0];

      var asked = 0;
      final failed = await check((prompt, schema, system) async {
        asked++;
        throw Exception('AI 응답 없음');
      });
      expect(failed.verdict, ConditionVerdict.no);
      expect(PlaceConditions.evidenceText(failed), startsWith('화장실이 매장 밖이라는 후기 "'));

      // 실패한 판단은 기억하지 않아서 다음에 AI에게 다시 묻는다 (블로그 글은 기억해서 다시 찾지 않는다)
      final invented = await check((prompt, schema, system) async {
        asked++;
        return {
          'answers': [
            {'id': 'c0', 'verdict': '된다', 'post': 1, 'quote': '화장실이 매장 안에 있어 편해요'},
          ],
        };
      });
      expect(asked, 2);
      expect(queries, hasLength(1));
      expect(invented.verdict, ConditionVerdict.no, reason: '조각에 없는 근거 말이라 AI 판단을 믿지 않는다');
    });

    test('같은 이름의 다른 지점 글은 근거로 쓰지 않는다', () {
      const area = ['망원본', '망원동', '망원'];
      expect(PlaceConditions.otherBranch('[연남 맛집] 가원 연남점, 시원한 중식냉면', '가원', area), isTrue);
      expect(PlaceConditions.otherBranch('가원 망원본점 또간집 후기', '가원', area), isFalse);
      expect(PlaceConditions.otherBranch('가원 본점 다녀옴', '가원', area), isFalse, reason: '한 글자(본점)는 보지 않는다');
      expect(PlaceConditions.otherBranch('망원 가원 맛집 추천 점심', '가원', area), isFalse);
      expect(PlaceConditions.otherBranch('스타벅스 성수점 콘센트', '스타벅스', ['성수', '성수동']), isFalse);
      expect(PlaceConditions.otherBranch('스타벅스 건대입구점 콘센트', '스타벅스', ['성수', '성수동']), isTrue);
      // 동네 말을 보지 않는 가게(지점 없는 긴 이름)는 지점도 보지 않는다
      expect(PlaceConditions.otherBranch('소친친 혜화점', '소친친', const []), isFalse);
      final posts = [
        _post('가원 연남점 후기', '망원에 본점이 있어요. 화장실 내부에 있음', blog: 'a'),
        _post('가원 망원 후기', '화장실은 나가서 오른쪽! 열쇠 가져가셔야 해요', blog: 'b'),
      ];
      expect([for (final p in PlaceConditions.usablePosts(posts, core: '가원', area: area)) p.blog], ['b']);
    });

    test('화장실은 AI가 모른다·엇갈린다고 하면 표현의 된다·안 된다를 쓰고, 넓은 자리는 AI를 따른다', () {
      const toilet = '매장 안 화장실';
      const regexNo = ConditionEvidence(toilet, ConditionVerdict.no, quote: '…화장실 외부…', blogs: 1);
      const aiMixed = ConditionEvidence(toilet, ConditionVerdict.mixed, blogs: 2);
      const aiUnknown = ConditionEvidence(toilet, ConditionVerdict.unknown);
      const aiYes = ConditionEvidence(toilet, ConditionVerdict.yes, quote: '…안쪽에 화장실도 있어요…', blogs: 1);
      expect(PlaceConditions.combine(toilet, regexNo, aiMixed), same(regexNo));
      expect(PlaceConditions.combine(toilet, regexNo, aiUnknown), same(regexNo));
      expect(PlaceConditions.combine(toilet, regexNo, aiYes), same(aiYes), reason: 'AI가 근거 말을 옮긴 판단이 먼저');
      expect(PlaceConditions.combine(toilet, regexNo, null), same(regexNo));
      expect(PlaceConditions.combine(toilet, const ConditionEvidence(toilet, ConditionVerdict.unknown), aiMixed), same(aiMixed));
      // 넓은 자리 표현은 테이블 얘기에도 걸려서 AI가 모른다고 하면 모름
      const wideYes = ConditionEvidence('넓은 자리', ConditionVerdict.yes, quote: '…테이블이 넓은 편…', blogs: 1);
      const wideUnknown = ConditionEvidence('넓은 자리', ConditionVerdict.unknown);
      expect(PlaceConditions.combine('넓은 자리', wideYes, wideUnknown), same(wideUnknown));
    });
  });

  test('AI에게는 기본 편의(매장 안 화장실)가 있다는 근거를 빼고 보여 준다 (없다는 근거·다른 조건은 그대로)', () {
    const line = '평점 4.3(53) · 매장 안 화장실이라는 후기 "…내부 화장실 있음…" · 단체석 있다는 후기 "…단체석…"';
    expect(PlaceConditions.withoutBasicYes(line), '평점 4.3(53) · 단체석 있다는 후기 "…단체석…"');
    const no = '평점 4.0(20) · 화장실이 매장 밖이라는 후기 "…건물 공용…"';
    expect(PlaceConditions.withoutBasicYes(no), no);
  });
}
