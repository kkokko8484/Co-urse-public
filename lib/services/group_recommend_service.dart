import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/activity_catalog.dart';
import '../data/dummy_data.dart';
import '../data/food_catalog.dart';
import '../data/han_river_parks.dart';
import '../data/survey_values.dart';
import '../models/group.dart';
import '../models/group_opinion.dart';
import '../models/models.dart';
import '../models/transport.dart';
import 'ai_course_service.dart';
import 'chain_store.dart';
import 'course_api_service.dart';
import 'group_consensus.dart';
import 'group_course_reasons.dart';
import 'group_request_merge.dart';
import 'group_request_pick.dart';
import 'member_alias.dart';
import 'ride_legs.dart';
import 'visit_service.dart' show VisitRules;
import 'kakao_hours_service.dart';
import 'kakao_local_service.dart';
import 'place_conditions.dart';
import 'place_info_service.dart';

/// 모임 후보 코스 만들기 (docs/specs/group_recommend.md 4번)
///
/// 원칙: AI가 기획하고 고르고 설명한다. 코드는 후보를 준비하고 거르는 안전장치를 맡는다.
/// 1. 조건(코드): 누구 하나라도 못 먹는 것·피할 요소 → 제외(합집합), 예산은 가장 낮은 사람 기준
/// 2. (AI ①) 모두의 설문·메모·주인공을 읽고 모임을 정리하고, 기준이 다른 코스 3개를 기획한다.
///    A 모두의 취향 / B 주인공(없으면 상황) 맞춤 / C 요즘 인기
/// 3. 코스마다(동시에) 코드가 거른 후보 중 AI ②가 1번 장소, AI ③이 나머지를 고른다. (CourseApiService.buildGroupCourse)
/// 4. (코드) 코스끼리 겹치는 장소는 다른 후보로 바꾸고, 만족도·도보 시간을 계산한다.
/// 5. (AI) 후보마다 제목·한 줄 소개·멤버별 이유
///
/// AI가 기획에 실패하면 예전 방식(음식 선호 점수로 모든 조합을 계산해 1등 + 성격이 다른 2·3등)으로 만든다.
class GroupRecommendService {
  final CourseApiService _api = CourseApiService();
  final GroupAiService _groupAi = GroupAiService();

  static const _restaurantsPerFood = 4;
  static const _maxCafes = 6;
  static const _maxActivities = 6;
  static const _maxBars = 6;

  /// [nicknames]: userId → 닉네임 (AI 설명에 사용)
  Future<List<GroupCandidate>> buildCandidates({
    required GroupSession session,
    required List<GroupSurveyAnswer> answers,
    Map<String, String> nicknames = const {},
  }) async {
    final location = session.meetingLocation;
    if (location == null) {
      throw Exception('만날 장소가 정해지지 않았어요.');
    }
    final (:flow, :order, :notice, :foodsOf, :tasteOf, :topFoods, :maxWalkMinutes, :walkPenalty, :walkAvoided, :excluded) =
        await _prepare(session, answers, nicknames: nicknames);
    final wantsMeal = order.contains('식사');
    final maxHopMeters = CourseApiService.hopMetersFor(maxWalkMinutes);

    // 3. (AI) 기준이 다른 코스 A·B·C. 실패하면 아래 점수 계산으로 만든다.
    final aiCandidates = await _buildWithAi(
      session: session,
      answers: answers,
      nicknames: nicknames,
      flow: flow,
      order: order,
      foodsOf: foodsOf,
      tasteOf: tasteOf,
      walkPenalty: walkPenalty,
      maxWalkMinutes: maxWalkMinutes,
      excluded: excluded,
    );
    if (aiCandidates != null) return [for (final c in aiCandidates) c.copyWith(notice: notice)];

    // ── 여기부터는 AI가 실패했을 때: 음식 선호 점수로 모든 조합 계산 ──
    // 후보 장소 검색
    final used = <String>{};

    // 칸마다 도착 시각 (그 시간에 여는지 확인)
    final slotTimes = _api.timeSlotsFor(flow, order);
    DateTime visitAt(String slot) => _api.visitTimeFor(flow, slotTimes[order.indexOf(slot)]);

    // 피할 것·이미 쓴 곳을 빼고, AI 추천과 같은 기준(폐업·그 시간 영업·평점·예산)으로 확인해서 [count]곳.
    // (예전에는 이 경로에서 Google 확인을 하지 않아 예산·영업시간이 빠졌다. 2026-11-24)
    Future<List<KakaoPlace>> pick(List<KakaoPlace> places, int count, String slot) async {
      final fresh = [
        for (final place in _api.excludeAvoided(places, flow))
          if (!excluded.contains(_placeKey(place)) && !used.contains(_placeKey(place))) place,
      ];
      // 2026-11-26: 식사·카페·술집은 체인(본죽·스타벅스 등)을 뺀다. 체인밖에 없으면 칸이 비지 않게 그대로 쓴다.
      // 2026-12-02: 매장 수를 모르는 브랜드는 먼저 센다 (매장이 몇 곳뿐이면 체인이 아니다).
      // 누가 직접 적은 음식(예: 낙곱새)을 하는 곳이 체인뿐이면 그 체인은 남긴다 (그 음식이 빠지지 않게).
      // 2026-12-03: 카페 종류가 프랜차이즈면 카페 칸은 체인을 찾는다 (searchCafes가 이미 체인만 남겼다).
      // 2026-12-08부터 카페 종류는 모두의 답을 합친 것 ([cafeKindFor])
      final avoidChains = CourseApiService.avoidsChains(slot, flow.cafeKind);
      if (avoidChains) await ChainStore.prepare(fresh);
      final typed = [
        for (final f in topFoods)
          if (slot == '식사' && !FoodCatalog.isKnown(f)) f,
      ];
      bool onlyChainsServe(String food) => !fresh.any(
            (q) => CourseApiService.matchesFood(q, food) && !CourseApiService.isChainPlace(q),
          );
      final local = [
        for (final p in fresh)
          if (!avoidChains ||
              !CourseApiService.isChainPlace(p) ||
              typed.any((f) => CourseApiService.matchesFood(p, f) && onlyChainsServe(f)))
            p,
      ];
      final pool = local.isNotEmpty ? local : fresh;
      final checked = await _api.verifyPlaces(pool.take(count + 1).toList(), flow, visitAt: visitAt(slot), slot: slot);
      final picked = checked.take(count).toList();
      used.addAll(picked.map(_placeKey));
      return picked;
    }

    // 1번(식당)은 만나는 곳 기준 20분(1km) 안에서, 없으면 30분 → 40분까지 넓힌다.
    // (docs/specs/course_distance_rules.md 8번)
    final restaurants = <(KakaoPlace?, String?)>[];
    for (final radius in wantsMeal ? (walkAvoided ? const [500, 1000] : const [1000, 1500, 2000]) : const <int>[]) {
      // 식사 칸은 음식점만 (술집은 술집 칸에서)
      bool meal(KakaoPlace p) => CourseApiService.fitsSlot(p, '식사');
      if (topFoods.isEmpty) {
        final places =
            await _api.searchPlaces(const ['맛집', '음식점'], location, radius: radius);
        restaurants.addAll((await pick(places.where(meal).toList(), 8, '식사')).map((p) => (p, null)));
      } else {
        for (final food in topFoods) {
          final places =
              await _api.searchPlaces(CourseApiService.foodSearchTerms(food), location, radius: radius);
          restaurants.addAll(
            (await pick(places.where(meal).toList(), _restaurantsPerFood, '식사')).map((p) => (p, food)),
          );
        }
      }
      if (restaurants.length >= 3) break;
    }

    if (wantsMeal && restaurants.isEmpty) {
      throw const NoCandidatesException();
    }
    // 식사 칸이 없으면 식당 없이 조합한다.
    if (!wantsMeal) restaurants.add((null, null));

    // 칸마다 기본 검색어 (카페는 모두의 답을 합친 종류, 술집은 자리 조건에 맞춰)로 찾는다.
    // 카페·술집은 그 칸에 맞는 곳만 (활동은 북카페처럼 카페 업종인 곳도 있어서 예전처럼 거르지 않는다)
    Future<List<KakaoPlace>> slotPlaces(String slot, int count) async {
      if (!order.contains(slot)) return const [];
      if (slot == '활동') return pick(await _api.searchActivities(flow, location), count, slot);
      // 카페는 모두의 답을 합친 카페 종류(동네 카페·프랜차이즈)까지 맞춰 찾는다
      final places = slot == '카페'
          ? await _api.searchCafes(flow, location)
          : await _api.searchPlaces(_api.defaultQueries(slot, flow), location);
      return pick(places.where((p) => CourseApiService.fitsSlot(p, slot)).toList(), count, slot);
    }

    final cafes = await slotPlaces('카페', _maxCafes);
    final activities = await slotPlaces('활동', _maxActivities);
    final bars = await slotPlaces('술집', _maxBars);
    if (!wantsMeal && cafes.isEmpty && activities.isEmpty && bars.isEmpty) {
      throw const NoCandidatesException();
    }

    // 4. 모든 조합 점수 계산 (칸은 최대 3개라 네 칸 중 하나는 늘 비어 있다)
    final scored = <_ScoredCourse>[];
    final cafeOptions = cafes.isEmpty ? <KakaoPlace?>[null] : cafes;
    final activityOptions = activities.isEmpty ? <KakaoPlace?>[null] : activities;
    final barOptions = bars.isEmpty ? <KakaoPlace?>[null] : bars;

    for (final (restaurant, food) in restaurants) {
      for (final cafe in cafeOptions) {
        for (final activity in activityOptions) {
          for (final bar in barOptions) {
            final picks = (restaurant: restaurant, cafe: cafe, activity: activity, bar: bar);
            final route = _route(order, picks);
            if (route.isEmpty) continue;
            final walkMinutes = _walkMinutes(route);
            // 만족도는 코스 전체(식사·카페·활동·술집)로 본다. 이 경로는 Google 정보가 없어 가격은 모른다.
            final stops = [
              for (final slot in order)
                if (_placeIn(slot, picks) case final place?)
                  (slot: slot, category: place.categoryName, name: place.name, price: null, busy: false, verified: ''),
            ];
            final satisfaction = {
              for (final answer in answers)
                answer.userId: memberSatisfaction(tasteOf(answer), stops, walkMinutes: walkMinutes),
            };
            final values = satisfaction.values;
            final average = values.reduce((a, b) => a + b) / values.length;
            final minimum = values.reduce(min);
            final score = average + minimum - walkMinutes / 60 * walkPenalty;

            scored.add(_ScoredCourse(
              restaurant: restaurant,
              food: food,
              cafe: cafe,
              activity: activity,
              bar: bar,
              satisfaction: satisfaction,
              score: score,
              walkMinutes: walkMinutes,
            ));
          }
        }
      }
    }

    // 장소 사이가 걷는 시간 기준(방장이 정한 값, 걷기 싫으면 10분)을 넘는 조합은 먼저 뺀다.
    // 남는 조합이 없으면 (가게가 아주 적은 동네) 빼지 않고 점수로만 고른다.
    bool walkable(_ScoredCourse c) {
      final route = _route(order, c.picks);
      for (var i = 1; i < route.length; i++) {
        if (_distanceMeters(route[i - 1], route[i]) > maxHopMeters) return false;
      }
      return true;
    }

    final walkableCourses = scored.where(walkable).toList();
    if (walkableCourses.isNotEmpty) {
      scored
        ..clear()
        ..addAll(walkableCourses);
    }

    scored.sort((a, b) => b.score.compareTo(a.score));

    // 5. 1등 + 성격이 다른 2·3등
    final chosen = <_ScoredCourse>[];
    bool differentFrom(_ScoredCourse c, {required bool needOtherFood}) =>
        chosen.every((x) =>
            _placeKey(_firstOf(x, order)) != _placeKey(_firstOf(c, order)) &&
            (!needOtherFood || x.food != c.food));

    for (final needOtherFood in [true, false]) {
      for (final course in scored) {
        if (chosen.length >= 3) break;
        if (chosen.isEmpty ||
            differentFrom(course, needOtherFood: needOtherFood)) {
          chosen.add(course);
        }
      }
    }

    const ids = ['A', 'B', 'C'];

    final candidates = [
      for (var i = 0; i < chosen.length; i++)
        _toCandidate(ids[i], chosen[i], order, flow, location, isBest: i == 0, maxWalkMinutes: maxWalkMinutes),
    ];

    // 6. (AI) 후보 제목·한 줄 소개·멤버별 이유. 실패하면 기본 제목 그대로.
    final texts = await _explain(candidates, answers, nicknames, foodsOf, session.honoreeId, flow: flow);
    final tastes = [for (final a in answers) tasteOf(a)];

    return [
      for (var i = 0; i < candidates.length; i++)
        candidates[i].copyWith(
          title: (texts[candidates[i].id]?.title ?? '').isEmpty ? null : texts[candidates[i].id]!.title,
          summary: texts[candidates[i].id]?.summary,
          reasons: texts[candidates[i].id]?.reasons,
          stops: withPlaceLines(candidates[i].stops, texts[candidates[i].id]),
          notice: notice,
          // 누군가의 피할 것·못 먹는 음식과 부딪히는 곳 (G4·G5). 이 경로는 블로그 정보가 없어 웨이팅은 모른다.
          cautions: cautionsFor(
            [
              for (final slot in order)
                if (_placeIn(slot, chosen[i].picks) case final place?) (slot, place, ''),
            ],
            tastes,
          ),
        ),
    ];
  }

  // ── 2026-12-03 최종 방식: 처음부터 코스 1개 + 의견 한 번 (reports/모임 코스 짜기 최종 방식 2026-12-03.md) ──

  /// 처음 코스 1개 (최종 방식 ①~③). 기준이 다른 코스 A·B·C를 짜서 투표하던 [buildCandidates] 대신 쓴다.
  /// 1. (AI) 모두의 설문·메모를 읽고 칸마다 모두의 취향을 덮는 검색어 ([GroupAiService.planQueries]. 실패하면 칸 기본 검색어)
  /// 2. 칸마다 만나는 곳 둘레에서 한 번에 모아 Google·블로그로 확인 ([CourseApiService.groupSlotPool], 칸끼리 동시에)
  /// 3. 모든 조합 중 이동 규칙을 지키는 것을 공평 순서로 줄 세우고([GroupConsensus.rankCourses]),
  ///    앞에서부터 실제 길(TMAP)로 확인해서 처음 통과한 코스
  /// 4. (AI) 제목·한 줄 소개·사람마다 '너를 위해 넣은 곳'
  /// 의견 받기에 쓸 계산 재료([GroupConsensusState]: 칸마다 후보·취향·이동 규칙)를 함께 돌려준다.
  ///
  /// [pastCourses]: 내가 참여했던 다른 모임 중 확정된 곳의 사람별 만족도 (GroupService가 장소를 찾는 동안 같이 읽는다).
  /// 같은 사람들끼리의 지난 모임에서 '조금 아쉬워요'였던 사람을 이번에 먼저 챙기는 데 쓴다 ([pastLowOf]).
  Future<GroupDraft> buildDraft({
    required GroupSession session,
    required List<GroupSurveyAnswer> answers,
    Map<String, String> nicknames = const {},
    Future<List<Map<String, double>>>? pastCourses,
  }) async {
    final location = session.meetingLocation;
    if (location == null) {
      throw Exception('만날 장소가 정해지지 않았어요.');
    }
    final prepared = await _prepare(session, answers, everyonesTop: true, nicknames: nicknames);
    final flow = prepared.flow;
    final order = prepared.order;
    // 탐색 '이 장소로 코스 짜기'로 고른 가게 (2026-12-10): 1번에 꼭 넣고, 나머지 칸은 그 가게 근처에서 찾는다.
    // 만나는 곳은 방장이 따로 정한다 (가게까지는 만나는 곳 화면의 가는 길 카드처럼 간다)
    final pinned = pinnedPlaceOf(session.startPlace);
    final searchCenter = pinned == null
        ? location
        : SelectedLocation(
            displayName: pinned.name,
            address: pinned.roadAddressName.isNotEmpty ? pinned.roadAddressName : pinned.addressName,
            x: pinned.x,
            y: pinned.y,
          );
    final maxWalkMinutes = prepared.maxWalkMinutes;
    final maxHop = CourseApiService.hopMetersFor(maxWalkMinutes);
    final honoree = session.honoreeId;
    final tastes = {for (final a in answers) a.userId: prepared.tasteOf(a)};

    // 1. (AI) 칸마다 검색어. 참여자는 이름 대신 번호로 (2026-12-09 개인정보, [MemberAlias])
    final alias = MemberAlias([for (final a in answers) a.userId], nicknames);
    final plan = await _groupAi.planQueries(
      members: [for (final a in answers) memberLine(a, prepared.foodsOf, alias, honoree)],
      meeting: '${_meetingLine(session, answers.length, alias)}${_weatherSuffix(flow)}',
      slots: order,
      // 모두의 답을 합친 카페 종류 ([cafeKindFor]. 모임 문서에는 이 후보를 쓸 때 남긴다)
      cafeKind: flow.cafeKind,
      // 모두의 자리 조건 중 업종으로 맞추는 것(조용한 바·왁자지껄 등)은 검색어로, 후기로 보는 것은 검색어에 넣지 않게
      extraRules: AiCourseService.conditionQueryRule(flow.conditions, order),
    );
    final planned = plan?.courses.firstOrNull;
    if (plan != null) debugPrint('[모임 기획] ${plan.summary} | ${planned?.concept} ${planned?.queries}');

    // 2. 칸마다 후보 (칸끼리 동시에). 만나는 곳에서 장소 사이 기준 반경부터 찾고, 확인된 곳이 3곳이 안 되면 넓힌다.
    final firstRadii = CourseApiService.firstRadiiFor(maxWalkMinutes);
    final radii = [for (final r in firstRadii) if (r >= maxHop) r];
    final times = _api.timeSlotsFor(flow, order);
    final aiPlan = planned == null ? null : AiCoursePlan(slots: order, queries: planned.queries, concept: planned.concept);
    // 탈것(대중교통·택시·자차)을 골랐으면 마지막 칸은 '어디까지' 동네에서도 모아 둔다 (근처 칸 후보와 동시에, 2026-12-05).
    // 근처로 짠 코스보다 모두에게 확실히 나을 때만 마지막 칸을 그곳으로 바꾼다 (아래 3-1).
    Future<List<(KakaoPlace, String)>>? farSearch;
    // 고른 가게까지 이미 탈것으로 가면 먼 곳은 찾지 않는다 (탈것은 한 코스에 한 번, 혼자 코스와 같다)
    if (session.transportMode.usesRide && order.length >= 2 && !RideLegs.awayIsRide(flow)) {
      final search = _api.groupFarPool(order.last, aiPlan, flow, meeting: location, time: times.last, used: prepared.excluded);
      // 쓰기 전에 실패해도 '처리 안 된 오류'로 남지 않게 한다 (쓸 때는 그대로 오류를 받는다)
      search.ignore();
      farSearch = search;
    }
    final found = await Future.wait([
      for (var i = 0; i < order.length; i++)
        _api.groupSlotPool(
          order[i],
          aiPlan,
          flow,
          center: searchCenter,
          radii: radii.isEmpty ? firstRadii : radii,
          time: times[i],
          used: prepared.excluded,
        ),
    ]);
    final found0 = <String, List<GroupPoolPlace>>{};
    final failed = <String>{};
    for (var i = 0; i < order.length; i++) {
      if (found[i].failed) failed.add(order[i]);
      final list = <GroupPoolPlace>[];
      for (final (place, verified) in found[i].places) {
        if (list.any((p) => p.placeId == _placeKey(place))) continue;
        list.add(poolPlaceOf(order[i], place, verified, rank: list.length));
      }
      found0[order[i]] = list;
    }
    // 꼭 지킬 조건(못 먹는 음식·술자리·싫은 음식·예산)에 걸리는 곳은 고르지 않는다 (2026-12-03 새 규칙 ④).
    // 검색에서 이미 거르지만, 예산은 칸에 맞는 곳이 없을 때 넘는 곳을 다시 넣으므로 칸마다 한 번 더 본다.
    var pool = GroupConsensus.cleanPool(found0, tastes);
    if (!answers.any((a) => a.preferences.budget == OptionSets.budgets.last)) {
      pool = {for (final e in pool.entries) e.key: withoutVeryExpensive(e.value)};
    }
    // 고른 가게는 1번 칸의 유일한 후보 (거르기에 걸려도 사용자가 직접 고른 곳이라 넣는다)
    if (pinned != null) {
      pool = {...pool, order.first: [poolPlaceOf(order.first, pinned, pinnedVerified, rank: 0)]};
    }
    if (pool.values.every((places) => places.isEmpty)) {
      if (failed.isNotEmpty) throw Exception('연결이 불안정해서 장소를 찾지 못했어요. 잠시 뒤 다시 해 주세요.');
      throw const NoCandidatesException();
    }

    // 3. 코스 1개: 공평 순서로 줄 세운 조합을 앞에서부터 실제 길로 확인한다.
    // 1번은 만나는 곳에서 가까운 반경(13분)부터, 그 안에 후보가 3곳이 안 되면 넓힌다 (docs/specs/course_distance_rules.md 1번)
    // 그 반경의 첫 코스보다 고른 걷는 시간 안까지 넓힌 반경의 첫 코스가 확실히 나으면 넓힌다 ([GroupConsensus.rankWithFirstRadius])
    final meeting = CourseApiService.coordinateOf(searchCenter.x, searchCenter.y);
    // 같은 사람들이 다시 모이면 지난번에 '조금 아쉬워요'였던 사람을 이번에 먼저 챙긴다 (2026-12-08, [GroupConsensus.leftOutCost]).
    // 공평 순서 1~4가 같은 코스끼리만 가르므로 만족도는 깎지 않는다. 기록을 못 읽으면 챙기지 않고 그대로 짠다.
    final pastLow = await pastLowOf(pastCourses, tastes.keys.toSet());
    final first = GroupConsensus.rankWithFirstRadius(
      order: order,
      options: pool,
      tastes: tastes,
      honoreeId: honoree,
      hopMeters: maxHop,
      meeting: meeting,
      firstRadii: firstRadii,
      pastLow: pastLow,
    );
    // 챙기지 않았다면 고를 코스 (챙겨서 처음 코스가 바뀌었으면 한 줄로 알린다, [rotationNotice])
    final plainFirst = pastLow.isEmpty
        ? null
        : GroupConsensus.rankWithFirstRadius(
            order: order,
            options: pool,
            tastes: tastes,
            honoreeId: honoree,
            hopMeters: maxHop,
            meeting: meeting,
            firstRadii: firstRadii,
          ).ranked.firstOrNull;
    final TravelRule rule = first.rule;
    final ranked = first.ranked;
    if (ranked.isEmpty) throw const NoCandidatesException();
    var chosen = await _firstRealWalk(ranked, rule: rule, maxWalkMinutes: maxWalkMinutes);
    var walkCaution = '';
    if (chosen == null) {
      // 앞 코스들이 실제 길로는 기준을 넘으면 직선 기준을 70%로 좁혀 다시 줄 세운다 (그래도 없으면 칸을 줄인다)
      final tight = GroupConsensus.rankCourses(
        order: order,
        options: pool,
        tastes: tastes,
        honoreeId: honoree,
        rule: (hopMeters: (maxHop * 0.7).round(), firstMeters: rule.firstMeters, meeting: meeting),
        limit: 3,
        pastLow: pastLow,
      );
      chosen = await _firstRealWalk(tight, rule: rule, maxWalkMinutes: maxWalkMinutes, tries: 3);
      if (chosen == null) {
        chosen = ranked.first;
        walkCaution = '걸어서 $maxWalkMinutes분보다 오래 걸리는 구간이 있어요. 가기 전에 길을 확인해 주세요';
      }
    }

    // 3-0. 여럿이 함께 고른 음식·활동이 코스에 없으면, 고른 코스의 옆 장소 둘레에서 그것을 한 번 더 찾아 다시 줄 세운다
    // (2026-12-08 시연 시나리오 점검 P07: 세 명 모두 한식인데 만나는 곳 둘레 한정식 두 곳이 활동(창덕궁)과 멀어서 초밥집이 됐다)
    final retried = await _sharedRetry(
      session: session,
      flow: flow,
      order: order,
      pool: pool,
      chosen: chosen,
      tastes: tastes,
      rule: rule,
      maxWalkMinutes: maxWalkMinutes,
      times: times,
      excluded: prepared.excluded,
      pastLow: pastLow,
    );
    if (retried != null) {
      pool = retried.pool;
      chosen = retried.chosen;
      walkCaution = '';
    }

    // 3-1. 탈것: 마지막 칸을 먼 곳으로 바꾼 코스가 공평 순서로 확실히 나으면 그 코스로 ([GroupConsensus.farIsClearlyBetter]).
    // 바꾸면 마지막 칸의 바꿀 곳(예비 장소)은 근처 후보 + 고른 먼 곳 하나 (다른 먼 곳은 보여 주지 않는다).
    // 직접 고른 가게 하나뿐인 코스는 마지막 칸이 그 가게라 바꾸지 않는다 (2026-12-10 점검)
    if (farSearch != null && !(pinned != null && order.length == 1)) {
      var farFound = const <(KakaoPlace, String)>[];
      try {
        farFound = await farSearch;
      } catch (e) {
        debugPrint('[모임 코스] 먼 곳 후보 찾기 실패: $e');
      }
      final far = await _farDraft(
        session: session,
        flow: flow,
        order: order,
        pool: pool,
        near: chosen,
        farFound: farFound,
        tastes: tastes,
        rule: rule,
        maxWalkMinutes: maxWalkMinutes,
        pastLow: pastLow,
      );
      if (far != null) {
        chosen = far;
        final last = far.stops.last;
        pool = {
          ...pool,
          last.slot: [...?pool[last.slot], last],
        };
        walkCaution = '';
      }
    }

    // 3-2. 한강공원 (2026-12-05 사용자 결정): 활동이 공원·광장 같은 곳이면 고른 거리 안의 한강공원으로 ([_withHanRiver]).
    // 바꾼 한강공원은 활동 칸 후보 맨 앞에 넣는다 (예비 장소·의견 합치기가 같은 후보를 본다)
    final withHan = await _withHanRiver(
      session: session,
      flow: flow,
      course: chosen,
      tastes: tastes,
      rule: rule,
      maxWalkMinutes: maxWalkMinutes,
    );
    if (withHan != null) {
      chosen = withHan;
      final han = withHan.stops.firstWhere((p) => p.slot == '활동');
      pool = {
        ...pool,
        '활동': [han, ...?pool['활동']?.where((p) => !GroupConsensus.samePlace(p, han))],
      };
    }

    final course = chosen.stops;
    final slots = [for (final p in course) p.slot];
    // 탈것 구간이 있으면 그 장소는 타고 가는 시간만큼 늦게 시작한다 ([RideLegs])
    final courseTimes = RideLegs.withRides(
      mode: session.transportMode,
      walkLimit: session.walkLimit,
      coords: [for (final p in course) p.hasCoord ? (p.x, p.y) : null],
      times: _api.timeSlotsFor(flow, slots),
      date: session.date,
      // 고른 가게까지 이미 탈것으로 가면 장소 사이는 걷는다 (탈것은 한 코스에 한 번, 2026-12-10)
      startRide: RideLegs.awayIsRide(flow),
    );
    final allFoods = {for (final a in answers) ...prepared.foodsOf(a)};
    final places = [for (final p in course) kakaoOf(p)];
    final walkMinutes = GroupConsensus.walkMinutesOf(course);
    final values = chosen.satisfaction.values;
    final missing = [for (final s in order) if (!slots.contains(s)) s];
    // 2026-12-07 (바뀐 설문 반영 확인 G1): '잠깐' 하위(셀프사진관 등)를 고른 사람이 있으면 혼자 코스처럼
    // 코스 장소 가까이 있는 곳을 한 줄로 알린다 (빠진 칸 안내 아래, 덤이라 코스는 그대로)
    final quickStops = await _api.quickStopNotices(
      {for (final t in tastes.values) ...t.activities},
      [for (var i = 0; i < course.length; i++) (course[i].slot, places[i])],
    );
    // 사람마다 '내 취향 반영' 표시 (2026-12-03 새 규칙 ⑤)
    final marks = GroupConsensus.marksFor(course, tastes);
    final candidate = GroupCandidate(
      id: 'A',
      title: '모두의 취향을 맞춘 ${slots.join('·')} 코스',
      stops: [
        for (var i = 0; i < course.length; i++)
          _groupStop(
            places[i],
            course[i].slot,
            courseTimes[i],
            food: course[i].slot == '식사' ? _foodOf(places[i], allFoods) : null,
            verified: course[i].verified,
          ).withTasteMarks(marks[i]),
      ],
      satisfaction: chosen.satisfaction,
      score: values.isEmpty
          ? 0
          : values.reduce((a, b) => a + b) / values.length +
              values.reduce(min) -
              walkMinutes / 60 * prepared.walkPenalty,
      walkMinutes: walkMinutes,
      criterion: criterionAll,
      aiGenerated: plan != null,
      notice: prepared.notice,
      // 날씨(비·눈 등이면 활동은 실내로, 2026-12-07), 걸어서 갈 만한 곳이 없거나 다 닫아서 빠진 칸, 그 아래 '잠깐' 들를 곳
      slotNote: [
        CourseApiService.weatherNotice(
              flow,
              [for (var i = 0; i < course.length; i++) if (course[i].slot == '활동') places[i]].firstOrNull,
            ) ??
            '',
        // 만나는 곳에서 고른 가게까지 가는 시간을 비웠으면 알린다 (2026-12-10)
        if (RideLegs.awayLead(flow) case final lead when lead > 0 && flow.startPlace != null)
          RideLegs.awayIsRide(flow) && course.length > 1
              ? CourseApiService.awayStartNotice(flow, flow.startPlace!.name, [for (final p in course.skip(1)) p.slot])
              : '만나는 곳에서 ${flow.startPlace!.name}까지 걸어서 가는 $lead분을 비우고 시작해요',
        // 연결 실패·밤늦게 닫음·근처에 없음을 따로 알린다 (2026-12-10 점검: 혼자 코스와 같게)
        ...() {
          DateTime visitOf(String s) => _api.visitTimeFor(flow, times[max(0, order.indexOf(s))]);
          final failedOnes = [for (final s in missing) if (failed.contains(s)) s];
          final kept = [for (final s in missing) if (!failed.contains(s)) s];
          final late = [for (final s in kept) if (CourseApiService.isLateHour(visitOf(s))) s];
          return [
            CourseApiService.missingSlotsNotice(failedOnes, maxWalkMinutes, searchFailed: true),
            CourseApiService.missingSlotsNotice([for (final s in kept) if (!late.contains(s)) s], maxWalkMinutes),
            CourseApiService.missingSlotsNotice(late, maxWalkMinutes, lateAt: late.isEmpty ? null : visitOf(late.first)),
          ];
        }(),
        unmatchedActivityNotice(course, tastes, options: pool['활동'] ?? const []),
        rotationNotice(chosen, plainFirst, pastLow, honoreeId: honoree),
        ...quickStops,
      ].where((s) => s.isNotEmpty).join('\n'),
      cautions: [
        // 누군가의 피할 것·못 먹는 음식과 부딪히는 곳 (G4·G5)
        ...cautionsFor(
          [for (var i = 0; i < course.length; i++) (course[i].slot, places[i], course[i].verified)],
          tastes.values.toList(),
        ),
        // 빠진 칸 때문에 시간이 다시 나뉘었으면 바뀐 시간에도 여는지
        if (missing.isNotEmpty)
          ...await _closedAfterShift(
            flow,
            [
              for (var i = 0; i < course.length; i++)
                GroupBuiltStop(slot: course[i].slot, place: places[i], reason: '', verified: course[i].verified),
            ],
            courseTimes,
          ),
        if (walkCaution.isNotEmpty) walkCaution,
      ],
    );

    // 4. (AI) 제목·한 줄 소개·사람마다 이유 (무엇이 맞고 아쉬운지 함께 넘긴다, G2)
    final stopsForFit = [for (final p in course) GroupConsensus.stopOf(p)];
    final texts = await _explain(
      [candidate],
      answers,
      nicknames,
      prepared.foodsOf,
      honoree,
      fitDetails: {
        'A': {for (final e in tastes.entries) e.key: fitDetail(e.value, stopsForFit)},
      },
      flow: flow,
      activityOptions: pool['활동'] ?? const [],
    );
    final text = texts['A'];
    return GroupDraft(
      candidate: candidate.copyWith(
        title: (text?.title ?? '').isNotEmpty ? text!.title : null,
        summary: text?.summary,
        reasons: text?.reasons,
        stops: withPlaceLines(candidate.stops, text),
      ),
      state: GroupConsensusState(
        round: session.round + 1,
        order: order,
        pool: pool,
        draft: course,
        tastes: tastes,
        rule: rule,
        maxWalkMinutes: maxWalkMinutes,
        budget: flow.budget,
      ),
    );
  }

