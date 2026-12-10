import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/activity_catalog.dart';
import '../data/big_places.dart';
import '../data/food_catalog.dart';
import '../data/han_river_parks.dart';
import '../models/models.dart';
import '../models/transport.dart';
import 'ai_course_service.dart';
import 'blog_activity_service.dart';
import 'cafe_seating.dart';
import 'chain_store.dart';
import 'course_title.dart';
import 'google_places_service.dart';
import 'kakao_hours_service.dart';
import 'kakao_local_service.dart';
import 'naver_search_service.dart';
import 'place_conditions.dart';
import 'place_info_service.dart';
import 'reach_service.dart';
import 'reservation_hint.dart';
import 'ride_leg_service.dart';
import 'ride_legs.dart';
import 'tmap_service.dart';
import 'visit_service.dart';
import 'weather_service.dart';
import '../utils/kst.dart';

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

/// 사용자가 고른 음식(식사 칸)·하고 싶은 활동(활동 칸) 하나: 이름, 후보에 없을 때 찾을 검색어, 이 칸 장소가 그것에 맞는지.
/// [fallback]: 고른 것을 찾아도 후보에 하나도 없을 때 대신 찾을 검색어와 맞다고 볼 곳
/// (활동 하위를 근처에서 못 찾으면 같은 대분류의 다른 하위, 2026-12-03 활동 세분화 5.7)
typedef _Choice = ({
  String name,
  List<String> queries,
  bool Function(KakaoPlace) matches,
  ({List<String> queries, bool Function(KakaoPlace) matches})? fallback,
});

/// 한 칸의 후보 ([CourseApiService._slotCandidates] 결과)
/// - all: 거른 뒤 남은 전체, 좋은 순. 앞의 [checked]곳은 Google·블로그로 확인한 곳, 그 뒤는 확인 안 한 곳
/// - shortlist: AI에게 보여 줄 후보 (확인한 곳)
/// - failed: 이 칸을 찾다가 검색이 통째로 실패한 적이 있는지 (연결 문제)
/// (2026-11-24 버그 점검 M1·L2: 확인한 곳 수와 검색 실패를 함께 돌려준다)
typedef _Found = ({List<KakaoPlace> all, List<AiCandidate> shortlist, int checked, bool failed});

/// 확인한 후보 하나의 순서 값 ([CourseApiService._slotCandidates]의 등급·점수). 등급은 작을수록, 점수는 클수록 좋다.
/// 탈것을 고른 코스에서 근처 후보와 먼 곳 후보를 같은 기준으로 견줄 때 쓴다 (2026-12-05 이동 수단).
/// [rideTier]: 타고 갈 까닭이 되는 등급만 (2026-12-08 S09: '검증 약함'은 빼고 본다. 근처 카페가 후기가 적다고
/// 23분을 타고 가지 않는다).
typedef _Rank = ({int tier, int rideTier, double score});

/// 직접 입력한 음식에 맞는 확인된 후보 하나 ([CourseApiService.typedFoodUsesChain])
typedef TypedFoodCandidate = ({bool chain, double score, double? rating, int reviews});

/// 2·3번 칸 준비 결과: 칸마다 후보, AI가 고른 곳 (후보가 없어 AI를 안 불렀거나 AI가 실패하면 null)
typedef _RestPlan = ({Map<String, _Found> foundBySlot, AiCoursePick? pick});

/// 장소 검색이 (모든 검색어에서) 실패했다: 대부분 연결 문제.
/// '근처에 없음'(빈 결과)과 구분해서 화면에 '연결 문제'로 알린다. (2026-11-24 버그 점검 L2)
class CourseSearchException implements Exception {
  final Object? cause;

  const CourseSearchException([this.cause]);

  @override
  String toString() => 'CourseSearchException: 장소 검색 실패${cause == null ? '' : ' ($cause)'}';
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
/// [options]: 칸마다 확인을 마친 후보(그 시간 영업·폐업·평점·예산, AI에게 보여 준 후보와 검증 한 줄).
/// 모두가 덜 아쉽게 한 칸을 바꿀 때 쓴다 (GroupRecommendService.balance, 2026-11-26)
class GroupCourseBuild {
  final List<GroupBuiltStop> stops;
  final String title;
  final String summary;
  final bool aiGenerated;
  final Map<String, List<KakaoPlace>> alternatives;
  final Map<String, List<AiCandidate>> options;

  const GroupCourseBuild({
    required this.stops,
    required this.title,
    required this.summary,
    required this.aiGenerated,
    required this.alternatives,
    this.options = const {},
  });

  /// 장소만 바꾼 같은 코스
  GroupCourseBuild withStops(List<GroupBuiltStop> stops) => GroupCourseBuild(
        stops: stops,
        title: title,
        summary: summary,
        aiGenerated: aiGenerated,
        alternatives: alternatives,
        options: options,
      );
}

class CourseApiService {
  final KakaoLocalService _kakao =
  KakaoLocalService();

  final NaverSearchService _naver =
  NaverSearchService();

  final AiCourseService _ai;

  /// [ai]·[tmap]·[placeInfo]·[reach]·[rideLegs]: 테스트에서 가짜 서비스를 넣을 때만 쓴다. (앱에서는 그냥 CourseApiService())
  CourseApiService({
    AiCourseService? ai,
    TmapService? tmap,
    PlaceInfoService? placeInfo,
    ReachService? reach,
    RideLegService? rideLegs,
  })  : _ai = ai ?? AiCourseService(),
        _tmap = tmap ?? TmapService(),
        _placeInfo = placeInfo ?? PlaceInfoService(),
        _reach = reach ?? ReachService(),
        _rideLegs = rideLegs ?? RideLegService();

  /// 탈것 구간 재기 (결과 화면과 같은 값). 코스를 짤 때 탈것 구간이 '어디까지' 안인지 볼 때 쓴다 ([rideWithinRange])
  final RideLegService _rideLegs;

  /// 탈것 구간 [from]→[to]가 고른 '어디까지'([rangeMinutes]분) 안인지 (2026-12-07 기기 확인: 카페→먼 서점이 대중교통 37분인데
  /// '30분 안' 코스에 들어갔다. '어디까지' 동네는 만나는 곳에서 잰 것이라, 실제로 타는 앞 장소에서 다시 본다).
  /// 결과 화면과 같은 값([RideLegService.measure], 못 재면 어림)으로 본다. 안이면 그 분, 넘으면 null.
  /// [carNear]: 자차일 때 차를 세워 둔 곳(1번 장소)
  Future<int?> rideWithinRange(
    TransportMode mode,
    int rangeMinutes,
    (double, double) from,
    (double, double) to,
    DateTime departAt, {
    (double, double)? carNear,
  }) async {
    final leg = await _rideLegs.measure(mode: mode, from: from, to: to, departAt: departAt, carNear: carNear);
    return leg.minutes <= rangeMinutes ? leg.minutes : null;
  }

  /// 앞 장소에서 먼 곳으로 탈것 구간을 몇 곳까지 재 볼지 (대중교통 길찾기 하루 한도 때문에)
  static const int farRideChecks = 3;

  /// '어디까지 갈까요?' — 탈것을 고른 코스에서 먼 곳 후보를 찾을 동네 (만나는 곳 화면에서 잰 것을 기억해 다시 쓴다)
  final ReachService _reach;

  /// 마지막으로 추천한 코스의 AI 기획과 그 설문 (다시 추천에서 같은 검색어를 쓴다)
  static AiCoursePlan? _lastPlan;
  static CourseFlowData? _lastPlanData;

  /// 이 화면에서 사용자가 '다시 추천'으로 넘긴 장소 (예: "활동: 이상범가옥"). AI가 취향을 짐작하는 데 쓴다.
  final List<String> _rejected = [];
  final PlaceInfoService _placeInfo;
  final BlogActivityService _blog = BlogActivityService();

  /// 칸별 자리 조건을 블로그 후기로 확인 (2026-12-03 설문 바꾸기 3단계)
  final PlaceConditionService _conditionCheck = PlaceConditionService();

  /// "18:00 ~ 19:30" 시간대의 시작 시각 (약속 시작보다 이르면 자정을 넘긴 다음 날)
  DateTime _visitTime(CourseFlowData data, String timeRange) {
    final date = data.date ?? Kst.now();
    final parts = timeRange.split('~').first.trim().split(':');
    final hour = int.tryParse(parts.first.trim());
    // 2026-11-24 버그 점검 M4: 시간대가 비어 있으면(넣을 자리를 모름) 약속 시작 시각을 분까지 그대로 쓰고
    // 다음 날로 넘기지 않는다. (전에는 '시작 시각의 정시'를 써서 18:30 시작이면 18:00이 더 이르다고 보고 다음 날로 계산했다)
    if (hour == null) {
      return DateTime(date.year, date.month, date.day, data.startTime.hour, data.startTime.minute);
    }
    final minute = int.tryParse(parts.length > 1 ? parts[1].trim() : '0') ?? 0;
    final startMinutes = data.startTime.hour * 60 + data.startTime.minute;
    final nextDay = hour * 60 + minute < startMinutes ? 1 : 0;
    return DateTime(date.year, date.month, date.day + nextDay, hour, minute);
  }

  /// "18:00 ~ 19:30" 시간대에 머무는 시간(분). 모르면 60분, 너무 길면 150분까지만 본다.
  /// (2026-11-25 사용 테스트 S5: 영업시간 확인을 실제 칸 길이로 한다)
  static int stayMinutesOf(String timeRange) {
    final m = RegExp(r'(\d{1,2}):(\d{2})\s*~\s*(\d{1,2}):(\d{2})').firstMatch(timeRange);
    if (m == null) return 60;
    final start = int.parse(m[1]!) * 60 + int.parse(m[2]!);
    var end = int.parse(m[3]!) * 60 + int.parse(m[4]!);
    if (end <= start) end += 24 * 60;
    return (end - start).clamp(20, 150);
  }

  /// 칸마다 기본 검색어 (AI 기획이 없거나 AI 검색어로 못 찾았을 때)
  /// [at]: 이 칸에 도착하는 시각을 알면 (활동 칸의 밤 판단에 쓴다)
  List<String> _defaultQueries(String slot, CourseFlowData data, {DateTime? at}) => switch (slot) {
        '식사' => _foodQueries(data),
        // 동네 카페면 개인 카페가 많이 나오는 말까지. 프랜차이즈는 [_searchSlot]이 큰 브랜드를 따로 더 찾는다.
        '카페' => switch (data.cafeKind) {
            '동네' => const ['카페', '커피', '로스터리카페'],
            _ => const ['카페', '커피'],
          },
        '술집' => _barQueries(data),
        _ => _activityQueries(data, at: at),
      };

  /// 모임 점수 계산(AI 실패 때)에서 쓰는 칸별 기본 검색어
  List<String> defaultQueries(String slot, CourseFlowData data) => _defaultQueries(slot, data);

  /// 술집 칸 기본 검색어: 술집 자리 조건에 맞춰 (조용한 바 → 와인바·칵테일바, 왁자지껄 → 호프·포차)
  /// (2026-12-03 설문 바꾸기 3단계: 예전에는 분위기로 정했다)
  static List<String> _barQueries(CourseFlowData data) {
    final label = PlaceConditions.forSlot(data.activeConditions, '술집');
    return {
      if (label != null) ...PlaceConditions.extraQueries('술집', label),
      '술집',
      '이자카야',
      '와인바',
    }.take(4).toList();
  }

  /// 카페 종류로 '프랜차이즈'를 고르면 더 찾는 큰 카페 브랜드 (앉아서 머물 만한 곳 위주. 테이크아웃 위주 브랜드는 뺐다)
  static const List<String> franchiseCafeQueries = ['스타벅스', '투썸플레이스', '할리스', '폴바셋', '커피빈'];

  /// 카페 칸에서 고른 카페 종류에 맞는 곳만 남긴다 (2026-12-03 설문 바꾸기: 커피·디저트 → 동네 카페·프랜차이즈).
  /// - 동네: 브랜드가 보이지 않는 곳 (노티드처럼 매장이 몇 곳뿐이라 체인으로 치지 않는 브랜드도 뺀다)
  /// - 프랜차이즈: 체인 ([isChainPlace]. 매장 수를 모르는 브랜드는 부르기 전에 [ChainStore.prepare]로 센다)
  /// 맞는 곳이 하나도 없으면 그대로 둔다 (칸이 비지 않게).
  static List<KakaoPlace> fitCafeKind(List<KakaoPlace> places, String? kind) {
    bool fits(KakaoPlace p) => switch (kind) {
          '동네' => ChainStore.brandOf(p.name, p.categoryName) == null,
          '프랜차이즈' => isChainPlace(p),
          _ => true,
        };
    final fit = places.where(fits).toList();
    return fit.isEmpty ? places : fit;
  }

  /// 디저트·베이커리 가게인지 (카카오 분류: "음식점 > 카페 > 디저트카페", "음식점 > 간식 > 제과,베이커리" 등)
  static bool isDessertShop(String categoryName) =>
      const ['디저트', '베이커리', '제과', '케이크', '도넛', '아이스크림', '빙수', '와플'].any(categoryName.contains);

  /// 한 칸의 후보 검색. 활동·술집은 여러 종류가 섞이게, 나머지는 검색어를 차례로 시도한다.
  /// [perQuery]: 활동·술집에서 검색어마다 모으는 수 (다시 추천에서는 늘린다)
  /// [useCafeKind]: 첫 단계에서 고른 카페 종류를 지킬지 (채팅 수정·직접 찾기처럼 사용자가 말한 종류를 찾을 때는 false)
  /// 모든 검색어가 실패하면 [CourseSearchException]
  Future<List<KakaoPlace>> _searchSlot(
    String slot,
    List<String> queries,
    SelectedLocation location,
    CourseFlowData data,
    {int radius = 2000, int perQuery = 3, bool useCafeKind = true}
  ) async {
    // 음식을 여러 개 골랐으면 한 음식으로만 채워지지 않게 섞는다.
    final mixFoods = slot == '식사' && _cuisines(data).length >= 2;
    // 카페 브랜드 이름으로 찾을 때(직접 찾기의 '프랜차이즈')도 한 브랜드로만 채워지지 않게 섞는다
    final mixBrands = slot == '카페' && queries.length > 1 && queries.every(franchiseCafeQueries.contains);
    // 음식을 섞을 때는 음식마다 5곳씩 (3곳씩이면 영업시간·평점으로 거른 뒤 후보가 모자라 멀리까지 넓혀 찾게 됐다)
    var places = slot == '활동' || slot == '술집' || mixFoods || mixBrands
        ? await _searchMixed(
            queries,
            location,
            radius: radius,
            perQuery: mixFoods ? 5 : perQuery,
            // 활동은 칸에 맞고 잡음(주차장·숙박·학원 등)이 아닌 곳만 검색어마다 고른다
            keep: slot == '활동'
                ? (p) =>
                    !isActivityNoise(p) &&
                    fitsSlot(p, '활동', allowReadingCafe: ActivityCatalog.allowsReadingCafe(data.activities))
                : null,
            // 셀프사진관을 한 칸으로 고른 사람(다른 활동 없이)이면 즉석사진을 빼지 않는다 (2026-12-07 사용자 요청)
            keepPhotoBooth: slot == '활동' && keepsPhotoBooth(data),
          )
        : await _searchWithFallbacks(queries, location, radius: radius);

    // 키즈카페는 아이와 함께일 때만, 카페 칸에서 (아이는 놀고 부모는 쉬는 곳)
    if (slot == '카페') {
      if (withKids(data)) {
        // 키즈카페는 덧붙이는 후보라 검색이 실패해도 카페 후보는 그대로 쓴다.
        var kids = const <KakaoPlace>[];
        try {
          kids = await _searchKakaoWithNaverFallback('키즈카페', location, radius: radius);
        } on CourseSearchException {
          debugPrint('키즈카페 검색 실패: 카페 후보만 쓴다');
        }
        places = {
          for (final p in [...kids.take(3), ...places]) _placeKey(p): p,
        }.values.toList();
      } else {
        places = places.where((p) => !p.categoryName.contains('키즈카페')).toList();
      }
      // 2026-12-05 카페 칸은 앉아서 시간을 보낼 수 있는 곳만: 이름이 테이크아웃·포장 전문인 곳은 찾을 때부터 뺀다.
      // 나머지는 후보를 확인할 때 블로그 후기로 본다 ([CafeSeating], [_slotCandidates])
      places = places.where((p) => !CafeSeating.takeoutByName(p.name)).toList();
      // 첫 단계에서 고른 카페 종류 (동네 카페 / 프랜차이즈)
      if (useCafeKind && data.cafeKind == '프랜차이즈' && !mixBrands) {
        // '카페' 검색에는 개인 카페가 많이 나와서, 큰 브랜드를 브랜드마다 2곳씩 더 찾는다
        try {
          final brands = await _searchMixed(franchiseCafeQueries, location, radius: radius, perQuery: 2);
          places = {for (final p in [...places, ...brands]) _placeKey(p): p}.values.toList();
        } on CourseSearchException {
          debugPrint('프랜차이즈 카페 검색 실패: 찾은 카페만 쓴다');
        }
      }
      if (useCafeKind && data.cafeKind != null) {
        // 매장 수를 모르는 브랜드는 먼저 센다 (매장이 몇 곳뿐이면 프랜차이즈로 치지 않는다)
        if (data.cafeKind == '프랜차이즈') await ChainStore.prepare(places);
        places = fitCafeKind(places, data.cafeKind);
      }
    }
    return _excludeAvoided(places, data, recommending: true);
  }

  static bool withKids(CourseFlowData data) => data.withWhom.contains('아이와 함께');

  /// 직선거리(m) → 도보 시간(분). 실제 길은 직선보다 30% 정도 길고, 분당 67m(시속 4km)로 걷는다.
  static int walkMinutesFor(double meters) => (meters * 1.3 / 67).round();

  /// 장소 사이 도보 시간 기준(분) → 후보를 찾을 직선 반경(m). 실제 길이 30% 길어서 분당 약 50m
  /// (20분 1km, 15분 750m, 10분 500m. docs/specs/course_distance_rules.md)
  static int hopMetersFor(int minutes) => minutes * 50;

  /// 만나는 곳 → 1번 장소를 찾는 반경(m): 가까운 곳(13분, 10분 기준이면 8분)부터, 후보가 모자라면 넓힌다.
  /// 20분 [700, 1000, 1500, 2000] / 15분 [700, 750, 1500, 2000] / 10분 [400, 500, 1000]
  static List<int> firstRadiiFor(int minutes) => minutes <= 10
      ? const [400, 500, 1000]
      : {math.min(700, hopMetersFor(minutes)), hopMetersFor(minutes), 1500, 2000}.toList();

  final TmapService _tmap;

  /// 실제 길로 걷는 시간(분). 앱이 켜져 있는 동안 기억한다.
  static final Map<String, int?> _walkCache = {};

  /// 이보다 가까운 구간(직선, m)은 TMAP 대신 어림값으로 판정한다 (같은 건물·바로 옆 가게).
  /// TMAP이 출발·도착점을 건물 앞뒤의 다른 길에 붙이면 블록을 돌아 10분 넘게 나올 수 있다. (2026-11-24 버그 점검 M7)
  /// 2026-11-25 발표회: TMAP 무료 한도(보행자 경로 하루 1,000건)를 아끼려고 100m → 300m.
  /// 직선 300m는 어림값으로 걸어서 6분 안팎이라 걷는 시간 기준(10·15·20분)을 넘는 일이 드물다.
  static const double shortWalkMeters = 300;

  /// 1번 장소는 만나는 곳에서 가까워야 한다 (docs/specs/course_distance_rules.md 1번).
  /// [chosen]이 [nearMeters](13분) 밖인데 그 안에 다른 후보가 있으면 그중 좋은 순 첫 곳으로,
  /// 실제 도보가 [maxWalk]분을 넘으면 가까운 후보 중 실제로 [maxWalk]분 안인 곳으로 바꾼다. 바꿀 곳이 없으면 그대로.
  /// [all]: 이 칸 후보 (좋은 순), [used]: 이미 쓴 곳
  /// [accept]: 바꿀 곳으로 써도 되는지 (확인 안 한 후보는 영업시간 등을 조회해서 본다, M1). 없으면 모두 통과
  /// [tierOf]: 후보의 등급 ([_slotCandidates]의 순서, 작을수록 좋다. 모르면 null).
  /// 2026-12-08 (혼자 코스 시험 S14, 광화문역·궁·걷기 10분): 가깝다는 이유(13분 안 우선)로는 등급이 나빠지는 곳
  /// (고른 활동·음식이 아닌 곳, 피할 것에 걸리는 곳 등)으로 바꾸지 않는다. 경복궁(552m, 실제 8분)이 고른 활동이 아닌
  /// 청진공원(304m)으로 바뀌었다. 실제 도보가 [maxWalk]분을 넘어서 바꿀 때는 등급이 같거나 나은 곳부터 본다.
  Future<KakaoPlace> _keepFirstClose(
    KakaoPlace chosen,
    List<KakaoPlace> all,
    SelectedLocation meeting, {
    required int nearMeters,
    required int maxWalk,
    required Set<String> used,
    Future<bool> Function(KakaoPlace)? accept,
    bool avoidChains = false,
    int? Function(KakaoPlace)? tierOf,
  }) async {
    final origin = _normalizeCoordinate(meeting.x, meeting.y);
    if (origin == null) return chosen;
    double dist(KakaoPlace p) {
      final c = _normalizeCoordinate(p.x, p.y);
      return c == null ? double.infinity : _meters(origin, c);
    }

    Future<bool> ok(KakaoPlace p) async => accept == null || await accept(p);

    // 2026-11-26: 식사·카페·술집이면 체인이 아닌 곳을 가깝다는 이유로 체인으로 바꾸지 않는다
    bool allowed(KakaoPlace p) => !avoidChains || isChainPlace(chosen) || !isChainPlace(p);
    final others = all
        .where((p) => _placeKey(p) != _placeKey(chosen) && !used.contains(_placeKey(p)) && allowed(p))
        .toList();
    // [p]가 [than]보다 등급이 나쁜지 (둘 중 하나라도 모르면 나쁘지 않다고 본다: 예전처럼)
    bool worse(KakaoPlace p, KakaoPlace than) {
      final a = tierOf?.call(p);
      final b = tierOf?.call(than);
      return a != null && b != null && a > b;
    }
    var best = chosen;
    if (dist(best) > nearMeters) {
      for (final near in others.where((p) => dist(p) <= nearMeters && !worse(p, chosen)).take(3)) {
        if (!await ok(near)) continue;
        debugPrint('1번이 만나는 곳에서 멀어서 ${best.name}(${dist(best).round()}m) → ${near.name}(${dist(near).round()}m)');
        best = near;
        break;
      }
    }

    final minutes = await _realWalkFromMeeting(meeting, best);
    if (minutes == null || minutes <= maxWalk) return best;
    // 등급이 같거나 나은 곳을 가까운 순으로 먼저, 그다음 나머지를 가까운 순으로
    final closer = others.where((p) => _placeKey(p) != _placeKey(best)).toList()
      ..sort((a, b) {
        final byTier = (worse(a, best) ? 1 : 0).compareTo(worse(b, best) ? 1 : 0);
        return byTier != 0 ? byTier : dist(a).compareTo(dist(b));
      });
    for (final other in closer.take(3)) {
      final m = await _realWalkFromMeeting(meeting, other);
      if (m == null || m > maxWalk) continue;
      if (!await ok(other)) continue;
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
    // 2026-11-24 버그 점검 M7: 직선 [shortWalkMeters] 미만은 TMAP 대신 어림값 (같은 건물 지하 식당이 '멀다'고 빠지지 않게)
    final straight = _meters(a, b);
    if (straight < shortWalkMeters) return walkMinutesFor(straight);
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

  // ── 장소 사이 도보 시간 지키기 (docs/specs/course_distance_rules.md "칼같이", 2026-11-13) ──
  // 장소 사이 도보 시간 기준(혼자 20분, '걷는 거리가 먼 곳'을 피하면 10분, 모임은 방장이 정한 시간)을 넘는 코스는 내지 않는다.
  // 예전에는 기준을 넘는 대안밖에 없으면 그중 가장 빠른 곳을 그대로 쓰고, TMAP 조회가 실패하면 통과시켰다.

  /// 장소 사이 도보 시간(분): TMAP 실제 길, 조회에 실패하면 직선거리로 어림한다.
  /// 직선거리는 산·강·철길을 돌아가는 길을 모른다. (예: 원써드 → 더숲초소책방 직선 770m, 실제 30분)
  /// (기준을 지키는지 볼 때 '모름'으로 통과시키지 않으려고. 좌표가 없으면 0)
  Future<int> _walkOrEstimate((double, double)? a, (double, double)? b) async {
    final real = await _realWalkBetween(a, b);
    if (real != null) return real;
    return a == null || b == null ? 0 : walkMinutesFor(_meters(a, b));
  }

  /// [from]에서 걸어서 [maxWalk]분 안에 닿는 후보: 후보 순서(확인한 곳 먼저, 좋은 순)대로 실제 길을 재서
  /// 처음 통과한 곳 (최대 [tries]곳). 없으면 null.
  /// [to]: 다음 장소. 있으면 새 장소 → 다음 장소도 [maxWalk]분 안이어야 한다 (2026-11-24 버그 점검 H2)
  /// [accept]: 써도 되는 곳인지 (확인 안 한 후보는 영업시간 등을 조회해서 본다, M1). 없으면 모두 통과
  Future<(KakaoPlace, int)?> _firstWithinWalk(
    (double, double)? from,
    Iterable<KakaoPlace> candidates,
    int maxWalk, {
    (double, double)? to,
    int tries = 6,
    Future<bool> Function(KakaoPlace)? accept,
  }) async {
    for (final place in withinWalkOrder(from, candidates, maxWalk, to: to).take(tries)) {
      final at = _normalizeCoordinate(place.x, place.y);
      final minutes = await _walkOrEstimate(from, at);
      if (minutes > maxWalk) continue;
      if (to != null && await _walkOrEstimate(at, to) > maxWalk) continue;
      if (accept != null && !await accept(place)) continue;
      return (place, minutes);
    }
    return null;
  }

  /// 걸어서 너무 먼 곳을 바꿀 때 넣을 곳 (2026-12-08 혼자 코스 시험 S04).
  /// [avoidChain]이면 이미 찾은 후보[known] 중 체인 아닌 곳 → 앞 장소 둘레에서 다시 찾은 곳[around] 중 체인 아닌 곳 →
  /// (체인뿐이면 칸이 비지 않게) 체인 순서로 [_firstWithinWalk]를 본다. 아니면 [known] → [around] 순서 그대로.
  /// [around]는 필요할 때 한 번만 부른다 (검색·확인 요금). 전에는 자차로 한강공원에 간 뒤 카페를 바꿀 때 먼저 걸어갈 수
  /// 있는 곳이 체인(투썸플레이스·마호가니)이면 둘레에 개인 카페를 찾아보지 않고 그대로 넣었다.
  Future<(KakaoPlace, int)?> pickWithinWalk(
    (double, double)? from,
    List<KakaoPlace> known,
    int maxWalk, {
    required bool avoidChain,
    Future<bool> Function(KakaoPlace)? accept,
    Future<({List<KakaoPlace> places, Future<bool> Function(KakaoPlace)? accept})> Function()? around,
  }) async {
    bool plain(KakaoPlace p) => !avoidChain || !isChainPlace(p);
    var hit = await _firstWithinWalk(from, known.where(plain), maxWalk, accept: accept);
    if (hit != null) return hit;
    final near = around == null ? null : await around();
    if (near != null) {
      hit = await _firstWithinWalk(from, near.places.where(plain), maxWalk, accept: near.accept);
      if (hit != null) return hit;
    }
    if (!avoidChain) return null;
    hit = await _firstWithinWalk(from, known.where((p) => !plain(p)), maxWalk, accept: accept);
    if (hit != null || near == null) return hit;
    return _firstWithinWalk(from, near.places.where((p) => !plain(p)), maxWalk, accept: near.accept);
  }

  /// [place]가 앞 장소([from])에서, 그리고 다음 장소([to])까지 모두 걸어서 [maxWalk]분 안인지 (실제 길, 실패하면 어림값)
  Future<bool> _fitsWalk((double, double)? from, KakaoPlace place, (double, double)? to, int maxWalk) async {
    final at = _normalizeCoordinate(place.x, place.y);
    if (from != null && await _walkOrEstimate(from, at) > maxWalk) return false;
    if (to != null && await _walkOrEstimate(at, to) > maxWalk) return false;
    return true;
  }

  /// 후보 순서는 그대로 두고, 같은 곳은 한 번만, 일직선으로 걸어도 [maxWalk]분(분당 67m)이 넘는 곳만 뺀다.
  /// (실제 길은 일직선보다 짧을 수 없어서 재 볼 필요가 없다) [to]가 있으면 [to]까지도 같은 기준으로 본다.
  /// 2026-11-24 버그 점검 M6: 전에는 가까운 순으로 다시 세워서, 확인한 후보·좋은 순서를 버리고
  /// 확인 안 한 곳이나 취향과 무관한 곳이 들어갔다.
  static List<KakaoPlace> withinWalkOrder(
    (double, double)? from,
    Iterable<KakaoPlace> candidates,
    int maxWalk, {
    (double, double)? to,
  }) {
    double dist((double, double)? anchor, KakaoPlace p) {
      final c = _normalizeCoordinate(p.x, p.y);
      return anchor == null || c == null ? 0 : _meters(anchor, c);
    }

    final seen = <String>{};
    return [
      for (final p in candidates)
        if (seen.add(p.id.isNotEmpty ? p.id : p.name) &&
            dist(from, p) / 67 <= maxWalk &&
            dist(to, p) / 67 <= maxWalk)
          p,
    ];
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
  /// Google Places 요금 때문에 10곳 → 5곳 (2026-11-13). 모임 추천은 코스 3개 × 칸마다라서 조회가 많다.
  static const int _checkPerSlot = 5;

  /// 모임 식사 칸에서 한 음식의 확인한 곳이 모두 빠졌을 때 그 음식을 더 확인할 수, 칸 전체에서 더 확인할 수
  /// (2026-12-07 바뀐 설문 반영 확인 G2, [_slotCandidates])
  static const int recheckPerChoice = 3;
  static const int recheckLimit = 6;

  /// 한 칸의 후보 모으기 (docs/specs/course_distance_rules.md 3번, ai_course.md 4번)
  /// [center] 기준 [radius](걸어서 20분) 안에서 검색 → 피할 것 거르기 → 검색어와 잘 맞는 [_checkPerSlot]곳을
  /// Google Places·블로그로 확인해 폐업·영업시간·예산을 거르고 → **좋은 순(평점·리뷰 수·최근 블로그 글)**으로
  /// 6곳을 AI에게 보여 준다. 거리는 [radius] 안인지만 본다 (가까운 순으로 모으지 않는다).
  /// 결과는 [_Found]: all(거른 뒤 남은 전체, 좋은 순, 앞의 checked곳이 확인한 곳), shortlist(AI에게 보여 줄 후보)
  /// [queries]: 검색어를 직접 정할 때 (다시 추천에서 디저트·술집처럼 칸보다 좁은 종류)
  /// [excludeNames]: 이름으로 뺄 곳 (다시 추천에서 이미 보여 준 곳)
  /// [popular]: '요즘 인기' 코스(모임 C). 리뷰 수·최근 블로그 글 위주로 줄 세우고, 인기 기준
  ///   ([PlaceInfoService.isPopular])을 넘는 곳이 2곳 이상이면 그곳만 AI에게 보여 준다.
  /// [seen]: 이미 보여 준 곳 key (혼자 코스의 '다시 추천'). 빼지 않고 안 본 곳 뒤로 세운다. 모임은 쓰지 않는다.
  /// [perQuery]: 활동·술집에서 검색어마다 모으는 수 (다시 추천에서는 늘린다)
  /// [reachable]: 후보로 남길 조건 (다시 추천에서 다음 장소까지 걸어갈 수 있는 곳만)
  /// [ranks]: 확인한 곳마다 순서 값(등급·점수)을 적어 둘 곳 (장소 key → 값, 탈것 코스에서 근처·먼 곳을 견줄 때)
  /// [chainRule]: [queries]로 찾아도 설문처럼 체인을 뒤로 보내고, 체인 아닌 곳이 남으면 뺀다 (모임 요청 칩처럼 검색어가
  ///   음식·활동·자리 조건 표의 종류일 때. 사용자가 브랜드를 말한 게 아니다)
  Future<_Found> _slotCandidates(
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
    bool popular = false,
    Set<String> seen = const {},
    int perQuery = 3,
    bool Function(KakaoPlace)? reachable,
    int stayMinutes = 60,
    bool strictQueries = false,
    int checkCount = _checkPerSlot,
    int shortlistSize = 6,
    int choiceSearches = 4,
    Map<String, _Rank>? ranks,
    bool chainRule = false,
    bool dropWeak = false,
  }) async {
    // 2026-11-24 버그 점검 L2: 검색이 통째로 실패하면 빈 결과로 이어 가되, 실패했다는 것을 함께 돌려준다.
    var failed = false;
    final searchFrom = _normalizeCoordinate(center.x, center.y);
    Future<List<KakaoPlace>> search(List<String> words) async {
      try {
        // 사용자가 직접 말한 종류[queries]를 찾을 때는 첫 단계의 카페 종류로 거르지 않는다 (그 말대로 찾는다)
        final found = await _searchSlot(slot, words, center, data,
            radius: radius, perQuery: perQuery, useCafeKind: queries == null);
        // 2026-12-08 (혼자 코스 시험 S14): 궁·큰 공원은 이 칸을 찾는 곳에서 가장 가까운 문 자리로 옮긴다 ([BigPlaces]).
        // 거리·걷는 시간·지도가 모두 그 문 기준이 된다 (카카오 대표 좌표는 담 안쪽이라 멀게 나온다)
        if (searchFrom == null) return found;
        return [for (final p in found) BigPlaces.atGate(p, searchFrom) ?? p];
      } on CourseSearchException {
        failed = true;
        return const [];
      }
    }

    // 활동 칸에 북카페·갤러리카페 같은 '카페'는 넣지 않는다 (독서를 골랐으면 북카페·만화카페는 괜찮다)
    // (2026-11-25 사용 테스트 S3·G6: 카페 바로 다음 활동이 만화카페라 카페가 두 번 나왔다. 피드백 '활동 칸에 카페 섞이지 않게')
    // 설문으로 찾는 활동은 누구와 함께인지에 맞지 않는 곳(부모님과 노래방 등)과 칸 시간에 못 끝나는 곳(50분 칸의 영화관)도 뺀다.
    // (채팅 수정처럼 사용자가 직접 말한 종류[queries]는 그대로 찾는다)
    bool fits(KakaoPlace p) =>
        fitsSlot(p, slot, allowReadingCafe: ActivityCatalog.allowsReadingCafe(data.activities)) &&
        !(slot == '활동' &&
            queries == null &&
            (activityUnfitFor(p, data) || (isLongActivity(p) && stayMinutes < longActivityMinutes - 10)));

    var aiQueries = queries ?? plan?.queries[slot] ?? const <String>[];
    if (queries == null && slot == '활동') {
      // AI 기획 검색어 중 그 시각에 대부분 닫는 활동(저녁 전시·공방, 밤 팝업·소품샵)은 쓰지 않는다 (S3)
      aiQueries = aiQueries.where((q) => !activityQueryClosedAt(q, visitAt)).toList();
      // 2026-12-07 규칙 다시 짜기: 하고 싶은 활동을 골랐으면 AI 검색어 중 고른 활동을 찾는 말만 쓴다
      // (기기 확인: 책·음악·영화 등을 골랐는데 AI 기획 검색어가 '보드게임카페'·'코인노래방'이었다).
      // 고른 활동의 검색어는 아래에서 코드가 더한다.
      final chosenActivities = ActivityCatalog.slotValues(data.activities);
      if (chosenActivities.isNotEmpty) {
        final dropped = aiQueries.where((q) => !ActivityCatalog.queryFits(q, chosenActivities)).toList();
        if (dropped.isNotEmpty) {
          debugPrint('활동: 고른 활동과 다른 AI 검색어는 쓰지 않음 (${dropped.join(', ')})');
          aiQueries = aiQueries.where((q) => !dropped.contains(q)).toList();
        }
      }
      // AI 검색어에 코드가 고른 검색어(고른 활동·누구와·시간대에 맞는 이름난 거리·놀거리)를 더해 후보를 넓힌다.
      // 확인할 곳은 아래에서 매력 있는 순으로 고른다 (2026-11-25 활동 칸 다시 짜기:
      // AI 검색어가 '보드게임카페'·'방탈출'뿐이라 석촌호수에서 활동 칸이 통째로 빠졌다)
      aiQueries = {...aiQueries, ..._activityQueries(data, at: visitAt, stayMinutes: stayMinutes)}.take(6).toList();
      // 이름난 거리·명소(가볼만한곳)는 늘 한 번 찾아 둔다 (여의도 단체 생일: 게임·오락 검색어 6개로 다 차서
      // 근처에 놀거리가 없자 화랑만 남았다)
      if (!aiQueries.contains(attractionQuery)) aiQueries.add(attractionQuery);
    }
    var places = <KakaoPlace>[];
    if (aiQueries.isNotEmpty) {
      // AI 검색어는 엉뚱한 칸의 가게가 섞일 수 있어 칸에 맞는 곳만 남긴다.
      places = (await search(aiQueries)).where(fits).toList();
      // 직접 정한 검색어("홍대 조용한 전시")로 못 찾으면 끝 낱말("전시")로 한 번 더 (G6: 동네 이름이 섞여 0건이 됐다)
      if (places.isEmpty && queries != null) {
        final heads = headQueries(aiQueries);
        if (heads.isNotEmpty) places = (await search(heads)).where(fits).toList();
      }
    }
    // 채팅 수정처럼 사용자가 말한 종류만 찾을 때는 칸 기본 검색어로 넘어가지 않는다.
    // (G6: "조용한 전시로" 요청에 기본 검색어의 오락실·노래방·만화카페가 후보가 됐다)
    if (places.isEmpty && !strictQueries) {
      // 2026-11-24 버그 점검 H3: 기본 검색어 결과도 칸에 맞는 곳만 남긴다.
      // (밤 기본 검색어 '야경'·'보드게임카페'로 활동 칸에 커피 전문점, 술집 칸에 식당이 들어갔다)
      places = (await search(_defaultQueries(slot, data, at: visitAt))).where(fits).toList();
    }

    // 설문 답을 코드가 직접 지키는 부분 (검색어를 직접 정한 경우[queries]는 그 말대로만 찾는다)
    final fromSurvey = queries == null;
    // 2026-12-07 날씨 (docs/specs/weather.md): 약속 시간에 비·눈·미세먼지 나쁨·아주 추움/더움이면 활동 칸은 실내에서 찾는다.
    // 사용자가 직접 말한 종류[queries](채팅 수정 등)는 그 말대로 찾는다.
    final indoorWanted = fromSurvey && slot == '활동' && indoorOnly(data);

    // 반려동물과 함께면 카카오에서 '애견동반'으로 나오는 곳을 찾아 앞에 둔다.
    // (Google의 반려동물 정보 allowsDogs는 더 비싼 요금 등급이라 쓰지 않는다)
    final petKeys = <String>{};
    final petQueries = fromSurvey && data.withPet ? _petQueries[slot] : null;
    if (petQueries != null) {
      final pets = (await search(petQueries)).where(fits).toList();
      petKeys.addAll(pets.map(_placeKey));
      _petFriendlyKeys.addAll(petKeys);
      places = {for (final p in [...pets, ...places]) _placeKey(p): p}.values.toList();
    }

    // 2026-12-03 설문 바꾸기 3단계: 칸별 자리 조건 (식사·카페·술집. 활동 칸은 묻지 않는다).
    // 조건은 후보를 빼지 않고 순서만 바꾼다 (맞는 곳 → 모르는 곳 → 안 된다는 곳, 아래 [tier]).
    // 업종으로 가르는 조건(디저트 맛집·조용한 바·왁자지껄)과 넓은 자리는 그 종류 검색어로 더 찾아 후보에 넣는다.
    // 혼자면 단체석은 쓰지 않는다 ([CourseFlowData.activeConditions], 2026-12-07)
    final wantedLabel = fromSurvey ? PlaceConditions.forSlot(data.activeConditions, slot) : null;
    final wantedLabels = fromSurvey ? PlaceConditions.labelsFor(data.activeConditions, slot) : const <String>[];
    // 후기로 보는 조건 + 카카오맵 키워드로만 보는 조건(아늑한·테라스 등, 2026-12-10 [PlaceConditions.kakaoOnly])
    bool evidenceLabel(String l) => PlaceConditions.byReview(l) || PlaceConditions.kakaoOnly.contains(l);
    final reviewLabels = wantedLabels.where(evidenceLabel).toList();
    // 2026-12-07 (바뀐 설문 반영 확인 G1·G2): 모임에서 같은 칸 조건이 갈려 합칠 때 빠진 다른 사람의 조건.
    // 그 종류 검색어로도 찾고(술집 왁자지껄 → 호프·포차), 후기로 보는 조건(룸·콘센트 등)은 모두의 것을 확인한다.
    // 순서 점수([conditionRank])는 합친 조건만 본다. 누가 맞는지는 모임 만족도가 확인한 정보 줄의 근거로 본다.
    final otherLabels = !fromSurvey
        ? const <String>[]
        : [
            for (final v in data.otherConditions)
              if (PlaceConditions.slotOf(v) == slot && PlaceConditions.labelOf(v) != wantedLabel)
                PlaceConditions.labelOf(v),
          ];
    final checkLabels = [...reviewLabels, ...otherLabels.where(evidenceLabel)];
    if (wantedLabel != null || otherLabels.isNotEmpty) {
      final extra = {
        for (final label in [if (wantedLabel != null) wantedLabel, ...otherLabels])
          ...PlaceConditions.extraQueries(slot, label, hasFood: data.foodTypes.isNotEmpty),
      }.where((q) => !aiQueries.contains(q)).toList();
      if (extra.isNotEmpty) {
        final more = (await search(extra)).where(fits).toList();
        places = {for (final p in [...places, ...more]) _placeKey(p): p}.values.toList();
      }
    }
    // 업종으로 맞는지 (업종으로 가르는 조건이 아니면 null)
    // 2026-12-10: 업종으로 안 맞아도 카카오맵 키워드에 적혀 있으면 맞는 곳 (예: 고깃집이 아니어도 분위기 '활기찬')
    bool? categoryFit(KakaoPlace p) {
      if (wantedLabel == null) return null;
      final byCategory = PlaceConditions.fitsByCategory(slot, wantedLabel, p.categoryName, name: p.name);
      final k = byCategory == false ? KakaoHoursService.known(p.id) : null;
      if (k != null && PlaceConditions.kakaoVerdict(wantedLabel, k) == ConditionVerdict.yes) return true;
      return byCategory;
    }

    // 2026-12-07 결정 B (바뀐 설문 반영 확인 G3): 공원·산책을 고른 사람이 있고([HanRiverParks.wantsParkWalk])
    // 고른 걷는 거리 안에 한강공원이 있으면 활동 후보에 그 한강공원을 직접 넣는다. 카카오 '공원' 검색은 어린이·근린공원만
    // 돌려주고 '한강공원'을 찾으면 나들목·화장실이 나와서, 전에는 후보에 공원이 들어왔을 때만 한강공원으로 바꿀 수 있었다
    // (G3: 망원역에서 망원한강공원까지 약 1km인데 큰 공원을 고른 사람의 활동이 망리단길이 됐다).
    // 거리: 이 칸을 찾는 곳([center])에서 가장 가까운 공원 지점까지 걸어서(어림, [walkMinutesFor]) 고른 기준([CourseFlowData.walkLimit]) 안.
    // 이 칸을 찾는 반경(1번은 가까운 700m부터)보다 멀어도 후보로 둔다: 고른 거리 안이면 한강공원으로 (12/05 규칙과 같은 기준).
    // 실제 길은 코스를 짤 때 잰다. 타고 가는 한강공원은 지금처럼 공원·광장 자리를 바꾸는 규칙이 맡는다 ([hanRiverFrom]).
    String? hanRiverKey;
    // 비·눈·미세먼지 등으로 실내에서 찾을 때는 넣지 않는다 ([indoorWanted])
    if (fromSurvey && slot == '활동' && !indoorWanted && HanRiverParks.wantsParkWalk(data.activities)) {
      final hanRiver = hanRiverCandidate(center, maxWalk: data.walkLimit);
      if (hanRiver != null && fits(hanRiver)) {
        hanRiverKey = _placeKey(hanRiver);
        places = {for (final p in [hanRiver, ...places]) _placeKey(p): p}.values.toList();
      }
    }

    // 이름으로 뺄 곳(다시 추천에서 이미 보여 준 곳)은 고른 것이 있는지 보기 전에 뺀다 (M5)
    places = places.where((p) => !excludeNames.contains(p.name)).toList();

    final origin = _normalizeCoordinate(center.x, center.y);
    int metersOf(KakaoPlace p) {
      final c = _normalizeCoordinate(p.x, p.y);
      if (origin == null || c == null) return radius;
      return _meters(origin, c).round();
    }

    // 후보로 남길 수 있는 곳: 이번 코스에 아직 안 쓴 곳, 범위 안(위에서 넣은 한강공원은 고른 걷는 거리 안), (다시 추천이면) 다음 장소까지 걸어갈 수 있는 곳
    bool usable(KakaoPlace p) =>
        !used.contains(_placeKey(p)) &&
        (metersOf(p) <= radius || _placeKey(p) == hanRiverKey) &&
        (reachable == null || reachable(p));

    // 고른 음식(식사 칸)·하고 싶은 활동(활동 칸)이 후보에 하나도 없으면 그 음식·활동 검색어로 더 찾는다.
    // AI 검색어가 고른 것을 빠뜨려도(예: 한식·분식을 골랐는데 검색어가 한식뿐) 후보에는 들어가게 한다.
    // 2026-11-24 버그 점검 M5: '있는지'는 뺄 곳(이름·이미 쓴 곳·범위 밖)을 뺀 뒤, 이 칸에 맞는 곳만 보고 판단한다.
    // (다시 추천에서 바꾸려는 전망대를 '맞는 곳'으로 세어 야경 검색을 건너뛰고, 곧바로 그 전망대가 빠져 야경 후보가 0이 됐다)
    // 이미 보여 준 곳만 맞으면 '다시 추천'에서 새 곳이 나오게 더 찾는다.
    final choices = fromSurvey ? _choicesFor(slot, data, visitAt) : const <_Choice>[];
    // 2026-12-08 (혼자 코스 시험 S14, 광화문역·궁·걷기 10분): 고른 활동에 맞는 궁·큰 공원은 가장 가까운 문이
    // 이 칸 반경 안이면 후보에 넣는다 ([BigPlaces.near]). 카카오는 대표 좌표로 반경을 재서 경복궁(대표 좌표 735m,
    // 광화문 550m)이 반경 안 검색에 나오지 않았다. 실제 길은 코스를 짤 때 잰다.
    if (fromSurvey && slot == '활동' && !indoorWanted && searchFrom != null && choices.isNotEmpty) {
      final gates = [
        for (final p in BigPlaces.near(searchFrom, radius))
          if (fits(p) && !excludeNames.contains(p.name) && choices.any((c) => c.matches(p))) p,
      ];
      if (gates.isNotEmpty) {
        places = {for (final p in [...places, ...gates]) _placeKey(p): p}.values.toList();
      }
    }
    final foundFor = [for (final _ in choices) <String>{}];
    // 고른 것마다 더 찾는 검색은 [choiceSearches]번까지 (모임 코스 1개는 사람마다 하나씩 6번까지, 2026-12-03 새 규칙 ④)
    for (var c = 0, searched = 0; c < choices.length && searched < choiceSearches; c++) {
      if (places.any((p) =>
          usable(p) && !seen.contains(_placeKey(p)) && fits(p) && choices[c].matches(p))) {
        continue;
      }
      searched++;
      final more = (await search(choices[c].queries))
          .where((p) => fits(p) && !excludeNames.contains(p.name))
          .toList();
      foundFor[c].addAll(more.map(_placeKey));
      places = {for (final p in [...places, ...more]) _placeKey(p): p}.values.toList();
    }
    // 2026-12-03 활동 세분화(보고서 5.7): 고른 하위가 찾아도 없으면 같은 대분류의 다른 하위를 찾고, 그것을 맞는 곳으로 본다.
    // (예: 스케이트를 골랐는데 근처에 스케이트장이 없으면 볼링장·당구장. 코스 안내에 대신 고른 것을 알린다)
    final useFallback = <int>{};
    for (var c = 0; c < choices.length; c++) {
      final fallback = choices[c].fallback;
      if (fallback == null ||
          places.any((p) => usable(p) && fits(p) && (choices[c].matches(p) || foundFor[c].contains(_placeKey(p))))) {
        continue;
      }
      useFallback.add(c);
      if (fallback.queries.isEmpty || places.any((p) => usable(p) && fits(p) && fallback.matches(p))) continue;
      final more = (await search(fallback.queries))
          .where((p) => fits(p) && !excludeNames.contains(p.name))
          .toList();
      places = {for (final p in [...places, ...more]) _placeKey(p): p}.values.toList();
    }
    // 2026-12-07 날씨 ([indoorWanted]): 실내 활동 후보가 3곳이 안 되면 실내 놀거리 검색어로 더 찾고,
    // 실내가 하나라도 있으면 야외(공원·거리·궁·테마파크 등, [isWeatherExposed])는 후보에서 뺀다.
    // 실내가 하나도 없으면 야외를 그대로 두고 코스 안내가 알린다 ([weatherNotice]: "근처에 실내 활동이 없어 ○○을 넣었어요")
    if (indoorWanted) {
      bool indoor(KakaoPlace p) => usable(p) && fits(p) && !isWeatherExposed(p);
      if (places.where(indoor).length < 3) {
        final extra = indoorActivityQueries(data, at: visitAt, stayMinutes: stayMinutes)
            .where((q) => !aiQueries.contains(q))
            .toList();
        if (extra.isNotEmpty) {
          final more = (await search(extra)).where((p) => fits(p) && !excludeNames.contains(p.name)).toList();
          places = {for (final p in [...places, ...more]) _placeKey(p): p}.values.toList();
        }
      }
      if (places.any(indoor)) {
        final before = places.length;
        places = places.where((p) => !isWeatherExposed(p)).toList();
        if (places.length < before) {
          debugPrint('날씨(${data.weather?.headline}): 활동 후보에서 야외 ${before - places.length}곳 뺌');
        }
      }
    }
    // 고른 것에 맞는 곳: 업종·이름이 맞거나 그 검색어로 찾은 곳. 이 칸에 맞는 곳만 센다 (M5)
    // 작은 동네 공원은 '산책'을 고른 것을 채운 곳으로 치지 않는다. 한 사람이 고른 산책 때문에 밤 9시 근린공원이
    // 볼링장보다 앞에 섰다 (2026-11-25 시나리오 시험 G05 문래). 이름난 거리·큰 공원·하천길은 그대로 산책이다.
    // (2026-12-03: 산책·명소 '알아서'와 큰 공원·숲길·러닝도 같다, [ActivityCatalog.isWalkChoice])
    // 확인한 곳의 Google 정보 ([check]가 채운다). 공원·산책을 고른 활동은 리뷰가 많은 공원을 작은 공원으로 보지 않는다 ([isSmallPark])
    final infos = <String, GooglePlace?>{};
    final choiceTests = [
      for (var c = 0; c < choices.length; c++)
        (KakaoPlace p) =>
            fits(p) &&
            (useFallback.contains(c)
                ? choices[c].fallback!.matches(p)
                : (choices[c].matches(p) || foundFor[c].contains(_placeKey(p)))) &&
            !(slot == '활동' &&
                ActivityCatalog.isWalkChoice(choices[c].name) &&
                isSmallPark(p, reviews: infos[PlaceInfoService.keyOf(p)]?.userRatingCount)),
    ];
    bool matchesChoice(KakaoPlace p) => choiceTests.any((t) => t(p));

    // 범위 밖, 이번 코스에 이미 쓴 곳은 빼고, 아직 보여 준 적 없는 곳을 먼저.
    // 2026-11-24 버그 점검 H1: 이미 보여 준 곳도 빼지 않고 뒤로만 보낸다. (전에는 안 본 곳이 하나라도 있으면 본 곳을 아예 뺐다)
    var inRange = places.where(usable).toList();
    // 활동은 확인할 곳을 고르기 전에 업종·시각으로 매력 있는 곳을 앞에 세운다 (같으면 카카오 순서 그대로).
    // 확인은 앞의 [_checkPerSlot]곳만 해서, 동네 공원이 앞에 있으면 이름난 거리·궁을 확인하지도 못했다 (2026-11-25)
    if (slot == '활동') {
      inRange = _stableSortBy(
        inRange,
        (p) => activityAppealPenalty(p, data: data, at: visitAt, stayMinutes: stayMinutes),
      );
    }
    // 업종으로 맞는 곳(디저트 맛집·조용한 바·왁자지껄)을 확인할 곳을 고르기 전에 앞에 세운다 (같으면 카카오 순서 그대로)
    // 2026-12-05 카페 칸: 백화점·쇼핑몰 안 매장은 앉을 자리 있다는 후기가 있어야 넣어서([CafeSeating.needsProof]) 확인도 그다음에 한다
    // (한정선 더현대서울점처럼 포장만 하는 매장이 많다)
    // 업종으로 안 맞아도 카카오맵 키워드로 맞는 곳([categoryFit])을 알려면 카카오 정보가 먼저 있어야 한다.
    // 전에는 확인 단계에서야 받아서 처음 추천과 다시 추천(받아 둔 뒤)의 순서가 달랐다 (2026-12-10 점검).
    // 여기서 받은 것은 기억해 두어 아래 확인 단계는 다시 부르지 않는다
    if (wantedLabel != null && slot != '활동') {
      await KakaoHoursService.fetch([
        for (final p in inRange.take(24))
          if (PlaceConditions.fitsByCategory(slot, wantedLabel, p.categoryName, name: p.name) == false) p.id,
      ]);
    }
    if ((wantedLabel != null || slot == '카페') && slot != '활동') {
      inRange = _stableSortBy(
        inRange,
        (p) => (wantedLabel != null && categoryFit(p) == false ? 2 : 0) + (slot == '카페' && CafeSeating.inMall(p) ? 1 : 0),
      );
    }
    // 2026-12-07 (G1·G2): 모임에서 칸 조건이 갈렸으면 확인할 곳에 두 쪽이 다 들어가게 번갈아 세운다.
    // 업종으로 가르는 조건(조용한 바·왁자지껄·디저트 맛집)은 그 업종인 곳끼리, 후기로 보는 조건(콘센트·카공 등)이 있으면
    // 어느 업종 조건에도 안 맞는 보통 가게끼리 묶는다 (G1: 카페 후보 6곳이 모두 디저트카페라 카공을 바란 사람의 카페가 없었다)
    if (otherLabels.isNotEmpty && slot != '활동') {
      final labels = [if (wantedLabel != null) wantedLabel, ...otherLabels];
      final byCategory = [
        for (final l in labels)
          if (PlaceConditions.fitsByCategory(slot, l, '') != null) l,
      ];
      bool fitsLabel(KakaoPlace p, String l) =>
          PlaceConditions.fitsByCategory(slot, l, p.categoryName, name: p.name) == true;
      final kinds = <bool Function(KakaoPlace)>[
        for (final l in byCategory) (KakaoPlace p) => fitsLabel(p, l),
        if (labels.any(PlaceConditions.byReview)) (KakaoPlace p) => !byCategory.any((l) => fitsLabel(p, l)),
      ];
      if (kinds.length >= 2) inRange = orderForChoices<KakaoPlace>(inRange, kinds);
    }
    // 2026-11-26: 식사·카페·술집은 체인(본죽·스타벅스 등)을 맨 뒤로 보내 확인도 나중에 한다 (아래 AI 후보에서는 뺀다).
    // 사용자가 직접 말한 종류[queries](채팅 수정 등)는 그 말대로 찾으니 그대로 둔다.
    // 2026-12-03: 카페 종류로 '프랜차이즈'를 고르면 카페 칸은 체인을 찾는다 ([avoidsChains]).
    // 2026-12-08 (시연 P01): 모임 요청 칩(디저트 맛집 등)은 종류를 고른 것이라 설문처럼 체인을 피한다 ([chainRule]).
    // 전에는 '디저트 맛집' 요청 후보 1등이 설빙이라 합친 코스의 카페가 설빙이 됐다.
    final avoidChains = (fromSurvey || chainRule) && avoidsChains(slot, data.cafeKind);
    // 2026-12-02: 매장이 몇 곳뿐인 브랜드(노티드 등)는 체인이 아니다. 처음 보는 브랜드는 매장 수를 먼저 센다.
    if (avoidChains) await ChainStore.prepare(inRange);
    // 2026-12-02: 직접 입력한 음식(칩에 없는 음식, 예: 낙곱새)은 그 음식을 잘하는 집이 먼저다.
    // 그 음식에 맞는 체인도 개인 가게와 같이 확인하고, 확인한 뒤 체인 1등이 개인 가게 1등보다 확실히 낫거나
    // 개인 가게가 없을 때만 그 음식의 체인을 쓴다 ([typedFoodUsesChain]). 칩(한식·분식 등)은 그대로 개인 가게 먼저.
    // (2026-12-08 세부 종류도 칩이라 [FoodCatalog.isKnown]으로 가른다: 국물요리는 직접 적은 음식이 아니다)
    final typedIndexes = [
      for (var c = 0; c < choices.length; c++)
        if (slot == '식사' && !FoodCatalog.isKnown(choices[c].name)) c,
    ];
    bool matchesTyped(KakaoPlace p) => typedIndexes.any((c) => choiceTests[c](p));
    // 2026-12-08 (혼자 코스 시험 S01): 혼자 먹는 식사 칸은 2인분부터 받는 곳이 많은 업종(곱창·고기구이 등, [sharedDishPlace])을
    // 뒤로 보내고, 혼자 먹기 좋은 곳이 있으면 AI에게 보여 주지 않는다 (아래 forAi). 그 종류를 직접 고른 사람
    // (고기구이·족발·보쌈 세부, '곱창'처럼 직접 적은 음식)은 바란 것이라 그대로 둔다.
    final eatsAlone = fromSurvey && slot == '식사' && eatsAloneIn(data);
    bool kindChosen(KakaoPlace p) {
      for (var c = 0; c < choices.length; c++) {
        if (!FoodCatalog.isGroup(choices[c].name) && choiceTests[c](p)) return true;
      }
      return false;
    }

    bool soloShared(KakaoPlace p) => eatsAlone && sharedDishPlace(p) && !kindChosen(p);
    final chainOkFor = <int>{}; // 체인을 써도 되는 직접 입력 음식 (choices 번호, 확인 뒤에 정한다)
    bool chain(KakaoPlace p) =>
        avoidChains && isChainPlace(p) && !chainOkFor.any((c) => choiceTests[c](p));
    // 확인할 곳을 고를 때는 직접 입력한 음식에 맞는 체인도 뒤로 보내지 않는다 (확인해야 개인 가게와 비교할 수 있다)
    bool chainBeforeCheck(KakaoPlace p) => avoidChains && isChainPlace(p) && !matchesTyped(p);
    // 2026-12-08 (혼자 코스 시험 S02): 식사 칸은 고른 음식에 업종·이름이 맞는 곳을 그 음식 검색어로만 찾은 곳보다 먼저 확인한다.
    // 카카오는 메뉴로도 찾아서, AI 기획 없이 '파스타'로 찾으면 중식·스테이크집이 이탈리안보다 앞에 왔다. 확인은 앞의 5곳만이라
    // 이탈리안 가게는 확인하지도 못했다 (성수 토 18시: 후보가 스케줄 성수·미도인·희희 더블해피니스).
    bool kindMatch(KakaoPlace p) => choices.any((c) => c.matches(p));
    List<KakaoPlace> kindFirst(Iterable<KakaoPlace> list) => slot == '식사' && choices.isNotEmpty
        ? [...list.where(kindMatch), ...list.where((p) => !kindMatch(p))]
        : list.toList();
    final pool = [
      ...kindFirst(inRange.where((p) => !chainBeforeCheck(p) && !seen.contains(_placeKey(p)))),
      ...kindFirst(inRange.where((p) => !chainBeforeCheck(p) && seen.contains(_placeKey(p)))),
      ...kindFirst(inRange.where((p) => chainBeforeCheck(p) && !seen.contains(_placeKey(p)))),
      ...kindFirst(inRange.where((p) => chainBeforeCheck(p) && seen.contains(_placeKey(p)))),
    ];

    // 검색어와 잘 맞는 순서(카카오 정확도순)로 [_checkPerSlot]곳을 확인한다. Google과 블로그는 동시에 조회.
    // 확인할 곳에 고른 음식·활동이 하나씩은 들어가게 번갈아 세운다 (반려동물이면 애견동반으로 나온 곳 먼저).
    final ordered = orderForChoices<KakaoPlace>(
      pool,
      choiceTests,
      first: petKeys.isEmpty ? null : (KakaoPlace p) => petKeys.contains(_placeKey(p)),
    );
    // 확인한 곳과 확인 결과 ([check]가 채운다. [picked]·[activities]·[seats]는 같은 순서)
    final picked = <KakaoPlace>[];
    final activities = <BlogActivity?>[];
    final evidence = <String, List<ConditionEvidence>>{};
    final seats = slot == '카페' ? <SeatEvidence>[] : null;
    final excluded = <String>{};
    // 예산만 넘어서 뺀 곳 (다른 기준은 모두 통과). 이 칸에 남는 곳이 하나도 없을 때만 다시 넣는다 (아래)
    final overBudget = <String>{};

    // [batch]를 확인해서 [picked] 뒤에 붙이고, 뺄 곳은 [excluded]에 넣는다. Google과 블로그는 동시에 조회.
    Future<void> check(List<KakaoPlace> batch) async {
      final lookups = await Future.wait([
        _placeInfo.lookupAll(batch),
        Future.wait(batch.map(_blog.activity)),
        // 칸별 자리 조건 중 후기로 보는 것(단체석·주차 등)은 같은 때에 블로그 후기로 확인한다 (조건 하나에 검색 한 번).
        // 넓은 자리·매장 안 화장실은 그 뒤 AI가 후기 조각을 읽는다 (이 칸의 후보를 모아 AI 한 번, [PlaceConditionService.checkPlaces])
        _conditionCheck.checkPlaces(batch, checkLabels),
        // 2026-12-05 카페 칸은 앉아서 시간을 보낼 수 있는 곳만: 같은 때에 "이름 구 좌석" 블로그 후기로 본다 ([CafeSeating])
        if (slot == '카페') _conditionCheck.checkSeats(batch),
        KakaoHoursService.fetch([for (final p in batch) if (!hoursNotNeeded(p)) p.id]),
      ]);
      infos.addAll(lookups[0] as Map<String, GooglePlace?>);
      // 2026-12-10 카카오맵 정보 ([KakaoHoursService]): Google·블로그와 같은 때에 받아 둔 것.
      // Google에 영업시간이 없는 곳은 카카오맵 영업시간으로 본다 (밤 9시 코스에 오후 7시에 닫는 연희김밥이 들어갔다)
      final kakaoHours = lookups.last as Map<String, KakaoPlaceHours>;
      final blog = lookups[1] as List<BlogActivity?>;
      final found = lookups[2] as List<List<ConditionEvidence>>;
      final seatOf = slot == '카페' ? lookups[3] as List<SeatEvidence> : null;
      for (var i = 0; i < batch.length; i++) {
        final p = batch[i];
        picked.add(p);
        activities.add(blog[i]);
        evidence[_placeKey(p)] = _withKakaoEvidence(found[i], checkLabels, kakaoHours[p.id]);
        // 반려동물과 함께면 카카오맵에 '반려견 동반'으로 적힌 곳도 애견동반으로 본다
        if (data.withPet && kakaoHours[p.id]?.petOk == true) {
          petKeys.add(_placeKey(p));
          _petFriendlyKeys.add(_placeKey(p));
        }
        if (seatOf != null) seats!.add(seatOf[i]);
        final info = infos[PlaceInfoService.keyOf(p)];
        // 복합쇼핑몰은 많이 찾는 검증된 곳만 (Google 리뷰 [verifiedMallReviews]개 이상). 같은 업종에 사무실·작은 상가가 섞여 나온다.
        if (isMall(p.categoryName) && !isVerifiedMall(info)) {
          excluded.add(_placeKey(p));
          debugPrint('후보 제외 (${p.name}): 검증 안 된 복합쇼핑몰 (Google 리뷰 ${info?.userRatingCount ?? 0}개)');
          continue;
        }
        // 포장 전문·좌석 없다는 후기가 있는 곳, 디저트카페·간식 가게·쇼핑몰 안 매장·테이크아웃 브랜드인데 좌석 있다는 후기가 없는 곳.
        // 다른 기준과 달리 남는 곳이 없어도 다시 넣지 않는다 (예산만 넘은 곳([overBudget])에 넣지 않아서 예산 완화에도 안 들어간다)
        if (seatOf != null && !CafeSeating.allowed(p, seatOf[i])) {
          excluded.add(_placeKey(p));
          debugPrint('후보 제외 (${p.name}): ${CafeSeating.reasonFor(p, seatOf[i])}');
          continue;
        }
        // 알레르기('조금도 안 돼요')인 음식이 카카오맵 대표 메뉴에 있으면 뺀다. 검색 단계에선 카카오 정보를
        // 아직 안 받은 곳이 많아 여기서 한 번 더 본다 (2026-12-10 점검: 처음 추천과 다시 추천 결과가 달랐다)
        if (menuDietConflict(p.id, data.strictDietary) case final food?) {
          excluded.add(_placeKey(p));
          debugPrint('후보 제외 (${p.name}): 못 먹는 것(알레르기) $food가 대표 메뉴');
          continue;
        }
        if (kakaoHours[p.id] case final k? when k.hoursKnown && !PlaceInfoService.hoursKnown(info)) {
          if (!k.isOpenFor(visitAt, stayMinutes: stayMinutes)) {
            excluded.add(_placeKey(p));
            debugPrint('후보 제외 (${p.name}): 그 시간에 영업 안 함 (카카오맵 영업시간)');
            continue;
          }
        }
        // Google에 가격 정보가 없으면 카카오맵 메뉴 가격 중간값으로 예산을 본다 (식사·술집·카페, 예산만 넘으면 다시 넣을 수 있다)
        if (kakaoHours[p.id]?.medianPrice case final median? when slot != '활동') {
          final max = PlaceInfoService.budgetMaxWon(data.budget);
          final googlePriced = info != null && (info.priceStart != null || info.priceLevel.isNotEmpty);
          if (!googlePriced && max != null && median > max) {
            excluded.add(_placeKey(p));
            overBudget.add(_placeKey(p));
            debugPrint('후보 제외 (${p.name}): ${PlaceInfoService.overBudgetReason} (카카오맵 메뉴 가격 중간값 $median원)');
            continue;
          }
        }
        if (info == null) continue;
        final why = PlaceInfoService.excludeReason(info, data, visitAt: visitAt, stayMinutes: stayMinutes, categoryName: p.categoryName);
        if (why != null) {
          excluded.add(_placeKey(p));
          if (why == PlaceInfoService.overBudgetReason) overBudget.add(_placeKey(p));
          debugPrint('후보 제외 (${p.name}): $why');
        }
      }
    }

    await check(ordered.take(checkCount).toList());

    // 2026-12-07 (바뀐 설문 반영 확인 G2): 모임 식사 칸은 고른 음식마다 확인을 통과한 곳이 하나는 있게 한다.
    // 한 음식의 확인한 곳이 모두 빠지면(예산·영업시간 등) 그 음식의 확인 안 한 후보를 [recheckPerChoice]곳까지 더 확인하고,
    // 확인 안 한 후보가 그보다 적으면 그 음식 검색어로 더 깊이(검색어마다 15곳까지) 찾아서 채운다. 이 칸에서 더 확인하는 곳은
    // 모두 [recheckLimit]곳까지 (Google 조회 요금). 전에는 다시 찾지 않아서, 일식 2곳이 예산·영업시간으로 빠지자
    // 일식을 고른 사람의 음식이 식사 후보에 하나도 없었다 (그 사람 만족도 0.20).
    var rechecked = 0;
    if (data.mode == FlowMode.friends && slot == '식사' && choices.isNotEmpty) {
      final taken = {for (final p in picked) _placeKey(p)};
      final extra = <KakaoPlace>[];
      for (var c = 0; c < choices.length && extra.length < recheckLimit; c++) {
        if (picked.any((p) => !excluded.contains(_placeKey(p)) && choiceTests[c](p))) continue;
        bool fresh(KakaoPlace p) => !taken.contains(_placeKey(p)) && !chainBeforeCheck(p);
        var more = ordered.where((p) => fresh(p) && choiceTests[c](p)).toList();
        // 확인 안 한 후보가 [recheckPerChoice]곳보다 적으면 그 음식 검색어로 더 깊이 찾아 채운다 (카카오 검색은 무료)
        if (more.length < recheckPerChoice) {
          var deeper = const <KakaoPlace>[];
          try {
            deeper = await _searchMixed(choices[c].queries, center, radius: radius, perQuery: 15);
          } on CourseSearchException {
            debugPrint('모임 식사: ${choices[c].name} 더 찾기 실패');
          }
          deeper = _excludeAvoided(deeper, data, recommending: true)
              .where((p) => fits(p) && usable(p) && !excludeNames.contains(p.name))
              .toList();
          if (avoidChains) await ChainStore.prepare(deeper);
          final already = {for (final p in more) _placeKey(p)};
          deeper = deeper.where((p) => fresh(p) && !already.contains(_placeKey(p))).toList();
          // 그 음식 검색어로 찾은 곳은 그 음식에 맞는 곳으로 본다 (위 [foundFor]와 같다). 업종·이름이 맞는 곳을 먼저
          foundFor[c].addAll(deeper.map(_placeKey));
          more = [...more, ...deeper.where(choices[c].matches), ...deeper.where((p) => !choices[c].matches(p))];
        }
        for (final p in more.take(math.min(recheckPerChoice, recheckLimit - extra.length))) {
          if (taken.add(_placeKey(p))) extra.add(p);
        }
      }
      if (extra.isNotEmpty) {
        debugPrint('모임 식사: 고른 음식의 확인한 곳이 모두 빠져서 ${extra.length}곳 더 확인 (${extra.map((p) => p.name).join(', ')})');
        rechecked = extra.length;
        await check(extra);
      }
    }

    // (2026-11-25 사용 테스트 S2) 영업시간을 모르는 곳(Google에 없거나 영업시간이 없음)은 이른 아침·밤 칸에 넣지 않는다.
    // 영업시간을 아는 다른 후보가 남을 때만 빼고, 다 모르는 곳이면 남기되 '영업시간 확인 필요'로 알린다.
    final unknownHours = <String>{};
    if (PlaceInfoService.riskyWithoutHours(slot, visitAt, stayMinutes)) {
      for (final p in picked) {
        if (excluded.contains(_placeKey(p))) continue;
        // 공원·거리처럼 영업시간이 없는 곳, 밤늦게까지 여는 영화관은 영업시간을 몰라도 괜찮다 ([hoursNotNeeded])
        if (hoursNotNeeded(p)) continue;
        if (!PlaceInfoService.hoursKnown(infos[PlaceInfoService.keyOf(p)]) &&
            KakaoHoursService.known(p.id)?.hoursKnown != true) {
          unknownHours.add(_placeKey(p));
        }
      }
      // 영업시간을 아는 '가게'가 남을 때만 뺀다. 야외(공원·거리)는 대안으로 세지 않는다
      // (밤에 영업시간 모르는 전망대를 빼고 동네 공원만 남기지 않게. 엔진 테스트 M5)
      final known = picked.where((p) =>
          !excluded.contains(_placeKey(p)) && !unknownHours.contains(_placeKey(p)) && !isOutdoorSpot(p));
      if (known.isNotEmpty) {
        for (final p in picked) {
          if (unknownHours.contains(_placeKey(p)) && excluded.add(_placeKey(p))) {
            debugPrint('후보 제외 (${p.name}): 영업시간 모름 (이른 아침·밤 칸)');
          }
        }
        unknownHours.clear();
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

    // 웨이팅: 최근 블로그 글 미리보기에 웨이팅·줄 서기 얘기가 여러 번 나온 곳 ([BlogActivityService.looksBusy], 같은 검색 결과라 추가 조회 없음)
    // 피하면([avoidsBusy]: '웨이팅이 긴 곳'은 모든 칸, '사람이 많은 곳'은 활동 칸 빼고): 혼자 코스는 뺀다 (다른 후보가 남을 때만),
    // 모임은 한 사람의 답이라 빼지 않고 뒤로 보낸다. 백화점·복합쇼핑몰·아울렛은 글의 웨이팅 얘기가 안에 있는 식당 얘기라 보지 않는다.
    final busyKeys = {
      for (var i = 0; i < picked.length; i++)
        if (!isLargeShopping(picked[i].categoryName) &&
            (BlogActivityService.looksBusy(activities[i]) ||
                // 2026-12-10 카카오맵 요일·시간별 방문자 수가 그 시각에 평소의 1.5배를 넘는 곳
                (KakaoHoursService.known(picked[i].id)?.busyAt(visitAt) ?? false)))
          _placeKey(picked[i]),
    };
    // 2026-12-07 예약 권장 표시 (docs/specs/reservation.md): 같은 블로그 검색으로 센 예약 얘기 + 예약제 업종(방탈출·공방 등).
    // 확인한 정보 한 줄에 붙어 혼자·모임 코스 카드와 일정에서 [예약 필수]·[예약 추천]으로 보인다.
    final reserveHints = <String, ReservationHint>{
      for (var i = 0; i < picked.length; i++)
        if (BlogActivityService.reservationOf(picked[i], activities[i]) case final hint?) _placeKey(picked[i]): hint,
    };
    // 3시간 안에 시작하는 코스면 후기에 '예약 필수'가 많은 곳은 조금 뒤로 (자리가 없을 수 있다).
    // 예약제 업종(방탈출 등)은 그 업종을 고른 것이라 그대로 둔다.
    final courseStart = WeatherService.windowOf(data)?.$1;
    final startsSoon = courseStart != null && courseStart.difference(Kst.now()) < const Duration(hours: 3);
    bool mustReserveSoon(KakaoPlace p) =>
        startsSoon && reserveHints[_placeKey(p)]?.reason == ReserveReason.mustPosts;

    final avoidWaiting = avoidsBusy(data.avoidFactors, slot);
    if (avoidWaiting && data.mode == FlowMode.solo) {
      final calm = picked.where((p) => !excluded.contains(_placeKey(p)) && !busyKeys.contains(_placeKey(p)));
      if (calm.isNotEmpty) {
        for (final p in picked) {
          if (busyKeys.contains(_placeKey(p)) && excluded.add(_placeKey(p))) {
            debugPrint('후보 제외 (${p.name}): 웨이팅 후기 많음');
          }
        }
      }
    }

    // 좋은 순: 평점(리뷰가 적으면 평균 쪽으로) · 리뷰 수 · 최근 90일 블로그 글(협찬 표시 글 제외)
    // '요즘 인기'(모임 C)는 리뷰 수·최근 블로그 글을 더 크게 본다 ([PlaceInfoService.popularityScore])
    final scores = <String, double>{};
    final blogPosts = <String, int?>{};
    final reviewCounts = <String, int>{};
    for (var i = 0; i < picked.length; i++) {
      final p = picked[i];
      final google = infos[PlaceInfoService.keyOf(p)];
      // 2026-12-10 Google에 없는 가게는 카카오맵 평점·리뷰 수로 본다 (리뷰 없는 곳으로 치지 않게)
      final kakao = KakaoHoursService.known(p.id);
      final useKakao = (google == null || google.userRatingCount == 0) && kakao != null && kakao.reviews > 0;
      final rating = useKakao ? kakao.rating : google?.rating;
      final reviews = useKakao ? kakao.reviews : google?.userRatingCount ?? 0;
      blogPosts[_placeKey(p)] = activities[i]?.recentPosts;
      reviewCounts[_placeKey(p)] = reviews;
      // 활동은 '사람들이 일부러 찾아가는 곳'인지가 중요해서 리뷰 수를 더 크게 본다 ([PlaceInfoService.activityScore])
      scores[_placeKey(p)] = popular
          ? PlaceInfoService.popularityScore(
              rating: rating,
              reviews: reviews,
              recentPosts: activities[i]?.recentPosts,
            )
          : slot == '활동'
              ? PlaceInfoService.activityScore(
                  rating: rating,
                  reviews: reviews,
                  recentPosts: activities[i]?.recentPosts,
                )
              : PlaceInfoService.qualityScore(
                  rating: rating,
                  reviews: reviews,
                  recentPosts: activities[i]?.recentPosts,
                );
    }
    // 직접 입력한 음식마다: 개인 가게가 없거나 체인 1등이 확실히 나으면 그 음식의 체인을 쓴다 (위 [chainOkFor])
    for (final c in typedIndexes) {
      final matching = <TypedFoodCandidate>[
        for (final p in picked)
          if (!excluded.contains(_placeKey(p)) && choiceTests[c](p))
            (
              chain: avoidChains && isChainPlace(p),
              score: scores[_placeKey(p)] ?? 0,
              rating: infos[PlaceInfoService.keyOf(p)]?.rating,
              reviews: reviewCounts[_placeKey(p)] ?? 0,
            ),
      ];
      if (typedFoodUsesChain(matching)) {
        chainOkFor.add(c);
        debugPrint('직접 입력한 음식(${choices[c].name}): 개인 가게가 없거나 체인 1등이 확실히 나아서 체인도 쓴다');
      }
    }

    // (2026-11-25 사용 테스트 S8) 검증이 약한 곳: Google 리뷰 5개 미만이고 최근 3개월 블로그 글도 3개 미만
    bool weak(KakaoPlace p) =>
        (reviewCounts[_placeKey(p)] ?? 0) < PlaceInfoService.minReviewsForRating && (blogPosts[_placeKey(p)] ?? 0) < 3;
    // (G5) 모임은 한 사람의 '시끄러운 곳' 피하기로 빼지는 않지만 뒤로 보낸다 (혼자 코스는 검색 단계에서 이미 뺐다)
    bool noisy(KakaoPlace p) => data.mode == FlowMode.friends && hitsAvoidWords(p.categoryName, data.avoidFactors);
    // (G4) 못 먹는 음식이 많이 쓰이는 업종(유제품 → 케이크·디저트 등)도 뒤로
    bool dietClash(KakaoPlace p) =>
        dietarySoftConflict(p.categoryName, data.dietaryRestrictions) != null ||
        menuDietConflict(p.id, data.dietaryRestrictions) != null;
    // 순서: (반려동물과 함께면) 애견동반으로 나온 곳 → 고른 음식·활동에 맞는 곳
    // → 피하고 싶은 것(웨이팅·시끄러움)·못 먹는 음식에 덜 걸리는 곳 → (다시 추천이면) 아직 안 보여 준 곳
    // → 검증된 곳 → 활동이면 매력 있는 곳([activityAppealPenalty]) → 점수
    // AI도 이 순서로 보고, AI가 못 고르면 코드도 이 순서로 고른다.
    int appeal(KakaoPlace p) => slot == '활동'
        ? activityAppealPenalty(
            p,
            reviews: reviewCounts[_placeKey(p)] ?? 0,
            data: data,
            at: visitAt,
            stayMinutes: stayMinutes,
          ).clamp(0, 3)
        : 0;
    // 칸별 자리 조건 점수 (0~3, 작을수록 좋다). 2026-12-07 규칙 다시 짜기 (docs/specs/course_rules.md '규칙 다시 짜기'):
    // - 업종으로 가르는 조건(디저트 맛집·왁자지껄·조용한 바)은 '어떤 가게'를 고른 것이라 그대로 순서를 가른다: 맞지 않으면 2
    // - 후기로 보는 조건(단체석·룸·콘센트·넓은 자리·주차·화장실)은 '없다는 후기'가 있을 때만 1. 후기에 말이 없는 곳(모름)은
    //   빼거나 뒤로 보내지 않는다 (전에는 모름도 1이라, 화장실 얘기가 없는 맛집이 화장실 후기 있는 곳 뒤로 갔다).
    //   있다는 후기는 순서 대신 점수에 더한다 ([boosted])
    int conditionRank(KakaoPlace p) {
      if (wantedLabels.isEmpty) return 0;
      final found = evidence[_placeKey(p)] ?? const <ConditionEvidence>[];
      final saysNo = reviewLabels.any((label) => found.any((e) => e.label == label && e.verdict == ConditionVerdict.no));
      return (categoryFit(p) == false ? 2 : 0) + (saysNo ? 1 : 0);
    }
    // '있으면 좋은 것'을 채운 곳은 점수에 [PlaceConditions.softBonus](15%)를 한 번 곱한다 (2026-12-07 규칙 다시 짜기):
    // - 고른 자리 조건에 '있다는 후기'가 있음 (기본 편의([PlaceConditions.basic]: 매장 안 화장실)는 빼고)
    // - 중요한 것 '가성비'를 골랐고 가성비 좋은 곳 ([PlaceInfoService.isGoodValue], 가격 정보가 있을 때만)
    // 등급(위 순서)은 그대로라, 못 먹는 것·고른 음식·활동처럼 꼭 지킬 것을 이기지는 않는다.
    final wantsValue = fromSurvey && data.priorities.contains('가성비') && slot != '활동';
    bool softMatch(KakaoPlace p) {
      final found = evidence[_placeKey(p)] ?? const <ConditionEvidence>[];
      final soft = reviewLabels.any((label) =>
          !PlaceConditions.basic.contains(label) &&
          found.any((e) => e.label == label && e.verdict == ConditionVerdict.yes));
      if (soft) return true;
      // 2026-12-10: 카카오맵 '함께 간 사람'·'많이 가는 때'가 이번 약속(누구와·상황)과 맞는 곳
      if (fromSurvey && slot != '활동') {
        final k = KakaoHoursService.known(p.id);
        if (k != null && PlaceConditions.kakaoFitsCompany(k, withWhom: data.withWhom, situation: data.situation ?? '')) return true;
        // 2026-12-10: 중요한 것(맛집·분위기·가성비)을 카카오맵 리뷰 장점으로 특히 많이 꼽은 곳
        if (k != null && data.priorities.any(k.strongIn)) return true;
      }
      final info = infos[PlaceInfoService.keyOf(p)];
      return wantsValue && info != null && PlaceInfoService.isGoodValue(info);
    }
    double boosted(KakaoPlace p) => (scores[_placeKey(p)] ?? 0) * (softMatch(p) ? 1 + PlaceConditions.softBonus : 1);
    // 2026-12-07 (바뀐 설문 반영 확인 S2): 혼자 코스는 직접 적은 음식(칩에 없는 음식, 예: 칼국수)에 맞는 곳을
    // 칩 음식(한식)에만 맞는 곳보다 앞에 둔다. AI 고르기가 실패하자 코드가 점수 1등인 곰탕집을 골라 칼국수가 빠졌다.
    // (모임은 모든 조합을 만족도로 견주어서 이 순서를 쓰지 않는다)
    bool typedMiss(KakaoPlace p) => data.mode == FlowMode.solo && typedIndexes.isNotEmpty && !matchesTyped(p);
    // 2026-12-08 (S02): 혼자 식사 칸에서 고른 음식 검색어로만 찾은 곳(업종·이름은 다른 음식)은 업종·이름이 맞는 곳 뒤로.
    // 코스 안내·만족도는 업종·이름으로 보므로 '파스타'를 골랐으면 이탈리안 가게가 먼저다.
    bool kindMiss(KakaoPlace p) =>
        data.mode == FlowMode.solo && slot == '식사' && matchesChoice(p) && !kindMatch(p);
    // 2026-12-08 사용자 요청 (음식 1·2·3순위): 혼자 코스 식사 칸은 1순위 음식에 맞는 곳 → 2순위 → 3순위·직접 적은 음식 순서.
    // 순위 단계는 [FoodCatalog.levelOf] (갈래가 처음 나온 순서, 직접 적은 음식은 갈래 다음). 맞는 것 중 가장 높은 순위로 본다.
    // 같은 단계 안에서는 위의 '직접 적은 음식 먼저'(S2)가 그대로다 (1순위 한식 + 칼국수 → 칼국수집이 곰탕집보다 앞).
    // 고른 음식이 하나뿐이면 순위가 없다. (모임은 만족도에 순위를 넣어 견준다: GroupRecommendService.memberSatisfaction)
    final foodValues = [for (final c in choices) c.name];
    final foodSteps = FoodCatalog.rankedGroups(foodValues).length + (FoodCatalog.typed(foodValues).isEmpty ? 0 : 1);
    final rankedFood = slot == '식사' && data.mode == FlowMode.solo && foodSteps >= 2;
    int foodLevel(KakaoPlace p) {
      if (!rankedFood) return 0;
      var best = 3;
      for (var c = 0; c < choices.length; c++) {
        if (!choiceTests[c](p)) continue;
        final level = FoodCatalog.levelOf(foodValues, choices[c].name) ?? 3;
        if (level < best) best = level;
      }
      return (best - 1).clamp(0, 2);
    }

    // 순서: 애견동반 아님 > 고른 음식·활동 아님 > 체인 > 피할 것 > 혼자 먹기 어려운 곳(혼자, 2026-12-08)
    // > 음식 순위(혼자, 1순위 먼저) > 직접 적은 음식 아님(혼자) > 이미 본 곳
    // > 곧 시작인데 예약 필수 후기(2026-12-07) > 자리 조건(0~3)
    // > 검증 약함 > 활동 매력
    // 2026-12-07 사용자 요청 (고른 취향을 최대 우선으로): 고른 음식이 근처에 체인뿐이면 다른 음식의 개인 가게보다 그 체인을 앞에 둔다.
    // (전에는 체인이 맨 뒤라 AI 고르기가 실패하면 코드가 고른 음식이 아닌 곳을 골랐다)
    // 2026-12-08 (혼자 코스 시험 S01 다시 추천): 혼자 먹기 어려운 곳은 음식 순위보다 앞에서 본다. 1순위 한식이 갈비·곱창집뿐이면
    // 2순위 일식 가게가 먼저다 (전에는 AI가 고른 곳이 앞 장소에서 멀어 코드가 고를 때 통큰갈비가 2순위 일식 가게보다 앞이었다).
    int tier(KakaoPlace p) =>
        (petKeys.isNotEmpty && !petKeys.contains(_placeKey(p)) ? 8192 : 0) +
        (choiceTests.isNotEmpty && !matchesChoice(p) ? 4096 : 0) +
        (chain(p) ? 2048 : 0) +
        ((avoidWaiting && busyKeys.contains(_placeKey(p))) || noisy(p) || dietClash(p) ? 1024 : 0) +
        (soloShared(p) ? 512 : 0) +
        foodLevel(p) * 128 +
        (typedMiss(p) || kindMiss(p) ? 64 : 0) +
        (seen.contains(_placeKey(p)) ? 32 : 0) +
        (mustReserveSoon(p) ? 16 : 0) +
        conditionRank(p) * 8 +
        (weak(p) ? 4 : 0) +
        appeal(p);
    // 2026-12-07 ('사람 없이 만족도 가늠하기' 제안 2): 혼자 코스는 다녀온 곳(지난 일정에서 '좋았어요'를 남기지 않은 곳)을
    // 같은 등급 안에서만 뒤로 미룬다. 위 순서는 그대로라 빼지 않고, 같은 등급에 다른 곳이 없으면 그대로 앞에 선다.
    // 기록은 AI에게 보내지 않는다 (순서만 바뀐다). 모임은 쓰지 않는다. ([VisitRules.visitedKeys])
    final visitedKeys = data.mode == FlowMode.solo ? VisitService.instance.visitedKeys() : const <String>{};
    int visited(KakaoPlace p) => VisitRules.isVisited(visitedKeys, p) ? 1 : 0;
    // 2026-12-10 사용자 결정 ("'검증된'이라고 했으면 리뷰가 좀 있어야 한다, 업종에 치우치지 마"
    // → 같은 날 "확실하게 평점 높고 리뷰 많은 곳만, 식사·카페는 특히, 활동도"):
    // 믿을 만한 정도 0 = 평점 4.0 이상·리뷰 많음([PlaceInfoService.isTrusted]), 1 = 그 밑이지만 검증은 됨, 2 = 검증 약함([weak]).
    // 같은 칸에 더 믿을 만한 곳이 남으면 덜 믿을 만한 곳은 뺀다. 자리 조건(디저트 맛집처럼 업종으로 가르는 것)보다 앞이다
    // (명지전문대 모임: 리뷰 없는 디저트카페가 리뷰 많은 카페를 이겼다). 없을 때만 한 단계씩 내려가 칸이 비지 않게 한다.
    // 기준 미달(1)일 때 꼭 지킬 것은 지킨다: 더 믿을 만한 곳이 그 곳이 맞는 음식·활동마다 맞고([coversChoices]), 애견동반·체인·피할 것처럼
    // (검증 약함(2)은 아래 [mustTier]만 본다)
    // 자리 조건보다 앞선 등급([hardTier])이 나쁘지 않을 때만 뺀다 (모임 한 사람의 음식이 빠지거나 체인으로 바뀌지 않게).
    // 공원·하천·거리 같은 야외는 리뷰를 따지지 않는다 (0으로 본다).
    // [dropWeak](의견 요청 예비 장소)면 검증 약함(2)은 남는 곳이 없어도 뺀다 (믿을 만한 처음 코스 장소를 리뷰 없는 곳으로 바꾸지 않게:
    // 홍제천 → 이정희레코드).
    int trust(KakaoPlace p) => isOutdoorSpot(p)
        ? 0
        : PlaceInfoService.isTrusted(infos[PlaceInfoService.keyOf(p)], slot) ||
                // 2026-12-10 카카오맵 평점·리뷰가 같은 기준을 넘어도 믿을 만한 곳
                (KakaoHoursService.known(p.id)?.trustedFor(slot) ?? false)
            ? 0
            : weak(p)
                ? 2
                : 1;
    int hardTier(KakaoPlace p) => tier(p) - conditionRank(p) * 8 - (weak(p) ? 4 : 0) - appeal(p);
    bool coversChoices(KakaoPlace q, KakaoPlace p) => choiceTests.every((t) => !t(p) || t(q));
    // 2026-12-10 사용자 지적 (남가좌동 모임: 리뷰·블로그·지도 정보가 다 없는 디자인문구점 '월드콜렉션'이 활동 칸에 들어감,
    // "여러 명이 만들면 다른 선택지로 넘어가야지 문구가 1순위라고 거기에서만 찾니"):
    // 모임이면 검증 약함(2)은 그 곳이 맞춰 주던 한 사람의 취향(음식·활동)을 대신할 곳이 없어도, 칸에 검증된 곳이 하나라도 있으면 뺀다.
    // 같은 날 이어서 "애매한 곳도 빼, 그 사람에게 보이는 말에서 안 넣으면 된다": 기준 미달(1)도 칸에 기준을 넘는 곳이 있으면 뺀다.
    // 빠진 취향은 만족도에서 그 사람 몫이 낮게 잡히고, 이유 문장은 실제로 들어간 곳만 말한다.
    // 혼자 코스는 그 사람이 직접 고른 활동이 핵심이라 예전처럼 고른 것을 대신할 곳이 있을 때만 뺀다.
    // 애견동반·체인·피할 것·혼자 먹기 어려운 곳처럼 꼭 지킬 것([mustTier])만 나빠지지 않으면 된다.
    int mustTier(KakaoPlace p) =>
        (petKeys.isNotEmpty && !petKeys.contains(_placeKey(p)) ? 8192 : 0) +
        (chain(p) ? 2048 : 0) +
        ((avoidWaiting && busyKeys.contains(_placeKey(p))) || noisy(p) || dietClash(p) ? 1024 : 0) +
        (soloShared(p) ? 512 : 0);
    final alive = [for (final p in picked) if (!excluded.contains(_placeKey(p))) p];
    for (final p in alive) {
      final level = trust(p);
      if (level == 0) continue;
      final better = alive.any((q) =>
          trust(q) < level &&
          (data.mode == FlowMode.friends
              ? mustTier(q) <= mustTier(p)
              : hardTier(q) <= hardTier(p) && coversChoices(q, p)));
      if ((better || (dropWeak && level == 2)) && excluded.add(_placeKey(p))) {
        final info = infos[PlaceInfoService.keyOf(p)];
        debugPrint('후보 제외 (${p.name}): ${level == 2 ? '검증 약함' : '평점·리뷰 기준 미달'} '
            '(카카오맵 평점 ${info?.rating ?? '-'}, 리뷰 ${info?.userRatingCount ?? 0}개, 최근 블로그 글 ${blogPosts[_placeKey(p)] ?? 0}개)');
      }
    }

    var ranked = picked.where((p) => !excluded.contains(_placeKey(p))).toList()
      ..sort((a, b) {
        final byTier = tier(a).compareTo(tier(b));
        if (byTier != 0) return byTier;
        final byVisit = visited(a).compareTo(visited(b));
        return byVisit != 0 ? byVisit : boosted(b).compareTo(boosted(a));
      });

    // (2026-11-25 사용 테스트 S29·S27) 예산만 넘어서 빠진 곳뿐이면, 칸을 통째로 빼지 않고 가장 싼 곳부터 다시 넣는다.
    // '너무 비싼 곳'을 피하면 그런 곳은 다시 넣지 않는다. 화면과 안내에 '예산보다 비쌀 수 있음'을 알린다.
    // 2026-12-08 (S22): 1인 가격 범위가 없는 곳은 가격대·업종으로 어림한 값으로 줄 세운다 ([PlaceInfoService.estimatedPriceStart]).
    // 어림값이 같으면 원래 순서(등급 → 점수)대로.
    final relaxedKeys = <String>{};
    if (ranked.isEmpty && overBudget.isNotEmpty) {
      int priceOf(KakaoPlace p) {
        final info = infos[PlaceInfoService.keyOf(p)];
        return (info == null ? null : PlaceInfoService.estimatedPriceStart(info, categoryName: p.categoryName)) ?? 1 << 30;
      }
      final relaxed = picked.where((p) {
        if (!overBudget.contains(_placeKey(p))) return false;
        final info = infos[PlaceInfoService.keyOf(p)];
        return !(data.avoidFactors.contains('너무 비싼 곳') && info != null && PlaceInfoService.tooExpensive(info));
      }).toList()
        ..sort((a, b) {
          final byPrice = priceOf(a).compareTo(priceOf(b));
          if (byPrice != 0) return byPrice;
          final byTier = tier(a).compareTo(tier(b));
          return byTier != 0 ? byTier : boosted(b).compareTo(boosted(a));
        });
      for (final p in relaxed) {
        excluded.remove(_placeKey(p));
        relaxedKeys.add(_placeKey(p));
        debugPrint('예산에 맞는 곳이 없어 다시 넣음 (${p.name})');
      }
      ranked = relaxed;
    }

    // '요즘 인기': 인기 기준을 넘는 곳이 2곳 이상이면 AI에게는 그곳만 (모자라면 인기 순서로만 보여 준다)
    var forAi = ranked;
    if (popular) {
      bool hot(KakaoPlace p) => PlaceInfoService.isPopular(
            reviews: reviewCounts[_placeKey(p)] ?? 0,
            recentPosts: blogPosts[_placeKey(p)],
          );
      final hotOnes = ranked.where(hot).toList();
      if (hotOnes.length >= 2) {
        forAi = hotOnes;
        ranked = [...hotOnes, ...ranked.where((p) => !hot(p))];
      }
    }

    // 2026-12-07 사용자 요청 (고른 취향을 최대 우선으로, 알아서 다른 것으로 바꾸지 않기): 혼자 코스는 고른 음식·활동에 맞는 곳이
    // 남아 있으면 AI에게 그곳만 보여 준다. AI는 후보 중에서 고르기만 해서, 보여 주면 고를 수 있다 (인형뽑기·가챠를 골랐는데
    // 보드게임카페 '레드버튼'). 맞는 곳이 하나도 없으면 그대로 보여 주고 코스 안내가 바꾼 것을 알린다 ([courseNotices]).
    // 모임은 여러 사람의 취향을 만족도로 견주어서 그대로 둔다.
    if (data.mode == FlowMode.solo && choiceTests.isNotEmpty && forAi.any(matchesChoice)) {
      forAi = forAi.where(matchesChoice).toList();
      // 2026-12-08 (S02): 식사 칸은 업종·이름이 고른 음식인 곳이 2곳 이상이면 그곳만 (검색어로만 찾은 곳, 예를 들어 메뉴에
      // 파스타가 있을 뿐인 중식·스테이크집은 빼고). 2곳이 안 되면 그대로 보여 주고 코스 안내가 바꾼 것을 알린다.
      if (slot == '식사') {
        final byKind = forAi.where(kindMatch).toList();
        if (byKind.length >= 2) forAi = byKind;
      }
    }
    // 아래 거르기는 [tier]와 같은 순서로 한다 (체인 → 혼자 먹기 어려운 곳 → 음식 순위). 순위로 먼저 거르면 1순위에 맞는
    // 체인·갈비집이 '2곳 이상'에 들어갔다가 뒤에서 빠져, 2순위 가게가 있어도 AI가 볼 후보가 1곳뿐이거나 갈비집만 남았다
    // (2026-12-08 혼자 코스 시험 S01 다시 추천: 1순위 한식 후보가 통큰갈비·고삼이라 AI에게 고삼이 하나만 보였다).

    // 체인이 아닌 곳이 남으면 AI에게 체인은 보여 주지 않는다 (AI는 후보 중에서 고르기만 해서, 보여 주면 고를 수 있다).
    // 체인밖에 없는 동네면 칸이 비지 않게 그대로 둔다. 코드가 대신 고를 때도 체인은 뒤([tier])라 다른 곳이 없을 때만 쓴다.
    if (forAi.any((p) => !chain(p))) forAi = forAi.where((p) => !chain(p)).toList();

    // 혼자 먹기 어려운 곳: AI는 후보 중에서 고르기만 해서, 혼자 먹기 좋은 곳이 남으면 보여 주지 않는다 (위 eatsAlone).
    // 혼자 먹기 좋은 곳이 없으면 칸이 비지 않게 그대로 둔다.
    if (eatsAlone) {
      final easy = forAi.where((p) => !soloShared(p)).toList();
      if (easy.isNotEmpty) forAi = easy;
    }

    // 2026-12-08 (음식 1·2·3순위): 혼자 식사 칸은 가장 높은 순위 음식에 맞는 곳이 2곳 이상이면 AI에게 그곳만 보여 준다.
    // 1순위에 맞는 곳이 한 곳뿐이면 2순위까지 보여 준다 (AI가 고를 수 있게). 코드가 고를 때도 [tier] 순서라 1순위가 먼저다.
    if (rankedFood) {
      for (var level = 0; level <= 2; level++) {
        final upTo = forAi.where((p) => matchesChoice(p) && foodLevel(p) <= level).toList();
        if (upTo.length >= 2) {
          forAi = upTo;
          break;
        }
      }
    }

    // 활동: 매력 있는 곳(0~1)이 2곳 이상이면 가장 뒤 등급(3: 밤 동네 공원, 영화 한 편에 모자란 칸의 영화관 등)은
    // AI에게 보여 주지 않는다. AI는 후보 중에서 고르기만 해서, 보여 주면 고를 수 있다. (코드가 고를 때는 순서대로 맨 뒤)
    if (slot == '활동' && forAi.where((p) => appeal(p) <= 1).length >= 2) {
      forAi = forAi.where((p) => appeal(p) < 3).toList();
    }

    // 다녀온 곳: 2026-12-07 기기 확인에서 뒤로 미뤄도 AI가 골랐다 (성수 분식 5곳 중 4번째인 다녀온 풀리김밥).
    // AI는 후보 중에서 고르기만 해서, 다녀온 곳보다 앞이거나 같은 등급인 새 곳이 3곳 이상이면 다녀온 곳은 보여 주지 않는다.
    // 새 곳이 모자라면 그대로 보여 주고, 코드가 고를 때는 순서대로라 다녀온 곳이 뒤에 그대로 있다.
    if (visitedKeys.isNotEmpty) {
      final fresh = forAi.where((p) => visited(p) == 0).toList();
      forAi = forAi.where((p) => visited(p) == 0 || fresh.where((q) => tier(q) <= tier(p)).length < 3).toList();
    }

    // 확인한 정보 한 줄 (AI에게 보여 주고, 코스 카드의 "확인한 정보"에도 쓴다)
    String checked(KakaoPlace p) {
      final info = infos[PlaceInfoService.keyOf(p)];
      final posts = blogPosts[_placeKey(p)];
      return [
        if (info != null) PlaceInfoService.summaryFor(info),
        // 2026-12-10 카카오맵 정보: Google 리뷰가 없으면 카카오맵 평점, 그리고 리뷰 장점·좌석·분위기 (AI도 이 줄을 읽는다)
        ...kakaoFacts(KakaoHoursService.known(p.id), withRating: (info?.userRatingCount ?? 0) == 0),
        if (posts != null && posts > 0) '최근 3개월 블로그 $posts개(협찬 제외)',
        if (busyKeys.contains(_placeKey(p))) busyLabel,
        if (reserveHints[_placeKey(p)] case final hint?) hint.label,
        if (_petFriendlyKeys.contains(_placeKey(p))) petFriendlyLabel,
        // 칸별 자리 조건 근거 (예: 단체석 있다는 후기 "…단체석 완비…"). AI·모임 만족도·화면이 같은 말을 읽는다
        for (final e in evidence[_placeKey(p)] ?? const <ConditionEvidence>[]) PlaceConditions.evidenceText(e),
        // 이른 아침·밤인데 영업시간을 모르는 곳만 남았을 때 (S2)
        if (unknownHours.contains(_placeKey(p))) hoursUnknownLabel,
        // 예산에 맞는 곳이 없어 다시 넣은 곳 (S29)
        if (relaxedKeys.contains(_placeKey(p))) overBudgetLabel,
      ].where((s) => s.isNotEmpty).join(' · ');
    }

    for (final p in ranked) {
      _checkedInfo[_placeKey(p)] = checked(p);
      if (ranks != null) {
        ranks[_placeKey(p)] = (tier: tier(p), rideTier: tier(p) - (weak(p) ? 4 : 0), score: boosted(p));
      }
    }

    final shortlist = <AiCandidate>[];
    // 모임 식사 칸에서 더 확인한 곳([rechecked])만큼 더 넣는다 (더 확인한 음식이 뒤에서 잘리지 않게)
    for (final p in forAi.take(shortlistSize + rechecked)) {
      final meters = metersOf(p);
      shortlist.add(AiCandidate(
        id: newId(),
        place: p,
        meters: meters,
        walkMinutes: walkMinutesFor(meters.toDouble()),
        from: fromLabel,
        info: checked(p),
      ));
    }

    // 코드가 대신 고를 때도 좋은 순: 확인한 곳(위 순서) 다음에 확인 안 한 곳 (확인 안 한 복합쇼핑몰은 검증 전이라 넣지 않는다)
    // 확인 안 한 곳은 코드가 쓰기 전에 영업시간 등을 조회한다 ([_passesCheck], M1)
    final checkedKeys = {for (final p in picked) _placeKey(p)};
    return (
      all: [
        ...ranked,
        ...ordered.where((p) =>
            !checkedKeys.contains(_placeKey(p)) && !excluded.contains(_placeKey(p)) && !isMall(p.categoryName)),
      ],
      shortlist: shortlist,
      checked: ranked.length,
      failed: failed,
    );
  }

  /// 반경을 넓히거나 다시 찾은 후보를 앞 결과와 합친다 (같은 곳은 한 번만).
  /// 확인한 곳은 앞 결과 → 새 결과 순, 그 뒤에 확인 안 한 곳. AI 후보도 앞 결과를 먼저 (2026-11-24 버그 점검 M3)
  _Found _mergeFound(_Found a, _Found b) {
    final keys = <String>{};
    final checked = [
      for (final p in [...a.all.take(a.checked), ...b.all.take(b.checked)])
        if (keys.add(_placeKey(p))) p,
    ];
    final unchecked = [
      for (final p in [...a.all.skip(a.checked), ...b.all.skip(b.checked)])
        if (keys.add(_placeKey(p))) p,
    ];
    final listed = <String>{};
    final shortlist = [
      for (final c in [...a.shortlist, ...b.shortlist])
        if (listed.add(_placeKey(c.place))) c,
    ];
    // 예산에 맞는 곳이 없어 다시 넣은 곳은, 넓혀 찾아서 예산에 맞는 곳이 나오면 그 뒤로 (S29)
    return (
      all: [...checked.where((p) => !_isOverBudgetPick(p)), ...checked.where(_isOverBudgetPick), ...unchecked],
      shortlist: [
        ...shortlist.where((c) => !_isOverBudgetPick(c.place)),
        ...shortlist.where((c) => _isOverBudgetPick(c.place)),
      ],
      checked: checked.length,
      failed: a.failed || b.failed,
    );
  }

  /// 예산에 맞는 곳이 없어 예산을 넘는데도 다시 넣은 후보인지 ([overBudgetLabel])
  bool _isOverBudgetPick(KakaoPlace place) => (_checkedInfo[_placeKey(place)] ?? '').contains(overBudgetLabel);

  /// [keep]에 맞는 후보만 남긴다 (확인한 곳 수도 다시 센다)
  _Found _filterFound(_Found found, bool Function(KakaoPlace) keep) {
    final checked = found.all.take(found.checked).where(keep).toList();
    final unchecked = found.all.skip(found.checked).where(keep).toList();
    return (
      all: [...checked, ...unchecked],
      shortlist: found.shortlist.where((c) => keep(c.place)).toList(),
      checked: checked.length,
      failed: found.failed,
    );
  }

  /// 확인을 통과한 후보 key
  Set<String> _checkedKeysOf(_Found found) => {for (final p in found.all.take(found.checked)) _placeKey(p)};

  /// 확인 안 한 후보를 코드가 대신 쓸 때: Google 정보를 조회해서 폐업·그 시간 영업·평점·예산
  /// ([PlaceInfoService.excludeReason])을 통과하는지. Google에 없으면 통과 (확인한 후보와 같은 기준: 모르는 가게를 막지 않는다).
  /// 검증 안 된 복합쇼핑몰은 넣지 않는다. (2026-11-24 버그 점검 M1: 전에는 6번째 후보부터 영업시간 확인 없이 넣었다)
  /// [stayMinutes]·[slot]: 그 칸에 머무는 시간과 칸 (S5: 머무는 동안 열려 있는지, S2: 영업시간을 모르면 이른 아침·밤엔 넣지 않음)
  Future<bool> _passesCheck(
    KakaoPlace place,
    CourseFlowData data,
    DateTime visitAt, {
    int stayMinutes = 60,
    String? slot,
  }) async {
    final info = await _placeInfo.lookup(place);
    if (isMall(place.categoryName) && !isVerifiedMall(info)) return false;
    // 2026-12-05 카페 칸은 앉아서 시간을 보낼 수 있는 곳만 (확인한 후보와 같은 기준, [CafeSeating])
    if (slot == '카페') {
      final seat = (await _conditionCheck.checkSeats([place])).first;
      if (!CafeSeating.allowed(place, seat)) {
        debugPrint('확인 안 한 후보 제외 (${place.name}): ${CafeSeating.reasonFor(place, seat)}');
        return false;
      }
    }
    if (slot != null && !hoursNotNeeded(place) && !PlaceInfoService.hoursKnown(info) &&
        PlaceInfoService.riskyWithoutHours(slot, visitAt, stayMinutes)) {
      debugPrint('확인 안 한 후보 제외 (${place.name}): 영업시간 모름 (이른 아침·밤 칸)');
      return false;
    }
    if (info == null) return true;
    final why = PlaceInfoService.excludeReason(info, data, visitAt: visitAt, stayMinutes: stayMinutes, categoryName: place.categoryName);
    if (why != null) {
      debugPrint('확인 안 한 후보 제외 (${place.name}): $why');
      return false;
    }
    _checkedInfo.putIfAbsent(_placeKey(place), () => PlaceInfoService.summaryFor(info));
    return true;
  }

  /// [found]의 후보를 코드가 쓸 때의 확인: 확인한 곳은 그대로, 확인 안 한 곳은 조회해서 ([_passesCheck])
  Future<bool> Function(KakaoPlace) _acceptFrom(
    _Found found,
    CourseFlowData data,
    DateTime visitAt, {
    int stayMinutes = 60,
    String? slot,
  }) {
    final checkedKeys = _checkedKeysOf(found);
    return (place) async =>
        checkedKeys.contains(_placeKey(place)) ||
        await _passesCheck(place, data, visitAt, stayMinutes: stayMinutes, slot: slot);
  }

  /// [candidates] 중 순서대로 처음 쓸 수 있는 곳 (확인한 곳은 바로, 확인 안 한 곳은 [maxLookups]곳까지 조회해서). 없으면 null.
  Future<KakaoPlace?> _firstAccepted(
    Iterable<KakaoPlace> candidates,
    _Found found,
    CourseFlowData data,
    DateTime visitAt, {
    int maxLookups = 3,
    int stayMinutes = 60,
    String? slot,
  }) async {
    final checkedKeys = _checkedKeysOf(found);
    final tried = <String>{};
    var lookups = 0;
    for (final place in candidates) {
      if (!tried.add(_placeKey(place))) continue;
      if (checkedKeys.contains(_placeKey(place))) return place;
      if (lookups >= maxLookups) continue;
      lookups++;
      if (await _passesCheck(place, data, visitAt, stayMinutes: stayMinutes, slot: slot)) return place;
    }
    return null;
  }

  /// 빠진 칸 때문에 시간이 바뀐 장소가 바뀐 시간에도 여는지 확인한다 (2026-11-25 사용 테스트 S29).
  /// [planned]: 칸마다 처음에 확인한 (도착 시각, 머무는 시간). 같거나 더 짧게 머물면 다시 보지 않는다.
  /// 닫았으면 그 칸 후보([foundFor]) 중 바뀐 시간에 열고, 앞뒤 장소(1번이면 만나는 곳 [origin])에서 [maxHop] 안인 곳으로
  /// 바꾼다 ([chosen]·[used]를 고친다). 바꿀 곳이 없으면 그대로 두고 안내 문구를 돌려준다.
  Future<({bool changed, String notice})> _reopenAfterShift(
    CourseFlowData data,
    List<(String, KakaoPlace, String)> chosen,
    List<String> times, {
    required (DateTime, int) Function(String slot) planned,
    required Map<String, _Found> foundFor,
    required Set<String> used,
    required (double, double)? origin,
    required int maxHop,
  }) async {
    var changed = false;
    final stillClosed = <String>[];
    (double, double)? coord(KakaoPlace p) => _normalizeCoordinate(p.x, p.y);
    for (var i = 0; i < chosen.length && i < times.length; i++) {
      final (slot, place, _) = chosen[i];
      final at = _visitTime(data, times[i]);
      final stay = stayMinutesOf(times[i]);
      final (plannedAt, plannedStay) = planned(slot);
      if (at == plannedAt && stay <= plannedStay) continue;
      final info = await _placeInfo.lookup(place);
      if (info == null || !PlaceInfoService.hoursKnown(info) || info.isOpenFor(at, stayMinutes: stay)) continue;

      final prev = i == 0 ? origin : coord(chosen[i - 1].$2);
      final next = i + 1 < chosen.length ? coord(chosen[i + 1].$2) : null;
      bool reachable(KakaoPlace p) {
        final c = coord(p);
        if (c == null) return false;
        return (prev == null || _meters(prev, c) <= maxHop) && (next == null || _meters(next, c) <= maxHop);
      }

      KakaoPlace? replacement;
      var tries = 0;
      for (final p in foundFor[slot]?.all ?? const <KakaoPlace>[]) {
        if (used.contains(_placeKey(p)) || !reachable(p)) continue;
        if (tries++ >= 5) break;
        if (await _passesCheck(p, data, at, stayMinutes: stay, slot: slot)) {
          replacement = p;
          break;
        }
      }
      if (replacement != null) {
        debugPrint('시간이 바뀌어 ${place.name}이 닫아서 ${replacement.name}(으)로 바꿈');
        used
          ..remove(_placeKey(place))
          ..add(_placeKey(replacement));
        chosen[i] = (slot, replacement, '');
        changed = true;
      } else {
        debugPrint('시간이 바뀌어 ${place.name}이 닫는데 바꿀 곳이 없음');
        stillClosed.add(place.name);
      }
    }
    if (stillClosed.isEmpty) return (changed: changed, notice: '');
    final names = stillClosed.join('·');
    return (
      changed: changed,
      notice: '$names${_topicParticle(names)} 바뀐 시간에 문을 닫았을 수 있어요. 가기 전에 영업시간을 확인해 주세요',
    );
  }

  /// 반려동물과 함께일 때 칸마다 카카오에서 찾을 말. 카카오는 '애견동반' 검색에 반려동물 동반 가능으로 등록된 가게를 돌려준다
  /// (실측: 홍대 '애견동반 식당' → 이름에 애견동반이 없는 고깃집·양식집·포차, 성수는 3곳).
  static const Map<String, List<String>> _petQueries = {
    '식사': ['애견동반 식당'],
    '카페': ['애견동반카페'],
    '술집': ['애견동반 술집'],
    '활동': ['애견동반'],
  };

  /// '애견동반'으로 찾은 곳 (확인한 정보 줄에 [petFriendlyLabel]을 붙인다. 앱이 켜져 있는 동안만)
  static final Set<String> _petFriendlyKeys = {};

  static const String petFriendlyLabel = '애견동반으로 나온 곳';
  static const String busyLabel = '웨이팅 후기 많음';

  /// 이른 아침·밤 칸인데 영업시간을 몰라서 사용자가 확인해야 하는 곳 (2026-11-25 사용 테스트 S2)
  static const String hoursUnknownLabel = '영업시간 확인 필요';

  /// 예산에 맞는 곳이 없어서 예산을 넘는 곳을 넣었을 때 (2026-11-25 사용 테스트 S29·S27)
  static const String overBudgetLabel = '예산보다 비쌀 수 있음';

  /// 사용자가 고른 음식(식사 칸)·하고 싶은 활동(활동 칸) 중 이 칸에서 지킬 것.
  /// 식사: 고른 음식마다(먹기 싫은 음식 제외), 활동: 고른 활동마다. 밤([visitAt] 20시 이후·새벽)이면 일찍 닫는 활동만 있는 것(전시·공방 등)은 뺀다.
  List<_Choice> _choicesFor(String slot, CourseFlowData data, DateTime visitAt) {
    if (slot == '식사') {
      return [
        for (final food in _cuisines(data))
          (
            name: food,
            queries: foodSearchTerms(food).take(2).toList(),
            matches: (KakaoPlace p) => matchesFood(p, food),
            fallback: null,
          ),
      ];
    }
    if (slot != '활동') return const [];
    // 그 시각에 대부분 닫는 활동(저녁 전시·공방, 밤 팝업·소품샵)은 지킬 것에서 뺀다 (S3: 전에는 20시부터만 봐서 19:30 전시가 남았다)
    // 2026-12-03 활동 세분화: 고른 대분류('알아서')·하위마다 활동 표([ActivityCatalog])의 검색어와 판단으로.
    // 하위를 근처에서 못 찾으면 같은 대분류의 다른 하위를 찾고 그것을 맞는 곳으로 본다 (스케이트장이 없으면 볼링장, 보고서 5.7).
    final who = _companionsOf(data);
    bool open(String q) => !activityQueryClosedAt(q, visitAt);
    return [
      for (final activity in ActivityCatalog.slotValues(data.activities))
        if (choiceQueriesAt(activity, who, visitAt) case final terms when terms.isNotEmpty)
          (
            name: activity,
            // 쇼핑처럼 앞의 검색어(백화점)가 '사람이 많은 곳' 피하기로 빠질 수 있어서 3개까지
            queries: terms.take(3).toList(),
            matches: (KakaoPlace p) => matchesActivity(p, activity),
            fallback: ActivityCatalog.kind(activity) == null
                ? null
                : (
                    queries: ActivityCatalog.fallbackQueries(activity, who: who, take: 99).where(open).take(2).toList(),
                    matches: (KakaoPlace p) => isSameGroupActivity(p, activity),
                  ),
          ),
    ];
  }

  /// 고른 활동 [value]를 [at]에 찾을 검색어 (그 시각에 못 찾으면 빈 목록).
  /// - 하위를 직접 골랐으면 설문 칩이 흐린 것과 같은 기준: 그 하위의 시간대 표(낮·저녁·밤)가 '닫음'일 때만 빼고 다 찾는다.
  ///   '일부만 엶'이면 찾은 뒤 영업시간(Google)으로 거른다 (예: 밤 9시 클라이밍장은 23시까지 하는 곳이 많다. 2026-12-03 활동 세분화)
  /// - 대분류 '알아서'는 그 시각에 대부분 닫는 검색어를 뺀다 ([activityQueryClosedAt], S3: 저녁 전시·공방)
  /// - '잠깐' 하위(인형뽑기·가챠 등)도 하위와 같다 (2026-12-07 사용자 요청: 고른 그대로 찾는다)
  static List<String> choiceQueriesAt(String value, List<String> who, DateTime at) {
    final kind = ActivityCatalog.kind(value);
    if (kind != null) {
      return ActivityCatalog.closedInBand(kind, ActivityCatalog.bandAt(at)) ? const [] : kind.queries;
    }
    return ActivityCatalog.queriesFor(value, who: who).where((q) => !activityQueryClosedAt(q, at)).toList();
  }

  /// 이 장소가 하위 [kindLabel]과 같은 대분류의 다른 하위인지 (잠깐 들르는 곳은 빼고. 근처에 고른 하위가 없을 때 대신 쓴다)
  static bool isSameGroupActivity(KakaoPlace place, String kindLabel) =>
      (ActivityCatalog.groupOf(kindLabel)?.matches(place.categoryName, place.name) ?? false) &&
      ActivityCatalog.kindsOf(place.categoryName, place.name).every((k) => !k.isShort);

  /// 활동 칸 장소 [place]가 바란 활동 [activities] 중 맞지 않는 것을 가리키는 낱말 (활동 표의 낱말, [ActivityCatalog.wordMap]).
  /// AI의 추천 이유·코스 소개에 이 낱말이 있으면 장소에 없는 활동을 말하는 것이다 (2026-12-07 바뀐 설문 확인 S6:
  /// 미디어아트가 근처에 없어 전시관을 넣었는데 이유가 "감각적인 미디어아트를 즐길 수 있는 전시 공간"이었다).
  /// 장소의 업종·이름에 있는 낱말, 장소에 맞는 하위·대분류의 낱말은 뺀다: 미디어아트를 바랐는데 전시관이면
  /// ['미디어아트', '미디어 아트', '몰입형']만 남고 '전시'는 남지 않는다.
  static List<String> unmetActivityWords(List<String> activities, KakaoPlace place) {
    final category = place.categoryName;
    final text = '$category ${place.name}';
    final own = {
      for (final k in ActivityCatalog.kindsOf(category, place.name)) ...k.words,
      for (final g in ActivityCatalog.groups)
        if (g.matches(category, place.name)) ...g.words,
    };
    return {
      for (final a in activities)
        if (!matchesActivity(place, a))
          for (final w in ActivityCatalog.wordMap[a.trim()] ?? const <String>[])
            if (w.length >= 2 && !text.contains(w) && !own.contains(w)) w,
    }.toList();
  }

  /// 추천 이유에 쓰지 않는 말 (2026-12-07 사용자 의견: 코스 장소마다 AI 한 줄이 "화장실 접근성이 좋고…"처럼 화장실 얘기였다).
  /// AI에게도 쓰지 말라고 하지만([AiCourseService.noRestroomReasonRule]) 그래도 쓰면 그 이유는 버리고 AI가 다시 쓰게 한다.
  /// 다시 써도 말하면 이유 상자를 숨긴다 ([_withReasons]).
  static const notInReasons = ['화장실'];

  /// [text]가 [words] 중 하나라도 말하는지 (띄어쓰기는 보지 않는다: '미디어 아트' = '미디어아트')
  static bool mentionsAny(String text, List<String> words) {
    if (text.isEmpty || words.isEmpty) return false;
    final plain = text.replaceAll(' ', '');
    return words.any((w) => w.trim().isNotEmpty && plain.contains(w.replaceAll(' ', '')));
  }

  /// [items]를 고른 음식·활동([groups])마다 한 곳씩 번갈아 앞에 세운다. 어느 것에도 맞지 않는 곳은 원래 순서대로 뒤에.
  /// [first]에 맞는 곳(예: 반려동물과 함께일 때 애견동반 가게)은 맨 앞에 같은 방법으로 세운다.
  /// 예: 한식·분식을 골랐고 후보가 [한1, 한2, 한3, 분1] → [한1, 분1, 한2, 한3] (앞의 몇 곳만 확인해도 둘 다 들어간다)
  static List<T> orderForChoices<T>(
    List<T> items,
    List<bool Function(T)> groups, {
    bool Function(T)? first,
  }) {
    List<T> interleave(List<T> list) {
      if (groups.isEmpty) return list;
      final queues = [for (final g in groups) list.where(g).toList()];
      final index = List.filled(queues.length, 0);
      final out = <T>[];
      final taken = <T>{};
      var took = true;
      while (took) {
        took = false;
        for (var g = 0; g < queues.length; g++) {
          final q = queues[g];
          while (index[g] < q.length && taken.contains(q[index[g]])) {
            index[g]++;
          }
          if (index[g] < q.length) {
            final item = q[index[g]++];
            taken.add(item);
            out.add(item);
            took = true;
          }
        }
      }
      return [...out, ...list.where((x) => !taken.contains(x))];
    }

    if (first == null) return interleave(items);
    return [
      ...interleave(items.where(first).toList()),
      ...interleave(items.where((x) => !first(x)).toList()),
    ];
  }

  /// 이 가게가 [food] 음식점인지 (카카오 업종·이름에 그 말이 있는지). '아시아'는 업종 이름 '아시아음식'으로 본다.
  /// 한 글자 음식(예: 회)은 다른 말에 섞여 들어가기 쉬워서 업종 단계 이름이 똑같을 때만 맞다고 본다.
  /// 2026-12-08: 세부 종류(국물요리 등)는 음식 표의 업종·이름 규칙으로 본다 ([FoodCatalog.matches]).
  /// 국물요리를 골랐으면 같은 한식이라도 생선구이집은 맞지 않는다.
  static bool matchesFood(KakaoPlace place, String food) => FoodCatalog.matches(food, place.categoryName, place.name);

  /// 이 장소가 하고 싶은 활동 [activity]를 하는 곳인지 (카카오 업종·이름).
  /// 2026-12-03 활동 세분화: 대분류('놀이' = 알아서)·하위('클라이밍')·예전 칩('게임·오락')을 모두 활동 표로 본다
  /// ([ActivityCatalog.matchesValue]: 하위마다 업종·이름 낱말과 빼는 낱말. 예: 전통시장에서 도매시장은 뺀다)
  static bool matchesActivity(KakaoPlace place, String activity) =>
      ActivityCatalog.matchesValue(activity, place.categoryName, place.name);

  /// 하고 싶은 활동 → 맞는 업종·이름 단어 (모임 만족도에서 같이 쓴다).
  /// 2026-12-03 활동 세분화: 활동 표([ActivityCatalog.wordMap])에서 만든다. 대분류·하위·예전 칩 이름이 모두 키다.
  static final Map<String, List<String>> activityWords = ActivityCatalog.wordMap;

  /// 이 칸 후보 중 확인을 통과한 곳이 하나도 남지 않았는지 (없거나, 이미 다 쓴 곳)
  /// 2026-11-24 버그 점검 M1: 확인 안 한 곳(6번째부터)이 남아 있어도 '없음'으로 본다.
  /// (전에는 '모두 이미 썼는지'만 봐서, 확인한 5곳이 다 닫아도 기본 검색어로 다시 찾지 않았다)
  bool _noneLeft(_Found found, Set<String> used) =>
      found.all.take(found.checked).every((p) => used.contains(_placeKey(p)));

  /// 탐색에서 고른 시작 가게. 만날 장소를 다른 곳으로 바꿨으면 null.
  /// 홈 행사에서 고른 행사는 만날 장소(홈 위치)와 떨어져 있어도 항상 1번이다. (행사를 넣으려고 고른 코스라서)
  /// 탐색의 '다른 동네'에서 고른 가게([StartPlace.away])도 만나는 곳과 떨어져 있는 게 당연해서 항상 1번이다 (2026-12-09)
  KakaoPlace? _startPlaceFor(CourseFlowData data, SelectedLocation location) {
    final s = data.startPlace;
    if (s == null) return null;
    final a = _normalizeCoordinate(s.x, s.y);
    final b = _normalizeCoordinate(location.x, location.y);
    if (a == null || b == null) return null;
    if (!s.isEvent && !s.away && _meters(a, b) > 50) return null;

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

  /// 시작 가게(탐색·홈에서 고른 곳)가 들어갈 칸: 카페 → 술집 → 식사 → 나머지는 활동 (업종을 모르면 활동).
  /// 약속 정보 화면(코스 구성 1번)과 만나는 곳 화면(고른 가게 카드)이 같이 쓴다.
  static String slotForStart(StartPlace start) {
    if (start.categoryName.isEmpty) return '활동';
    final place = KakaoPlace(
      id: start.id,
      name: start.name,
      categoryName: start.categoryName,
      addressName: start.addressName,
      roadAddressName: start.roadAddressName,
      phone: start.phone,
      placeUrl: start.placeUrl,
      x: start.x,
      y: start.y,
      distance: 0,
      categoryGroupCode: start.categoryGroupCode,
    );
    for (final slot in const ['카페', '술집', '식사']) {
      if (fitsSlot(place, slot)) return slot;
    }
    return '활동';
  }

  /// 가게 업종으로 칸 정하기 (음식점 → 식사, 카페·디저트 → 카페, 술집 → 술집, 나머지 → 활동)
  /// 탐색 탭의 장소 정보 화면도 이 칸으로 후기 요약 주제를 정한다.
  static String slotForPlace(KakaoPlace place) {
    if (place.categoryName.isEmpty) return '활동';
    if (fitsSlot(place, '카페')) return '카페';
    if (fitsSlot(place, '술집')) return '술집';
    if (fitsSlot(place, '식사')) return '식사';
    return '활동';
  }

  /// 이번 흐름에서 이미 보여 준 장소 기록 (혼자 코스의 '다시 추천'에서 안 본 곳을 먼저 보여 주려고)
  /// 2026-11-24 버그 점검 H1: 후보에서 빼지 않고 순서에만 쓴다. 기록은 흐름([_historyData])마다 따로다.
  static final Set<String> _shownPlaceKeys = {};

  /// 이번 추천에서 '다시 안 넣는 곳'이라 후보에서 뺀 가게 이름 (다녀온 코스 기억하기, 2026-12-03).
  /// 결과 화면에 "지난번 아쉬웠던 ○○는 빼고 골랐어요"로 알린다. 근처 후보에 실제로 나왔을 때만 들어간다.
  final Set<String> _skippedNames = {};

  /// 후보를 모을 때 확인한 정보 한 줄 (장소 key → "평점 4.5(120) · 최근 3개월 블로그 12개(협찬 제외)").
  /// 코스 카드의 "확인한 정보"에 쓴다. Google 정보는 저장하지 않고 앱이 켜져 있는 동안만 기억한다.
  static final Map<String, String> _checkedInfo = {};

  /// 기록이 어떤 조건(위치 + 취향 + 걷는 시간·날짜 등)에 대한 것인지 구분하는 값.
  /// 조건이 바뀌면 기록을 자동으로 비운다.
  static String? _historySignature;

  /// 기록이 어느 흐름의 것인지. [buildCourse]에 다른 [CourseFlowData]가 들어오면(새 코스 만들기) 기록을 비운다. (H1)
  static CourseFlowData? _historyData;

  /// 추천 기록을 초기화한다. (새 흐름이면 [buildCourse]가 알아서 비우므로 따로 부르지 않아도 된다)
  static void resetHistory() {
    _shownPlaceKeys.clear();
    _historySignature = null;
    _historyData = null;
  }

  /// [data]가 기록을 쌓는 흐름(마지막으로 [buildCourse]를 부른 혼자 코스)이면 그 기록, 아니면 빈 기록.
  /// 모임 후보·모임 수정·다른 흐름은 혼자 코스 기록의 영향을 받지 않는다. (H1)
  Set<String> _historyFor(CourseFlowData data) =>
      identical(data, _historyData) ? _shownPlaceKeys : const <String>{};

  /// 추천 진행 단계 (코스 만드는 중 화면의 단계 목록에 그대로 보여 준다)
  static const List<String> progressSteps = [
    '코스 방향 잡기',
    '근처 검증된 장소 모으기',
    '첫 번째 장소 고르기',
    '이어서 갈 장소 고르기',
    '실제 걷는 시간 확인하기',
  ];

  /// [onProgress]: [progressSteps]의 몇 번째 단계를 시작했는지 (0부터). 분석 화면이 실제 진행을 보여 준다.
  /// [isAlternate]는 기존 호출부와의 호환을 위해 남겨둔 값이다. 같은 흐름에서 다시 부르면(다시 추천)
  /// 이미 보여 준 곳은 빼지 않고 안 본 곳 뒤로 세운다. (2026-11-24 버그 점검 H1)
  /// 결과가 없으면 null, 검색이 실패해서(연결 문제 등) 못 만들었으면 예외를 던진다. (L2·L5: 화면이 둘을 다르게 안내한다)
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
      // 2026-11-24 버그 점검 H1: 새 흐름(다른 CourseFlowData = 새 코스 만들기)이거나 조건이 바뀌면 기록을 비운다.
      // 같은 흐름에서 조건 그대로 다시 부를 때(다시 추천)만 기록을 이어 쓴다.
      final signature = _signature(data, location);
      if (!identical(_historyData, data) || _historySignature != signature) {
        _shownPlaceKeys.clear();
        _historyData = data;
        _historySignature = signature;
      }
      // 이번에 고르는 동안에는 바뀌지 않게 따로 둔다 (고른 곳은 다 정한 뒤 기록한다)
      final seen = {..._shownPlaceKeys};
      _skippedNames.clear();

      // ── ① AI 기획: 칸 순서와 검색어 (실패하면 식사 → 카페 → 활동, 정해진 검색어) ──
      // 사용자가 첫 단계에서 코스 구성을 골랐으면 그 칸 수, 아니면 3곳 (R1). 2시간 이하 약속은 2곳 (S7)
      final maxStops = data.courseSlots.isNotEmpty ? data.courseSlots.length : defaultStopCount(data);
      onProgress?.call(0);
      // 2026-12-07 날씨 (docs/specs/weather.md): 약속 시간 예보를 받는다. 앞 화면에서 미리 받아 두었으면 바로 끝난다.
      // AI 기획이 날씨를 보게 잠깐(1.2초) 기다리고, 그래도 안 오면 기획과 같이 받는다 (후보를 찾기 전에는 꼭 기다린다)
      final weatherReady = prepareWeather(data);
      try {
        await weatherReady.timeout(const Duration(milliseconds: 1200));
      } on TimeoutException {
        debugPrint('날씨 예보가 늦어서 AI 기획과 같이 받음');
      }
      final aiPlan = await _ai.plan(data, maxStops: maxStops);
      await weatherReady;
      // 비·눈 등으로 활동을 실내에서 찾는 날은 공원·광장을 한강공원으로 바꾸지 않는다
      final hanOk = !indoorOnly(data);

      // 탐색에서 "이 장소로 코스 짜기"로 고른 가게: 그 가게가 1번 장소, 칸은 가게 업종으로 정한다.
      final start = _startPlaceFor(data, location);
      final startSlot = start == null ? null : slotForPlace(start);
      // 만나는 곳 좌표 (경도, 위도)
      final meetingAt = _normalizeCoordinate(location.x, location.y);
      // 자차면 술집은 맨 끝 (운전한 뒤에만 마신다, 2026-12-05 이동 수단).
      // 탈것으로만 닿는 한강공원에 가려고 활동을 2번으로 옮길 수 있다 ([hanRiverOrder], 2026-12-05 한강공원 규칙)
      final order = hanRiverOrder(
        data,
        orderForTransport(data, courseOrder(data, aiPlan?.slots, startSlot: startSlot), startSlot: startSlot),
        meetingAt,
        startSlot: startSlot,
      );

      // AI가 고를 때도 고친 순서를 보게 한다. (예전 순서로 "쇼핑 후 디저트"처럼 이유를 쓰지 않게)
      final plan = aiPlan == null
          ? null
          : AiCoursePlan(slots: order, queries: aiPlan.queries, concept: aiPlan.concept);
      // 2026-11-24 버그 점검 M2: 기획이 실패해도 AI가 후보 중에서 고르게 기본 기획(칸 순서만)으로 부른다.
      // (전에는 AI 고르기도 건너뛰어 상황·누구와와 상관없이 코드 순서대로 정해졌다)
      final pickPlan = plan ?? AiCoursePlan(slots: order, queries: const {}, concept: '');
      // 다시 추천에서 같은 기획(칸별 검색어)을 쓰도록 기억한다.
      _lastPlan = plan;
      _lastPlanData = data;

      // 거리 기준 (docs/specs/course_distance_rules.md)
      // 장소 사이는 첫 단계에서 고른 걷는 시간(10·15·20분, 기본 20분) 안. '걷는 거리가 먼 곳'을 피하면 10분
      final maxWalk = data.walkLimit;
      final maxHop = hopMetersFor(maxWalk);
      // 1번(만나는 곳 → 1번)은 13분(700m) 안을 먼저, 후보가 부족할 때만 넓혀서 찾는다.
      final firstRadii = firstRadiiFor(maxWalk);
      // 다른 동네 가게까지 탈것으로 가면 그만큼 늦게 시작한다 (2026-12-09, [RideLegs.startLeadMinutes])
      int leadFor(KakaoPlace? first) =>
          first == null ? 0 : RideLegs.startLeadMinutes(data, _normalizeCoordinate(first.x, first.y));
      final plannedTimes = timeSlotsFor(data, order, lead: leadFor(start));
      // 칸에 도착하는 시각 (계획한 순서 기준)
      DateTime visitOf(String slot) => _visitTime(data, plannedTimes[math.max(0, order.indexOf(slot))]);
      // 칸에 머무는 시간 (S5: 영업시간 확인을 이 길이로)
      int stayOf(String slot) => stayMinutesOf(plannedTimes[math.max(0, order.indexOf(slot))]);

      final usedInCourse = <String>{};
      final chosen = <(String, KakaoPlace, String)>[]; // (칸, 장소, 추천 이유)
      var aiPicked = 0;
      var summary = '';
      var notice = '';
      var nextId = 1;
      String newId() => 'p${nextId++}';
      // L2: 검색이 통째로 실패한 적이 있는 칸 (하나도 못 찾았을 때 '결과 없음'이 아니라 연결 문제로 알린다)
      final failedSlots = <String>{};
      // 칸마다 모은 후보 (빠진 칸 때문에 시간이 바뀌어 다시 고를 때 쓴다, S29)
      final foundFor = <String, _Found>{};
      // 칸마다 확인한 후보의 순서 값 (이번에 짜는 코스에서만 쓴다. 탈것 코스에서 근처·먼 곳을 견줄 때)
      final ranksFor = <String, Map<String, _Rank>>{};

      // [used]: 후보에서 뺄 이미 고른 곳 (없으면 지금까지 고른 곳)
      // [record]: 검색 실패를 바로 [failedSlots]에 적을지 (미리 준비하는 2·3번은 그 결과를 쓸 때 적는다)
      Future<_Found> collect(
        String slot, {
        required SelectedLocation center,
        required int radius,
        required String fromLabel,
        List<String>? queries,
        Set<String>? used,
        bool record = true,
      }) async {
        final found = await _slotCandidates(
          slot,
          plan,
          data,
          center: center,
          radius: radius,
          visitAt: visitOf(slot),
          stayMinutes: stayOf(slot),
          used: used ?? usedInCourse,
          fromLabel: fromLabel,
          newId: newId,
          queries: queries,
          seen: seen,
          ranks: ranksFor.putIfAbsent(slot, () => {}),
        );
        if (record && found.failed) failedSlots.add(slot);
        return found;
      }

      void choose(String slot, KakaoPlace place, String reason) {
        usedInCourse.add(_placeKey(place));
        chosen.add((slot, place, reason));
      }

      // AI가 고른 후보를 확인하고, 아니면 코드가 [near]에서 [maxMeters] 안인 곳 중 가장 좋은 곳을 고른다.
      // [maxMeters] 안에 없으면 그래도 가장 가까운 곳 (화면에 '조금 멀어요'로 표시된다).
      // 확인 안 한 후보는 영업시간 등을 조회해서 통과한 곳만 쓴다 (M1).
      Future<void> settle(
        String slot,
        _Found found,
        AiCoursePick? pick, {
        required (double, double)? near,
        required int maxMeters,
      }) async {
        double from(KakaoPlace p) {
          final c = _normalizeCoordinate(p.x, p.y);
          return near == null || c == null ? 0 : _meters(near, c);
        }

        // 닿는 곳: [maxMeters] 안. 한강공원(결정 B로 후보에 넣은 곳)은 걸어서 [maxWalk]분 안(어림)이면 닿는 곳으로 본다
        // (2026-12-07. 1번 반경은 가까운 700m부터라 고른 거리 안의 한강공원도 빠졌다. 실제 길은 아래에서 잰다)
        bool reachable(KakaoPlace p) =>
            from(p) <= maxMeters ||
            (HanRiverParks.isHanRiver(p.name, id: p.id) && walkMinutesFor(from(p)) <= maxWalk);

        final aiChoice = pick?.picks[slot];
        if (aiChoice != null) {
          // AI가 id 대신 가게 이름으로 답해도 맞춰 본다 (2026-11-25 사용 테스트 G1)
          final match = matchPick(found.shortlist, aiChoice.$1)?.place;
          if (match != null &&
              !usedInCourse.contains(_placeKey(match)) &&
              reachable(match)) {
            aiPicked++;
            choose(slot, match, aiChoice.$2);
            return;
          }
        }

        // found.all은 좋은 순. 닿는 곳 중 첫 번째, 없으면 가까운 곳
        final rest = found.all.where((p) => !usedInCourse.contains(_placeKey(p))).toList();
        final inReach = rest.where(reachable);
        final byDistance = List.of(rest)..sort((a, b) => from(a).compareTo(from(b)));
        final best = await _firstAccepted(
          [...inReach, ...byDistance],
          found,
          data,
          visitOf(slot),
          stayMinutes: stayOf(slot),
          slot: slot,
        );
        if (best != null) choose(slot, best, '');
      }

      final firstSlot = order.first;
      final rest = order.skip(1).toList();

      // ③에서 쓸 2·3번 준비: [anchor](1번 장소) 기준 [maxWalk]분 안에서 칸마다 후보를 모으고 AI가 고른다.
      // 2·3번 칸은 모두 1번 장소 기준이라 서로 기다릴 필요가 없어서 동시에 찾는다. (2026-11-25 속도: 전에는 칸마다 차례로)
      // [used]: 후보에서 뺄 곳 (1번 장소). 검색 실패는 결과에 담아 두고, 이 결과를 실제로 쓸 때 [failedSlots]에 적는다.
      Future<_RestPlan> prepareRest(KakaoPlace? anchor, Set<String> used) async {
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
        final fromLabel = anchor == null ? '만나는 곳에서' : '1번 장소에서';

        Future<_Found> collectRest(String slot) async {
          var found = await collect(slot, center: center, radius: maxHop, fromLabel: fromLabel, used: used, record: false);
          // 이 칸에 확인을 통과한 곳이 하나도 없으면(예: 밤 9시인데 AI 검색어가 '공방'이라 다 문 닫음)
          // 기본 검색어(밤이면 야경·보드게임카페·공원)로 다시 찾는다. 도보 기준을 넘는 2km까지는 넓히지 않는다.
          // (그래도 없으면 아래 ④에서 이 칸을 뺀다. 2026-11-13 변경, 전에는 2km까지 넓혔다)
          // AI가 다시 찾은 후보까지 보고 고르도록 AI를 부르기 전에 찾는다.
          // (검색이 통째로 실패했으면 다시 찾아도 소용없어서 건너뛴다, H11)
          if (_noneLeft(found, used) && !(found.failed && found.all.isEmpty)) {
            final again = await collect(
              slot,
              center: center,
              radius: maxHop,
              fromLabel: fromLabel,
              queries: _defaultQueries(slot, data, at: visitOf(slot)),
              used: used,
              record: false,
            );
            found = _mergeFound(found, again);
          }
          return found;
        }

        final founds = await Future.wait(rest.map(collectRest));
        final foundBySlot = <String, _Found>{
          for (var k = 0; k < rest.length; k++) rest[k]: founds[k],
        };
        final shortlists = {for (final slot in rest) slot: foundBySlot[slot]!.shortlist};
        final pick = shortlists.values.every((list) => list.isEmpty)
            ? null
            : await _ai.pick(
                data,
                pickPlan,
                shortlists,
                fixed: anchor == null ? null : '$firstSlot: ${anchor.name}',
              );
        return (foundBySlot: foundBySlot, pick: pick);
      }

      // AI가 1번을 고르는 동안 미리 해 둔 2·3번 준비 (1번이 [key]인 곳이라고 보고 한 것)
      ({String key, Future<_RestPlan> plan})? early;

      // ── 탈것(대중교통·택시·자차): 마지막 칸은 '어디까지' 동네의 후보와도 견준다 (2026-12-05, transport_modes.md 8절) ──
      // 근처 코스를 짜는 동안 같이 찾아 두고, ④ 뒤에 근처 후보보다 확실히 나을 때만 바꾼다. 탈것은 코스에서 한 번.
      final rideSlot = rideSlotFor(data, order);
      Future<List<_Found>>? farSearch;
      if (rideSlot != null) {
        final search = _farCandidates(
          rideSlot,
          plan,
          data,
          location,
          visitAt: visitOf(rideSlot),
          stayMinutes: stayOf(rideSlot),
          seen: seen,
          newId: newId,
          ranks: ranksFor.putIfAbsent(rideSlot, () => {}),
        );
        // 쓰기 전에 실패해도 '처리 안 된 오류'로 남지 않게 한다 (쓸 때는 그대로 오류를 받는다)
        search.ignore();
        farSearch = search;
      }

      // ── ② 1번: 만나는 곳 기준. 거른 뒤 후보가 3곳 미만이면 넓혀서 찾는다 ──
      if (start != null) {
        // 홈 행사에서 왔으면 행사 설명(종류·시간), 탐색 가게면 기본 문구
        final note = data.startPlace?.note ?? '';
        choose(
          firstSlot,
          start,
          note.isNotEmpty
              ? note
              : data.startPlace?.away == true
                  ? '직접 고른 ${firstSlot == '활동' ? '곳' : '가게'}예요'
                  : '여기서 시작하기로 고른 곳이에요',
        );
      } else {
        onProgress?.call(1);
        _Found? merged;
        var usedRadius = firstRadii.first;
        for (final radius in firstRadii) {
          usedRadius = radius;
          final more = await collect(firstSlot, center: location, radius: radius, fromLabel: '만나는 곳에서');
          // 2026-11-24 버그 점검 M3: 반경을 넓혀도 앞 반경에서 통과한 후보는 버리지 않고 합친다 (가까운 가게가 밀려나지 않게)
          merged = merged == null ? more : _mergeFound(merged, more);
          // 예산을 넘는데 다시 넣은 곳(S29)은 세지 않는다 (넓히면 예산에 맞는 곳이 나올 수 있다)
          if (merged.shortlist.where((c) => !_isOverBudgetPick(c.place)).length >= 3) break;
          // 검색이 통째로 실패했으면(연결 문제) 반경을 넓혀도 소용없다. 오래 기다리지 않고 알린다 (H11·L2)
          if (more.failed && merged.all.isEmpty) break;
        }
        var found = merged!;
        // 1번 칸을 검색조차 못 했으면 연결 문제다. 다른 칸까지 기다리게 하지 않고 바로 알린다 (H11·L2)
        if (found.failed && found.all.isEmpty) throw const CourseSearchException();

        onProgress?.call(2);
        // 확인을 통과한 후보가 하나도 없으면(AI 검색어로 찾은 곳이 모두 닫음) 기본 검색어로 다시 (1번이 빠지지 않게).
        // AI는 다시 찾은 후보까지 보고 고른다.
        if (_noneLeft(found, usedInCourse)) {
          final again = await collect(
            firstSlot,
            center: location,
            radius: firstRadii.last,
            fromLabel: '만나는 곳에서',
            queries: _defaultQueries(firstSlot, data, at: visitOf(firstSlot)),
          );
          found = _mergeFound(found, again);
          usedRadius = firstRadii.last;
        }
        foundFor[firstSlot] = found;
        // AI가 1번을 고르는 동안(약 2초) 2·3번을 미리 준비한다. (2026-11-25 속도)
        // 1번은 맨 위 후보(좋은 순 1등: AI가 가장 자주 고르는 곳이고, AI가 못 고르면 코드도 이곳)라고 보고
        // 그 근처에서 2·3번 후보를 모으고 AI 고르기까지 해 둔다. ③에서 1번이 정말 그곳이면 그대로 쓰고,
        // 다른 곳이면 버리고 실제 1번 기준으로 다시 한다. 어느 쪽이든 결과는 차례로 할 때와 같다.
        if (rest.isNotEmpty && found.shortlist.isNotEmpty) {
          var guess = found.shortlist.first.place;
          // 1번 활동이 공원·광장이면 아래에서 한강공원으로 바뀔 수 있다: 걸어서 닿을 만하면(어림) 그 자리로 짐작한다
          // (2026-12-05 한강공원 규칙. 실제 길로 넘으면 짐작이 틀린 것이라 아래에서 다시 준비한다)
          if (hanOk && firstSlot == '활동' && meetingAt != null && HanRiverParks.shouldReplace(guess)) {
            final near = HanRiverParks.nearest(meetingAt);
            if (near != null && walkMinutesFor(near.meters) <= maxWalk) guess = HanRiverParks.placeOf(near);
          }
          final prepared = prepareRest(guess, {...usedInCourse, _placeKey(guess)});
          // 버리게 되면 아무도 기다리지 않으므로, 실패해도 '처리 안 된 오류'로 남지 않게 한다 (쓸 때는 그대로 오류를 받는다)
          prepared.ignore();
          early = (key: _placeKey(guess), plan: prepared);
        }
        final pick = found.shortlist.isEmpty
            ? null
            : await _ai.pick(data, pickPlan, {firstSlot: found.shortlist});
        summary = pick?.summary ?? '';
        await settle(
          firstSlot,
          found,
          pick,
          near: _normalizeCoordinate(location.x, location.y),
          maxMeters: usedRadius,
        );

        // 1번이 만나는 곳에서 멀면 가까운 후보로 바꾼다 (13분 안 우선, 실제 도보 [maxWalk]분 안).
        Future<void> keepFirstClose() async {
          final (slot, place, reason) = chosen.first;
          final closer = await _keepFirstClose(
            place,
            found.all,
            location,
            nearMeters: firstRadii.first,
            maxWalk: maxWalk,
            used: usedInCourse,
            accept: _acceptFrom(found, data, visitOf(slot), stayMinutes: stayOf(slot), slot: slot),
            avoidChains: avoidsChains(slot, data.cafeKind),
            tierOf: (p) => ranksFor[slot]?[_placeKey(p)]?.tier,
          );
          if (!identical(closer, place)) {
            usedInCourse
              ..remove(_placeKey(place))
              ..add(_placeKey(closer));
            // AI가 쓴 이유는 바뀐 장소와 맞지 않으므로 지운다. (뒤에서 AI가 다시 쓴다)
            chosen[0] = (slot, closer, closer.name == place.name ? reason : '');
          }
        }

        // 결정 B(2026-12-07)로 후보에 넣은 한강공원을 골랐으면 가깝다는 이유로 바꾸지 않고, 아래 한강공원 규칙이 실제 길로 잰다
        final firstHan = chosen.isNotEmpty && HanRiverParks.isHanRiver(chosen.first.$2.name, id: chosen.first.$2.id);
        if (chosen.isNotEmpty && !firstHan) await keepFirstClose();

        // 한강공원 (2026-12-05 사용자 결정): 1번 활동이 공원·광장 같은 곳이면 만나는 곳에서 걸어서 [maxWalk]분 안의 한강공원으로.
        // 만나는 곳 → 1번은 늘 걸어간다 (탈것으로만 닿는 한강공원은 [hanRiverOrder]가 활동을 2번으로 옮겨서 넣는다)
        var firstIsHanRiver = false;
        if (hanOk &&
            firstSlot == '활동' &&
            meetingAt != null &&
            chosen.isNotEmpty &&
            (firstHan || HanRiverParks.shouldReplace(chosen.first.$2))) {
          final han = await hanRiverFrom(meetingAt, maxWalk: maxWalk);
          final (_, before, reason) = chosen.first;
          if (han != null) {
            usedInCourse
              ..remove(_placeKey(before))
              ..add(_placeKey(han.place));
            // 바꾼 곳이면 AI가 쓴 이유는 맞지 않아서 지운다 (같은 한강공원이면 그대로)
            chosen[0] = (firstSlot, han.place, before.id == han.place.id ? reason : '');
            firstIsHanRiver = true;
          } else if (firstHan) {
            // 실제 길로 [maxWalk]분을 넘으면 다른 1번 후보처럼 가까운 곳으로 바꾼다
            await keepFirstClose();
          }
        } else if (firstHan) {
          await keepFirstClose();
        }

        // 넓혀서 찾았더라도 실제로 고른 곳이 가까우면 안내하지 않는다. (한강공원으로 바꾼 1번은 가게가 적어서 먼 것이 아니다)
        final first = chosen.isEmpty ? null : _normalizeCoordinate(chosen.first.$2.x, chosen.first.$2.y);
        if (!firstIsHanRiver && first != null && meetingAt != null && _meters(meetingAt, first) > firstRadii.first) {
          notice = '이 동네는 가게가 적어서 조금 멀리까지 찾았어요';
        }
      }

      // 탈것으로 가는 한강공원 (④에서 정한다. 탈것은 코스에서 한 번이라 있으면 마지막 칸의 먼 곳 후보는 보지 않는다)
      KakaoPlace? hanRide;

      // ── ③ 2·3번: 1번 장소 기준 [maxWalk]분 안에서 (만나는 곳은 출발점일 뿐) ──
      if (rest.isNotEmpty) {
        onProgress?.call(3);
        final anchor = chosen.isEmpty ? null : chosen.first.$2;
        // 1번이 미리 준비할 때 짐작한 곳이면 그 준비를 그대로 쓰고, 아니면 실제 1번 기준으로 준비한다.
        final ready = early;
        final _RestPlan restPlan;
        if (ready != null && anchor != null && _placeKey(anchor) == ready.key) {
          restPlan = await ready.plan;
        } else {
          if (ready != null) debugPrint('1번이 미리 짐작한 곳과 달라서 2·3번을 다시 준비함');
          restPlan = await prepareRest(anchor, usedInCourse);
        }
        final foundBySlot = restPlan.foundBySlot;
        foundFor.addAll(foundBySlot);
        for (final e in foundBySlot.entries) {
          if (e.value.failed) failedSlots.add(e.key);
        }
        final pick = restPlan.pick;
        if ((pick?.summary ?? '').isNotEmpty) summary = pick!.summary;

        for (final slot in rest) {
          final previous = chosen.isEmpty ? null : chosen.last.$2;
          await settle(
            slot,
            foundBySlot[slot]!,
            pick,
            near: previous == null
                ? _normalizeCoordinate(location.x, location.y)
                : _normalizeCoordinate(previous.x, previous.y),
            maxMeters: maxHop,
          );
        }

        // ── ④ 실제 길로 확인: 장소 사이 도보 기준([maxWalk]분, '걷는 거리가 먼 곳'을 피하면 10분)을 칼같이 지킨다 ──
        onProgress?.call(4);
        // 구간마다 앞 장소 → 이 장소를 TMAP으로 잰다(실패하면 직선거리로 어림, 아주 가까우면 어림값). 기준을 넘으면
        // 1. 이 칸 후보 중 좋은 순으로(확인한 곳 먼저) 실제 길을 재서 기준 안인 곳으로 바꾸고,
        // 2. 없으면 앞 장소 근처에서 새로 찾아 같은 방법으로 바꾸고,
        // 3. 그래도 없으면 이 칸을 뺀다 (기준을 넘는 곳은 넣지 않는다). 뺀 뒤 다음 칸은 같은 앞 장소에서 다시 잰다.
        // 구간마다 차례로 TMAP을 기다리지 않게, 지금 고른 장소 사이 구간을 먼저 한꺼번에 잰다. (2026-11-25 속도)
        // 같은 구간은 이번 코스에서 한 번만 묻는다 (TMAP이 실패해도 두 번 기다리지 않게).
        final hopMinutes = <String, Future<int>>{};
        Future<int> hop((double, double)? a, (double, double)? b) =>
            hopMinutes.putIfAbsent('$a>$b', () => _walkOrEstimate(a, b));
        for (var k = 1; k < chosen.length; k++) {
          final from = chosen[k - 1].$2;
          final to = chosen[k].$2;
          unawaited(hop(_normalizeCoordinate(from.x, from.y), _normalizeCoordinate(to.x, to.y)));
        }
        var i = 1;
        // 한강공원 규칙을 이미 본 칸 (같은 앞 장소로 두 번 보지 않는다)
        var hanCheckedAt = -1;
        while (i < chosen.length) {
          final (slot, place, reason) = chosen[i];
          final previous = chosen[i - 1].$2;
          final prev = _normalizeCoordinate(previous.x, previous.y);
          // 한강공원 (2026-12-05 사용자 결정): 공원·광장 같은 활동은 앞 장소에서 걸어서 [maxWalk]분 안의 한강공원으로,
          // 탈것 코스면 '어디까지' 안의 한강공원으로 타고 간다 ([hanRiverFrom]). 탈것 구간은 걸어서 재지 않는다.
          // 결정 B(2026-12-07)로 후보에 넣은 한강공원을 골랐어도 같은 규칙으로 앞 장소에서 가장 가까운 지점을 다시 잡는다
          // (후보는 1번 장소에서 가장 가까운 지점이라 3번 칸이면 앞 장소와 어긋날 수 있다)
          final pickedHan = HanRiverParks.isHanRiver(place.name, id: place.id);
          if (hanOk && slot == '활동' && hanCheckedAt != i && prev != null && (pickedHan || HanRiverParks.shouldReplace(place))) {
            hanCheckedAt = i;
            final han = await hanRiverFrom(
              prev,
              maxWalk: maxWalk,
              mode: data.transportMode,
              rangeMinutes: data.reachRange.minutes,
              meeting: meetingAt,
              visitAt: visitOf(slot),
              stayMinutes: stayOf(slot),
              // 다른 동네 가게까지 이미 탈것으로 갔으면 더 타지 않는다 (한 코스에 한 번)
              allowRide: hanRide == null && !data.ridesToStart,
            );
            if (han != null) {
              usedInCourse
                ..remove(_placeKey(place))
                ..add(_placeKey(han.place));
              // AI가 쓴 이유는 바뀐 장소와 맞지 않으므로 지운다 (뒤에서 AI가 다시 쓴다. 같은 한강공원이면 그대로)
              chosen[i] = (slot, han.place, place.id == han.place.id ? reason : '');
              if (han.ride) {
                hanRide = han.place;
                i++;
              }
              // 걸어서 가면 아래에서 같은 구간(이미 잰 값)으로 다시 본다
              continue;
            }
          }
          final minutes = await hop(prev, _normalizeCoordinate(place.x, place.y));
          if (minutes <= maxWalk) {
            i++;
            continue;
          }

          // 폐업·평점을 이미 확인한 후보(shortlist)를 먼저, 그다음 나머지 (좋은 순 그대로, M6)
          // 확인 안 한 후보는 영업시간 등을 조회해서 통과한 곳만 쓴다 (M1)
          // 2026-12-08 (혼자 코스 시험 S04): 체인을 피하는 칸은 앞 장소 둘레에서 다시 찾아도 체인 아닌 곳이 없을 때만 체인 ([pickWithinWalk]).
          // 직접 적은 음식은 그 음식의 체인을 쓸 수 있어서([typedFoodUsesChain]) 그런 식사 칸은 예전대로 둔다.
          bool free(KakaoPlace p) => !usedInCourse.contains(_placeKey(p));
          final found = foundBySlot[slot];
          final hit = await pickWithinWalk(
            prev,
            [
              ...?found?.shortlist.map((c) => c.place).where(free),
              ...?found?.all.where(free),
            ],
            maxWalk,
            avoidChain: avoidsChains(slot, data.cafeKind) &&
                !(slot == '식사' && _cuisines(data).any((f) => !FoodCatalog.isKnown(f))),
            accept: found == null
                ? null
                : _acceptFrom(found, data, visitOf(slot), stayMinutes: stayOf(slot), slot: slot),
            around: prev == null
                ? null
                : () async {
                    final near = await collect(
                      slot,
                      center: SelectedLocation(
                        displayName: previous.name,
                        address: previous.roadAddressName.isNotEmpty ? previous.roadAddressName : previous.addressName,
                        x: prev.$1,
                        y: prev.$2,
                      ),
                      radius: maxHop,
                      fromLabel: '앞 장소에서',
                    );
                    return (
                      places: near.all.where(free).toList(),
                      accept: _acceptFrom(near, data, visitOf(slot), stayMinutes: stayOf(slot), slot: slot),
                    );
                  },
          );

          usedInCourse.remove(_placeKey(place));
          if (hit == null) {
            debugPrint('$slot: 앞 장소(${previous.name})에서 걸어서 $maxWalk분 안인 곳이 없어 뺌 (${place.name} $minutes분)');
            chosen.removeAt(i);
            continue;
          }
          final (best, bestMinutes) = hit;
          debugPrint('실제 도보 $minutes분이라 ${place.name} → ${best.name}($bestMinutes분)으로 바꿈');
          usedInCourse.add(_placeKey(best));
          // AI가 쓴 추천 이유는 바뀐 장소와 맞지 않으므로 지운다.
          chosen[i] = (slot, best, '');
          // 바꾼 활동이 공원·광장이면 한강공원 규칙을 본다 (처음 장소가 공원이 아니어서 아직 안 봤을 때)
          if (hanOk && slot == '활동' && hanCheckedAt != i && HanRiverParks.shouldReplace(best)) continue;
          i++;
        }
      }

      // ── 탈것: 마지막 칸을 먼 곳 후보와 견준다 (④에서 걸어서 잇는 구간을 다 맞춘 뒤) ──
      // 한강공원으로 타고 가는 구간이 이미 있으면 보지 않는다 (탈것은 코스에서 한 번)
      if (farSearch != null && rideSlot != null && hanRide == null) {
        var fars = const <_Found>[];
        try {
          fars = await farSearch;
        } catch (e) {
          debugPrint('먼 곳 후보 찾기 실패: $e');
        }
        final usedFar = await _useFarIfBetter(
          data,
          rideSlot,
          fars,
          chosen,
          usedInCourse,
          ranks: ranksFor[rideSlot] ?? const {},
          nearFound: foundFor[rideSlot],
          stayMinutes: stayOf(rideSlot),
          visitAt: visitOf(rideSlot),
          walkLimit: maxWalk,
        );
        // 먼 곳으로 바꾼 활동이 공원·광장이면 한강공원 규칙을 본다 (2026-12-05: 근처 활동이 공원이 아니어서 ④에서 안 봤을 때)
        final k = chosen.indexWhere((c) => c.$1 == rideSlot);
        if (hanOk && usedFar && rideSlot == '활동' && k > 0 && HanRiverParks.shouldReplace(chosen[k].$2)) {
          final previous = chosen[k - 1].$2;
          final from = _normalizeCoordinate(previous.x, previous.y);
          final han = from == null
              ? null
              : await hanRiverFrom(
                  from,
                  maxWalk: maxWalk,
                  mode: data.transportMode,
                  rangeMinutes: data.reachRange.minutes,
                  meeting: meetingAt,
                  visitAt: visitOf(rideSlot),
                  stayMinutes: stayOf(rideSlot),
                  allowRide: true,
                );
          if (han != null) {
            usedInCourse
              ..remove(_placeKey(chosen[k].$2))
              ..add(_placeKey(han.place));
            chosen[k] = (rideSlot, han.place, '');
          }
        }
      }

      if (chosen.isEmpty) {
        // L2: 검색이 실패해서 하나도 못 찾았으면 '결과 없음'이 아니라 연결 문제로 알린다
        if (failedSlots.isNotEmpty) throw const CourseSearchException();
        return null;
      }

      // 보여 준 곳 기록 (같은 흐름의 '다시 추천'에서 안 본 곳을 먼저, H1). 고르다가 바뀐 곳은 기록하지 않는다.
      _shownPlaceKeys.addAll(chosen.map((c) => _placeKey(c.$2)));

      // 계획한 칸(사용자가 고른 칸 또는 AI가 정한 칸) 중 빠진 칸은 조용히 빠지지 않게 알려 준다.
      // (걸어서 갈 만한 곳이 없거나 그 시간에 다 닫은 경우. 장소 사이 도보 기준은 넘기지 않는다)
      // 그 칸의 검색이 실패한 적이 있으면 '근처에 없음' 대신 연결 문제로 알린다 (L2)
      final missing = [for (final slot in order) if (!chosen.any((c) => c.$1 == slot)) slot];
      // 밤늦게 빠진 칸과 낮에 빠진 칸은 까닭이 달라서 따로 알린다 (2026-12-10 점검: 19시 활동·22시 40분 카페가
      // 함께 빠지면 첫 칸 시각만 보고 둘 다 '근처에 없다'고 했다)
      final kept = [for (final s in missing) if (!failedSlots.contains(s)) s];
      final late = [for (final s in kept) if (isLateHour(visitOf(s))) s];
      for (final missingNotice in [
        missingSlotsNotice(missing.where(failedSlots.contains).toList(), maxWalk, searchFailed: true),
        missingSlotsNotice([for (final s in kept) if (!late.contains(s)) s], maxWalk),
        missingSlotsNotice(late, maxWalk, lateAt: late.isEmpty ? null : visitOf(late.first)),
      ]) {
        if (missingNotice.isNotEmpty) {
          notice = notice.isEmpty ? missingNotice : '$notice\n$missingNotice';
        }
      }
      // (2026-11-25 사용 테스트 S3·S4·S6·S2) 바란 것과 다르게 들어간 곳은 조용히 넘기지 않고 알려 준다
      for (final extra in courseNotices(
        data,
        chosen: [for (final c in chosen) (c.$1, c.$2)],
        seen: seen,
        activityAt: order.contains('활동') ? visitOf('활동') : null,
        activityStay: order.contains('활동') ? stayOf('활동') : null,
        checkedInfo: (p) => _checkedInfo[_placeKey(p)] ?? '',
      )) {
        notice = notice.isEmpty ? extra : '$notice\n$extra';
      }
      // 2026-12-03 활동 세분화: '잠깐' 하위(셀프사진관 등)를 골랐으면 코스 근처에 있는 곳을 한 줄로 (덤)
      for (final extra in await _quickStopNotices(data, [for (final c in chosen) (c.$1, c.$2)])) {
        notice = notice.isEmpty ? extra : '$notice\n$extra';
      }

      // 장소가 다 정해진 뒤 칸 종류에 맞춰 시간을 나눈다. (중간 칸이 비어도 시간이 어긋나지 않게)
      var categories = [for (final c in chosen) categoryFor(c.$2, c.$1)];
      var times = timeSlotsFor(data, categories, lead: leadFor(chosen.isEmpty ? null : chosen.first.$2));

      // (2026-11-25 사용 테스트 S29) 빠진 칸이 있어 시간이 다시 나뉘면, 바뀐 시간에도 영업하는지 다시 확인한다.
      // (식사가 빠져 카페가 12:10 → 11:00으로 당겨졌는데, 12시에 여는 카페를 그대로 넣었다)
      // 닫았으면 그 칸 후보 중 그 시간에 여는 곳(앞뒤 장소에서 걸어갈 수 있는 곳)으로 바꾸고, 없으면 그대로 두고 알린다.
      if (missing.isNotEmpty) {
        final shifted = await _reopenAfterShift(
          data,
          chosen,
          times,
          planned: (slot) => (visitOf(slot), stayOf(slot)),
          foundFor: foundFor,
          used: usedInCourse,
          origin: _normalizeCoordinate(location.x, location.y),
          maxHop: maxHop,
        );
        if (shifted.notice.isNotEmpty) notice = notice.isEmpty ? shifted.notice : '$notice\n${shifted.notice}';
        if (shifted.changed) {
          categories = [for (final c in chosen) categoryFor(c.$2, c.$1)];
          times = timeSlotsFor(data, categories, lead: leadFor(chosen.isEmpty ? null : chosen.first.$2));
        }
      }

      // 다른 동네 가게(1번)까지 탈것으로 가면, 나머지 칸은 그 가게 근처에서 걸어서 갈 곳으로 골랐다고 알린다 (2026-12-09)
      if (start != null && chosen.length > 1 && leadFor(chosen.first.$2) > 0) {
        final line = awayStartNotice(data, start.name, [for (final c in chosen.skip(1)) c.$1]);
        notice = notice.isEmpty ? line : '$notice\n$line';
      }

      // 탈것 구간이 있으면 그 장소는 타고 가는 시간만큼 늦게 시작한다 (결과 화면에서 고쳐도 같은 규칙, [RideLegs])
      times = RideLegs.withRides(
        mode: data.transportMode,
        walkLimit: maxWalk,
        coords: [for (final c in chosen) _normalizeCoordinate(c.$2.x, c.$2.y)],
        times: times,
        date: data.date,
        startRide: chosen.isNotEmpty && RideLegs.startIsRide(data, _normalizeCoordinate(chosen.first.$2.x, chosen.first.$2.y)),
      );

      // 2026-12-07 코스 규칙 다듬기 (바뀐 설문 반영 확인 S6): 활동 칸 장소가 바란 활동과 다른데(근처에 없어 같은 대분류로,
      // 그 시간에 닫아서 다른 활동으로) AI 이유가 바란 활동을 말하면 쓰지 않는다. 안내는 "근처에 미디어아트 전시가 없어서
      // … 전시장으로 골랐어요"인데 이유는 "감각적인 미디어아트를 즐길 수 있는 전시 공간"이었다.
      // 비운 이유는 아래 [_withReasons]에서 AI가 그 낱말을 피해 다시 쓰고, 그래도 말하면 이유 상자를 숨긴다.
      final unmet = <int, List<String>>{};
      for (var i = 0; i < chosen.length; i++) {
        if (chosen[i].$1 != '활동') continue;
        final words = unmetActivityWords(data.activities, chosen[i].$2);
        if (words.isEmpty) continue;
        unmet[i] = words;
        if (mentionsAny(chosen[i].$3, words)) {
          debugPrint('활동 ${chosen[i].$2.name}: AI 이유 "${chosen[i].$3}"가 이곳에 없는 활동을 말해서 다시 씀');
          chosen[i] = (chosen[i].$1, chosen[i].$2, '');
        }
      }
      // 소개도 같다 (S6 소개 "…미디어아트를 즐기는 데이트")
      if (mentionsAny(summary, [for (final words in unmet.values) ...words])) summary = '';

      // 2026-12-07 (바뀐 설문 반영 확인 S1·S3·S5): AI가 쓴 코스 소개는 AI가 고른 곳을 보고 쓴 것이다.
      // 코드가 대신 고르거나 바꾼 곳(이유가 빈 곳)이 있으면 소개가 실제 코스와 다를 수 있어 쓰지 않는다
      // (예: 1번만 AI가 고르고 2·3번 고르기가 실패해 "향수 만들기 데이트" 소개가 반지 공방 코스에 남았다).
      if (chosen.any((c) => c.$3.isEmpty)) summary = '';

      // 화장실 얘기를 한 이유는 쓰지 않는다 ([notInReasons]). 아래 [_withReasons]에서 AI가 다시 쓴다.
      // AI가 고른 곳은 그대로라 소개는 남긴다 (그래서 위 소개 판단 뒤에 비운다)
      for (var i = 0; i < chosen.length; i++) {
        if (mentionsAny(chosen[i].$3, notInReasons)) {
          debugPrint('${chosen[i].$2.name}: AI 이유 "${chosen[i].$3}"가 화장실 얘기라 다시 씀');
          chosen[i] = (chosen[i].$1, chosen[i].$2, '');
        }
      }

      var stops = <CourseStop>[];
      final details = <PlaceDetail>[];
      final infos = <GooglePlace?>[];
      // 홈 '이번 주 근처 행사'에서 고른 행사 (1번 장소). 가게가 아니라 Google에서 찾지 않고 포스터를 쓴다.
      final event = start != null && (data.startPlace?.isEvent ?? false) ? data.startPlace : null;
      for (var i = 0; i < chosen.length; i++) {
        final kind = stopKinds[categories[i]]!;
        // 코드가 대신 고른 곳은 아직 조회 안 했을 수 있다 (메모리에 있으면 바로 돌려준다).
        final isEventStop = event != null && i == 0 && identical(chosen[i].$2, start);
        final info = isEventStop ? null : await _placeInfo.lookup(chosen[i].$2);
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
        if (isEventStop && event.imageUrl.isNotEmpty) {
          stops[stops.length - 1] = stops.last.withPhoto(event.imageUrl);
        }
      }

      // 코드가 대신 고른 곳(AI 실패, 실제 걷는 시간으로 교체, 먼 곳)에도 AI가 이유를 쓴다.
      // 먼 곳은 탈것으로 간다고 알려서 걸어서 간다고 쓰지 않게 한다 (2026-12-05)
      stops = await _withReasons(
        data,
        stops,
        infos,
        byRide: rideStops(data.transportMode, maxWalk, stops),
        notAbout: unmet,
      );

      final aiGenerated = plan != null || aiPicked > 0;

      return RecommendedCourse(
        // 코스 이름은 들어간 장소의 느낌으로 코드가 만든다. (AI가 실패해도 같은 형식, docs/specs/course_rules.md)
        headerTitle: CourseTitle.ofCourse(data, stops),
        estimatedDuration: '${data.durationHours}시간',
        stops: stops,
        detailStopIndex: 0,
        detail: details.first,
        summary: summary,
        aiGenerated: aiGenerated,
        notice: notice,
        skippedPlaces: _skippedNames.toList(),
      );
    } catch (e) {
      // 2026-11-24 버그 점검 L5: 예외는 null(결과 없음)로 바꾸지 않고 던진다. 화면이 '연결 문제'로 안내하고 다시 시도하게 한다.
      debugPrint('Course API 오류: $e');
      rethrow;
    }
  }

  /// 탈것 구간으로 갈 칸: 탈것을 골랐고 2곳 이상이면 마지막 칸 (탈것은 코스에서 한 번, 마지막 장소로 가는 구간만).
  /// 걷기만이거나 1곳이면 null
  /// 다른 동네 가게까지 이미 탈것으로 가면([CourseFlowData.ridesToStart]) null (탈것은 한 코스에 한 번)
  static String? rideSlotFor(CourseFlowData data, List<String> order) =>
      data.transportMode.usesRide && !data.ridesToStart && order.length >= 2 ? order.last : null;

  /// 다른 동네 가게까지 탈것으로 가는 코스의 안내 (2026-12-09 시안 '④ 추천 코스' 'AI가 이렇게 짠 이유').
  /// 예: "마시또마라농어카오위까지는 대중교통으로 가고, 카페·활동은 그 근처에서 걸어서 갈 곳으로 골랐어요"
  static String awayStartNotice(CourseFlowData data, String name, List<String> restSlots) {
    final by = switch (data.transportMode) {
      TransportMode.taxi => '택시로',
      TransportMode.car => '차로',
      _ => '대중교통으로',
    };
    final rest = restSlots.toSet().join('·');
    return '$name까지는 $by 가고, $rest${_topicOf(rest)} 그 근처에서 걸어서 갈 곳으로 골랐어요';
  }

  /// 받침이 있으면 '은', 없으면 '는'
  static String _topicOf(String word) {
    if (word.isEmpty) return '는';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '는';
    return (code - 0xAC00) % 28 == 0 ? '는' : '은';
  }

  /// 이동 방법에 맞춘 칸 순서: 자차면 술집을 맨 끝으로 (운전한 뒤에만 마신다). 1번으로 고정한 가게가 술집이면 그대로
  static List<String> orderForTransport(CourseFlowData data, List<String> order, {String? startSlot}) {
    if (data.transportMode != TransportMode.car || !order.contains('술집')) return order;
    if (order.last == '술집' || (startSlot == '술집' && order.first == '술집')) return order;
    return [...order.where((s) => s != '술집'), '술집'];
  }

  /// 한강공원 규칙 (2026-12-05): 탈것 코스에서 공원·산책을 바라는데([HanRiverParks.wantsParkWalk]) 1번 칸이 활동이고,
  /// 가장 가까운 한강공원이 만나는 곳에서 걸어서는 멀지만(어림) '어디까지' 안이면 활동을 2번으로 옮긴다.
  /// 만나는 곳 → 1번은 늘 걸어가서, 1번에 두면 한강공원을 넣을 수 없다 (1번에서 한강공원으로 타고 간다).
  /// 코스 구성 순서를 사용자가 직접 골랐으면(누른 순서대로 짠다) 옮기지 않는다. 시작 가게가 있거나, 옮기면 식사가
  /// 점심·저녁 시간에서 밀려나거나, 자차인데 술집이 1번이 되면 옮기지 않는다.
  static List<String> hanRiverOrder(
    CourseFlowData data,
    List<String> order,
    (double, double)? meeting, {
    String? startSlot,
  }) {
    if (!data.transportMode.usesRide || data.courseSlots.isNotEmpty || startSlot != null) return order;
    if (order.length < 2 || order.first != '활동' || meeting == null) return order;
    if (!HanRiverParks.wantsParkWalk(data.activities)) return order;
    // 비·눈·미세먼지 등으로 활동을 실내에서 찾는 날은 한강공원에 가려고 순서를 바꾸지 않는다 (2026-12-07 날씨)
    if (indoorOnly(data)) return order;
    final near = HanRiverParks.nearest(meeting);
    if (near == null || walkMinutesFor(near.meters) <= data.walkLimit) return order;
    final date = data.date ?? Kst.now();
    final at = DateTime(date.year, date.month, date.day, data.startTime.hour, data.startTime.minute);
    if (HanRiverParks.withinReach(data.transportMode, data.reachRange.minutes, meeting, at).isEmpty) return order;
    final swapped = [order[1], '활동', ...order.skip(2)];
    if (data.transportMode == TransportMode.car && swapped.first == '술집') return order;
    if (mealFits(data, order) && !mealFits(data, swapped)) return order;
    debugPrint('한강공원: 만나는 곳에서 걸어서는 멀어서 활동을 2번으로 (${swapped.join(' → ')})');
    return swapped;
  }

  /// 한강공원 규칙 (2026-12-05 사용자 결정, docs/specs/course_rules.md 한강공원): 공원·광장 같은 활동 장소 대신 갈 한강공원.
  /// [from]: 앞 장소 (1번이면 만나는 곳).
  /// 1. 걸어서: [from]에서 가장 가까운 한강공원 지점이 실제 길로 [maxWalk]분 안이면 그 지점 (장소 사이 걷는 기준 그대로)
  /// 2. 탈것: 탈것 코스이고 [allowRide]면, 만나는 곳([meeting])에서 '어디까지'([rangeMinutes]분, 어림) 안인 한강공원 중
  ///    [from]에서 가장 가까운 지점. 걸어서 갈 거리가 아니고, 타고 간 뒤 그 칸([stayMinutes])에
  ///    [RideLegs.minStayAfterRide]분은 남아야 한다 (먼 곳 후보와 같은 기준). [visitAt]: 그 칸에 도착하는 시각 (차 막히는 시간대)
  /// 없으면 null. ride가 true면 앞 장소에서 탈것으로 가는 곳이다 (탈것은 코스에서 한 번, 부르는 쪽이 지킨다).
  Future<({KakaoPlace place, bool ride})?> hanRiverFrom(
    (double, double) from, {
    required int maxWalk,
    TransportMode mode = TransportMode.walk,
    int rangeMinutes = 0,
    (double, double)? meeting,
    DateTime? visitAt,
    int stayMinutes = 0,
    bool allowRide = false,
  }) async {
    final near = HanRiverParks.nearest(from);
    if (near != null && HanRiverParks.maybeWalkable(near, maxWalk)) {
      final minutes = await _walkOrEstimate(from, near.at);
      if (minutes <= maxWalk) {
        debugPrint('한강공원: ${near.park.name}까지 걸어서 $minutes분');
        return (place: HanRiverParks.placeOf(near), ride: false);
      }
    }
    if (!allowRide || !mode.usesRide || meeting == null || visitAt == null) return null;
    final parks = HanRiverParks.withinReach(mode, rangeMinutes, meeting, visitAt);
    final spot = HanRiverParks.nearest(from, parks: parks);
    if (spot == null || !RideLegs.isRide(mode, maxWalk, from, spot.at)) return null;
    final gap = RideLegs.gapMinutes(mode, spot.meters / 1000, visitAt);
    if (stayMinutes - gap < RideLegs.minStayAfterRide) {
      debugPrint('한강공원(${spot.park.name})은 타고 가면 ${stayMinutes - gap}분만 남아서 넣지 않음');
      return null;
    }
    // '어디까지'는 만나는 곳에서 잰 것이라, 실제로 타는 앞 장소에서 다시 본다 (2026-12-07, [rideWithinRange])
    if (await rideWithinRange(mode, rangeMinutes, from, spot.at, visitAt) == null) {
      debugPrint('한강공원(${spot.park.name})은 앞 장소에서 ${mode.label}로 $rangeMinutes분 안이 아니라서 넣지 않음');
      return null;
    }
    debugPrint('한강공원: ${spot.park.name}까지 ${mode.label}로 (${(spot.meters / 1000).toStringAsFixed(1)}km)');
    return (place: HanRiverParks.placeOf(spot), ride: true);
  }

  /// 결정 B (2026-12-07): 활동 후보로 넣을 한강공원. [center]에서 가장 가까운 한강공원 지점까지 걸어서(직선 어림,
  /// [walkMinutesFor]) [maxWalk]분 안이면 그 지점을 자리로 한 공원 ([HanRiverParks.placeOf]), 없으면 null. API를 부르지 않는다.
  static KakaoPlace? hanRiverCandidate(SelectedLocation center, {required int maxWalk}) {
    final from = _normalizeCoordinate(center.x, center.y);
    final spot = from == null ? null : HanRiverParks.nearest(from);
    if (spot == null || walkMinutesFor(spot.meters) > maxWalk) return null;
    return HanRiverParks.placeOf(spot);
  }

  /// 한강공원의 확인한 정보 한 줄 (모임 코스 후보 칸에 쓴다): Google 정보 요약, 없으면 빈 문자열
  Future<String> hanRiverInfo(KakaoPlace place) async {
    final info = await _placeInfo.lookup(place);
    if (info == null) return '';
    final line = PlaceInfoService.summaryFor(info);
    _checkedInfo.putIfAbsent(_placeKey(place), () => line);
    return line;
  }

  /// 탈것을 고른 코스의 마지막 칸 후보를 '어디까지' 동네([RideLegs.farAreas])에서 찾는다 (동네마다 3곳만 확인).
  /// 탈것으로 가는 만큼 늦게 도착하므로 영업시간은 그 시각·남는 시간으로 본다.
  /// '어디까지'는 만나는 곳 화면에서 잰 것을 다시 쓴다 ([ReachService.reach]가 1시간 기억한다).
  Future<List<_Found>> _farCandidates(
    String slot,
    AiCoursePlan? plan,
    CourseFlowData data,
    SelectedLocation meeting, {
    required DateTime visitAt,
    required int stayMinutes,
    required Set<String> seen,
    required String Function() newId,
    required Map<String, _Rank> ranks,
  }) async {
    final date = data.date ?? Kst.now();
    final at = DateTime(date.year, date.month, date.day, data.startTime.hour, data.startTime.minute);
    final reach = await _reach.reach(
      x: meeting.x,
      y: meeting.y,
      mode: data.transportMode,
      at: at,
      avoidLongWalk: data.avoidLongWalk,
    );
    final areas = RideLegs.farAreas(reach, data.reachRange, walkLimit: data.walkLimit);
    if (areas.isEmpty) return const [];
    debugPrint('먼 곳 후보 동네 ($slot): ${areas.map((a) => '${a.area.name} ${a.minutes}분').join(', ')}');
    return Future.wait([
      for (final a in areas)
        () {
          final gap = RideLegs.gapMinutes(data.transportMode, a.km, visitAt);
          return _slotCandidates(
            slot,
            plan,
            data,
            center: SelectedLocation(displayName: a.area.name, address: '', x: a.area.lng, y: a.area.lat),
            radius: RideLegs.farAreaRadius,
            visitAt: visitAt.add(Duration(minutes: gap)),
            stayMinutes: math.max(30, stayMinutes - gap),
            used: const {},
            fromLabel: '${a.area.name}에서',
            newId: newId,
            seen: seen,
            checkCount: 3,
            shortlistSize: 3,
            choiceSearches: 2,
            ranks: ranks,
          );
        }(),
    ]);
  }

  /// 마지막 칸([slot])을 먼 곳 후보([fars])와 견줘서, 확실히 나으면 바꾼다 (칸이 빠졌으면 채운다). 바꿨으면 true.
  /// 견주는 기준은 [_slotCandidates]의 순서([ranks])에서 타고 갈 까닭이 되는 것만([_Rank.rideTier]):
  /// 등급(체인·고른 음식·피할 것·자리 조건 등)이 나은 곳, 같으면 점수가 [TransportRules.farMustBeatNearBy](15%) 넘게 높은 곳.
  /// 근처 장소의 순서 값을 모르면 바꾸지 않는다.
  /// - 2026-12-08 (혼자 코스 시험 S09, 여의도·아이와 함께): 아이와 함께면 카페 칸은 근처에 카페가 있는 한 점수만 높다고
  ///   타고 가지 않는다. 등급(자리 조건·피할 것·못 먹는 것 등)이 나을 때만 간다. 아이와 쉬어 가는 칸이라
  ///   더 이름난 카페 하나 때문에 23분을 타고 갈 까닭이 약하다. (어른끼리면 이름난 카페는 일부러 찾아가기도 해서 그대로)
  /// - 견주는 상대는 코스에 든 근처 장소만이 아니라, 앞 장소에서 걸어서 갈 수 있는 이 칸 근처 후보([nearFound]) 중 가장 나은 곳이다
  ///   (2026-12-07 기기 확인: AI가 고른 근처 문구점(0.54)과만 견줘서, 더 나은 근처 후보(0.84)가 있는데도 타고 가는 서점(0.74)을 골랐다)
  /// - 탈것으로 간 뒤 [RideLegs.minStayAfterRide]분은 머물 수 있어야 한다.
  /// - 앞 장소에서 그곳까지 탈것 구간이 고른 '어디까지' 안이어야 한다 ([rideWithinRange], 좋은 순으로 [farRideChecks]곳까지 잰다).
  Future<bool> _useFarIfBetter(
    CourseFlowData data,
    String slot,
    List<_Found> fars,
    List<(String, KakaoPlace, String)> chosen,
    Set<String> usedInCourse, {
    required Map<String, _Rank> ranks,
    required int stayMinutes,
    required DateTime visitAt,
    required int walkLimit,
    _Found? nearFound,
  }) async {
    final nearIndex = chosen.indexWhere((c) => c.$1 == slot);
    // 탈것은 앞 장소에서 마지막 장소로 가는 구간만 (만나는 곳 → 1번은 늘 걷는다)
    final KakaoPlace? previous;
    if (nearIndex > 0) {
      previous = chosen[nearIndex - 1].$2;
    } else if (nearIndex < 0 && chosen.isNotEmpty) {
      previous = chosen.last.$2;
    } else {
      previous = null;
    }
    if (previous == null) return false;
    final from = _normalizeCoordinate(previous.x, previous.y);
    if (from == null) return false;

    // 좋은 순: 타고 갈 까닭이 되는 등급 → 전체 등급 → 점수
    bool better(_Rank a, _Rank b) =>
        a.rideTier < b.rideTier ||
        (a.rideTier == b.rideTier && (a.tier < b.tier || (a.tier == b.tier && a.score > b.score)));

    // 먼 곳 후보: 앞 장소에서 걸어갈 수 없는 곳만, 좋은 순
    final farList = <(KakaoPlace, _Rank)>[];
    final farKeys = <String>{};
    for (final found in fars) {
      for (final p in found.all.take(found.checked)) {
        final key = _placeKey(p);
        if (usedInCourse.contains(key) || !farKeys.add(key)) continue;
        // 앞 장소에서 걸어갈 수 있는 곳은 먼 곳이 아니다 (근처 후보로 이미 견줬다)
        if (!RideLegs.isRide(data.transportMode, walkLimit, from, _normalizeCoordinate(p.x, p.y))) continue;
        final r = ranks[key];
        if (r == null) continue;
        farList.add((p, r));
      }
    }
    if (farList.isEmpty) return false;
    farList.sort((a, b) => better(a.$2, b.$2) ? -1 : (better(b.$2, a.$2) ? 1 : 0));

    // 견줄 근처: 코스에 든 근처 장소 + 앞 장소에서 걸어갈 수 있는 이 칸 근처 후보 중 가장 나은 곳
    final near = nearIndex >= 0 ? chosen[nearIndex].$2 : null;
    // 2026-12-07 규칙 다시 짜기: 중요한 것으로 '접근성'을 골랐으면 근처에 이 칸 장소가 있는 한 타고 가지 않는다
    // (먼 곳은 근처에 그 칸 장소가 없을 때 채우기만 한다)
    if (near != null && data.priorities.contains('접근성')) {
      debugPrint('$slot: 접근성을 골라서 근처(${near.name}) 그대로 (먼 곳으로 타고 가지 않음)');
      return false;
    }
    KakaoPlace? bestNear;
    _Rank? bestNearRank;
    if (near != null) {
      bestNearRank = ranks[_placeKey(near)];
      if (bestNearRank == null) return false;
      bestNear = near;
    }
    if (nearFound != null) {
      for (final p in nearFound.all.take(nearFound.checked)) {
        final key = _placeKey(p);
        if (farKeys.contains(key)) continue;
        if (key != (near == null ? null : _placeKey(near)) && usedInCourse.contains(key)) continue;
        final to = _normalizeCoordinate(p.x, p.y);
        if (to == null || RideLegs.isRide(data.transportMode, walkLimit, from, to)) continue;
        final r = ranks[key];
        if (r == null) continue;
        if (bestNearRank == null || better(r, bestNearRank)) {
          bestNear = p;
          bestNearRank = r;
        }
      }
    }

    // 근처보다 확실히 나은 먼 곳만 남긴다
    if (bestNearRank != null) {
      final nearRank = bestNearRank;
      bool worth(_Rank far) =>
          far.rideTier < nearRank.rideTier ||
          (far.rideTier == nearRank.rideTier &&
              !(slot == '카페' && withKids(data)) &&
              TransportRules.farIsWorthIt(far.score, nearRank.score));
      final top = farList.first;
      farList.removeWhere((f) => !worth(f.$2));
      if (farList.isEmpty) {
        debugPrint('$slot: 먼 곳 ${top.$1.name}(${top.$2.score.toStringAsFixed(2)})이 근처 ${bestNear?.name}'
            '(${nearRank.score.toStringAsFixed(2)})보다 확실히 낫지 않아서 근처 그대로');
        return false;
      }
    }

    final firstStop = chosen.isEmpty ? null : _normalizeCoordinate(chosen.first.$2.x, chosen.first.$2.y);
    var measured = 0;
    for (final (far, _) in farList) {
      final to = _normalizeCoordinate(far.x, far.y);
      if (to == null) continue;
      final gap = RideLegs.gapMinutes(data.transportMode, RideLegs.metersBetween(from, to) / 1000, visitAt);
      if (stayMinutes - gap < RideLegs.minStayAfterRide) {
        debugPrint('먼 곳 후보(${far.name})는 타고 가면 $slot 칸에 ${stayMinutes - gap}분만 남아서 쓰지 않음');
        continue;
      }
      if (measured >= farRideChecks) return false;
      measured++;
      final minutes = await rideWithinRange(
        data.transportMode,
        data.reachRange.minutes,
        from,
        to,
        visitAt,
        carNear: data.transportMode == TransportMode.car ? firstStop : null,
      );
      if (minutes == null) {
        debugPrint('먼 곳 후보(${far.name})는 ${previous.name}에서 ${data.transportMode.label}로 '
            '${data.reachRange.label}이 아니라서 쓰지 않음');
        continue;
      }
      debugPrint('$slot: 근처(${bestNear?.name ?? '없음'})보다 먼 곳 ${far.name}이 나아서 '
          '${data.transportMode.label}로 이어 감 ($minutes분)');
      if (near != null) {
        usedInCourse.remove(_placeKey(near));
        // AI가 쓴 이유는 바뀐 장소와 맞지 않으므로 지운다 (뒤에서 AI가 다시 쓴다)
        chosen[nearIndex] = (slot, far, '');
      } else {
        chosen.add((slot, far, ''));
      }
      usedInCourse.add(_placeKey(far));
      return true;
    }
    return false;
  }

  /// 모임 후보 한 코스 (docs/specs/group_recommend.md 4-3).
  /// [plan]의 칸 순서·검색어로 후보를 찾고 (영업시간·폐업·평점·피할 것은 [_slotCandidates]가 거른다),
  /// 칸마다 차례로 AI를 부른다: 1번은 만나는 곳 근처에서, 2번은 1번 근처에서, 3번은 2번 근처에서.
  /// AI는 앞 장소에서 몇 분 걸리는지 보고 고른다. AI가 못 고르면 좋은 순 첫 곳.
  /// [note]: 모임 정리와 이 코스의 기준 (AI에게 그대로 전한다)
  /// [used]: 고르지 않을 장소 key ('다 별로예요'로 빠진 곳)
  /// [maxWalkMinutes]: 방장이 정한 장소 사이 최대 도보 시간
  /// [popular]: '요즘 인기' 코스(C). 후보를 리뷰 수·최근 블로그 글 위주로 모으고 인기 기준을 넘는 곳만 AI에게 보여 준다.
  Future<GroupCourseBuild?> buildGroupCourse({
    required CourseFlowData data,
    required AiCoursePlan plan,
    required String note,
    required int maxWalkMinutes,
    Set<String> used = const {},
    bool popular = false,
  }) async {
    final location = data.meetingLocation;
    if (location == null || plan.slots.isEmpty) return null;

    try {
      final maxHop = hopMetersFor(maxWalkMinutes);
      final order = plan.slots;
      final times = timeSlotsFor(data, order);
      final usedHere = {...used};
      var nextId = 1;
      String newId() => 'p${nextId++}';
      var aiPicked = 0;
      var title = '';
      var summary = '';
      final stops = <GroupBuiltStop>[];
      final foundBySlot = <String, _Found>{};
      // 후보의 순서 값 (1번을 가까운 곳으로 바꿀 때 등급이 나빠지지 않게, [_keepFirstClose])
      final ranksHere = <String, Map<String, _Rank>>{};
      // 칸에 도착하는 시각 (계획한 순서 기준)
      DateTime visitOf(String slot) => _visitTime(data, times[math.max(0, order.indexOf(slot))]);
      // 칸에 머무는 시간 (S5)
      int stayOf(String slot) => stayMinutesOf(times[math.max(0, order.indexOf(slot))]);

      // 모임 후보는 혼자 코스의 '보여 준 곳' 기록을 보지 않는다 (seen 없음, 2026-11-24 버그 점검 H1)
      Future<_Found> find(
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
            stayMinutes: stayMinutesOf(time),
            used: usedHere,
            fromLabel: from,
            newId: newId,
            queries: queries,
            popular: popular,
            ranks: ranksHere.putIfAbsent(slot, () => {}),
          );

      // AI가 고른 곳(후보에 있고, 아직 안 쓴 곳, 범위 안)이 아니면 좋은 순 첫 곳, 없으면 가까운 곳.
      // 확인 안 한 후보는 영업시간 등을 조회해서 통과한 곳만 쓴다 (M1)
      Future<void> settle(String slot, AiCoursePick? pick, (double, double)? near, int maxMeters) async {
        final found = foundBySlot[slot]!;
        double from(KakaoPlace p) {
          final c = _normalizeCoordinate(p.x, p.y);
          return near == null || c == null ? 0 : _meters(near, c);
        }

        String infoOf(KakaoPlace p) =>
            found.shortlist.where((c) => _placeKey(c.place) == _placeKey(p)).map((c) => c.info).firstOrNull ?? '';

        final choice = pick?.picks[slot];
        if (choice != null) {
          // AI가 id 대신 가게 이름으로 답해도 맞춰 본다 (2026-11-25 사용 테스트 G1: 이름으로 온 답이 버려지고
          // 코드가 다른 곳을 넣어서, 제목·소개는 AI가 고른 곳 기준인데 실제 코스는 달랐다)
          final match = matchPick(found.shortlist, choice.$1)?.place;
          if (match != null && !usedHere.contains(_placeKey(match)) && from(match) <= maxMeters) {
            aiPicked++;
            usedHere.add(_placeKey(match));
            // 화장실 얘기를 한 이유는 쓰지 않는다 ([notInReasons], 2026-12-07. 모임은 다시 쓰지 않고 이유 상자를 숨긴다)
            final reason = mentionsAny(choice.$2, notInReasons) ? '' : choice.$2;
            stops.add(GroupBuiltStop(slot: slot, place: match, reason: reason, verified: infoOf(match)));
            return;
          }
        }
        final rest = found.all.where((p) => !usedHere.contains(_placeKey(p))).toList();
        final best = await _firstAccepted(
          [
            ...rest.where((p) => from(p) <= maxMeters),
            ...(List.of(rest)..sort((a, b) => from(a).compareTo(from(b)))),
          ],
          found,
          data,
          visitOf(slot),
          stayMinutes: stayOf(slot),
          slot: slot,
        );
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
        final more = await find(first, location, r, times.first, '만나는 곳에서');
        // 반경을 넓혀도 앞 반경에서 통과한 후보는 버리지 않는다 (혼자 코스와 같은 방법, M3)
        final before = foundBySlot[first];
        foundBySlot[first] = before == null ? more : _mergeFound(before, more);
        if (foundBySlot[first]!.shortlist.length >= 3) break;
      }
      if (_noneLeft(foundBySlot[first]!, usedHere)) {
        final again = await find(first, location, 2000, times.first, '만나는 곳에서',
            queries: _defaultQueries(first, data, at: visitOf(first)));
        foundBySlot[first] = _mergeFound(foundBySlot[first]!, again);
        radius = 2000;
      }
      final pick1 = foundBySlot[first]!.shortlist.isEmpty
          ? null
          : await _ai.pick(data, plan, {first: foundBySlot[first]!.shortlist}, note: note);
      title = pick1?.title ?? '';
      summary = pick1?.summary ?? '';
      await settle(first, pick1, _normalizeCoordinate(location.x, location.y), radius);
      if (stops.isEmpty) return null;

      // 1번이 만나는 곳에서 멀면 가까운 후보로 바꾼다 (13분 안 우선, 실제 도보 [maxWalkMinutes] 안)
      final closer = await _keepFirstClose(
        stops.first.place,
        foundBySlot[first]!.all,
        location,
        nearMeters: near,
        maxWalk: maxWalkMinutes,
        used: usedHere,
        accept: _acceptFrom(foundBySlot[first]!, data, visitOf(first), stayMinutes: stayOf(first), slot: first),
        avoidChains: avoidsChains(first, data.cafeKind),
        tierOf: (p) => ranksHere[first]?[_placeKey(p)]?.tier,
      );
      if (!identical(closer, stops.first.place)) {
        usedHere
          ..remove(_placeKey(stops.first.place))
          ..add(_placeKey(closer));
        stops[0] = GroupBuiltStop(slot: first, place: closer, reason: '', verified: '');
      }

      // ── 2·3번: 칸마다 차례로, 바로 앞 장소 근처 [maxWalkMinutes] 안에서 후보를 찾고 AI가 고른다 ──
      // (2026-11-24 피드백 반영: 2·3번을 1번 근처에서 한꺼번에 고르면 AI가 3번을 고를 때 2번 위치를 몰라
      //  2번 → 3번이 멀어지고, 코드가 나중에 바꾸면 AI가 쓴 이유가 사라졌다)
      final rest = order.skip(1).toList();
      if (rest.isNotEmpty) {
        for (var i = 0; i < rest.length; i++) {
          final slot = rest[i];
          final previous = stops.last;
          final p = _normalizeCoordinate(previous.place.x, previous.place.y);
          final center = SelectedLocation(
            displayName: previous.place.name,
            address: previous.place.roadAddressName.isNotEmpty
                ? previous.place.roadAddressName
                : previous.place.addressName,
            x: p?.$1 ?? location.x,
            y: p?.$2 ?? location.y,
          );
          final from = '앞 장소(${previous.slot})에서';
          foundBySlot[slot] = await find(slot, center, maxHop, times[i + 1], from);
          // 다 닫았으면 기본 검색어로 다시 찾는다. 도보 기준을 넘는 2km까지는 넓히지 않는다 (2026-11-13 변경)
          if (_noneLeft(foundBySlot[slot]!, usedHere)) {
            final again = await find(slot, center, maxHop, times[i + 1], from,
                queries: _defaultQueries(slot, data, at: visitOf(slot)));
            foundBySlot[slot] = _mergeFound(foundBySlot[slot]!, again);
          }
          final shortlist = foundBySlot[slot]!.shortlist;
          final pick = shortlist.isEmpty
              ? null
              : await _ai.pick(
                  data,
                  plan,
                  {slot: shortlist},
                  fixed: [
                    for (var k = 0; k < stops.length; k++) '${k + 1}. ${stops[k].slot} ${stops[k].place.name}',
                  ].join(' / '),
                  note: note,
                );
          // 제목·소개는 코스를 더 많이 본 뒤쪽 AI가 쓴 것으로
          if ((pick?.title ?? '').isNotEmpty) title = pick!.title;
          if ((pick?.summary ?? '').isNotEmpty) summary = pick!.summary;
          await settle(slot, pick, p, maxHop);
        }

        // ── 실제 길로 확인: 장소 사이 [maxWalkMinutes]를 칼같이 지킨다 (혼자 코스 ④와 같은 방법) ──
        // 넘으면 이 칸 후보 → 앞 장소 근처 새 후보 순으로 기준 안인 곳으로 바꾸고, 없으면 이 칸을 뺀다.
        var i = 1;
        while (i < stops.length) {
          final previous = stops[i - 1].place;
          final prev = _normalizeCoordinate(previous.x, previous.y);
          final current = stops[i];
          final minutes = await _walkOrEstimate(prev, _normalizeCoordinate(current.place.x, current.place.y));
          if (minutes <= maxWalkMinutes) {
            i++;
            continue;
          }

          bool free(KakaoPlace x) => !usedHere.contains(_placeKey(x));
          final found = foundBySlot[current.slot];
          var hit = await _firstWithinWalk(
            prev,
            [
              ...?found?.shortlist.map((c) => c.place).where(free),
              ...?found?.all.where(free),
            ],
            maxWalkMinutes,
            accept: found == null
                ? null
                : _acceptFrom(found, data, visitOf(current.slot),
                    stayMinutes: stayOf(current.slot), slot: current.slot),
          );
          if (hit == null && prev != null) {
            final around = await find(
              current.slot,
              SelectedLocation(
                displayName: previous.name,
                address: previous.roadAddressName.isNotEmpty ? previous.roadAddressName : previous.addressName,
                x: prev.$1,
                y: prev.$2,
              ),
              maxHop,
              times[math.min(i, times.length - 1)],
              '앞 장소에서',
            );
            hit = await _firstWithinWalk(
              prev,
              around.all.where(free),
              maxWalkMinutes,
              accept: _acceptFrom(around, data, visitOf(current.slot),
                  stayMinutes: stayOf(current.slot), slot: current.slot),
            );
          }

          usedHere.remove(_placeKey(current.place));
          if (hit == null) {
            debugPrint('모임 ${current.slot}: 앞 장소에서 걸어서 $maxWalkMinutes분 안인 곳이 없어 뺌 (${current.place.name} $minutes분)');
            stops.removeAt(i);
            continue;
          }
          usedHere.add(_placeKey(hit.$1));
          stops[i] = GroupBuiltStop(slot: current.slot, place: hit.$1, reason: '', verified: '');
          i++;
        }
      }

      return GroupCourseBuild(
        stops: stops,
        title: title,
        summary: summary,
        aiGenerated: aiPicked > 0,
        // 겹치는 칸을 바꿀 때 확인 없이 바로 쓰는 다른 후보: 카페는 앉을 자리를 확인한 곳만 (2026-12-05, [CafeSeating])
        alternatives: {
          for (final e in foundBySlot.entries)
            e.key: e.key == '카페' ? e.value.all.take(e.value.checked).toList() : e.value.all,
        },
        options: {for (final e in foundBySlot.entries) e.key: e.value.shortlist},
      );
    } catch (e) {
      debugPrint('모임 코스 만들기 실패: $e');
      return null;
    }
  }

  /// 모임 코스 1개 만들기용 칸 후보 (2026-12-03 최종 방식 ②, reports/모임 코스 짜기 최종 방식 2026-12-03.md).
  /// 코스 3개를 칸마다 차례로 고르던 [buildGroupCourse] 대신, 칸마다 만나는 곳([center]) 둘레에서 한 번에 모아
  /// Google·블로그로 확인한 곳만 좋은 순으로 돌려준다. 고르기는 GroupConsensus.rankCourses가 모든 조합으로 한다.
  /// - [radii]: 찾는 반경 (가까운 것부터). 확인한 곳이 3곳 이상이면 멈춘다 (앞 반경에서 찾은 곳은 버리지 않는다)
  /// - 확인한 곳이 하나도 안 남으면(다 닫음 등) 칸 기본 검색어로 마지막 반경에서 한 번 더 찾는다 ([buildGroupCourse]와 같다)
  /// - [checks]: 반경마다 확인할 수 (Google 요금: 칸마다 8곳. 코스 3개 × 칸마다 5곳이던 때보다 적다)
  /// 결과: (장소, 확인한 정보 한 줄) 좋은 순, 이 칸을 찾다가 검색이 통째로 실패한 적이 있는지.
  /// 장소는 AI에게 보여 주던 후보와 같은 기준으로 거른 곳이다 (다른 곳이 있으면 체인·매력 없는 활동은 뺀다).
  Future<({List<(KakaoPlace, String)> places, bool failed})> groupSlotPool(
    String slot,
    AiCoursePlan? plan,
    CourseFlowData data, {
    required SelectedLocation center,
    required List<int> radii,
    required String time,
    Set<String> used = const {},
    int checks = 8,
  }) async {
    var nextId = 1;
    String newId() => 'g${nextId++}';
    final visitAt = _visitTime(data, time);
    Future<_Found> find(int radius, {List<String>? queries}) => _slotCandidates(
          slot,
          plan,
          data,
          center: center,
          radius: radius,
          visitAt: visitAt,
          stayMinutes: stayMinutesOf(time),
          used: used,
          fromLabel: '만나는 곳에서',
          newId: newId,
          queries: queries,
          checkCount: checks,
          shortlistSize: checks,
          // 모두의 음식·활동(사람마다 하나씩, 6개까지)이 AI 검색어에 빠졌어도 하나씩은 찾는다 (2026-12-03 새 규칙 ④)
          choiceSearches: 6,
        );

    _Found? found;
    for (final radius in radii) {
      final more = await find(radius);
      found = found == null ? more : _mergeFound(found, more);
      if (found.shortlist.length >= 3) break;
    }
    if (found == null) return (places: const <(KakaoPlace, String)>[], failed: false);
    if (_noneLeft(found, used)) {
      found = _mergeFound(found, await find(radii.last, queries: _defaultQueries(slot, data, at: visitAt)));
    }
    return (
      places: [
        for (final c in found.shortlist)
          if (!used.contains(_placeKey(c.place))) (c.place, c.info),
      ],
      failed: found.failed,
    );
  }

  /// 탈것을 고른 모임 코스의 마지막 칸([slot]) 후보를 '어디까지' 동네([RideLegs.farAreas])에서 모은다 (2026-12-05).
  /// 동네마다 3곳만 확인하고, 탈것으로 가는 만큼 늦게 도착하는 시각·남는 시간으로 영업을 본다 ([_farCandidates]).
  /// 결과는 [groupSlotPool]과 같은 모양: (장소, 확인한 정보 한 줄), 동네끼리 번갈아 좋은 순
  Future<List<(KakaoPlace, String)>> groupFarPool(
    String slot,
    AiCoursePlan? plan,
    CourseFlowData data, {
    required SelectedLocation meeting,
    required String time,
    Set<String> used = const {},
  }) async {
    var nextId = 1;
    final founds = await _farCandidates(
      slot,
      plan,
      data,
      meeting,
      visitAt: _visitTime(data, time),
      stayMinutes: stayMinutesOf(time),
      seen: const {},
      newId: () => 'f${nextId++}',
      ranks: {},
    );
    final out = <(KakaoPlace, String)>[];
    final keys = <String>{};
    final longest = founds.fold<int>(0, (n, f) => math.max(n, f.shortlist.length));
    for (var i = 0; i < longest; i++) {
      for (final f in founds) {
        if (i >= f.shortlist.length) continue;
        final c = f.shortlist[i];
        if (used.contains(_placeKey(c.place)) || !keys.add(_placeKey(c.place))) continue;
        out.add((c.place, c.info));
      }
    }
    return out;
  }

  /// 모임 의견 받기의 '말로 바꾸기' 후보 (2026-12-03 최종 방식 의견): 사용자가 말한 종류([queries])만 찾는다.
  /// [center](앞 장소, 1번이면 만나는 곳) 둘레 [radius] 안에서, 다음 장소([nextX]/[nextY])까지도 직선 [radius] 안인 곳만
  /// 처음 코스와 같은 기준(폐업·영업시간·예산·체인)으로 확인해 좋은 순으로. 코스에 있는 곳([excludeNames])은 뺀다.
  /// [keep]: 후보로 남길 곳 (요청 칩에 맞는 곳만. 확인하기 전에 걸러서 맞지 않는 곳에 확인을 쓰지 않는다)
  /// [chainRule]: 검색어가 칩 종류면 처음 코스처럼 체인을 피한다 (체인 아닌 곳이 없으면 체인도 남긴다)
  /// 결과: (장소, 확인한 정보 한 줄), 검색이 통째로 실패했는지
  Future<({List<(KakaoPlace, String)> places, bool failed})> groupWordsPool(
    String slot,
    CourseFlowData data, {
    required SelectedLocation center,
    required int radius,
    required String time,
    required List<String> queries,
    Set<String> excludeNames = const {},
    double? nextX,
    double? nextY,
    bool Function(KakaoPlace)? keep,
    bool chainRule = false,
  }) async {
    final next = nextX == null || nextY == null ? null : _normalizeCoordinate(nextX, nextY);
    var nextId = 1;
    final found = await _slotCandidates(
      slot,
      null,
      data,
      center: center,
      radius: radius,
      visitAt: _visitTime(data, time),
      stayMinutes: stayMinutesOf(time),
      used: const {},
      fromLabel: '앞 장소에서',
      newId: () => 'w${nextId++}',
      queries: queries,
      excludeNames: excludeNames,
      perQuery: 6,
      reachable: (p) {
        if (keep != null && !keep(p)) return false;
        if (next == null) return true;
        final c = _normalizeCoordinate(p.x, p.y);
        return c == null || _meters(c, next) <= radius;
      },
      strictQueries: true,
      checkCount: 6,
      chainRule: chainRule,
      // 의견 요청은 검증된 처음 코스 장소를 바꾸는 것이라 리뷰가 약한 곳은 남는 곳이 없어도 뺀다 (2026-12-10)
      dropWeak: true,
    );
    return (
      places: [for (final c in found.shortlist) (c.place, c.info)],
      failed: found.failed,
    );
  }

  /// 두 좌표(경도, 위도) 사이 실제 도보 시간(분): TMAP, 실패하면 직선 × 1.3 어림 ([_walkOrEstimate]).
  /// 직선 [shortWalkMeters] 미만은 TMAP 대신 어림값. 좌표가 없으면 0.
  Future<int> realWalkMinutes(double ax, double ay, double bx, double by) =>
      _walkOrEstimate(_normalizeCoordinate(ax, ay), _normalizeCoordinate(bx, by));

  /// 칸 시간("18:00 ~ 19:30")에 도착하는 시각 (약속 날짜, 없으면 오늘 한국 시각. 모임 코스에서 쓴다)
  DateTime visitTimeOf(CourseFlowData data, String timeRange) => _visitTime(data, timeRange);

  /// 좌표(경도, 위도)를 도 단위로 맞춘 것 (1e7배로 온 값은 나눈다). 한국 밖이거나 없으면 null
  static (double, double)? coordinateOf(double x, double y) => _normalizeCoordinate(x, y);

  /// 모임 코스끼리 같은 장소를 비교할 때 쓰는 key
  String placeKeyOf(KakaoPlace place) => _placeKey(place);

  /// 밤 10시~새벽 5시 (가게가 대부분 닫는 때)
  static bool isLateHour(DateTime? at) => at != null && (at.hour >= 22 || at.hour < 5);

  /// 코스에서 빠진 칸 안내 (빠진 칸이 없으면 빈 글자).
  /// 예: ['카페'], 15분 → "근처(걸어서 15분 안)에 그 시간에 갈 만한 카페가 없어서 빼고 짰어요"
  /// [searchFailed]: 장소 검색이 실패한 적이 있으면 '근처에 없음' 대신 연결 문제로 알린다 (2026-11-24 버그 점검 L2)
  /// [lateAt]: 빠진 칸에 들를 시각. 밤 10시~새벽 5시면 '근처에 없다'가 아니라 '그 시각엔 닫았다'고 말한다
  /// (2026-12-10 사용자 지적: 북가좌동 밤 10시 40분 카페가 빠지자 "20분 안에 카페가 없다는 게 말이 되냐".
  /// 실제로는 근처 카페가 밤 10~11시에 모두 닫고 24시간 카페는 리뷰 2개짜리 무인 카페뿐이었다)
  static String missingSlotsNotice(
    List<String> slots,
    int maxWalkMinutes, {
    bool searchFailed = false,
    DateTime? lateAt,
  }) {
    if (slots.isEmpty) return '';
    final names = slots.join('·');
    if (searchFailed) {
      return '연결이 불안정해서 $names${_objectParticle(names)} 찾지 못하고 짰어요. 편집에서 다시 넣어 보세요';
    }
    if (lateAt != null && isLateHour(lateAt)) {
      final h = lateAt.hour % 12 == 0 ? 12 : lateAt.hour % 12;
      // 0시는 '새벽 12시'가 아니라 '밤 12시' (2026-12-10 점검)
      final when = '${lateAt.hour >= 1 && lateAt.hour < 5 ? '새벽' : '밤'} $h시${lateAt.minute == 0 ? '' : ' ${lateAt.minute}분'}';
      return '$when에는 근처(걸어서 $maxWalkMinutes분 안) $names${_subjectParticle(names)} 문을 닫아서, '
          '그 시간에 갈 만한 $names${_subjectParticle(names)} 없어서 빼고 짰어요';
    }
    return '근처(걸어서 $maxWalkMinutes분 안)에 그 시간에 갈 만한 $names${_subjectParticle(names)} 없어서 빼고 짰어요';
  }

  /// 코스 안내 문구 (2026-11-25 사용 테스트). 사용자가 바란 것과 다르게 들어간 곳을 알려 준다.
  /// - S4: '다시 추천'인데 근처에 다른 곳이 없어 이미 보여 준 곳이 다시 들어감
  /// - S6: 웨이팅·붐비는 곳을 피하고 싶다고 했는데 그런 곳만 남아서 들어감
  /// - S3: 고른 활동(전시·공방 등)이 그 시간에 대부분 닫아서 다른 활동으로 넣음
  /// - S2: 이른 아침·밤인데 영업시간을 모르는 곳이 들어감
  /// [chosen]: (칸, 장소), [seen]: 이미 보여 준 곳 key, [activityAt]: 활동 칸 도착 시각, [checkedInfo]: 장소의 '확인한 정보' 줄
  static List<String> courseNotices(
    CourseFlowData data, {
    required List<(String, KakaoPlace)> chosen,
    Set<String> seen = const {},
    DateTime? activityAt,
    int? activityStay,
    String Function(KakaoPlace)? checkedInfo,
  }) {
    final out = <String>[];
    String info(KakaoPlace p) => checkedInfo?.call(p) ?? '';

    // 2026-12-07 날씨 (docs/specs/weather.md): 약속 시간에 비·눈·미세먼지 나쁨·아주 추움/더움이면 맨 앞에 한 줄
    final weatherLine = weatherNotice(data, chosen.where((c) => c.$1 == '활동').map((c) => c.$2).firstOrNull);
    if (weatherLine != null) out.add(weatherLine);

    final repeated = [for (final (slot, place) in chosen) if (seen.contains(_placeKey(place))) slot];
    if (repeated.isNotEmpty) {
      final names = repeated.join('·');
      out.add('$names${_topicParticle(names)} 근처에 다른 곳이 없어서 같은 곳을 다시 넣었어요');
    }

    for (final (slot, place) in chosen) {
      if (avoidsBusy(data.avoidFactors, slot) && info(place).contains(busyLabel)) {
        out.add('근처에 다른 곳이 없어서 웨이팅 후기가 많은 ${place.name}${_subjectParticle(place.name)} 들어갔어요');
      }
    }

    // 2026-12-07 사용자 요청 (고른 취향을 알아서 다른 것으로 바꾸지 않기, 바꾸면 알리기): 고른 음식이 식사 칸에 들어가지 않았으면 알린다.
    // 칩 음식(한식·일식 등)은 카카오 업종으로 맞는지 알 수 있다. 직접 적은 음식(칼국수 등)은 업종·이름에 안 드러나는 곳이 많아서
    // (그 음식 검색어로 찾은 곳도 맞는 곳으로 본다, [_slotCandidates]) 직접 적은 음식이 있으면 알리지 않는다.
    // 혼자 코스만: 고른 것에 맞는 곳이 있으면 AI에게 그곳만 보여 준다 ([_slotCandidates]). 그래서 들어가지 않았으면 '찾지 못한' 것이다.
    final solo = data.mode == FlowMode.solo;
    final meal = chosen.where((c) => c.$1 == '식사').map((c) => c.$2).firstOrNull;
    final cuisines = _cuisines(data);
    if (solo &&
        meal != null &&
        cuisines.isNotEmpty &&
        cuisines.every(FoodCatalog.isKnown) &&
        !cuisines.any((f) => matchesFood(meal, f))) {
      // 2026-12-08 (혼자 코스 시험 S07): 세부(브런치)만 골랐는데 같은 갈래(양식)의 다른 가게가 들어갔으면 '다른 음식'이 아니다.
      // 1순위 갈래의 세부를 못 찾았으면 "브런치 가게를 찾지 못해서 다른 양식 가게로"라고 알린다.
      final first = FoodCatalog.ranks(cuisines).firstOrNull;
      if (first != null && first.rank != null && first.kinds.isNotEmpty && matchesFood(meal, first.name)) {
        out.add('근처에서 ${first.kinds.join('·')} 가게를 찾지 못해서 다른 ${first.name} 가게로 골랐어요');
      } else {
        out.add('근처에서 고른 음식(${FoodCatalog.describe(cuisines, withRank: false, separator: ', ')})을 찾지 못해서 다른 음식으로 골랐어요');
      }
    } else if (solo && meal != null && FoodCatalog.rankedGroups(cuisines).isNotEmpty) {
      // 2026-12-08 (음식 1·2·3순위): 1순위가 아닌 음식 가게가 들어갔으면 알린다 (고른 취향 먼저, 바꾸면 알리기)
      final best = FoodCatalog.bestMatch(cuisines, meal.categoryName, meal.name);
      final level = best == null ? null : FoodCatalog.levelOf(cuisines, best);
      if (best != null && level != null && level > 1) {
        final first = FoodCatalog.ranks(cuisines).first;
        final firstLabel = first.kinds.isEmpty ? first.name : '${first.name} ${first.kinds.join('·')}';
        final chosen = FoodCatalog.isKnown(best) ? '$level순위인 ${FoodCatalog.labelOf(best)}' : '직접 적은 $best';
        out.add('1순위 $firstLabel 가게가 근처에 마땅치 않아 $chosen 가게로 골랐어요');
      }
    }

    final activity = chosen.where((c) => c.$1 == '활동').map((c) => c.$2).firstOrNull;
    // (S13·S24·S26) 영화처럼 오래 걸리는 활동을 칸 시간이 모자라 못 넣었는지 (아래에서 따로 알린다)
    final longDropped = activity != null &&
        activityStay != null &&
        wantsLongActivity(data) &&
        !isLongActivity(activity) &&
        activityStay < longActivityMinutes - 10;
    if (activity != null && activityAt != null && data.activities.isNotEmpty) {
      // 2026-12-03 활동 세분화: 고른 대분류·하위마다 활동 표의 검색어가 그 시각에 모두 닫는지 (예전 칩 이름은 새 이름으로)
      final who = _companionsOf(data);
      final picked = ActivityCatalog.slotValues(data.activities);
      // (하위를 직접 골랐으면 그 하위의 시간대 표가 '닫음'일 때만, 설문 칩이 흐린 것과 같다: [choiceQueriesAt])
      final closed = <String>{
        for (final a in picked)
          if (ActivityCatalog.queriesFor(a, who: who).isNotEmpty && choiceQueriesAt(a, who, activityAt).isEmpty)
            ActivityCatalog.resolve(a) ?? a,
      }.toList();
      final matched = data.activities.any((a) => matchesActivity(activity, a));
      if (closed.isNotEmpty && !matched) {
        final names = closed.join('·');
        final when = activityAt.hour >= 20 || activityAt.hour < 6 ? '밤' : '저녁';
        out.add('$when에는 $names 장소가 대부분 닫아서 그 시간에 갈 수 있는 곳으로 골랐어요');
      }
      // 고른 하위가 근처에 없어서 같은 대분류의 다른 하위로 골랐으면 (보고서 5.7·6장 3번: 드문 하위는 대신 고른 것을 알린다)
      // 예: "근처에 스케이트장이 없어서 같은 운동 중에서 볼링장으로 골랐어요"
      if (!matched) {
        final missed = [
          for (final a in picked)
            if (ActivityCatalog.kind(a) case final k?
                when !closed.contains(k.label) && isSameGroupActivity(activity, k.label))
              k,
        ];
        if (missed.isNotEmpty) {
          final group = ActivityCatalog.groupOf(missed.first.label)!.name;
          final names = missed.map((k) => k.noun).toSet().join('·');
          final instead = ActivityCatalog.kindsOf(activity.categoryName, activity.name)
                  .where((k) => ActivityCatalog.groupOf(k.label)?.name == group)
                  .firstOrNull
                  ?.noun ??
              activity.name;
          out.add('근처에 $names${_subjectParticle(names)} 없어서 같은 $group 중에서 $instead${_toParticle(instead)} 골랐어요');
        }
        // 2026-12-07 사용자 요청 (고른 취향을 알아서 바꾸지 않기, 바꾸면 알리기): 고른 활동이 들어가지 않았는데 위의 '닫아서'·
        // '같은 대분류에서 대신'과 아래의 '2시간쯤 걸려서'로 설명되지 않으면(근처에 없음·확인에서 빠짐·걸어갈 거리 밖 등) 알린다.
        // 비·눈 등으로 실내에서 찾아서 빠진 야외 활동(산책·명소 등)은 날씨 줄이 "활동은 실내로 골랐어요"라고 알린다.
        final explained = {
          ...closed,
          for (final k in missed) k.label,
          if (longDropped) ...ActivityCatalog.longChoices(data.activities),
        };
        final unmet = [
          for (final a in picked)
            if (ActivityCatalog.resolve(a) ?? a case final r
                when !explained.contains(r) && !(indoorOnly(data) && ActivityCatalog.isOutdoorChoice(r)))
              r,
        ];
        if (solo && unmet.isNotEmpty) {
          out.add('근처에서 고른 활동(${unmet.join(', ')})을 찾지 못해서 다른 활동으로 골랐어요');
        }
      }
    }

    if (chosen.any((c) => info(c.$2).contains(hoursUnknownLabel))) {
      out.add('영업시간을 확인하지 못한 곳이 있어요. 가기 전에 꼭 확인해 주세요');
    }

    // (S13·S24·S26) 영화를 골랐는데 활동 칸이 영화 한 편 볼 시간이 안 돼서 다른 활동을 넣었으면
    if (longDropped) {
      // 2026-12-03 활동 세분화: 영화 말고도 찜질방·한복 입기가 2시간쯤 걸린다
      final names = ActivityCatalog.longChoices(data.activities).join('·');
      out.add('$names${_topicParticle(names)} 2시간쯤 걸려서 이번 코스 시간에는 넣지 못했어요. 함께 보낼 시간을 늘리면 넣을 수 있어요');
    }

    // 2026-12-08 (S12): 밤 늦은 카페 칸 대신 술집을 넣었으면 ([lateBarInsteadOfCafe]. 혼자 코스에서 술집은 고른 사람만 넣는다)
    if (data.mode == FlowMode.solo &&
        data.courseSlots.isEmpty &&
        chosen.any((c) => c.$1 == '술집') &&
        !chosen.any((c) => c.$1 == '카페')) {
      out.add('밤 늦게는 연 카페가 적어서 카페 대신 술집을 넣었어요');
    }

    // (S29·S27) 예산에 맞는 곳이 없어 예산을 넘는 곳을 넣었으면
    final pricey = [for (final (slot, place) in chosen) if (info(place).contains(overBudgetLabel)) slot];
    if (pricey.isNotEmpty) {
      final names = pricey.join('·');
      // 2026-12-08 (S22): 싼 순으로 넣어도 많이 비쌀 수 있어서 '조금 더'라고 하지 않는다
      out.add('근처에 예산에 맞는 $names${_subjectParticle(names)} 없어서 예산보다 비쌀 수 있는 곳을 넣었어요');
    }
    return out;
  }

  /// 받침이 있으면 '은', 없으면 '는' (카페는, 활동은)
  static String _topicParticle(String word) => _subjectParticle(word) == '가' ? '는' : '은';

  /// 받침이 있으면 '을', 없으면 '를' (카페를, 활동을)
  static String _objectParticle(String word) => _subjectParticle(word) == '가' ? '를' : '을';

  /// 받침이 없거나 ㄹ 받침이면 '로', 그 밖의 받침이면 '으로' (카페로, 볼링장으로, 찜질방으로, 레코드샵으로)
  static String _toParticle(String word) {
    if (word.isEmpty) return '로';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '로';
    final batchim = (code - 0xAC00) % 28;
    return batchim == 0 || batchim == 8 ? '로' : '으로';
  }

  /// '잠깐' 하위(셀프사진관·인형뽑기·가챠)를 골랐으면 코스 장소 가까이(직선 350m 안)에서 한 곳을 찾아 한 줄로 알린다.
  /// 예: "카페 근처(걸어서 3분)에 셀프사진관(포토이즘 홍대점)이 있어요. 10~20분이면 들렀다 갈 수 있어요"
  /// 다른 활동도 골라서 한 칸을 그 활동에 줬으면 코스에 넣지 않고 덤으로 알린다 (2026-12-03 활동 세분화, 보고서 6장 2번).
  /// 코스에 이미 그곳이 들어갔으면('잠깐' 하위만 골라 활동 칸이 그곳) 알리지 않는다.
  /// 2026-12-07 사용자 요청 (바꾸면 알리기): 덤으로 들르려던 것을 못 찾으면(검색 실패 포함) "셀프사진관은 코스 가까이에서
  /// 찾지 못했어요"라고 알린다. '잠깐' 하위만 골라 한 칸에서 찾다가 못 넣었으면 코스 안내([courseNotices])가 알린다.
  Future<List<String>> _quickStopNotices(CourseFlowData data, List<(String, KakaoPlace)> stops) =>
      quickStopNotices(data.activities, stops);

  /// [_quickStopNotices]를 고른 활동 목록 [activities]로 (모임은 모두가 고른 활동, 2026-12-07 바뀐 설문 반영 확인 G1:
  /// 모임에는 이 안내가 없어서 셀프사진관을 고른 사람에게 아무것도 알려 주지 않았다)
  Future<List<String>> quickStopNotices(Iterable<String> activities, List<(String, KakaoPlace)> stops) async {
    final kinds = [
      for (final k in ActivityCatalog.shortKinds(activities))
        if (!stops.any((s) => k.matches(s.$2.categoryName, s.$2.name))) k,
    ];
    if (kinds.isEmpty) return const [];
    // 한 칸에서 지키려던 것('잠깐' 하위만 골랐을 때)은 못 찾았다는 말을 여기서 하지 않는다 (코스 안내와 겹치지 않게)
    final inSlot = {for (final v in ActivityCatalog.slotValues(activities)) ActivityCatalog.resolve(v) ?? v};
    final points = [
      for (final (slot, place) in stops)
        if (_normalizeCoordinate(place.x, place.y) case final at?) (slot, at),
    ];
    if (points.isEmpty) return const [];
    // 코스 장소들의 가운데에서, 모든 장소 둘레 400m가 들어가는 반경으로 하위마다 한 번만 찾는다
    final center = (
      points.map((p) => p.$2.$1).reduce((a, b) => a + b) / points.length,
      points.map((p) => p.$2.$2).reduce((a, b) => a + b) / points.length,
    );
    final radius = (points.map((p) => _meters(center, p.$2)).reduce(math.max) + 400).clamp(400, 2000).round();
    final around = SelectedLocation(displayName: '코스', address: '', x: center.$1, y: center.$2);
    final out = <String>[];
    final missing = <ActivityKind>[];
    for (final kind in kinds) {
      // 하위의 검색어를 모두 찾는다 (인형뽑기·가챠: '가챠샵'만 찾으면 뽑기방이 빠진다)
      final found = <KakaoPlace>[];
      for (final query in kind.queries) {
        try {
          found.addAll(await _searchKakaoWithNaverFallback(query, around, radius: radius));
        } on CourseSearchException {
          debugPrint('가는 길에 들를 곳 검색 실패 ($query)');
        }
      }
      (String, KakaoPlace, double)? best;
      for (final place in found) {
        if (!kind.matches(place.categoryName, place.name)) continue;
        final at = _normalizeCoordinate(place.x, place.y);
        if (at == null) continue;
        for (final (slot, stop) in points) {
          final meters = _meters(stop, at);
          if (meters <= 350 && (best == null || meters < best.$3)) best = (slot, place, meters);
        }
      }
      if (best case (final slot, final place, final meters)?) {
        final minutes = math.max(1, walkMinutesFor(meters));
        out.add('$slot 근처(걸어서 $minutes분)에 ${kind.noun}(${place.name})${_subjectParticle(kind.noun)} 있어요. '
            '${kind.stay.$1}~${kind.stay.$2}$_quickStopTail');
      } else if (!inSlot.contains(kind.label)) {
        missing.add(kind);
      }
    }
    if (missing.isNotEmpty) {
      final names = missing.map((k) => k.label).join(', ');
      out.add('$names${_topicParticle(names)} $_quickStopMissingTail');
    }
    return out;
  }

  static const String _quickStopTail = '분이면 들렀다 갈 수 있어요';
  static const String _quickStopMissingTail = '코스 가까이에서 찾지 못했어요';

  /// [quickStopNotices]가 만든 한 줄인지 (모임 코스가 의견으로 바뀌면 이 줄만 새 코스로 다시 만든다)
  static bool isQuickStopNotice(String line) {
    final t = line.trim();
    return t.endsWith(_quickStopTail) || t.endsWith(_quickStopMissingTail);
  }

  /// 받침이 있으면 '이', 없으면 '가' (카페가, 활동이)
  static String _subjectParticle(String word) {
    if (word.isEmpty) return '이';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '이';
    return (code - 0xAC00) % 28 == 0 ? '가' : '이';
  }

  /// [timeRange]("18:00 ~ 19:30")의 칸에 도착하는 시각 (모임 예전 방식에서 영업시간을 볼 때)
  DateTime visitTimeFor(CourseFlowData data, String timeRange) => _visitTime(data, timeRange);

  /// 모임 예전 방식(AI 실패)에서도 AI 추천과 같은 기준으로 확인한다:
  /// Google에 있으면 폐업·그 시간 영업·평점·예산·'너무 비싼 곳'([PlaceInfoService.excludeReason]),
  /// 없으면 최근 1년 블로그 글이 있는지. 다 빠지면 그대로 돌려준다 (후보가 하나도 없어 모임이 멈추지 않게, 예전 동작).
  Future<List<KakaoPlace>> verifyPlaces(
    List<KakaoPlace> places,
    CourseFlowData data, {
    required DateTime visitAt,
    String? slot,
  }) async {
    if (places.isEmpty) return places;
    final lookups = await Future.wait([
      _placeInfo.lookupAll(places),
      Future.wait(places.map(_blog.activity)),
      // 2026-12-05 카페 칸은 앉아서 시간을 보낼 수 있는 곳만 ([CafeSeating])
      if (slot == '카페') _conditionCheck.checkSeats(places),
    ]);
    final infos = lookups[0] as Map<String, GooglePlace?>;
    final activities = lookups[1] as List<BlogActivity?>;
    final seats = slot == '카페' ? lookups[2] as List<SeatEvidence> : null;
    final seatless = <String>{};
    final kept = <KakaoPlace>[];
    for (var i = 0; i < places.length; i++) {
      final info = infos[PlaceInfoService.keyOf(places[i])];
      if (seats != null && !CafeSeating.allowed(places[i], seats[i])) seatless.add(_placeKey(places[i]));
      final why = isMall(places[i].categoryName) && !isVerifiedMall(info)
          ? '검증 안 된 복합쇼핑몰'
          : seatless.contains(_placeKey(places[i]))
              ? CafeSeating.reasonFor(places[i], seats![i])
              : info != null
                  ? PlaceInfoService.excludeReason(info, data, visitAt: visitAt, categoryName: places[i].categoryName)
                  : activities[i]?.recent == false
                      ? '최근 ${BlogActivityService.recentMonths}개월 블로그 글 없음'
                      : null;
      if (why == null) {
        kept.add(places[i]);
      } else {
        debugPrint('모임 후보 제외 (${places[i].name}): $why');
      }
    }
    // 다 빠졌으면 확인 전 후보를 쓰되, 검증 안 된 복합쇼핑몰과 앉을 자리가 없는 카페는 그래도 넣지 않는다
    return kept.isEmpty
        ? [for (final p in places) if (!isMall(p.categoryName) && !seatless.contains(_placeKey(p))) p]
        : kept;
  }

  /// 약속 시작 시간과 함께 보낼 시간으로 식사/카페/활동 시간대를 나눈다. 비중은 [slotWeight] (식사 1.5 · 카페 1 · 활동 1.25)
  /// 4시간(18:00 시작)이면 18:00~19:35 / 19:45~20:40 / 20:40~22:00.
  /// (2026-11-25 전에는 식사 37.5% · 카페 37.5% · 활동 25%라 4시간이면 활동이 60분, 3시간이면 45분이었다)
  List<String> _timeSlots(CourseFlowData data) =>
      _timeSlotsAt(data.startTime.hour * 60 + data.startTime.minute, data.durationHours * 60);

  /// [_timeSlots]를 [start]분(하루 0시부터)에서 [total]분 동안으로 (1번 앞을 비운 코스, [timeSlotsFor]의 lead)
  List<String> _timeSlotsAt(int start, int total) {
    int roundTo5(double minutes) => (minutes / 5).round() * 5;
    final sum = slotWeight('식사') + slotWeight('카페') + slotWeight('활동');

    final mealEnd = start + roundTo5(total * slotWeight('식사') / sum);
    final cafeStart = mealEnd + 10;
    final cafeEnd = start + roundTo5(total * (slotWeight('식사') + slotWeight('카페')) / sum);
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
    // 그 재료가 주메뉴인 가게 (2026-11-24 추가. 카카오 업종 실측: "간식 > 제과,베이커리", "간식 > 도넛",
    // "한식 > 국수 > 칼국수", "일식 > 일본식라면", "일식 > 돈까스,우동", "양식 > 피자", "양식 > 이탈리안"(파스타),
    // "간식 > 아이스크림"(젤라또), "아시아음식 > 동남아음식 > 베트남음식", "양식 > 멕시칸,브라질")
    // 견과류는 주메뉴로 파는 업종이 없어서 AI에게만 알리고, 결과 화면에서 직접 확인하라고 안내한다.
    '밀가루': ['제과', '베이커리', '도넛', '와플', '칼국수', '라면', '우동', '수제비', '만두', '피자', '파스타', '이탈리안', '햄버거'],
    '유제품': ['아이스크림', '젤라또', '치즈', '요거트', '빙수'],
    '고수': ['동남아음식', '베트남음식', '태국음식', '멕시칸'],
  };

  /// 업종 단계 이름이 정확히 이것과 같을 때 제외 (짧아서 포함 여부로 보면 오탐이 나는 경우)
  static const Map<String, List<String>> _excludedCategoryExact = {
    '해산물': ['회'],
    '회·날것': ['회'],
    // 쌀국수(베트남 음식)까지 빼지 않게 '국수'는 단계 이름이 똑같을 때만 ("한식 > 국수")
    '밀가루': ['국수'],
  };

  /// 혼자 추천에서 업종으로 빼는 피할 요소 → 걸리는 업종 단어.
  /// 모임은 한 사람의 답이라 검색에서 빼지 않고 그 사람의 만족도에서만 깎는다 (GroupRecommendService.memberSatisfaction).
  /// '사람이 많은 곳'은 업종으로 빼지 않는다: 백화점·복합쇼핑몰은 코스에 넣는다 (2026-11-24 결정).
  /// 대신 블로그에 웨이팅·줄 서기 얘기가 많은 곳('웨이팅 후기 많음')을 사람이 많은 곳으로 본다 ([_slotCandidates]).
  /// 2026-11-26 모임 시나리오 시험: 시끄러운 곳을 피한 사람이 있는데 볼링장이 '주의' 없이 들어갔다 → 볼링장도 시끄러운 곳
  static const Map<String, List<String>> avoidPlaceWords = {
    '시끄러운 곳': ['노래방', '오락실', '클럽', '호프', '포장마차', '볼링'],
  };

  /// 업종에는 안 드러나고 가게 이름에만 드러나는 못 먹는 음식 (예: 업종은 "카페"인데 이름이 "○○베이커리").
  /// 2026-11-26 모임 시나리오 시험: 밀가루를 못 먹는 사람이 있는데 카페 업종의 '비니베이커리'가 들어갔다.
  /// 이름은 짧은 말이 다른 뜻으로 섞이기 쉬워서, 그 음식이 주메뉴인 가게임이 분명한 말만 둔다.
  /// 2026-12-07 '만두' 추가 (바뀐 설문 반영 확인 G3: 업종이 '분식'인 만두집 '만두란'이 밀가루를 못 먹는 사람의 코스에 들어갔다)
  static const Map<String, List<String>> _excludedNameKeywords = {
    '밀가루': ['베이커리', '빵집', '제과', '도넛', '베이글', '와플', '피자', '파스타', '칼국수', '수제비', '우동', '라멘', '만두'],
    '유제품': ['젤라또', '아이스크림', '요거트', '치즈케이크', '빙수'],
    '갑각류': ['대게', '킹크랩', '랍스터', '크랩', '새우'],
    '해산물': ['횟집', '수산', '해물', '대게', '랍스터', '조개', '초밥', '스시'],
    '회·날것': ['횟집', '초밥', '스시', '사시미', '육회'],
    '매운 음식': ['마라', '떡볶이', '불닭', '닭발', '쭈꾸미', '훠궈'],
    '고수': ['쌀국수'],
  };

  /// 가게 이름에 못 먹는 음식([restrictions])이 주메뉴로 드러나는지 (업종으로는 안 걸리는 경우)
  static bool isExcludedName(String name, List<String> restrictions) =>
      restrictions.any((r) => (_excludedNameKeywords[r] ?? const <String>[]).any(name.contains));

  /// 못 먹는 음식이 많이 쓰이는 업종 (빼지는 않고 뒤로 보내고, 모임 후보에는 주의를 붙인다) (2026-11-25 사용 테스트 G4)
  /// 실측: 방장이 유제품을 못 먹는데 주인공 메모 "케이크 먹고 싶어요" 때문에 후보 2개에 케이크 가게가 들어갔다.
  /// (주메뉴인 업종은 [_excludedCategoryKeywords]로 아예 뺀다. 여기는 그보다 넓게 '주의'할 업종)
  static const Map<String, List<String>> _dietarySoftKeywords = {
    '유제품': ['디저트', '케이크', '베이커리', '제과', '와플', '마카롱', '크레페', '도넛'],
    '견과류': ['디저트', '케이크', '베이커리', '제과', '초콜릿'],
    '밀가루': ['분식', '중식', '디저트'],
    '매운 음식': ['짬뽕', '닭갈비', '찜닭', '김치찜', '쭈꾸미', '아구찜'],
  };

  /// 카카오맵 대표 메뉴(앞 3개)에 못 먹는 음식이 주메뉴로 드러나면 그 음식, 아니면 null (2026-12-10).
  /// 업종·이름으로는 안 걸리는 곳: 업종 '중식'인데 대표 메뉴가 차돌짬뽕, '양식'인데 불닭 파스타 (404곳 중 매운 메뉴 18곳).
  /// 카카오 정보를 아직 안 받은 곳은 모른다(null)
  static String? menuDietConflict(String kakaoId, List<String> restrictions) {
    if (restrictions.isEmpty || kakaoId.isEmpty) return null;
    final menu = KakaoHoursService.known(kakaoId)?.menu;
    if (menu == null || menu.isEmpty) return null;
    final names = [for (final (name, _) in menu.take(3)) name];
    for (final r in restrictions) {
      final words = [
        ...?_excludedNameKeywords[r],
        ...?_dietarySoftKeywords[r],
        // 골뱅이(무침)·오징어볶음·제육처럼 보통 맵게 나오는 메뉴도 (2026-12-11 을지로 시험: 풍남원조골뱅이 대표 메뉴 '풍남골뱅이')
        if (r == '매운 음식') ...['매운', '매콤', '얼큰', '짬뽕', '낙곱새', '골뱅이', '오징어볶음', '낙지볶음', '제육', '주꾸미'],
      ];
      if (names.any((n) => words.any(n.contains))) return r;
    }
    return null;
  }

  /// [categoryName]이 못 먹는 음식 [restrictions] 중 하나를 많이 쓰는 업종이면 그 음식, 아니면 null
  static String? dietarySoftConflict(String categoryName, List<String> restrictions) {
    for (final r in restrictions) {
      if ((_dietarySoftKeywords[r] ?? const <String>[]).any(categoryName.contains)) return r;
    }
    return null;
  }

  /// '조금도 안 돼요(알레르기)'일 때만 더 빼는 업종 중 [_dietarySoftKeywords]에 없는 것 (2026-12-07).
  /// 갑각류는 뒤로 보낼 업종이 없어서, 새우·게를 흔히 쓰는 해물 식당(해물탕·해물찜, 카카오 '한식 > 해물,생선')을 뺀다.
  static const Map<String, List<String>> _dietaryAllergyOnlyKeywords = {
    '갑각류': ['해물'],
  };

  /// [categoryName]이 '조금도 안 돼요(알레르기)'인 못 먹는 음식 [strict] 중 하나를 쓰는 업종이면 그 음식, 아니면 null.
  /// (2026-12-07 바뀐 설문 반영 확인 8절) 주메뉴인 가게([isExcludedCategory]·[isExcludedName])에 더해, 그 재료를 많이 쓰는 업종
  /// ([_dietarySoftKeywords]: 밀가루 → 분식·중식·디저트, 유제품·견과류 → 디저트·베이커리 등)까지 뺀다.
  /// '주메뉴만 피하면 돼요'면 지금처럼 그 업종은 빼지 않고 뒤로만 보낸다 (혼자 [_slotCandidates]의 dietClash, 모임 주의 표시).
  static String? dietaryAllergyConflict(String categoryName, List<String> strict) {
    for (final r in strict) {
      final words = [...?_dietarySoftKeywords[r], ...?_dietaryAllergyOnlyKeywords[r]];
      if (words.any(categoryName.contains)) return r;
    }
    return null;
  }

  /// AI 답(후보 id, 또는 실수로 가게 이름)에 맞는 후보. 못 찾으면 null. (2026-11-25 사용 테스트 G1)
  /// 실측: 모임 후보에서 AI가 "p14" 대신 "극동갤러리"처럼 이름으로 답해서, id로만 맞추던 코드가 AI 선택을 버렸다.
  static AiCandidate? matchPick(List<AiCandidate> shortlist, String idOrName) {
    final answer = idOrName.trim();
    if (answer.isEmpty) return null;
    final byId = shortlist.where((c) => c.id == answer).firstOrNull;
    if (byId != null) return byId;
    final name = PlaceInfoService.normalizeName(answer);
    if (name.isEmpty) return null;
    return shortlist.where((c) => PlaceInfoService.normalizeName(c.place.name) == name).firstOrNull ??
        shortlist.where((c) => PlaceInfoService.isSameName(c.place.name, answer)).firstOrNull;
  }

  /// 검색어의 끝 낱말 (예: "홍대 조용한 전시" → "전시", "합정 소규모 갤러리" → "갤러리"). 한 낱말이면 뺀다.
  /// 채팅 수정에서 AI가 검색어에 동네 이름을 넣어 0건이 될 때 다시 찾는 데 쓴다 (G6).
  static List<String> headQueries(List<String> queries) => {
        for (final q in queries)
          if (q.trim().split(RegExp(r'\s+')) case final words when words.length > 1) words.last,
      }.where((w) => w.length >= 2).toList();

  /// 활동 후보의 '매력 없음' 정도 (0 = 괜찮음 … 3 = 가장 뒤로). 활동 칸 줄 세우기에 쓴다.
  /// [reviews]: Google 리뷰 수. 확인 전이면 null (업종·이름·시각만 보고 확인할 곳을 고를 때).
  /// [at]: 활동 칸에 도착하는 시각, [stayMinutes]: 활동 칸에 머무는 시간
  /// - 이름난 곳(리뷰 3,000개 이상)은 종류와 상관없이 0
  /// - 공원·숲·하천·호수: 리뷰 1,000개 이상이면 0. 작은 동네 공원(어린이공원·근린공원 등)은 3, 그 밖은 리뷰에 따라 0~2.
  ///   저녁 7시 이후에는 이름난 곳이 아니면 2~3. 산책·자연을 바라거나 반려동물과 함께면 한 단계 덜 뒤로.
  /// - 영화관·공연장: 머무는 시간이 영화 한 편([longActivityMinutes])에 모자라면 3. 공연장은 공연 시각을 모르니 2.
  /// - 체육시설·주민 시설 3, 도서관 2 (독서를 골랐으면 1)
  /// - 카페거리 1 (카페 칸과 겹친다). 서점·공방·화랑·소품샵 1 (고른 활동이면 0)
  /// (2026-11-25 사용자 의견: 활동 칸에 동네 공원이 자주 나와 매력이 없다.
  ///  활동 시험: 20:25 연인 데이트에 모래내어린이공원, 21:40 소개팅에 도구머리공원, 50분 칸에 영화관)
  static int activityAppealPenalty(
    KakaoPlace place, {
    int? reviews,
    required CourseFlowData data,
    DateTime? at,
    int stayMinutes = 60,
  }) {
    final category = place.categoryName;
    final segments = category.split('>').map((s) => s.trim()).toList();
    final known = reviews ?? 0;
    if (known >= 3000) return 0;

    final chose = data.activities.any((a) => matchesActivity(place, a));
    final late = at != null && (at.hour >= 19 || at.hour < 6);
    // 2026-12-03 활동 세분화: 예전 '산책' 칩 = 산책·명소 '알아서'·큰 공원·숲길·러닝·수목원
    final wantsNature = ActivityCatalog.wantsNature(data.activities) || data.withPet;

    final isPark = segments.contains('공원') || segments.any((s) => s.endsWith('공원'));
    // 카카오 업종 단계는 '수목원,식물원'처럼 붙어 있다 (시나리오 시험: 22시 한강진에 한국숲정원)
    final isNature = isPark ||
        segments.any((s) =>
            const ['숲', '하천', '산', '호수'].contains(s) ||
            const ['수목원', '식물원', '자연휴양림', '생태보존'].any(s.contains));
    if (isNature) {
      if (known >= 1000) return 0;
      // 카카오 업종 "여행 > 공원 > 도시근린공원"처럼 단계 이름에 들어 있다
      final small = isSmallPark(place);
      var penalty = reviews == null
          ? (small ? 3 : 1)
          : (small ? (known >= 300 ? 1 : 3) : (known >= 300 ? 0 : 2));
      // 저녁 7시가 넘으면 이름난 곳이 아닌 공원은 갈 이유가 적다. 리뷰 300개도 안 되는 곳은 맨 뒤
      // (확인 전에는 2: 밤에 이름난 공원(낙산공원 등)도 확인할 수 있게)
      if (late) penalty = small || (reviews != null && known < 300) ? 3 : math.max(penalty, 2);
      // 산책·자연을 고른 사람은 공원을 바란 것이라 한 단계 덜 뒤로 보낸다
      return wantsNature ? (penalty - 1).clamp(0, 3) : penalty;
    }
    // 문화유적: 궁·종묘처럼 큰 곳이나 이름난 곳(리뷰 1,000+)은 괜찮고, 작은 유적(보호수·옛 터·비석)은 뒤로.
    // 저녁 7시가 넘으면 이름난 곳이 아니면 볼 게 없다 (활동 시험: 21:30 천호에 풍납동토성, 13시 건대에 화양동느티나무 리뷰 11개)
    if (segments.any((s) => s.contains('문화유적'))) {
      if (known >= 1000) return 0;
      if (late) return 2;
      if (place.name.trim().endsWith('터')) return 3;
      if (segments.any((s) => s.contains('고궁') || s.contains('사당,제단'))) return 0;
      return reviews == null ? 1 : (known >= 300 ? 0 : 2);
    }
    if (isLongActivity(place)) {
      if (stayMinutes < longActivityMinutes - 10) return 3;
      // 공연장은 그 시각에 공연이 있는지, 표가 있는지 알 수 없다 (영화관은 계속 상영한다)
      final stage = category.contains('공연장') || category.contains('연극극장');
      return stage ? 3 : (chose ? 0 : 1);
    }
    if (const ['체육시설', '생활체육', '주민센터', '복지관'].any(category.contains)) {
      // 2026-12-03: 하위를 직접 고른 운동(탁구·스케이트 등)이면 체육시설 업종이어도 맨 뒤로 보내지 않는다
      return ActivityCatalog.picksKindOf(data.activities, category, place.name) ? 1 : 3;
    }
    // 예전 '독서' 칩 = 책·음악 (2026-12-03 활동 세분화)
    if (category.contains('도서관')) return ActivityCatalog.picksGroup(data.activities, '책·음악') ? 1 : 2;
    // 이름난 거리는 '이미 와 있는 동네를 걷기'라서 놀거리·전시보다 한 단계 뒤 (조사: 가볼만한곳 앞 3곳 45건 중 24건이 거리),
    // 카페거리는 카페 칸과 겹쳐서 두 단계 뒤. 산책을 골랐으면 거리 산책도 바란 것이다.
    if (segments.any((s) => s.contains('카페거리'))) return 2;
    if (segments.any((s) => s.contains('테마거리'))) {
      // 2026-12-08 (혼자 코스 시험 S12): 밤 10시가 넘으면 거리의 가게가 대부분 닫아서 걸을 거리만 남는다
      // (이태원 금요일 22:40~자정에 경리단길). 놀거리가 있으면 그쪽을 먼저 본다.
      if (at != null && (at.hour >= 22 || at.hour < 6)) return chose ? 1 : 2;
      return chose ? 0 : 1;
    }
    if (chose) return 0;
    if (const ['서점', '미술,공예', '인테리어장식', '디자인문구'].any(category.contains)) return 1;
    return 0;
  }

  /// 작은 동네 공원인지 (카카오 업종 "여행 > 공원 > 도시근린공원"처럼 단계 이름에 들어 있거나, 이름이 ○○어린이공원·○○소공원)
  /// 한강공원은 카카오 업종이 대부분 '도시근린공원'이지만 작은 공원이 아니다 (2026-12-07 결정 B: 산책·큰 공원 후보로 넣는다)
  ///
  /// 2026-12-08: 카카오는 서울숲·여의도공원·보라매공원 같은 큰 공원도 업종을 '도시근린공원'으로 적어서, '한강·큰 공원'을
  /// 고른 사람에게 서울숲이 '고른 활동'으로 쳐지지 않았다. 궁·큰 공원 표([BigPlaces])에 있는 곳과 Google 리뷰가
  /// [bigParkReviews]개 이상인 공원(확인한 뒤, [reviews])은 작은 공원이 아니다 ([activityAppealPenalty]의 이름난 공원과 같은 기준).
  static bool isSmallPark(KakaoPlace place, {int? reviews}) {
    if (HanRiverParks.isHanRiver(place.name, id: place.id)) return false;
    if (BigPlaces.of(place) != null || (reviews ?? 0) >= bigParkReviews) return false;
    final segments = place.categoryName.split('>').map((s) => s.trim());
    return segments.any((s) => const ['어린이공원', '소공원', '근린공원', '체육공원', '수변공원', '문화공원'].any(s.contains)) ||
        place.name.endsWith('어린이공원') ||
        place.name.endsWith('소공원');
  }

  /// 이만큼 Google 리뷰가 있으면 업종이 근린공원이어도 이름난 큰 공원으로 본다 ([isSmallPark])
  static const int bigParkReviews = 1000;

  /// [items]를 [key]가 작은 순으로 (같으면 원래 순서 그대로) 세운다. Dart의 sort는 순서를 지키지 않는다.
  static List<T> _stableSortBy<T>(List<T> items, int Function(T) key) {
    final indexed = [for (var i = 0; i < items.length; i++) (i, items[i], key(items[i]))];
    indexed.sort((a, b) {
      final byKey = a.$3.compareTo(b.$3);
      return byKey != 0 ? byKey : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  /// 이 칸에서 블로그 '웨이팅 후기 많음'인 곳을 피할지.
  /// '웨이팅이 긴 곳'은 모든 칸. '사람이 많은 곳'은 활동 칸을 뺀 칸(식사·카페·술집)만:
  /// 활동은 전시·팝업·쇼핑몰처럼 사람이 있는 게 당연한 곳이라 '사람 많은 곳'으로 빼기엔 애매하다 (2026-11-24 결정).
  static bool avoidsBusy(List<String> avoid, String slot) =>
      avoid.contains('웨이팅이 긴 곳') || (avoid.contains('사람이 많은 곳') && slot != '활동');

  /// 체인(프랜차이즈) 가게인지 ([ChainStore], 2026-11-26). 식사·카페·술집 칸에서는 체인을 추천하지 않는다.
  static bool isChainPlace(KakaoPlace place) => ChainStore.isChain(place.name, place.categoryName);

  /// 혼자 먹는 코스인지 (누구와를 '혼자' 하나만 골랐다)
  static bool eatsAloneIn(CourseFlowData data) =>
      data.mode == FlowMode.solo && data.withWhom.length == 1 && data.withWhom.first == '혼자';

  /// 혼자 먹기 어려운 식당인지: 2인분부터 받는 곳이 많은 업종 (고기구이·곱창·닭갈비·족발·보쌈·샤브샤브·찜·조개구이).
  /// 카카오 업종 단계로 본다. 이름에 한 그릇 메뉴(갈비탕·국밥·백반·정식·덮밥)나 1인·혼밥이 있으면 괜찮다.
  /// (2026-12-08 혼자 코스 시험 S01: 혼자 한식을 골랐는데 마포곱창타운, 다시 추천에 통큰갈비가 들어갔다)
  static bool sharedDishPlace(KakaoPlace place) {
    final segments = place.categoryName.split('>').map((s) => s.trim());
    const shared = ['육류,고기', '곱창', '족발,보쌈', '샤브샤브', '닭갈비', '찜닭', '아구', '해물찜', '조개'];
    if (!segments.any((s) => shared.any(s.contains))) return false;
    return !const ['갈비탕', '국밥', '백반', '정식', '덮밥', '1인', '혼밥'].any(place.name.contains);
  }

  /// 이 칸에서 체인을 피하는지: 식사·카페·술집 (활동은 영화관·볼링장처럼 체인뿐인 곳이 많아서 그대로).
  /// 카페 종류로 '프랜차이즈'를 고르면 카페 칸은 체인을 찾는다 (2026-12-03 설문 바꾸기).
  static bool avoidsChains(String slot, [String? cafeKind]) =>
      slot != '활동' && !(slot == '카페' && cafeKind == '프랜차이즈');

  /// 직접 입력한 음식에서 '비슷하다'고 보는 평점 차이 ([chainClearlyBetter])
  static const double similarRatingGap = 0.2;

  /// 직접 입력한 음식에서 개인 가게 리뷰가 이만큼이면 체인보다 적어도 충분하다고 본다 ([chainClearlyBetter])
  static const int enoughReviews = 100;

  /// 직접 입력한 음식(칩에 없는 음식, 예: 낙곱새)에서 체인 1등이 개인 가게 1등보다 확실히 나은지 (2026-12-02).
  /// 그 음식을 잘하는 집을 찾는 게 먼저라, 비슷하면 개인 가게, 확실히 나으면 체인을 쓴다.
  /// 비슷하다 = 개인 가게 평점이 체인보다 [similarRatingGap]점 넘게 낮지 않고(높아도 된다),
  /// 리뷰도 체인의 절반 이상([enoughReviews]개면 충분).
  /// 평점을 믿을 수 없으면(Google에 없거나 리뷰 [PlaceInfoService.minReviewsForRating]개 미만): 체인이 그렇면 개인 가게,
  /// 개인 가게만 그렇면 체인.
  static bool chainClearlyBetter({
    required double? chainRating,
    required int chainReviews,
    required double? localRating,
    required int localReviews,
  }) {
    if (chainRating == null || chainReviews < PlaceInfoService.minReviewsForRating) return false;
    if (localRating == null || localReviews < PlaceInfoService.minReviewsForRating) return true;
    final similarRating = localRating >= chainRating - similarRatingGap;
    final enoughLocalReviews = localReviews >= math.min(chainReviews / 2, enoughReviews);
    return !(similarRating && enoughLocalReviews);
  }

  /// 직접 입력한 음식에 맞는 확인된 후보([matching]: 체인인지·좋은 순 점수·평점·리뷰 수)로 그 음식의 체인을 써도 되는지.
  /// 체인이 없으면 false, 개인 가게가 없으면 true(그 음식이 코스에서 빠지지 않게),
  /// 둘 다 있으면 좋은 순 1등끼리 [chainClearlyBetter].
  static bool typedFoodUsesChain(List<TypedFoodCandidate> matching) {
    final chains = matching.where((m) => m.chain).toList();
    if (chains.isEmpty) return false;
    final locals = matching.where((m) => !m.chain).toList();
    if (locals.isEmpty) return true;
    TypedFoodCandidate best(List<TypedFoodCandidate> list) => list.reduce((a, b) => b.score > a.score ? b : a);
    final chain = best(chains);
    final local = best(locals);
    return chainClearlyBetter(
      chainRating: chain.rating,
      chainReviews: chain.reviews,
      localRating: local.rating,
      localReviews: local.reviews,
    );
  }

  /// 복합쇼핑몰 업종인지 (카카오: "가정,생활 > 복합쇼핑몰")
  static bool isMall(String categoryName) =>
      categoryName.split('>').any((s) => s.trim().contains('복합쇼핑몰'));

  /// 코스에 넣을 만큼 검증된 복합쇼핑몰인지 (Google에 있고 리뷰 [PlaceInfoService.verifiedMallReviews]개 이상)
  static bool isVerifiedMall(GooglePlace? info) =>
      info != null && info.userRatingCount >= PlaceInfoService.verifiedMallReviews;

  /// 백화점·복합쇼핑몰·아울렛처럼 큰 쇼핑 시설. 이름이 든 블로그 글의 웨이팅 얘기는 대부분 안에 있는 식당 얘기라
  /// '웨이팅 후기 많음'으로 보지 않는다.
  static bool isLargeShopping(String categoryName) => categoryName
      .split('>')
      .map((s) => s.trim())
      .any((s) => s == '백화점' || s.contains('복합쇼핑몰') || s.contains('상설할인매장'));

  /// [categoryName]이 피할 요소 [avoid] 중 [avoidPlaceWords]에 걸리는지
  static bool hitsAvoidWords(String categoryName, List<String> avoid) =>
      avoid.any((a) => (avoidPlaceWords[a] ?? const <String>[]).any(categoryName.contains));

  /// 업종 제외만으로는 메뉴 성분까지 보장할 수 없으므로,
  /// 못 먹는 음식을 하나라도 입력했으면 결과 화면에서 직접 확인을 안내한다.
  static bool needsDietaryNotice(CourseFlowData data) {
    return data.dietaryRestrictions.isNotEmpty ||
        data.dietaryNote.trim().isNotEmpty;
  }

  /// 피할 것·못 먹는 것·먹기 싫은 음식에 걸리는 곳을 뺀다.
  /// [recommending]: 추천할 때(직접 찾기가 아닐 때). 혼자 추천이면 '시끄러운 곳'·'사람이 많은 곳'도 업종으로 뺀다.
  /// (직접 찾기에서는 사용자가 찾는 말대로 보여 준다)
  List<KakaoPlace> _excludeAvoided(
    List<KakaoPlace> candidates,
    CourseFlowData data, {
    bool recommending = false,
  }) {
    var places = candidates;
    // 다녀온 코스에서 아쉬웠다고 남긴 가게는 혼자 코스를 추천할 때 뺀다 (2026-12-03, 그 가게 하나만: 같은 업종·체인은 그대로).
    // 직접 찾기에서는 사용자가 찾는 대로 보여 준다. 마이 › 다녀온 곳에서 다시 넣을 수 있다.
    if (recommending && data.mode == FlowMode.solo) {
      final (kept, dropped) = VisitRules.dropSkipped(places, VisitService.instance.prefs.value.skipped);
      if (dropped.isNotEmpty) {
        debugPrint('다시 안 넣는 곳 제외: ${dropped.join(', ')}');
        _skippedNames.addAll(dropped);
        places = kept;
      }
    }

    final reasons = [...data.avoidFactors, ...data.dietaryRestrictions];
    final soloAvoid = recommending && data.mode == FlowMode.solo ? data.avoidFactors : const <String>[];
    final dislikes = data.dislikedFoods;
    if (reasons.isEmpty && soloAvoid.isEmpty && dislikes.isEmpty) return places;

    return places.where((place) {
      final why = isExcludedCategory(place.categoryName, reasons) ||
              isExcludedName(place.name, data.dietaryRestrictions)
          ? '피할 것·못 먹는 것'
          // '조금도 안 돼요(알레르기)'면 그 재료를 많이 쓰는 업종도 뺀다 (2026-12-07)
          : dietaryAllergyConflict(place.categoryName, data.strictDietary) != null ||
                  menuDietConflict(place.id, data.strictDietary) != null
              ? '못 먹는 것(알레르기)'
          : hitsAvoidWords(place.categoryName, soloAvoid)
              ? '피할 것'
              : dislikes.isNotEmpty && fitsSlot(place, '식사') && dislikes.any((f) => matchesFood(place, f))
                  ? '먹기 싫은 음식'
                  : null;
      if (why != null) debugPrint('취향 제외 ($why): ${place.name} (${place.categoryName})');
      return why == null;
    }).toList();
  }

  /// 피할 요소·못 먹는 음식([reasons])에 걸리는 업종인지 (모임 만족도 계산에서도 같은 기준을 쓴다)
  static bool isExcludedCategory(String categoryName, List<String> reasons) {
    final keywords = reasons
        .expand((reason) => _excludedCategoryKeywords[reason] ?? const <String>[])
        .toSet();
    final exact = reasons
        .expand((reason) => _excludedCategoryExact[reason] ?? const <String>[])
        .toSet();
    if (keywords.isEmpty && exact.isEmpty) return false;

    return categoryName.split('>').map((segment) => segment.trim()).any(
          (segment) =>
              exact.contains(segment) ||
              keywords.any((keyword) => segment.contains(keyword)),
        );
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

  /// 기본 코스 구성 (고르지 않았을 때, AI가 실패했을 때): 식사 → 카페 → 활동
  static const List<String> slots = ['식사', '카페', '활동'];

  /// 코스 구성에서 고를 수 있는 칸. 술집(2차)은 사용자가 골랐을 때만 넣는다. (docs/specs/course_rules.md)
  static const List<String> allSlots = ['식사', '카페', '활동', '술집'];

  /// 코스 한 개의 최대 장소 수 (칸마다 한 곳씩, 4곳은 보류: 짧고 믿을 만한 도보 코스)
  static const int maxStops = 3;

  /// 코스 구성을 고르지 않았을 때 장소 수: 2시간 이하 약속은 2곳, 그보다 길면 3곳.
  /// (2026-11-25 사용 테스트 S7: 2시간 소개팅에 점심 45분 → 카페 35분 → 전시 30분처럼 너무 빡빡했다)
  static int defaultStopCount(CourseFlowData data) => data.durationHours <= 2 ? 2 : maxStops;

  /// 코스 구성을 고르지 않았고 AI 기획도 없을 때의 기본 칸 순서.
  /// 3곳이면 식사 → 카페 → 활동, 2곳이면 식사 시간대에 걸치면 식사 → 카페, 아니면 카페 → 활동.
  static List<String> defaultSlotsFor(CourseFlowData data) {
    if (defaultStopCount(data) >= slots.length) return slots;
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final end = start + data.durationHours * 60;
    final mealTime = _mealWindows.any((w) => w.$1 < end && w.$2 > start);
    return mealTime ? const ['식사', '카페'] : const ['카페', '활동'];
  }

  /// 장소 종류가 어느 칸에 속하는지 (디저트는 카페 칸). 술집은 2026-11-24부터 따로 칸이다.
  static String slotOf(String category) => switch (category) {
        '디저트' => '카페',
        _ => category,
      };

  /// 칸마다 '직접 찾기'에서 고를 수 있는 종류: (이름, 검색어, 장소 종류)
  static const Map<String, List<(String, List<String>, String)>> slotSearches = {
    '식사': [
      ('음식점', ['맛집', '음식점'], '식사'),
    ],
    '카페': [
      ('카페', ['카페', '커피'], '카페'),
      ('디저트', ['디저트', '베이커리'], '디저트'),
      ('북카페', ['북카페'], '카페'),
    ],
    '활동': [
      // 이름난 거리·궁·전망대 (카카오 '관광,명소', 2026-11-25 활동 칸 다시 짜기)
      ('명소·거리', ['가볼만한곳'], '활동'),
      ('놀거리', ['놀거리', '방탈출', '보드게임카페'], '활동'),
      ('전시', ['전시회', '미술관'], '활동'),
      ('공원', ['공원', '산책로'], '활동'),
    ],
    '술집': [
      ('술집', ['술집', '요리주점'], '술집'),
      ('와인바', ['와인바', '칵테일바'], '술집'),
      ('이자카야', ['이자카야'], '술집'),
    ],
  };

  static bool _isCafeLike(String categoryName) =>
      ['카페', '디저트', '베이커리', '제과', '간식']
          .any(categoryName.contains);

  /// 스터디카페·스터디룸·독서실인지 (자리를 시간으로 빌리는 곳). 업종에 '카페'가 들어 있어도 카페가 아니다.
  /// 음식점 업종(카카오 "음식점 > 카페 > …")이면 카페다.
  static bool isStudySpace(String categoryName) =>
      !categoryName.trim().startsWith('음식점') &&
      const ['공간대여', '스터디', '독서실'].any(categoryName.contains);

  /// 술집인지 (카카오 분류: "음식점 > 술집 > 와인바", "음식점 > 술집 > 호프,요식주점" 등)
  static bool isBar(String categoryName) =>
      const ['술집', '주점', '와인바', '칵테일바', '포장마차', '이자카야', '호프'].any(categoryName.contains);

  /// 검색 결과가 이 칸에 맞는 장소인지 (직접 검색해도 다른 칸 장소는 고를 수 없게)
  /// 식사 칸은 음식점만, 술집은 술집 칸에서만 고른다.
  /// [allowReadingCafe]: 활동 칸에 북카페·만화카페를 넣어도 되는지 ('하고 싶은 활동'에 독서를 골랐을 때)
  /// 여러 가게가 모인 큰 아울렛·쇼핑몰을 운영하는 곳 (이름이나 카카오 분류에 들어 있다)
  static final _bigOutletWords = RegExp(
    r'롯데|현대|신세계|갤러리아|NC|엔씨|뉴코아|2001|마리오|모다|스타필드|W몰|더블유몰|아이파크몰|타임스퀘어|프리미엄\s*아울렛|아울렛\s*몰|하이퍼',
    caseSensitive: false,
  );

  /// 카카오 '상설할인매장' 중 한 브랜드 할인 매장인지 (예: '인디안 상설해운대점', 2026-12-10 사용자: "큰 데만 남기고
  /// 상설 할인매장처럼 크지 않은 곳은 아예 빼기"). 롯데·신세계·현대·NC처럼 여러 가게가 모인 큰 아울렛은 남긴다.
  static bool isSmallOutlet(KakaoPlace place) {
    final segments = place.categoryName.split('>').map((s) => s.trim()).toList();
    if (!segments.any((s) => s.contains('상설할인매장'))) return false;
    // 백화점·복합쇼핑몰 분류가 같이 있으면 큰 곳
    if (segments.any((s) => s == '백화점' || s.contains('복합쇼핑몰'))) return false;
    if (place.name.contains('상설')) return true;
    return !_bigOutletWords.hasMatch('${place.name} ${segments.skip(2).join(' ')}');
  }

  static bool fitsSlot(KakaoPlace place, String slot, {bool allowReadingCafe = false}) {
    final name = place.categoryName;
    if (name.isEmpty) return true;
    final isFood = ['음식점', '술집', '주점'].any(name.contains);
    final isCafe = _isCafeLike(name);
    final bar = isBar(name);
    // 카카오는 방탈출·보드게임카페·오락실·노래방·만화카페를 "가정,생활 > 여가시설 > 방탈출카페 | 보드카페 | 만화방 > 만화카페"로
    // 나눈다. 분류에 '카페'가 들어 있어도 카페가 아니라 놀거리다 (2026-11-25 활동 칸 조사: 전에는 카페로 보고 활동에서 빼서
    // 방탈출 118곳 중 2곳, 보드게임카페 188곳 중 4곳만 활동 칸에 들어갔다). 만화카페는 독서를 골랐을 때만 활동.
    final leisure = name.contains('여가시설');
    final reading = name.contains('만화') || name.contains('북카페');
    // 하위 분류 없는 "음식점 > 카페 > 테마카페"는 가게 이름으로 본다 (실측: 방탈출 17곳이 이 모양)
    // 2026-12-03 활동 세분화: 드로잉카페(만들기 > 그림)·수면카페·안마의자카페(쉼)도 이 모양이 있다
    final themeByName = name.trim().endsWith('테마카페') &&
        RegExp(r'방탈출|이스케이프|escape|보드게임|드로잉|수면카페|안마', caseSensitive: false).hasMatch(place.name);
    // 방탈출·보드게임카페·동물카페처럼 '하는 것'이 있는 테마카페만 활동으로 본다.
    // (2026-11-25 사용 테스트 S3·G6: 북카페·만화카페·갤러리카페도 활동으로 들어가 카페가 두 번 나왔다)
    final isThemeCafe = (leisure && (!reading || allowReadingCafe)) ||
        themeByName ||
        (name.contains('테마카페') &&
            (_activityThemeCafeWords.any(name.contains) || (allowReadingCafe && reading)));

    return switch (slot) {
      '식사' => isFood && !isCafe && !bar,
      // 여가시설(보드카페·만화카페 등)은 카페 칸에 넣지 않는다.
      // 스터디카페·스터디룸도 넣지 않는다 (2026-12-08 혼자 코스 시험 S01: 카공을 고르자 AI 검색어 '스터디카페'로 찾은
      // '셀스스터디룸'이 카페 칸에 들어갔다. 업종이 "서비스,산업 > 전문대행 > 공간대여 > 스터디카페,스터디룸"이라 '카페'가 들어 있다)
      '카페' => isCafe && !leisure && !isStudySpace(name),
      '술집' => bar,
      // 2026-12-10 웹 사용 테스트: 해운대 '백화점·쇼핑몰' 칸에 '인디안 상설해운대점'(한 브랜드 할인 매장)이 들어갔다.
      // 상설할인매장은 여러 가게가 모인 큰 아울렛만 활동으로 본다 ([isSmallOutlet])
      _ => (isThemeCafe || (!isFood && !isCafe)) && !isSmallOutlet(place),
    };
  }

  /// 활동으로 보는 테마카페 업종 이름 (카카오 "음식점 > 카페 > 테마카페 > ○○")
  static const List<String> _activityThemeCafeWords = [
    '보드카페', '보드게임', '방탈출', '애견카페', '고양이', '동물카페', '사주', '타로', 'VR', '라이브카페',
  ];

  /// 이 칸에서 고른 장소의 종류 (카페 칸의 디저트 가게 구분)
  static String categoryFor(KakaoPlace place, String slot) {
    final name = place.categoryName;
    return switch (slot) {
      '카페' => ['디저트', '베이커리', '제과', '간식'].any(name.contains)
          ? '디저트'
          : '카페',
      _ => slot,
    };
  }

  /// 직접 찾기의 종류 칩: 설문에서 고른 것을 앞에, 기본 칩([slotSearches])을 뒤에 둔다 (같은 이름은 한 번만).
  /// 활동 칸은 고른 활동(예: 야경 → 야경·전망대), 식사 칸은 고른 음식, 카페 칸은 프랜차이즈를 골랐으면 '프랜차이즈'.
  /// (2026-11-24 버그 점검 M11: 전에는 고정 목록이라 설문에서 고른 야경·음식이 칩에 없었다)
  static List<(String, List<String>, String)> editSearchKinds(String slot, CourseFlowData data) {
    final picked = <(String, List<String>, String)>[
      // 2026-12-03 활동 세분화: 고른 대분류·하위마다 활동 표의 검색어 (칩 이름은 고른 말 그대로)
      if (slot == '활동')
        for (final activity in data.activities.toSet())
          if (ActivityCatalog.queriesFor(activity, who: _companionsOf(data)) case final words when words.isNotEmpty)
            (activity, words, '활동'),
      if (slot == '식사')
        for (final food in _cuisines(data)) (food, foodSearchTerms(food), '식사'),
      if (slot == '카페' && data.cafeKind == '프랜차이즈') ('프랜차이즈', franchiseCafeQueries, '카페'),
    ];
    final labels = <String>{};
    return [
      for (final kind in [...picked, ...?slotSearches[slot]])
        if (labels.add(kind.$1)) kind,
    ];
  }

  /// 다시 추천에서 후보가 다 빠졌을 때 넓혀 찾을 검색어 (2026-11-24 버그 점검 H4):
  /// 이 칸의 다른 종류(직접 찾기 칩) + 기본 검색어 중 아직 안 쓴 것. 디저트처럼 칸보다 좁은 종류면 그 종류만.
  /// 밤이면 일찍 닫는 곳(전시·공방 등)은 뺀다. 검색이 너무 많지 않게 8개까지.
  List<String> _widerQueries(
    String slot,
    String category,
    CourseFlowData data,
    DateTime visitAt, {
    Iterable<String> tried = const [],
  }) {
    final narrow = category != slot;
    final done = tried.toSet();
    return {
      for (final kind in slotSearches[slot] ?? const <(String, List<String>, String)>[])
        if (!narrow || kind.$3 == category) ...kind.$2,
      if (narrow) ...?stopKinds[category]?.$1 else ..._defaultQueries(slot, data, at: visitAt),
    }
        .where((q) => !done.contains(q) && !(slot == '활동' && activityQueryClosedAt(q, visitAt)))
        .take(8)
        .toList();
  }

  /// [stop]을 같은 종류의 다른 장소로 바꾼다. 코스에 이미 있거나 이미 보여준 곳([exclude])은 뺀다.
  /// [nearX]/[nearY]: 앞 장소(1번이면 만나는 곳) 좌표. 그 근처 걷는 시간 기준([CourseFlowData.walkLimit]) 안에서 처음 추천과 똑같이
  /// 좋은 순으로 후보를 모으고(평점·리뷰 수·최근 블로그 글) AI가 고른다. 앞 장소 좌표가 없으면 만나는 곳을 기준으로 같은 검사를 한다.
  /// [nextX]/[nextY]: 다음 장소 좌표 (있으면 새 장소 → 다음 장소도 걷는 시간 기준 안이어야 한다, 2026-11-24 버그 점검 H2)
  /// [stop]에 장소가 있으면(다시 추천) 사용자가 넘긴 곳으로 기억해서, AI가 비슷한 곳을 피하게 한다.
  /// AI가 실패하면 가장 좋은 후보. (docs/specs/course_distance_rules.md 7번)
  /// [queries]/[wish]: 채팅 수정에서 사용자가 바란 것 (예: "조용한 카페" / "조용한"). 없으면 처음 추천의 검색어
  /// 걸어갈 수 있는 곳이 없으면 null, 검색이 실패해서(연결 문제) 못 찾았으면 [CourseSearchException].
  Future<CourseStop?> findAlternative(
      CourseFlowData data,
      CourseStop stop,
      Set<String> exclude, {
      double? nearX,
      double? nearY,
      double? nextX,
      double? nextY,
      List<String>? queries,
      String wish = '',
      }) async {
    final meeting = data.meetingLocation ??
        CourseApiServiceLocation.selectedLocation;
    if (meeting == null) throw Exception('만날 장소가 정해지지 않았어요.');
    // 처음 추천과 같은 날씨 기준 (비·눈 등이면 활동은 실내에서). 이미 받았으면 바로 끝난다 (2026-12-07)
    await prepareWeather(data);

    // 처음 추천과 같은 걷는 시간 기준 (혼자는 첫 단계에서 고른 값, 모임은 방장이 정한 값)
    final maxWalk = data.walkLimit;
    final maxHop = hopMetersFor(maxWalk);
    final near = nearX == null || nearY == null
        ? null
        : _normalizeCoordinate(nearX, nearY);
    // 2026-11-24 버그 점검 H2: 앞 장소 좌표가 없으면 만나는 곳을 기준으로 같은 검사를 한다.
    // (전에는 반경 2km 안에서 걷는 시간 확인 없이 골랐다)
    final before = near ?? _normalizeCoordinate(meeting.x, meeting.y);
    // 2026-12-05 이동 수단: 탈것으로 가는 먼 장소를 바꾸면 그 동네에서 찾는다 (앞 장소 근처로 끌어오지 않는다).
    final here = stop.x == null || stop.y == null ? null : _normalizeCoordinate(stop.x!, stop.y!);
    final rideIn = here != null && RideLegs.isRide(data.transportMode, maxWalk, before, here);
    final from = rideIn ? here : before;
    // 다음 장소까지 탈것으로 가는 구간이면 다음 장소까지 걸어서 닿을 필요가 없다
    final nextAt = nextX == null || nextY == null ? null : _normalizeCoordinate(nextX, nextY);
    final rideOut = nextAt != null && RideLegs.isRide(data.transportMode, maxWalk, here ?? from, nextAt);
    final next = rideOut ? null : nextAt;
    final center = from == null
        ? meeting
        : SelectedLocation(
            displayName: '',
            address: meeting.address,
            x: from.$1,
            y: from.$2,
          );
    final radius = from == null ? 2000 : maxHop;

    final slot = slotOf(stop.category);
    if (stop.name.isNotEmpty) _rejected.add('${stop.category}: ${stop.name}');

    // 처음 추천의 AI 기획(칸별 검색어)을 그대로 쓴다. 디저트·술집처럼 칸보다 좁은 종류는 그 종류의 검색어로.
    final plan = identical(data, _lastPlanData) ? _lastPlan : null;
    final narrower = stop.category != slot ? stopKinds[stop.category]?.$1 : null;
    final visitAt = _visitTime(data, stop.timeRange);
    final stayMinutes = stayMinutesOf(stop.timeRange);
    // 채팅 수정에서 사용자가 말한 종류가 있으면 그 종류만 찾는다 (G6)
    final chatQueries = queries != null && queries.isNotEmpty;
    final firstQueries = chatQueries ? queries : narrower;

    // 다음 장소가 있으면 일직선으로도 기준을 넘는 곳은 처음부터 후보에 넣지 않는다 (H2)
    bool reachesNext(KakaoPlace p) {
      if (next == null) return true;
      final c = _normalizeCoordinate(p.x, p.y);
      return c == null || _meters(c, next) / 67 <= maxWalk;
    }

    var nextId = 1;
    Future<_Found> collect(List<String>? words) => _slotCandidates(
          slot,
          plan,
          data,
          center: center,
          radius: radius,
          visitAt: visitAt,
          stayMinutes: stayMinutes,
          used: const {},
          fromLabel: rideIn ? '바꿀 장소에서' : near == null ? '만나는 곳에서' : '앞 장소에서',
          newId: () => 'p${nextId++}',
          queries: words,
          excludeNames: exclude,
          // 같은 흐름이면 이미 보여 준 곳을 뒤로 (H1), 모임 수정 등 다른 흐름은 기록을 보지 않는다
          seen: _historyFor(data),
          // 다시 추천은 검색어마다 더 많이 모은다 (H4: 활동은 3곳씩이라 몇 곳만 돌다가 '없음'이 됐다)
          perQuery: 6,
          reachable: reachesNext,
          // 채팅에서 말한 종류로 못 찾으면 엉뚱한 기본 검색어(오락실·노래방 등)로 넘어가지 않는다 (G6)
          strictQueries: chatQueries && identical(words, queries),
        );

    var found = await collect(firstQueries);
    // "조용한 곳으로"처럼 바라면 시끄러운 업종(노래방·오락실·호프 등)은 후보에서 뺀다 (G6)
    if (wish.contains('조용')) {
      found = _filterFound(found, (p) => !hitsAvoidWords(p.categoryName, const ['시끄러운 곳']));
    }
    // 2026-11-24 버그 점검 H4: 이름으로 뺀 뒤 후보가 비면 이 칸의 다른 종류·기본 검색어로 넓혀 한 번 더 찾는다.
    // (채팅에서 바란 검색어가 있으면 그 말과 다른 곳이 들어가지 않게 넓히지 않는다.
    //  검색이 실패해서 빈 것이면 넓혀도 소용없어서 바로 연결 문제로 알린다, H11·L2)
    if (found.all.isEmpty && !found.failed && (queries == null || queries.isEmpty)) {
      // 처음에 찾은 검색어 (기획 검색어가 없으면 기본 검색어로 찾았다)
      final planned = plan?.queries[slot] ?? const <String>[];
      final wider = _widerQueries(
        slot,
        stop.category,
        data,
        visitAt,
        tried: firstQueries ?? (planned.isNotEmpty ? planned : _defaultQueries(slot, data, at: visitAt)),
      );
      if (wider.isNotEmpty) found = _mergeFound(found, await collect(wider));
    }
    if (found.all.isEmpty) {
      // L2: 검색이 실패해서 못 찾았으면 '걸어갈 곳이 없음'이 아니라 연결 문제로 알린다
      if (found.failed) throw const CourseSearchException();
      return null;
    }
    final wishNote = wish.isEmpty ? '' : ' 사용자가 바라는 것: "$wish". 이걸 가장 먼저 맞춰.';

    // AI가 좋은 순 후보 중에서 고른다. 넘긴 장소를 알려 줘서 비슷한 곳을 피하게 한다.
    final pick = found.shortlist.isEmpty
        ? null
        : await _ai.pick(
            data,
            plan ?? AiCoursePlan(slots: [slot], queries: const {}, concept: ''),
            {slot: found.shortlist},
            note: (_rejected.isEmpty
                    ? '이 칸의 장소를 다른 곳으로 바꾸려고 해.'
                    : '이 칸의 장소를 다른 곳으로 바꾸려고 해. 사용자가 마음에 안 들어서 넘긴 곳: '
                        '${_rejected.join(', ')}. 넘긴 곳들에서 취향을 짐작해서, 비슷한 느낌은 피하고 더 맞을 만한 곳을 골라.') +
                wishNote,
            // 탈것으로 가는 먼 곳을 바꾸면 '조금 걷지만' 대신 탈것으로 간다고 알린다 (2026-12-05)
            rideSlots: rideIn ? {slot} : const {},
          );
    final choice = pick?.picks[slot];
    // AI가 id 대신 가게 이름으로 답해도 맞춰 본다 (G1)
    final candidate = choice == null ? null : matchPick(found.shortlist, choice.$1);
    var place = candidate?.place;
    var fromAi = candidate != null;

    // 앞 장소 → 새 장소, 새 장소 → 다음 장소가 모두 걸어서 기준([maxWalk]분, 걷기 싫으면 10분) 안이어야 한다 (H2).
    // AI가 고른 곳이 넘거나 AI가 못 고르면 좋은 순(확인한 곳 먼저, M6)으로 기준 안이고 확인을 통과한 곳(M1),
    // 그런 곳이 없으면 바꾸지 않는다(null).
    if (place != null && !await _fitsWalk(from, place, next, maxWalk)) {
      debugPrint('다시 추천: ${place.name}은(는) 앞·뒤 장소에서 걸어서 $maxWalk분을 넘어 다른 곳을 찾음');
      place = null;
    }
    // 2026-12-07 규칙 다시 짜기 (기기 확인: 30분 안으로 골랐는데 다시 추천한 AK플라자 홍대가 카페에서 대중교통 31분):
    // 앞 장소에서 탈것으로 가는 곳이면 그 구간도 고른 '어디까지' 안이어야 한다 ([rideWithinRange], 처음 코스와 같은 기준).
    // 재는 곳은 [farRideChecks]곳까지 (대중교통 길찾기 하루 한도).
    var rideChecks = 0;
    Future<bool> rideOk(KakaoPlace p) async {
      final at = _normalizeCoordinate(p.x, p.y);
      if (before == null || at == null || !RideLegs.isRide(data.transportMode, maxWalk, before, at)) return true;
      if (rideChecks >= farRideChecks) return false;
      rideChecks++;
      return await rideWithinRange(data.transportMode, data.reachRange.minutes, before, at, visitAt) != null;
    }

    if (place != null && !await rideOk(place)) {
      debugPrint('다시 추천: ${place.name}은(는) 앞 장소에서 ${data.transportMode.label}로 ${data.reachRange.label}이 아니라서 다른 곳을 찾음');
      place = null;
    }
    if (place == null) {
      final accept = _acceptFrom(found, data, visitAt, stayMinutes: stayMinutes, slot: slot);
      final hit = await _firstWithinWalk(
        from,
        found.all,
        maxWalk,
        to: next,
        accept: (p) async => await accept(p) && await rideOk(p),
      );
      if (hit == null) {
        // 먼 동네에 고른 거리 안인 곳이 없으면 앞 장소 근처에서 다시 찾는다 (걸어서 잇는 곳으로)
        if (rideIn) {
          debugPrint('다시 추천: 먼 동네에 ${data.reachRange.label}인 곳이 없어 앞 장소 근처에서 찾음');
          return findAlternative(
            data,
            CourseStop(
              category: stop.category,
              timeRange: stop.timeRange,
              name: stop.name,
              info: stop.info,
              icon: stop.icon,
              color: stop.color,
            ),
            exclude,
            nearX: nearX,
            nearY: nearY,
            nextX: nextX,
            nextY: nextY,
            queries: queries,
            wish: wish,
          );
        }
        return null;
      }
      place = hit.$1;
      fromAi = false;
    }

    final info = await _placeInfo.lookup(place);
    final result = toCourseStop(
      place,
      category: stop.category,
      timeRange: stop.timeRange,
      icon: stop.icon,
      color: stop.color,
      info: info,
    );
    // 같은 흐름이면 보여 준 곳으로 기록한다 (H1). 모임 수정은 혼자 코스 기록에 남기지 않는다.
    if (identical(data, _historyData)) _shownPlaceKeys.add(_placeKey(place));
    // 바란 활동과 다른 활동으로 바꿨는데 AI 이유가 바란 활동을 말하면 쓰지 않는다 (2026-12-07 S6, 처음 코스와 같은 규칙)
    final unmet = slot == '활동' ? unmetActivityWords(data.activities, place) : const <String>[];
    // 화장실 얘기를 한 이유도 쓰지 않고 다시 쓰게 한다 ([notInReasons], 2026-12-07)
    if (fromAi && (choice?.$2 ?? '').isNotEmpty && !mentionsAny(choice!.$2, [...unmet, ...notInReasons])) {
      return result.withReason(choice.$2);
    }
    // AI가 못 고른 경우에도 이유는 따로 붙인다. 새 곳도 앞 장소에서 탈것으로 가면 그렇게 알린다.
    final rideNow = rideIn && RideLegs.isRide(data.transportMode, maxWalk, before, _normalizeCoordinate(place.x, place.y));
    return (await _withReasons(
      data,
      [result],
      [info],
      byRide: rideNow ? const {0} : const {},
      notAbout: unmet.isEmpty ? const {} : {0: unmet},
    ))
        .first;
  }

  /// 앞 장소에서 탈것으로 옮겨 가는 장소의 번호들 ([RideLegs.isRide], 걷기만이면 빈 집합). AI가 이유를 쓸 때 알려 준다 (2026-12-05)
  static Set<int> rideStops(TransportMode mode, int walkLimit, List<CourseStop> stops) => {
        for (var i = 1; i < stops.length; i++)
          if (RideLegs.isRide(
            mode,
            walkLimit,
            stops[i - 1].hasCoordinate ? (stops[i - 1].x!, stops[i - 1].y!) : null,
            stops[i].hasCoordinate ? (stops[i].x!, stops[i].y!) : null,
          ))
            i,
      };

  /// 이유가 빈 장소들에 AI 추천 이유를 한 번에 붙인다. AI가 실패하면 그대로 (화면에 이유 상자가 안 보인다).
  /// [byRide]: [stops] 중 앞 장소에서 탈것으로 옮겨 가는 곳의 번호 ([rideStops])
  /// [notAbout]: [stops] 번호 → 이유에 쓰면 안 되는 낱말 (바란 활동이 아닌 활동 칸, [unmetActivityWords]).
  /// AI에게 그 낱말을 쓰지 말라고 하고, 그래도 쓰면 그 이유는 붙이지 않는다 (2026-12-07 S6).
  Future<List<CourseStop>> _withReasons(
    CourseFlowData data,
    List<CourseStop> stops,
    List<GooglePlace?> infos, {
    Set<int> byRide = const {},
    Map<int, List<String>> notAbout = const {},
  }) async {
    final missing = [
      for (var i = 0; i < stops.length; i++)
        if (stops[i].reason.isEmpty) i,
    ];
    if (missing.isEmpty) return stops;

    final reasons = await _ai.explain(
      data,
      [
        for (final i in missing)
          (
            name: stops[i].name,
            category: stops[i].info.split('·').first.trim(),
            info: i < infos.length && infos[i] != null ? PlaceInfoService.summaryFor(infos[i]!) : '',
          ),
      ],
      byRide: {
        for (var k = 0; k < missing.length; k++)
          if (byRide.contains(missing[k])) k,
      },
      notAbout: {
        for (var k = 0; k < missing.length; k++)
          if (notAbout[missing[k]] case final words? when words.isNotEmpty) k: words,
      },
    );
    if (reasons == null) return stops;

    final result = List.of(stops);
    for (var k = 0; k < missing.length; k++) {
      final reason = reasons[k];
      if (reason.isEmpty) continue;
      if (mentionsAny(reason, notAbout[missing[k]] ?? const [])) {
        debugPrint('${stops[missing[k]].name}: 다시 쓴 이유 "$reason"도 이곳에 없는 활동을 말해서 붙이지 않음');
        continue;
      }
      if (mentionsAny(reason, notInReasons)) {
        debugPrint('${stops[missing[k]].name}: 다시 쓴 이유 "$reason"도 화장실 얘기라 붙이지 않음');
        continue;
      }
      result[missing[k]] = stops[missing[k]].withReason(reason);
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
  /// 모든 검색어가 실패하면(연결 문제) [CourseSearchException]을 던진다 (화면이 '연결 문제'로 알린다, L2)
  Future<List<KakaoPlace>> searchForEdit(
      CourseFlowData data,
      List<String> queries,
      ) async {
    final location = data.meetingLocation ??
        CourseApiServiceLocation.selectedLocation;
    if (location == null) {
      throw Exception('만날 장소가 정해지지 않았어요.');
    }
    final found = await _searchWithFallbacks(queries, location);
    // '가볼만한곳'(관광,명소)에 섞여 나오는 먹자골목·관광안내소·명예도로 등은 활동 칸과 같은 기준으로 뺀다
    final cleaned = queries.contains('가볼만한곳')
        ? found.where((p) => !_isExcludedActivity(p) && !isActivityNoise(p)).toList()
        : found;
    return _excludeAvoided(cleaned, data);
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
  /// [lead]: 1번 앞에 비울 시간(분). 다른 동네 가게까지 탈것으로 갈 때 ([RideLegs.startLeadMinutes], 2026-12-09).
  /// 그만큼 늦게 시작하고 약속 끝 시각은 그대로라, 남은 시간을 칸마다 다시 나눈다.
  /// [lead]를 주지 않으면 다른 동네에서 고른 가게까지 가는 시간([RideLegs.awayLead])을 쓴다 (2026-12-10 모임도 같게)
  List<String> timeSlotsFor(CourseFlowData data, List<String> categories, {int? lead}) {
    if (categories.isEmpty) return const [];
    lead ??= RideLegs.awayLead(data);
    final kinds = categories.map(slotOf).toList();
    final meet = data.startTime.hour * 60 + data.startTime.minute;
    final whole = data.durationHours * 60;
    // 칸마다 30분은 남긴다
    final room = whole - 30 * kinds.length;
    final ahead = lead <= 0 || room <= 0 ? 0 : (lead < room ? lead : room);
    final start = meet + ahead;
    final total = whole - ahead;
    // 영화·공연을 골랐으면 활동 칸을 길게 (2026-11-25 사용 테스트 S13·S24·S26: 50분 칸에 영화관이 들어갔다)
    final minActivity = wantsLongActivity(data) ? longActivityMinutes : 0;
    final longCafe = studiesAtCafe(data);

    final bounds = splitMinutes(start: start, total: total, kinds: kinds, minActivity: minActivity, longCafe: longCafe);
    // 기본 순서(식사 → 카페 → 활동)이고 식사 시각을 옮기지 않았고 머무는 시간 상한도 걸리지 않았으면 처음 추천과 같은 시간을 쓴다.
    // 1번 앞을 비웠으면 같은 나누기를 남은 시간에 (식사 뒤 10분 이동도 같다)
    if (minActivity == 0 &&
        kinds.join() == slots.join() &&
        bounds[1] == splitMinutes(start: start, total: total, kinds: kinds, keepMeal: true)[1] &&
        _sameBounds(bounds, splitMinutes(start: start, total: total, kinds: kinds, capStays: false))) {
      return ahead == 0 ? _timeSlots(data) : _timeSlotsAt(start, total);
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
    // AI가 없으면 기본 순서 (2시간 이하는 2곳, S7)
    final base = picked.isNotEmpty
        ? List.of(picked)
        : lateBarInsteadOfCafe(data, activityWhenOpen(data, mealInWindow(data, aiSlots ?? defaultSlotsFor(data))));
    if (startSlot == null) return base;
    final count = picked.isNotEmpty ? picked.length : defaultStopCount(data);
    return [startSlot, ...base.where((s) => s != startSlot)].take(count).toList();
  }

  /// 고른 활동이 활동 칸 시각에 모두 닫으면(저녁 공방·전시 등) 활동 칸을 고른 활동 중 하나라도 여는 더 이른 자리로 옮긴다.
  /// 식사가 점심·저녁 시간대에 남는 자리만 ([mealFits]). 사용자가 코스 구성을 고르지 않았을 때만 쓴다 ([courseOrder]).
  /// (2026-12-08 혼자 코스 시험 S16: 문래 토요일 17시에 만들기를 골랐는데 카페 → 식사 → 활동(19:40)이라 공방이 닫아
  /// 볼링장이 들어갔다. 활동 → 식사 → 카페면 17시에 공방, 18시 넘어 저녁이다)
  static List<String> activityWhenOpen(CourseFlowData data, List<String> order) {
    final a = order.indexOf('활동');
    if (a <= 0) return order;
    final who = _companionsOf(data);
    final picked = [
      for (final v in ActivityCatalog.slotValues(data.activities))
        if (ActivityCatalog.queriesFor(v, who: who).isNotEmpty) v,
    ];
    if (picked.isEmpty) return order;
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final total = data.durationHours * 60;
    final date = data.date ?? Kst.now();
    final minActivity = wantsLongActivity(data) ? longActivityMinutes : 0;
    bool open(List<String> o) {
      final bounds = splitMinutes(
          start: start, total: total, kinds: o, minActivity: minActivity, longCafe: studiesAtCafe(data));
      final at = DateTime(date.year, date.month, date.day).add(Duration(minutes: bounds[o.indexOf('활동')]));
      return picked.any((v) => choiceQueriesAt(v, who, at).isNotEmpty);
    }

    if (open(order)) return order;
    for (var i = 0; i < a; i++) {
      final moved = List.of(order)
        ..removeAt(a)
        ..insert(i, '활동');
      if (open(moved) && mealFits(data, moved)) return moved;
    }
    return order;
  }

  /// 카페 칸이 이 시각(분)부터면 카페 대신 술집을 둔다 ([lateBarInsteadOfCafe]). 카페는 대부분 22시에 닫아서
  /// 21시 반부터 45분 넘게 머물 곳이 거의 없다.
  static const int lateCafeFrom = 21 * 60 + 30;

  /// 밤 늦은 카페 칸 대신 술집(2차) (2026-12-08 혼자 코스 시험 S12: 이태원 금 21시 → 22시 넘은 카페 칸에 연 카페가 없어
  /// 카페가 통째로 빠지고 2곳 코스가 됐다. 그 사람은 술집 자리 조건 '조용한 바'까지 골랐다).
  /// 혼자 코스에서 코스 구성을 고르지 않았고 카페 칸이 [lateCafeFrom]부터면 카페를 빼고 술집을 맨 뒤에 둔다.
  /// 술집을 넣지 않는 사람([barAllowed])이거나, 그렇게 바꾸면 식사가 식사 시간대를 벗어나면 그대로.
  /// (술집은 고른 사람만 넣는다는 규칙의 예외: 카페가 닫는 밤에만. 코스 안내가 알린다 [courseNotices])
  static List<String> lateBarInsteadOfCafe(CourseFlowData data, List<String> order) {
    if (data.mode != FlowMode.solo || data.courseSlots.isNotEmpty) return order;
    final cafe = order.indexOf('카페');
    if (cafe < 0 || order.contains('술집') || !barAllowed(data)) return order;
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final bounds = splitMinutes(
        start: start, total: data.durationHours * 60, kinds: order, longCafe: studiesAtCafe(data));
    if (bounds[cafe] < lateCafeFrom) return order;
    final moved = [...order.where((s) => s != '카페'), '술집'];
    if (mealFits(data, order) && !mealFits(data, moved)) return order;
    debugPrint('밤 ${bounds[cafe] ~/ 60}시 넘은 카페 칸이라 카페 대신 술집을 맨 뒤에 (${moved.join(' → ')})');
    return moved;
  }

  /// 술집(2차)을 넣어도 되는 사람: 술자리를 피하지 않고, 아이와 함께가 아니고, 차로 가는 코스(운전)가 아님
  static bool barAllowed(CourseFlowData data) =>
      !data.avoidFactors.contains('술자리') && !withKids(data) && data.transportMode != TransportMode.car;

  static List<String> mealInWindow(CourseFlowData data, List<String> order) {
    final meal = order.indexOf('식사');
    if (meal < 0) return order;
    if (mealFits(data, order)) return order;
    for (var i = 0; i < order.length; i++) {
      if (i == meal) continue;
      final moved = List.of(order)
        ..removeAt(meal)
        ..insert(i, '식사');
      if (mealFits(data, moved)) return moved;
    }
    return order;
  }

  /// 이 순서면 식사 칸이 점심·저녁 시간대에 시작하는지 (식사 칸이 없으면 true)
  static bool mealFits(CourseFlowData data, List<String> order) {
    final meal = order.indexOf('식사');
    if (meal < 0) return true;
    final start = data.startTime.hour * 60 + data.startTime.minute;
    final bounds = splitMinutes(start: start, total: data.durationHours * 60, kinds: order);
    final at = bounds[meal];
    // 2026-12-08: 맨 뒤 식사가 브레이크 타임이 끝난 17시부터면 이른 저녁으로 본다 ([splitMinutes]가 17시까지 늦춘다)
    if (meal == order.length - 1 && at >= breakTimeEnd && at < _mealWindows.last.$1) return true;
    return _mealWindows.any((w) => at >= w.$1 && at <= w.$2 - 60);
  }

  /// 식사 시간대 (분). 점심 11:00~14:00, 저녁 17:30~20:30 (docs/specs/course_rules.md R1)
  static const _mealWindows = [(11 * 60, 14 * 60), (17 * 60 + 30, 20 * 60 + 30)];

  /// 식당 브레이크 타임(보통 15~17시)이 끝나는 시각(분). 맨 뒤 식사를 저녁 시간대까지 못 늦출 때 이때까지는 늦춘다
  static const int breakTimeEnd = 17 * 60;

  /// 식사 시각을 맞추려고 활동 칸을 줄일 때 남기는 최소 시간 (2026-11-25 사용 테스트 S01)
  static const int _minActivityMinutes = 50;

  /// 칸별 시간 비중: 식사 1.5 · 카페 1 · 활동 1.25 · 술집 1.5 (docs/specs/course_rules.md R1)
  /// 2026-11-25 활동 칸 다시 짜기: 전에는 식사·카페 1.5, 활동 1이라 3시간 코스의 활동이 45분이었다.
  /// 방탈출(설명 포함 70~90분)·전시(60~90분)를 하기엔 짧아서, R1에 적어 둔 비중으로 바꿨다 (3시간이면 활동 60분, 카페 45분 안팎).
  static double slotWeight(String slot) => switch (slot) {
        '활동' => 1.25,
        '카페' => 1.0,
        _ => 1.5,
      };

  /// 영화·공연처럼 오래 걸리는 활동에 필요한 시간(분). 영화 한 편 + 앞뒤 여유 (2026-11-25 사용 테스트 S13·S24·S26)
  static const int longActivityMinutes = 110;

  /// 칸마다 머무는 가장 긴 시간(분). 비중대로 나눠 이보다 길어지면 넘는 시간은 상한 없는 칸(활동)으로 보낸다 ([splitMinutes]).
  /// 2026-12-08 혼자 코스 시험: 6시간 세 곳이면 떡볶이집에 2시간 25분, 5시간이면 해장국집·이탈리안에 2시간이 잡혔다.
  /// 활동(놀거리·볼거리)은 길어도 되고, 카공(콘센트·카공)을 고른 카페는 오래 앉아 있어도 된다 ([longCafe]).
  static int? stayCap(String slot, {bool longCafe = false}) => switch (slot) {
        '식사' => 100,
        '카페' => longCafe ? 180 : 90,
        '술집' => 150,
        _ => null,
      };

  /// 카페에서 공부·작업하려는지 (카페 자리 조건으로 콘센트·카공을 골랐는지). 카페 칸을 길게 둬도 된다 ([stayCap])
  static bool studiesAtCafe(CourseFlowData data) =>
      PlaceConditions.labelsFor(data.activeConditions, '카페').contains('콘센트·카공');

  /// 비중대로 나눈 칸 길이([lengths], 분)에 머무는 시간 상한([caps])을 건다. 넘는 시간은 상한에 걸리지 않은 칸에 비중대로 나눈다.
  /// 받을 칸이 없으면 (식사·카페만 고른 긴 약속) 그대로 둔다.
  static void _capStays(List<double> lengths, List<double> weights, List<int?> caps) {
    final original = List.of(lengths);
    final fixed = <int>{};
    while (true) {
      final over = [
        for (var i = 0; i < lengths.length; i++)
          if (!fixed.contains(i) && caps[i] != null && lengths[i] > caps[i]!) i,
      ];
      if (over.isEmpty) return;
      var surplus = 0.0;
      for (final i in over) {
        surplus += lengths[i] - caps[i]!;
        lengths[i] = caps[i]!.toDouble();
        fixed.add(i);
      }
      final free = [for (var i = 0; i < lengths.length; i++) if (!fixed.contains(i)) i];
      if (free.isEmpty) {
        lengths.setAll(0, original);
        return;
      }
      final share = free.fold<double>(0, (a, i) => a + weights[i]);
      for (final i in free) {
        lengths[i] += surplus * weights[i] / share;
      }
    }
  }

  static bool _sameBounds(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 오래 걸리는 활동(영화)을 골랐는지 (2026-12-03: '공연·영화' → '영화')
  /// 2026-12-03 활동 세분화: 활동 표에서 2시간 가까이 걸리는 것(영화·찜질방·한복 입기)을 하나라도 골랐는지
  static bool wantsLongActivity(CourseFlowData data) => ActivityCatalog.longChoices(data.activities).isNotEmpty;

  /// 영업시간을 몰라도 이른 아침·밤 칸에서 빼지 않는 곳 (2026-11-25 활동 시험)
  /// - 공원·거리·하천·호수·숲·도보길: 영업시간이 없다 (밤 9시 반 사당에서 남현예술정원·사당만남의공원이 '영업시간 모름'으로 빠지고
  ///   어린이공원만 남았다). 밤에 갈 만한지는 매력 점수([activityAppealPenalty])가 따로 본다.
  /// - 멀티플렉스 영화관(CGV·롯데시네마·메가박스): 밤늦게까지 상영한다 (노원 20:40에 롯데시네마가 빠지고 교회 공연장이 들어갔다)
  /// 블로그 후기로 본 자리 조건에 카카오맵 시설·좌석·안내를 더한다 (2026-12-10).
  /// 후기로 '있다·없다'를 이미 가렸으면 그대로 두고, 모르거나 엇갈릴 때만 카카오맵에 적힌 것으로 정한다.
  /// 근거 글은 '카카오맵 정보'.
  static List<ConditionEvidence> _withKakaoEvidence(
    List<ConditionEvidence> found,
    List<String> labels,
    KakaoPlaceHours? kakao,
  ) {
    if (kakao == null || labels.isEmpty) return found;
    // 2026-12-10 카카오맵 키워드(분위기·방문 목적·좌석·시설)로 모든 조건을 본다 ([PlaceConditions.kakaoVerdict])
    ConditionVerdict? kakaoSays(String label) => PlaceConditions.kakaoVerdict(label, kakao);
    final out = [...found];
    for (final label in labels) {
      final says = kakaoSays(label);
      if (says == null) continue;
      final i = out.indexWhere((e) => e.label == label);
      if (i >= 0 && (out[i].verdict == ConditionVerdict.yes || out[i].verdict == ConditionVerdict.no)) continue;
      final e = ConditionEvidence(label, says, quote: kakaoQuote, blogs: 0);
      if (i >= 0) {
        out[i] = e;
      } else {
        out.add(e);
      }
    }
    return out;
  }

  /// 확인한 정보 줄에 넣는 카카오맵 정보 (2026-12-10). 예:
  /// ['카카오맵 평점 4.6(484)', '카카오맵 리뷰 장점: 분위기·맛', '좌석: 테라스·단체석', '분위기: 아늑한·감성적인']
  static List<String> kakaoFacts(KakaoPlaceHours? k, {required bool withRating}) {
    if (k == null) return const [];
    final top = [for (final (n, c) in k.strengths) if (c >= 3) n].take(2).toList();
    return [
      if (withRating && k.rating != null && k.reviews > 0) '$kakaoRatingPrefix${k.rating!.toStringAsFixed(1)}(${k.reviews})',
      if (top.isNotEmpty) '$kakaoStrengthPrefix${top.join('·')}',
      if (k.seats.isNotEmpty) '좌석: ${k.seats.take(3).join('·')}',
      if (k.moods.isNotEmpty) '분위기: ${k.moods.take(2).join('·')}',
    ];
  }

  static const String kakaoRatingPrefix = '카카오맵 평점 ';
  static const String kakaoStrengthPrefix = '카카오맵 리뷰 장점: ';

  /// 카카오맵 시설 정보로 정한 조건의 근거 글
  static const String kakaoQuote = '카카오맵 정보';

  static bool hoursNotNeeded(KakaoPlace place) =>
      isOutdoorSpot(place) ||
      const ['CGV', '롯데시네마', '메가박스'].any(place.categoryName.split('>').map((s) => s.trim()).contains);

  // ── 날씨 (2026-12-07, docs/specs/weather.md) ──

  /// 약속 시간 날씨를 [CourseFlowData.weather]에 채운다. 같은 약속(만나는 곳·날짜·시각)으로 이미 받았으면 그대로 둔다.
  /// 예보를 못 받으면(연결 문제, 16일보다 먼 약속) null로 두고 코스는 날씨 없이 짠다. [WeatherService.timeout]을 넘기지 않는다.
  static Future<void> prepareWeather(CourseFlowData data) async {
    final key = WeatherService.keyOf(data);
    if (key == null) {
      data.weather = null;
      data.weatherFor = null;
      return;
    }
    if (data.weatherFor == key && data.weather != null) return;
    final weather = await WeatherService.instance.forFlow(data);
    // 받는 동안 약속이 바뀌었으면 쓰지 않는다
    if (WeatherService.keyOf(data) != key) return;
    data.weather = weather;
    data.weatherFor = weather == null ? null : key;
  }

  /// 날씨 때문에 활동을 실내에서 찾는지 (약속 시간에 비·눈·미세먼지 나쁨·체감 -10° 이하·33° 이상)
  static bool indoorOnly(CourseFlowData data) => data.weather?.avoidOutdoor ?? false;

  /// 날씨를 그대로 맞는 곳: 공원·거리·하천·호수·숲·산·광장([isOutdoorSpot]), 한강공원, 궁·문화유적, 테마파크, 동물원,
  /// 수목원·식물원, 섬, 캠핑장 등. 카카오 업종 실측(2026-12-07): 창덕궁 '문화유적 > 고궁,궁', 서울대공원 '테마파크',
  /// 노들섬 '섬 > 섬(내륙)', 난지캠핑장 '숙박 > 야영,캠핑장', 서울식물원 '수목원,식물원', 잠실야구장 '야구장 > 프로야구장'.
  /// 실내인 곳은 뺀다: 롯데월드 어드벤처('테마파크'), 주렁주렁('동물원 > 실내동물원'), 고척스카이돔.
  static bool isWeatherExposed(KakaoPlace place) {
    if (isOutdoorSpot(place) || HanRiverParks.isHanRiver(place.name, id: place.id)) return true;
    final segments = place.categoryName.split('>').map((s) => s.trim()).toList();
    if (segments.contains('실내동물원') || const ['실내', '롯데월드', '스카이돔'].any(place.name.contains)) return false;
    const exposed = [
      '문화유적', '고궁,궁', '테마파크', '동물원', '수목원,식물원', '섬', '야영,캠핑장', '해수욕장', '계곡', '휴양림',
      '골프장', '프로야구장',
    ];
    return segments.any(exposed.contains);
  }

  /// 날씨 때문에 실내에서 찾을 때 더 찾는 활동 검색어 (실내 놀거리, 카카오에서 결과가 나오는 말)
  static const List<String> rainyActivityQueries = ['전시', '보드게임카페', '방탈출', '볼링장', '서점', '복합쇼핑몰', '오락실', '코인노래방'];

  /// [rainyActivityQueries] 중 [at]에 여는 것, 누구와에 맞는 것, 그 칸 시간([stayMinutes]) 안에 끝나는 것 4개까지
  static List<String> indoorActivityQueries(CourseFlowData data, {required DateTime at, required int stayMinutes}) {
    final unfit = [for (final w in _companionsOf(data)) ...?_activityUnfitWords[w]];
    final short = stayMinutes < longActivityMinutes - 10;
    return [
      for (final q in rainyActivityQueries)
        if (!activityQueryClosedAt(q, at) && !unfit.any(q.contains) && !(short && ActivityCatalog.isLongQuery(q))) q,
    ].take(4).toList();
  }

  /// 코스 안내의 날씨 한 줄 (날씨가 괜찮거나 모르면 null). [activity]: 코스의 활동 칸 장소 (없으면 null)
  /// - 활동이 실내면 "비 예보(70%)가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요"
  /// - 실내가 근처에 없어 야외가 들어갔으면 "… 실내 활동을 찾았는데 근처에 없어 ○○을 넣었어요. …"
  /// - 활동 칸이 없으면 "약속 시간에 비 예보(70%)가 있어요. …"
  static String? weatherNotice(CourseFlowData data, KakaoPlace? activity) {
    final weather = data.weather;
    if (weather == null) return null;
    if (activity == null) return weather.notice();
    final exposed = isWeatherExposed(activity);
    return weather.notice(droppedOutdoor: !exposed, keptOutdoor: exposed ? activity.name : null);
  }

  /// 영업시간이 없는 야외 장소 (공원·거리·하천·호수·숲·산·도보길·광장)
  static bool isOutdoorSpot(KakaoPlace place) {
    final segments = place.categoryName.split('>').map((s) => s.trim()).toList();
    const outdoor = ['공원', '테마거리', '카페거리', '하천', '호수', '숲', '산', '도보여행', '도보서울한양도성', '광장'];
    return segments.any((s) => outdoor.contains(s) || s.endsWith('공원'));
  }

  /// 영화관·공연장·놀이공원처럼 한 번 들어가면 2시간 넘게 있는 곳인지 (카카오 업종·이름)
  /// (2026-11-25 활동 시험: 20:45~22:00 75분 칸에 롯데월드 어드벤처)
  /// 카카오 '테마파크'에는 서울어린이대공원·호러스위치처럼 짧게 둘러보는 곳도 있어서 놀이공원은 이름으로 본다.
  static bool isLongActivity(KakaoPlace place) {
    final text = '${place.categoryName} ${place.name}';
    return const [
          '영화관', '공연장', '연극극장', 'CGV', '메가박스', '롯데시네마', '시네마',
          '놀이공원', '롯데월드 어드벤처', '롯데월드어드벤처', '서울랜드', '에버랜드',
        ].any(text.contains) ||
        // 2026-12-03 활동 세분화: 찜질방·한복 대여점도 2시간은 걸린다 (활동 표의 머무는 시간)
        ActivityCatalog.isLongPlace(place.categoryName, place.name);
  }

  /// 칸마다 시작·끝 시각(분)을 나눈다. 결과는 칸 수 + 1개의 경계 (첫 값 = 시작, 끝 값 = 끝).
  /// 1. 칸 비중(식사·카페 1.5, 활동 1)대로 나눈다.
  /// 2. 식사가 점심·저녁 시간대에 걸치는 약속인데 식사가 그 시간대 밖이면, 앞뒤 칸 시간을 늘리고 줄여서
  ///    식사를 시간대 안으로 옮긴다. 다른 칸은 30분 이상 남기고, 필요하면 식사를 60분까지 줄인다.
  ///    (식사가 맨 앞이거나 맨 뒤면 시작·끝에 붙어 있어서 옮기지 않는다)
  /// [keepMeal]: 2번을 하지 않는다 (비교용)
  /// [minActivity]: 활동 칸에 줄 최소 시간(분). 영화처럼 오래 걸리는 활동을 골랐을 때 ([longActivityMinutes]).
  ///   다른 칸은 45분 이상 남기고, 그만큼 안 되면 될 수 있는 만큼만 늘린다.
  /// 2026-11-25 사용 테스트 S01: 식사를 점심 시간대로 당기려고 앞의 활동을 30분까지 줄였다 (13:00~13:30 소품샵).
  /// 활동은 [_minActivityMinutes]분 아래로는 줄이지 않는다.
  /// [capStays]: 1번에서 칸마다 머무는 시간 상한([stayCap])을 건다 (2026-12-08. false는 비교용). [longCafe]: 카공 카페.
  static List<int> splitMinutes({
    required int start,
    required int total,
    required List<String> kinds,
    bool keepMeal = false,
    int minActivity = 0,
    bool capStays = true,
    bool longCafe = false,
  }) {
    final weights = [for (final k in kinds) slotWeight(k)];
    final activity = kinds.indexOf('활동');
    var activityFloor = _minActivityMinutes;
    if (minActivity > 0 && activity >= 0 && kinds.length > 1) {
      final others = weights.fold<double>(0, (a, b) => a + b) - weights[activity];
      // 다른 칸이 비중대로 나눠도 가장 짧은 칸이 45분은 되게 (카페 비중이 작아서 칸 수 × 45분보다 더 남겨야 한다)
      final lightest = [for (var i = 0; i < kinds.length; i++) if (i != activity) weights[i]].reduce(math.min);
      final room = (total - 45 * others / lightest).floor();
      final want = math.min(minActivity, room);
      // 그래도 영화 한 편이 안 들어가면 늘리지 않는다 (다른 칸만 줄어든다. 2시간 코스에서 식사가 45분이 됐다)
      if (want >= minActivity - 10 && want > total * weights[activity] / (others + weights[activity])) {
        weights[activity] = want * others / (total - want);
        activityFloor = math.max(activityFloor, want);
      }
    }
    final sum = weights.fold<double>(0, (a, b) => a + b);
    final unit = total / sum;
    int round5(num minutes) => (minutes / 5).round() * 5;

    // 칸 길이: 비중대로 나누고, 머무는 시간 상한을 넘는 칸은 넘는 만큼 활동 칸으로 보낸다
    final lengths = [for (final w in weights) unit * w];
    if (capStays) _capStays(lengths, weights, [for (final k in kinds) stayCap(k, longCafe: longCafe)]);
    final bounds = [
      for (var i = 0; i <= kinds.length; i++) start + round5(lengths.take(i).fold<double>(0, (a, b) => a + b)),
    ];
    bounds[kinds.length] = start + total;

    // [first]번부터 [count]칸을 [from, to]에 비중대로 다시 나눈다 (머무는 시간 상한도 같게). 결과는 칸마다 시작 시각
    List<int> spread(int from, int to, int first, int count) {
      final w = weights.sublist(first, first + count);
      final s = w.fold<double>(0, (a, b) => a + b);
      final lengths = [for (final x in w) (to - from) * x / s];
      if (capStays) {
        _capStays(lengths, w, [for (final k in kinds.sublist(first, first + count)) stayCap(k, longCafe: longCafe)]);
      }
      return [for (var i = 0; i < count; i++) from + round5(lengths.take(i).fold<double>(0, (a, b) => a + b))];
    }

    final meal = kinds.indexOf('식사');
    final end = start + total;
    // 약속과 겹치는 식사 시간대
    final window = _mealWindows
        .where((w) => w.$1 < end && w.$2 > start)
        .firstOrNull;
    const minMeal = 60;

    // 식사가 맨 뒤인데 시간대 시작보다 조금 일찍 시작하면(예: 17:25) 시간대 시작(17:30)으로 늦춘다.
    // 끝은 약속 끝이라 식사만 조금 짧아진다 (60분은 남긴다). 2026-11-25: 칸 비중을 바꾸고 15시 시작 4시간의
    // 활동 → 카페 → 식사가 17:25 시작이 되어, 식사 시간대 판단에서 빠졌다.
    // 2026-12-08 (혼자 코스 시험 S01): 14시 시작 4시간이면 식사가 16:25에 시작해서 브레이크 타임(15~17시)에 문 연 곳이
    // 곱창집 하나뿐이었다. 저녁 시간대(17:30)까지 못 늦추면 브레이크 타임이 끝나는 17시([breakTimeEnd])까지라도 늦춘다.
    // (점심 시간대의 30분 늦추기는 그대로 둔다: 10:55 식사 → 11:00)
    if (!keepMeal && meal == kinds.length - 1 && meal > 0 && window != null) {
      final mealStart = bounds[meal];
      int? target;
      if (mealStart < window.$1 && window.$1 - mealStart <= 30 && end - window.$1 >= minMeal) {
        target = window.$1;
      } else if (window.$1 > breakTimeEnd && mealStart < breakTimeEnd) {
        final latest = math.min(window.$1, end - minMeal);
        if (latest >= breakTimeEnd) target = latest;
      }
      if (target != null) return [...spread(start, target, 0, meal), target, end];
    }

    if (keepMeal || meal <= 0 || meal == kinds.length - 1) return bounds;

    final mealStart = bounds[meal];
    final mealLength = bounds[meal + 1] - mealStart;

    // 식사가 이미 시간대 안이면 그대로
    if (window == null) return bounds;

    // 식사 "시작"이 시간대 안이면 된다. 끝나는 시각은 시간대를 조금 넘어도 괜찮다.
    // (저녁: 17:30~19:30 사이에 시작, 점심: 11:00~13:00 사이에 시작)
    const minOther = 30;
    final lastStart = window.$2 - minMeal;
    if (mealStart >= window.$1 && mealStart <= lastStart) return bounds;
    // 다른 칸을 줄일 수 있는 한계: 카페·술집 30분, 활동 [activityFloor]분 (원래 그보다 짧으면 그 길이)
    int minOf(int i) =>
        kinds[i] == '활동' ? math.min(activityFloor, bounds[i + 1] - bounds[i]) : minOther;
    final earliest = start + [for (var i = 0; i < meal; i++) minOf(i)].fold<int>(0, (a, b) => a + b);
    final latest = end - [for (var i = meal + 1; i < kinds.length; i++) minOf(i)].fold<int>(0, (a, b) => a + b);

    // 너무 이르면 시간대 시작으로 늦추고, 너무 늦으면 마지막 시작 시각으로 당긴다.
    var length = mealLength;
    var target = mealStart < window.$1 ? window.$1 : lastStart;
    if (target + length > latest) length = (latest - target).clamp(minMeal, mealLength);
    target = round5(target.clamp(earliest, latest - length));
    if (target == mealStart && length == mealLength) return bounds;

    // 식사 앞 칸들은 [start, target], 뒤 칸들은 [target + length, end]에 비중대로 다시 나눈다.
    return [
      ...spread(start, target, 0, meal),
      target,
      ...spread(target + length, end, meal + 1, kinds.length - meal - 1),
      end,
    ];
  }

  // ── 친구들과 함께(모임) 추천에서 재사용하는 공개 도우미 ──

  /// 여러 검색어로 장소 후보를 모은다. (카카오 → 네이버 대체)
  /// 모두 실패해도 예전처럼 빈 목록 (모임 추천은 빈 결과로 이어 간다)
  Future<List<KakaoPlace>> searchPlaces(
      List<String> queries,
      SelectedLocation location,
      {int radius = 2000}
      ) async {
    try {
      return await _searchWithFallbacks(queries, location, radius: radius);
    } on CourseSearchException {
      return [];
    }
  }

  /// 피할 요소·못 먹는 음식에 해당하는 업종을 뺀다.
  List<KakaoPlace> excludeAvoided(
      List<KakaoPlace> places,
      CourseFlowData data,
      ) =>
      _excludeAvoided(places, data);

  /// 약속 시간대를 식사/카페/활동 시간으로 나눈다.
  List<String> timeSlots(CourseFlowData data) => _timeSlots(data);

  /// 카페 칸 후보 (모임 점수 계산(AI 실패 때)에서 쓴다). 방장이 고른 카페 종류(동네 카페·프랜차이즈)까지 맞춘다.
  /// 모두 실패해도 빈 목록 (모임 추천은 빈 결과로 이어 간다)
  Future<List<KakaoPlace>> searchCafes(CourseFlowData data, SelectedLocation location) async {
    try {
      return await _searchSlot('카페', _defaultQueries('카페', data), location, data);
    } on CourseSearchException {
      return [];
    }
  }

  /// 누구와·분위기·상황·시간대에 맞는 활동 장소 후보 (여러 종류를 섞어서)
  /// 모두 실패해도 예전처럼 빈 목록 (모임 추천은 빈 결과로 이어 간다)
  Future<List<KakaoPlace>> searchActivities(
      CourseFlowData data,
      SelectedLocation location,
      ) async {
    try {
      return await _searchMixed(_activityQueries(data), location);
    } on CourseSearchException {
      return [];
    }
  }

  bool dataHasAnyPreference(
      CourseFlowData data,
      ) {
    return data.foodTypes.isNotEmpty ||
        data.conditions.isNotEmpty ||
        data.priorities.isNotEmpty ||
        data.situation != null ||
        data.withWhom.isNotEmpty;
  }

  String _signature(
      CourseFlowData data,
      SelectedLocation location,
      ) {
    final date = data.date;
    final start = data.startPlace;
    return '${location.x},${location.y}'
        '|${data.mode}'
        '|${data.foodTypes}'
        '|${data.conditions}'
        '|${data.priorities}'
        '|${data.situation}'
        '|${data.withWhom}'
        '|${data.avoidFactors}'
        '|${data.dietaryRestrictions}'
        '|${data.strictDietary}'
        // 2026-11-24 버그 점검 H1: 걷는 시간·활동·코스 구성·카페 종류·날짜·시간·예산·시작 가게·반려동물이 바뀌어도 기록을 비운다.
        // (전에는 걷는 시간만 20분 → 10분으로 바꾸면 앞에서 보여 준 가까운 곳이 빠졌다)
        '|${data.walkLimit}'
        '|${data.activities}'
        '|${data.courseSlots}'
        '|${data.cafeKind}'
        '|${date == null ? '' : '${date.year}-${date.month}-${date.day}'}'
        '|${data.startTime.hour}:${data.startTime.minute}'
        '|${data.durationHours}'
        '|${data.budget}'
        '|${start == null ? '' : '${start.id}@${start.x},${start.y}'}'
        '|${data.withPet}';
  }

  static String _placeKey(KakaoPlace place) {
    return place.id.isNotEmpty
        ? place.id
        : place.name;
  }

  /// 여러 검색어를 순서대로 시도해서 후보를 충분히 모은다.
  /// 첫 검색어 결과가 비어 있어도 다음 검색어로 채워서 코스가 줄어들지 않게 한다.
  /// 2026-11-24 버그 점검 L2: 검색어 하나가 실패해도 나머지로 이어 가고, 시도한 검색어가 모두 실패했을 때만
  /// [CourseSearchException]을 던진다 (연결 문제를 '근처에 없음'과 구분한다).
  Future<List<KakaoPlace>> _searchWithFallbacks(
      List<String> queries,
      SelectedLocation location,
      {int radius = 2000}
      ) async {
    final merged = <KakaoPlace>[];
    final seen = <String>{};
    var attempts = 0;
    var failures = 0;

    for (final query in queries) {
      attempts++;
      final List<KakaoPlace> places;
      try {
        places = await _searchKakaoWithNaverFallback(
          query,
          location,
          radius: radius,
        );
      } on CourseSearchException {
        failures++;
        continue;
      }

      for (final place in places) {
        if (seen.add(_placeKey(place))) {
          merged.add(place);
        }
      }

      if (merged.length >= 8) {
        break;
      }
    }

    if (attempts > 0 && failures == attempts) throw const CourseSearchException();
    return merged;
  }

  /// 검색어 하나로 카카오에서 찾고, 없거나 실패하면 네이버로 찾는다.
  /// 카카오가 실패했는데 네이버로도 못 찾으면 빈 결과가 아니라 [CourseSearchException] (L2)
  Future<List<KakaoPlace>>
  _searchKakaoWithNaverFallback(
      String query,
      SelectedLocation location,
      {int radius = 2000}
      ) async {
    Object? kakaoError;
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
      kakaoError = e;
    }

    final List<KakaoPlace> converted;
    try {
      final searchQuery =
          '${location.shortAddress} $query';

      final naverPlaces =
      await _naver.searchLocal(
        searchQuery,
        display: 5,
      );

      converted = naverPlaces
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
      if (kakaoError != null) throw CourseSearchException(kakaoError);
      return [];
    }
    if (converted.isEmpty && kakaoError != null) throw CourseSearchException(kakaoError);
    return converted;
  }

  List<String> _foodQueries(
      CourseFlowData data,
      ) {
    final foods = _cuisines(data);
    if (foods.isEmpty) {
      return data.mealTime == '브런치'
          ? const ['브런치', '맛집']
          : const ['맛집', '음식점'];
    }

    // 여러 음식이면 음식마다 검색어 하나씩 (각 음식 가게가 섞여 나오게). 직접 적은 음식이 맨 앞.
    if (foods.length >= 2) {
      final main = mainFood(foods);
      return [
        for (final food in [main, ...foods.where((f) => f != main)]) foodSearchTerms(food).first,
      ];
    }

    return <String>{
      ...foodSearchTerms(foods.first),
      '맛집',
    }.toList();
  }

  /// 식당을 찾을 대표 음식: 1순위 음식 (2026-12-08 음식 1·2·3순위. 전에는 직접 적은 음식을 먼저 썼다).
  /// 칩 없이 적기만 했으면 처음 적은 음식.
  static String mainFood(List<String> foods) => FoodCatalog.normalize(foods).firstOrNull ?? foods.first;

  /// 음식 취향 → 카카오 검색어.
  /// '아시아'는 카카오 업종 '아시아음식'(동남아·베트남·태국·인도·튀르키예 음식)으로 찾는다.
  /// ("아시아 맛집"으로 검색하면 상호에 '아시아'가 든 곳만 나온다)
  /// 2026-12-08: 음식 표의 검색어 ([FoodCatalog.searchTerms]: 갈래는 '한식 맛집', 세부는 '국밥'처럼 그 종류, 직접 적은 음식은 '마라탕 맛집')
  static List<String> foodSearchTerms(String food) => FoodCatalog.searchTerms(food);

  /// 찾을 음식: 고른 음식 전부(칩·'기타'에 직접 적은 음식, 같은 것은 한 번), 먹기 싫은 음식은 뺀다.
  /// (예전에는 분식·샐러드를 식사 음식으로 세지 않아서, 다른 음식 하나와 같이 고르면 누른 순서에 따라
  ///  한쪽만 검색했다. 예: [한식, 분식] → 한식만. 2026-11-24)
  /// 2026-12-08: 순위대로 (같은 갈래끼리, 직접 적은 음식은 뒤, [FoodCatalog.normalize])
  static List<String> _cuisines(CourseFlowData data) => FoodCatalog.normalize([
        for (final food in data.foodTypes)
          if (food.trim().isNotEmpty && !data.dislikedFoods.contains(food.trim())) food.trim(),
      ]);

  // ── 활동 장소 검색어 (2026-11-25 활동 칸 다시 짜기, 사용자 의견 "활동이 동네 공원뿐") ──
  // 고른 활동(가장 강한 조건) → 누구와 → 분위기 → 상황 → 기본값 순서로 검색어를 모은다. 모두 활동 시작 시각의
  // 시간대(낮 / 저녁 17:30~ / 밤 21:00~)에 맞는 말만 쓴다.
  // 검색어는 카카오에서 실제로 결과가 나오는 말만 (2026-11-25 실측, 서울대입구·문래·노원·천호·망원·신사·혜화·성수):
  // - '가볼만한곳' → 카카오 '관광,명소' 업종: 신사동가로수길·샤로수길·망리단길·문래동창작촌·창덕궁·광진교8번가 같은
  //   이름난 거리·궁·전망대. 섞여 나오는 먹자골목·관광안내소·명예도로 등은 [_isExcludedActivity]가 거른다.
  // - '야경'·'한강공원'은 결과가 0이거나 나들목·화장실뿐이라 쓰지 않는다. '전망대'는 드물지만 나오면 좋다.
  // - '공원'은 작은 동네 공원이 먼저 나와서, 자연·산책을 바라거나 반려동물과 함께일 때만 쓴다.

  /// 이름난 거리·궁·전망대를 찾는 카카오 검색어 (카카오 '관광,명소' 업종이 나온다)
  static const String attractionQuery = '가볼만한곳';

  /// 누구와 함께인지 → 시간대별 [낮, 저녁, 밤] 검색어
  /// (research_notes/활동 칸 조사 2026-11-25.md 5.1: 웹 조사 + 15개 동네 카카오 실측. '전시회'보다 '전시'가 결과가 많고
  ///  거의 전부 전시관이다. 공방은 연인이면 반지·향수, 친구·혼자면 도자기처럼 종류를 붙여야 화방·표구사가 덜 섞인다)
  static const _activityMenu = <String, List<List<String>>>{
    '연인': [
      ['전시', '반지공방', '방탈출', '가볼만한곳', '향수공방'],
      ['방탈출', '보드게임카페', '가볼만한곳', '오락실'],
      ['방탈출', '보드게임카페', '오락실', '전망대'],
    ],
    '소개팅': [
      ['전시', '가볼만한곳', '서점'],
      ['가볼만한곳', '서점', '보드게임카페'],
      ['보드게임카페', '전망대', '가볼만한곳'],
    ],
    '친구': [
      ['방탈출', '보드게임카페', '도자기공방', '팝업스토어', '클라이밍'],
      ['방탈출', '보드게임카페', '오락실', '볼링장'],
      ['보드게임카페', '코인노래방', '볼링장', '오락실'],
    ],
    '단체 모임': [
      ['볼링장', '방탈출', '보드게임카페'],
      ['볼링장', '보드게임카페', '노래방'],
      ['노래방', '볼링장', '보드게임카페'],
    ],
    '회사 동료': [
      ['볼링장', '방탈출', '스크린야구'],
      ['볼링장', '스크린야구', '보드게임카페'],
      ['볼링장', '노래방', '스크린야구'],
    ],
    '가족': [
      ['박물관', '전시', '가볼만한곳', '볼링장'],
      ['볼링장', '보드게임카페', '가볼만한곳'],
      ['볼링장', '보드게임카페'],
    ],
    '부모님': [
      ['가볼만한곳', '박물관', '전시', '백화점'],
      ['가볼만한곳', '백화점', '전망대'],
      ['전망대', '가볼만한곳'],
    ],
    '아이와 함께': [
      ['박물관', '체험관', '과학관', '볼링장', '가볼만한곳'],
      ['볼링장', '보드게임카페', '백화점'],
      ['볼링장', '보드게임카페'],
    ],
    // 반려동물: 실내 시설은 대부분 못 들어가서 큰 공원·명소·반려견 놀이터 ('애견동반'은 카페가 89%라 [_petQueries]로 따로)
    '반려동물과': [
      ['공원', '반려견놀이터', '가볼만한곳'],
      ['공원', '가볼만한곳'],
      ['공원', '가볼만한곳'],
    ],
    '혼자': [
      ['전시', '서점', '도자기공방', '가볼만한곳'],
      ['서점', '클라이밍', '가볼만한곳'],
      ['코인노래방', '오락실', '서점'],
    ],
    '비즈니스 미팅': [
      ['전시', '가볼만한곳'],
      ['가볼만한곳'],
      ['가볼만한곳'],
    ],
  };

  // 2026-12-03 활동 세분화: 고른 활동 → 검색어(_activityByChoice)는 활동 표로 옮겼다
  // ([ActivityCatalog.queriesFor]: 대분류 '알아서'는 예전 칩과 같은 검색어, 하위는 그 하위의 검색어).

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

  // 2026-12-03 설문 바꾸기 3단계: 분위기 → 활동 검색어(_activityByMood)는 없앴다. 활동 칸은 자리 조건을 묻지 않는다 (회의 결정).

  /// 상황 → 시간대별 [낮, 저녁, 밤] 검색어
  /// 2026-12-03 상황 목록을 바꿨다 (예전 값 → [SurveyValues.situation]). 누구와 함께인지는 [_activityMenu]가 먼저 맞춘다:
  /// - 평소처럼 편하게 ← 일상 데이트·가벼운 모임, 축하할 날 ← 기념일·생일·특별한 날 (연인이면 공방·전망대, 친구면 방탈출·볼링)
  /// - 신나게 놀기 ← 활동적인 날, 여유롭게 쉬기 ← 여가 / 힐링
  /// - 오랜만의 만남: 이야기 나누며 둘러보기 좋은 곳 (명소 산책·전시, 저녁엔 보드게임)
  static const _activityBySituation = <String, List<List<String>>>{
    '평소처럼 편하게': [
      ['방탈출', '보드게임카페', '전시', '가볼만한곳'],
      ['보드게임카페', '오락실', '가볼만한곳'],
      ['보드게임카페', '오락실', '볼링장'],
    ],
    '축하할 날': [
      ['전시', '반지공방', '방탈출', '도자기공방'],
      ['전망대', '방탈출', '가볼만한곳', '볼링장'],
      ['전망대', '볼링장', '코인노래방'],
    ],
    '오랜만의 만남': [['가볼만한곳', '전시', '서점'], ['가볼만한곳', '보드게임카페'], ['보드게임카페', '가볼만한곳']],
    '신나게 놀기': [
      ['방탈출', '볼링장', '클라이밍', '스크린야구'],
      ['방탈출', '볼링장', '스크린야구'],
      ['볼링장', '스크린야구', '오락실'],
    ],
    '여유롭게 쉬기': [['가볼만한곳', '공원', '서점'], ['가볼만한곳', '서점'], ['가볼만한곳']],
  };

  /// 조건이 없거나 결과가 적을 때의 기본 검색어 [낮, 저녁, 밤]
  static const _activityDefaults = <List<String>>[
    ['전시', '방탈출', '가볼만한곳'],
    ['보드게임카페', '방탈출', '가볼만한곳'],
    ['보드게임카페', '볼링장', '오락실'],
  ];

  /// 활동 시각의 시간대: 0 낮(17:30 전), 1 저녁(17:30~21:00), 2 밤(21:00~, 새벽 6시 전)
  /// (설문의 활동 칩이 그 시간에 닫는 하위를 흐리게 보일 때도 같은 시간대를 쓴다: [ActivityCatalog.bandAt])
  static int activityBand(DateTime at) => ActivityCatalog.bandAt(at);

  /// 누구와 함께인지에 맞지 않는 활동 (업종·이름에 든 낱말). 설문으로 찾을 때 활동 칸에서 뺀다 ([activityUnfitFor]).
  /// (2026-11-25 활동 시험: 부모님 생일에 노래방, 비즈니스 미팅에 볼링장, 반려동물과 볼링장)
  static const _activityUnfitWords = <String, List<String>>{
    '부모님': ['방탈출', '오락실', '노래', 'VR', 'PC방', '피씨방', '클럽', '만화', '룸카페', '사격', '보드카페', '보드게임'],
    '비즈니스 미팅': [
      '방탈출', '오락실', '노래', 'VR', 'PC방', '피씨방', '클럽', '만화', '룸카페', '사격', '보드카페', '보드게임', '볼링',
    ],
    '아이와 함께': ['방탈출', '클럽', 'PC방', '피씨방', '룸카페', '사주', '타로'],
    '가족': ['클럽', 'PC방', '피씨방', '룸카페'],
    '소개팅': ['PC방', '피씨방', '클럽', '룸카페'],
    // 2026-12-07 사용자 의견: 혼자 코스에 보드게임카페('레드버튼')가 들어왔다. 여럿이 하는 놀이·둘이 가는 룸카페는 뺀다.
    // (방탈출·보드게임은 활동 표에서도 혼자와 맞지 않는다. 여기 낱말로 상황·기본 검색어의 '보드게임카페'·'방탈출'도 빠진다)
    '혼자': ['방탈출', '보드게임', '보드카페', '룸카페'],
    // 반려동물은 실내 놀이 시설·영화관·전시장에 못 들어간다 (애견동반으로 나온 곳은 [_slotCandidates]가 먼저 세운다)
    // 궁궐·사찰도 반려동물 출입이 안 되는 곳이 많다 (2026-11-25 사용 테스트 S19: 반려동물과 산책에 경희궁)
    '반려동물과': [
      '방탈출', '볼링', '오락실', '노래', 'VR', 'PC방', '영화관', '시네마', '공연장', '미술관', '박물관', '전시관', '갤러리',
      '고궁', '사찰', '미술,공예', '보드카페', '보드게임', '만화', '클라이밍', '스크린',
    ],
  };

  /// 이 활동 장소가 누구와 함께인지에 맞지 않는지. 고른 활동에 맞는 곳이면 맞지 않아도 괜찮다 (부모님과 게임·오락을 골랐으면).
  /// 2026-12-03 활동 세분화: 하위를 직접 고른 곳은 늘 괜찮고, 그다음 활동 표의 '누구와 맞지 않음'(연인과 사우나,
  /// 아이와 스크린골프, 혼자가 아닌데 안마의자카페)을 본다. 대분류 '알아서'로 고른 곳은 그다음에 괜찮다.
  static bool activityUnfitFor(KakaoPlace place, CourseFlowData data) {
    if (ActivityCatalog.picksKindOf(data.activities, place.categoryName, place.name)) return false;
    final who = _companionsOf(data);
    if (!ActivityCatalog.suitsPlace(place.categoryName, place.name, who)) return true;
    if (data.activities.any((a) => matchesActivity(place, a))) return false;
    final text = '${place.categoryName} ${place.name}';
    return who.any((w) => (_activityUnfitWords[w] ?? const <String>[]).any(text.contains));
  }

  /// 활동 검색어를 고를 때 보는 '누구와'. 모임(친구들과 함께)은 누구와를 묻지 않아서 친구로 본다.
  static List<String> _companionsOf(CourseFlowData data) =>
      data.withWhom.isNotEmpty ? data.withWhom : (data.mode == FlowMode.friends ? const ['친구'] : const []);

  // ── 시간대별로 닫는 활동 (2026-11-25 사용 테스트 S3) ──
  // 전에는 '밤'(20시 이후)에만 전시·공방을 뺐는데, 전시장·공방은 대부분 18~19시에 닫아서
  // 평일 19:30 활동 칸에 미술관이 들어가고, 영업시간을 모르는 곳(폐업한 미술관)만 남았다.

  /// 저녁(17:30 무렵)이면 대부분 닫는 활동 검색어
  static const _closesByEvening = {
    '전시회', '전시', '공방', '박물관', '체험관', '과학관', '식물원', '미술관', '갤러리', '원데이클래스', '고궁', '반려견놀이터',
  };

  /// 밤(20시 무렵)이면 대부분 닫는 활동 검색어
  static const _closesByNight = {'팝업스토어', '클라이밍', '백화점', '소품샵', '아울렛', '레코드샵'};

  /// AI가 만든 검색어("미술관 전시", "도자기 공방")에 섞여 있어도 알아볼 낱말
  static const _eveningClosedWords = ['전시', '미술관', '갤러리', '박물관', '공방', '원데이', '클래스', '체험관', '식물원'];
  static const _nightClosedWords = ['팝업', '소품', '백화점', '아울렛', '편집숍'];

  /// 활동 검색어 [query]로 찾을 곳이 [at]에는 대부분 닫았는지 (저녁 17:30부터 전시·공방, 밤 20시부터 팝업·소품샵, 새벽은 둘 다)
  static bool activityQueryClosedAt(String query, DateTime at) {
    final m = at.hour * 60 + at.minute;
    final lateNight = m < 6 * 60;
    final evening = lateNight || m >= 17 * 60 + 30;
    final night = lateNight || m >= 20 * 60;
    final q = query.trim();
    if (evening && (_closesByEvening.contains(q) || _eveningClosedWords.any(q.contains))) return true;
    if (night && (_closesByNight.contains(q) || _nightClosedWords.any(q.contains))) return true;
    // 2026-12-03 활동 세분화: 하위마다 닫는 시간대 (밤 클라이밍·레코드샵·문구점, 저녁 공방·갤러리 등. 같은 시각 기준)
    return ActivityCatalog.queryClosedAt(q, at);
  }

  /// 활동 칸에 도착하는 시각. [at]을 알면 그 시각, 모르면 코스 순서(고른 칸, 아니면 기본 순서)를
  /// [timeSlotsFor]로 나눈 활동 칸의 시작 시각 (활동 칸이 없으면 식사 → 카페 → 활동 → 술집 순서의 자리에 넣어서).
  /// 2026-11-24 버그 점검 L1: 전에는 활동을 늘 75% 지점(3번째)으로 가정했다.
  DateTime _activityTime(CourseFlowData data, {DateTime? at}) {
    if (at != null) return at;
    final (kinds, times) = _plannedWithActivity(data);
    return _visitTime(data, times[kinds.indexOf('활동')]);
  }

  /// 활동 칸에 도착할 것으로 보이는 시각 ([_activityTime]과 같은 짐작).
  /// 설문의 활동 칩이 그 시간에 대부분 닫는 하위를 흐리게 보일 때 쓴다 (2026-12-03 활동 세분화 A안)
  DateTime plannedActivityStart(CourseFlowData data) => _activityTime(data);

  /// 활동 칸에 머무는 시간(분)을 [_activityTime]과 같은 방법으로 짐작한다 (영화를 넣을 수 있는지 볼 때)
  int _activityStay(CourseFlowData data) {
    final (kinds, times) = _plannedWithActivity(data);
    return stayMinutesOf(times[kinds.indexOf('활동')]);
  }

  /// 코스 순서(고른 칸, 아니면 기본 순서)에 활동 칸이 없으면 식사 → 카페 → 활동 → 술집 순서의 자리에 넣은 칸과 시간대
  (List<String>, List<String>) _plannedWithActivity(CourseFlowData data) {
    final order = courseOrder(data, null);
    final kinds = order.contains('활동')
        ? order
        : [...order.where((s) => s != '술집'), '활동', ...order.where((s) => s == '술집')];
    return (kinds, timeSlotsFor(data, kinds));
  }

  /// 활동 칸 검색어 (최대 6개). [at]: 활동 칸에 도착하는 시각 (모르면 코스 순서로 짐작), [stayMinutes]: 활동 칸에 머무는 시간
  List<String> _activityQueries(
      CourseFlowData data, {
      DateTime? at,
      int? stayMinutes,
      }) {
    final when = _activityTime(data, at: at);
    // 저녁(17:30~)·밤(21:00~)은 그 시간에 할 수 있는 검색어를 쓴다 (11월엔 17시 반이면 어둡고, 전시·공방은 닫는다)
    final band = activityBand(when);
    List<String> inBand(List<List<String>>? lists) =>
        lists == null || lists.isEmpty ? const [] : lists[math.min(band, lists.length - 1)];

    // 고른 활동이 여러 개면 활동마다 첫 검색어부터 번갈아 넣어 골고루 찾는다.
    // 2026-12-03 활동 세분화: 대분류('알아서')는 그 대분류 검색어, 하위는 그 하위 검색어 (활동 표).
    // '잠깐' 하위(셀프사진관·가챠)만 골랐으면 그 대분류로 찾는다 ([ActivityCatalog.slotValues]).
    final who = _companionsOf(data);
    bool open(String q) => !activityQueryClosedAt(q, when);
    final picked = ActivityCatalog.slotValues(data.activities);
    final chosen = [for (final a in picked) choiceQueriesAt(a, who, when)];
    final chosenQueries = <String>[
      for (var i = 0; i < 5; i++)
        for (final list in chosen)
          if (i < list.length) list[i],
    ];
    // 고른 하위가 근처에 없을 때를 위해 같은 대분류의 다른 하위 검색어도 하위마다 2개까지 (스케이트 → 볼링장·당구장, 보고서 5.7)
    final sameGroup = [
      for (final a in picked)
        if (ActivityCatalog.kind(a) != null) ...ActivityCatalog.fallbackQueries(a, who: who, take: 99).where(open).take(2),
    ];
    final wantsNature = ActivityCatalog.wantsNature(data.activities) || data.withPet;

    final queries = <String>[
      ...chosenQueries,
      ...sameGroup,
      for (final w in who) ...inBand(_activityMenu[w]),
      ...inBand(_activityBySituation[data.situation]),
      // 조건이 없거나 결과가 적을 때를 위한 기본값
      ...inBand(_activityDefaults),
      // 공원은 자연·산책을 바라거나 반려동물과 함께일 때만 (그 밖에는 작은 동네 공원이 먼저 나온다)
      if (wantsNature) '공원',
    ];

    // 중복 제거, 그 시각에 닫는 곳·누구와에 맞지 않는 곳·그 칸 시간에 못 끝나는 곳(영화) 제외, 검색 호출이 너무 많지 않게 6개까지
    final short = (stayMinutes ?? _activityStay(data)) < longActivityMinutes - 10;
    final unfit = [for (final w in who) ...?_activityUnfitWords[w]];
    final chosenWords = chosenQueries.toSet();
    return queries
        // 직접 고른 하위의 검색어는 이미 그 하위의 시간대로 골랐다 ([choiceQueriesAt])
        .where((q) => chosenWords.contains(q) || open(q))
        .where((q) => chosenWords.contains(q) || !unfit.any(q.contains))
        // 그 칸 시간에 못 끝나는 곳: 영화관·공연장·찜질방·한복대여 (2026-12-03 활동 표의 머무는 시간)
        .where((q) => !(short && (q == '공연장' || ActivityCatalog.isLongQuery(q))))
        .toSet()
        .take(6)
        .toList();
  }

  /// 활동으로 추천하지 않는 업종 (넓은 검색어 결과에 섞여 나와도 뺀다)
  /// (인터넷쇼핑몰·건설자재처럼 "쇼핑몰", "백화점" 검색에 섞여 나오는 곳도 뺀다)
  /// 2026-11-25: '가볼만한곳'(관광,명소)에 섞여 나오는 먹자골목·관광안내소·비석·약수터·고개·자전거 인증센터,
  /// '한강공원' 검색의 나들목·화장실, 즉석사진(인생네컷처럼 10분이면 끝남), 팝업 검색의 공간대여도 뺀다.
  static const _excludedActivityCategories = [
    '키즈카페', '소품', '인터넷쇼핑몰', '통신판매', '건설자재', '산업용품', '정육점',
    '먹자골목', '관광안내소', '탑,비석', '샘터,약수터', '고개', '자전거여행', '입출구', '화장실', '주차장', '공간대여',
    _photoBoothCategory,
  ];

  /// 셀프사진관(인생네컷 등)의 카카오 업종 단계 이름
  static const _photoBoothCategory = '즉석사진';

  /// 활동 칸 후보에 셀프사진관(즉석사진)을 남길지: 셀프사진관을 골랐고 한 칸에서 지킬 값에 들어갈 때 (2026-12-07 사용자 요청).
  /// 다른 활동도 골랐으면 한 칸은 그 활동에 주고 셀프사진관은 가는 길에 들를 곳으로 알린다 ([ActivityCatalog.slotValues])
  static bool keepsPhotoBooth(CourseFlowData data) =>
      ActivityCatalog.slotValues(data.activities).any((v) => ActivityCatalog.resolve(v) == '셀프사진관');

  /// 이름으로 거르는 활동 잡음 (관광,명소 업종이지만 일부러 갈 곳이 아닌 곳)
  /// 예: "서울명예도로 가로수길", "중계동학원가", "광나루자전거공원 인증센터", "서울숲 방문자센터", "논현가구거리"
  /// '공연장' 검색에 섞여 나오는 교회 강당 (실측: 노원 '순복음노원교회 비전센터 성민아트홀')
  static const _excludedActivityNames = [
    '명예도로', '학원가', '인증센터', '방문자센터', '안내센터', '나들목', '진출입로', '묘역', '공덕비', '가구거리', '완구거리',
    '교회',
    // 2026-12-03 활동 세분화 실측: '클라이밍' 검색에 '대한스포츠클라이밍협회'(사무실)가 섞여 나온다
    '협회',
  ];

  /// '소품샵' 검색의 '인테리어장식판매' 업종에 섞여 나오는 커튼·블라인드·벽지 가게 (실측: 서울대입구 '대상종합장식', '한일장식')
  static const _decorShopNoise = ['장식', '커튼', '블라인드', '인테리어', '벽지', '도배', '비니루', '카페트', '타일', '창호', '몰딩'];

  /// [keepPhotoBooth]: 셀프사진관(즉석사진)을 한 칸으로 고른 사람이면 즉석사진은 빼지 않는다
  /// (2026-12-07 사용자 요청: 고른 것을 대신하지 않기. '잠깐' 하위만 고르면 그것으로 한 칸을 채운다, [ActivityCatalog.slotValues])
  bool _isExcludedActivity(KakaoPlace place, {bool keepPhotoBooth = false}) {
    final segments = place.categoryName.split('>').map((segment) => segment.trim()).toList();
    final categories =
        keepPhotoBooth ? _excludedActivityCategories.where((c) => c != _photoBoothCategory) : _excludedActivityCategories;
    if (segments.any((segment) => categories.any(segment.contains))) return true;
    if (_excludedActivityNames.any(place.name.contains)) return true;
    return segments.any((s) => s.contains('인테리어장식')) && _decorShopNoise.any(place.name.contains);
  }

  /// 활동 칸 검색에 섞여 나오는 '일부러 갈 곳이 아닌' 업종 (2026-11-25 활동 칸 조사, 15개 동네 × 검색어 76개 실측).
  /// 예: '공원' 검색의 주차장·화장실, '산책로' 검색의 호텔·모텔, '체험관'의 기업 체험관, '전시'의 기업 홍보관,
  /// '갤러리'의 미용실(헤어갤러리), '공방'의 댄스학원·템플스테이·공간대여, '사주카페'의 철학원, '서점'의 종교서점
  static const _activityNoiseCategories = [
    '교통,수송', '화장실', '공원시설물', '숙박', '학원', '학교부속시설', '사회,공공기관', '아동복지', '사회복지',
    '동상', '전문대행', '제조업', '도매', '물류', '기업', '인터넷,IT', '전자제품', '금융', '마케팅', '광고', '부동산',
    '미용', '의료', '병원', '안경', '침구', '가구', '인삼', '세탁', '골동품', '무용,댄스', '템플스테이', '영사장비',
    '공연기획', '전시회,박람회', '유흥주점', '운명감정', '종교서점', '대여사진관', '의류판매', '패션잡화점', 'PC방',
    '작은도서관',
    // 2026-11-26 모임 시나리오 시험: 여의도 21시 활동 칸에 '여의도대교문구'(문구,사무용품)가 들어갔다
    '사무용품',
  ];

  /// 활동 칸 후보에서 뺄 곳인지 ([_activityNoiseCategories], 증명사진관·화방, 이름이 작은 공원·공원 시설인 곳).
  /// 이름 끝이 어린이공원·소공원·놀이터·쌈지공원·마을마당·쉼터인 곳은 최근 90일 블로그 글 중앙값이 0개였다 (실측 78곳).
  static bool isActivityNoise(KakaoPlace place) {
    final segments = place.categoryName.split('>').map((s) => s.trim()).toList();
    // 2026-12-03 활동 세분화: 잡음 업종이어도 활동 표의 하위인 곳은 남긴다
    // (PC방 업종의 플스방, 미용·전문대행 업종의 퍼스널컬러, 문구,사무용품 업종의 디자인문구. 보고서 5.4)
    final noise = _activityNoiseCategories.where((w) => segments.any((s) => s.contains(w))).toList();
    if (noise.isNotEmpty && !noise.every((w) => ActivityCatalog.liftsNoise(w, segments, place.name))) return true;
    // '만화방'에도 '화방' 글자가 있어서 단계 이름이 정확히 '화방'(미술용품점)일 때만
    if (segments.contains('화방')) return true;
    // 증명·프로필 사진관 (셀프사진관은 '즉석사진'이라 따로 뺀다)
    if (segments.isNotEmpty && segments.last == '사진관,포토스튜디오') return true;
    final name = place.name.replaceAll(' ', '');
    if (RegExp(r'(어린이공원|소공원|쌈지공원|어린이놀이터|놀이터|마을마당|쉼터)$').hasMatch(name)) return true;
    // 보호수 한 그루 (실측: '화양동느티나무' 관광,명소 > 문화유적)
    if (RegExp(r'(느티나무|은행나무|향나무|회화나무|소나무|보호수)$').hasMatch(name)) return true;
    return RegExp(r'주차장|화장실|진출입로|나들목|증명사진|모델하우스|분양|홍보관|미어캣|라쿤|파충류').hasMatch(name);
  }

  /// 여러 검색어 결과를 검색어마다 [perQuery]곳씩 번갈아 섞는다. (활동 장소용)
  /// (첫 검색어 결과만으로 후보가 다 채워져 한 종류만 나오는 것을 막는다)
  /// 검색어 하나가 실패해도 나머지로 이어 가고, 모두 실패했을 때만 [CourseSearchException] (L2)
  /// [keep]: 검색어마다 [perQuery]곳을 고르기 전에 남길 곳 (활동 칸: 칸에 맞고 잡음이 아닌 곳).
  /// 전에는 3곳을 먼저 고르고 나중에 걸러서, 그 3곳이 다 빠지면 그 검색어 몫이 0이 됐다 (2026-11-25 활동 칸 조사 P7)
  /// [keepPhotoBooth]: 셀프사진관을 한 칸으로 고른 사람이면 즉석사진을 빼지 않는다 ([_isExcludedActivity])
  Future<List<KakaoPlace>> _searchMixed(
      List<String> queries,
      SelectedLocation location, {
        int perQuery = 3,
        int radius = 2000,
        bool Function(KakaoPlace)? keep,
        bool keepPhotoBooth = false,
      }) async {
    final results = await Future.wait(
      queries.map((q) async {
        try {
          return await _searchKakaoWithNaverFallback(q, location, radius: radius);
        } on CourseSearchException {
          return null;
        }
      }),
    );
    if (results.isNotEmpty && results.every((r) => r == null)) throw const CourseSearchException();
    final lists = [
      for (var i = 0; i < queries.length; i++)
        (results[i] ?? const <KakaoPlace>[])
            .where((place) => !_isExcludedActivity(place, keepPhotoBooth: keepPhotoBooth))
            .where((place) => keep == null || keep(place))
            // 쇼핑 검색어 결과는 실제로 둘러볼 만한 쇼핑 장소만
            .where((place) =>
                !_shoppingQueries.contains(queries[i]) || isShoppingSpot(place.categoryName))
            // 2026-12-03 활동 세분화: 잡음이 많은 하위 검색어(플스방·문구점·숲길 등)는 그 하위에 맞는 곳만
            .where((place) => ActivityCatalog.keepsQueryResult(queries[i], place.categoryName, place.name))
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
  static double _meters((double, double) a, (double, double) b) {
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

  static (double, double)? _normalizeCoordinate(double x, double y) {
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
        // Google에 사진이 없으면 카카오맵 사진 한 장 (2026-12-10, [KakaoHoursService])
        photoUrl: switch (info == null ? '' : _placeInfo.photoUrlOf(info)) {
          '' => PlaceInfoService.usablePhotos([KakaoHoursService.known(place.id)?.photo ?? '']).firstOrNull ?? '',
          final url => url,
        },
        rating: info?.rating,
        ratingCount: info?.userRatingCount ?? 0,
        googlePlaceId: info?.id ?? '',
        // 후보를 모을 때 확인한 정보 (모임 후보 상세와 같은 "확인한 정보" 줄, 2026-11-24)
        verified: _checkedInfo[_placeKey(place)] ?? '',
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