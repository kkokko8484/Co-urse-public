import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/dummy_data.dart';
import '../models/models.dart';
import 'ai_course_service.dart';
import 'blog_activity_service.dart';
import 'course_title.dart';
import 'google_places_service.dart';
import 'kakao_local_service.dart';
import 'naver_search_service.dart';
import 'place_info_service.dart';
import 'tmap_service.dart';

/// 앱 전체의 기준 위치 (홈 상단 위치 = 탐색 탭 위치)
class CourseApiServiceLocation {
  /// 기준 위치가 바뀌면 홈·탐색 탭이 함께 갱신되도록 알린다.
  static final ValueNotifier<SelectedLocation?> changes =
      ValueNotifier<SelectedLocation?>(null);

  static SelectedLocation? get selectedLocation => changes.value;

  static bool get hasLocation =>
      selectedLocation != null;

  static void setLocation(
      SelectedLocation location,
      ) {
    changes.value = location;
  }

  static void clear() {
    changes.value = null;
  }
}

/// 모임 후보 코스 안의 장소 하나 (칸, 장소, AI 이유, 검증 정보 한 줄)
class GroupBuiltStop {
  final String slot;
  final KakaoPlace place;
  final String reason;
  final String verified;

  const GroupBuiltStop({required this.slot, required this.place, required this.reason, required this.verified});
}

/// [CourseApiService.buildGroupCourse] 결과. [alternatives]: 칸마다 남은 후보(좋은 순, 코스끼리 겹칠 때 바꿀 곳)
class GroupCourseBuild {
  final List<GroupBuiltStop> stops;
  final String title;
  final String summary;
  final bool aiGenerated;
  final Map<String, List<KakaoPlace>> alternatives;

  const GroupCourseBuild({
    required this.stops,
    required this.title,
    required this.summary,
    required this.aiGenerated,
    required this.alternatives,
  });
}

class CourseApiService {
  final KakaoLocalService _kakao =
  KakaoLocalService();

  final NaverSearchService _naver =
  NaverSearchService();

  final AiCourseService _ai = AiCourseService();

  /// 마지막으로 추천한 코스의 AI 기획과 그 설문 (다시 추천에서 같은 검색어를 쓴다)
  static AiCoursePlan? _lastPlan;
  static CourseFlowData? _lastPlanData;

  /// 이 화면에서 사용자가 '다시 추천'으로 넘긴 장소 (예: "활동: 이상범가옥"). AI가 취향을 짐작하는 데 쓴다.
  final List<String> _rejected = [];
  final PlaceInfoService _placeInfo = PlaceInfoService();
  final BlogActivityService _blog = BlogActivityService();

  /// 칸마다 Google Places로 확인하는 후보 수 (요금 때문에 가까운 곳 몇 곳만)
  /// "18:00 ~ 19:30" 시간대의 시작 시각 (약속 시작보다 이르면 자정을 넘긴 다음 날)
  DateTime _visitTime(CourseFlowData data, String timeRange) {
    final date = data.date ?? DateTime.now();
    final parts = timeRange.split('~').first.trim().split(':');
    final hour = int.tryParse(parts.first) ?? data.startTime.hour;
    final minute = int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
    final startMinutes = data.startTime.hour * 60 + data.startTime.minute;
    final nextDay = hour * 60 + minute < startMinutes ? 1 : 0;
    return DateTime(date.year, date.month, date.day + nextDay, hour, minute);
  }

  /// 칸마다 기본 검색어 (AI 기획이 없거나 AI 검색어로 못 찾았을 때)
  List<String> _defaultQueries(String slot, CourseFlowData data) => switch (slot) {
        '식사' => _foodQueries(data),
        '카페' => const ['카페', '커피'],
        _ => _activityQueries(data),
      };

  /// 한 칸의 후보 검색. 활동은 여러 종류가 섞이게, 나머지는 검색어를 차례로 시도한다.
  Future<List<KakaoPlace>> _searchSlot(
    String slot,
    List<String> queries,
    SelectedLocation location,
    CourseFlowData data,
    {int radius = 2000}
  ) async {
    // 음식을 여러 개 골랐으면 한 음식으로만 채워지지 않게 섞는다.
    final mixFoods = slot == '식사' && _cuisines(data.foodTypes).length >= 2;
    // 음식을 섞을 때는 음식마다 5곳씩 (3곳씩이면 영업시간·평점으로 거른 뒤 후보가 모자라 멀리까지 넓혀 찾게 됐다)
    var places = slot == '활동' || mixFoods
        ? await _searchMixed(queries, location, radius: radius, perQuery: mixFoods ? 5 : 3)
        : await _searchWithFallbacks(queries, location, radius: radius);

    // 키즈카페는 아이와 함께일 때만, 카페 칸에서 (아이는 놀고 부모는 쉬는 곳)
    if (slot == '카페') {
      if (withKids(data)) {
        final kids = await _searchKakaoWithNaverFallback('키즈카페', location, radius: radius);
        places = {
          for (final p in [...kids.take(3), ...places]) _placeKey(p): p,
        }.values.toList();
      } else {
        places = places.where((p) => !p.categoryName.contains('키즈카페')).toList();
      }
    }
    return _excludeAvoided(places, data);
  }

  static bool withKids(CourseFlowData data) => data.withWhom.contains('아이와 함께');

  /// 직선거리(m) → 도보 시간(분). 실제 길은 직선보다 30% 정도 길고, 분당 67m(시속 4km)로 걷는다.
  static int walkMinutesFor(double meters) => (meters * 1.3 / 67).round();

  final TmapService _tmap = TmapService();

  /// 실제 길로 걷는 시간(분). 앱이 켜져 있는 동안 기억한다.
  static final Map<String, int?> _walkCache = {};

  /// 두 장소 사이를 TMAP 실제 도보 경로로 잰 시간(분). 조회 실패면 null (막지 않는다).
  /// 직선거리는 산·강·철길을 돌아가는 길을 모른다. (예: 원써드 → 더숲초소책방 직선 770m, 실제 30분)
  Future<int?> _realWalkMinutes(KakaoPlace from, KakaoPlace to) =>
      _realWalkBetween(_normalizeCoordinate(from.x, from.y), _normalizeCoordinate(to.x, to.y));

  /// 1번 장소는 만나는 곳에서 가까워야 한다 (docs/specs/course_distance_rules.md 1번).
  /// [chosen]이 [nearMeters](13분) 밖인데 그 안에 다른 후보가 있으면 그중 좋은 순 첫 곳으로,
  /// 실제 도보가 [maxWalk]분을 넘으면 가까운 후보 중 실제로 [maxWalk]분 안인 곳으로 바꾼다. 바꿀 곳이 없으면 그대로.
  /// [all]: 이 칸 후보 (좋은 순), [used]: 이미 쓴 곳
  Future<KakaoPlace> _keepFirstClose(
    KakaoPlace chosen,
    List<KakaoPlace> all,
    SelectedLocation meeting, {
    required int nearMeters,
    required int maxWalk,
    required Set<String> used,
  }) async {
    final origin = _normalizeCoordinate(meeting.x, meeting.y);
    if (origin == null) return chosen;
    double dist(KakaoPlace p) {
      final c = _normalizeCoordinate(p.x, p.y);
      return c == null ? double.infinity : _meters(origin, c);
    }

    final others = all.where((p) => _placeKey(p) != _placeKey(chosen) && !used.contains(_placeKey(p))).toList();
    var best = chosen;
    if (dist(best) > nearMeters) {
      final near = others.where((p) => dist(p) <= nearMeters).firstOrNull;
      if (near != null) {
        debugPrint('1번이 만나는 곳에서 멀어서 ${best.name}(${dist(best).round()}m) → ${near.name}(${dist(near).round()}m)');
        best = near;
      }
    }

    final minutes = await _realWalkFromMeeting(meeting, best);
    if (minutes == null || minutes <= maxWalk) return best;
    final closer = others.where((p) => _placeKey(p) != _placeKey(best)).toList()
      ..sort((a, b) => dist(a).compareTo(dist(b)));
    for (final other in closer.take(3)) {
      final m = await _realWalkFromMeeting(meeting, other);
      if (m == null || m > maxWalk) continue;
      debugPrint('만나는 곳에서 실제 도보 $minutes분이라 ${best.name} → ${other.name}($m분)');
      return other;
    }
    return best;
  }

  /// 만나는 곳(좌표)에서 장소까지 실제 도보 시간(분)
  Future<int?> _realWalkFromMeeting(SelectedLocation meeting, KakaoPlace to) =>
      _realWalkBetween(_normalizeCoordinate(meeting.x, meeting.y), _normalizeCoordinate(to.x, to.y));

  Future<int?> _realWalkBetween((double, double)? a, (double, double)? b) async {
    if (a == null || b == null) return null;
    final key = '${a.$1},${a.$2}>${b.$1},${b.$2}';
    if (_walkCache.containsKey(key)) return _walkCache[key];
    final route = await _tmap.pedestrianRoute(
      startX: a.$1,
      startY: a.$2,
      endX: b.$1,
      endY: b.$2,
    );
    final minutes = route == null ? null : (route.durationSeconds / 60).round();
    // 실패(null)는 기억하지 않고 다음에 다시 묻는다.
    if (minutes != null) _walkCache[key] = minutes;
    return minutes;
  }

  /// 두 좌표(경도, 위도) 사이 도보 시간(분). 좌표가 없으면 null.
  int? walkMinutesBetween(double? x1, double? y1, double? x2, double? y2) {
    if (x1 == null || y1 == null || x2 == null || y2 == null) return null;
    final a = _normalizeCoordinate(x1, y1);
    final b = _normalizeCoordinate(x2, y2);
    if (a == null || b == null) return null;
    return walkMinutesFor(_meters(a, b));
  }

  /// 후보를 점수로 확인할 최대 수 (칸마다 Google·블로그 조회 수)
  static const int _checkPerSlot = 10;