  /// 의견 받기의 '말로 바꾸기' (2026-12-03 새 규칙 ⑥): [words](예: "디저트가 맛있는 카페", "가격이 저렴한 한식집")를
  /// (AI) 검색어로만 바꾸고, 처음 코스의 [slot] 자리(앞 장소 둘레, 다음 장소까지 걸어갈 거리)에서 처음 코스와 같은 기준으로
  /// 찾아 확인한 곳 중 꼭 지킬 조건에 걸리지 않는 곳을 [userId]에게 맞는 순으로 [count]곳. AI는 장소를 만들거나 고르지 않는다.
  /// 다른 친구에게 덜 맞는 곳도 빼지 않는다 (반영할지는 마감에 모두의 만족도로 정한다). 못 찾으면 places가 비고 note에 이유.
  Future<({List<GroupPoolPlace> places, String note})> findByWords({
    required GroupSession session,
    required GroupConsensusState state,
    required String userId,
    required String slot,
    required String words,
    int count = 3,
  }) async {
    const none = <GroupPoolPlace>[];
    final course = state.draft;
    final k = course.indexWhere((p) => p.slot == slot);
    if (k < 0) return (places: none, note: '코스에 없는 칸이에요');
    final flow = flowFor(session, state);

    // (AI) 말 → 검색어. 실패하면 짧은 말은 그대로 검색어로 쓴다.
    final plan = await AiCourseService().chatEdit(
      flow,
      [for (var i = 0; i < course.length; i++) '${i + 1}. ${course[i].slot} ${course[i].name}'].join(' / '),
      '${course[k].slot} 칸을 바꾸고 싶어: $words',
    );
    final action = plan?.actions.where((a) => a.slot == slot && a.type == 'replace').firstOrNull;
    final typed = words.trim();
    final queries = action != null && action.queries.isNotEmpty
        ? action.queries
        : (typed.isNotEmpty && typed.length <= 10 ? [typed] : const <String>[]);
    if (queries.isEmpty) {
      return (places: none, note: '어떤 곳을 원하는지 짧게 말해 주세요. 예: "파스타", "조용한 카페"');
    }

    final found = await _searchAround(state, k, flow, queries);
    if (found.places.isEmpty) {
      return (
        places: none,
        note: found.failed
            ? '연결이 불안정해서 찾지 못했어요. 잠시 뒤 다시 해 주세요'
            : found.note.isNotEmpty
                ? found.note
                : '걸어서 갈 수 있는 거리 안에서 ${queries.first}${_objectParticle(queries.first)} 찾지 못했어요',
      );
    }
    final ordered = GroupConsensus.rankOptions(
      userId: userId,
      course: course,
      index: k,
      options: found.places,
      tastes: state.tastes,
      rule: state.rule,
    );
    if (ordered.isEmpty) {
      return (places: none, note: '찾은 곳은 앞뒤 장소와 멀거나, 모두가 지키기로 한 조건(못 먹는 음식·예산 등)에 걸려요');
    }
    return (places: ordered.take(count).toList(), note: '');
  }

  /// 요청 하나에 미리 찾아 둘 후보 수
  static const requestPoolSize = 5;

  /// 요청 창의 칸마다 시간: 코스 카드에 보이는 시간(없으면 칸 순서로 나눈 시간), 그 칸 도착 시각, 칸 길이(분).
  /// 활동 칩 중 그 시각에 대부분 닫는 것을 흐리게 하고, 하위마다 머무는 시간을 칸 길이와 견주게 한다 (2026-12-08 B안).
  Map<String, ({String range, DateTime at, int minutes})> slotTimes(GroupSession session, GroupConsensusState state) {
    final flow = flowFor(session, state);
    final course = state.draft;
    final stops = session.candidates.firstOrNull?.stops ?? const <GroupStop>[];
    final planned = _api.timeSlotsFor(flow, [for (final p in course) p.slot]);
    final out = <String, ({String range, DateTime at, int minutes})>{};
    for (var i = 0; i < course.length; i++) {
      final slot = course[i].slot;
      final shown = stops.where((s) => s.category == slot).firstOrNull?.timeRange ?? '';
      final range = shown.isNotEmpty ? shown : (i < planned.length ? planned[i] : '');
      if (range.isEmpty) continue;
      out[slot] = (range: range, at: _api.visitTimeOf(flow, range), minutes: CourseApiService.stayMinutesOf(range));
    }
    return out;
  }

  /// 'AI에게 수정 요청하기'에서 칩으로 고른 요청 하나 받기 (2026-12-08 B안. 전에는 한 마디를 AI가 검색어로 바꿔서
  /// 파스타를 바랐는데 돈가스집이, 쇼핑을 바랐는데 20~40분짜리 소품샵 한 곳이 후보가 됐다). 장소는 보여 주지 않고 요청만 기억한다.
  /// 1. 고른 값의 검색어로 그 칸 자리(앞 장소 둘레, 다음 장소까지 걸어갈 거리)에서 처음 코스와 같은 기준으로 찾는다.
  ///    활동은 그 칸 시각에 대부분 닫는 검색어를 뺀다 (엔진과 같은 규칙: 밤 20시부터 소품샵·팝업·백화점은 찾지 않는다).
  /// 2. 찾은 곳 중 고른 것에 맞는 곳만([RequestPick.matches]) 걸어갈 수 있고 꼭 지킬 조건에 걸리지 않는 순으로
  ///    [requestPoolSize]곳까지 후보로 둔다 (다른 친구에게 덜 맞는 곳도 빼지 않는다. 반영할지는 마감에 정한다).
  /// 3. 맞는 곳이 없으면 저장하지 않고 바로 알린다. 답 한 줄은 코드가 정한 틀로 ([RequestReplies]).
  /// [text]: 말로 했으면 그 말 (본인 화면에만 보인다). [existing]: 이미 낸 내 요청 (같은 칸이면 새 것으로 바꾸고,
  /// 다른 칸까지 [GroupRequest.maxPerMember]개를 넘으면 받지 않는다).
  Future<RequestTaken> takePick({
    required GroupSession session,
    required GroupConsensusState state,
    required String userId,
    required RequestPick pick,
    String text = '',
    List<GroupRequest> existing = const [],
  }) async {
    const none = <GroupRequest>[];
    final course = state.draft;
    final k = course.indexWhere((p) => p.slot == pick.slot);
    if (k < 0) return (added: none, reply: RequestReplies.noSlot);
    if (!existing.any((r) => r.slot == pick.slot) && existing.length >= GroupRequest.maxPerMember) {
      return (added: none, reply: RequestReplies.tooMany);
    }
    final flow = flowFor(session, state);
    final at = slotTimes(session, state)[pick.slot]?.at;
    final queries = pick.anyOther ? _api.defaultQueries(pick.slot, flow) : pick.queries(at: at);
    if (queries.isEmpty) {
      final closed = at != null && RequestPick.closedAt(pick.slot, pick.value, at);
      return (added: none, reply: closed ? RequestReplies.closed(pick, at) : RequestReplies.notFound(pick));
    }
    // 고른 것에 맞는 곳만 확인하고, 칩은 종류를 고른 것이라 처음 코스처럼 체인을 피한다 (2026-12-08 시연 P01: 디저트 맛집 → 설빙)
    final found = await _searchAround(state, k, flow, queries,
        keep: (p) => pick.matches(p.categoryName, p.name), chainRule: true);
    final ordered = GroupConsensus.rankOptions(
      userId: userId,
      course: course,
      index: k,
      options: [for (final p in found.places) if (pick.matches(p.categoryName, p.name)) p],
      tastes: state.tastes,
      rule: state.rule,
    ).take(requestPoolSize).toList();
    if (ordered.isEmpty) {
      return (added: none, reply: found.failed ? RequestReplies.failed : RequestReplies.notFound(pick));
    }
    return (
      added: [
        GroupRequest(
          id: newRequestId(),
          round: state.round,
          slot: pick.slot,
          text: text.trim(),
          summary: '${pick.slot}: ${pick.phrase}',
          priority: 0,
          pool: ordered,
          at: DateTime.now(),
        ),
      ],
      reply: RequestReplies.taken(pick.slot, pick.phrase),
    );
  }

  /// 말로 한 요청을 칩 값으로 바꾼다 (2026-12-08 B안). (AI) 표의 값 중에서만 고르게 하고, AI가 답하지 못하면 말에 든 낱말로
  /// ([RequestPick.fromWords]). 바로 남기지 않는다: 요청 창이 "이렇게 알아들었어요"와 칩을 보여 주고, 사람이 확인하면 [takePick].
  Future<RequestUnderstanding> understandRequest({
    required GroupSession session,
    required GroupConsensusState state,
    required String text,
  }) async {
    final typed = text.trim();
    if (typed.isEmpty) return (picks: const <RequestPick>[], structure: false);
    final course = state.draft;
    final slots = [for (final p in course) p.slot];
    final ai = await AiCourseService().requestPicks(
      flowFor(session, state),
      [for (var i = 0; i < course.length; i++) '${i + 1}. ${course[i].slot} ${course[i].name}'].join(' / '),
      {
        for (final s in slots) s: {for (final g in RequestPick.firstChoices(s)) g: RequestPick.kindsOf(s, g)},
      },
      typed,
    );
    if (ai != null && ai.picks.isNotEmpty) {
      return (picks: [for (final (slot, value) in ai.picks) RequestPick(slot, value)], structure: false);
    }
    if (ai != null && ai.structure) return (picks: const <RequestPick>[], structure: true);
    return (picks: RequestPick.fromWords(typed, slots), structure: false);
  }

  /// 무작위 요청 id (userId를 넣지 않는다)
  static String newRequestId() {
    final rand = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return 'r${List.generate(12, (_) => chars[rand.nextInt(chars.length)]).join()}';
  }

  /// 한 칸 바꾸기에서 모아 둔 후보([GroupConsensusState.pool])로 바꿀 곳이 [GroupConsensus.backupCount]곳이 안 될 때
  /// 그 칸 자리(앞 장소 둘레, 다음 장소까지 걸어갈 거리)에서 칸 기본 검색어로 더 찾는다 (2026-12-03 새 규칙 ⑥).
  /// 식사는 모두가 고른 음식을 모두 찾는다 (한 사람의 음식만 찾지 않는다). 처음 코스와 같은 기준으로 확인한 곳만,
  /// 꼭 지킬 조건에 걸리지 않는 곳을 [userId]에게 맞는 순으로. [known]: 이미 보여 준 곳 (다시 넣지 않는다)
  Future<({List<GroupPoolPlace> places, bool failed})> nearbyOptions({
    required GroupSession session,
    required GroupConsensusState state,
    required String userId,
    required String slot,
    List<GroupPoolPlace> known = const [],
  }) async {
    final k = state.draft.indexWhere((p) => p.slot == slot);
    if (k < 0) return (places: const <GroupPoolPlace>[], failed: false);
    final flow = flowFor(session, state);
    if (slot == '식사') {
      flow.foodTypes
        ..clear()
        ..addAll({for (final t in state.tastes.values) ...t.foods}.where((f) => !flow.dislikedFoods.contains(f)));
    }
    final queries = _api.defaultQueries(slot, flow);
    if (queries.isEmpty) return (places: const <GroupPoolPlace>[], failed: false);
    final found = await _searchAround(state, k, flow, queries);
    final fresh = [
      for (final p in found.places)
        if (!known.any((x) => GroupConsensus.samePlace(x, p))) p,
    ];
    return (
      places: GroupConsensus.rankOptions(
        userId: userId,
        course: state.draft,
        index: k,
        options: fresh,
        tastes: state.tastes,
        rule: state.rule,
      ),
      failed: found.failed,
    );
  }

  /// 처음 코스의 [index]번 칸 자리에서 [queries]로 찾아 확인한 곳 (앞 장소(1번이면 만나는 곳) 둘레, 직선 이동 기준의 85% 안.
  /// 합칠 때와 같은 여유). 처음 코스에 있는 곳은 뺀다.
  /// [keep]·[chainRule]: [CourseApiService.groupWordsPool]과 같다 (요청 칩에 맞는 곳만, 체인 피하기)
  Future<({List<GroupPoolPlace> places, bool failed, String note})> _searchAround(
    GroupConsensusState state,
    int index,
    CourseFlowData flow,
    List<String> queries, {
    bool Function(KakaoPlace)? keep,
    bool chainRule = false,
  }) async {
    final course = state.draft;
    final here = course[index];
    final slot = here.slot;
    final travel = GroupConsensus.withMargin(state.rule);
    final previous = index > 0 ? course[index - 1] : null;
    // 2026-12-05 이동 수단: 탈것으로 가는 먼 칸은 그 동네에서 찾는다 (찾은 곳도 탈것으로 간다)
    final ride = here.ride && here.hasCoord;
    final from = ride
        ? (here.x, here.y)
        : previous != null && previous.hasCoord
            ? (previous.x, previous.y)
            : state.rule.meeting;
    if (from == null) return (places: const <GroupPoolPlace>[], failed: false, note: '만날 장소를 몰라서 찾지 못했어요');
    // 다음 칸이 탈것으로 가는 곳이면 다음 칸까지 걸어서 닿을 필요가 없다
    final next = index + 1 < course.length && course[index + 1].hasCoord && !course[index + 1].ride ? course[index + 1] : null;
    final times = _api.timeSlotsFor(flow, [for (final p in course) p.slot]);
    final found = await _api.groupWordsPool(
      slot,
      flow,
      center: SelectedLocation(displayName: '', address: '', x: from.$1, y: from.$2),
      radius: index == 0 && !ride ? travel.firstMeters : travel.hopMeters,
      time: index < times.length ? times[index] : '',
      queries: queries,
      excludeNames: {for (final p in course) p.name},
      nextX: next?.x,
      nextY: next?.y,
      keep: keep,
      chainRule: chainRule,
    );
    return (
      places: [for (final (place, verified) in found.places) poolPlaceOf(slot, place, verified, ride: ride)],
      failed: found.failed,
      note: '',
    );
  }

