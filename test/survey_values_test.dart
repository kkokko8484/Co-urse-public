import 'package:course_app/data/activity_catalog.dart';
import 'package:course_app/data/dummy_data.dart';
import 'package:course_app/data/survey_values.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/course_title.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-03 설문 바꾸기 1단계 (reports/설문 바꾸기 회의 분석 2026-12-03.md 7장):
/// 카페 종류 동네 카페·프랜차이즈, 상황 새 목록, '공연·영화' → '영화', 예산 '~1만원' 빼기, 피할 요소 중복 셋 빼기.
/// 예전에 저장한 값은 읽을 때 새 값으로 옮긴다.
void main() {
  group('새 선택지', () {
    test('상황은 겹치지 않는 다섯 개 + 기타, 모두 한 줄 설명이 있다', () {
      expect(OptionSets.situations, ['평소처럼 편하게', '축하할 날', '오랜만의 만남', '신나게 놀기', '여유롭게 쉬기', '기타']);
      for (final s in OptionSets.situations) {
        expect(OptionSets.situationDescriptions[s], isNotEmpty, reason: s);
      }
    });

    test('공연은 빠지고 영화만, 예산 ~1만원은 빠졌다', () {
      expect(OptionSets.activities, contains('영화'));
      expect(OptionSets.activities, isNot(contains('공연·영화')));
      // 2026-12-03 활동 세분화: 설문 칩은 활동 표의 대분류 11개
      expect(OptionSets.activities, ActivityCatalog.groupNames);
      expect(OptionSets.budgets.first, '1~2만원');
    });

    test('피할 요소는 웨이팅·시끄러운 곳·술자리, 메모로는 예전 여섯 개를 다 알아듣는다', () {
      expect(OptionSets.avoidFactors, ['웨이팅이 긴 곳', '시끄러운 곳', '술자리']);
      expect(OptionSets.memoAvoidFactors, containsAll(['걷는 거리가 먼 곳', '너무 비싼 곳', '사람이 많은 곳']));
    });
  });

  group('예전 값 옮기기', () {
    test('생일·기념일은 축하할 날이 되고 그 말을 적은 말로 남긴다', () {
      expect(SurveyValues.situation('생일', ''), (situation: '축하할 날', note: '생일'));
      expect(SurveyValues.situation('기념일', ''), (situation: '축하할 날', note: '기념일'));
      // 이미 적은 말이 있으면 그대로
      expect(SurveyValues.situation('생일', '엄마'), (situation: '축하할 날', note: '엄마'));
      expect(SurveyValues.situation('특별한 날', ''), (situation: '축하할 날', note: ''));
    });

    test('데이트·가벼운 모임은 평소처럼 편하게, 힐링·활동적인 날은 새 이름으로', () {
      for (final old in ['데이트', '일상 데이트', '가벼운 모임']) {
        expect(SurveyValues.situation(old, '').situation, '평소처럼 편하게', reason: old);
      }
      expect(SurveyValues.situation('여가 / 힐링', '').situation, '여유롭게 쉬기');
      expect(SurveyValues.situation('활동적인 날', '').situation, '신나게 놀기');
    });

    test('새 상황·기타·없음은 그대로', () {
      expect(SurveyValues.situation('축하할 날', '합격'), (situation: '축하할 날', note: '합격'));
      expect(SurveyValues.situation('기타', '동호회'), (situation: '기타', note: '동호회'));
      expect(SurveyValues.situation(null, ''), (situation: null, note: ''));
    });

    test('활동·예산·피할 요소·카페 종류', () {
      expect(SurveyValues.activities(['공연·영화', '전시']), ['영화', '전시']);
      expect(SurveyValues.activities(['영화', '공연·영화']), ['영화']);
      // 2026-12-03 활동 세분화: 예전 칩은 대분류·하위로 (산책 → 산책·명소, 야경 → 전망대·야경)
      expect(SurveyValues.activities(['산책', '게임·오락', '독서']), ['산책·명소', '놀이', '책·음악']);
      expect(SurveyValues.activities(['야경']), ['전망대·야경']);
      expect(SurveyValues.budget('~1만원'), '1~2만원');
      expect(SurveyValues.budget('2~3만원'), '2~3만원');
      expect(SurveyValues.budget(null), isNull);
      expect(
        SurveyValues.avoidFactors(['사람이 많은 곳', '걷는 거리가 먼 곳', '너무 비싼 곳', '술자리']),
        ['웨이팅이 긴 곳', '술자리'],
      );
      // 웨이팅과 사람 많은 곳을 둘 다 골랐으면 하나로
      expect(SurveyValues.avoidFactors(['웨이팅이 긴 곳', '사람이 많은 곳']), ['웨이팅이 긴 곳']);
      expect(SurveyValues.cafeKind('커피'), isNull);
      expect(SurveyValues.cafeKind('디저트'), isNull);
      expect(SurveyValues.cafeKind('동네'), '동네');
      expect(SurveyValues.cafeKind('프랜차이즈'), '프랜차이즈');
    });

    test('저장한 내 취향·모임 응답을 읽으면 새 값으로 옮겨진다', () {
      final prefs = UserPreferences.fromMap({
        'foodTypes': ['한식'],
        'activities': ['공연·영화', '산책'],
        'budget': '~1만원',
        'avoidFactors': ['걷는 거리가 먼 곳', '사람이 많은 곳', '시끄러운 곳'],
        'dietaryRestrictions': ['갑각류'],
      });
      expect(prefs.activities, ['영화', '산책·명소']);
      expect(prefs.budget, '1~2만원');
      expect(prefs.avoidFactors, ['웨이팅이 긴 곳', '시끄러운 곳']);
      expect(prefs.dietaryRestrictions, ['갑각류']);
    });
  });

  group('카페 종류 (동네 카페 / 프랜차이즈)', () {
    KakaoPlace cafe(String id, String name, String category) => KakaoPlace(
          id: id,
          name: name,
          categoryName: category,
          addressName: '',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: 126.92,
          y: 37.55,
          distance: 0,
        );
    final indie = cafe('1', '골목커피', '음식점 > 카페 > 커피전문점');
    final starbucks = cafe('2', '스타벅스 합정점', '음식점 > 카페 > 커피전문점 > 스타벅스');
    // 매장이 몇 곳뿐이라 체인으로 치지 않는 브랜드 (노티드 28곳)
    final small = cafe('3', '노티드 성수', '음식점 > 카페 > 디저트카페 > 노티드');

    test('동네 카페는 브랜드가 보이지 않는 곳만, 프랜차이즈는 체인만', () {
      final all = [starbucks, small, indie];
      expect(CourseApiService.fitCafeKind(all, '동네'), [indie]);
      expect(CourseApiService.fitCafeKind(all, '프랜차이즈'), [starbucks]);
      expect(CourseApiService.fitCafeKind(all, null), all);
    });

    test('맞는 곳이 없으면 칸이 비지 않게 그대로 둔다', () {
      expect(CourseApiService.fitCafeKind([indie], '프랜차이즈'), [indie]);
      expect(CourseApiService.fitCafeKind([starbucks], '동네'), [starbucks]);
    });

    test('프랜차이즈를 고르면 카페 칸만 체인을 피하지 않는다', () {
      expect(CourseApiService.avoidsChains('카페'), isTrue);
      expect(CourseApiService.avoidsChains('카페', '동네'), isTrue);
      expect(CourseApiService.avoidsChains('카페', '프랜차이즈'), isFalse);
      expect(CourseApiService.avoidsChains('식사', '프랜차이즈'), isTrue);
      expect(CourseApiService.avoidsChains('활동'), isFalse);
    });

    test('직접 찾기 칩: 프랜차이즈를 골랐으면 맨 앞에 프랜차이즈, 디저트 칩은 그대로', () {
      final data = CourseFlowData(mode: FlowMode.solo)..cafeKind = '프랜차이즈';
      final kinds = CourseApiService.editSearchKinds('카페', data);
      expect(kinds.first.$1, '프랜차이즈');
      expect(kinds.first.$2, CourseApiService.franchiseCafeQueries);
      expect(kinds.map((k) => k.$1), containsAll(['카페', '디저트']));

      final local = CourseFlowData(mode: FlowMode.solo)..cafeKind = '동네';
      expect(CourseApiService.editSearchKinds('카페', local).map((k) => k.$1), isNot(contains('프랜차이즈')));
    });

    test('코스 구성 한 줄의 카페 이름', () {
      expect(SurveyValues.cafeSlotLabel('동네'), '동네 카페');
      expect(SurveyValues.cafeSlotLabel('프랜차이즈'), '프랜차이즈 카페');
      expect(SurveyValues.cafeSlotLabel(null), '카페');
    });
  });

  group('상황을 쓰는 곳', () {
    CourseFlowData flow(String? situation, {String note = '', List<String> who = const []}) =>
        CourseFlowData(mode: FlowMode.solo)
          ..situation = situation
          ..situationNote = note
          ..startTime = const TimeOfDay(hour: 18, minute: 0)
          ..withWhom.addAll(who);

    test('코스 이름 끝말: 축하할 날은 생일·기념일이면 그 말, 연인이면 평소처럼도 데이트', () {
      const stops = [(category: '카페', info: '음식점 > 카페 > 커피전문점', timeRange: '18:00 ~ 19:00')];
      String end(CourseFlowData data) => CourseTitle.build(data, stops);
      expect(end(flow('축하할 날', note: '생일')), endsWith('생일'));
      expect(end(flow('축하할 날')), endsWith('특별한 날'));
      expect(end(flow('여유롭게 쉬기')), endsWith('힐링 타임'));
      expect(end(flow('신나게 놀기')), endsWith('신나는 하루'));
      expect(end(flow('평소처럼 편하게', who: ['연인'])), endsWith('데이트'));
      expect(end(flow('평소처럼 편하게', who: ['친구'])), isNot(endsWith('데이트')));
    });

    test('상황마다 활동 검색어가 있다 (기타 빼고)', () {
      for (final s in OptionSets.situations.where((s) => s != '기타')) {
        final data = flow(s)
          ..courseSlots.addAll(['식사', '활동'])
          ..durationHours = 4;
        expect(CourseApiService().defaultQueries('활동', data), isNotEmpty, reason: s);
      }
      final party = flow('신나게 놀기')
        ..courseSlots.addAll(['활동', '식사'])
        ..startTime = const TimeOfDay(hour: 14, minute: 0);
      expect(CourseApiService().defaultQueries('활동', party), contains('볼링장'));
    });

    test('영화를 고르면 오래 걸리는 활동으로 보고, 공연장은 찾지 않는다', () {
      final data = flow(null)
        ..activities.add('영화')
        ..courseSlots.addAll(['활동', '식사'])
        ..durationHours = 5;
      expect(CourseApiService.wantsLongActivity(data), isTrue);
      final queries = CourseApiService().defaultQueries('활동', data);
      expect(queries, contains('영화관'));
      expect(queries, isNot(contains('공연장')));
    });
  });
}