  /// 한 칸의 후보 모으기 (docs/specs/course_distance_rules.md 3번, ai_course.md 4번)
  /// [center] 기준 [radius](걸어서 20분) 안에서 검색 → 피할 것 거르기 → 검색어와 잘 맞는 [_checkPerSlot]곳을
  /// Google Places·블로그로 확인해 폐업·영업시간·예산을 거르고 → **좋은 순(평점·리뷰 수·최근 블로그 글)**으로
  /// 6곳을 AI에게 보여 준다. 거리는 [radius] 안인지만 본다 (가까운 순으로 모으지 않는다).
  /// all: 거른 뒤 남은 전체, 좋은 순 (코드가 대신 고를 때), shortlist: AI에게 보여 줄 후보
  /// [queries]: 검색어를 직접 정할 때 (다시 추천에서 디저트·술집처럼 칸보다 좁은 종류)
  /// [excludeNames]: 이름으로 뺄 곳 (다시 추천에서 이미 보여 준 곳)
  Future<({List<KakaoPlace> all, List<AiCandidate> shortlist})> _slotCandidates(
    String slot,
    AiCoursePlan? plan,
    CourseFlowData data, {
    required SelectedLocation center,
    required int radius,
    required DateTime visitAt,
    required Set<String> used,
    required String fromLabel,
    required String Function() newId,
    List<String>? queries,
    Set<String> excludeNames = const {},
  }) async {
    final aiQueries = queries ?? plan?.queries[slot] ?? const <String>[];
    var places = <KakaoPlace>[];
    if (aiQueries.isNotEmpty) {
      // AI 검색어는 엉뚱한 칸의 가게가 섞일 수 있어 칸에 맞는 곳만 남긴다.
      places = (await _searchSlot(slot, aiQueries, center, data, radius: radius))
          .where((p) => fitsSlot(p, slot))
          .toList();
    }
    if (places.isEmpty) {
      places = await _searchSlot(slot, _defaultQueries(slot, data), center, data, radius: radius);
    }
    places = places.where((p) => !excludeNames.contains(p.name)).toList();

    final origin = _normalizeCoordinate(center.x, center.y);
    int metersOf(KakaoPlace p) {
      final c = _normalizeCoordinate(p.x, p.y);
      if (origin == null || c == null) return radius;
      return _meters(origin, c).round();
    }

    // 범위 밖, 이번 코스에 이미 쓴 곳은 빼고, 아직 보여 준 적 없는 곳을 먼저
    final inRange = places
        .where((p) => !used.contains(_placeKey(p)) && metersOf(p) <= radius)
        .toList();
    final unseen = inRange.where((p) => !_shownPlaceKeys.contains(_placeKey(p))).toList();
    final pool = unseen.isNotEmpty ? unseen : inRange;

    // 검색어와 잘 맞는 순서(카카오 정확도순)로 [_checkPerSlot]곳을 확인한다. Google과 블로그는 동시에 조회.
    final picked = pool.take(_checkPerSlot).toList();
    final lookups = await Future.wait([
      _placeInfo.lookupAll(picked),
      Future.wait(picked.map(_blog.activity)),
    ]);
    final infos = lookups[0] as Map<String, GooglePlace?>;
    final activities = lookups[1] as List<({bool recent, int recentPosts})?>;
    final excluded = <String>{};
    for (final p in picked) {
      final info = infos[PlaceInfoService.keyOf(p)];
      if (info == null) continue;
      final why = PlaceInfoService.excludeReason(info, data, visitAt: visitAt);
      if (why != null) {
        excluded.add(_placeKey(p));
        debugPrint('후보 제외 (${p.name}): $why');
      }
    }

    // Google에 없는 가게는 최근 블로그 글로 영업 중인지 확인한다 (동시에 조회, ai_course.md 4번).
    // 블로그 기준으로 빼면 확인된 후보가 하나도 안 남는 경우에는 이 기준을 쓰지 않는다.
    final blogOut = {
      for (var i = 0; i < picked.length; i++)
        if (infos[PlaceInfoService.keyOf(picked[i])] == null &&
            !excluded.contains(_placeKey(picked[i])) &&
            activities[i]?.recent == false)
          _placeKey(picked[i]),
    };
    final leftAfterBlog = picked.where(
      (p) => !excluded.contains(_placeKey(p)) && !blogOut.contains(_placeKey(p)),
    );
    if (leftAfterBlog.isNotEmpty) {
      for (final key in blogOut) {
        excluded.add(key);
        debugPrint('후보 제외 ($key): 최근 ${BlogActivityService.recentMonths}개월 블로그 글 없음');
      }
    }

    // 좋은 순: 평점(리뷰가 적으면 평균 쪽으로) · 리뷰 수 · 최근 90일 블로그 글
    final scores = <String, double>{};
    final blogPosts = <String, int?>{};
    for (var i = 0; i < picked.length; i++) {
      final p = picked[i];
      final info = infos[PlaceInfoService.keyOf(p)];
      blogPosts[_placeKey(p)] = activities[i]?.recentPosts;
      scores[_placeKey(p)] = PlaceInfoService.qualityScore(
        rating: info?.rating,
        reviews: info?.userRatingCount ?? 0,
        recentPosts: activities[i]?.recentPosts,
      );
    }
    final ranked = picked.where((p) => !excluded.contains(_placeKey(p))).toList()
      ..sort((a, b) => scores[_placeKey(b)]!.compareTo(scores[_placeKey(a)]!));

    final shortlist = <AiCandidate>[];
    for (final p in ranked.take(6)) {
      final info = infos[PlaceInfoService.keyOf(p)];
      final meters = metersOf(p);
      final posts = blogPosts[_placeKey(p)];
      shortlist.add(AiCandidate(
        id: newId(),
        place: p,
        meters: meters,
        walkMinutes: walkMinutesFor(meters.toDouble()),
        from: fromLabel,
        info: [
          if (info != null) PlaceInfoService.summaryFor(info),
          if (posts != null && posts > 0) '최근 3개월 블로그 $posts개',
        ].where((s) => s.isNotEmpty).join(' · '),
      ));
    }

    // 코드가 대신 고를 때도 좋은 순: 확인한 곳(점수순) 다음에 확인 안 한 곳
    return (
      all: [
        ...ranked,
        ...pool.skip(_checkPerSlot).where((p) => !excluded.contains(_placeKey(p))),
      ],
      shortlist: shortlist,
    );
  }

  /// 이 칸 후보 중 코스에 넣을 수 있는 곳이 하나도 없는지 (없거나, 이미 다 쓴 곳)
  bool _noneLeft(({List<KakaoPlace> all, List<AiCandidate> shortlist}) found, Set<String> used) =>
      found.all.every((p) => used.contains(_placeKey(p)));