  /// 의견 받기에서 쓰는 모임 조건: 약속 정보 + 모두의 피할 것·못 먹는 것·싫은 음식(합집합) + 가장 낮은 예산
  /// (처음 코스를 짤 때 메모까지 읽어 합친 것과 같다. 메모를 다시 읽지 않는다)
  static CourseFlowData flowFor(GroupSession session, GroupConsensusState state) {
    final flow = session.toFlowData();
    void addAll(List<String> target, Iterable<String> values) {
      for (final v in values) {
        if (!target.contains(v)) target.add(v);
      }
    }

    for (final t in state.tastes.values) {
      addAll(flow.avoidFactors, t.avoid);
      addAll(flow.dietaryRestrictions, t.dietary);
      addAll(flow.strictDietary, t.strictDietary);
      addAll(flow.dislikedFoods, t.dislikes);
    }
    flow.budget = state.budget;
    return flow;
  }

  /// 받침이 있으면 '을', 없으면 '를'
  static String _objectParticle(String word) {
    if (word.isEmpty) return '를';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '를';
    return (code - 0xAC00) % 28 == 0 ? '를' : '을';
  }

  /// 합치기에서 실제 길(TMAP)로 확인해 볼 조합 수. 이만큼 넘으면 처음 코스로 정한다 (TMAP 부르기를 끝없이 늘리지 않게)
  static const mergeRealWalkTries = 4;

  /// 의견을 한 번에 합친 코스 (2026-12-03 새 규칙 ⑦). 처음 코스([GroupConsensusState.draft])에 이번 코스의 의견([opinions])을
  /// [GroupConsensus.merge]로 합친다 (바꾸기 조합을 모두 견줘 모두의 만족도가 가장 나은 것).
  /// 고른 조합의 바뀐 곳 앞뒤 구간을 실제 길(TMAP)로 확인해서 넘으면 그 조합을 빼고 다음으로 나은 조합을 고른다
  /// (넘은 의견은 '이동'으로 알린다). [mergeRealWalkTries]번 넘으면 처음 코스로 정한다.
  /// 바뀐 곳이 있으면 제목·소개·사람마다 이유와 취향 표시를 다시 쓴다. AI가 실패하면 바뀌기 전 장소가 들어 있을 수 있어
  /// 기본 제목으로 두고 소개·이유는 비운다.
  /// [draft]: 의견을 받던 코스 (처음 코스로 만든 후보, 칸 순서가 [GroupConsensusState.draft]와 같다)
  /// 2026-12-07부터: [requests](사람 → 이번 코스에 낸 요청)를 [GroupRequestMerge]로 한 번에 합친다.
  /// 결과는 요청마다 요청 id·칸·정리한 한 줄·결과만 (이름·원문 없이). 결과 순서는 칸 순서 → 정리한 한 줄 순.
  Future<GroupMerge> mergeOpinions({
    required GroupSession session,
    required GroupCandidate draft,
    required GroupConsensusState state,
    required Map<String, List<GroupRequest>> requests,
    required List<GroupSurveyAnswer> answers,
    Map<String, String> nicknames = const {},
  }) async {
    final all = [
      for (final e in requests.entries)
        for (final r in e.value)
          // 직접 고른 1번 가게 칸 요청은 받지 않는다 (2026-12-10 점검)
          if (r.round == state.round &&
              !(session.startPlace != null && state.draft.isNotEmpty && r.slot == state.draft.first.slot))
            (userId: e.key, request: r),
    ];
    // 거르기(대표 메뉴의 못 먹는 음식 등)가 카카오맵 정보를 보므로, 합치는 폰이 받아 둔 게 없어도 같은 답이 나오게
    // 후보 모두의 정보를 먼저 받는다 (2026-12-10 점검: 폰마다 합친 결과가 달라질 수 있었다)
    await KakaoHoursService.fetch([
      for (final list in state.pool.values)
        for (final p in list) p.placeId,
      for (final p in state.draft) p.placeId,
    ]);
    final merged = await GroupRequestMerge.mergeChecked(
      draft: state.draft,
      requests: [for (final x in all) GroupRequestMerge.of(x.userId, x.request)],
      tastes: state.tastes,
      honoreeId: session.honoreeId,
      rule: state.rule,
      tries: mergeRealWalkTries,
      checkLegs: (course, legs) =>
          _legsWalkable(course, legs, rule: state.rule, maxWalkMinutes: state.maxWalkMinutes),
      log: (message) => debugPrint('[요청 합치기] $message'),
    );
    final order = {for (var i = 0; i < state.draft.length; i++) state.draft[i].slot: i};
    final results = [
      for (final x in all)
        if (merged.outcomes[x.request.id] case final outcome?)
          GroupOpinionResult(
            requestId: x.request.id,
            slot: x.request.slot,
            summary: x.request.summary,
            outcome: outcome,
          ),
    ]..sort((a, b) {
        final bySlot = (order[a.slot] ?? 99).compareTo(order[b.slot] ?? 99);
        return bySlot != 0 ? bySlot : a.summary.compareTo(b.summary);
      });

    final course = merged.course;
    final changed = {
      for (var i = 0; i < course.length; i++)
        if (!GroupConsensus.samePlace(course[i], state.draft[i])) i,
    };
    if (changed.isEmpty || draft.stops.length != course.length) return (candidate: draft, results: results);

    final allFoods = {for (final t in state.tastes.values) ...t.foods};
    final marks = GroupConsensus.marksFor(course, state.tastes);
    // 마지막 칸이 먼 곳(탈것) ↔ 근처로 바뀌면 타고 가는 시간도 바뀐다: 늦춘 시작을 되돌린 뒤 다시 넣는다 ([RideLegs])
    final times = RideLegs.withRides(
      mode: session.transportMode,
      walkLimit: session.walkLimit,
      coords: [for (final p in course) p.hasCoord ? (p.x, p.y) : null],
      times: RideLegs.unshiftTimes([for (final s in draft.stops) s.timeRange]),
      date: session.date,
      startRide: RideLegs.awayIsRide(session.toFlowData()),
    );
    final stops = [
      for (var i = 0; i < course.length; i++)
        if (changed.contains(i))
          _groupStop(
            kakaoOf(course[i]),
            course[i].slot,
            times[i],
            food: course[i].slot == '식사' ? _foodOf(kakaoOf(course[i]), allFoods) : null,
            verified: course[i].verified,
            reason: '모두의 의견을 받아 바꾼 곳이에요',
          ).withTasteMarks(marks[i])
        else
          draft.stops[i],
    ];
    // 합치기와 같은 기준: 요청이 반영된 칸은 낸 사람에게 '맞는 곳', 낸 사람은 자기 요청으로 내려가지 않는다
    // (2026-12-08 시연 시나리오 점검 P05: 반영은 됐는데 화면에는 낸 사람이 1.00 → 0.88로 보였다)
    final wanted = <String, Set<String>>{};
    for (final x in all) {
      if (merged.outcomes[x.request.id] == GroupOpinionResult.applied) (wanted[x.userId] ??= {}).add(x.request.slot);
    }
    final before = GroupConsensus.satisfactionOf(state.draft, state.tastes);
    final satisfaction = {
      for (final e in GroupRequestMerge.satisfactionWith(course, state.tastes, wanted).entries)
        e.key: wanted.containsKey(e.key) && (before[e.key] ?? 0) > e.value ? before[e.key]! : e.value,
    };
    final walkMinutes = GroupConsensus.walkMinutesOf(course);
    final values = satisfaction.values;
    final walkPenalty = state.tastes.values.any((t) => t.avoid.contains('걷는 거리가 먼 곳')) ? 0.6 : 0.3;
    // 장소 때문에 붙은 주의 문구는 합친 코스로 다시 계산하고, 그 밖의 것(영업시간·걷는 시간 안내)은 빠진 곳 얘기만 뺀다
    List<(String, KakaoPlace, String)> cautionStops(List<GroupPoolPlace> places) =>
        [for (final p in places) (p.slot, kakaoOf(p), p.verified)];
    final tastes = state.tastes.values.toList();
    final placeCautions = cautionsFor(cautionStops(state.draft), tastes);
    final removed = [for (final i in changed) state.draft[i].name];
    // '잠깐' 들를 곳 안내는 바뀐 코스로 다시 찾는다 (바뀐 장소 근처 얘기가 남지 않게, 2026-12-07)
    final quickStops = await _api.quickStopNotices(
      {for (final t in tastes) ...t.activities},
      [for (final p in course) (p.slot, kakaoOf(p))],
    );
    final candidate = GroupCandidate(
      id: draft.id,
      title: '모두의 의견을 모은 ${[for (final p in course) p.slot].join('·')} 코스',
      stops: stops,
      satisfaction: satisfaction,
      score: values.isEmpty
          ? 0
          : values.reduce((a, b) => a + b) / values.length + values.reduce(min) - walkMinutes / 60 * walkPenalty,
      walkMinutes: walkMinutes,
      criterion: draft.criterion,
      aiGenerated: draft.aiGenerated,
      notice: draft.notice,
      slotNote: [
        for (final line in draft.slotNote.split('\n'))
          if (line.trim().isNotEmpty &&
              !CourseApiService.isQuickStopNotice(line) &&
              !GroupCourseReasons.isOpinionSwapLine(line))
            line,
        ...quickStops,
        // 확정하면 처음 코스가 지워지므로 바꾼 칸을 남겨 확정 화면 이유에 보여 준다 (2026-12-10)
        for (final i in changed) GroupCourseReasons.opinionSwapLine(course[i].slot, draft.stops[i].name, stops[i].name),
      ].join('\n'),
      cautions: [
        ...cautionsFor(cautionStops(course), tastes),
        for (final c in draft.cautions)
          if (!placeCautions.contains(c) && !removed.any(c.contains)) c,
      ],
    );

    final stopsForFit = [for (final p in course) GroupConsensus.stopOf(p)];
    final texts = await _explain(
      [candidate],
      answers,
      nicknames,
      (a) => state.tastes[a.userId]?.foods ?? a.preferences.foodTypes,
      session.honoreeId,
      // 요청이 반영된 사람은 그 칸을 직접 바꾼 것이라고 알린다 (2026-12-09 시연 시나리오: 양보해서 요청한 유진이
      // '잘 맞아요' 배지 아래 "원하는 양식과 전시가 아니라서 조금 아쉬워요"로 나왔다. 만족도는 요청한 칸을 맞는 것으로 센다).
      // AI에게는 요청한 칸의 설문 견줌을 빼고 넘기고, 문장 확인에는 원래 사실(코스에 없는 음식·활동)을 그대로 쓴다.
      fitDetails: {
        candidate.id: {
          for (final e in state.tastes.entries)
            e.key: fitDetail(e.value, stopsForFit, requested: wanted[e.key] ?? const {}),
        },
      },
      checkDetails: {
        candidate.id: {
          for (final e in state.tastes.entries) e.key: withRequested(fitDetail(e.value, stopsForFit), wanted[e.key]),
        },
      },
      flow: session.toFlowData(),
    );
    final text = texts[candidate.id];
    return (
      candidate: candidate.copyWith(
        title: (text?.title ?? '').isNotEmpty ? text!.title : null,
        summary: text?.summary ?? '',
        reasons: text?.reasons ?? const {},
        stops: withPlaceLines(candidate.stops, text),
      ),
      results: results,
    );
  }

  /// 탈것을 고른 모임의 처음 코스: 마지막 칸을 '어디까지' 동네 후보([farFound])로 바꾼 코스 중 가장 나은 것이
  /// 근처로 짠 코스([near])보다 공평 순서로 확실히 나으면 그 코스, 아니면 null (2026-12-05, transport_modes.md 8절.
  /// 2026-12-07부터 처음 코스와 같은 순서: 0.5 미만인 사람 수 → 주인공 → 가장 덜 맞는 사람·평균 15%).
  /// - 먼 곳은 앞 장소에서 걸어서 15분 넘게 떨어진 곳만 (정말 타고 가는 곳). 걷는 구간은 근처 코스와 같은 기준·실제 길로 확인한다.
  /// - 탈것으로 간 뒤 마지막 장소에 [RideLegs.minStayAfterRide]분은 머물 수 있어야 한다.
  /// - 견줄 때는 걷는 시간을 두 코스에 똑같이 넣는다 (덜 걸어서 오른 만족도로 먼 곳을 고르지 않게).
  Future<RankedCourse?> _farDraft({
    required GroupSession session,
    required CourseFlowData flow,
    required List<String> order,
    required Map<String, List<GroupPoolPlace>> pool,
    required RankedCourse near,
    required List<(KakaoPlace, String)> farFound,
    required Map<String, MemberTaste> tastes,
    required TravelRule rule,
    required int maxWalkMinutes,
    Map<String, int> pastLow = const {},
  }) async {
    final last = order.last;
    if (farFound.isEmpty || near.stops.isEmpty) return null;
    final farList = <GroupPoolPlace>[];
    for (final (place, verified) in farFound) {
      final p = poolPlaceOf(last, place, verified, rank: farList.length, ride: true);
      if (farList.any((x) => x.placeId == p.placeId) || near.stops.any((x) => GroupConsensus.samePlace(x, p))) continue;
      farList.add(p);
    }
    var farPool = GroupConsensus.cleanPool({...pool, last: farList}, tastes);
    // 직접 고른 1번 가게는 거르기에 걸려도 그대로 둔다 (2026-12-10 점검, [buildDraft]와 같게)
    if (session.startPlace != null && order.first != last) farPool = {...farPool, order.first: [...?pool[order.first]]};
    if ((farPool[last] ?? const []).isEmpty) return null;
    final rideWalkLimit = max(maxWalkMinutes, session.walkLimit);
    bool rideCourse(RankedCourse c) {
      final stops = c.stops;
      if (stops.length < 2 || stops.last.slot != last || !stops.last.ride) return false;
      final prev = stops[stops.length - 2];
      if (!prev.hasCoord || !stops.last.hasCoord) return false;
      if (!RideLegs.isRide(session.transportMode, rideWalkLimit, (prev.x, prev.y), (stops.last.x, stops.last.y))) {
        return false;
      }
      final times = RideLegs.withRides(
        mode: session.transportMode,
        walkLimit: session.walkLimit,
        coords: [for (final p in stops) p.hasCoord ? (p.x, p.y) : null],
        times: _api.timeSlotsFor(flow, [for (final p in stops) p.slot]),
        date: session.date,
        startRide: RideLegs.awayIsRide(flow),
      );
      final range = RideLegs.parseRange(times.last);
      return range == null || range.$2 - range.$1 >= RideLegs.minStayAfterRide;
    }

    final ranked = GroupConsensus.rankCourses(
      order: order,
      options: farPool,
      tastes: tastes,
      honoreeId: session.honoreeId,
      rule: rule,
      pastLow: pastLow,
    ).where(rideCourse).toList();
    if (ranked.isEmpty) return null;
    // 걷는 구간은 실제 길로, 탈것 구간은 앞 장소에서 고른 '어디까지' 안인지 잰다 (2026-12-07: '어디까지' 동네는 만나는 곳에서
    // 잰 것이라, 실제로 타는 앞 장소에서는 30분 안 코스에 37분 구간이 생겼다. [CourseApiService.rideWithinRange])
    RankedCourse? far;
    final rideOk = <String, bool>{};
    for (final course in ranked.take(3)) {
      final stops = course.stops;
      final prev = stops[stops.length - 2];
      final to = stops.last;
      final key = '${prev.x},${prev.y}>${to.x},${to.y}';
      final ok = rideOk[key] ??= await _api.rideWithinRange(
            session.transportMode,
            session.reachRange.minutes,
            (prev.x, prev.y),
            (to.x, to.y),
            _api.visitTimeOf(flow, _api.timeSlotsFor(flow, [for (final p in stops) p.slot]).last),
            carNear: session.transportMode == TransportMode.car && stops.first.hasCoord ? (stops.first.x, stops.first.y) : null,
          ) !=
          null;
      if (!ok) {
        debugPrint('[모임 코스] 먼 곳 ${to.name}은 ${prev.name}에서 ${session.transportMode.label}로 '
            '${session.reachRange.label}이 아니라서 다음 코스로');
        continue;
      }
      far = await _firstRealWalk([course], rule: rule, maxWalkMinutes: maxWalkMinutes, tries: 1);
      if (far != null) break;
    }
    if (far == null) return null;

    // 근처 코스보다 칸이 많으면(근처에 그 칸 장소가 없었으면) 채우는 것이라 쓴다. 칸이 적으면 쓰지 않는다.
    if (far.stops.length < near.stops.length) return null;
    if (far.stops.length == near.stops.length) {
      final walk = GroupConsensus.walkMinutesOf(near.stops);
      Map<String, double> placeFit(List<GroupPoolPlace> course) {
        final stops = [for (final p in course) GroupConsensus.stopOf(p)];
        return {for (final e in tastes.entries) e.key: memberSatisfaction(e.value, stops, walkMinutes: walk)};
      }

      final farFit = placeFit(far.stops);
      final nearFit = placeFit(near.stops);
      final better = GroupConsensus.farIsClearlyBetter(
        GroupConsensus.summaryOf(farFit, honoreeId: session.honoreeId),
        GroupConsensus.summaryOf(nearFit, honoreeId: session.honoreeId),
        // 공평 순서 둘째 (12/07 결정 A): 0.5 미만인 사람 수가 같으면 주인공이 0.5 아래가 아닌 코스
        farKeepsHonoree: GroupConsensus.honoreeKept(farFit, session.honoreeId) == 0,
        nearKeepsHonoree: GroupConsensus.honoreeKept(nearFit, session.honoreeId) == 0,
      );
      if (!better) {
        String fits(Map<String, double> m) => m.values.map((v) => v.toStringAsFixed(2)).join('·');
        debugPrint('[모임 코스] 먼 곳(${far.stops.map((p) => p.name).join(' → ')}, 만족도 ${fits(farFit)})이 '
            '근처 코스(${near.stops.map((p) => p.name).join(' → ')}, ${fits(nearFit)})보다 확실히 낫지 않아서 근처 그대로');
        return null;
      }
    }
    debugPrint('[모임 코스] 마지막 칸을 먼 곳 ${far.stops.last.name}(으)로: ${session.transportMode.label}로 이어 감');
    return far;
  }

  /// 한강공원 규칙 (2026-12-05 사용자 결정, docs/specs/course_rules.md 한강공원): [course]의 활동이 공원·광장 같은 곳이면
  /// 고른 거리 안의 한강공원으로 바꾼 코스 (만족도·공평 순서 값은 다시 계산한다). 바꿀 곳이 없으면 null.
  /// - 걸어서: 앞 장소(1번이면 만나는 곳)에서 실제 길로 기준 안 (1번은 [_legsWalkable]과 같은 1번 기준)이고,
  ///   다음 장소까지도 걸어서 기준 안일 때 (모임은 다음 장소를 다시 고르지 않는다)
  /// - 탈것: 탈것 모임이고 활동이 마지막 칸이면 '어디까지' 안의 한강공원으로 타고 간다 (탈것은 코스에서 한 번, 마지막 칸으로만.
  ///   혼자 코스처럼 가운데 칸으로 타고 가는 것은 아직 없다)
  Future<RankedCourse?> _withHanRiver({
    required GroupSession session,
    required CourseFlowData flow,
    required RankedCourse course,
    required Map<String, MemberTaste> tastes,
    required TravelRule rule,
    required int maxWalkMinutes,
  }) async {
    final stops = course.stops;
    final k = stops.indexWhere((p) => p.slot == '활동');
    if (k < 0) return null;
    final park = stops[k];
    if (k == 0 && session.startPlace != null) return null; // 직접 고른 1번 장소는 그대로 (2026-12-10 점검)
    if (!HanRiverParks.isParkLike(park.categoryName) || HanRiverParks.isHanRiver(park.name, id: park.placeId)) return null;
    final meeting = rule.meeting;
    final previous = k == 0 ? null : stops[k - 1];
    final (double, double)? from = k == 0 ? meeting : (previous!.hasCoord ? (previous.x, previous.y) : null);
    if (from == null) return null;
    final time = _api.timeSlotsFor(flow, [for (final p in stops) p.slot])[k];
    final isLast = k == stops.length - 1;
    final han = await _api.hanRiverFrom(
      from,
      maxWalk: k == 0 ? max(maxWalkMinutes, (rule.firstMeters / 50).ceil()) : maxWalkMinutes,
      mode: session.transportMode,
      rangeMinutes: session.reachRange.minutes,
      meeting: meeting,
      visitAt: _api.visitTimeOf(flow, time),
      stayMinutes: CourseApiService.stayMinutesOf(time),
      allowRide: isLast && k > 0,
    );
    if (han == null) return null;
    final next = isLast ? null : stops[k + 1];
    if (!han.ride && next != null && next.hasCoord && !next.ride) {
      final minutes = await _api.realWalkMinutes(han.place.x, han.place.y, next.x, next.y);
      if (minutes > maxWalkMinutes) {
        debugPrint('[모임 코스] 한강공원(${han.place.name})에서 다음 장소(${next.name})까지 걸어서 $minutes분이라 그대로');
        return null;
      }
    }
    final place = poolPlaceOf('활동', han.place, await _api.hanRiverInfo(han.place), rank: park.rank, ride: han.ride);
    final changed = GroupConsensus.replaced(stops, k, place);
    final satisfaction = GroupConsensus.satisfactionOf(changed, tastes);
    debugPrint('[모임 코스] 활동 ${park.name} → 한강공원 ${place.name}${han.ride ? ' (${session.transportMode.label})' : ''}');
    return (
      stops: changed,
      satisfaction: satisfaction,
      key: GroupConsensus.fairKey(changed, satisfaction, honoreeId: session.honoreeId, meeting: meeting),
    );
  }

