import 'dart:math';

import '../data/dummy_data.dart';
import '../models/group.dart';
import '../models/models.dart';
import 'ai_course_service.dart';
import 'course_api_service.dart';
import 'kakao_local_service.dart';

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
    if (answers.isEmpty) {
      throw Exception('아직 응답한 사람이 없어요.');
    }

    // 0. (AI) 한 줄 메모를 설문 선택지 값으로 해석한다. 실패하면 메모 없이 진행.
    final hints = await _groupAi.readMemos(
      {for (final a in answers) a.userId: a.note},
      avoidOptions: OptionSets.avoidFactors,
      dietaryOptions: OptionSets.dietaryRestrictions,
      foodOptions: OptionSets.foodTypes,
    );

    /// 설문 + 메모로 읽은 음식 취향
    List<String> foodsOf(GroupSurveyAnswer answer) {
      final hint = hints[answer.userId];
      return {
        ...answer.preferences.foodTypes,
        ...?hint?.likeFoods,
      }.where((f) => !(hint?.dislikeFoods.contains(f) ?? false)).toList();
    }

    // 1. 조건: 합집합 + 가장 낮은 예산 (메모에서 읽은 조건 포함)
    final flow = session.toFlowData();
    // 방장이 고른 코스 구성(칸·순서). 안 골랐으면 식사 → 카페 → 활동
    final order = flow.courseSlots.isNotEmpty ? List.of(flow.courseSlots) : const ['식사', '카페', '활동'];
    final wantsMeal = order.contains('식사');
    for (final answer in answers) {
      final prefs = answer.preferences;
      final hint = hints[answer.userId];
      for (final f in [...prefs.avoidFactors, ...?hint?.avoidFactors]) {
        if (!flow.avoidFactors.contains(f)) flow.avoidFactors.add(f);
      }
      for (final d in [...prefs.dietaryRestrictions, ...?hint?.dietaryRestrictions]) {
        if (!flow.dietaryRestrictions.contains(d)) flow.dietaryRestrictions.add(d);
      }
    }
    flow.budget = _lowestBudget(answers);

    // 누군가 많이 걷기 싫다고 했으면 도보 시간을 더 크게 깎고, 구간 최대 거리도 줄인다.
    final walkAvoided = flow.avoidFactors.contains('걷는 거리가 먼 곳');
    final walkPenalty = walkAvoided ? 0.6 : 0.3;
    // 장소 사이 최대 도보 시간: 방장이 정한 값 (기본 20분), 누가 걷기 싫다고 했으면 10분 이하
    final maxWalkMinutes = min(session.maxWalkMinutes, walkAvoided ? 10 : 20);
    final maxHopMeters = maxWalkMinutes * 67 / 1.3;

    // 2. 음식 선호 점수 (1인 1점 분배, 주인공 2점)
    final foodScores = <String, double>{};
    for (final answer in answers) {
      final foods = foodsOf(answer);
      if (foods.isEmpty) continue;
      final weight = answer.userId == session.honoreeId ? 2.0 : 1.0;
      for (final food in foods) {
        foodScores[food] = (foodScores[food] ?? 0) + weight / foods.length;
      }
    }
    final topFoods = (foodScores.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .take(3)
        .map((e) => e.key)
        .toList();

    // 분위기·하고 싶은 활동: 많이 고른 2가지씩 (활동 검색과 AI 기획에 쓴다)
    final moodCounts = <String, int>{};
    for (final answer in answers) {
      for (final mood in answer.preferences.moods) {
        moodCounts[mood] = (moodCounts[mood] ?? 0) + 1;
      }
    }
    flow.moods.addAll(
      (moodCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
          .take(2)
          .map((e) => e.key),
    );
    // 하고 싶은 활동도 많이 고른 2가지를 쓴다.
    final activityCounts = <String, int>{};
    for (final answer in answers) {
      for (final activity in answer.preferences.activities) {
        activityCounts[activity] = (activityCounts[activity] ?? 0) + 1;
      }
    }
    flow.activities.addAll(
      (activityCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
          .take(2)
          .map((e) => e.key),
    );
    flow.foodTypes
      ..clear()
      ..addAll(topFoods);

    // 3. (AI) 기준이 다른 코스 A·B·C. 실패하면 아래 점수 계산으로 만든다.
    final excluded = session.excludedPlaceIds.toSet();
    final aiCandidates = await _buildWithAi(
      session: session,
      answers: answers,
      nicknames: nicknames,
      flow: flow,
      order: order,
      foodsOf: foodsOf,
      walkPenalty: walkPenalty,
      maxWalkMinutes: maxWalkMinutes,
      excluded: excluded,
    );
    if (aiCandidates != null) return aiCandidates;

    // ── 여기부터는 AI가 실패했을 때: 음식 선호 점수로 모든 조합 계산 ──
    // 후보 장소 검색
    final used = <String>{};

    List<KakaoPlace> pick(List<KakaoPlace> places, int count) {
      final picked = <KakaoPlace>[];
      for (final place in _api.excludeAvoided(places, flow)) {
        final key = _placeKey(place);
        if (excluded.contains(key) || used.contains(key)) continue;
        used.add(key);
        picked.add(place);
        if (picked.length >= count) break;
      }
      return picked;
    }

    // 1번(식당)은 만나는 곳 기준 20분(1km) 안에서, 없으면 30분 → 40분까지 넓힌다.
    // (docs/specs/course_distance_rules.md 8번)
    final restaurants = <(KakaoPlace?, String?)>[];
    for (final radius in wantsMeal ? (walkAvoided ? const [500, 1000] : const [1000, 1500, 2000]) : const <int>[]) {
      if (topFoods.isEmpty) {
        final places =
            await _api.searchPlaces(const ['맛집', '음식점'], location, radius: radius);
        restaurants.addAll(pick(places, 8).map((p) => (p, null)));
      } else {
        for (final food in topFoods) {
          final places =
              await _api.searchPlaces(CourseApiService.foodSearchTerms(food), location, radius: radius);
          restaurants.addAll(
            pick(places, _restaurantsPerFood).map((p) => (p, food)),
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

    final cafes = order.contains('카페')
        ? pick(await _api.searchPlaces(const ['카페', '커피'], location), _maxCafes)
        : <KakaoPlace>[];
    final activities = order.contains('활동')
        ? pick(await _api.searchActivities(flow, location), _maxActivities)
        : <KakaoPlace>[];
    if (!wantsMeal && cafes.isEmpty && activities.isEmpty) {
      throw const NoCandidatesException();
    }

    // 4. 모든 조합 점수 계산
    final scored = <_ScoredCourse>[];
    final cafeOptions = cafes.isEmpty ? <KakaoPlace?>[null] : cafes;
    final activityOptions = activities.isEmpty ? <KakaoPlace?>[null] : activities;

    for (final (restaurant, food) in restaurants) {
      final satisfaction = {
        for (final answer in answers)
          answer.userId: _memberSatisfaction(foodsOf(answer), food),
      };
      final values = satisfaction.values;
      final average = values.reduce((a, b) => a + b) / values.length;
      final minimum = values.reduce(min);

      for (final cafe in cafeOptions) {
        for (final activity in activityOptions) {
          final route = _route(order, restaurant: restaurant, cafe: cafe, activity: activity);
          if (route.isEmpty) continue;
          final walkMinutes = _walkMinutes(route);
          final score = average + minimum - walkMinutes / 60 * walkPenalty;

          scored.add(_ScoredCourse(
            restaurant: restaurant,
            food: food,
            cafe: cafe,
            activity: activity,
            satisfaction: satisfaction,
            score: score,
            walkMinutes: walkMinutes,
          ));
        }
      }
    }

    // 장소 사이가 20분(걷기 싫으면 10분)을 넘는 조합은 먼저 뺀다.
    // 남는 조합이 없으면 (가게가 아주 적은 동네) 빼지 않고 점수로만 고른다.
    bool walkable(_ScoredCourse c) {
      final route = _route(order, restaurant: c.restaurant, cafe: c.cafe, activity: c.activity);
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
        _toCandidate(ids[i], chosen[i], order, flow, location, isBest: i == 0),
    ];

    // 6. (AI) 후보 제목·한 줄 소개·멤버별 이유. 실패하면 기본 제목 그대로.
    final texts = await _explain(candidates, answers, nicknames, foodsOf, session.honoreeId);

    return [
      for (final c in candidates)
        texts[c.id] == null
            ? c
            : GroupCandidate(
                id: c.id,
                title: texts[c.id]!.title.isEmpty ? c.title : texts[c.id]!.title,
                stops: c.stops,
                satisfaction: c.satisfaction,
                score: c.score,
                walkMinutes: c.walkMinutes,
                summary: texts[c.id]!.summary,
                reasons: texts[c.id]!.reasons,
              ),
    ];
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
    required double walkPenalty,
    required int maxWalkMinutes,
    required Set<String> excluded,
  }) async {
    final honoree = session.honoreeId;
    final honoreeName = honoree == null ? null : nicknames[honoree];
    final situation = (session.situation == null || session.situation == '기타') ? null : session.situation;

    final labels = {
      'A': criterionAll,
      'B': honoreeName != null ? criterionHonoree : criterionSituation,
      'C': criterionPopular,
    };
    final criteria = {
      'A': '$criterionAll: 모든 참여자가 만족하고, 크게 아쉬운 사람이 없게. 여러 사람이 고른 음식·분위기를 우선',
      'B': honoreeName != null
          ? '$criterionHonoree: 주인공($honoreeName)의 취향을 가장 먼저 맞추고, 상황(${situation ?? '모임'})에 어울리게'
          : '$criterionSituation: 상황(${situation ?? '모임'})과 메모에 담긴 바람을 가장 먼저 맞추게',
      'C': '$criterionPopular: 리뷰가 많고 평점이 높고 최근 블로그 글이 많은, 사람들에게 검증된 곳 위주',
    };

    String memberLine(GroupSurveyAnswer a) {
      final prefs = a.preferences;
      final parts = [
        if (foodsOf(a).isNotEmpty) '음식 ${foodsOf(a).join(', ')}',
        if (prefs.moods.isNotEmpty) '분위기 ${prefs.moods.join(', ')}',
        if (prefs.activities.isNotEmpty) '활동 ${prefs.activities.join(', ')}',
        if (prefs.budget != null) '예산 ${prefs.budget}',
        if (prefs.dietaryRestrictions.isNotEmpty) '못 먹는 것 ${prefs.dietaryRestrictions.join(', ')}',
        if (prefs.avoidFactors.isNotEmpty) '피할 것 ${prefs.avoidFactors.join(', ')}',
        if (a.note.trim().isNotEmpty) '메모 "${a.note.trim()}"',
      ];
      return '- ${a.userId == honoree ? '[주인공] ' : ''}${nicknames[a.userId] ?? '참여자'}: ${parts.isEmpty ? '특별한 취향 없음' : parts.join(' / ')}';
    }

    final members = [for (final a in answers) memberLine(a)];
    final start = session.startTime;
    final meeting = '${session.date.month}월 ${session.date.day}일 '
        '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}부터 ${session.durationHours}시간'
        '${session.meetingLocation == null ? '' : ', 만날 곳 ${session.meetingLocation!.displayName}'}'
        '${situation == null ? '' : ', 상황 $situation'}, ${answers.length}명';

    final plan = await _groupAi.planCourses(
      members: members,
      meeting: meeting,
      slots: order,
      criteria: criteria,
    );
    if (plan == null) return null;

    // 코스마다 동시에: 1번 장소 → 그 근처 나머지 (AI ②·③)
    final courses = (List.of(plan.courses)..sort((a, b) => a.id.compareTo(b.id)));
    final builds = await Future.wait([
      for (final c in courses)
        _api.buildGroupCourse(
          data: flow,
          plan: AiCoursePlan(slots: order, queries: c.queries, concept: c.concept),
          note: '이 모임 정리: ${plan.summary}\n이 코스의 기준: ${criteria[c.id]}\n참여자:\n${members.join('\n')}\n'
              '추천 이유는 이 코스의 기준과 모임 사람들의 취향에 맞춰 써.',
          maxWalkMinutes: maxWalkMinutes,
          used: excluded,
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
          stops: stops,
          title: b.title,
          summary: b.summary,
          aiGenerated: b.aiGenerated,
          alternatives: b.alternatives,
        ),
      ));
    }
    if (built.length < 2) return null;

    final allFoods = {for (final a in answers) ...foodsOf(a)};
    final candidates = <GroupCandidate>[];
    for (final (id, b) in built) {
      final times = _api.timeSlotsFor(flow, [for (final s in b.stops) s.slot]);
      final mealPlace = b.stops.where((s) => s.slot == '식사').map((s) => s.place).firstOrNull;
      final food = mealPlace == null ? null : _foodOf(mealPlace, allFoods);
      final satisfaction = {
        for (final a in answers) a.userId: _memberSatisfaction(foodsOf(a), food),
      };
      final values = satisfaction.values;
      final walkMinutes = _walkMinutes([for (final s in b.stops) s.place]);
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
      ));
    }

    // (AI) 멤버별 이유. 제목·소개는 장소를 고른 AI가 쓴 것을 먼저 쓴다.
    final texts = await _explain(candidates, answers, nicknames, foodsOf, session.honoreeId);
    return [
      for (final c in candidates)
        GroupCandidate(
          id: c.id,
          title: c.title.isNotEmpty ? c.title : (texts[c.id]?.title ?? c.title),
          stops: c.stops,
          satisfaction: c.satisfaction,
          score: c.score,
          walkMinutes: c.walkMinutes,
          summary: c.summary.isNotEmpty ? c.summary : (texts[c.id]?.summary ?? ''),
          reasons: texts[c.id]?.reasons ?? const {},
          criterion: c.criterion,
          aiGenerated: c.aiGenerated,
        ),
    ];
  }

  /// (AI) 후보마다 제목·한 줄 소개·멤버별 이유. 실패하면 빈 결과.
  Future<Map<String, GroupCandidateText>> _explain(
    List<GroupCandidate> candidates,
    List<GroupSurveyAnswer> answers,
    Map<String, String> nicknames,
    List<String> Function(GroupSurveyAnswer) foodsOf,
    String? honoreeId,
  ) {
    return _groupAi.explainCandidates(
      candidates: {
        for (final c in candidates)
          c.id: '${c.criterion.isEmpty ? '' : '[기준: ${c.criterion}] '}'
              '${c.stops.map((s) => '${s.category} ${s.name}').join(' → ')}'
              ' / 도보 ${c.walkMinutes}분'
              ' / 만족도 ${c.satisfaction.entries.map((e) => '${nicknames[e.key] ?? '참여자'} ${e.value.toStringAsFixed(1)}').join(', ')}',
      },
      members: {
        for (final a in answers)
          a.userId: (
            nicknames[a.userId] ?? '참여자',
            [
              if (foodsOf(a).isNotEmpty) '음식 ${foodsOf(a).join(', ')}',
              if (a.preferences.moods.isNotEmpty) '분위기 ${a.preferences.moods.join(', ')}',
              if (a.preferences.activities.isNotEmpty) '활동 ${a.preferences.activities.join(', ')}',
              if (a.note.trim().isNotEmpty) '메모 "${a.note.trim()}"',
              if (a.userId == honoreeId) '오늘의 주인공',
            ].join(' / '),
          ),
      },
    );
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
    final text = '${place.categoryName} ${place.name}';
    for (final food in foods) {
      final word = food == '아시아' ? '아시아음식' : food;
      if (text.contains(word)) return food;
    }
    return null;
  }

  /// 멤버 한 명의 만족도 (0~1). 지금은 식당 음식 종류로만 판단한다.
  /// [foods]는 설문 + 메모에서 읽은 음식 취향.
  double _memberSatisfaction(List<String> foods, String? food) {
    if (foods.isEmpty) return 0.6;
    if (food == null) return 0.5;
    return foods.contains(food) ? 1.0 : 0.2;
  }

  String? _lowestBudget(List<GroupSurveyAnswer> answers) {
    final indexes = answers
        .map((a) => OptionSets.budgets.indexOf(a.preferences.budget ?? ''))
        .where((i) => i >= 0)
        .toList();
    if (indexes.isEmpty) return null;
    return OptionSets.budgets[indexes.reduce(min)];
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

  /// 고른 순서대로 실제 장소만 (없는 칸은 건너뛴다)
  List<KakaoPlace> _route(
    List<String> order, {
    required KakaoPlace? restaurant,
    required KakaoPlace? cafe,
    required KakaoPlace? activity,
  }) =>
      [
        for (final slot in order)
          if (switch (slot) { '식사' => restaurant, '카페' => cafe, _ => activity } case final place?)
            place,
      ];

  /// 후보의 1번 장소 (서로 다른 후보를 고를 때 비교)
  KakaoPlace _firstOf(_ScoredCourse c, List<String> order) =>
      _route(order, restaurant: c.restaurant, cafe: c.cafe, activity: c.activity).first;

  GroupCandidate _toCandidate(
    String id,
    _ScoredCourse course,
    List<String> order,
    CourseFlowData flow,
    SelectedLocation location, {
    required bool isBest,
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
        if (switch (slot) { '식사' => course.restaurant, '카페' => course.cafe, _ => course.activity }
            case final place?)
          (slot, place),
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

class _ScoredCourse {
  final KakaoPlace? restaurant; // 식사 칸을 안 고르면 null
  final String? food;
  final KakaoPlace? cafe;
  final KakaoPlace? activity;
  final Map<String, double> satisfaction;
  final double score;
  final int walkMinutes;

  const _ScoredCourse({
    required this.restaurant,
    required this.food,
    required this.cafe,
    required this.activity,
    required this.satisfaction,
    required this.score,
    required this.walkMinutes,
  });
}
