import '../models/group.dart';
import '../models/group_opinion.dart';
import 'course_api_service.dart';
import 'group_consensus.dart';
import 'group_recommend_service.dart';
import 'place_info_service.dart';

/// 대기실 '우리 코스'의 '모두에게 지킨 것' 한 줄 (2026-12-07, reports/사람 없이 만족도 가늠하기 2026-12-07.md 4절 제안 1).
/// 11/25 체험 뒤에도 남은 불편 1위가 "여럿이 취향·예산 맞추기"였다. 앱은 이미 모두의 가장 낮은 예산·못 먹는 음식·걷는 시간을
/// 지키는데, 코스 화면에는 부딪히는 것(주의)만 보였다. 그래서 이 코스가 실제로 지킨 것을 한 줄로 알린다.
/// 예: '모두에게 지킨 것 · 예산 1~2만원 · 못 먹는 음식 2가지 피함 · 걸어서 15분 안'
/// - 누가 무엇을 못 먹는지는 밝히지 않는다 (몇 가지인지만). 예산도 누구의 답인지 밝히지 않는다.
/// - 지키지 못한 것은 쓰지 않는다: 예산보다 비쌀 수 있는 곳이 있으면 예산을, 누군가 못 먹는 음식이 주메뉴이거나 많이 쓰는 곳이
///   있으면 못 먹는 음식을, 걷는 시간을 넘거나 모르는 구간·탈것 구간이 있으면 걷는 시간을 뺀다.
/// - 코스는 바꾸지 않는다 (보여 주기만).
class GroupKeptLine {
  GroupKeptLine._();

  static const String title = '모두에게 지킨 것';

  /// 한 줄 (지킨 것이 없으면 null). 화면은 [items]를 항목 사이에서만 줄을 넘기며 보여 준다.
  static String? of({
    required GroupConsensusState? state,
    required int round,
    required List<GroupStop> stops,
    required List<int?> walkMinutes,
    required List<bool> rides,
    required int walkLimit,
  }) {
    final kept = items(
      state: state,
      round: round,
      stops: stops,
      walkMinutes: walkMinutes,
      rides: rides,
      walkLimit: walkLimit,
    );
    return kept.isEmpty ? null : [title, ...kept].join(' · ');
  }

  /// 지킨 것 (예: ['예산 1~2만원', '못 먹는 음식 2가지 피함', '걸어서 15분 안']). 없으면 빈 목록.
  /// [state]: 의견 받기 계산 재료. 예산·못 먹는 음식은 여기에만 있다 (참여자만 읽는 문서). 없거나 다른 코스의 재료면 걷는 시간만 본다.
  /// [round]·[stops]: 화면에 보이는 코스 (재료의 처음 코스와 같은 곳일 때만 재료를 쓴다)
  /// [walkMinutes]: 장소 사이 걷는 시간 어림 (화면의 도보 줄과 같은 값, 모르면 null)
  /// [rides]: 장소 사이마다 탈것 구간인지
  /// [walkLimit]: 이 모임의 걷는 시간 (화면의 도보 줄이 '조금 멀어요'를 붙이는 기준과 같다)
  static List<String> items({
    required GroupConsensusState? state,
    required int round,
    required List<GroupStop> stops,
    required List<int?> walkMinutes,
    required List<bool> rides,
    required int walkLimit,
  }) {
    final kept = <String>[];
    final s = state;
    if (s != null && _sameCourse(s, round, stops)) {
      final budget = s.budget;
      // '5만원~'처럼 윗값이 없는 예산은 지켰다고 하지 않는다
      if (budget != null && PlaceInfoService.budgetMaxWon(budget) != null && !s.draft.any(GroupConsensus.overBudget)) {
        kept.add('예산 $budget');
      }
      final dietary = <String>{
        for (final t in s.tastes.values) ...[...t.dietary, ...t.strictDietary],
      }.toList();
      if (dietary.isNotEmpty && !s.draft.any((p) => _dietClash(p, s.tastes.values, dietary))) {
        kept.add('못 먹는 음식 ${dietary.length}가지 피함');
      }
    }
    if (walkMinutes.isNotEmpty && !rides.contains(true) && walkMinutes.every((m) => m != null && m <= walkLimit)) {
      kept.add('걸어서 $walkLimit분 안');
    }
    return kept;
  }

  /// 재료의 처음 코스가 화면의 코스와 같은지 (같은 코스 차례, 같은 곳이 같은 순서로)
  static bool _sameCourse(GroupConsensusState s, int round, List<GroupStop> stops) {
    if (s.round != round || s.draft.length != stops.length) return false;
    for (var i = 0; i < stops.length; i++) {
      if (s.draft[i].name != stops[i].name) return false;
    }
    return true;
  }

  /// 누군가 못 먹는 음식과 부딪히는 곳인지: 주메뉴(업종·이름), 알레르기면 그 재료를 많이 쓰는 업종,
  /// 그리고 대기실 주의 줄이 '메뉴를 꼭 확인해 주세요'라고 알리는 곳(많이 쓰는 업종, GroupRecommendService.cautionsFor)
  static bool _dietClash(GroupPoolPlace p, Iterable<MemberTaste> tastes, List<String> dietary) =>
      CourseApiService.dietarySoftConflict(p.categoryName, dietary) != null ||
      tastes.any((t) =>
          CourseApiService.isExcludedCategory(p.categoryName, t.dietary) ||
          CourseApiService.isExcludedName(p.name, t.dietary) ||
          CourseApiService.dietaryAllergyConflict(p.categoryName, t.strictDietary) != null);
}