  /// 공평 순서로 줄 세운 코스([ranked]) 중 앞의 [tries]개를 차례로 실제 길로 확인해서 이동 기준을 지키는 첫 코스 (없으면 null)
  /// 여럿(2명 이상)이 함께 고른 음식·활동 중 가장 많은 사람이 고른 것이, 고른 코스의 그 칸보다 더 많은 사람에게 맞는데
  /// 코스에 없으면: 코스의 옆 장소(다음, 없으면 앞) 둘레에서 그것을 찾아 후보에 더하고 다시 줄 세운다.
  /// 공평 순서로 더 나은 코스가 실제 길로 통과하면 (후보, 코스)를, 아니면 null. 칸마다 검색 한 번.
  Future<({Map<String, List<GroupPoolPlace>> pool, RankedCourse chosen})?> _sharedRetry({
    required GroupSession session,
    required CourseFlowData flow,
    required List<String> order,
    required Map<String, List<GroupPoolPlace>> pool,
    required RankedCourse chosen,
    required Map<String, MemberTaste> tastes,
    required TravelRule rule,
    required int maxWalkMinutes,
    required List<String> times,
    required Set<String> excluded,
    Map<String, int> pastLow = const {},
  }) async {
    var newPool = pool;
    var changed = false;
    for (final slot in const ['식사', '활동']) {
      final k = chosen.stops.indexWhere((p) => p.slot == slot);
      if (k < 0) continue;
      // '이 장소로 코스 짜기'로 고른 1번 가게는 바꾸지 않는다 (2026-12-10 점검)
      if (k == 0 && session.startPlace != null) continue;
      final here = chosen.stops[k];
      bool fitsItem(String item, GroupPoolPlace p) => slot == '식사'
          ? matchedFood([item], p.categoryName, p.name) != null
          : activityFit([item], p.categoryName, p.name) >= 1;
      final counts = <String, int>{};
      for (final t in tastes.values) {
        for (final item in slot == '식사' ? t.foods : t.activities) {
          counts[item] = (counts[item] ?? 0) + 1;
        }
      }
      if (counts.isEmpty) continue;
      final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
      if (top.value < 2) continue;
      final hereCount = tastes.values
          .where((t) => (slot == '식사' ? t.foods : t.activities).any((item) => fitsItem(item, here)))
          .length;
      if (hereCount >= top.value || fitsItem(top.key, here)) continue;
      // 첫 칸은 만나는 곳에서 가까워야 해서 만나는 곳 둘레에서, 다른 칸은 옆 장소 둘레에서 찾는다
      // (P06: 첫 칸 식사를 카페 둘레에서 찾았더니 송리단길 한식집들이라 만나는 곳에서 멀었다)
      final neighbor = k + 1 < chosen.stops.length ? chosen.stops[k + 1] : (k > 0 ? chosen.stops[k - 1] : null);
      final meeting = rule.meeting;
      final (double, double)? around = k == 0 && meeting != null
          ? meeting
          : (neighbor != null && neighbor.hasCoord ? (neighbor.x, neighbor.y) : null);
      if (around == null) continue;
      final queries = slot == '식사'
          ? CourseApiService.foodSearchTerms(top.key).take(2).toList()
          : (ActivityCatalog.kind(top.key)?.queries ?? [top.key]).take(2).toList();
      if (queries.isEmpty) continue;
      debugPrint('[모임 코스] 함께 고른 ${top.key}(${top.value}명)이 $slot 칸에 없어서 ${k == 0 ? '만나는 곳' : neighbor!.name} 둘레에서 다시 찾음');
      final i = order.indexOf(slot);
      final found = await _api.groupSlotPool(
        slot,
        AiCoursePlan(slots: order, queries: {slot: queries}, concept: ''),
        flow,
        center: SelectedLocation(displayName: '', address: '', x: around.$1, y: around.$2),
        radii: [k == 0 ? rule.firstMeters : rule.hopMeters],
        time: i >= 0 && i < times.length ? times[i] : '',
        used: excluded,
      );
      debugPrint('[모임 코스] 다시 찾은 $slot 후보 ${found.places.length}곳: ${found.places.map((e) => e.$1.name).join(', ')}');
      final list = [...?newPool[slot]];
      for (final (place, verified) in found.places) {
        if (list.any((p) => p.placeId == _placeKey(place))) continue;
        list.add(poolPlaceOf(slot, place, verified, rank: list.length));
      }
      if (list.length == (newPool[slot]?.length ?? 0)) continue;
      newPool = GroupConsensus.cleanPool({...newPool, slot: list}, tastes);
      // 직접 고른 1번 가게는 거르기에 걸려도 그대로 둔다 (2026-12-10 점검)
      if (session.startPlace != null) newPool = {...newPool, order.first: [...?pool[order.first]]};
      changed = true;
    }
    if (!changed) return null;
    final ranked = GroupConsensus.rankCourses(
      order: order,
      options: newPool,
      tastes: tastes,
      honoreeId: session.honoreeId,
      rule: rule,
      pastLow: pastLow,
    );
    if (ranked.isEmpty) return null;
    final better = await _firstRealWalk(ranked, rule: rule, maxWalkMinutes: maxWalkMinutes);
    if (better == null) return null;
    List<double> key(RankedCourse c) => GroupConsensus.fairKey(c.stops, c.satisfaction,
        honoreeId: session.honoreeId, meeting: rule.meeting, pastLow: pastLow);
    if (GroupConsensus.compareKeys(key(better), key(chosen)) >= 0) return null;
    return (pool: newPool, chosen: better);
  }

  /// 같은 사람들끼리의 지난 모임에서 사람마다 '조금 아쉬워요'(0.5 미만)였던 횟수 ([GroupConsensus.pastLowCounts]).
  /// [people]: 이번 모임에서 만족도를 잴 사람(설문을 낸 사람). 기록이 없거나 못 읽으면(3초) 빈 맵.
  static Future<Map<String, int>> pastLowOf(Future<List<Map<String, double>>>? pastCourses, Set<String> people) async {
    if (pastCourses == null) return const {};
    try {
      final counts = GroupConsensus.pastLowCounts(await pastCourses.timeout(const Duration(seconds: 3)), people);
      if (counts.isNotEmpty) debugPrint('[모임 코스] 같은 사람들끼리의 지난 모임에서 조금 아쉬웠던 횟수: $counts');
      return counts;
    } catch (e) {
      debugPrint('[모임 코스] 지난 모임 기록을 못 읽어서 돌아가며 챙기기 없이 짠다: $e');
      return const {};
    }
  }

  /// 돌아가며 챙기기 안내 한 줄 (2026-12-08). 고른 코스([chosen])가 챙기지 않았을 때의 코스([plain])와 공평 순서 1~4는 같고,
  /// 지난 모임에서 아쉬웠던 사람을 덜 남기면 알린다 (누구인지는 쓰지 않는다). 아니면 빈 글.
  static String rotationNotice(RankedCourse chosen, RankedCourse? plain, Map<String, int> pastLow, {String? honoreeId}) {
    if (plain == null || pastLow.isEmpty) return '';
    List<double> head(RankedCourse c) => GroupConsensus.fairKey(const [], c.satisfaction, honoreeId: honoreeId).take(4).toList();
    if (GroupConsensus.compareKeys(head(chosen), head(plain)) != 0) return '';
    if (GroupConsensus.leftOutCost(chosen.satisfaction, pastLow) >=
        GroupConsensus.leftOutCost(plain.satisfaction, pastLow)) {
      return '';
    }
    return rotationNoticeText;
  }

  static const rotationNoticeText = '지난번 같은 친구들끼리 모였을 때 조금 아쉬웠던 친구의 취향을 이번에는 먼저 맞췄어요';

  Future<RankedCourse?> _firstRealWalk(
    List<RankedCourse> ranked, {
    required TravelRule rule,
    required int maxWalkMinutes,
    int tries = 6,
  }) async {
    for (final course in ranked.take(tries)) {
      final legs = [for (var j = 0; j < course.stops.length; j++) j];
      if (await _legsWalkable(course.stops, legs, rule: rule, maxWalkMinutes: maxWalkMinutes)) return course;
      debugPrint('[모임 코스] 실제 길로 기준을 넘어서 다음 코스로: ${course.stops.map((p) => p.name).join(' → ')}');
    }
    return null;
  }

  /// [course]의 구간들([legs]: j번은 j-1번 장소 → j번 장소, 0번은 만나는 곳 → 1번)이 실제 길로 기준 안인지 (동시에 잰다).
  /// 장소 사이는 [maxWalkMinutes]분, 만나는 곳 → 1번은 1번을 찾은 반경만큼(분당 50m, 기준보다 짧지 않게).
  /// 좌표를 모르는 구간, 탈것으로 가는 곳([GroupPoolPlace.ride])으로 가는 구간은 재지 않는다.
  Future<bool> _legsWalkable(
    List<GroupPoolPlace> course,
    Iterable<int> legs, {
    required TravelRule rule,
    required int maxWalkMinutes,
  }) async {
    final firstLimit = max(maxWalkMinutes, (rule.firstMeters / 50).ceil());
    final meeting = rule.meeting;
    final checks = <Future<bool>>[];
    for (final j in legs.toSet()) {
      if (j < 0 || j >= course.length || !course[j].hasCoord) continue;
      if (j > 0 && course[j].ride) continue;
      if (j == 0) {
        if (meeting == null) continue;
        checks.add(_api
            .realWalkMinutes(meeting.$1, meeting.$2, course[0].x, course[0].y)
            .then((minutes) => minutes <= firstLimit));
      } else {
        final from = course[j - 1];
        if (!from.hasCoord) continue;
        checks.add(_api
            .realWalkMinutes(from.x, from.y, course[j].x, course[j].y)
            .then((minutes) => minutes <= maxWalkMinutes));
      }
    }
    return (await Future.wait(checks)).every((ok) => ok);
  }

  /// 칸 후보로 모은 카카오 장소 → 모임 후보 장소 ([rank]: 그 칸 안에서 좋은 순, [ride]: 앞 장소에서 탈것으로 가는 곳)
  /// 고른 가게의 확인 문구 (코스 카드의 '확인한 정보' 줄)
  static const String pinnedVerified = '직접 고른 곳';

  /// 탐색에서 고른 가게 → 카카오 장소 (없으면 null)
  static KakaoPlace? pinnedPlaceOf(StartPlace? s) => s == null
      ? null
      : KakaoPlace(
          id: s.id,
          name: s.name,
          categoryName: s.categoryName,
          addressName: s.addressName,
          roadAddressName: s.roadAddressName,
          phone: s.phone,
          placeUrl: s.placeUrl,
          x: s.x,
          y: s.y,
          distance: 0,
          categoryGroupCode: s.categoryGroupCode,
        );

  static GroupPoolPlace poolPlaceOf(
    String slot,
    KakaoPlace place,
    String verified, {
    int rank = GroupPoolPlace.unranked,
    bool ride = false,
  }) {
    final at = CourseApiService.coordinateOf(place.x, place.y);
    return GroupPoolPlace(
      slot: slot,
      placeId: place.id.isNotEmpty ? place.id : place.name,
      name: place.name,
      categoryName: place.categoryName,
      address: place.roadAddressName.isNotEmpty ? place.roadAddressName : place.addressName,
      placeUrl: place.placeUrl,
      x: at?.$1 ?? 0,
      y: at?.$2 ?? 0,
      verified: verified,
      rank: rank,
      ride: ride,
    );
  }

  /// 모임 후보 장소 → 카카오 장소 (주의 문구·영업시간 확인·코스 칸을 만들 때)
  static KakaoPlace kakaoOf(GroupPoolPlace p) => KakaoPlace(
        id: p.placeId == p.name ? '' : p.placeId,
        name: p.name,
        categoryName: p.categoryName,
        addressName: p.address,
        roadAddressName: p.address,
        phone: '',
        placeUrl: p.placeUrl,
        x: p.x,
        y: p.y,
        distance: 0,
      );

  /// AI에게 넘길 참여자 한 줄 (설문 요약). 주인공이면 [주인공]을 붙인다.
  /// 이름 대신 번호([MemberAlias.label])로 쓰고, 직접 쓴 말(메모·못 먹는 것) 속 참여자 이름도 번호로 바꾼다
  /// (2026-12-09 개인정보: 건강 정보가 누구 것인지 AI에게 알리지 않는다. 취향·못 먹는 것·메모 내용은 그대로)
  static String memberLine(
    GroupSurveyAnswer a,
    List<String> Function(GroupSurveyAnswer) foodsOf,
    MemberAlias alias,
    String? honoree,
  ) {
    final prefs = a.preferences;
    final parts = [
      // 칸 순위 (2026-12-09). 안 골랐으면 넣지 않는다 (AI에게 가는 글이 지금까지와 같다)
      if (a.slotRanks.isNotEmpty) '중요한 칸 순서 ${a.slotRanks.join(' > ')} (앞 칸일수록 이 사람 취향을 먼저 검색어에 넣기)',
      if (foodsOf(a).isNotEmpty) '음식 ${FoodCatalog.describe(foodsOf(a), separator: ', ')}',
      if (prefs.conditions.isNotEmpty) '자리 조건 ${PlaceConditions.describeShown(prefs.conditions)}',
      if (prefs.activities.isNotEmpty) '활동 ${prefs.activities.join(', ')}',
      if (prefs.priorities.isNotEmpty) '중요한 것 ${prefs.priorities.join(', ')}',
      if (prefs.budget != null) '예산 ${prefs.budget}',
      if (prefs.dietaryRestrictions.isNotEmpty)
        '못 먹는 것 ${prefs.dietaryRestrictions.join(', ')}${prefs.dietaryStrict ? ' (조금도 안 됨·알레르기)' : ''}',
      if (prefs.dietaryNote.trim().isNotEmpty) '그 밖에 못 먹는 것 ${alias.mask(prefs.dietaryNote.trim())}',
      if (prefs.avoidFactors.isNotEmpty) '피할 것 ${prefs.avoidFactors.join(', ')}',
      if (a.note.trim().isNotEmpty) '메모 "${alias.mask(a.note.trim())}"',
    ];
    return '- ${a.userId == honoree ? '[주인공] ' : ''}${alias.label(a.userId)}: '
        '${parts.isEmpty ? '특별한 취향 없음' : parts.join(' / ')}';
  }

  /// AI에게 넘길 약속 한 줄 (날짜·시작 시각·시간·만날 곳·상황·인원)
  /// AI에게 전하는 모임 줄에 붙일 날씨 (2026-12-07): ", 날씨 비 70% · 3~6° (야외 활동은 피하고 실내 위주로)". 모르면 빈 글
  static String _weatherSuffix(CourseFlowData flow) {
    final weather = flow.weather;
    return weather == null ? '' : ', 날씨 ${AiCourseService.weatherLine(weather)}';
  }

  /// [alias]: 방장이 직접 적은 상황("준호 생일") 속 참여자 이름을 번호로 (2026-12-09)
  static String _meetingLine(GroupSession session, int people, MemberAlias alias) {
    final start = session.startTime;
    final situation = session.situationLabel;
    return '${session.date.month}월 ${session.date.day}일 '
        '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}부터 ${session.durationHours}시간'
        '${session.meetingLocation == null ? '' : ', 만날 곳 ${session.meetingLocation!.displayName}'}'
        '${situation == null ? '' : ', 상황 ${alias.mask(situation)}'}, $people명';
  }

  /// 후보를 만들기 전 준비: (AI) 메모 읽기 → 모두의 조건 합치기 (못 먹는 것·피할 것 합집합, 가장 낮은 예산, 음식·자리 조건·활동).
  /// [buildCandidates](후보 A·B·C)와 [buildDraft](코스 1개, 2026-12-03 최종 방식)가 같이 쓴다.
  /// [everyonesTop]: 음식·활동을 사람마다 하나씩은 꼭 찾게 6개까지 넘긴다 ([buildDraft], 2026-12-03 새 규칙 ④).
  /// 후보 A·B·C 투표([buildCandidates])는 예전처럼 음식 4개·활동 3개까지.
  Future<_Prepared> _prepare(GroupSession session, List<GroupSurveyAnswer> answers,
      {bool everyonesTop = false, Map<String, String> nicknames = const {}}) async {
    if (answers.isEmpty) {
      throw Exception('아직 응답한 사람이 없어요.');
    }

    // 날씨는 메모를 읽는 동안 같이 받는다 (2026-12-07, docs/specs/weather.md). 비·눈 등이면 활동 칸은 실내에서 찾는다
    final weatherFlow = session.toFlowData();
    final weatherReady = CourseApiService.prepareWeather(weatherFlow);

    // 0. (AI) 메모를 설문 선택지 값으로 해석한다. 실패하면 메모 없이 진행.
    // 한 줄 메모와 '그 밖에 못 먹는 음식'(저장된 내 취향, 예: "새우, 땅콩")을 같이 읽어서 갑각류·견과류처럼 거를 수 있게 한다.
    // 메모 속 참여자 이름은 '친구'로 바꿔 보낸다 (2026-12-09 개인정보). 이 요청은 메모 쓴 사람에게만 번호를 따로 매겨서,
    // 다른 요청의 번호를 쓰면 누구 말인지 헷갈릴 수 있다. 예전에도 AI는 메모 속 이름이 누군지 몰랐으니 읽는 결과는 같다.
    final memoAlias = MemberAlias([for (final a in answers) a.userId], nicknames);
    final hints = await _groupAi.readMemos(
      {for (final a in answers) a.userId: memoAlias.mask(memoText(a), replacement: '친구')},
      // 설문에서 뺀 '걷는 거리가 먼 곳' 등도 메모("많이 걷기 싫어요")로는 알아듣는다 (2026-12-03)
      avoidOptions: OptionSets.memoAvoidFactors,
      dietaryOptions: OptionSets.dietaryRestrictions,
      foodOptions: [
        for (final g in FoodCatalog.groups) ...[g.name, for (final k in g.kinds) k.label],
      ],
    );

    /// 설문 + 메모로 읽은 음식 취향 (메모의 "○○ 먹고 싶어요"는 더하고, "○○ 말고"는 뺀다)
    List<String> foodsOf(GroupSurveyAnswer answer) {
      final hint = hints[answer.userId];
      return FoodCatalog.normalize([
        ...answer.preferences.foodTypes,
        ...?hint?.likeFoods,
      ]).where((f) => !(hint?.dislikeFoods.contains(f) ?? false)).toList();
    }

    /// 설문 + 메모로 읽은 취향 전체 (만족도 계산용)
    MemberTaste tasteOf(GroupSurveyAnswer answer) {
      final prefs = answer.preferences;
      final hint = hints[answer.userId];
      return MemberTaste(
        foods: foodsOf(answer),
        conditions: prefs.conditions,
        activities: prefs.activities,
        avoid: {...prefs.avoidFactors, ...?hint?.avoidFactors}.toList(),
        dietary: {...prefs.dietaryRestrictions, ...?hint?.dietaryRestrictions}.toList(),
        // 설문에서 '조금도 안 돼요(알레르기)'를 고른 사람의 못 먹는 음식 (메모로 읽은 것은 주메뉴만 피한다)
        strictDietary: prefs.dietaryStrict ? prefs.dietaryRestrictions : const [],
        dislikes: hint?.dislikeFoods ?? const [],
        slotRanks: answer.slotRanks,
      );
    }

    // 1. 조건: 합집합 + 가장 낮은 예산 (메모에서 읽은 조건 포함)
    final flow = session.toFlowData();
    await weatherReady;
    flow
      ..weather = weatherFlow.weather
      ..weatherFor = weatherFlow.weatherFor;
    // 방장이 고른 코스 구성(칸·순서). 안 골랐으면 식사 → 카페 → 활동 (2시간 이하 약속은 2곳, 2026-11-25 사용 테스트 S7)
    final order = flow.courseSlots.isNotEmpty
        ? List.of(flow.courseSlots)
        : List.of(CourseApiService.defaultSlotsFor(flow));
    void addAll(List<String> target, Iterable<String> values) {
      for (final v in values) {
        if (!target.contains(v)) target.add(v);
      }
    }

    for (final answer in answers) {
      final prefs = answer.preferences;
      final hint = hints[answer.userId];
      addAll(flow.avoidFactors, [...prefs.avoidFactors, ...?hint?.avoidFactors]);
      addAll(flow.dietaryRestrictions, [...prefs.dietaryRestrictions, ...?hint?.dietaryRestrictions]);
      // '조금도 안 돼요(알레르기)'라고 한 사람이 있으면 그 재료를 많이 쓰는 업종도 모두의 후보에서 뺀다 (2026-12-07)
      if (prefs.dietaryStrict) addAll(flow.strictDietary, prefs.dietaryRestrictions);
      // 메모의 "○○ 말고": 누구 하나라도 싫다고 한 음식은 식사 칸에서 뺀다 (docs/specs/ai_course.md 3번)
      addAll(flow.dislikedFoods, hint?.dislikeFoods ?? const []);
    }
    flow.budget = lowestBudget(answers);
    // 저장된 '그 밖에 못 먹는 음식'(예: "오이")은 AI에게 그대로 전한다.
    flow.dietaryNote = {
      for (final a in answers)
        if (a.preferences.dietaryNote.trim().isNotEmpty) a.preferences.dietaryNote.trim(),
    }.join(', ');

    // 방장이 술집(2차) 칸을 골랐는데 한 명이라도 '술자리'를 피하면 술집 대신 다른 칸으로 짠다.
    // (누가 피했는지는 밝히지 않는다. docs/specs/course_rules.md 술집 칸)
    final notice = replaceBarSlot(order, flow.avoidFactors, people: answers.length);
    if (notice.isNotEmpty) {
      flow.courseSlots
        ..clear()
        ..addAll(order);
    }
    // 자차면 술집은 맨 끝 (운전한 뒤에만 마신다, 2026-12-05 이동 수단)
    final byTransport = CourseApiService.orderForTransport(flow, order);
    if (byTransport.join('|') != order.join('|')) {
      order
        ..clear()
        ..addAll(byTransport);
      flow.courseSlots
        ..clear()
        ..addAll(order);
    }
    // 탐색 '이 장소로 코스 짜기'로 고른 가게는 그 칸을 1번으로 (2026-12-10, 혼자 코스와 같다).
    // 고른 칸에 없던 종류면 1번에 넣고 칸 수는 그대로 둔다.
    final start = flow.startPlace;
    if (start != null) {
      final slot = CourseApiService.slotForStart(start);
      final count = order.length;
      order
        ..remove(slot)
        ..insert(0, slot);
      while (order.length > count) {
        order.removeLast();
      }
      flow.courseSlots
        ..clear()
        ..addAll(order);
    }

    // 누군가 많이 걷기 싫다고 했으면 도보 시간을 더 크게 깎고, 구간 최대 거리도 줄인다.
    final walkAvoided = flow.avoidFactors.contains('걷는 거리가 먼 곳');
    final walkPenalty = walkAvoided ? 0.6 : 0.3;
    // 장소 사이 최대 도보 시간: 방장이 정한 값 (기본 20분), 누가 걷기 싫다고 했으면 10분 이하
    final maxWalkMinutes = flow.walkLimit;

    // 2. 모두의 취향을 합친다 (음식·자리 조건·활동·중요한 것).
    // (2026-11-25 사용 테스트 G3) 점수 순으로만 자르니 한 사람 취향이 통째로 빠졌다:
    // 음식을 둘 고른 사람(한식·중식 → 0.5점씩)은 1점짜리에 밀려 둘 다 빠졌고, 분위기는 모두 1표면 응답 순서로 잘려
    // 주인공의 '아늑한·조용한'이 빠졌다. 그래서 사람마다 가장 점수가 높은 것 하나씩은 먼저 넣고(주인공 → 방장 → 응답 순),
    // 남는 자리를 점수 순으로 채운다. 주인공은 음식뿐 아니라 자리 조건·활동도 2배로 센다.
    final people = [
      ...answers.where((a) => a.userId == session.honoreeId),
      ...answers.where((a) => a.userId != session.honoreeId && session.isHost(a.userId)),
      ...answers.where((a) => a.userId != session.honoreeId && !session.isHost(a.userId)),
    ];
    double weightOf(GroupSurveyAnswer a) => a.userId == session.honoreeId ? 2.0 : 1.0;
    // 칸 순위 무게 (2026-12-09): 그 칸을 앞 순위로 둔 사람의 취향을 먼저 찾는다. 순위를 안 골랐으면 1 ([slotFactor])
    double slotWeightOf(GroupSurveyAnswer a, String slot) => weightOf(a) * slotFactor(a.slotRanks, slot, order);
    // 음식은 1인 1점을 순위 무게로 나눠 갖는다 (주인공 2점). 누군가 메모로 싫다고 한 음식은 뺀다.
    // 2026-12-08 사용자 요청 (음식 1·2·3순위): 1순위 3 : 2순위 2 : 3순위·직접 적은 음식 1 ([FoodCatalog.weights]).
    // 예: 한식·일식 → 0.6·0.4 (전에는 0.5씩이라 여럿이 합칠 때 누구의 1순위인지 몰랐다)
    List<String> foodsFor(GroupSurveyAnswer a) => foodsOf(a).where((f) => !flow.dislikedFoods.contains(f)).toList();
    final foodScores = <String, double>{};
    for (final answer in people) {
      final weights = FoodCatalog.weights(foodsFor(answer));
      for (final e in weights.entries) {
        foodScores[e.key] = (foodScores[e.key] ?? 0) + slotWeightOf(answer, '식사') * e.value;
      }
    }
    // 활동·중요한 것은 고른 사람 수(주인공 2배). [slot]이 있으면 그 칸의 순위 무게도 곱한다
    Map<String, double> countScores(List<String> Function(GroupSurveyAnswer) valuesOf, {String? slot}) {
      final scores = <String, double>{};
      for (final a in people) {
        for (final v in valuesOf(a).toSet()) {
          scores[v] = (scores[v] ?? 0) + (slot == null ? weightOf(a) : slotWeightOf(a, slot));
        }
      }
      return scores;
    }

    // 2026-12-03 새 규칙 ④: 음식이 갈려도 모두의 음식을 후보에 넣는다 (많이 고른 음식만 찾지 않는다).
    // 예전에는 4개까지라 5~6명 모임에서 뒤에 응답한 사람의 음식이 아예 찾아지지 않을 수 있었다.
    // 사람마다 가장 높은 음식 하나씩은 꼭 넣고(fairTop), 남는 자리는 점수 순으로 6개까지 ([everyonesTop]).
    final topFoods = fairTop(
      people,
      foodScores,
      foodsFor,
      count: max(3, min(people.length, everyonesTop ? 6 : 4)),
    );
    // 칸별 자리 조건 (2026-12-03 설문 바꾸기 3단계: 분위기 대신). 코스에 있는 칸마다 가장 많이 고른 것 하나
    // (주인공 2배, 같으면 주인공 → 방장 → 응답 순으로 먼저 나온 것). 공통 조건(주차·화장실)은 한 명이라도 고르면 넣는다.
    // 조건은 후보를 빼지 않고 순서만 바꿔서, 한 사람의 '주차'가 다른 사람에게 손해가 되지 않는다.
    flow.conditions.addAll(mergeConditions(people, order, weightOf));
    // 2026-12-08: 카페 종류도 각자 고른 것을 합친다 (방장이 약속 정보에서 고르던 것을 취향 설문 카페 줄 옆으로 옮겼다)
    flow.cafeKind = cafeKindFor(session, answers);
    // 2026-12-07 (바뀐 설문 반영 확인 G1·G2): 같은 칸 조건이 갈리면 빠진 쪽도 후보를 찾고 후기로 확인한다.
    // (술집이 조용한 바로 합쳐져 왁자지껄을 고른 사람에게 맞는 호프·포차가 후보에 하나도 없었다)
    flow.otherConditions.addAll(otherConditions(people, order, flow.conditions));
    // 2026-11-26 모임 시나리오 시험: 활동을 2개만 넘기니 4~6명 모임에서 세 번째 사람의 활동(전시·공방·영화)은
    // 후보 순서에서 늘 뒤로 밀려 세 후보 어디에도 없었다. 후보가 세 개라 활동도 세 개까지 넘긴다.
    // 2026-12-03 활동 세분화(보고서 5.8): 같은 것을 고르면 1점(주인공 2배), 같은 대분류의 다른 것(하위·알아서)을 고른 사람은 0.5점.
    // (클라이밍·볼링·운동 '알아서'를 고른 세 사람은 서로의 운동을 반쯤 바란 것이다)
    final activityScores = countScores((a) => a.preferences.activities, slot: '활동');
    for (final value in activityScores.keys.toList()) {
      final group = ActivityCatalog.groupOf(value)?.name;
      if (group == null) continue;
      for (final a in people) {
        final mine = a.preferences.activities;
        if (!mine.contains(value) && mine.any((m) => ActivityCatalog.groupOf(m)?.name == group)) {
          activityScores[value] = activityScores[value]! + slotWeightOf(a, '활동') * 0.5;
        }
      }
    }
    // 2026-12-03 새 규칙 ④: 코스 1개 방식은 활동도 사람마다 하나씩은 넣는다 (3개 고정이면 4~6명일 때 뒤 사람 활동이 빠졌다)
    flow.activities.addAll(fairTop(
      people,
      activityScores,
      (a) => a.preferences.activities,
      count: everyonesTop ? max(3, min(people.length, 6)) : 3,
    ));
    flow.priorities.addAll(fairTop(
      people,
      countScores((a) => a.preferences.priorities),
      (a) => a.preferences.priorities,
      count: 2,
    ));
    flow.foodTypes
      ..clear()
      ..addAll(topFoods);

    // 합친 취향을 실행 창에 남긴다 (모임 시나리오 시험에서 누구의 취향이 빠졌는지 보려고, 2026-11-26)
    debugPrint('[모임 취향 합치기] 음식 ${flow.foodTypes} · 자리 조건 ${flow.conditions} · 활동 ${flow.activities} · '
        '중요한 것 ${flow.priorities} · 예산 ${flow.budget} · 피할 것 ${flow.avoidFactors} · '
        '못 먹는 것 ${flow.dietaryRestrictions} · 싫은 음식 ${flow.dislikedFoods} · 칸 $order · 걷기 $maxWalkMinutes분');

    final excluded = session.excludedPlaceIds.toSet();
    return (
      flow: flow,
      order: order,
      notice: notice,
      foodsOf: foodsOf,
      tasteOf: tasteOf,
      topFoods: topFoods,
      maxWalkMinutes: maxWalkMinutes,
      walkPenalty: walkPenalty,
      walkAvoided: walkAvoided,
      excluded: excluded,
    );
  }

