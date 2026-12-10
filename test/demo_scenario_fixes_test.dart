// 2026-12-08 시연 시나리오 점검(reports/모임 시연 시나리오 점검 2026-12-08.md)에서 찾은 허점 고친 것
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_request_merge.dart';
import 'package:course_app/services/group_request_pick.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:flutter_test/flutter_test.dart';

GooglePlace _info({String priceLevel = '', int? priceStart}) => GooglePlace(
      id: 'g',
      name: '가게',
      address: '',
      lat: 0,
      lng: 0,
      rating: 4.3,
      userRatingCount: 300,
      primaryType: '',
      googleMapsUri: '',
      photoNames: const [],
      priceLevel: priceLevel,
      priceStart: priceStart,
    );

GroupStop _stop(String slot, String name) =>
    GroupStop(category: slot, timeRange: '', name: name, info: '', placeId: name, placeUrl: '');

GroupPoolPlace _pool(String slot, String name, String cat) =>
    GroupPoolPlace(slot: slot, placeId: name, name: name, categoryName: cat);

void main() {
  group('D12 예산: 가격 정보가 없는 비싼 업종', () {
    test('스테이크집은 가격을 몰라도 1~2만원 예산을 넘는 것으로 본다', () {
      expect(PlaceInfoService.overBudget(_info(), '1~2만원', categoryName: '음식점 > 양식 > 스테이크,립'), isTrue);
      expect(PlaceInfoService.overBudget(_info(), '2~3만원', categoryName: '음식점 > 일식 > 초밥,롤 > 오마카세'), isTrue);
    });
    test('예산이 넉넉하거나(3~5만원·5만원~) 흔한 업종이면 그대로 통과한다', () {
      expect(PlaceInfoService.overBudget(_info(), '3~5만원', categoryName: '음식점 > 양식 > 스테이크,립'), isFalse);
      expect(PlaceInfoService.overBudget(_info(), '5만원~', categoryName: '음식점 > 양식 > 스테이크,립'), isFalse);
      expect(PlaceInfoService.overBudget(_info(), '1~2만원', categoryName: '음식점 > 분식'), isFalse);
    });
    test('Google 가격이 있으면 업종보다 그 가격을 믿는다', () {
      expect(PlaceInfoService.overBudget(_info(priceStart: 15000), '1~2만원', categoryName: '음식점 > 양식 > 스테이크,립'),
          isFalse);
    });
  });

  group('D14 사람별 이유: 원했지만 코스에 없는 것을 있는 것처럼 쓰면 사실로 바꾼다', () {
    final stops = [_stop('식사', '스케줄 성수'), _stop('카페', '엘레멘츠 성수'), _stop('활동', '럭키팝 성수점')];
    test('오락실 코스에 "소품샵을 방문해요" → 맞는 칸(음식)으로 다시 쓴다', () {
      final out = GroupRecommendService.checkedReason(
        '예준님이 좋아하는 양식을 먹고 소품샵을 방문해요.',
        '음식 맞음, 활동 안 맞음(원하는 것 소품샵)',
        stops,
        foods: const ['양식'],
        activities: const ['소품샵'],
      );
      // 소품샵은 '대신했어요'로만 말한다 (하는 것처럼 쓰지 않는다)
      expect(GroupRecommendService.claimsMissing(out, const ['소품샵']), isFalse);
      expect(out, contains('스케줄 성수'));
      expect(out, contains('럭키팝 성수점으로 대신했어요'));
    });
    // 2026-12-10 사용자 요청: 아쉽다고 하지 말고 '무엇이 없어서 무엇으로 대신했어요'
    test('고른 활동이 없으면 무엇으로 왜 대신했는지 쓴다', () {
      final out = GroupRecommendService.checkedReason(
        '럭키팝에서 구경과 쇼핑을 해요.',
        '음식 안 맞음(원하는 것 일식), 활동 안 맞음(원하는 것 구경·쇼핑)',
        stops,
        foods: const ['일식'],
        activities: const ['구경·쇼핑'],
        activityNearby: false,
      );
      expect(out, '구경·쇼핑은 걸어갈 거리에 리뷰 많고 평 좋은 곳이 없어서 럭키팝 성수점으로 대신했어요.');
    });
    test('맞는 곳이 후보에 있었는데 다른 곳이 뽑혔으면 함께 맞추느라 대신했다고 쓴다', () {
      final out = GroupRecommendService.checkedReason(
        '소품샵 대신 오락실에 가요.',
        '음식 맞음, 활동 안 맞음(원하는 것 소품샵)',
        stops,
        foods: const ['양식'],
        activities: const ['소품샵'],
        activityNearby: true,
      );
      expect(out, '고른 음식에 맞춰 스케줄 성수를 넣었고, 소품샵은 모두의 취향과 걷는 거리를 함께 맞추느라 럭키팝 성수점으로 대신했어요.');
      expect(out, isNot(contains('아쉬')));
    });
    test('다른 말에 "아니지만"이 있어도, 없는 활동을 하는 것처럼 쓴 마디는 잡는다', () {
      final out = GroupRecommendService.checkedReason(
        '일식은 아니지만 소품샵 구경을 하며 함께 즐길 수 있어요.',
        '음식 안 맞음(원하는 것 일식), 활동 안 맞음(원하는 것 소품샵)',
        stops,
        foods: const ['일식'],
        activities: const ['소품샵'],
      );
      expect(GroupRecommendService.claimsMissing(out, const ['소품샵']), isFalse);
      expect(out, isNot(contains('소품샵 구경')));
    });
    test('제목·소개: 아무에게도 없는 활동을 말하면 잡는다', () {
      final missing = GroupRecommendService.missingForAll(
        {'a': '음식 맞음, 활동 안 맞음(원하는 것 소품샵)', 'b': '음식 안 맞음(원하는 것 한식), 활동 맞음'},
        {'a': (['양식'], ['소품샵']), 'b': (['한식'], ['전시·미술관'])},
      );
      expect(missing, containsAll(['소품샵', '한식']));
      expect(missing, isNot(contains('전시')));
      expect(GroupRecommendService.claimsMissing('성수 저녁 식사와 소품샵 투어', missing), isTrue);
      expect(GroupRecommendService.claimsMissing('양식 먹고 전시 보는 저녁', missing), isFalse);
    });
    test('아쉽다고 바르게 쓴 이유는 그대로 둔다', () {
      const reason = '일식이 아니라 아쉽지만 디저트가 맛있어요.';
      expect(
        GroupRecommendService.checkedReason(reason, '음식 안 맞음(원하는 것 일식)', stops,
            foods: const ['일식'], activities: const []),
        reason,
      );
    });
    test('사실에 맞는 이유는 그대로 둔다', () {
      const reason = '양식을 골라서 스케줄 성수를 넣었어요.';
      expect(
        GroupRecommendService.checkedReason(reason, '음식 맞음', stops, foods: const ['양식'], activities: const []),
        reason,
      );
    });

    // 2026-12-09 대회 영상 시나리오: 양보해서 식사·활동을 요청한 유진이 '잘 맞아요' 아래 "조금 아쉬워요"로 나왔다
    group('마감 뒤: 직접 요청해서 바꾼 칸', () {
      final detail = GroupRecommendService.withRequested(
        '음식 안 맞음(원하는 것 양식·아시아), 활동 안 맞음(원하는 것 전시·미술관·소품샵)',
        {'활동', '식사'},
      );
      const sorry = '원하는 양식과 전시가 아니라서 조금 아쉬워요.';

      test('AI에게 넘기는 말 앞에 요청한 칸을 코스 순서대로 붙인다', () {
        expect(detail, startsWith('직접 요청해서 바꾼 칸 식사·활동, 음식 안 맞음'));
        expect(GroupRecommendService.requestedOf(detail), ['식사', '활동']);
        expect(GroupRecommendService.withRequested('음식 맞음', null), '음식 맞음');
        expect(GroupRecommendService.withRequested('음식 맞음', const {}), '음식 맞음');
      });
      test('AI에게는 요청한 칸의 설문 견줌(음식 안 맞음 등)을 빼고 넘긴다', () {
        const yujin = MemberTaste(foods: ['양식', '아시아'], activities: ['전시·미술관', '소품샵']);
        final course = [
          GroupConsensus.stopOf(_pool('식사', '압구정하루', '음식점 > 일식 > 돈까스,우동')),
          GroupConsensus.stopOf(_pool('활동', '하이드앤시크 방탈출', '가정,생활 > 여가시설 > 방탈출카페')),
        ];
        expect(GroupRecommendService.fitDetail(yujin, course, requested: const {'식사', '활동'}), '직접 요청해서 바꾼 칸 식사·활동');
        expect(
          GroupRecommendService.fitDetail(yujin, course, requested: const {'식사'}),
          '직접 요청해서 바꾼 칸 식사, 활동 안 맞음(원하는 것 전시·미술관·소품샵)',
        );
        // 요청이 없으면 그대로
        expect(GroupRecommendService.fitDetail(yujin, course), startsWith('음식 안 맞음'));
      });
      test('잘 맞아요인데 아쉽다·안 맞는다고 쓰면 요청한 칸으로 다시 쓴다', () {
        for (final reason in [sorry, '직접 요청해서 식사와 활동을 바꿨지만 음식이 안 맞아요.']) {
          final out = GroupRecommendService.checkedReason(reason, detail, stops,
              foods: const ['양식', '아시아'], activities: const ['전시·미술관', '소품샵'], satisfaction: 1.0);
          expect(out, '직접 요청한 대로 식사·활동을 바꿨어요.');
        }
      });
      test('요청을 바르게 쓴 이유는 그대로 둔다', () {
        const good = '요청한 대로 점심을 돈가스로 바꿨어요.';
        expect(
          GroupRecommendService.checkedReason(good, detail, stops,
              foods: const ['양식', '아시아'], activities: const ['전시·미술관', '소품샵'], satisfaction: 1.0),
          good,
        );
      });
      test('표시가 조금 아쉬워요면 아쉽다는 이유는 그대로 둔다', () {
        expect(
          GroupRecommendService.checkedReason(sorry, '음식 안 맞음(원하는 것 양식·아시아)', stops,
              foods: const ['양식', '아시아'], activities: const [], satisfaction: 0.3),
          sorry,
        );
      });
    });

    test('괜찮아요인데 "조금 아쉬워요"라고 쓰면 아쉽다는 말 없이 다시 쓴다', () {
      final out = GroupRecommendService.checkedReason(
        '일식이 아니라서 조금 아쉬워요.',
        '음식 비슷함(원하는 것 일식), 자리 조건 조용한 곳 모름',
        stops,
        foods: const ['일식'],
        activities: const [],
        satisfaction: 0.68,
      );
      expect(out, isNot(contains('아쉬')));
      expect(out, contains('스케줄 성수'));
      // 괜찮아요에서 '아쉽지만'으로 덧붙인 말은 그대로
      const mixed = '디저트가 맛있지만 일식이 아니라 아쉬운 점도 있어요.';
      expect(
        GroupRecommendService.checkedReason(mixed, '음식 비슷함(원하는 것 일식)', stops,
            foods: const ['일식'], activities: const [], satisfaction: 0.68),
        mixed,
      );
    });

    // 2026-12-09: 방탈출로 바뀐 코스에 방탈출·소품샵을 고른 하린 이유가 "소품샵도 즐겨요"였다
    group('여러 활동 중 하나만 맞을 때', () {
      final escape = GroupConsensus.stopOf(_pool('활동', '하이드앤시크 방탈출', '가정,생활 > 여가시설 > 방탈출카페'));
      const harin = MemberTaste(foods: ['일식', '양식'], activities: ['방탈출', '소품샵']);

      test('fitDetail: 맞은 것 말고 고른 것은 코스에 없는 것으로 알린다', () {
        final detail = GroupRecommendService.fitDetail(harin, [escape]);
        expect(detail, '활동 맞음(코스에 없는 것 소품샵)');
        expect(GroupRecommendService.absentOf(detail), ['소품샵']);
        expect(GroupRecommendService.fitDetail(const MemberTaste(activities: ['방탈출']), [escape]), '활동 맞음');
      });
      test('코스에 없는 소품샵을 하는 것처럼 쓴 이유는 바꾼다', () {
        final course = [_stop('식사', '압구정하루'), _stop('카페', '청수당'), _stop('활동', '하이드앤시크 방탈출')];
        final out = GroupRecommendService.checkedReason(
          '좋아하는 방탈출과 소품샵 구경을 함께 즐겨요.',
          '음식 맞음, 활동 맞음(코스에 없는 것 소품샵)',
          course,
          foods: const ['일식', '양식'],
          activities: const ['방탈출', '소품샵'],
          satisfaction: 1.0,
        );
        expect(out, isNot(contains('소품샵')));
        expect(out, contains('압구정하루'));
      });
      test('제목·소개: 맞은 사람이 있어도 코스에 없는 활동은 없는 것으로 본다', () {
        final missing = GroupRecommendService.missingForAll(
          {'b': '음식 맞음, 활동 맞음(코스에 없는 것 소품샵)'},
          {'b': (['일식'], ['방탈출', '소품샵'])},
        );
        expect(missing, contains('소품샵'));
        expect(missing, isNot(contains('방탈출')));
      });
    });
  });

  group('D14 활동 칸이 아무도 고르지 않은 곳이면 알린다', () {
    final tastes = {
      'a': const MemberTaste(activities: ['소품샵']),
      'b': const MemberTaste(activities: ['전시·미술관']),
    };
    test('고른 활동이 아니면 한 줄', () {
      final note = GroupRecommendService.unmatchedActivityNotice(
          [_pool('식사', '스케줄 성수', '음식점 > 양식'), _pool('활동', '럭키팝 성수점', '가정,생활 > 여가시설 > 오락실')], tastes);
      expect(note, contains('럭키팝 성수점'));
      expect(note, contains('소품샵'));
    });
    test('누구 하나라도 맞으면 알리지 않는다', () {
      final note = GroupRecommendService.unmatchedActivityNotice(
          [_pool('활동', '국립현대미술관', '문화,예술 > 미술관')], tastes);
      expect(note, isEmpty);
    });
    test('아무도 활동을 안 골랐으면 알리지 않는다', () {
      final note = GroupRecommendService.unmatchedActivityNotice(
          [_pool('활동', '럭키팝 성수점', '가정,생활 > 여가시설 > 오락실')], {'a': const MemberTaste()});
      expect(note, isEmpty);
    });
  });

  group('P05 내 요청으로 내가 손해 보지 않는다', () {
    const rule = (hopMeters: 1500, firstMeters: 1500, meeting: (127.0, 37.5));
    final draft = [
      GroupPoolPlace(slot: '식사', placeId: 'm0', name: '한식집', categoryName: '음식점 > 한식', x: 127.0, y: 37.5),
      GroupPoolPlace(
          slot: '카페',
          placeId: 'c0',
          name: '카공카페',
          categoryName: '음식점 > 카페',
          x: 127.002,
          y: 37.5,
          verified: '콘센트·카공 좋다는 후기 "…자리마다 콘센트가 있어서 오래 있기 좋아요…"'),
      GroupPoolPlace(slot: '활동', placeId: 'a0', name: '보드게임카페', categoryName: '가정,생활 > 여가시설 > 보드카페', x: 127.004, y: 37.5),
    ];
    final dessert = GroupPoolPlace(
        slot: '카페', placeId: 'c1', name: '케이크가게', categoryName: '음식점 > 카페 > 테마카페 > 디저트카페', x: 127.002, y: 37.5);
    test('카공 조건이 맞던 사람이 디저트 카페로 바꿔 달라고 하면 반영한다 (다른 친구는 그대로)', () {
      final tastes = {
        'a': const MemberTaste(foods: ['한식'], activities: ['보드게임']),
        'b': const MemberTaste(foods: ['한식'], activities: ['보드게임'], conditions: ['카페:콘센트·카공']),
        'c': const MemberTaste(foods: ['한식'], activities: ['보드게임']),
      };
      final before = GroupConsensus.satisfactionOf(draft, tastes);
      expect(before.values.every((v) => v > 0.99), isTrue);
      final out = GroupRequestMerge.merge(
        draft: draft,
        requests: [(id: 'r1', userId: 'b', slot: '카페', priority: 1, pool: [dessert])],
        tastes: tastes,
        rule: rule,
      );
      expect(out.outcomes['r1'], GroupOpinionResult.applied);
      expect(out.course[1].placeId, 'c1');
    });
    test('다른 친구의 자리 조건이 깨지면 그대로 둔다 (진짜 손해)', () {
      final tastes = {
        'a': const MemberTaste(foods: ['한식'], conditions: ['카페:콘센트·카공']),
        'b': const MemberTaste(foods: ['한식']),
      };
      final out = GroupRequestMerge.merge(
        draft: draft,
        requests: [(id: 'r1', userId: 'b', slot: '카페', priority: 1, pool: [dessert])],
        tastes: tastes,
        rule: rule,
      );
      expect(out.outcomes['r1'], isNot(GroupOpinionResult.applied));
    });
  });

  test('P03 수정 요청 말의 자리 조건 낱말은 그 칩 값으로, 칩 값은 그 종류 검색어로 (12/08 B안)', () {
    final dessert = RequestPick.fromWords('카페는 디저트가 맛있는 곳으로 바꾸고 싶어', ['카페']);
    expect(dessert, [const RequestPick('카페', '디저트 맛집')]);
    expect(dessert.single.queries(), contains('디저트카페'));
    final wide = RequestPick.fromWords('좀 넓은 카페로', ['카페']);
    expect(wide, [const RequestPick('카페', '넓은 자리')]);
    expect(wide.single.queries(), contains('대형카페'));
    expect(RequestPick.fromWords('조용한 곳으로', ['카페']), isEmpty, reason: '카페의 조용함은 칩에 없다 (후기로만 알 수 있음)');
    final quiet = RequestPick.fromWords('조용한 바로', ['술집']);
    expect(quiet, [const RequestPick('술집', '조용한 바')]);
    expect(quiet.single.queries(), contains('와인바'));
  });

  test('P06 만족도가 같으면 매우 비싼 곳이 뒤로', () {
    final cheap = [GroupPoolPlace(slot: '식사', placeId: 'm1', name: '한식집', categoryName: '음식점 > 한식', rank: 1, verified: '보통 가격(1인 2~3만원)')];
    final fine = [GroupPoolPlace(slot: '식사', placeId: 'm0', name: '비채나', categoryName: '음식점 > 한식', rank: 0, verified: '매우 비쌈(1인 10만원~)')];
    expect(GroupConsensus.placeCost(fine, null), greaterThan(GroupConsensus.placeCost(cheap, null)));
  });

  test('P08·P10 AI가 칸을 못 정해도 말에 나온 칸 하나를 쓴다', () {
    const course = {'식사', '카페', '활동'};
    expect(RequestPick.slotNamedIn('카페는 디저트가 맛있는 곳으로 바꾸고 싶어', course), '카페');
    expect(RequestPick.slotNamedIn('카페랑 식당 둘 다 바꾸고 싶어', course), isNull);
    expect(RequestPick.slotNamedIn('술집 바꿔 줘', course), isNull);
  });

  test('P06 아무도 5만원~을 안 골랐으면 매우 비싼 곳은 뺀다 (그것뿐이면 그대로)', () {
    final fine = GroupPoolPlace(slot: '식사', placeId: 'f', name: '비채나', categoryName: '음식점 > 한식', verified: '매우 비쌈(1인 10만원~)');
    final ok = GroupPoolPlace(slot: '식사', placeId: 'o', name: '한식집', categoryName: '음식점 > 한식', verified: '보통 가격(1인 2~3만원)');
    expect(GroupRecommendService.withoutVeryExpensive([fine, ok]).map((p) => p.placeId), ['o']);
    expect(GroupRecommendService.withoutVeryExpensive([fine]).map((p) => p.placeId), ['f']);
  });

  test('P05 요청한 칸에 내 자리 조건이 있으면 그 조건은 맞는 것으로 (잘 맞아요가 그대로)', () {
    final stops = [
      GroupConsensus.stopOf(GroupPoolPlace(slot: '식사', placeId: 'm', name: '한식집', categoryName: '음식점 > 한식')),
      GroupConsensus.stopOf(GroupPoolPlace(slot: '카페', placeId: 'c', name: '케이크가게', categoryName: '음식점 > 카페 > 테마카페 > 디저트카페')),
    ];
    const taste = MemberTaste(foods: ['한식'], conditions: ['카페:콘센트·카공']);
    final asked = GroupRecommendService.memberSatisfaction(taste, stops, walkMinutes: 10, wanted: {'카페'});
    expect(asked, closeTo(1.0, 1e-9));
    final notAsked = GroupRecommendService.memberSatisfaction(taste, stops, walkMinutes: 10);
    expect(notAsked, lessThan(1.0));
  });
}