  /// 탐색에서 고른 시작 가게. 만날 장소를 다른 곳으로 바꿨으면 null.
  KakaoPlace? _startPlaceFor(CourseFlowData data, SelectedLocation location) {
    final s = data.startPlace;
    if (s == null) return null;
    final a = _normalizeCoordinate(s.x, s.y);
    final b = _normalizeCoordinate(location.x, location.y);
    if (a == null || b == null || _meters(a, b) > 50) return null;

    return KakaoPlace(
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
  }

  /// 가게 업종으로 칸 정하기 (음식점·술집 → 식사, 카페·디저트 → 카페, 나머지 → 활동)
  static String _slotForPlace(KakaoPlace place) {
    if (place.categoryName.isEmpty) return '활동';
    if (fitsSlot(place, '카페')) return '카페';
    if (fitsSlot(place, '식사')) return '식사';
    return '활동';
  }

  /// 이미 추천한 장소 기록 (다시 추천할 때 제외하기 위함)
  static final Set<String> _shownPlaceKeys = {};

  /// 기록이 어떤 조건(위치 + 취향)에 대한 것인지 구분하는 값.
  /// 조건이 바뀌면 기록을 자동으로 비운다.
  static String? _historySignature;

  /// 새 코스 만들기를 시작할 때 호출하면 추천 기록을 초기화한다. (선택)
  static void resetHistory() {
    _shownPlaceKeys.clear();
    _historySignature = null;
  }

  /// [isAlternate]는 기존 호출부와의 호환을 위해 남겨둔 값이다.
  /// 이제 다시 추천 여부와 상관없이 "이미 추천한 장소는 제외"하는 방식으로 동작한다.
  /// 추천 진행 단계 (분석 화면에 그대로 보여 준다)
  static const List<String> progressSteps = [
    '코스 기획하는 중',
    '근처 검증된 장소 찾는 중',
    '첫 번째 장소 고르는 중',
    '이어지는 장소 고르는 중',
    '실제 걷는 시간 확인 중',
  ];

  /// [onProgress]: [progressSteps]의 몇 번째 단계를 시작했는지 (0부터). 분석 화면이 실제 진행을 보여 준다.
  Future<RecommendedCourse?> buildCourse(
      CourseFlowData data, {
        required bool isAlternate,
        void Function(int step)? onProgress,
      }) async {
    if (!dataHasAnyPreference(data)) {
      return null;
    }

    final location = data.meetingLocation ??
        CourseApiServiceLocation.selectedLocation;

    if (location == null) {
      debugPrint('선택된 위치가 없습니다.');
      return null;
    }

    try {
      final signature = _signature(data, location);

      if (_historySignature != signature) {
        _shownPlaceKeys.clear();
        _historySignature = signature;
      }

      // ── ① AI 기획: 칸 순서와 검색어 (실패하면 식사 → 카페 → 활동, 정해진 검색어) ──
      // 사용자가 첫 단계에서 코스 구성을 골랐으면 그 칸 수, 아니면 항상 3곳 (R1)
      final maxStops = data.courseSlots.isNotEmpty ? data.courseSlots.length : slots.length;
      onProgress?.call(0);
      final aiPlan = await _ai.plan(data, maxStops: maxStops);

      // 탐색에서 "여기서 코스 만들기"로 고른 가게: 그 가게가 1번 장소, 칸은 가게 업종으로 정한다.
      final start = _startPlaceFor(data, location);
      final startSlot = start == null ? null : _slotForPlace(start);
      final order = courseOrder(data, aiPlan?.slots, startSlot: startSlot);

      // AI가 고를 때도 고친 순서를 보게 한다. (예전 순서로 "쇼핑 후 디저트"처럼 이유를 쓰지 않게)
      final plan = aiPlan == null
          ? null
          : AiCoursePlan(slots: order, queries: aiPlan.queries, concept: aiPlan.concept);
      // 다시 추천에서 같은 기획(칸별 검색어)을 쓰도록 기억한다.
      _lastPlan = plan;
      _lastPlanData = data;

      // 거리 기준 (docs/specs/course_distance_rules.md)
      // 13분(700m) 먼저, 최대 20분(1km). '걷는 거리가 먼 곳'을 피하면 8분(400m) 먼저, 최대 10분(500m)
      final avoidWalk = data.avoidFactors.contains('걷는 거리가 먼 곳');
      final maxHop = avoidWalk ? 500 : 1000;
      // 1번(만나는 곳 → 1번)은 13분(700m) 안을 먼저, 후보가 부족할 때만 20분 → 넓혀서 찾는다.
      final firstRadii = avoidWalk ? const [400, 500, 1000] : const [700, 1000, 1500, 2000];
      final plannedTimes = timeSlotsFor(data, order);

      final usedInCourse = <String>{};
      final chosen = <(String, KakaoPlace, String)>[]; // (칸, 장소, 추천 이유)
      var aiPicked = 0;
      var summary = '';
      var notice = '';
      var nextId = 1;
      String newId() => 'p${nextId++}';

      void choose(String slot, KakaoPlace place, String reason) {
        final key = _placeKey(place);
        usedInCourse.add(key);
        _shownPlaceKeys.add(key);
        chosen.add((slot, place, reason));
      }

      // AI가 고른 후보를 확인하고, 아니면 코드가 [near]에서 [maxMeters] 안인 곳 중 가장 좋은 곳을 고른다.
      // [maxMeters] 안에 없으면 그래도 가장 가까운 곳 (화면에 '조금 멀어요'로 표시된다).
      void settle(
        String slot,
        ({List<KakaoPlace> all, List<AiCandidate> shortlist}) found,
        AiCoursePick? pick, {
        required (double, double)? near,
        required int maxMeters,
      }) {
        double from(KakaoPlace p) {
          final c = _normalizeCoordinate(p.x, p.y);
          return near == null || c == null ? 0 : _meters(near, c);
        }

        final aiChoice = pick?.picks[slot];
        if (aiChoice != null) {
          final match = found.shortlist
              .where((c) => c.id == aiChoice.$1)
              .map((c) => c.place)
              .firstOrNull;
          if (match != null &&
              !usedInCourse.contains(_placeKey(match)) &&
              from(match) <= maxMeters) {
            aiPicked++;
            choose(slot, match, aiChoice.$2);
            return;
          }
        }

        // found.all은 좋은 순. 닿는 곳 중 첫 번째, 없으면 가장 가까운 곳
        final rest = found.all.where((p) => !usedInCourse.contains(_placeKey(p))).toList();
        final inReach = rest.where((p) => from(p) <= maxMeters).firstOrNull;
        final nearest = (List.of(rest)..sort((a, b) => from(a).compareTo(from(b)))).firstOrNull;
        final best = inReach ?? nearest;
        if (best != null) choose(slot, best, '');
      }

      // ── ② 1번: 만나는 곳 기준. 거른 뒤 후보가 3곳 미만이면 넓혀서 찾는다 ──
      final firstSlot = order.first;
      if (start != null) {
        choose(firstSlot, start, '여기서 시작하기로 고른 곳이에요');
      } else {
        onProgress?.call(1);
        var found = (all: <KakaoPlace>[], shortlist: <AiCandidate>[]);
        var usedRadius = firstRadii.first;
        for (final radius in firstRadii) {
          usedRadius = radius;
          found = await _slotCandidates(
            firstSlot,
            plan,
            data,
            center: location,
            radius: radius,
            visitAt: _visitTime(data, plannedTimes.first),
            used: usedInCourse,
            fromLabel: '만나는 곳에서',
            newId: newId,
          );
          if (found.shortlist.length >= 3) break;
        }

        onProgress?.call(2);
        final pick = plan == null || found.shortlist.isEmpty
            ? null
            : await _ai.pick(data, plan, {firstSlot: found.shortlist});
        summary = pick?.summary ?? '';
        // AI 검색어로 찾은 곳이 모두 닫았으면 기본 검색어로 다시 (1번이 빠지지 않게)
        if (_noneLeft(found, usedInCourse)) {
          found = await _slotCandidates(
            firstSlot,
            plan,
            data,
            center: location,
            radius: firstRadii.last,
            visitAt: _visitTime(data, plannedTimes.first),
            used: usedInCourse,
            fromLabel: '만나는 곳에서',
            newId: newId,
            queries: _defaultQueries(firstSlot, data),
          );
          usedRadius = firstRadii.last;
        }
        settle(
          firstSlot,
          found,
          pick,
          near: _normalizeCoordinate(location.x, location.y),
          maxMeters: usedRadius,
        );

        // 1번이 만나는 곳에서 멀면 가까운 후보로 바꾼다 (13분 안 우선, 실제 도보 20분 안).
        if (chosen.isNotEmpty) {
          final (slot, place, reason) = chosen.first;
          final closer = await _keepFirstClose(
            place,
            found.all,
            location,
            nearMeters: firstRadii.first,
            maxWalk: avoidWalk ? 10 : 20,
            used: usedInCourse,
          );
          if (!identical(closer, place)) {
            usedInCourse
              ..remove(_placeKey(place))
              ..add(_placeKey(closer));
            _shownPlaceKeys.add(_placeKey(closer));
            // AI가 쓴 이유는 바뀐 장소와 맞지 않으므로 지운다. (뒤에서 AI가 다시 쓴다)
            chosen[0] = (slot, closer, closer.name == place.name ? reason : '');
          }
        }

        // 넓혀서 찾았더라도 실제로 고른 곳이 가까우면 안내하지 않는다.
        final first = chosen.isEmpty ? null : _normalizeCoordinate(chosen.first.$2.x, chosen.first.$2.y);
        final origin = _normalizeCoordinate(location.x, location.y);
        if (first != null && origin != null && _meters(origin, first) > firstRadii.first) {
          notice = '이 동네는 가게가 적어서 조금 멀리까지 찾았어요';
        }
      }

      // ── ③ 2·3번: 1번 장소 기준 20분 안에서 (만나는 곳은 출발점일 뿐) ──
      final rest = order.skip(1).toList();
      if (rest.isNotEmpty) {
        onProgress?.call(3);
        final anchor = chosen.isEmpty ? null : chosen.first.$2;
        final center = anchor == null
            ? location
            : SelectedLocation(
                displayName: anchor.name,
                address: anchor.roadAddressName.isNotEmpty
                    ? anchor.roadAddressName
                    : anchor.addressName,
                x: _normalizeCoordinate(anchor.x, anchor.y)?.$1 ?? location.x,
                y: _normalizeCoordinate(anchor.x, anchor.y)?.$2 ?? location.y,
              );

        final foundBySlot = <String, ({List<KakaoPlace> all, List<AiCandidate> shortlist})>{};
        for (var i = 0; i < rest.length; i++) {
          foundBySlot[rest[i]] = await _slotCandidates(
            rest[i],
            plan,
            data,
            center: center,
            radius: maxHop,
            visitAt: _visitTime(data, plannedTimes[i + 1]),
            used: usedInCourse,
            fromLabel: anchor == null ? '만나는 곳에서' : '1번 장소에서',
            newId: newId,
          );
        }

        final pick = plan == null
            ? null
            : await _ai.pick(
                data,
                plan,
                {for (final slot in rest) slot: foundBySlot[slot]!.shortlist},
                fixed: chosen.isEmpty ? null : '${chosen.first.$1}: ${chosen.first.$2.name}',
              );
        if ((pick?.summary ?? '').isNotEmpty) summary = pick!.summary;

        for (var i = 0; i < rest.length; i++) {
          final slot = rest[i];
          final previous = chosen.isEmpty ? null : chosen.last.$2;
          // 이 칸에 갈 수 있는 곳이 하나도 없으면(예: 밤 9시인데 AI 검색어가 '공방'이라 다 문 닫음)
          // 기본 검색어(밤이면 야경·보드게임카페·공원)로 다시 찾고, 그래도 없으면 2km까지 넓힌다.
          // 장소가 빠져서 고른 칸보다 적게 나오지 않게 한다. (처음 제안은 항상 3곳)
          for (final radius in [maxHop, 2000]) {
            if (!_noneLeft(foundBySlot[slot]!, usedInCourse)) break;
            foundBySlot[slot] = await _slotCandidates(
              slot,
              plan,
              data,
              center: center,
              radius: radius,
              visitAt: _visitTime(data, plannedTimes[i + 1]),
              used: usedInCourse,
              fromLabel: anchor == null ? '만나는 곳에서' : '1번 장소에서',
              newId: newId,
              queries: _defaultQueries(slot, data),
            );
          }
          settle(
            slot,
            foundBySlot[slot]!,
            pick,
            near: previous == null
                ? _normalizeCoordinate(location.x, location.y)
                : _normalizeCoordinate(previous.x, previous.y),
            maxMeters: maxHop,
          );
        }

        // ── ④ 실제 길로 확인: 직선으로는 가까워도 실제로 걸어서 오래 걸리면 바꾼다 ──
        onProgress?.call(4);
        // 구간마다 TMAP 도보 시간을 재서 기준(20분, '걷는 거리가 먼 곳'을 피하면 10분)을 넘으면
        // 앞 장소에서 가까운 다른 후보를 3곳까지 실제 길로 재 보고 처음 통과하는 곳으로 바꾼다.
        // 다 넘으면 그중 가장 빠른 곳을 쓴다. (화면에 '조금 멀어요'로 표시된다)
        final maxWalk = avoidWalk ? 10 : 20;
        for (var i = 1; i < chosen.length; i++) {
          final (slot, place, _) = chosen[i];
          final previous = chosen[i - 1].$2;
          final minutes = await _realWalkMinutes(previous, place);
          if (minutes == null || minutes <= maxWalk) continue;

          final prev = _normalizeCoordinate(previous.x, previous.y);
          double from(KakaoPlace p) {
            final c = _normalizeCoordinate(p.x, p.y);
            return prev == null || c == null ? double.infinity : _meters(prev, c);
          }

          // 폐업·평점을 이미 확인한 후보(shortlist)를 먼저, 그다음 나머지에서 가까운 순
          final found = foundBySlot[slot];
          List<KakaoPlace> nearestOf(Iterable<KakaoPlace> list) => list
              .where((p) => !usedInCourse.contains(_placeKey(p)))
              .toList()
            ..sort((a, b) => from(a).compareTo(from(b)));
          final checked = nearestOf(found?.shortlist.map((c) => c.place) ?? const []);
          final others = [
            ...checked,
            ...nearestOf(found?.all ?? const [])
                .where((p) => !checked.any((c) => _placeKey(c) == _placeKey(p))),
          ];

          var best = place;
          var bestMinutes = minutes;
          for (final other in others.take(3)) {
            final m = await _realWalkMinutes(previous, other);
            if (m == null || m >= bestMinutes) continue;
            best = other;
            bestMinutes = m;
            if (m <= maxWalk) break;
          }
          if (identical(best, place)) continue;

          debugPrint('실제 도보 $minutes분이라 ${place.name} → ${best.name}($bestMinutes분)으로 바꿈');
          usedInCourse.remove(_placeKey(place));
          usedInCourse.add(_placeKey(best));
          _shownPlaceKeys.add(_placeKey(best));
          // AI가 쓴 추천 이유는 바뀐 장소와 맞지 않으므로 지운다.
          chosen[i] = (slot, best, '');
        }
      }

      if (chosen.isEmpty) {
        return null;
      }

      // 장소가 다 정해진 뒤 칸 종류에 맞춰 시간을 나눈다. (중간 칸이 비어도 시간이 어긋나지 않게)
      final categories = [for (final c in chosen) categoryFor(c.$2, c.$1)];
      final times = timeSlotsFor(data, categories);

      var stops = <CourseStop>[];
      final details = <PlaceDetail>[];
      final infos = <GooglePlace?>[];
      for (var i = 0; i < chosen.length; i++) {
        final kind = stopKinds[categories[i]]!;
        // 코드가 대신 고른 곳은 아직 조회 안 했을 수 있다 (메모리에 있으면 바로 돌려준다).
        final info = await _placeInfo.lookup(chosen[i].$2);
        infos.add(info);
        _addKakaoStop(
          stops,
          details,
          chosen[i].$2,
          category: categories[i],
          timeRange: times[i],
          icon: kind.$2,
          color: kind.$3,
          reason: chosen[i].$3,
          info: info,
        );
      }

      // 코드가 대신 고른 곳(AI 실패, 실제 걷는 시간으로 교체)에도 AI가 이유를 쓴다.
      stops = await _withReasons(data, stops, infos);

      final aiGenerated = plan != null || aiPicked > 0;

      return RecommendedCourse(
        // 코스 이름은 고른 것으로 코드가 만든다. (AI가 실패해도 같은 형식, docs/specs/course_rules.md)
        headerTitle: CourseTitle.build(data),
        estimatedDuration: '${data.durationHours}시간',
        stops: stops,
        detailStopIndex: 0,
        detail: details.first,
        summary: summary,
        aiGenerated: aiGenerated,
        notice: notice,
      );
    } catch (e) {
      debugPrint('Course API 오류: $e');
      return null;
    }
  }

  /// 모임 후보 한 코스 (docs/specs/group_recommend.md 4-3).
  /// [plan]의 칸 순서·검색어로 후보를 찾고 (영업시간·폐업·평점·피할 것은 [_slotCandidates]가 거른다),
  /// AI가 1번 장소를 고른 뒤 그 근처에서 나머지 칸을 고른다. AI가 못 고르면 좋은 순 첫 곳.
  /// [note]: 모임 정리와 이 코스의 기준 (AI에게 그대로 전한다)
  /// [used]: 고르지 않을 장소 key ('다 별로예요'로 빠진 곳)
  /// [maxWalkMinutes]: 방장이 정한 장소 사이 최대 도보 시간
  Future<GroupCourseBuild?> buildGroupCourse({
    required CourseFlowData data,
    required AiCoursePlan plan,
    required String note,
    required int maxWalkMinutes,
    Set<String> used = const {},
  }) async {
    final location = data.meetingLocation;
    if (location == null || plan.slots.isEmpty) return null;

    try {
      final maxHop = (maxWalkMinutes * 67 / 1.3).round();
      final order = plan.slots;
      final times = timeSlotsFor(data, order);
      final usedHere = {...used};
      var nextId = 1;
      String newId() => 'p${nextId++}';
      var aiPicked = 0;
      var title = '';
      var summary = '';
      final stops = <GroupBuiltStop>[];
      final foundBySlot = <String, ({List<KakaoPlace> all, List<AiCandidate> shortlist})>{};

      Future<({List<KakaoPlace> all, List<AiCandidate> shortlist})> find(
        String slot,
        SelectedLocation center,
        int radius,
        String time,
        String from, {
        List<String>? queries,
      }) =>
          _slotCandidates(
            slot,
            plan,
            data,
            center: center,
            radius: radius,
            visitAt: _visitTime(data, time),
            used: usedHere,
            fromLabel: from,
            newId: newId,
            queries: queries,
          );

      // AI가 고른 곳(후보에 있고, 아직 안 쓴 곳, 범위 안)이 아니면 좋은 순 첫 곳, 없으면 가장 가까운 곳
      void settle(String slot, AiCoursePick? pick, (double, double)? near, int maxMeters) {
        final found = foundBySlot[slot]!;
        double from(KakaoPlace p) {
          final c = _normalizeCoordinate(p.x, p.y);
          return near == null || c == null ? 0 : _meters(near, c);
        }

        String infoOf(KakaoPlace p) =>
            found.shortlist.where((c) => _placeKey(c.place) == _placeKey(p)).map((c) => c.info).firstOrNull ?? '';

        final choice = pick?.picks[slot];
        if (choice != null) {
          final match = found.shortlist.where((c) => c.id == choice.$1).map((c) => c.place).firstOrNull;
          if (match != null && !usedHere.contains(_placeKey(match)) && from(match) <= maxMeters) {
            aiPicked++;
            usedHere.add(_placeKey(match));
            stops.add(GroupBuiltStop(slot: slot, place: match, reason: choice.$2, verified: infoOf(match)));
            return;
          }
        }
        final rest = found.all.where((p) => !usedHere.contains(_placeKey(p))).toList();
        final best = rest.where((p) => from(p) <= maxMeters).firstOrNull ??
            (List.of(rest)..sort((a, b) => from(a).compareTo(from(b)))).firstOrNull;
        if (best == null) return;
        usedHere.add(_placeKey(best));
        stops.add(GroupBuiltStop(slot: slot, place: best, reason: '', verified: infoOf(best)));
      }

      // ── 1번: 만나는 곳 기준. 후보가 적으면 넓히고, 다 닫았으면 기본 검색어로 ──
      final first = order.first;
      // 만나는 곳 → 1번은 13분(700m) 안을 먼저 (방장이 정한 시간이 더 짧으면 그 안)
      final near = math.min(700, maxHop);
      var radius = near;
      for (final r in {near, maxHop, (maxHop * 1.5).round(), 2000}) {
        radius = r;
        foundBySlot[first] = await find(first, location, r, times.first, '만나는 곳에서');
        if (foundBySlot[first]!.shortlist.length >= 3) break;
      }
      if (_noneLeft(foundBySlot[first]!, usedHere)) {
        foundBySlot[first] = await find(first, location, 2000, times.first, '만나는 곳에서',
            queries: _defaultQueries(first, data));
        radius = 2000;
      }
      final pick1 = foundBySlot[first]!.shortlist.isEmpty
          ? null
          : await _ai.pick(data, plan, {first: foundBySlot[first]!.shortlist}, note: note);
      title = pick1?.title ?? '';
      summary = pick1?.summary ?? '';
      settle(first, pick1, _normalizeCoordinate(location.x, location.y), radius);
      if (stops.isEmpty) return null;

      // 1번이 만나는 곳에서 멀면 가까운 후보로 바꾼다 (13분 안 우선, 실제 도보 [maxWalkMinutes] 안)
      final closer = await _keepFirstClose(
        stops.first.place,
        foundBySlot[first]!.all,
        location,
        nearMeters: near,
        maxWalk: maxWalkMinutes,
        used: usedHere,
      );
      if (!identical(closer, stops.first.place)) {
        usedHere
          ..remove(_placeKey(stops.first.place))
          ..add(_placeKey(closer));
        stops[0] = GroupBuiltStop(slot: first, place: closer, reason: '', verified: '');
      }

      // ── 2·3번: 1번 장소 기준 [maxWalkMinutes] 안에서 ──
      final rest = order.skip(1).toList();
      if (rest.isNotEmpty) {
        final anchor = stops.first.place;
        final c = _normalizeCoordinate(anchor.x, anchor.y);
        final center = SelectedLocation(
          displayName: anchor.name,
          address: anchor.roadAddressName.isNotEmpty ? anchor.roadAddressName : anchor.addressName,
          x: c?.$1 ?? location.x,
          y: c?.$2 ?? location.y,
        );
        for (var i = 0; i < rest.length; i++) {
          foundBySlot[rest[i]] = await find(rest[i], center, maxHop, times[i + 1], '1번 장소에서');
          for (final r in [maxHop, 2000]) {
            if (!_noneLeft(foundBySlot[rest[i]]!, usedHere)) break;
            foundBySlot[rest[i]] = await find(rest[i], center, r, times[i + 1], '1번 장소에서',
                queries: _defaultQueries(rest[i], data));
          }
        }
        final pick2 = await _ai.pick(
          data,
          plan,
          {for (final slot in rest) slot: foundBySlot[slot]!.shortlist},
          fixed: '${stops.first.slot}: ${anchor.name}',
          note: note,
        );
        if ((pick2?.summary ?? '').isNotEmpty) summary = pick2!.summary;
        if (title.isEmpty) title = pick2?.title ?? '';
        for (final slot in rest) {
          final prev = stops.last.place;
          settle(slot, pick2, _normalizeCoordinate(prev.x, prev.y), maxHop);
        }

        // ── 실제 길로 확인: 기준 시간을 넘으면 앞 장소에서 가까운 다른 후보로 ──
        for (var i = 1; i < stops.length; i++) {
          final previous = stops[i - 1].place;
          final minutes = await _realWalkMinutes(previous, stops[i].place);
          if (minutes == null || minutes <= maxWalkMinutes) continue;
          final p = _normalizeCoordinate(previous.x, previous.y);
          double dist(KakaoPlace x) {
            final c = _normalizeCoordinate(x.x, x.y);
            return p == null || c == null ? double.infinity : _meters(p, c);
          }

          final others = foundBySlot[stops[i].slot]!.all.where((x) => !usedHere.contains(_placeKey(x))).toList()
            ..sort((a, b) => dist(a).compareTo(dist(b)));
          for (final other in others.take(3)) {
            final m = await _realWalkMinutes(previous, other);
            if (m == null || m > maxWalkMinutes) continue;
            usedHere
              ..remove(_placeKey(stops[i].place))
              ..add(_placeKey(other));
            stops[i] = GroupBuiltStop(slot: stops[i].slot, place: other, reason: '', verified: '');
            break;
          }
        }
      }

      return GroupCourseBuild(
        stops: stops,
        title: title,
        summary: summary,
        aiGenerated: aiPicked > 0,
        alternatives: {for (final e in foundBySlot.entries) e.key: e.value.all},
      );
    } catch (e) {
      debugPrint('모임 코스 만들기 실패: $e');
      return null;
    }
  }

  /// 모임 코스끼리 같은 장소를 비교할 때 쓰는 key
  String placeKeyOf(KakaoPlace place) => _placeKey(place);

  /// 약속 시작 시간과 함께 보낼 시간으로 식사/카페/활동 시간대를 나눈다.
  /// 4시간(18:00 시작)이면 18:00~19:30 / 19:40~21:00 / 21:00~22:00.
  List<String> _timeSlots(CourseFlowData data) {
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final total = data.durationHours * 60;

    int roundTo5(double minutes) => (minutes / 5).round() * 5;

    final mealEnd = start + roundTo5(total * 0.375);
    final cafeStart = mealEnd + 10;
    final cafeEnd = start + roundTo5(total * 0.75);
    final end = start + total;

    String fmt(int minutes) {
      final m = minutes % (24 * 60);
      return '${(m ~/ 60).toString().padLeft(2, '0')}:'
          '${(m % 60).toString().padLeft(2, '0')}';
    }

    return [
      '${fmt(start)} ~ ${fmt(mealEnd)}',
      '${fmt(cafeStart)} ~ ${fmt(cafeEnd)}',
      '${fmt(cafeEnd)} ~ ${fmt(end)}',
    ];
  }

  /// 피할 요소 · 못 먹는 음식 → 제외할 카카오 업종 키워드.
  /// 업종 이름(예: '음식점 > 한식 > 해물,생선 > 회')의 각 단계에 키워드가 포함되면 제외한다.
  static const Map<String, List<String>> _excludedCategoryKeywords = {
    '술자리': ['술집', '포장마차', '호프', '이자카야', '와인바', '칵테일바'],
    '해산물': ['해물', '생선', '조개', '대게', '랍스터', '장어', '아귀', '복어', '횟집', '초밥', '해산물'],
    '갑각류': ['대게', '꽃게', '킹크랩', '랍스터', '새우'],
    '회·날것': ['횟집', '초밥', '육회', '사시미'],
    '매운 음식': ['마라', '떡볶이', '닭발', '쭈꾸미', '낙지', '불닭'],
  };

  /// 업종 단계 이름이 정확히 이것과 같을 때 제외 (짧아서 포함 여부로 보면 오탐이 나는 경우)
  static const Map<String, List<String>> _excludedCategoryExact = {
    '해산물': ['회'],
    '회·날것': ['회'],
  };

  /// 업종 제외만으로는 메뉴 성분까지 보장할 수 없으므로,
  /// 못 먹는 음식을 하나라도 입력했으면 결과 화면에서 직접 확인을 안내한다.
  static bool needsDietaryNotice(CourseFlowData data) {
    return data.dietaryRestrictions.isNotEmpty ||
        data.dietaryNote.trim().isNotEmpty;
  }

  List<KakaoPlace> _excludeAvoided(
      List<KakaoPlace> places,
      CourseFlowData data,
      ) {
    final reasons = [...data.avoidFactors, ...data.dietaryRestrictions];

    final keywords = reasons
        .expand((reason) => _excludedCategoryKeywords[reason] ?? const <String>[])
        .toSet();
    final exact = reasons
        .expand((reason) => _excludedCategoryExact[reason] ?? const <String>[])
        .toSet();

    if (keywords.isEmpty && exact.isEmpty) return places;

    return places.where((place) {
      final segments = place.categoryName
          .split('>')
          .map((segment) => segment.trim());

      final excluded = segments.any(
        (segment) =>
            exact.contains(segment) ||
            keywords.any((keyword) => segment.contains(keyword)),
      );

      if (excluded) {
        debugPrint('취향 제외: ${place.name} (${place.categoryName})');
      }
      return !excluded;
    }).toList();
  }

  // ── 추천 코스 편집 (바꾸기 / 빼기 / 추가) ──

  /// 장소 종류: 이름 → (검색어, 아이콘, 색)
  static const Map<String, (List<String>, IconData, Color)> stopKinds = {
    '식사': (['맛집', '음식점'], Icons.restaurant, Color(0xFFE8734A)),
    '카페': (['카페', '커피'], Icons.local_cafe, Color(0xFFC98B4A)),
    '디저트': (['디저트', '베이커리'], Icons.cake, Color(0xFFD9779B)),
    '활동': (['놀거리', '전시회', '가볼만한곳'], Icons.park, Color(0xFF4A7BC9)),
    '술집': (['술집', '와인바'], Icons.local_bar, Color(0xFF8E5BC9)),
  };

  /// 코스 구성 칸. 칸마다 한 곳씩, 최대 3곳이다.
  static const List<String> slots = ['식사', '카페', '활동'];

  /// 장소 종류가 어느 칸에 속하는지 (술집은 식사 칸, 디저트는 카페 칸)
  static String slotOf(String category) => switch (category) {
        '술집' => '식사',
        '디저트' => '카페',
        _ => category,
      };

  /// 칸마다 '직접 찾기'에서 고를 수 있는 종류: (이름, 검색어, 장소 종류)
  static const Map<String, List<(String, List<String>, String)>> slotSearches = {
    '식사': [
      ('음식점', ['맛집', '음식점'], '식사'),
      ('술집', ['술집', '와인바'], '술집'),
    ],
    '카페': [
      ('카페', ['카페', '커피'], '카페'),
      ('디저트', ['디저트', '베이커리'], '디저트'),
      ('북카페', ['북카페'], '카페'),
    ],
    '활동': [
      ('놀거리', ['놀거리', '방탈출', '보드게임카페'], '활동'),
      ('전시', ['전시회', '미술관'], '활동'),
      ('공원', ['공원', '산책로'], '활동'),
    ],
  };

  static bool _isCafeLike(String categoryName) =>
      ['카페', '디저트', '베이커리', '제과', '간식']
          .any(categoryName.contains);

  /// 검색 결과가 이 칸에 맞는 장소인지 (직접 검색해도 다른 칸 장소는 고를 수 없게)
  static bool fitsSlot(KakaoPlace place, String slot) {
    final name = place.categoryName;
    if (name.isEmpty) return true;
    final isFood = ['음식점', '술집', '주점'].any(name.contains);
    final isCafe = _isCafeLike(name);
    // 방탈출·보드게임카페 같은 테마카페는 활동으로 본다.
    final isThemeCafe = name.contains('테마카페');

    return switch (slot) {
      '식사' => isFood && !isCafe,
      '카페' => isCafe,
      _ => isThemeCafe || (!isFood && !isCafe),
    };
  }

  /// 이 칸에서 고른 장소의 종류 (식사 칸의 술집, 카페 칸의 디저트 가게 구분)
  static String categoryFor(KakaoPlace place, String slot) {
    final name = place.categoryName;
    return switch (slot) {
      '식사' => ['술집', '주점'].any(name.contains) ? '술집' : '식사',
      '카페' => ['디저트', '베이커리', '제과', '간식'].any(name.contains)
          ? '디저트'
          : '카페',
      _ => slot,
    };
  }

  /// [stop]을 같은 종류의 다른 장소로 바꾼다. 코스에 이미 있거나 이미 보여준 곳([exclude])은 뺀다.
  /// [nearX]/[nearY]: 앞 장소(1번이면 만나는 곳) 좌표. 그 근처 20분 안에서 처음 추천과 똑같이
  /// 좋은 순으로 후보를 모으고(평점·리뷰 수·최근 블로그 글) AI가 고른다.
  /// [stop]에 장소가 있으면(다시 추천) 사용자가 넘긴 곳으로 기억해서, AI가 비슷한 곳을 피하게 한다.
  /// AI가 실패하면 가장 좋은 후보. (docs/specs/course_distance_rules.md 7번)
  Future<CourseStop?> findAlternative(
      CourseFlowData data,
      CourseStop stop,
      Set<String> exclude, {
      double? nearX,
      double? nearY,
      }) async {
    final meeting = data.meetingLocation ??
        CourseApiServiceLocation.selectedLocation;
    if (meeting == null) throw Exception('만날 장소가 정해지지 않았어요.');

    final avoidWalk = data.avoidFactors.contains('걷는 거리가 먼 곳');
    final maxHop = avoidWalk ? 500 : 1000;
    final near = nearX == null || nearY == null
        ? null
        : _normalizeCoordinate(nearX, nearY);
    final center = near == null
        ? meeting
        : SelectedLocation(
            displayName: '',
            address: meeting.address,
            x: near.$1,
            y: near.$2,
          );
    final radius = near == null ? 2000 : maxHop;

    final slot = slotOf(stop.category);
    if (stop.name.isNotEmpty) _rejected.add('${stop.category}: ${stop.name}');

    // 처음 추천의 AI 기획(칸별 검색어)을 그대로 쓴다. 디저트·술집처럼 칸보다 좁은 종류는 그 종류의 검색어로.
    final plan = identical(data, _lastPlanData) ? _lastPlan : null;
    final narrower = stop.category != slot ? stopKinds[stop.category]?.$1 : null;

    var nextId = 1;
    final found = await _slotCandidates(
      slot,
      plan,
      data,
      center: center,
      radius: radius,
      visitAt: _visitTime(data, stop.timeRange),
      used: const {},
      fromLabel: near == null ? '만나는 곳에서' : '앞 장소에서',
      newId: () => 'p${nextId++}',
      queries: narrower,
      excludeNames: exclude,
    );
    if (found.all.isEmpty) return null;

    // AI가 좋은 순 후보 중에서 고른다. 넘긴 장소를 알려 줘서 비슷한 곳을 피하게 한다.
    final pick = found.shortlist.isEmpty
        ? null
        : await _ai.pick(
            data,
            plan ?? AiCoursePlan(slots: [slot], queries: const {}, concept: ''),
            {slot: found.shortlist},
            note: _rejected.isEmpty
                ? '이 칸의 장소를 다른 곳으로 바꾸려고 해.'
                : '이 칸의 장소를 다른 곳으로 바꾸려고 해. 사용자가 마음에 안 들어서 넘긴 곳: '
                    '${_rejected.join(', ')}. 넘긴 곳들에서 취향을 짐작해서, 비슷한 느낌은 피하고 더 맞을 만한 곳을 골라.',
          );
    final choice = pick?.picks[slot];
    final candidate = found.shortlist.where((c) => c.id == choice?.$1).firstOrNull;
    final place = candidate?.place ?? found.all.first;

    final info = await _placeInfo.lookup(place);
    final result = toCourseStop(
      place,
      category: stop.category,
      timeRange: stop.timeRange,
      icon: stop.icon,
      color: stop.color,
      info: info,
    );
    _shownPlaceKeys.add(_placeKey(place));
    if (candidate != null && (choice?.$2 ?? '').isNotEmpty) return result.withReason(choice!.$2);
    // AI가 못 고른 경우에도 이유는 따로 붙인다.
    return (await _withReasons(data, [result], [info])).first;
  }

  /// 이유가 빈 장소들에 AI 추천 이유를 한 번에 붙인다. AI가 실패하면 그대로 (화면에 이유 상자가 안 보인다).
  Future<List<CourseStop>> _withReasons(
    CourseFlowData data,
    List<CourseStop> stops,
    List<GooglePlace?> infos,
  ) async {
    final missing = [
      for (var i = 0; i < stops.length; i++)
        if (stops[i].reason.isEmpty) i,
    ];
    if (missing.isEmpty) return stops;

    final reasons = await _ai.explain(data, [
      for (final i in missing)
        (
          name: stops[i].name,
          category: stops[i].info.split('·').first.trim(),
          info: i < infos.length && infos[i] != null ? PlaceInfoService.summaryFor(infos[i]!) : '',
        ),
    ]);
    if (reasons == null) return stops;

    final result = List.of(stops);
    for (var k = 0; k < missing.length; k++) {
      if (reasons[k].isNotEmpty) result[missing[k]] = stops[missing[k]].withReason(reasons[k]);
    }
    return result;
  }

  /// 직접 찾기 검색어. 짧은 말("파스타")은 그대로, 문장은 AI가 그 칸의 검색어로 바꾼다.
  Future<List<String>> queriesForSearch(String slot, String text) async {
    final query = text.trim();
    final isSentence = query.contains(' ') || query.length >= 8;
    if (!isSentence) return [query];
    return await _ai.queriesFromSentence(slot, query) ?? [query];
  }

  /// 직접 찾기로 고른 가게에 Google Places 정보(사진·평점)를 붙여 장소로 만든다.
  Future<CourseStop> toCourseStopWithInfo(
    KakaoPlace place, {
    required String category,
    required IconData icon,
    required Color color,
  }) async {
    return toCourseStop(
      place,
      category: category,
      timeRange: '',
      icon: icon,
      color: color,
      info: await _placeInfo.lookup(place),
    );
  }

  /// 편집용 장소 검색 (만날 장소 주변, 피할 요소·못 먹는 음식 제외)
  Future<List<KakaoPlace>> searchForEdit(
      CourseFlowData data,
      List<String> queries,
      ) async {
    final location = data.meetingLocation ??
        CourseApiServiceLocation.selectedLocation;
    if (location == null) {
      throw Exception('만날 장소가 정해지지 않았어요.');
    }
    return _excludeAvoided(await _searchWithFallbacks(queries, location), data);
  }

  CourseStop toCourseStop(
      KakaoPlace place, {
        required String category,
        required String timeRange,
        required IconData icon,
        required Color color,
        GooglePlace? info,
      }) {
    final stops = <CourseStop>[];
    _addKakaoStop(
      stops,
      <PlaceDetail>[],
      place,
      category: category,
      timeRange: timeRange,
      icon: icon,
      color: color,
      info: info,
    );
    return stops.first;
  }

  /// 편집으로 순서·장소 수가 바뀌었을 때 시간대 다시 나누기.
  /// 기본 순서(식사 → 카페 → 활동)면 처음 추천과 같은 시간대를 쓰고,
  /// 아니면 칸 종류에 따라 나눈다. 식사·카페는 활동보다 1.5배 길게 잡아서
  /// 식사를 뒤로 옮겨도 식사 시간이 줄지 않게 한다.
  List<String> timeSlotsFor(CourseFlowData data, List<String> categories) {
    if (categories.isEmpty) return const [];
    final kinds = categories.map(slotOf).toList();
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final total = data.durationHours * 60;

    final bounds = splitMinutes(start: start, total: total, kinds: kinds);
    // 기본 순서(식사 → 카페 → 활동)이고 식사 시각을 옮기지 않았으면 처음 추천과 같은 시간을 쓴다.
    if (kinds.join() == slots.join() && bounds[1] == splitMinutes(start: start, total: total, kinds: kinds, keepMeal: true)[1]) {
      return _timeSlots(data);
    }

    String fmt(int minutes) {
      final m = minutes % (24 * 60);
      return '${(m ~/ 60).toString().padLeft(2, '0')}:'
          '${(m % 60).toString().padLeft(2, '0')}';
    }

    return [
      for (var i = 0; i < kinds.length; i++) '${fmt(bounds[i])} ~ ${fmt(bounds[i + 1])}',
    ];
  }

  /// 식사가 점심·저녁 시간대에 시작하도록 칸 순서를 고친다. (docs/specs/course_rules.md R1)
  /// 지금 순서로 이미 시간대 안이거나, 약속이 식사 시간대에 걸치지 않으면 그대로.
  /// 아니면 식사를 시간대 안에서 시작하는 첫 자리로 옮긴다.
  /// 예: 15:00~19:00에 식사 → 카페 → 활동이면 카페 → 식사 → 활동 (식사 17:30~)
  /// 코스 칸 순서.
  /// - 사용자가 코스 구성을 골랐으면 고른 순서 그대로 (식사 시각은 시간 나누기에서 맞춘다).
  /// - 안 골랐으면 AI 순서(실패하면 식사 → 카페 → 활동). AI가 식사를 식사 시간대 밖에 두면
  ///   (예: 15시 시작인데 식사가 맨 앞) 시간대 안으로 옮긴다. 브레이크 타임(15~17시)엔 문 연 식당이 적다.
  /// - 탐색에서 고른 가게가 있으면 그 칸이 1번이고, 칸 수는 그대로 둔다.
  static List<String> courseOrder(
    CourseFlowData data,
    List<String>? aiSlots, {
    String? startSlot,
  }) {
    final picked = data.courseSlots;
    final base = picked.isNotEmpty ? List.of(picked) : mealInWindow(data, aiSlots ?? slots);
    if (startSlot == null) return base;
    final count = picked.isNotEmpty ? picked.length : slots.length;
    return [startSlot, ...base.where((s) => s != startSlot)].take(count).toList();
  }

  static List<String> mealInWindow(CourseFlowData data, List<String> order) {
    final meal = order.indexOf('식사');
    if (meal < 0) return order;
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final total = data.durationHours * 60;

    bool fits(List<String> o) {
      final bounds = splitMinutes(start: start, total: total, kinds: o);
      final at = bounds[o.indexOf('식사')];
      return _mealWindows.any((w) => at >= w.$1 && at <= w.$2 - 60);
    }

    if (fits(order)) return order;
    for (var i = 0; i < order.length; i++) {
      if (i == meal) continue;
      final moved = List.of(order)
        ..removeAt(meal)
        ..insert(i, '식사');
      if (fits(moved)) return moved;
    }
    return order;
  }

  /// 식사 시간대 (분). 점심 11:00~14:00, 저녁 17:30~20:30 (docs/specs/course_rules.md R1)
  static const _mealWindows = [(11 * 60, 14 * 60), (17 * 60 + 30, 20 * 60 + 30)];

  /// 칸마다 시작·끝 시각(분)을 나눈다. 결과는 칸 수 + 1개의 경계 (첫 값 = 시작, 끝 값 = 끝).
  /// 1. 칸 비중(식사·카페 1.5, 활동 1)대로 나눈다.
  /// 2. 식사가 점심·저녁 시간대에 걸치는 약속인데 식사가 그 시간대 밖이면, 앞뒤 칸 시간을 늘리고 줄여서
  ///    식사를 시간대 안으로 옮긴다. 다른 칸은 30분 이상 남기고, 필요하면 식사를 60분까지 줄인다.
  ///    (식사가 맨 앞이거나 맨 뒤면 시작·끝에 붙어 있어서 옮기지 않는다)
  /// [keepMeal]: 2번을 하지 않는다 (비교용)
  static List<int> splitMinutes({
    required int start,
    required int total,
    required List<String> kinds,
    bool keepMeal = false,
  }) {
    final weights = [for (final k in kinds) k == '활동' ? 1.0 : 1.5];
    final sum = weights.fold<double>(0, (a, b) => a + b);
    final unit = total / sum;
    int round5(num minutes) => (minutes / 5).round() * 5;

    final bounds = [
      for (var i = 0; i <= kinds.length; i++)
        start + round5(unit * weights.take(i).fold<double>(0, (a, b) => a + b)),
    ];
    bounds[kinds.length] = start + total;

    final meal = kinds.indexOf('식사');
    if (keepMeal || meal <= 0 || meal == kinds.length - 1) return bounds;

    final end = start + total;
    final mealStart = bounds[meal];
    final mealLength = bounds[meal + 1] - mealStart;

    // 약속과 겹치는 식사 시간대 (식사가 이미 그 안에 들어가 있으면 그대로)
    final window = _mealWindows
        .where((w) => w.$1 < end && w.$2 > start)
        .firstOrNull;
    if (window == null) return bounds;

    // 식사 "시작"이 시간대 안이면 된다. 끝나는 시각은 시간대를 조금 넘어도 괜찮다.
    // (저녁: 17:30~19:30 사이에 시작, 점심: 11:00~13:00 사이에 시작)
    const minOther = 30;
    const minMeal = 60;
    final lastStart = window.$2 - minMeal;
    if (mealStart >= window.$1 && mealStart <= lastStart) return bounds;
    final before = meal;
    final after = kinds.length - meal - 1;
    final earliest = start + minOther * before;
    final latest = end - minOther * after;

    // 너무 이르면 시간대 시작으로 늦추고, 너무 늦으면 마지막 시작 시각으로 당긴다.
    var length = mealLength;
    var target = mealStart < window.$1 ? window.$1 : lastStart;
    if (target + length > latest) length = (latest - target).clamp(minMeal, mealLength);
    target = round5(target.clamp(earliest, latest - length));
    if (target == mealStart && length == mealLength) return bounds;

    // 식사 앞 칸들은 [start, target], 뒤 칸들은 [target + length, end]에 비중대로 다시 나눈다.
    List<int> spread(int from, int to, List<double> w) {
      final s = w.fold<double>(0, (a, b) => a + b);
      return [
        for (var i = 0; i < w.length; i++) from + round5((to - from) * w.take(i).fold<double>(0, (a, b) => a + b) / s),
      ];
    }

    return [
      ...spread(start, target, weights.sublist(0, meal)),
      target,
      ...spread(target + length, end, weights.sublist(meal + 1)),
      end,
    ];
  }

  // ── 친구들과 함께(모임) 추천에서 재사용하는 공개 도우미 ──

  /// 여러 검색어로 장소 후보를 모은다. (카카오 → 네이버 대체)
  Future<List<KakaoPlace>> searchPlaces(
      List<String> queries,
      SelectedLocation location,
      {int radius = 2000}
      ) =>
      _searchWithFallbacks(queries, location, radius: radius);

  /// 피할 요소·못 먹는 음식에 해당하는 업종을 뺀다.
  List<KakaoPlace> excludeAvoided(
      List<KakaoPlace> places,
      CourseFlowData data,
      ) =>
      _excludeAvoided(places, data);

  /// 약속 시간대를 식사/카페/활동 시간으로 나눈다.
  List<String> timeSlots(CourseFlowData data) => _timeSlots(data);

  /// 누구와·분위기·상황·시간대에 맞는 활동 장소 후보 (여러 종류를 섞어서)
  Future<List<KakaoPlace>> searchActivities(
      CourseFlowData data,
      SelectedLocation location,
      ) =>
      _searchMixed(_activityQueries(data), location);

  bool dataHasAnyPreference(
      CourseFlowData data,
      ) {
    return data.foodTypes.isNotEmpty ||
        data.moods.isNotEmpty ||
        data.priorities.isNotEmpty ||
        data.situation != null ||
        data.withWhom.isNotEmpty;
  }

  String _signature(
      CourseFlowData data,
      SelectedLocation location,
      ) {
    return '${location.x},${location.y}'
        '|${data.mode}'
        '|${data.foodTypes}'
        '|${data.moods}'
        '|${data.priorities}'
        '|${data.situation}'
        '|${data.withWhom}'
        '|${data.avoidFactors}'
        '|${data.dietaryRestrictions}';
  }

  String _placeKey(KakaoPlace place) {
    return place.id.isNotEmpty
        ? place.id
        : place.name;
  }

  /// 여러 검색어를 순서대로 시도해서 후보를 충분히 모은다.
  /// 첫 검색어 결과가 비어 있어도 다음 검색어로 채워서 코스가 줄어들지 않게 한다.
  Future<List<KakaoPlace>> _searchWithFallbacks(
      List<String> queries,
      SelectedLocation location,
      {int radius = 2000}
      ) async {
    final merged = <KakaoPlace>[];
    final seen = <String>{};

    for (final query in queries) {
      final places =
      await _searchKakaoWithNaverFallback(
        query,
        location,
        radius: radius,
      );

      for (final place in places) {
        if (seen.add(_placeKey(place))) {
          merged.add(place);
        }
      }

      if (merged.length >= 8) {
        break;
      }
    }

    return merged;
  }

  Future<List<KakaoPlace>>
  _searchKakaoWithNaverFallback(
      String query,
      SelectedLocation location,
      {int radius = 2000}
      ) async {
    try {
      final places =
      await _kakao.searchKeyword(
        query,
        size: 15,
        x: location.x,
        y: location.y,
        radius: radius,
      );

      if (places.isNotEmpty) {
        return places;
      }
    } catch (e) {
      debugPrint(
        'Kakao API 오류 [$query]: $e',
      );
    }

    try {
      final searchQuery =
          '${location.shortAddress} $query';

      final naverPlaces =
      await _naver.searchLocal(
        searchQuery,
        display: 5,
      );

      return naverPlaces
          .map(
            (place) => KakaoPlace(
          id: place.link,
          name: place.title,
          categoryName: place.category,
          addressName: place.address,
          roadAddressName:
          place.roadAddress,
          phone: '',
          placeUrl: place.link,
          x: double.tryParse(
            place.mapx,
          ) ??
              0,
          y: double.tryParse(
            place.mapy,
          ) ??
              0,
          distance: 0,
        ),
      )
          .toList();
    } catch (e) {
      debugPrint(
        'Naver API 오류 [$query]: $e',
      );
      return [];
    }
  }

  List<String> _foodQueries(
      CourseFlowData data,
      ) {
    if (data.foodTypes.isEmpty) {
      return data.mealTime == '브런치'
          ? const ['브런치', '맛집']
          : const ['맛집', '음식점'];
    }

    // 여러 음식이면 음식마다 검색어 하나씩 (각 음식 가게가 섞여 나오게). 직접 적은 음식이 맨 앞.
    final cuisines = _cuisines(data.foodTypes);
    if (cuisines.length >= 2) {
      final main = mainFood(cuisines);
      return [
        for (final food in [main, ...cuisines.where((f) => f != main)]) foodSearchTerms(food).first,
      ];
    }

    return [
      ...foodSearchTerms(mainFood(data.foodTypes)),
      '맛집',
    ].toSet().toList();
  }

  /// 식당을 찾을 대표 음식. '기타'에 직접 적은 음식(예: 마라탕)이 칩보다 구체적이라 먼저 쓴다.
  static String mainFood(List<String> foods) =>
      foods.firstWhere((f) => !OptionSets.foodTypes.contains(f), orElse: () => foods.first);

  /// 음식 취향 → 카카오 검색어.
  /// '아시아'는 카카오 업종 '아시아음식'(동남아·베트남·태국·인도·튀르키예 음식)으로 찾는다.
  /// ("아시아 맛집"으로 검색하면 상호에 '아시아'가 든 곳만 나온다)
  static List<String> foodSearchTerms(String food) => switch (food) {
        '아시아' => const ['아시아음식', '베트남음식', '태국음식', '인도음식'],
        _ => ['$food 맛집', food],
      };

  /// 식사 종류 음식 (분식·샐러드 칩은 아님). '기타'에 직접 적은 음식(예: 마라탕)도 식사로 본다.
  static const _mealCuisines = ['한식', '양식', '일식', '중식', '아시아'];

  static List<String> _cuisines(List<String> foods) => foods
      .where((f) => _mealCuisines.contains(f) || !OptionSets.foodTypes.contains(f))
      .toList();

  // ── 활동 장소 검색어 ──
  // 누구와(가장 강한 조건) → 분위기 → 상황 순서로 검색어를 모으고,
  // 활동 시작 시각이 늦으면 일찍 닫는 곳(전시·공방 등) 대신 밤에 갈 만한 곳을 쓴다.

  static const _activityByCompanion = <String, List<String>>{
    '아이와 함께': ['체험관', '박물관', '공원'],
    '가족': ['박물관', '전시회', '산책'],
    '부모님': ['전시회', '산책', '박물관'],
    '반려동물과': ['애견동반', '공원', '산책'],
    '단체 모임': ['볼링장', '노래방', '보드게임카페'],
  };

  /// 사용자가 고른 '하고 싶은 활동' → 검색어 (가장 강한 조건이라 맨 앞에 쓴다)
  static const _activityByChoice = <String, List<String>>{
    '전시': ['전시회', '미술관', '갤러리'],
    '산책': ['공원', '산책'],
    // 쇼핑: 둘러볼 만한 곳만. 검색 잡음(인터넷쇼핑몰, 간판만 ○○백화점인 동네 가게)은 [isShoppingSpot]으로 거른다.
    '쇼핑': ['백화점', '복합쇼핑몰', '소품샵', '팝업스토어', '아울렛'],
    '체험·공방': ['공방', '원데이클래스'],
    '게임·오락': ['보드게임카페', '방탈출', '오락실'],
    '야경': ['야경', '전망대'],
    '독서': ['북카페', '서점'],
    '공연·영화': ['영화관', '공연장'],
  };

  /// 쇼핑 검색어
  static const _shoppingQueries = {'백화점', '복합쇼핑몰', '소품샵', '팝업스토어', '아울렛'};

  /// 둘러보며 쇼핑할 만한 곳인지 (카카오 분류 기준, 실측)
  /// - 백화점: "가정,생활 > 백화점 > 현대백화점" (간판만 백화점인 정육점·페인트 가게는 아님)
  /// - 복합쇼핑몰(스타필드 등), 상설할인매장(아울렛), 인테리어장식판매(소품샵), 팝업스토어
  /// - 인터넷쇼핑몰(통신판매) 사무실은 아님
  static bool isShoppingSpot(String categoryName) {
    final segments = categoryName.split('>').map((s) => s.trim()).toList();
    if (segments.any((s) => s.contains('인터넷쇼핑몰') || s == '통신판매')) return false;
    return segments.contains('백화점') ||
        segments.any((s) =>
            ['복합쇼핑몰', '상설할인매장', '인테리어장식판매', '팝업스토어'].any(s.contains));
  }

  static const _activityByMood = <String, List<String>>{
    '자연 친화적': ['산책', '공원'],
    '조용한': ['북카페', '전시회'],
    '활기찬': ['오락실', '노래방'],
    '힙한': ['팝업스토어', '전시회'],
    '고급스러운': ['전시회', '야경'],
    '아늑한': ['북카페', '공방'],
  };

  /// 상황별 (낮, 밤) 검색어
  static const _activityBySituation = <String, (List<String>, List<String>)>{
    '데이트': (['전시회', '공방', '영화관'], ['야경', '영화관', '보드게임카페']),
    '일상 데이트': (['영화관', '산책', '전시회'], ['야경', '영화관', '보드게임카페']),
    '기념일': (['전시회', '공방', '야경'], ['야경', '영화관']),
    '생일': (['공방', '전시회', '방탈출'], ['야경', '노래방', '방탈출']),
    '특별한 날': (['전시회', '공방', '야경'], ['야경', '영화관']),
    '가벼운 모임': (['보드게임카페', '방탈출', '오락실'], ['노래방', '보드게임카페', '오락실']),
    '활동적인 날': (['방탈출', '볼링장', '클라이밍', '오락실'], ['방탈출', '볼링장', '오락실']),
    '여가 / 힐링': (['공원', '산책', '북카페', '식물원'], ['야경', '산책', '북카페']),
  };

  /// 밤에는 대부분 문을 닫는 곳
  static const _closesEarly = {
    '전시회', '공방', '박물관', '체험관', '식물원', '팝업스토어', '클라이밍',
    '미술관', '갤러리', '원데이클래스', '백화점', '소품샵', '아울렛',
  };

  /// 3곳 코스 기준 활동 시작 시각(분). 20시 이후거나 새벽이면 '밤'
  bool _isNightActivity(CourseFlowData data) {
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final activityStart = (start + data.durationHours * 60 * 0.75).round() % (24 * 60);
    return activityStart >= 20 * 60 || activityStart < 6 * 60;
  }

  List<String> _activityQueries(
      CourseFlowData data,
      ) {
    final night = _isNightActivity(data);
    final situation = _activityBySituation[data.situation];

    // 고른 활동이 여러 개면 활동마다 첫 검색어부터 번갈아 넣어 골고루 찾는다.
    final chosen = [
      for (final a in data.activities)
        [...?_activityByChoice[a]].where((q) => !(night && _closesEarly.contains(q))).toList(),
    ];
    final chosenQueries = <String>[
      for (var i = 0; i < 5; i++)
        for (final list in chosen)
          if (i < list.length) list[i],
    ];

    final queries = <String>[
      ...chosenQueries,
      for (final who in data.withWhom) ...?_activityByCompanion[who],
      for (final mood in data.moods) ...?_activityByMood[mood],
      if (situation != null) ...(night ? situation.$2 : situation.$1),
      // 조건이 없거나 결과가 적을 때를 위한 기본값
      ...(night ? const ['야경', '보드게임카페'] : const ['가볼만한곳', '전시회']),
      '공원',
    ];

    // 중복 제거, 밤이면 일찍 닫는 곳 제외, 검색 호출이 너무 많지 않게 6개까지
    return queries
        .where((q) => !(night && _closesEarly.contains(q)))
        .toSet()
        .take(6)
        .toList();
  }

  /// 활동으로 추천하지 않는 업종 (넓은 검색어 결과에 섞여 나와도 뺀다)
  /// (인터넷쇼핑몰·건설자재처럼 "쇼핑몰", "백화점" 검색에 섞여 나오는 곳도 뺀다)
  static const _excludedActivityCategories = [
    '키즈카페', '소품', '인터넷쇼핑몰', '통신판매', '건설자재', '산업용품', '정육점',
  ];

  bool _isExcludedActivity(KakaoPlace place) => place.categoryName
      .split('>')
      .map((segment) => segment.trim())
      .any((segment) =>
          _excludedActivityCategories.any((word) => segment.contains(word)));

  /// 여러 검색어 결과를 검색어마다 [perQuery]곳씩 번갈아 섞는다. (활동 장소용)
  /// (첫 검색어 결과만으로 후보가 다 채워져 한 종류만 나오는 것을 막는다)
  Future<List<KakaoPlace>> _searchMixed(
      List<String> queries,
      SelectedLocation location, {
        int perQuery = 3,
        int radius = 2000,
      }) async {
    final results = await Future.wait(
      queries.map((q) => _searchKakaoWithNaverFallback(q, location, radius: radius)),
    );
    final lists = [
      for (var i = 0; i < queries.length; i++)
        results[i]
            .where((place) => !_isExcludedActivity(place))
            // 쇼핑 검색어 결과는 실제로 둘러볼 만한 쇼핑 장소만
            .where((place) =>
                !_shoppingQueries.contains(queries[i]) || isShoppingSpot(place.categoryName))
            .toList(),
    ];

    final merged = <KakaoPlace>[];
    final seen = <String>{};
    for (var i = 0; i < perQuery; i++) {
      for (final list in lists) {
        if (i < list.length && seen.add(_placeKey(list[i]))) {
          merged.add(list[i]);
        }
      }
    }
    return merged;
  }

  /// 좌표를 WGS84 경도/위도로 맞추고, 한국 범위를 벗어나면 null 을 반환합니다.
  /// - 카카오 결과: 이미 WGS84 (예: 126.97, 37.56)
  /// - 네이버 대체 결과: 1e7 을 곱한 정수 형태 (예: 1269780493) → 나눠서 변환
  /// 두 좌표 (경도, 위도) 사이의 직선거리 (m)
  double _meters((double, double) a, (double, double) b) {
    const earthRadius = 6371000.0;
    double rad(double deg) => deg * math.pi / 180;
    final dLat = rad(b.$2 - a.$2);
    final dLng = rad(b.$1 - a.$1);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(a.$2)) *
            math.cos(rad(b.$2)) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * earthRadius * math.asin(math.sqrt(h));
  }