  /// 사람마다 가장 점수가 높은 값 하나씩 먼저 넣고([people] 순서: 주인공 → 방장 → 응답 순), 남는 자리는 점수 순으로
  /// 채워 [count]개까지 고른다. 점수가 같으면 먼저 나온 사람의 값이 앞선다. (2026-11-25 사용 테스트 G3)
  /// 예: 준호 한식·중식(0.5씩), 소정 분식(1), 주인공 민지 일식·양식(1씩) → [일식, 분식, 한식] (예전: 일식·양식·분식으로 준호 음식이 빠짐)
  static List<String> fairTop(
    List<GroupSurveyAnswer> people,
    Map<String, double> scores,
    List<String> Function(GroupSurveyAnswer) valuesOf, {
    required int count,
  }) {
    // 처음 나온 순서 (동점 정리용)
    final firstSeen = <String, int>{};
    for (final a in people) {
      for (final v in valuesOf(a)) {
        if (scores.containsKey(v)) firstSeen.putIfAbsent(v, () => firstSeen.length);
      }
    }
    int byScore(String x, String y) {
      final c = scores[y]!.compareTo(scores[x]!);
      return c != 0 ? c : (firstSeen[x] ?? 0).compareTo(firstSeen[y] ?? 0);
    }

    final out = <String>[];
    for (final a in people) {
      if (out.length >= count) break;
      final mine = valuesOf(a).where((v) => scores.containsKey(v) && !out.contains(v)).toList()..sort(byScore);
      if (mine.isNotEmpty) out.add(mine.first);
    }
    for (final v in (scores.keys.toList()..sort(byScore))) {
      if (out.length >= count) break;
      if (!out.contains(v)) out.add(v);
    }
    return out;
  }

  /// 방장이 술집(2차) 칸을 골랐는데 [avoid]에 '술자리'가 있으면 [order]의 술집을 카페로 바꾼다.
  /// (카페가 이미 있으면 활동, 그것도 있으면 식사) 바꿨으면 투표 화면에 보일 안내, 아니면 빈 문자열.
  /// 누가 술자리를 피하는지는 밝히지 않는다. [people]이 2명이면 '피하고 싶은 친구가 있어서'라고 하면 누군지 바로 알아서
  /// 이유 없이 바꾼 것만 알린다 (2026-11-25 사용 테스트 G9).
  static String replaceBarSlot(List<String> order, List<String> avoid, {int people = 3}) {
    final at = order.indexOf('술집');
    if (at < 0 || !avoid.contains('술자리')) return '';
    final why = people <= 2 ? '이번 코스는' : '술자리를 피하고 싶은 친구가 있어서';
    final instead = const ['카페', '활동', '식사'].where((s) => !order.contains(s)).firstOrNull;
    if (instead == null) {
      order.removeAt(at);
      return '$why 술집은 빼고 짰어요';
    }
    order[at] = instead;
    final withParticle = switch (instead) { '카페' => '카페로', '식사' => '식사로', _ => '$instead으로' };
    return '$why 술집 대신 $withParticle 짰어요';
  }

  /// 후보 코스에서 누군가의 피하고 싶은 것·못 먹는 음식과 부딪히는 곳 (2026-11-25 사용 테스트 G4·G5).
  /// 모임은 한 사람의 답이라 이런 곳을 빼지 않고 뒤로만 보내서, 남았을 때는 카드에 알려 준다. 누군지는 밝히지 않는다.
  /// [stops]: (칸, 장소, 확인한 정보 한 줄)
  static List<String> cautionsFor(List<(String, KakaoPlace, String)> stops, List<MemberTaste> tastes) {
    final avoid = {for (final t in tastes) ...t.avoid};
    final dietary = [for (final d in {for (final t in tastes) ...t.dietary}) d];
    final out = <String>[];
    void add(String text) {
      if (!out.contains(text)) out.add(text);
    }

    for (final (slot, place, verified) in stops) {
      final category = place.categoryName;
      // 시끄러운 곳을 피한 사람이 모두 이 활동을 직접 골랐으면 알리지 않는다 ([avoidFor])
      final noiseAvoiders = tastes.where((t) => avoidFor(t, slot, category, place.name).contains('시끄러운 곳'));
      if (noiseAvoiders.isNotEmpty && CourseApiService.hitsAvoidWords(category, const ['시끄러운 곳'])) {
        add('시끄러운 곳을 피하고 싶은 친구가 있어요 · ${place.name}');
      }
      if (avoid.contains('웨이팅이 긴 곳') && busyOf(verified)) {
        add('웨이팅을 피하고 싶은 친구가 있어요 · ${place.name}은(는) 웨이팅 후기가 많아요');
      } else if (avoid.contains('사람이 많은 곳') && slot != '활동' && busyOf(verified)) {
        add('붐비는 곳을 피하고 싶은 친구가 있어요 · ${place.name}은(는) 웨이팅 후기가 많아요');
      }
      final clash = CourseApiService.dietarySoftConflict(category, dietary) ??
          CourseApiService.menuDietConflict(place.id, dietary);
      if (clash != null) add('$clash을(를) 못 먹는 친구가 있어요 · ${place.name}은(는) 메뉴를 꼭 확인해 주세요');
    }
    // 못 먹는 음식이 있으면 혼자 코스처럼 메뉴 확인을 한 번 알린다
    if (dietary.isNotEmpty && out.every((c) => !c.contains('못 먹는'))) {
      add('못 먹는 음식이 있는 친구가 있어요. 알레르기 성분은 메뉴에서 직접 확인해 주세요');
    }
    return out;
  }

  /// 코스 기준 이름표
  static const criterionAll = '모두의 취향';
  static const criterionHonoree = '주인공 맞춤';
  static const criterionSituation = '상황 맞춤';
  static const criterionPopular = '요즘 인기';

  /// AI가 기준이 다른 코스를 짠다. 2개 이상 못 만들면 null (점수 계산으로 대신 만든다).
  Future<List<GroupCandidate>?> _buildWithAi({
    required GroupSession session,
    required List<GroupSurveyAnswer> answers,
    required Map<String, String> nicknames,
    required CourseFlowData flow,
    required List<String> order,
    required List<String> Function(GroupSurveyAnswer) foodsOf,
    required MemberTaste Function(GroupSurveyAnswer) tasteOf,
    required double walkPenalty,
    required int maxWalkMinutes,
    required Set<String> excluded,
  }) async {
    final honoree = session.honoreeId;
    final honoreeName = honoree == null ? null : nicknames[honoree];
    // AI에게는 참여자를 이름 대신 번호로 (2026-12-09 개인정보, [MemberAlias]). 답에 나온 번호는 아래에서 이름으로 되돌린다
    final alias = MemberAlias([for (final a in answers) a.userId], nicknames);
    // '기타'면 방장이 적은 말 (적은 말이 없으면 상황 없음). 그 말 속 참여자 이름도 번호로
    final situation = session.situationLabel == null ? null : alias.mask(session.situationLabel!);

    final labels = {
      'A': criterionAll,
      'B': honoreeName != null ? criterionHonoree : criterionSituation,
      'C': criterionPopular,
    };
    final criteria = {
      // 2026-11-26 모임 시나리오 시험: A가 한 사람 취향으로 쏠리고 누가 피한 곳(시끄러운 오락실)까지 들어갔다
      'A': '$criterionAll: 모든 참여자가 만족하고, 크게 아쉬운 사람이 없게. 여러 사람이 고른 음식·자리 조건을 우선. '
          '칸마다 다른 사람의 취향을 챙겨서 한 사람에게 몰리지 않게 하고, 누가 피하고 싶다고 한 곳(예: 시끄러운 곳)은 고르지 마',
      'B': honoreeName != null
          ? '$criterionHonoree: 주인공(${alias.label(honoree!)})의 취향을 가장 먼저 맞추고, 상황(${situation ?? '모임'})에 어울리게'
          : '$criterionSituation: 상황(${situation ?? '모임'})과 메모에 담긴 바람을 가장 먼저 맞추게',
      'C': '$criterionPopular: 리뷰가 많고 최근 블로그 글(협찬 표시 글 제외)이 많은, 사람들이 많이 찾는 검증된 곳 위주 '
          '(후보는 카카오맵 리뷰 ${PlaceInfoService.popularReviews}개 이상이거나 최근 3개월 블로그 ${PlaceInfoService.popularPosts}개 이상인 곳)',
    };

    final members = [for (final a in answers) memberLine(a, foodsOf, alias, honoree)];
    final meeting = '${_meetingLine(session, answers.length, alias)}${_weatherSuffix(flow)}';

    final plan = await _groupAi.planCourses(
      members: members,
      meeting: meeting,
      slots: order,
      criteria: criteria,
      cafeKind: flow.cafeKind,
      // 모두의 자리 조건 중 업종으로 맞추는 것(조용한 바·왁자지껄 등)은 검색어로, 후기로 보는 것은 검색어에 넣지 않게
      extraRules: AiCourseService.conditionQueryRule(flow.conditions, order),
    );
    if (plan == null) return null;
    debugPrint('[모임 기획] ${plan.summary} | '
        '${[for (final c in plan.courses) '${c.id}: ${c.concept} ${c.queries}'].join(' | ')}');

    // 코스마다 동시에: 1번 장소 → 앞 장소 근처에서 다음 칸 (AI ②·③, 칸마다 따로)
    final courses = (List.of(plan.courses)..sort((a, b) => a.id.compareTo(b.id)));
    final builds = await Future.wait([
      for (final c in courses)
        _api.buildGroupCourse(
          data: flow,
          plan: AiCoursePlan(slots: order, queries: c.queries, concept: c.concept),
          // 장소별 이유·코스 소개는 모두에게 보인다. 술을 피하는 사람이 누군지 드러나지 않게 (멤버별 이유와 같은 규칙)
          note: '이 모임 정리: ${plan.summary}\n이 코스의 기준: ${criteria[c.id]}\n참여자:\n${members.join('\n')}\n'
              '추천 이유는 이 코스의 기준과 모임 사람들의 취향에 맞춰 써.\n'
              '술을 피하는 사람이 있어도 누구인지 드러나게 쓰지 마. 술자리 이야기는 쓰지 마.',
          maxWalkMinutes: maxWalkMinutes,
          used: excluded,
          // C '요즘 인기'는 후보를 모으는 기준부터 다르게 (리뷰 수·최근 블로그 글 위주, 인기 기준 넘는 곳만)
          popular: c.id == 'C',
        ),
    ]);

    // 코스끼리 같은 장소가 나오면 뒤 코스는 그 칸의 다음 후보로 바꾼다.
    final seen = <String>{};
    final built = <(String, GroupCourseBuild)>[];
    for (var i = 0; i < courses.length; i++) {
      final b = builds[i];
      if (b == null || b.stops.isEmpty) continue;
      final stops = <GroupBuiltStop>[];
      for (final stop in b.stops) {
        var chosen = stop;
        if (seen.contains(_api.placeKeyOf(stop.place))) {
          final mine = {for (final s in b.stops) _api.placeKeyOf(s.place)};
          final other = (b.alternatives[stop.slot] ?? const <KakaoPlace>[])
              .where((p) => !seen.contains(_api.placeKeyOf(p)) && !mine.contains(_api.placeKeyOf(p)))
              .firstOrNull;
          if (other == null) continue;
          chosen = GroupBuiltStop(slot: stop.slot, place: other, reason: '', verified: '');
        }
        seen.add(_api.placeKeyOf(chosen.place));
        stops.add(chosen);
      }
      if (stops.isEmpty) continue;
      built.add((
        courses[i].id,
        GroupCourseBuild(
          // AI가 쓴 장소별 이유·제목·소개에 번호(m1 …)가 나오면 이름으로 되돌린다 (2026-12-09)
          stops: [
            for (final s in stops)
              GroupBuiltStop(slot: s.slot, place: s.place, reason: alias.restore(s.reason), verified: s.verified),
          ],
          title: alias.restore(b.title),
          summary: alias.restore(b.summary),
          aiGenerated: b.aiGenerated,
          alternatives: b.alternatives,
          options: b.options,
        ),
      ));
    }
    if (built.length < 2) return null;

    // 장소가 다 정해진 뒤, 같은 칸의 확인된 다른 후보로 한 칸씩 바꿔 가장 덜 맞는 사람을 끌어올린다 (2026-11-26)
    final balanced = balance(
      built,
      tastes: {for (final a in answers) a.userId: tasteOf(a)},
      honoreeId: honoree,
      // 바꾼 곳은 실제 길(TMAP)로 다시 확인하지 않으니, 걷는 기준 반경의 85% 안에서만 (길이 돌아가도 기준을 넘지 않게)
      maxHopMeters: (CourseApiService.hopMetersFor(maxWalkMinutes) * 0.85).round(),
      meeting: session.meetingLocation,
      excluded: excluded,
    );
    built
      ..clear()
      ..addAll(balanced);

    final allFoods = {for (final a in answers) ...foodsOf(a)};
    final candidates = <GroupCandidate>[];
    final cautionsById = <String, List<String>>{};
    final fitDetails = <String, Map<String, String>>{};
    for (final (id, b) in built) {
      final times = _api.timeSlotsFor(flow, [for (final s in b.stops) s.slot]);
      final mealPlace = b.stops.where((s) => s.slot == '식사').map((s) => s.place).firstOrNull;
      final food = mealPlace == null ? null : _foodOf(mealPlace, allFoods);
      final walkMinutes = _walkMinutes([for (final s in b.stops) s.place]);
      final stops = [
        for (final s in b.stops)
          (
            slot: s.slot,
            category: s.place.categoryName,
            name: s.place.name,
            price: priceRankOf(s.verified),
            busy: busyOf(s.verified),
            verified: s.verified,
          ),
      ];
      final satisfaction = {
        for (final a in answers) a.userId: memberSatisfaction(tasteOf(a), stops, walkMinutes: walkMinutes),
      };
      final values = satisfaction.values;
      // 누군가의 피할 것·못 먹는 음식과 부딪히는 곳 (G4·G5)
      cautionsById[id] = [
        ...cautionsFor(
          [for (final s in b.stops) (s.slot, s.place, s.verified)],
          [for (final a in answers) tasteOf(a)],
        ),
        // 빠진 칸 때문에 시간이 다시 나뉘었으면 바뀐 시간에도 여는지 (2026-11-25 사용 테스트 S29와 같은 문제)
        if (b.stops.length < order.length) ...await _closedAfterShift(flow, b.stops, times),
      ];
      // 사람마다 무엇이 맞고 아쉬운지 (AI가 만족도 표시와 같은 방향으로 이유를 쓰게, G2)
      fitDetails[id] = {for (final a in answers) a.userId: fitDetail(tasteOf(a), stops)};
      candidates.add(GroupCandidate(
        id: id,
        title: b.title.isNotEmpty ? b.title : '${labels[id]} 코스',
        stops: [
          for (var i = 0; i < b.stops.length; i++)
            _groupStop(
              b.stops[i].place,
              b.stops[i].slot,
              times[i],
              food: b.stops[i].slot == '식사' ? food : null,
              verified: b.stops[i].verified,
              reason: b.stops[i].reason,
            ),
        ],
        satisfaction: satisfaction,
        score: values.reduce((a, b) => a + b) / values.length + values.reduce(min) - walkMinutes / 60 * walkPenalty,
        walkMinutes: walkMinutes,
        summary: b.summary,
        criterion: labels[id]!,
        aiGenerated: b.aiGenerated,
        // 걸어서 갈 만한 곳이 없거나 다 닫아서 빠진 칸 (후보 카드에 보인다)
        slotNote: CourseApiService.missingSlotsNotice(
          [for (final slot in order) if (!b.stops.any((s) => s.slot == slot)) slot],
          maxWalkMinutes,
        ),
      ));
    }

    // (AI) 제목·소개·멤버별 이유. 장소가 다 정해진 뒤(겹친 곳 교체·도보 확인까지) 쓴 것을 먼저 쓴다.
    // (2026-11-25 사용 테스트 G1·G12: 장소를 고르던 AI의 제목은 그 뒤 바뀐 곳을 몰라 "전시로 채운 생일"인데 실제는 오락실이었고,
    //  세 후보 제목이 거의 같았다. 설명 단계는 세 후보를 한꺼번에 보고 쓰니 서로 다르게 쓸 수 있다)
    final texts = await _explain(
      candidates,
      answers,
      nicknames,
      foodsOf,
      session.honoreeId,
      fitDetails: fitDetails,
      flow: flow,
    );
    return [
      for (final c in candidates)
        c.copyWith(
          title: (texts[c.id]?.title ?? '').isNotEmpty ? texts[c.id]!.title : c.title,
          summary: (texts[c.id]?.summary ?? '').isNotEmpty ? texts[c.id]!.summary : c.summary,
          reasons: texts[c.id]?.reasons ?? const {},
          stops: withPlaceLines(c.stops, texts[c.id]),
          cautions: cautionsById[c.id] ?? const [],
        ),
    ];
  }

