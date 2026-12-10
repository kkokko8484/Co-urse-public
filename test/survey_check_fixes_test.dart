// 2026-12-07 바뀐 설문 반영 확인 (reports/바뀐 설문 반영 확인 2026-12-05.md) 6~8절에서 고친 것.
// 엔진 흐름으로 보는 것(모임 식사 다시 확인·한강공원 결정 B·알레르기)은 test/engine_flow_test.dart
import 'package:course_app/data/activity_catalog.dart';
import 'package:course_app/data/dummy_data.dart';
import 'package:course_app/data/han_river_parks.dart';
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/gemini_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ConditionPost _post(String title, String contents, {String blog = '블로그'}) =>
    (title: title, contents: contents, blog: blog);

GroupPoolPlace _pool(String slot, String name, String category) => GroupPoolPlace(
      slot: slot,
      placeId: name,
      name: name,
      categoryName: category,
      x: 127.0,
      y: 37.5,
      rank: 0,
      verified: '',
    );

GroupSurveyAnswer _answer(String id, List<String> conditions) => GroupSurveyAnswer(
      userId: id,
      note: '',
      preferences: UserPreferences(conditions: conditions),
    );

void main() {
  late DebugPrintCallback originalPrint;
  setUp(() {
    originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });
  tearDown(() => debugPrint = originalPrint);

  group('6-5 넓은 자리 판단', () {
    const wide = '넓은 자리';

    test("'넓은 편은 아니', '넓다고 하기는 어렵'은 좁다는 후기 (G3 커넥츠커피)", () {
      for (final body in [
        '대형 카페처럼 엄청나게 넓은 편은 아니지만 분위기가 좋아요',
        '매장이 넓다고 하기는 어렵지만 자리 회전이 빨라요',
      ]) {
        final e = PlaceConditions.judge(wide, [_post('커넥츠커피 망원점 후기', body)], core: '커넥츠커피');
        expect(e.verdict, ConditionVerdict.no, reason: body);
      }
      // 넓다는 말은 그대로 넓다는 후기
      final yes = PlaceConditions.judge(wide, [_post('커넥츠커피 망원점 후기', '매장이 정말 넓고 좌석이 많아요')], core: '커넥츠커피');
      expect(yes.verdict, ConditionVerdict.yes);
    });

    test('AI가 옮긴 근거 말이 넓다는 뜻인데 안 된다고 답하면 표현 판단을 쓴다 (S6)', () {
      const regexYes = ConditionEvidence(wide, ConditionVerdict.yes, quote: '…매장 내부가 넓은 편이라…', blogs: 1);
      const aiNo = ConditionEvidence(wide, ConditionVerdict.no, quote: '매장 내부가 넓은 편이라 갈 때마다 자리가 있었어요', blogs: 1);
      expect(PlaceConditions.quoteDisagrees(wide, aiNo), isTrue);
      expect(PlaceConditions.combine(wide, regexYes, aiNo), same(regexYes));
      // 반대로 좁다는 말을 옮기고 된다고 답해도 버린다
      const aiYesNarrow = ConditionEvidence(wide, ConditionVerdict.yes, quote: '넓은 편은 아니지만 아늑해요', blogs: 1);
      expect(PlaceConditions.quoteDisagrees(wide, aiYesNarrow), isTrue);
    });

    test('근거 말과 판단이 맞거나, 어느 표현에도 안 걸리면 AI 판단 그대로', () {
      const aiYes = ConditionEvidence(wide, ConditionVerdict.yes, quote: '공간도 적당히 넓은 편이랍니다', blogs: 1);
      const aiNoPlain = ConditionEvidence(wide, ConditionVerdict.no, quote: '주말엔 자리 잡기 힘들어요', blogs: 1);
      const regexUnknown = ConditionEvidence(wide, ConditionVerdict.unknown);
      expect(PlaceConditions.combine(wide, regexUnknown, aiYes), same(aiYes));
      expect(PlaceConditions.combine(wide, regexUnknown, aiNoPlain), same(aiNoPlain));
      // 화장실은 근거 말로 뒤집지 않는다 (한 말에 매장 안·건물 화장실이 같이 나온다)
      const toiletAi = ConditionEvidence('매장 안 화장실', ConditionVerdict.no, quote: '화장실은 매장 안에 있어요', blogs: 1);
      expect(PlaceConditions.quoteDisagrees('매장 안 화장실', toiletAi), isFalse);
    });
  });

  group('6-4 만두 (G3 만두란)', () {
    test('밀가루를 못 먹으면 이름에 만두가 있는 곳도 뺀다 (업종이 분식이어도)', () {
      expect(CourseApiService.isExcludedName('만두란', ['밀가루']), isTrue);
      expect(CourseApiService.isExcludedName('만두란', ['유제품']), isFalse);
      expect(CourseApiService.isExcludedName('망원 국밥', ['밀가루']), isFalse);
    });
  });

  group('6-7 Gemini 요청 한도(429)', () {
    test('429면 한 번만 다시 묻고, 남은 시간 안에서 묻는다', () async {
      var calls = 0;
      final limits = <Duration>[];
      final result = await GeminiService.retryOnRateLimit(
        (left) async {
          calls++;
          limits.add(left);
          if (calls == 1) throw ServerException('Resource exhausted. Please try again later.');
          return 'ok';
        },
        timeout: const Duration(seconds: 6),
        delay: const Duration(milliseconds: 10),
      );
      expect(result, 'ok');
      expect(calls, 2);
      expect(limits.last, lessThan(const Duration(seconds: 6)));
    });

    test('429가 아닌 오류, 두 번째 429, 남은 시간이 모자라면 다시 묻지 않는다', () async {
      var calls = 0;
      await expectLater(
        GeminiService.retryOnRateLimit<String>(
          (left) async {
            calls++;
            throw ServerException('Internal error');
          },
          timeout: const Duration(seconds: 6),
          delay: const Duration(milliseconds: 10),
        ),
        throwsA(isA<ServerException>()),
      );
      expect(calls, 1);

      calls = 0;
      await expectLater(
        GeminiService.retryOnRateLimit<String>(
          (left) async {
            calls++;
            throw ServerException('Resource exhausted. Please try again later.');
          },
          timeout: const Duration(seconds: 6),
          delay: const Duration(milliseconds: 10),
        ),
        throwsA(isA<ServerException>()),
      );
      expect(calls, 2, reason: '다시 물어도 429면 그대로 실패');

      calls = 0;
      await expectLater(
        GeminiService.retryOnRateLimit<String>(
          (left) async {
            calls++;
            throw ServerException('Resource exhausted. Please try again later.');
          },
          timeout: const Duration(seconds: 2),
          delay: const Duration(milliseconds: 10),
        ),
        throwsA(isA<ServerException>()),
      );
      expect(calls, 1, reason: '남은 시간이 2초보다 적다');
    });

    test('요청 한도 글을 알아본다', () {
      expect(GeminiService.isRateLimited(ServerException('Resource exhausted. Please try again later.')), isTrue);
      expect(GeminiService.isRateLimited(ServerException('Internal error')), isFalse);
      expect(GeminiService.isRateLimited(Exception('Resource exhausted')), isFalse);
    });
  });

  group('6-8 못 먹는 재료 장담 금지 (S6)', () {
    CourseFlowData flow() => CourseFlowData(mode: FlowMode.solo)..startTime = const TimeOfDay(hour: 18, minute: 0);

    test('못 먹는 음식이 있으면 말투 규칙에 넣는다', () {
      final withDiet = flow()..dietaryRestrictions.add('고수');
      expect(AiCourseService.wordingRules(withDiet), contains('장담하지 마'));
      final withNote = flow()..dietaryNote = '오이';
      expect(AiCourseService.wordingRules(withNote), contains('장담하지 마'));
      expect(AiCourseService.wordingRules(flow()), isNot(contains('장담하지 마')));
    });
  });

  group('7-A 축하할 날 주인공 (사용자 결정 안 1)', () {
    test('0.5 미만인 사람 수가 같으면 주인공이 0.5 아래인 코스를 뒤로 (G1: 준호 0.44 코스 → 합정옥 코스)', () {
      final before = {'host': 0.62, 'junho': 0.44, 'seoyeon': 0.68};
      final hapjeongok = {'host': 0.60, 'junho': 0.61, 'seoyeon': 0.30};
      final a = GroupConsensus.fairKey(const [], before, honoreeId: 'junho');
      final b = GroupConsensus.fairKey(const [], hapjeongok, honoreeId: 'junho');
      expect(GroupConsensus.compareKeys(a, b), greaterThan(0), reason: '합정옥 코스가 앞선다');
      // 주인공이 없으면 예전처럼 가장 덜 맞는 사람(0.44 > 0.30) 기준
      expect(
        GroupConsensus.compareKeys(
          GroupConsensus.fairKey(const [], before),
          GroupConsensus.fairKey(const [], hapjeongok),
        ),
        lessThan(0),
      );
    });

    test('주인공을 지키려고 0.5 미만인 사람을 늘리지는 않는다', () {
      final one = {'host': 0.70, 'junho': 0.44, 'seoyeon': 0.68};
      final two = {'host': 0.40, 'junho': 0.80, 'seoyeon': 0.45};
      expect(
        GroupConsensus.compareKeys(
          GroupConsensus.fairKey(const [], one, honoreeId: 'junho'),
          GroupConsensus.fairKey(const [], two, honoreeId: 'junho'),
        ),
        lessThan(0),
      );
    });

    test('합치기에서도 같은 순서', () {
      final before = {'host': 0.62, 'junho': 0.44, 'seoyeon': 0.68};
      final after = {'host': 0.60, 'junho': 0.61, 'seoyeon': 0.30};
      expect(
        GroupConsensus.compareKeys(
          GroupConsensus.mergeKey(const [], before, reflected: 1, honoreeId: 'junho'),
          GroupConsensus.mergeKey(const [], after, reflected: 0, honoreeId: 'junho'),
        ),
        greaterThan(0),
      );
      expect(GroupConsensus.honoreeKept(before, 'junho'), -1);
      expect(GroupConsensus.honoreeKept(after, 'junho'), 0);
      expect(GroupConsensus.honoreeKept(before, null), 0);
      expect(GroupConsensus.honoreeKept({'junho': 0.5}, 'junho'), 0, reason: '0.5는 아래가 아니다');
    });
  });

  group("6-3 '잠깐' 활동 (G1 민지 셀프사진관)", () {
    // 2026-12-07 사용자 요청 (고른 취향을 다른 것으로 바꿔 세지 않기): 전에는 대분류로 바꿔 타로카페도 '맞음'(1.0)으로 셌다
    test('셀프사진관을 고른 사람은 셀프사진관이면 맞음, 같은 대분류(이색 체험)의 다른 곳은 비슷함', () {
      expect(GroupRecommendService.activityFit(['셀프사진관'], '가정,생활 > 사진 > 사진관,포토스튜디오 > 즉석사진', '인생네컷 합정점'), 1.0);
      expect(GroupRecommendService.activityFit(['셀프사진관'], '음식점 > 카페 > 테마카페', '별빛타로카페'), 0.65);
      expect(GroupRecommendService.activityFit(['인형뽑기·가챠'], '가정,생활 > 여가시설 > 뽑기방', '뽑기천국 합정점'), 1.0);
      expect(GroupRecommendService.activityFit(['인형뽑기·가챠'], '가정,생활 > 여가시설 > 방탈출카페', '이스케이프룸 합정점'), 0.65);
      // 다른 대분류는 그대로
      expect(GroupRecommendService.activityFit(['셀프사진관'], '여행 > 관광,명소 > 전망대', '서울스카이'), 0.3);
    });

    test('가는 길 안내 줄을 알아본다 (모임 코스가 바뀌면 이 줄만 다시 만든다). 못 찾았다는 줄도', () {
      expect(CourseApiService.isQuickStopNotice('카페 근처(걸어서 3분)에 셀프사진관(인생네컷 합정점)이 있어요. 10~20분이면 들렀다 갈 수 있어요'), isTrue);
      expect(CourseApiService.isQuickStopNotice('셀프사진관은 코스 가까이에서 찾지 못했어요'), isTrue);
      expect(CourseApiService.isQuickStopNotice('근처에 식사할 곳이 적어서 2곳으로 짰어요'), isFalse);
    });
  });

  group('6-2 모임에서 갈린 칸 조건', () {
    test('합친 조건에서 빠진 다른 사람의 조건 (코스에 있는 칸만, 한 번씩)', () {
      final people = [
        _answer('a', ['술집:조용한 바', '카페:넓은 자리']),
        _answer('b', ['술집:왁자지껄', '주차']),
        _answer('c', ['술집:왁자지껄', '카페:콘센트·카공']),
      ];
      final other = GroupRecommendService.otherConditions(people, ['식사', '술집'], ['술집:조용한 바']);
      expect(other, ['술집:왁자지껄']);
      final withCafe = GroupRecommendService.otherConditions(people, ['카페', '술집'], ['술집:조용한 바', '카페:넓은 자리']);
      expect(withCafe, ['술집:왁자지껄', '카페:콘센트·카공']);
    });
  });

  group('8 설문: 한강·큰 공원', () {
    test("예전 답 '큰 공원'은 '한강·큰 공원'으로 읽는다", () {
      expect(ActivityCatalog.resolve('큰 공원'), '한강·큰 공원');
      expect(ActivityCatalog.migrate(['큰 공원', '방탈출']), ['한강·큰 공원', '방탈출']);
      expect(ActivityCatalog.kind('큰 공원')?.label, '한강·큰 공원');
      expect(HanRiverParks.wantsParkWalk(['한강·큰 공원']), isTrue);
      expect(ActivityCatalog.wantsNature(['한강·큰 공원']), isTrue);
      expect(ActivityCatalog.isWalkChoice('큰 공원'), isTrue);
    });

    test('안내 문장에는 큰 공원이라고 쓴다', () {
      expect(ActivityCatalog.kind('한강·큰 공원')?.noun, '큰 공원');
    });
  });

  group('결정 B 모임: 한강공원은 앞 장소에서 가장 가까운 지점으로 잰다 (12/07 기기 G3)', () {
    // 망원역에서 가장 가까운 망원한강공원 지점은 (126.900028, 37.551725), 1,043m.
    // 카페 볼베르(망원역 동남쪽)에서 그 지점까지 1,054m라 장소 사이 기준(걸어서 20분 = 1,000m)을 넘었지만,
    // 볼베르에서 가장 가까운 지점 (126.907444, 37.546444)은 821m다.
    const station = (126.9105, 37.5561);
    const rule = (hopMeters: 1000, firstMeters: 700, meeting: station);
    final park = HanRiverParks.parkOf('망원한강공원')!;
    final hanRiver = GroupRecommendService.poolPlaceOf(
      '활동',
      HanRiverParks.placeOf(HanRiverParks.nearest(station, parks: [park])!),
      '평점 4.5(5298)',
      rank: 0,
    );
    const cafe = GroupPoolPlace(
      slot: '카페',
      placeId: 'bolver',
      name: '볼베르',
      categoryName: '음식점 > 카페 > 커피전문점',
      x: 126.911868,
      y: 37.552974,
      rank: 0,
      verified: '',
    );
    const street = GroupPoolPlace(
      slot: '활동',
      placeId: 'street',
      name: '망리단길',
      categoryName: '여행 > 관광,명소 > 테마거리',
      x: 126.905914,
      y: 37.553658,
      rank: 1,
      verified: '',
    );
    const tastes = {
      'a': MemberTaste(activities: ['산책·명소']),
      'b': MemberTaste(activities: ['한강·큰 공원']),
    };

    test('후보로 넣을 때의 지점(망원역 기준)이면 볼베르에서 기준을 넘는다', () {
      expect((hanRiver.x, hanRiver.y), (126.900028, 37.551725));
      expect(GroupConsensus.gapMeters(cafe, hanRiver), greaterThan(1000));
    });

    test('코스를 짤 때는 볼베르에서 가장 가까운 지점으로 옮겨서 한강공원 코스가 1등', () {
      final ranked = GroupConsensus.rankCourses(
        order: const ['카페', '활동'],
        options: {
          '카페': const [cafe],
          '활동': [hanRiver, street],
        },
        tastes: tastes,
        rule: rule,
      );
      final top = ranked.first.stops;
      expect(top.last.name, '망원한강공원');
      expect((top.last.x, top.last.y), (126.907444, 37.546444));
      expect(GroupConsensus.gapMeters(top.first, top.last), lessThan(1000));
      expect(top.last.placeId, hanRiver.placeId, reason: '같은 공원이다');
      expect(top.last.verified, hanRiver.verified);
      expect(ranked.first.satisfaction['b'], greaterThan(ranked.last.satisfaction['b']!));
    });

    test('한 칸 바꾸기 후보도 같은 지점으로', () {
      final options = GroupConsensus.rankOptions(
        userId: 'b',
        course: const [cafe, street],
        index: 1,
        options: [hanRiver],
        tastes: tastes,
        rule: rule,
      );
      expect(options.single.name, '망원한강공원');
      expect((options.single.x, options.single.y), (126.907444, 37.546444));
    });

    test('한강공원이 아니거나 탈것으로 가는 곳, 공원 안의 다른 장소는 그대로', () {
      expect(identical(GroupConsensus.atNearestPoint(street, (126.91, 37.55)), street), isTrue);
      final ride = GroupRecommendService.poolPlaceOf('활동', HanRiverParks.placeOf(HanRiverParks.nearest(station, parks: [park])!), '', ride: true);
      expect(GroupConsensus.atNearestPoint(ride, (126.911868, 37.552974)).x, ride.x);
      const gate = GroupPoolPlace(
        slot: '활동',
        placeId: 'gate',
        name: '망원한강공원 망원나들목',
        categoryName: '여행 > 공원',
        x: 126.9,
        y: 37.55,
        rank: 0,
        verified: '',
      );
      expect(GroupConsensus.atNearestPoint(gate, (126.911868, 37.552974)).x, gate.x);
      expect(HanRiverParks.parkOf('망원한강공원 망원나들목'), isNull);
      expect(HanRiverParks.parkOf('', id: '8126939')?.name, '망원한강공원');
    });
  });

  group('8 설문: 못 먹는 음식 정도 (알레르기)', () {
    test("'조금도 안 돼요'면 그 재료를 많이 쓰는 업종까지, 아니면 주메뉴인 곳만", () {
      // 밀가루: 분식·중식·디저트
      expect(CourseApiService.dietaryAllergyConflict('음식점 > 분식', ['밀가루']), '밀가루');
      expect(CourseApiService.dietaryAllergyConflict('음식점 > 중식 > 중국요리', ['밀가루']), '밀가루');
      expect(CourseApiService.dietaryAllergyConflict('음식점 > 한식 > 국밥', ['밀가루']), isNull);
      // 유제품: 디저트카페
      expect(CourseApiService.dietaryAllergyConflict('음식점 > 카페 > 디저트카페', ['유제품']), '유제품');
      // 갑각류: 해물 식당
      expect(CourseApiService.dietaryAllergyConflict('음식점 > 한식 > 해물,생선', ['갑각류']), '갑각류');
      // 주메뉴만 피하면(엄격한 목록이 비면) 그 업종은 빼지 않는다
      expect(CourseApiService.dietaryAllergyConflict('음식점 > 분식', const []), isNull);
    });

    test('내 취향에 저장하고 다시 읽는다 (예전 취향은 주메뉴만)', () {
      const prefs = UserPreferences(dietaryRestrictions: ['밀가루', '유제품'], dietaryStrict: true);
      final back = UserPreferences.fromMap(prefs.toMap());
      expect(back.dietaryStrict, isTrue);
      expect(UserPreferences.fromMap({'dietaryRestrictions': ['밀가루']}).dietaryStrict, isFalse);

      final data = CourseFlowData(mode: FlowMode.solo)..applyPreferences(prefs);
      expect(data.strictDietary, ['밀가루', '유제품']);
      expect(data.toPreferences().dietaryStrict, isTrue);
      final mainOnly = CourseFlowData(mode: FlowMode.solo)
        ..applyPreferences(const UserPreferences(dietaryRestrictions: ['밀가루']));
      expect(mainOnly.strictDietary, isEmpty);
      expect(mainOnly.dietaryStrict, isFalse);
    });

    test('모임: 알레르기인 사람이 있으면 그 업종을 고르지 않고, 그 사람의 만족도에서도 깎는다', () {
      final snack = _pool('식사', '동네분식', '음식점 > 분식');
      const strict = MemberTaste(foods: ['분식'], dietary: ['밀가루'], strictDietary: ['밀가루']);
      const mainOnly = MemberTaste(foods: ['분식'], dietary: ['밀가루']);
      expect(GroupConsensus.blockedReason(snack, {'a': strict}), '못 먹는 음식');
      expect(GroupConsensus.blockedReason(snack, {'a': mainOnly}), isNull);
      // 저장했다가 다시 읽어도 같다
      final back = GroupConsensus.tasteFromMap(GroupConsensus.tasteToMap(strict));
      expect(back.strictDietary, ['밀가루']);
      expect(GroupConsensus.tasteFromMap(const {'dietary': ['밀가루']}).strictDietary, isEmpty);
    });

    test('선택지는 둘이고 고른 음식 아래에 하나만 고른다', () {
      expect(OptionSets.dietaryLevels, [OptionSets.dietaryStrictLevel, OptionSets.dietaryMainOnlyLevel]);
    });
  });
}
