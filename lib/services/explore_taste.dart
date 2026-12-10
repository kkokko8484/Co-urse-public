import '../data/activity_catalog.dart';
import '../data/food_catalog.dart';
import '../models/models.dart';
import 'course_api_service.dart';
import 'kakao_local_service.dart';
import 'place_conditions.dart';

/// 탐색 탭 '내 취향 맞춤'으로 찾을 것 (검색어마다 몇 곳 + 목록 위 한 줄)
class ExploreSearch {
  const ExploreSearch({required this.queries, required this.basis, this.fits});

  /// (카카오 검색어, 몇 곳). 순위가 높은 음식일수록 많이 찾는다.
  final List<(String, int)> queries;

  /// 목록 위 회색 한 줄 (예: '한식(국물요리) · 일식 기준')
  final String basis;

  /// 찾은 곳 중 이 취향에 맞는 곳 (맞는 곳이 적으면 화면이 거르지 않는다). 없으면 거르지 않는다.
  final bool Function(KakaoPlace place)? fits;
}

/// 탐색 탭 '내 취향 맞춤 | 모든 가게' (2026-12-08 사용자 요청: 종류 칩을 눌렀을 때 동네 가게를 그대로 보여 주지 말고
/// 저장한 취향 설문에 맞춰서). 종류마다 취향의 어느 답을 쓰는지:
/// - 맛집: 먹고 싶은 음식 (1순위 9곳 · 2순위 6곳 · 3순위·직접 적은 음식 3곳을 나눠 찾는다)
/// - 카페·술집: 그 칸 자리 조건 중 업종으로 찾는 것 (디저트 맛집·넓은 자리, 조용한 바·왁자지껄)
/// - 디저트: 카페 조건 '디저트 맛집'일 때만 (설문에 디저트 취향은 따로 없다)
/// - 놀거리: 하고 싶은 활동
/// - 전체: 위를 섞어서
/// - 공원: 맞춤 없음
/// 맞춤일 때는 못 먹는 음식에 걸리는 곳을 뺀다 ([clashesWithDiet]).
class ExploreTaste {
  ExploreTaste._();

  /// 맞춤으로 찾을 것. 이 종류에 쓸 취향 답이 없으면 null (모든 가게로 보여 주고 [noneLine]을 띄운다)
  static ExploreSearch? searchFor(String category, UserPreferences taste) => switch (category) {
        '맛집' => _meal(taste, budget: const [9, 6, 3]),
        '카페' => _byCondition('카페', taste),
        '디저트' => _dessert(taste),
        '술집' => _byCondition('술집', taste),
        '놀거리' => _play(taste, each: 6),
        '전체' => _mix(taste),
        _ => null,
      };

  /// 맞춤으로 찾을 것이 없을 때 목록 위 한 줄
  static String noneLine(String category) => switch (category) {
        '맛집' => '취향에 고른 음식이 없어서 모든 가게를 보여 드려요',
        '카페' || '술집' => '$category 자리 조건으로는 가게 종류를 가를 수 없어서 모든 가게를 보여 드려요',
        '디저트' => '디저트 취향은 설문에 없어서 모든 가게를 보여 드려요',
        '놀거리' => '취향에 고른 활동이 없어서 모든 가게를 보여 드려요',
        _ => '취향으로 찾을 것이 없어서 모든 가게를 보여 드려요',
      };

  /// 맞춤으로 찾았는데 근처에 하나도 없을 때 한 줄
  static const String emptyLine = '취향에 맞는 곳이 근처에 없어서 모든 가게를 보여 드려요';

  /// 못 먹는 음식에 걸리는 곳인지 (업종·가게 이름. '조금도 안 돼요'를 골랐으면 그 재료를 많이 쓰는 업종도)
  static bool clashesWithDiet(KakaoPlace place, UserPreferences taste) {
    final diet = taste.dietaryRestrictions;
    if (diet.isEmpty) return false;
    return CourseApiService.isExcludedCategory(place.categoryName, diet) ||
        CourseApiService.isExcludedName(place.name, diet) ||
        (taste.dietaryStrict && CourseApiService.dietaryAllergyConflict(place.categoryName, diet) != null);
  }