  /// 후보마다 한 칸을 같은 칸의 확인된 다른 후보(AI에게 보여 준 후보)로 바꿔서 덜 맞는 사람을 끌어올린다.
  /// 2026-11-26 모임 시나리오 시험(2~6명 16개 모임): '모두의 취향' 코스가 한 사람에게 쏠려 16개 중 6개 모임에서
  /// 세 후보 중 가장 불공평했고(예: 미식가 0.15 · 가성비 1.0), 7개 모임에서 세 후보 어디에서도 0.5를 못 넘는 사람이 있었다.
  /// - A(모두의 취향): 최저 만족도가 0.05 넘게 오르면 바꾼다 (최대 2칸)
  /// - B·C: 최저 만족도가 0.1 넘게 오를 때만 한 칸 (B가 주인공 맞춤이면 주인공 만족도가 떨어지지 않을 때만)
  /// - 그래도 세 후보 어디에서도 0.5 미만인 사람이 있으면 C(주인공이 없으면 B도)에서 그 사람이 0.15 넘게 오르는 칸을
  ///   한 번 바꾼다 (그 후보의 최저 만족도가 0.05 넘게 떨어지지 않을 때만, 후보마다 한 번)
  /// 바꾸는 곳은 앞뒤 장소와 직선으로 [maxHopMeters] 안(1번 칸은 만나는 곳에서도), 다른 후보·빠진 장소와 겹치지 않는 곳만.
  /// 바꾼 곳의 AI 이유는 비우고, 제목·소개·멤버별 이유는 이 뒤에 장소를 보고 다시 쓴다.
  static List<(String, GroupCourseBuild)> balance(
    List<(String, GroupCourseBuild)> built, {
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required int maxHopMeters,
    SelectedLocation? meeting,
    Set<String> excluded = const {},
  }) {
    if (tastes.isEmpty) return built;
    String key(KakaoPlace p) => p.id.isNotEmpty ? p.id : p.name;
    double meters(double ax, double ay, double bx, double by) {
      const earth = 6371000.0;
      double rad(double deg) => deg * pi / 180;
      final dLat = rad(by - ay);
      final dLng = rad(bx - ax);
      final h = sin(dLat / 2) * sin(dLat / 2) + cos(rad(ay)) * cos(rad(by)) * sin(dLng / 2) * sin(dLng / 2);
      return 2 * earth * asin(sqrt(h));
    }

    Map<String, double> satOf(List<GroupBuiltStop> stops) {
      var walked = 0.0;
      for (var i = 1; i < stops.length; i++) {
        final a = stops[i - 1].place;
        final b = stops[i].place;
        if (a.x != 0 && b.x != 0) walked += meters(a.x, a.y, b.x, b.y);
      }
      final list = [
        for (final s in stops)
          (
            slot: s.slot,
            category: s.place.categoryName,
            name: s.place.name,
            price: priceRankOf(s.verified),
            busy: busyOf(s.verified),
            verified: s.verified,
          ),
      ];
      return {
        for (final e in tastes.entries) e.key: memberSatisfaction(e.value, list, walkMinutes: (walked / 67).round()),
      };
    }

    double low(Map<String, double> s) => s.values.reduce(min);
    double mean(Map<String, double> s) => s.values.reduce((a, b) => a + b) / s.length;

    final result = List.of(built);
    final used = {
      ...excluded,
      for (final (_, b) in built)
        for (final s in b.stops) key(s.place),
    };

    // 칸 [k]를 [option]으로 바꾼 코스 (걷는 거리 기준을 넘거나 이미 쓴 곳이면 null)
    List<GroupBuiltStop>? swap(List<GroupBuiltStop> stops, int k, AiCandidate option) {
      final p = option.place;
      if (used.contains(key(p)) || p.x == 0) return null;
      bool near(KakaoPlace a) => a.x == 0 || meters(a.x, a.y, p.x, p.y) <= maxHopMeters;
      if (k > 0 && !near(stops[k - 1].place)) return null;
      if (k + 1 < stops.length && !near(stops[k + 1].place)) return null;
      if (k == 0 && meeting != null && meters(meeting.x, meeting.y, p.x, p.y) > max(700, maxHopMeters)) return null;
      return [
        for (var i = 0; i < stops.length; i++)
          i == k ? GroupBuiltStop(slot: stops[i].slot, place: p, reason: '', verified: option.info) : stops[i],
      ];
    }

    // [index] 후보에서 [ok]인 바꾸기 중 [score]가 가장 큰 것 (없으면 null)
    List<GroupBuiltStop>? bestSwap(
      int index,
      double Function(Map<String, double> after) score,
      bool Function(Map<String, double> before, Map<String, double> after) ok,
    ) {
      final b = result[index].$2;
      final before = satOf(b.stops);
      List<GroupBuiltStop>? best;
      var bestScore = double.negativeInfinity;
      for (var k = 0; k < b.stops.length; k++) {
        for (final option in b.options[b.stops[k].slot] ?? const <AiCandidate>[]) {
          final next = swap(b.stops, k, option);
          if (next == null) continue;
          final after = satOf(next);
          if (!ok(before, after)) continue;
          final s = score(after);
          if (s > bestScore) {
            bestScore = s;
            best = next;
          }
        }
      }
      return best;
    }

    void apply(int index, List<GroupBuiltStop> stops, String why) {
      final (id, b) = result[index];
      for (final s in b.stops) {
        used.remove(key(s.place));
      }
      for (final s in stops) {
        used.add(key(s.place));
      }
      final changed = [
        for (var i = 0; i < stops.length; i++)
          if (key(stops[i].place) != key(b.stops[i].place)) '${b.stops[i].place.name} → ${stops[i].place.name}',
      ];
      debugPrint('[모임 균형] $id $why: ${changed.join(', ')}');
      result[index] = (id, b.withStops(stops));
    }

    // 1. 후보마다 가장 덜 맞는 사람을 끌어올린다
    for (var index = 0; index < result.length; index++) {
      final id = result[index].$1;
      final honoree = id == 'B' && honoreeId != null && tastes.containsKey(honoreeId) ? honoreeId : null;
      final gain = id == 'A' ? 0.05 : 0.1;
      for (var t = 0; t < (id == 'A' ? 2 : 1); t++) {
        final next = bestSwap(
          index,
          (after) => low(after) + 0.01 * mean(after),
          (before, after) =>
              low(after) >= low(before) + gain && (honoree == null || after[honoree]! >= before[honoree]! - 1e-9),
        );
        if (next == null) break;
        apply(index, next, '가장 덜 맞는 사람 올리기');
      }
    }

    // 2. 세 후보 어디에서도 0.5 미만인 사람을 C(주인공이 없으면 B도)에서 한 번씩 챙긴다
    final touched = <String>{};
    for (var t = 0; t < tastes.length; t++) {
      final sats = [for (final (_, b) in result) satOf(b.stops)];
      double bestFor(String u) => sats.map((s) => s[u] ?? 0).reduce(max);
      final left = [for (final u in tastes.keys) if (bestFor(u) < 0.5) u]
        ..sort((a, b) => bestFor(a).compareTo(bestFor(b)));
      var helped = false;
      for (final u in left) {
        for (final id in ['C', if (honoreeId == null) 'B']) {
          final index = result.indexWhere((e) => e.$1 == id);
          if (index < 0 || touched.contains(id)) continue;
          final next = bestSwap(
            index,
            (after) => after[u]! + 0.01 * mean(after),
            (before, after) => after[u]! >= before[u]! + 0.15 && low(after) >= low(before) - 0.05,
          );
          if (next == null) continue;
          apply(index, next, '아쉬운 사람 챙기기');
          touched.add(id);
          helped = true;
          break;
        }
        if (helped) break;
      }
      if (!helped) break;
    }
    return result;
  }

  /// 빠진 칸 때문에 시간이 당겨지거나 늘어난 장소가 바뀐 시간([times])에 문을 닫는지. 닫으면 후보 카드의 주의 문구.
  /// (영업시간을 아는 곳만 본다. 혼자 코스는 [CourseApiService]가 다른 곳으로 바꾸고, 모임은 투표로 고르니 알려만 준다)
  Future<List<String>> _closedAfterShift(
    CourseFlowData flow,
    List<GroupBuiltStop> stops,
    List<String> times,
  ) async {
    final out = <String>[];
    for (var i = 0; i < stops.length && i < times.length; i++) {
      final info = await PlaceInfoService().lookup(stops[i].place);
      if (info == null || !PlaceInfoService.hoursKnown(info)) continue;
      final at = _api.visitTimeFor(flow, times[i]);
      if (!info.isOpenFor(at, stayMinutes: CourseApiService.stayMinutesOf(times[i]))) {
        out.add('${stops[i].place.name}은(는) ${times[i]}에 문을 닫았을 수 있어요. 가기 전에 영업시간을 확인해 주세요');
      }
    }
    return out;
  }

  /// 만족도 표시 (투표 화면 GroupVoteSection과 같은 기준: 0.9 이상 잘 맞아요, 0.5 이상 괜찮아요, 그 밑 조금 아쉬워요)
  static String fitLabel(double value) => value >= 0.9 ? '잘 맞아요' : (value >= 0.5 ? '괜찮아요' : '조금 아쉬워요');

  /// 한 사람에게 이 코스의 무엇이 맞고 무엇이 아쉬운지 (AI가 표시와 같은 방향으로 이유를 쓰게 넘긴다, G2)
  /// 예: "음식 안 맞음(원하는 것 한식·중식), 활동 맞음"
  /// 활동 칸 장소가 이 사람이 고른 활동에 얼마나 맞는지 (2026-12-03 활동 세분화, 보고서 5.8 '같은 하위 1, 같은 대분류 0.5'):
  /// 고른 것(대분류 '알아서'·하위)에 맞으면 1, 고른 하위와 같은 대분류의 다른 하위면 0.65(맞음 1과 안 맞음 0.3의 가운데), 아니면 0.3
  /// '잠깐' 하위(셀프사진관·인형뽑기·가챠)도 고른 그대로 본다: 셀프사진관을 고른 사람에게 타로카페는 '비슷함'이지 '맞음'이 아니다
  /// (2026-12-07 사용자 요청: 고른 취향을 다른 것으로 바꿔 세지 않는다. 그 전 G1에서는 대분류로 바꿔 '맞음'으로 셌다)
  static double activityFit(List<String> chosen, String category, String name) {
    if (chosen.any((a) => ActivityCatalog.matchesValue(a, category, name))) return 1.0;
    if (chosen.any((a) => ActivityCatalog.groupOf(a)?.matches(category, name) ?? false)) return 0.65;
    return 0.3;
  }

  /// [fitDetail]에서 맞은 것 말고 코스에 없는 것을 알리는 말 (예: '활동 맞음(코스에 없는 것 소품샵)')
  static const absentMark = '코스에 없는 것';

  /// 마감에 요청이 반영된 사람의 [fitDetail] 앞에 붙는 말 (예: '직접 요청해서 바꾼 칸 식사·활동, 음식 안 맞음(…)')
  static const requestedMark = '직접 요청해서 바꾼 칸';

  /// 요청이 반영된 칸([slots])이 있으면 [detail] 앞에 '직접 요청해서 바꾼 칸 식사·활동'을 붙인다 (칸은 코스 순서대로).
  /// 만족도는 요청한 칸을 맞는 것으로 세니, AI가 그 칸을 아쉽다고 쓰지 않게 함께 알린다 (2026-12-09).
  static String withRequested(String detail, Set<String>? slots) {
    if (slots == null || slots.isEmpty) return detail;
    const order = ['식사', '카페', '활동', '술집'];
    final sorted = [...order.where(slots.contains), ...slots.where((s) => !order.contains(s))];
    final head = '$requestedMark ${sorted.join('·')}';
    return detail.isEmpty ? head : '$head, $detail';
  }

  /// [requested]: 마감에 이 사람 요청이 반영된 칸. 그 칸은 설문 취향과 견준 말(음식·활동·자리 조건)을 빼고
  /// '직접 요청해서 바꾼 칸 …'만 쓴다 (만족도도 그 칸을 맞는 것으로 센다. 2026-12-09: 양보해서 요청한 유진에게
  /// '음식 안 맞음'이 같이 가서 AI가 '잘 맞아요' 아래 "음식이 안 맞아요"라고 썼다).
  static String fitDetail(MemberTaste taste, List<SatisfactionStop> stops, {Set<String> requested = const {}}) {
    final parts = <String>[if (requested.isNotEmpty) withRequested('', requested)];
    final meal = requested.contains('식사') ? null : stops.where((s) => s.slot == '식사').firstOrNull;
    if (meal != null && taste.foods.isNotEmpty) {
      // 2026-12-08: 1순위가 아닌 음식이 맞으면 몇 순위인지, 같은 갈래의 다른 종류면 '비슷함'
      final food = matchedFood(taste.foods, meal.category, meal.name);
      final level = food == null ? null : FoodCatalog.levelOf(taste.foods, food);
      final wanted = FoodCatalog.describe(taste.foods, withRank: false, separator: '·', limit: 3);
      parts.add(food != null
          ? (level != null && level > 1 && FoodCatalog.isKnown(food) ? '음식 맞음($level순위)' : '음식 맞음')
          : FoodCatalog.sameGroupOther(taste.foods, meal.category, meal.name)
              ? '음식 비슷함(원하는 것 $wanted)'
              : '음식 안 맞음(원하는 것 $wanted)');
    }
    final activity = requested.contains('활동') ? null : stops.where((s) => s.slot == '활동').firstOrNull;
    if (activity != null && taste.activities.isNotEmpty) {
      final fit = activityFit(taste.activities, activity.category, activity.name);
      final wanted = taste.activities.take(2).join('·');
      // 여러 개 고른 사람은 맞은 것 말고 나머지가 코스에 없다는 것도 (2026-12-09: 방탈출 코스인데 AI가 "소품샵도 좋아요"라고 썼다)
      final absent = [
        for (final a in taste.activities)
          if (!ActivityCatalog.matchesValue(a, activity.category, activity.name)) a,
      ];
      parts.add(fit >= 1
          ? (absent.isEmpty ? '활동 맞음' : '활동 맞음($absentMark ${absent.join('·')})')
          : (fit > 0.3 ? '활동 비슷함(원하는 것 $wanted)' : '활동 안 맞음(원하는 것 $wanted)'));
    }
    // 자리 조건: 조건마다 맞음 / 안 맞음 / 모름 (모름은 후기가 없다는 뜻. AI가 '조건이 맞아요'라고 지어내지 않게)
    final notes = conditionNotes(taste, [for (final s in stops) if (!requested.contains(s.slot)) s]);
    if (notes.isNotEmpty) parts.add('자리 조건 ${notes.join('·')}');
    if (stops.any((s) => _bothers(taste, s))) parts.add('피하고 싶은 것·못 먹는 것에 걸리는 곳 있음');
    return parts.join(', ');
  }

  /// AI에게 보여 줄 후보 코스의 장소 줄: '12:00 식사 A → (대중교통으로 이동) 15:30 술집 C'.
  /// 앞 장소에서 탈것으로 가는 곳에만 표시를 붙인다 (2026-12-05, 화면과 같은 기준 GroupSession.walkLimit, 걷기만이면 없음)
  static String stopsLine(List<GroupStop> stops, TransportMode mode) => [
        for (var i = 0; i < stops.length; i++)
          '${i > 0 && _rideBetween(mode, stops[i - 1], stops[i]) ? '(${AiCourseService.rideMark(mode)}) ' : ''}'
              '${stops[i].timeRange.split('~').first.trim()} ${stops[i].category} ${stops[i].name}',
      ].join(' → ');

  static bool _rideBetween(TransportMode mode, GroupStop a, GroupStop b) =>
      a.x != null &&
      a.y != null &&
      b.x != null &&
      b.y != null &&
      RideLegs.isRide(mode, TransportRules.walkLimit(), (a.x!, a.y!), (b.x!, b.y!));