  (double, double)? _normalizeCoordinate(double x, double y) {
    var lng = x;
    var lat = y;
    if (lng.abs() > 1000) lng = lng / 1e7;
    if (lat.abs() > 1000) lat = lat / 1e7;

    final inKorea = lng >= 124 && lng <= 132 && lat >= 33 && lat <= 39;
    return inKorea ? (lng, lat) : null;
  }

  void _addKakaoStop(
      List<CourseStop> stops,
      List<PlaceDetail> details,
      KakaoPlace place, {
        required String category,
        required String timeRange,
        required IconData icon,
        required Color color,
        String reason = '',
        GooglePlace? info,
      }) {
    final location =
    place.roadAddressName.isNotEmpty
        ? place.roadAddressName
        : place.addressName;

    final distanceText =
    place.distance > 0
        ? ' · ${(place.distance / 1000).toStringAsFixed(1)}km'
        : '';

    final coordinate = _normalizeCoordinate(place.x, place.y);

    stops.add(
      CourseStop(
        category: category,
        timeRange: timeRange,
        name: place.name,
        info:
        '${place.categoryName.isEmpty ? category : place.categoryName}'
            ' · $location$distanceText',
        icon: icon,
        color: color,
        x: coordinate?.$1,
        y: coordinate?.$2,
        placeUrl: place.placeUrl,
        reason: reason,
        photoUrl: info == null ? '' : _placeInfo.photoUrlOf(info),
        rating: info?.rating,
        ratingCount: info?.userRatingCount ?? 0,
        googlePlaceId: info?.id ?? '',
      ),
    );

    details.add(
      PlaceDetail(
        category:
        place.categoryName.isEmpty
            ? category
            : place.categoryName,
        rating: 0,
        reviewCount: 0,
        description:
        '선택한 위치 주변의 실제 장소입니다.',
        hours:
        '영업시간은 장소 상세 페이지에서 확인해주세요.',
        menu:
        '대표 메뉴 정보는 장소 상세 페이지에서 확인해주세요.',
        priceRange:
        '가격 정보는 장소 상세 페이지에서 확인해주세요.',
        facility:
        place.phone.isEmpty
            ? '전화번호 정보 없음'
            : place.phone,
        icon: icon,
        color: color,
      ),
    );
  }
}

extension on SelectedLocation {
  String get shortAddress {
    final parts = address.split(' ');

    if (parts.length >= 3) {
      return '${parts[0]} ${parts[1]} ${parts[2]}';
    }

    return address;
  }
}