  /// 맛집: 고른 음식마다 첫 검색어. [budget]은 순위 단계마다 찾을 곳 수 (같은 갈래 세부끼리 나눈다)
  static ExploreSearch? _meal(UserPreferences taste, {required List<int> budget, int maxQueries = 6}) {
    final foods = FoodCatalog.normalize(taste.foodTypes);
    if (foods.isEmpty) return null;
    final byLevel = <int, List<String>>{};
    for (final f in foods) {
      final level = FoodCatalog.levelOf(foods, f)!;
      (byLevel[level] ??= []).add(f);
    }
    final queries = <(String, int)>[];
    final seen = <String>{};
    for (final level in byLevel.keys.toList()..sort()) {
      final values = byLevel[level]!;
      final total = budget[(level - 1).clamp(0, budget.length - 1)];
      // 직접 적은 음식은 하나마다 그 단계 몫을 그대로, 갈래 세부는 그 단계 몫을 나눠서
      final typed = values.every((v) => !FoodCatalog.isKnown(v));
      final each = typed ? total : (total / values.length).ceil().clamp(2, 15);
      for (final v in values) {
        final q = FoodCatalog.searchTerms(v).first;
        if (seen.add(q)) queries.add((q, each));
      }
    }
    return ExploreSearch(
      queries: queries.take(maxQueries).toList(),
      basis: '${FoodCatalog.describe(foods, withRank: false)} 기준',
      fits: (p) => foods.any((f) => FoodCatalog.matches(f, p.categoryName, p.name)),
    );
  }

  /// 카페·술집: 그 칸 자리 조건 중 업종으로 찾는 것 (디저트 맛집 → 디저트카페·베이커리 등)
  static ExploreSearch? _byCondition(String slot, UserPreferences taste) {
    final label = PlaceConditions.forSlot(taste.conditions, slot);
    if (label == null) return null;
    final queries = PlaceConditions.extraQueries(slot, label);
    if (queries.isEmpty) return null;
    return ExploreSearch(queries: [for (final q in queries) (q, 8)], basis: '${PlaceConditions.shown(label)} 기준');
  }

  static ExploreSearch? _dessert(UserPreferences taste) {
    if (PlaceConditions.forSlot(taste.conditions, '카페') != '디저트 맛집') return null;
    return const ExploreSearch(queries: [('디저트카페', 8), ('베이커리', 8)], basis: '디저트 기준'); // 칩과 같은 카카오 말 (2026-12-10)
  }

  /// 놀거리: 하고 싶은 활동마다 첫 검색어 (4개까지)
  static ExploreSearch? _play(UserPreferences taste, {required int each}) {
    final values = ActivityCatalog.slotValues(ActivityCatalog.migrate(taste.activities));
    final queries = <(String, int)>[];
    final seen = <String>{};
    for (final v in values) {
      final terms = ActivityCatalog.queriesFor(v);
      if (terms.isNotEmpty && seen.add(terms.first)) queries.add((terms.first, each));
    }
    if (queries.isEmpty) return null;
    return ExploreSearch(
      queries: queries.take(4).toList(),
      basis: '${values.join(' · ')} 기준',
      fits: (p) => values.any((v) => ActivityCatalog.matchesValue(v, p.categoryName, p.name)),
    );
  }

  /// 전체: 맛집(음식 2개) + 카페 + 놀거리(활동 2개). 맞춤이 하나도 없으면 null
  static ExploreSearch? _mix(UserPreferences taste) {
    final meal = _meal(taste, budget: const [5, 4, 3], maxQueries: 2);
    final cafe = _byCondition('카페', taste);
    final play = _play(taste, each: 4);
    if (meal == null && cafe == null && play == null) return null;
    String brief(String basis) => basis.substring(0, basis.length - ' 기준'.length);
    return ExploreSearch(
      queries: [
        ...(meal?.queries ?? const [('맛집', 5)]),
        ...(cafe?.queries.take(1) ?? const [('카페', 4)]).map((q) => (q.$1, 4)),
        ...(play?.queries.take(2) ?? const [('놀거리', 4)]),
      ],
      basis: '${[
        if (meal != null) brief(meal.basis),
        if (cafe != null) '카페 ${brief(cafe.basis)}',
        if (play != null) brief(play.basis),
      ].join(' · ')} 기준',
    );
  }
}