  /// (AI) 후보마다 제목·한 줄 소개·멤버별 이유. 실패하면 빈 결과.
  /// [fitDetails]: 후보 id → (userId → 무엇이 맞고 아쉬운지). 있으면 만족도 표시와 함께 AI에게 넘긴다 (G2)
  /// [flow]: 합친 모임 조건 (시간대·누구와에 맞는 말투, G12)
  /// [checkDetails]: AI가 쓴 문장을 확인할 때 쓸 사실 (없으면 [fitDetails]). 마감 뒤에는 AI에게 넘긴 것과 다르다.
  Future<Map<String, GroupCandidateText>> _explain(
    List<GroupCandidate> candidates,
    List<GroupSurveyAnswer> answers,
    Map<String, String> nicknames,
    List<String> Function(GroupSurveyAnswer) foodsOf,
    String? honoreeId, {
    Map<String, Map<String, String>> fitDetails = const {},
    Map<String, Map<String, String>> checkDetails = const {},
    CourseFlowData? flow,
    List<GroupPoolPlace>? activityOptions,
  }) async {
    final facts = {...fitDetails, ...checkDetails};
    String fitOf(GroupCandidate c, String userId, double value) {
      final detail = fitDetails[c.id]?[userId] ?? '';
      return '${fitLabel(value)}${detail.isEmpty ? '' : ': $detail'}';
    }

    final mode = flow?.transportMode ?? TransportMode.walk;
    // 참여자는 이름 대신 번호로 보내고, 답에 나온 번호는 explainCandidates가 이름으로 되돌린다 (2026-12-09 개인정보)
    final alias = MemberAlias([for (final a in answers) a.userId], nicknames);
    final texts = await _groupAi.explainCandidates(
      candidates: {
        for (final c in candidates)
          c.id: '${c.criterion.isEmpty ? '' : '[기준: ${c.criterion}] '}'
              '${stopsLine(c.stops, mode)}'
              ' / 도보 ${c.walkMinutes}분'
              ' / 사람별 표시 ${c.satisfaction.entries.map((e) => '${alias.label(e.key)} ${e.value.toStringAsFixed(1)}'
                  '(${fitOf(c, e.key, e.value)})').join(', ')}',
      },
      wordingRules: flow == null ? '' : AiCourseService.wordingRules(flow),
      members: {
        for (final a in answers)
          a.userId: [
            if (foodsOf(a).isNotEmpty) '음식 ${FoodCatalog.describe(foodsOf(a), separator: ', ')}',
            if (a.preferences.conditions.isNotEmpty) '자리 조건 ${PlaceConditions.describeShown(a.preferences.conditions)}',
            if (a.preferences.activities.isNotEmpty) '활동 ${a.preferences.activities.join(', ')}',
            if (a.preferences.priorities.isNotEmpty) '중요한 것 ${a.preferences.priorities.join(', ')}',
            // 2026-12-09 칸 순위: 1순위 칸이 맞으면 AI가 그 점을 먼저 쓰게 (예: "가장 중요하게 고른 식사를 일식으로 맞췄어요")
            if (a.slotRanks.isNotEmpty) '중요한 칸 순서 ${a.slotRanks.join(' > ')}',
            if (a.note.trim().isNotEmpty) '메모 "${alias.mask(a.note.trim())}"',
            if (a.userId == honoreeId) '오늘의 주인공',
          ].join(' / '),
      },
      alias: alias,
      places: placesOf(candidates),
    );
    // 2026-12-08 시연 시나리오 점검 D14: AI가 오락실 코스에 "소품샵을 방문해요"라고 썼다. 그 사람이 원했는데 코스에 없는 것을
    // 있는 것처럼 쓴 이유는 확인한 사실(맞는 칸)로 만든 문장으로 바꾼다.
    return {
      for (final c in candidates)
        if (texts[c.id] case final text?)
          c.id: GroupCandidateText(
            // 제목·소개가 코스에 없는 음식·활동을 말하면 쓰지 않는다 (빈 값이면 코드가 만든 기본 제목, 소개 없음)
            title: claimsMissing(text.title, _missingOf(c, answers, foodsOf, facts)) ? '' : text.title,
            summary: claimsMissing(text.summary, _missingOf(c, answers, foodsOf, facts)) ? '' : text.summary,
            reasons: {
              for (final e in text.reasons.entries)
                e.key: _checked(e.key, e.value, c, answers, foodsOf, facts[c.id]?[e.key], activityOptions),
            },
            placeLines: text.placeLines,
          ),
    };
  }

  /// AI에게 장소 한 줄 소개를 쓰게 넘길 장소 정보: 이름 → '업종 / 별점 / 확인한 정보(후기 일부)' (2026-12-10).
  /// 개인 정보는 없다 (가게 정보만).
  static Map<String, String> placesOf(List<GroupCandidate> candidates) {
    final places = <String, String>{};
    for (final c in candidates) {
      for (final s in c.stops) {
        if (places.containsKey(s.name)) continue;
        final kind = s.info.split(RegExp(r'[·•]')).first.split('>').last.trim();
        final checked = s.verified.length > 160 ? '${s.verified.substring(0, 160)}…' : s.verified;
        places[s.name] = [
          '${s.category}${kind.isEmpty ? '' : ' ($kind)'}',
          if (checked.isNotEmpty) checked,
        ].join(' / ');
      }
    }
    return places;
  }

  /// 코스 카드에 보일 장소 한 줄을 AI가 쓴 소개로 (못 썼으면 원래 값 그대로, 2026-12-10)
  static List<GroupStop> withPlaceLines(List<GroupStop> stops, GroupCandidateText? text) => [
        for (final s in stops)
          if ((text?.placeLines[s.name] ?? '').isNotEmpty) s.withReason(text!.placeLines[s.name]!) else s,
      ];

  static List<String> _missingOf(GroupCandidate c, List<GroupSurveyAnswer> answers,
      List<String> Function(GroupSurveyAnswer) foodsOf, Map<String, Map<String, String>> fitDetails) {
    final details = fitDetails[c.id];
    if (details == null) return const [];
    return missingForAll(details, {for (final a in answers) a.userId: (foodsOf(a), a.preferences.activities)});
  }

  static String _checked(String userId, String reason, GroupCandidate c, List<GroupSurveyAnswer> answers,
      List<String> Function(GroupSurveyAnswer) foodsOf, String? detail, List<GroupPoolPlace>? activityOptions) {
    final a = answers.where((a) => a.userId == userId).firstOrNull;
    if (a == null || detail == null) return reason;
    final wanted = a.preferences.activities;
    // 활동 칸 후보(평점·리뷰 기준을 넘겨 남은 곳) 중 이 사람의 활동에 맞는 곳이 있었는지. 후보를 모르면 null
    final nearby = activityOptions == null || wanted.isEmpty
        ? null
        : activityOptions.any((p) => activityFit(wanted, p.categoryName, p.name) >= 1);
    return checkedReason(reason, detail, c.stops,
        foods: foodsOf(a), activities: wanted, satisfaction: c.satisfaction[userId], activityNearby: nearby);
  }

  /// '매우 비쌈'(1인 10만원~ 등) 후보를 뺀다. 그런 곳만 있으면 그대로 둔다 (칸이 비지 않게).
  /// 모임에서 아무도 예산 '5만원~'을 고르지 않았을 때 쓴다 (2026-12-08 시연 시나리오 점검 P06: 예산을 안 고른 친구 모임에
  /// 파인다이닝 시그니엘 비채나가 뽑혔다).
  static List<GroupPoolPlace> withoutVeryExpensive(List<GroupPoolPlace> places) {
    final kept = [for (final p in places) if (priceRankOf(p.verified) != 4) p];
    return kept.isEmpty ? places : kept;
  }

  /// 활동 칸이 아무도 고르지 않은 곳이면 왜 그런지 한 줄 (2026-12-08 시연 시나리오 점검 D14: 평일 19시 시작이라
  /// 21시쯤 활동 칸에는 전시·소품샵이 다 닫아서 오락실이 들어갔는데 아무 말이 없었다). 누가 고른 활동에 맞으면 빈 문자열.
  /// [options]: 활동 칸 후보 (주면 맞는 곳이 있었는데 빠진 것인지 가려서 이유를 바꾼다. 2026-12-08 광화문 모임:
  /// 노래방 3곳이 후보에 있었는데 '여는 곳을 찾지 못해서'라고 해서 사실과 달랐다)
  static String unmatchedActivityNotice(
    List<GroupPoolPlace> course,
    Map<String, MemberTaste> tastes, {
    List<GroupPoolPlace> options = const [],
  }) {
    final act = course.where((p) => p.slot == '활동').firstOrNull;
    final wanted = {for (final t in tastes.values) ...t.activities};
    if (act == null || wanted.isEmpty) return '';
    bool fits(GroupPoolPlace p) =>
        tastes.values.any((t) => t.activities.isNotEmpty && activityFit(t.activities, p.categoryName, p.name) >= 1);
    if (fits(act)) return '';
    final instead = '대신 ${act.name}${_eulReul(act.name)} 넣었어요';
    final matching = [for (final p in options) if (!GroupConsensus.samePlace(p, act) && fits(p)) p];
    if (matching.isEmpty) {
      // 2026-12-10: 모임은 평점·리뷰 기준에 못 미치는 곳을 후보에서 빼므로, 맞는 곳이 있었어도 믿을 만하지 않아 빠졌을 수 있다
      return '고른 활동(${wanted.take(3).join('·')})은 그 시간에 걸어갈 거리에서 리뷰 많고 평 좋은 곳을 찾지 못해서, $instead';
    }
    final names = matching.take(2).map((p) => p.name).join('·');
    final bothered = matching.every((p) {
      final stop = GroupConsensus.stopOf(p);
      return tastes.values.any((t) => _bothers(t, stop));
    });
    if (bothered) {
      return '고른 활동에 맞는 곳($names)은 누군가 피하고 싶은 것에 걸려서, $instead';
    }
    return '고른 활동에 맞는 곳($names)도 있었지만 걷는 거리와 모두의 취향을 함께 맞추느라, $instead';
  }

  /// AI가 쓴 사람별 이유가 사실([fitDetail])과 어긋나면 사실로 만든 문장으로 바꾼다 (맞으면 그대로).
  /// 어긋남: 원했지만 코스에 없는 음식·활동([fitDetail]의 '안 맞음'·'비슷함'·'코스에 없는 것')을 아쉽다는 말 없이 쓴 경우,
  /// 화면 표시([satisfaction])와 반대로 아쉽다고 쓴 경우 (2026-12-09 시연 시나리오: 양보해서 식사·활동을 요청한 유진이
  /// '잘 맞아요' 아래 "원하는 양식과 전시가 아니라서 조금 아쉬워요", 방탈출로 바뀐 코스에 하린 "소품샵도 즐겨요")
  static String checkedReason(
    String reason,
    String detail,
    List<GroupStop> stops, {
    required List<String> foods,
    required List<String> activities,
    double? satisfaction,
    bool? activityNearby,
  }) {
    final missing = <String>[
      if (detail.contains('음식 안 맞음') || detail.contains('음식 비슷함')) ...foods,
      if (detail.contains('활동 안 맞음') || detail.contains('활동 비슷함'))
        for (final a in activities) ...a.split('·'),
      ...absentOf(detail),
    ].where((w) => w.length >= 2).toList();
    String? nameOf(String slot) => stops.where((s) => s.category == slot).firstOrNull?.name;
    final meal = nameOf('식사'), act = nameOf('활동');
    // 2026-12-10 사용자 요청 ("아쉽다는 쪽 말고 '뭐 없어서 ~로 대체했어요' 이런 식으로 사람별 이유에"):
    // 고른 활동이 코스에 없으면 AI 문장 대신 무엇을 왜 무엇으로 대신했는지 쓴다.
    // 활동 칸을 직접 요청해서 바꾼 사람은 빼고 (그 사람은 요청한 대로 바뀐 것이다)
    final actSwap = detail.contains('활동 안 맞음') &&
        act != null &&
        activities.isNotEmpty &&
        !requestedOf(detail).contains('활동');
    if (!actSwap && !claimsMissing(reason, missing) && !contradictsLabel(reason, satisfaction)) return reason;
    // 직접 요청해서 바꾼 칸이 있으면 그 말이 먼저 (그 사람이 '잘 맞아요'인 까닭)
    final requested = [
      for (final s in requestedOf(detail))
        if (stops.any((st) => st.category == s)) s,
    ];
    if (requested.isNotEmpty) return '직접 요청한 대로 ${requested.join('·')}${_eulReul(requested.last)} 바꿨어요.';
    if (actSwap) {
      final wanted = activities.take(2).join('·');
      // 맞는 곳이 후보에 없었으면 '없어서', 있었는데 다른 곳이 뽑혔거나 후보를 모르면 '함께 맞추느라'
      final why = activityNearby == false ? '걸어갈 거리에 리뷰 많고 평 좋은 곳이 없어서' : '모두의 취향과 걷는 거리를 함께 맞추느라';
      final swap = '$wanted${VisitRules.topic(wanted)} $why $act${VisitRules.ro(act)} 대신했어요.';
      if (detail.contains('음식 맞음') && meal != null) return '고른 음식에 맞춰 $meal${_eulReul(meal)} 넣었고, $swap';
      return swap;
    }
    if (detail.contains('음식 맞음') && meal != null) return '고른 음식에 맞춰 $meal${_eulReul(meal)} 넣었어요.';
    if (detail.contains('활동 맞음') && act != null) return '하고 싶은 활동에 맞춰 $act${_eulReul(act)} 넣었어요.';
    final cond = RegExp(r'자리 조건 ([^,]*?) 맞음').firstMatch(detail)?.group(1);
    if (cond != null) return '원한 자리 조건($cond)에 맞는 곳을 넣었어요.';
    // '괜찮아요'·'잘 맞아요'면 아쉽다고 끝내지 않는다 (표시와 반대가 되니)
    if ((satisfaction ?? 0) >= 0.5) {
      if (detail.contains('음식 비슷함') && meal != null) return '고른 음식과 비슷한 $meal${_eulReul(meal)} 넣었어요.';
      if (detail.contains('활동 비슷함') && act != null) return '하고 싶은 활동과 비슷한 $act${_eulReul(act)} 넣었어요.';
      return '모두의 취향을 함께 맞춘 코스예요.';
    }
    return '원하는 것을 다 넣진 못해서 조금 아쉬워요.';
  }

  /// 화면 표시와 반대로 쓴 이유: '잘 맞아요'(0.9 이상)인데 아쉽다·안 맞는다고 하거나, '괜찮아요'(0.5 이상)인데 가장 낮은
  /// 표시의 말 '조금 아쉬워요'를 쓴 경우. [satisfaction]을 모르면 보지 않는다.
  /// (2026-12-09: '잘 맞아요' 유진에게 "직접 요청해서 식사와 활동을 바꿨지만 음식이 안 맞아요")
  static bool contradictsLabel(String reason, double? satisfaction) {
    if (satisfaction == null || satisfaction < 0.5) return false;
    if (satisfaction < 0.9) return reason.contains('조금 아쉬워');
    return const ['아쉬', '안 맞', '맞지 않', '맞진 않', '맞지는 않'].any(reason.contains);
  }

  /// [fitDetail]의 '코스에 없는 것 소품샵·전시' → [소품샵, 전시] (골랐지만 코스에 없는 활동)
  static List<String> absentOf(String detail) => [
        for (final m in RegExp('$absentMark ([^)]*)\\)').allMatches(detail))
          for (final w in m.group(1)!.split('·'))
            if (w.trim().isNotEmpty) w.trim(),
      ];

  /// [withRequested]가 붙인 '직접 요청해서 바꾼 칸 식사·활동' → [식사, 활동]
  static List<String> requestedOf(String detail) {
    final m = RegExp('$requestedMark ([^,]*)').firstMatch(detail);
    if (m == null) return const [];
    return [for (final s in m.group(1)!.split('·')) if (s.trim().isNotEmpty) s.trim()];
  }

  /// [text]가 [missing](코스에 없는 음식·활동) 중 하나를 '있는 것처럼' 말하는지. 그 말이 든 마디(그 말부터 '지만'·쉼표·마침표까지)에
  /// 아쉽다·없다·아니다 같은 말이 없으면 있는 것처럼 말한 것으로 본다 ("일식은 아니지만 소품샵 구경을 하며"의 소품샵).
  static bool claimsMissing(String text, List<String> missing) {
    const sorry = ['아쉬', '없', '아니', '아닌', '못', '대신', '빠', '않', '다음'];
    final clauseEnd = RegExp(r'지만|[,.!?]|는데');
    for (final word in missing) {
      for (var at = text.indexOf(word); at >= 0; at = text.indexOf(word, at + word.length)) {
        final rest = text.substring(at);
        final end = clauseEnd.firstMatch(rest)?.end ?? rest.length;
        final clause = rest.substring(0, end);
        if (!sorry.any(clause.contains)) return true;
      }
    }
    return false;
  }

  /// 코스에 아무에게도 없는 음식·활동: 고른 사람 모두 [fitDetail]에서 그 칸이 '맞음'이 아닌 것 (제목·소개 확인용)
  static List<String> missingForAll(
      Map<String, String> details, Map<String, (List<String>, List<String>)> wants) {
    final present = <String>{};
    final all = <String>{};
    for (final e in wants.entries) {
      final detail = details[e.key] ?? '';
      final (foods, activities) = e.value;
      all.addAll(foods);
      for (final a in activities) {
        all.addAll(a.split('·'));
      }
      if (detail.contains('음식 맞음')) present.addAll(foods);
      if (detail.contains('활동 맞음')) {
        // 여러 개 고른 사람은 코스에 실제로 있는 것만 (방탈출이 맞아도 같이 고른 소품샵은 없는 것, 2026-12-09)
        final absent = absentOf(detail).toSet();
        for (final a in activities) {
          present.addAll(a.split('·').where((w) => !absent.contains(w)));
        }
      }
    }
    return [for (final w in all) if (w.length >= 2 && !present.contains(w)) w];
  }

  static String _eulReul(String word) {
    final last = word.isEmpty ? 0 : word.codeUnitAt(word.length - 1);
    if (last < 0xAC00 || last > 0xD7A3) return '을(를)';
    return (last - 0xAC00) % 28 == 0 ? '를' : '을';
  }

  /// 후보 코스 안의 장소 하나 (짧은 업종 · 주소)
  GroupStop _groupStop(
    KakaoPlace place,
    String category,
    String timeRange, {
    String? food,
    String verified = '',
    String reason = '',
  }) {
    final segments = place.categoryName.split('>').map((s) => s.trim());
    final address = place.roadAddressName.isNotEmpty ? place.roadAddressName : place.addressName;
    return GroupStop(
      category: category,
      timeRange: timeRange,
      name: place.name,
      info: '${segments.isEmpty ? category : segments.last} · $address',
      placeId: _placeKey(place),
      placeUrl: place.placeUrl,
      x: place.x == 0 ? null : place.x,
      y: place.y == 0 ? null : place.y,
      foodType: food,
      verified: verified,
      reason: reason,
    );
  }

  /// 식당의 업종에서 참여자들이 고른 음식 중 맞는 것 (만족도 계산용). 모르면 null
  String? _foodOf(KakaoPlace place, Set<String> foods) {
    for (final food in foods) {
      if (FoodCatalog.matches(food, place.categoryName, place.name)) return food;
    }
    return null;
  }

  /// 참여자 한 명이 이 코스에 얼마나 만족할지 (0~1). docs/specs/group_recommend.md "만족도"
  /// 설문에서 답한 항목만 본다 (답하지 않은 항목은 점수에 넣지 않는다).
  /// - 음식 (식사 칸) 0.4 · 하고 싶은 활동 (활동 칸) 0.25 · 자리 조건 0.2 · 걷기 싫음 0.15
  ///   (2026-12-03 설문 바꾸기 3단계: 분위기 대신 칸별 자리 조건, [conditionScore])
  /// - 못 먹는 것·피하고 싶은 것에 걸리는 장소가 있으면 장소마다 절반으로 깎는다.
  /// - 답한 항목이 하나도 없으면 0.6 (특별한 취향 없음)
  /// 모임 의견 받기에서 바꾸자고 한 사람도 이 값 그대로 본다 (2026-12-03 새 규칙: 그 칸을 '맞음(1)'으로 올려 보던 가정은
  /// 시뮬레이션에서 다른 친구를 더 아쉽게 만들어 뺐다. GroupConsensus.satisfactionOf)
  /// [wanted]: 이 사람이 'AI에게 수정 요청하기'로 바꿔 달라고 해서 반영된 칸 (2026-12-07). 그 칸은 이 사람에게 '맞는 곳'으로 센다
  /// (식사·활동은 맞음 1, 그 밖의 칸은 자리 조건 몫을 맞음 쪽으로). 내가 요청한 곳 때문에 내 만족도가 내려가지 않게,
  /// 그 칸이 거슬리는 곳([_bothers])이어도 깎지 않는다.
  /// 칸 순위(2026-12-09, [MemberTaste.slotRanks])를 골랐으면 음식·활동·자리 조건 몫을 똑같이 [rankedBase]로 두고
  /// 그 칸의 [slotFactor]를 곱한다 (음식은 식사 칸, 활동은 활동 칸, 자리 조건은 그 조건이 걸린 칸).
  /// 기본 무게(음식 0.4 > 활동 0.25)를 그대로 두면 '활동 1순위·식사 2순위'여도 음식이 더 무거워서 순위가 뒤집히지 않았다.
  /// 고른 순서가 '음식이 먼저'라는 기본값보다 앞선다. 안 골랐으면 지금까지와 똑같다.
  static double memberSatisfaction(
    MemberTaste taste,
    List<SatisfactionStop> stops, {
    required int walkMinutes,
    Set<String> wanted = const {},
  }) {
    var total = 0.0;
    var weights = 0.0;
    void add(double weight, double value) {
      total += weight * value;
      weights += weight;
    }

    final slots = [for (final s in stops) s.slot];
    final ranked = taste.slotRanks.any(slots.contains);
    double factor(String? slot) => slotFactor(taste.slotRanks, slot, slots);
    // 칸 몫의 기본 무게: 순위를 골랐으면 모두 같게
    double base(double plain) => ranked ? rankedBase : plain;
    // 자리 조건 몫의 무게: 조건이 걸린 칸들의 무게 평균 (공통 조건 주차·화장실은 1)
    double meanFactor(List<String?> of) =>
        of.isEmpty ? 1.0 : of.fold<double>(0, (t, s) => t + factor(s)) / of.length;

    final meal = stops.where((s) => s.slot == '식사').firstOrNull;
    if (meal != null && wanted.contains('식사')) {
      add(base(0.4) * factor('식사'), 1.0);
    } else if (meal != null && taste.foods.isNotEmpty) {
      // 식사 칸에서 내 음식이 빠졌어도 술집 칸이 내 음식이면(일식 → 이자카야, 한식 → 막걸리집) 그만큼 챙긴 것으로 본다
      // (2026-12-10 합정 모임: 친구가 고른 일식이 끝내 안 들어갔다. 진 사람 음식을 다른 칸에서라도 챙기는 코스가 앞서게)
      final bar = stops.where((s) => s.slot == '술집').firstOrNull;
      final mealFit = _foodScore(taste.foods, meal.category, meal.name);
      // 카카오 술집 업종은 음식 갈래가 안 붙어서(술집 > 일본식주점) 갈래로 옮겨 본다 (홍대 술집 검색 실측)
      final barCategory = bar == null
          ? ''
          : switch (bar.category) {
              final c when c.contains('일본식주점') || c.contains('이자카야') => '음식점 > 일식 > 이자카야',
              final c when c.contains('와인바') => '음식점 > 양식',
              final c when c.contains('실내포장마차') || c.contains('막걸리') || c.contains('전통주') => '음식점 > 한식',
              final c => c,
            };
      final barFit = bar == null || FoodCatalog.bestMatch(taste.foods, barCategory, bar.name) == null
          ? 0.0
          : 0.7 * _foodScore(taste.foods, barCategory, bar.name);
      add(base(0.4) * factor('식사'), max(mealFit, barFit));
    }

    final activity = stops.where((s) => s.slot == '활동').firstOrNull;
    if (activity != null && wanted.contains('활동')) {
      add(base(0.25) * factor('활동'), 1.0);
    } else if (activity != null && taste.activities.isNotEmpty) {
      add(base(0.25) * factor('활동'), activityFit(taste.activities, activity.category, activity.name));
    }

    final otherWanted = stops.any((s) => s.slot != '식사' && s.slot != '활동' && wanted.contains(s.slot));
    final condition = conditionScore(taste, stops);
    final conditionSlots = [for (final (_, _, slot) in _conditionValues(taste, stops)) slot];
    // 요청한 칸에 내 자리 조건이 있으면 그 조건은 맞는 것으로 (2026-12-08 시연 시나리오 점검 P05: 콘센트 조건이 맞던 사람이
    // 디저트 카페로 바꿔 달라고 했더니 (조건+1)/2로 1.00 → 0.88이 되어 '잘 맞아요'가 '괜찮아요'로 바뀌었다)
    final ownInWanted = taste.conditions.any((v) {
      final slot = PlaceConditions.slotOf(v);
      return slot != null && slot != '식사' && slot != '활동' && wanted.contains(slot) && stops.any((s) => s.slot == slot);
    });
    if (otherWanted && ownInWanted) {
      add(base(0.2) * meanFactor(conditionSlots), conditionScore(taste, stops, satisfiedSlots: wanted) ?? 1.0);
    } else if (otherWanted) {
      final wantedOthers = [
        for (final s in slots)
          if (s != '식사' && s != '활동' && wanted.contains(s)) s,
      ];
      add(base(0.2) * meanFactor([...conditionSlots, ...wantedOthers]), condition == null ? 1.0 : (condition + 1) / 2);
    } else if (condition != null) {
      add(base(0.2) * meanFactor(conditionSlots), condition);
    }

    if (taste.avoid.contains('걷는 거리가 먼 곳')) {
      add(0.15, walkMinutes <= 15 ? 1.0 : 0.3);
    }

    var score = weights == 0 ? 0.6 : total / weights;
    for (final stop in stops) {
      if (!wanted.contains(stop.slot) && _bothers(taste, stop)) score *= 0.5;
    }
    return score;
  }

  /// 이 식당이 [foods] 중 무엇에 맞는지 (만족도의 '음식 맞음'과 같은 기준). 없으면 null
  /// 2026-12-08: 여러 개가 맞으면 가장 높은 순위 ([FoodCatalog.bestMatch]. 세부 종류는 그 종류에 맞을 때만)
  static String? matchedFood(List<String> foods, String category, String name) =>
      FoodCatalog.bestMatch(foods, category, name);

  /// 이 장소에서 맞는 자리 조건 이름 (만족도의 '맞음'과 같은 기준, 예: ['콘센트·카공'])
  static List<String> matchedConditions(MemberTaste taste, SatisfactionStop stop) => [
        for (final (label, value, _) in _conditionValues(taste, [stop]))
          if (value >= 0.75) label,
      ];

  /// Google 정보 한 줄("평점 4.5(120) · 보통 가격(1인 2~3만원)")에서 가격대 (1 저렴 ~ 4 매우 비쌈, 모르면 null).
  /// 가격대 말이 없고 1인 가격 범위만 있으면 시작 가격으로 본다: 2만원 미만 1, 3만원 미만 2, 5만원 미만 3, 그 이상 4
  static int? priceRankOf(String verified) {
    if (verified.contains('매우 비쌈')) return 4;
    if (verified.contains('비싼 편')) return 3;
    if (verified.contains('보통 가격')) return 2;
    if (verified.contains('저렴한 편')) return 1;
    final range = RegExp(r'1인 (~)?(\d+(?:\.\d+)?)').firstMatch(verified);
    if (range == null) return null;
    final start = range.group(1) != null ? 0.0 : double.parse(range.group(2)!);
    return start < 2 ? 1 : start < 3 ? 2 : start < 5 ? 3 : 4;
  }

  /// Google·블로그 정보 한 줄에 '웨이팅 후기 많음'이 있는지 (CourseApiService.busyLabel)
  static bool busyOf(String verified) => verified.contains(CourseApiService.busyLabel);

  /// 이 식당이 이 사람의 음식에 얼마나 맞는지 (2026-12-08 사용자 요청: 음식 1·2·3순위 + 세부 종류)
  /// - 고른 음식에 맞으면 순위대로 1순위 1 · 2순위 0.85 · 3순위·직접 적은 음식 0.7 ([FoodCatalog.fitOfLevel]).
  ///   직접 적은 음식만 있으면 그것이 1순위다.
  /// - 세부만 고른 갈래의 다른 종류면 0.3 (국물요리를 골랐는데 생선구이집. 맞음으로 세지 않는다: 고른 취향 먼저)
  /// - 다른 음식 종류가 확실하면 0.2, 모르면 0.5
  static double _foodScore(List<String> foods, String category, String name) {
    final food = FoodCatalog.bestMatch(foods, category, name);
    if (food != null) return FoodCatalog.fitOfLevel(FoodCatalog.levelOf(foods, food) ?? 1);
    if (FoodCatalog.sameGroupOther(foods, category, name)) return 0.3;
    return FoodCatalog.isKnownCuisine(category, name) ? 0.2 : 0.5;
  }

  /// 자리 조건 하나가 이 장소에서 맞는지 (1 맞음 · 0.2 안 맞음 · 0.5 모름). 업종으로 가르는 조건은 업종으로,
  /// 후기로 보는 조건은 확인한 정보 줄의 근거([PlaceConditions.verdictsIn])로 본다.
  static double _conditionValue(String slot, String label, SatisfactionStop stop) {
    if (PlaceConditions.fitsByCategory(slot, label, stop.category, name: stop.name) case final fit?) {
      return fit ? 1.0 : 0.2;
    }
    return switch (PlaceConditions.verdictsIn(stop.verified)[label]) {
      ConditionVerdict.yes => 1.0,
      ConditionVerdict.no => 0.2,
      _ => 0.5,
    };
  }

  /// 이 사람이 고른 자리 조건마다 (조건 이름, 점수, 칸). 코스에 그 칸이 없으면 뺀다.
  /// 공통 조건(주차·화장실)은 식사·카페·술집 칸 점수의 평균이고 칸은 null.
  static List<(String, double, String?)> _conditionValues(MemberTaste taste, List<SatisfactionStop> stops,
      {Set<String> satisfiedSlots = const {}}) {
    double valueAt(String slot, String label, SatisfactionStop stop) => _conditionValue(slot, label, stop);
    final out = <(String, double, String?)>[];
    for (final v in taste.conditions) {
      final slot = PlaceConditions.slotOf(v);
      final label = PlaceConditions.labelOf(v);
      if (slot != null) {
        final stop = stops.where((s) => s.slot == slot).firstOrNull;
        if (stop != null) out.add((label, satisfiedSlots.contains(slot) ? 1.0 : valueAt(slot, label, stop), slot));
      } else {
        final shops = stops.where((s) => PlaceConditions.commonSlots.contains(s.slot)).toList();
        if (shops.isEmpty) continue;
        final sum = shops.fold<double>(0, (t, s) => t + valueAt(s.slot, label, s));
        out.add((label, sum / shops.length, null));
      }
    }
    return out;
  }

  /// 자리 조건 점수 (0.2~1, 고른 조건 평균). 고른 조건이 없거나 코스에 그 칸이 없으면 null (점수에 넣지 않는다).
  /// 후기가 없는 곳은 0.5 (모름). 예전 '분위기' 점수(_moodScore, 업종 낱말로 짐작)는 2026-12-03에 없앴다.
  /// [satisfiedSlots]: 그 칸의 칸 조건은 맞는 것(1)으로 본다 (요청해서 바꾼 칸)
  /// 칸 순위를 골랐으면 칸마다 [slotFactor]로 무게를 둔 평균 (공통 조건은 1). 안 골랐으면 그냥 평균
  static double? conditionScore(MemberTaste taste, List<SatisfactionStop> stops, {Set<String> satisfiedSlots = const {}}) {
    final values = _conditionValues(taste, stops, satisfiedSlots: satisfiedSlots);
    if (values.isEmpty) return null;
    final slots = [for (final s in stops) s.slot];
    var sum = 0.0;
    var weights = 0.0;
    for (final (_, value, slot) in values) {
      final w = slotFactor(taste.slotRanks, slot, slots);
      sum += w * value;
      weights += w;
    }
    return sum / weights;
  }

  /// 칸 순위를 고른 사람의 음식·활동·자리 조건 몫 기본 무게 (예전 0.4·0.25·0.2의 평균쯤, [memberSatisfaction]).
  /// 식사·카페·활동을 모두 매기면 1순위 0.45 · 2순위 0.3 · 3순위 0.15가 된다 (걷기 싫음 0.15는 그대로)
  static const double rankedBase = 0.3;

  /// 칸 순위 무게 (2026-12-09 설문 '중요한 순서대로 눌러 주세요').
  /// 1순위 3 : 2순위 2 : 3순위 1 (음식 순위와 같은 비율), 순위를 안 준 칸은 1. 코스의 칸끼리 평균이 1이 되게 나눈다
  /// (순위를 고른 사람이 무게를 더 갖는 게 아니라, 자기 몫을 중요한 칸으로 옮긴다).
  /// 예: 식사·카페·활동에 카페 > 활동 > 식사 → 카페 1.5 · 활동 1 · 식사 0.5. 카페만 1순위 → 카페 1.8 · 나머지 0.6.
  /// 순위가 없거나, [slot]이 null(공통 조건)이거나 코스에 없는 칸이면 1 (지금까지와 같다).
  /// 코스에 없는 칸의 순위(예: 술집 대신 다른 칸으로 바뀜)는 빼고 남은 순서로 다시 센다.
  static double slotFactor(List<String> ranks, String? slot, Iterable<String> slots) {
    if (ranks.isEmpty || slot == null) return 1.0;
    final course = slots.toSet();
    if (!course.contains(slot)) return 1.0;
    final ranked = [for (final r in ranks) if (course.contains(r)) r];
    if (ranked.isEmpty) return 1.0;
    double raw(String s) {
      final i = ranked.indexOf(s);
      return i < 0 ? 1.0 : max(1, 3 - i).toDouble();
    }

    final mean = course.fold<double>(0, (t, s) => t + raw(s)) / course.length;
    return raw(slot) / mean;
  }

  /// 만족도 설명용: 조건마다 "단체석 맞음" / "주차 안 맞음" / "콘센트·카공 모름"
  static List<String> conditionNotes(MemberTaste taste, List<SatisfactionStop> stops) => [
        for (final (label, value, _) in _conditionValues(taste, stops))
          '$label ${value >= 0.75 ? '맞음' : value <= 0.35 ? '안 맞음' : '모름'}',
      ];

  /// 칸별 자리 조건 합치기 (2026-12-03): 코스에 있는 칸마다 가장 많이 고른 것 하나(주인공 2배, 같으면 [people] 순서로
  /// 먼저 나온 것), 공통 조건은 한 명이라도 고르면. [people]: 주인공 → 방장 → 응답 순.
  /// 칸 순위를 고른 사람은 그 칸의 무게를 [slotFactor]만큼 곱한다 (2026-12-09: 카페를 1순위로 둔 사람의 카페 조건이 먼저)
  static List<String> mergeConditions(
    List<GroupSurveyAnswer> people,
    List<String> slots,
    double Function(GroupSurveyAnswer) weightOf,
  ) {
    final out = <String>[];
    for (final slot in PlaceConditions.bySlot.keys) {
      if (!slots.contains(slot)) continue;
      final scores = <String, double>{};
      for (final a in people) {
        for (final v in PlaceConditions.sanitize(a.preferences.conditions)) {
          if (PlaceConditions.slotOf(v) == slot) {
            scores[v] = (scores[v] ?? 0) + weightOf(a) * slotFactor(a.slotRanks, slot, slots);
          }
        }
      }
      if (scores.isEmpty) continue;
      out.add(scores.entries.reduce((best, e) => e.value > best.value ? e : best).key);
    }
    for (final a in people) {
      for (final v in PlaceConditions.commonOf(a.preferences.conditions)) {
        if (!out.contains(v)) out.add(v);
      }
    }
    return out;
  }

  /// 모임의 카페 종류 합치기 (2026-12-08: 방장이 약속 정보에서 고르던 것을 각자 취향 설문 카페 줄 옆에서 고른다).
  /// 동네 카페·프랜차이즈 중 고른 사람이 많은 쪽 (주인공 2배). '상관없음'은 세지 않는다: 상관없다는 사람은 어느 쪽이든 괜찮다.
  /// 같으면 주인공 → 방장 → 응답 순으로 먼저 나온 것 ([mergeConditions]와 같다). 아무도 안 골랐으면 null(상관없음).
  /// 후보를 만들 때 정한 값은 모임 문서 cafeKind에 남긴다 (GroupService): 의견 받기·코스 고치기·확정 뒤 일정도 같은 종류로 찾는다.
  static String? cafeKindFor(GroupSession session, List<GroupSurveyAnswer> answers) {
    final people = [
      ...answers.where((a) => a.userId == session.honoreeId),
      ...answers.where((a) => a.userId != session.honoreeId && session.isHost(a.userId)),
      ...answers.where((a) => a.userId != session.honoreeId && !session.isHost(a.userId)),
    ];
    final scores = <String, double>{};
    for (final a in people) {
      final kind = SurveyValues.cafeKind(a.preferences.cafeKind);
      if (kind != null) scores[kind] = (scores[kind] ?? 0) + (a.userId == session.honoreeId ? 2.0 : 1.0);
    }
    if (scores.isEmpty) return null;
    return scores.entries.reduce((best, e) => e.value > best.value ? e : best).key;
  }

  /// 칸별 자리 조건 중 [mergeConditions]로 칸마다 하나로 합치면서 빠진 다른 사람의 조건 ([people] 순서, 같은 것은 한 번).
  /// 코스에 있는 칸([slots])만. 합친 조건([merged])은 그대로 두고, 이 조건들도 후보를 찾고 후기로 확인하는 데 쓴다
  /// (CourseFlowData.otherConditions, 2026-12-07 바뀐 설문 반영 확인 G1·G2).
  /// 예: 술집 조용한 바(준호) + 왁자지껄(서연) → 조용한 바로 합치고 '술집:왁자지껄'도 찾는다.
  static List<String> otherConditions(List<GroupSurveyAnswer> people, List<String> slots, List<String> merged) {
    final out = <String>[];
    for (final a in people) {
      for (final v in PlaceConditions.sanitize(a.preferences.conditions)) {
        final slot = PlaceConditions.slotOf(v);
        if (slot != null && slots.contains(slot) && !merged.contains(v) && !out.contains(v)) out.add(v);
      }
    }
    return out;
  }

  /// 이 사람이 못 먹거나 피하고 싶다고 한 것에 걸리는 장소인지
  /// (검색에서 모두의 조건으로 이미 거르지만, 다른 칸 후보로 바뀐 장소까지 한 번 더 본다)
  /// - 시끄러운 곳: 모임은 검색에서 빼지 않고 여기서만 깎는다 (CourseApiService.avoidPlaceWords)
  /// - 너무 비싼 곳: 검색에서는 매우 비싼 곳만 빼고, 여기서는 비싼 편부터 깎는다
  /// - 웨이팅이 긴 곳·사람이 많은 곳: 블로그 미리보기에 웨이팅 얘기가 많은 곳 ('웨이팅 후기 많음').
  ///   사람이 많은 곳은 활동 칸에서는 깎지 않는다 (전시·팝업·쇼핑몰은 사람이 있는 게 당연해서, CourseApiService.avoidsBusy).
  ///   백화점·복합쇼핑몰은 코스에 넣는 곳이라 업종만으로 깎지 않는다 (2026-11-24)
  /// - 메모로 싫다고 한 음식(예: "고기 말고")의 식당
  /// - 내가 고른 활동은 시끄러운 곳으로 깎지 않는다 ([avoidFor], 2026-12-08: 노래방을 고르고 '시끄러운 곳'도 피한 친구 때문에
  ///   광화문 모임 활동 칸 노래방 3곳이 그 친구 0.37로 밀리고 아무도 안 고른 소품 가게가 들어갔다)
  static bool _bothers(MemberTaste taste, SatisfactionStop stop) {
    final avoid = avoidFor(taste, stop.slot, stop.category, stop.name);
    return CourseApiService.isExcludedCategory(stop.category, [...avoid, ...taste.dietary]) ||
        // 업종은 카페인데 이름이 '○○베이커리'처럼 못 먹는 음식이 주메뉴인 곳 (2026-11-26)
        CourseApiService.isExcludedName(stop.name, taste.dietary) ||
        // '조금도 안 돼요(알레르기)'면 그 재료를 많이 쓰는 업종도 (2026-12-07)
        CourseApiService.dietaryAllergyConflict(stop.category, taste.strictDietary) != null ||
        CourseApiService.hitsAvoidWords(stop.category, avoid) ||
        (avoid.contains('너무 비싼 곳') && (stop.price ?? 0) >= 3) ||
        (stop.busy && CourseApiService.avoidsBusy(avoid, stop.slot)) ||
        (stop.slot == '식사' && taste.dislikes.any((f) => dislikeHits(f, stop)));
  }

  /// 이 장소에서 이 사람이 피하고 싶은 것. 활동 칸이 이 사람이 직접 고른 활동이면 '시끄러운 곳'·'사람이 많은 곳'은 뺀다
  /// (노래방·오락실을 고른 사람에게 그곳이 시끄럽다고 깎지 않는다. 다른 사람의 피하기는 그대로 본다)
  static List<String> avoidFor(MemberTaste taste, String slot, String category, String name) {
    if (slot != '활동' || taste.activities.isEmpty) return taste.avoid;
    if (activityFit(taste.activities, category, name) < 1) return taste.avoid;
    return [for (final a in taste.avoid) if (a != '시끄러운 곳' && a != '사람이 많은 곳') a];
  }

  /// 싫은 음식이 이 식당 업종·이름에 있는지 (CourseApiService.matchesFood와 같은 규칙:
  /// '아시아'는 '아시아음식'으로, 한 글자 음식은 업종 단계 이름이 똑같을 때만)
  static bool dislikeHits(String food, SatisfactionStop stop) {
    final word = food == '아시아' ? '아시아음식' : food.trim();
    if (word.isEmpty) return false;
    if (word.length == 1) return stop.category.split('>').any((s) => s.trim() == word);
    return '${stop.category} ${stop.name}'.contains(word);
  }

  /// 응답한 사람 중 가장 낮은 예산 (예산을 고른 사람만 본다. 아무도 안 골랐으면 null)
  static String? lowestBudget(List<GroupSurveyAnswer> answers) {
    final indexes = answers
        .map((a) => OptionSets.budgets.indexOf(a.preferences.budget ?? ''))
        .where((i) => i >= 0)
        .toList();
    if (indexes.isEmpty) return null;
    return OptionSets.budgets[indexes.reduce(min)];
  }

  /// AI가 읽을 메모: 한 줄 메모 + 저장된 '그 밖에 못 먹는 음식' (예: "많이 걷기 싫어요 / 못 먹는 음식: 새우, 오이")
  static String memoText(GroupSurveyAnswer answer) => [
        if (answer.note.trim().isNotEmpty) answer.note.trim(),
        if (answer.preferences.dietaryNote.trim().isNotEmpty) '못 먹는 음식: ${answer.preferences.dietaryNote.trim()}',
      ].join(' / ');

  /// 모임 코스 장소 사이 직선거리로 추정한 도보 시간 합계 (분, 시속 4km. 후보의 walkMinutes와 같은 기준)
  /// 2026-11-24 버그 점검 L8: 확정 코스를 고친 뒤 도보 시간을 다시 잰다. 좌표가 없는 구간은 0으로 본다.
  static int walkMinutesOfStops(List<GroupStop> stops) {
    var meters = 0.0;
    for (var i = 1; i < stops.length; i++) {
      final a = stops[i - 1];
      final b = stops[i];
      if (a.x == null || a.y == null || b.x == null || b.y == null || a.x == 0 || b.x == 0) continue;
      meters += _metersBetween(a.x!, a.y!, b.x!, b.y!);
    }
    return (meters / 67).round();
  }

  static double _metersBetween(double ax, double ay, double bx, double by) {
    const earth = 6371000.0;
    double rad(double deg) => deg * pi / 180;
    final dLat = rad(by - ay);
    final dLng = rad(bx - ax);
    final h = sin(dLat / 2) * sin(dLat / 2) + cos(rad(ay)) * cos(rad(by)) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * earth * asin(sqrt(h));
  }

  /// 장소 사이 직선거리로 추정한 도보 시간 합계 (분, 시속 4km)
  int _walkMinutes(List<KakaoPlace> route) {
    var meters = 0.0;
    for (var i = 1; i < route.length; i++) {
      meters += _distanceMeters(route[i - 1], route[i]);
    }
    return (meters / 67).round();
  }

  double _distanceMeters(KakaoPlace a, KakaoPlace b) {
    if (a.x == 0 || b.x == 0) return 0;
    const earth = 6371000.0;
    double rad(double deg) => deg * pi / 180;
    final dLat = rad(b.y - a.y);
    final dLng = rad(b.x - a.x);
    final h = sin(dLat / 2) * sin(dLat / 2) +
        cos(rad(a.y)) * cos(rad(b.y)) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * earth * asin(sqrt(h));
  }

  String _placeKey(KakaoPlace place) =>
      place.id.isNotEmpty ? place.id : place.name;

  /// 이 칸에 들어간 장소 (없으면 null)
  static KakaoPlace? _placeIn(String slot, _Picks picks) => switch (slot) {
        '식사' => picks.restaurant,
        '카페' => picks.cafe,
        '술집' => picks.bar,
        _ => picks.activity,
      };

  /// 고른 순서대로 실제 장소만 (없는 칸은 건너뛴다)
  List<KakaoPlace> _route(List<String> order, _Picks picks) => [
        for (final slot in order)
          if (_placeIn(slot, picks) case final place?) place,
      ];

  /// 후보의 1번 장소 (서로 다른 후보를 고를 때 비교)
  KakaoPlace _firstOf(_ScoredCourse c, List<String> order) => _route(order, c.picks).first;

  GroupCandidate _toCandidate(
    String id,
    _ScoredCourse course,
    List<String> order,
    CourseFlowData flow,
    SelectedLocation location, {
    required bool isBest,
    required int maxWalkMinutes,
  }) {
    GroupStop stop(KakaoPlace place, String category, String slot, {String? food}) {
      final segments = place.categoryName.split('>').map((s) => s.trim());
      final address = place.roadAddressName.isNotEmpty
          ? place.roadAddressName
          : place.addressName;
      return GroupStop(
        category: category,
        timeRange: slot,
        name: place.name,
        info: '${segments.isEmpty ? category : segments.last} · $address',
        placeId: _placeKey(place),
        placeUrl: place.placeUrl,
        x: place.x == 0 ? null : place.x,
        y: place.y == 0 ? null : place.y,
        foodType: food,
      );
    }

    final food = course.food;
    // 고른 순서대로 (칸, 장소). 시간은 실제 들어간 칸으로 나눈다.
    final placed = [
      for (final slot in order)
        if (_placeIn(slot, course.picks) case final place?) (slot, place),
    ];
    final slots = _api.timeSlotsFor(flow, [for (final (slot, _) in placed) slot]);
    final title = course.restaurant == null
        ? (isBest
            ? '모두에게 맞춘 ${order.join('·')} 코스'
            : '${location.displayName} ${order.join('·')} 코스')
        : (isBest
            ? '모두의 취향을 가장 잘 맞춘 ${food ?? '맛집'} 코스'
            : '${food ?? '맛집'}로 시작하는 ${location.displayName} 코스');

    return GroupCandidate(
      id: id,
      title: title,
      stops: [
        for (var i = 0; i < placed.length; i++)
          stop(placed[i].$2, placed[i].$1, slots[i], food: placed[i].$1 == '식사' ? food : null),
      ],
      satisfaction: course.satisfaction,
      score: course.score,
      walkMinutes: course.walkMinutes,
      slotNote: CourseApiService.missingSlotsNotice(
        [for (final slot in order) if (!placed.any((p) => p.$1 == slot)) slot],
        maxWalkMinutes,
      ),
    );
  }
}

/// 조건에 맞는 식당이 더 없을 때 ('다 별로예요'로 근처 장소를 다 뺀 경우 등)
/// 네트워크 오류와 구분해서, 재추천 대신 지금 후보로 확정할 수 있게 한다.
class NoCandidatesException implements Exception {
  const NoCandidatesException();

  @override
  String toString() => '조건에 맞는 식당을 찾지 못했어요. 장소나 취향을 바꿔 보세요.';
}

/// 참여자 한 명의 취향 (설문 + 메모에서 읽은 것). 만족도 계산에 쓴다.
class MemberTaste {
  final List<String> foods;

  /// 칸별 자리 조건 ([PlaceConditions] 저장 값, 2026-12-03 분위기 대신)
  final List<String> conditions;
  final List<String> activities;
  final List<String> avoid;
  final List<String> dietary;

  /// [dietary] 중 '조금도 안 돼요(알레르기)'인 것 (2026-12-07). 그 재료를 많이 쓰는 업종까지 빼고 만족도에서도 깎는다
  /// ([CourseApiService.dietaryAllergyConflict]). '주메뉴만 피하면 돼요'면 비어 있다.
  final List<String> strictDietary;

  /// 메모로 싫다고 한 음식 (예: "고기 말고" → 고기)
  final List<String> dislikes;

  /// 칸을 중요한 순서대로 (2026-12-09 설문, [GroupSurveyAnswer.slotRanks]). 비어 있으면 칸마다 같은 무게
  final List<String> slotRanks;

  const MemberTaste({
    this.foods = const [],
    this.conditions = const [],
    this.activities = const [],
    this.avoid = const [],
    this.dietary = const [],
    this.strictDietary = const [],
    this.dislikes = const [],
    this.slotRanks = const [],
  });
}

/// 만족도 계산에 쓰는 코스 안의 장소 하나
/// (칸, 카카오 업종, 이름, 가격대 1~4 또는 모름, 블로그에 웨이팅 후기가 많은지, 확인한 정보 한 줄 — 자리 조건 근거를 읽는다)
typedef SatisfactionStop = ({String slot, String category, String name, int? price, bool busy, String verified});

/// 처음 코스 1개와 의견 받기에 쓸 계산 재료 ([GroupRecommendService.buildDraft], 2026-12-03 최종 방식)
class GroupDraft {
  /// 처음 코스 (후보 하나, id 'A')
  final GroupCandidate candidate;

  /// 칸마다 모은 후보·처음 코스·사람마다 취향·이동 규칙 (참여자만 읽는 문서에 둔다)
  final GroupConsensusState state;

  const GroupDraft({required this.candidate, required this.state});
}

/// 의견을 합친 결과 ([GroupRecommendService.mergeOpinions]): 확정할 코스, 의견마다 결과 (낸 순서)
typedef GroupMerge = ({GroupCandidate candidate, List<GroupOpinionResult> results});

/// 'AI에게 수정 요청하기' 한 마디를 받은 결과: 새로 받은 요청(순위는 부르는 쪽이 매긴다), 답 한 줄, 어느 칸인지 되물어야 하는지

/// 요청 받기 답 문구 (코드가 정한 틀. 반영된다고 약속하지 않는다, 조사는 받침에 맞춘다)
class RequestReplies {
  RequestReplies._();

  static const structure = '칸을 빼거나 더하는 건 확정 뒤 방장에게 말해 주세요.';
  static const tooMany = '요청은 3개까지예요. 하나를 지우고 다시 해 주세요.';
  static const footer = '마감 뒤 모두의 요청을 함께 보고 코스 하나로 정해요.';

  /// 말을 칩 값으로 바꾸지 못했을 때 (2026-12-08 B안)
  static const unclear = '어떤 곳을 바라는지 알아듣지 못했어요. 아래에서 골라 주세요.';
  static const failed = '연결이 불안정해서 찾지 못했어요. 잠시 뒤 다시 해 주세요.';
  static const noSlot = '지금 코스에 없는 칸이에요.';

  /// 받음: "식사를 '양식 · 파스타'로 바꾸고 싶다고 기억해 둘게요. 근처에 그런 곳이 있어요."
  static String taken(String slot, String phrase) =>
      "$slot${_object(slot)} '$phrase'${GroupOpinionResult.toParticle(phrase)} 바꾸고 싶다고 기억해 둘게요. 근처에 그런 곳이 있어요.";

  /// 못 찾음: "근처에서 파스타 가게를 찾지 못했어요. 다른 걸 골라 주세요."
  static String notFound(RequestPick pick) => '근처에서 리뷰로 확인된 ${pick.noun}${_object(pick.noun)} 찾지 못했어요. 다른 걸 골라 주세요.';

  /// 활동 칸 시각에 대부분 닫음: "소품샵은 20:40에는 대부분 닫아서 이 칸에선 찾지 않아요."
  static String closed(RequestPick pick, DateTime at) =>
      '${pick.value}${_topic(pick.value)} ${_hm(at)}에는 대부분 닫아서 이 칸에선 찾지 않아요.';

  static String _hm(DateTime at) => '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

  static bool _hasFinal(String word) {
    if (word.isEmpty) return false;
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return false;
    return (code - 0xAC00) % 28 != 0;
  }

  static String _object(String word) => _hasFinal(word) ? '을' : '를';
  static String _topic(String word) => _hasFinal(word) ? '은' : '는';
}

/// 후보를 만들기 전 준비 결과 ([GroupRecommendService._prepare])
typedef _Prepared = ({
  CourseFlowData flow,
  List<String> order,
  String notice,
  List<String> Function(GroupSurveyAnswer) foodsOf,
  MemberTaste Function(GroupSurveyAnswer) tasteOf,
  List<String> topFoods,
  int maxWalkMinutes,
  double walkPenalty,
  bool walkAvoided,
  Set<String> excluded,
});

/// 점수 계산 조합 한 개의 칸별 장소 (고르지 않은 칸은 null)
typedef _Picks = ({KakaoPlace? restaurant, KakaoPlace? cafe, KakaoPlace? activity, KakaoPlace? bar});

class _ScoredCourse {
  final KakaoPlace? restaurant; // 식사 칸을 안 고르면 null
  final String? food;
  final KakaoPlace? cafe;
  final KakaoPlace? activity;
  final KakaoPlace? bar; // 술집 칸을 안 고르면 null
  final Map<String, double> satisfaction;
  final double score;
  final int walkMinutes;

  const _ScoredCourse({
    required this.restaurant,
    required this.food,
    required this.cafe,
    required this.activity,
    required this.bar,
    required this.satisfaction,
    required this.score,
    required this.walkMinutes,
  });

  _Picks get picks => (restaurant: restaurant, cafe: cafe, activity: activity, bar: bar);
}
