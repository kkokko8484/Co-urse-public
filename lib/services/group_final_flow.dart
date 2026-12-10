import 'dart:math';

import '../data/activity_catalog.dart';
import 'course_api_service.dart';
import 'group_consensus.dart';
import 'group_recommend_service.dart';

/// 친구와 코스 만들기 판단 함수 — 시뮬레이션용 (앱 화면·Firestore는 쓰지 않는다. 앱은 group_consensus.dart).
/// 2026-12-03 처음 만들었고, 2026-12-07 그날 정한 규칙에 맞춰 다시 정리했다
/// (test/group_multi_request_sim_test.dart '여러 요청 합치기' 시험이 견줄 기준으로 쓴다).
///
/// 12/07 규칙 (모임 '말로 수정 요청 → 마감에 합치기'):
/// - 바꿔도 되는 조건: 누구의 꼭 지킬 조건(못 먹는 것·술자리)에도 안 걸림 + 0.5 밑으로 새로 떨어지는 사람 없음
///   + 주인공·가장 덜 맞는 사람이 내려가지 않음 + 평균(주인공 2배)이 오름
/// - '내 취향 반영' 표시는 그 칸의 주인이라는 뜻이 아니다. 남의 표시가 사라져도 막지 않는다 (12/03 밤 규칙).
///   그래서 예전의 '몫 지키기'(FlowRules 네 가지·넘겨받기)는 버렸다. 표시 개수는 '덜 반영된 사람 먼저'를 정할 때만 쓴다.
/// - 코스를 견주는 순서는 앱과 같다: 0.5 미만인 사람 수 → 주인공이 0.5 아래가 아닌 것 → 가장 덜 맞는 사람 → 평균(주인공 2배)
class FinalFlow {
  FinalFlow._();

  /// 이보다 낮으면 '아쉬운 사람'
  static const double enough = GroupConsensus.lowLine;

  static const double _eps = 1e-9;

  /// 주인공은 2배로 센 평균 만족도
  static double weightedMean(Map<String, double> satisfaction, {String? honoreeId}) {
    var total = 0.0;
    var weights = 0.0;
    satisfaction.forEach((id, value) {
      final w = id == honoreeId ? 2.0 : 1.0;
      total += w * value;
      weights += w;
    });
    return weights == 0 ? 0 : total / weights;
  }

  /// 아쉬운 사람(0.5 미만) 수. 주인공은 따로 본다 ([GroupConsensus.honoreeKept])
  static int disappointed(Map<String, double> satisfaction, {String? honoreeId}) =>
      satisfaction.values.where((v) => v < enough - _eps).length;

  /// 견주는 값 (앞에서부터 클수록 좋다): 0.5 미만 수 → 주인공 → 가장 덜 맞는 사람 → 평균
  static List<double> fairKey(Map<String, double> satisfaction, {String? honoreeId}) => [
        -disappointed(satisfaction).toDouble(),
        GroupConsensus.honoreeKept(satisfaction, honoreeId),
        satisfaction.values.reduce(min),
        weightedMean(satisfaction, honoreeId: honoreeId),
      ];

  /// 1. 처음 보여 줄 '우리 코스': [fairKey]가 가장 좋은 코스 (같으면 앞의 코스)
  static int pickInitial(List<Map<String, double>> satisfaction, {String? honoreeId}) {
    var best = 0;
    for (var i = 1; i < satisfaction.length; i++) {
      if (_compare(fairKey(satisfaction[i], honoreeId: honoreeId), fairKey(satisfaction[best], honoreeId: honoreeId)) > 0) {
        best = i;
      }
    }
    return best;
  }

  static int _compare(List<double> a, List<double> b) {
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > _eps) return a[i] > b[i] ? 1 : -1;
    }
    return 0;
  }

  /// 2. 사람마다 '내 취향 반영' 표시: 칸 → 반영한 것 (예: {'식사': '일식', '카페': '콘센트·카공'}).
  /// 앱 카드의 표시([GroupConsensus.tasteMarks])와 같은 기준이다. 바꾸기를 막지 않고, 덜 반영된 사람을 고를 때만 쓴다.
  static Map<String, String> sharesOf(MemberTaste taste, List<SatisfactionStop> stops) => {
        for (final stop in stops)
          if (_mark(taste, stop) case final label?) stop.slot: label,
      };

  static String? _mark(MemberTaste taste, SatisfactionStop stop) {
    if (stop.slot == '식사') {
      final food = GroupRecommendService.matchedFood(taste.foods, stop.category, stop.name);
      if (food != null) return food;
    } else if (stop.slot == '활동') {
      // 고른 그대로 본다 (2026-12-07 사용자 요청, [GroupRecommendService.activityFit]와 같은 기준)
      final activity = taste.activities
          .where((a) => ActivityCatalog.matchesValue(a, stop.category, stop.name))
          .firstOrNull;
      if (activity != null) return activity;
    }
    return GroupRecommendService.matchedConditions(taste, stop).firstOrNull;
  }

  /// 꼭 지킬 조건에 걸리는 곳인지: 못 먹는 것, 술자리를 피하는 사람이 있으면 술집
  static bool breaksMust(MemberTaste taste, SatisfactionStop place) {
    final must = [...taste.dietary, if (taste.avoid.contains('술자리')) '술자리'];
    return CourseApiService.isExcludedCategory(place.category, must) ||
        CourseApiService.isExcludedName(place.name, taste.dietary);
  }

  /// [stops]의 [place] 칸을 [place]로 바꾼 코스
  static List<SatisfactionStop> replaced(List<SatisfactionStop> stops, SatisfactionStop place) =>
      [for (final s in stops) s.slot == place.slot ? place : s];

  /// 바꾼 코스가 12/07 규칙으로 받아들일 만한지 ([before] → [after], 사람마다 만족도)
  /// - 0.5 이상이던 사람이 0.5 아래로 내려가지 않는다
  /// - 주인공과 처음에 가장 덜 맞던 사람은 조금도 내려가지 않는다
  /// - 평균(주인공 2배)이 오른다
  /// [skip]은 보지 않는 사람 (요청한 사람: 자기 요청으로 내려가는 것은 손해로 세지 않는다)
  static bool acceptable(Map<String, double> before, Map<String, double> after, {String? honoreeId, Set<String> skip = const {}}) {
    final lowest = before.values.reduce(min);
    for (final MapEntry(key: id, value: was) in before.entries) {
      if (skip.contains(id)) continue;
      final now = after[id] ?? was;
      final guarded = id == honoreeId || (was - lowest).abs() <= _eps;
      if (guarded && now < was - _eps) return false;
      if (was >= enough - _eps && now < enough - _eps) return false;
    }
    return weightedMean(after, honoreeId: honoreeId) > weightedMean(before, honoreeId: honoreeId) + _eps;
  }

  /// 3. 이 칸을 바꿔도 되는지 (요청한 사람 [requesterId] 말고 다른 친구 기준, [acceptable])
  static ChangeVerdict check({
    required List<SatisfactionStop> stops,
    required SatisfactionStop place,
    required Map<String, MemberTaste> tastes,
    required String requesterId,
    String? honoreeId,
    int walkMinutes = 10,
  }) {
    if (tastes.values.any((t) => breaksMust(t, place))) return ChangeVerdict.must;
    final after = replaced(stops, place);
    Map<String, double> sats(List<SatisfactionStop> course) => {
          for (final MapEntry(key: id, value: t) in tastes.entries)
            id: GroupRecommendService.memberSatisfaction(t, course, walkMinutes: walkMinutes),
        };
    return acceptable(sats(stops), sats(after), honoreeId: honoreeId, skip: {requesterId})
        ? ChangeVerdict.ok
        : ChangeVerdict.lowersFriend;
  }

  /// 4. 마감 때 한 번에 합치기 — 요청을 하나씩 얹는 예전 방식 (여러 요청 합치기 시험이 견줄 기준). 요청은 한 사람당 한 칸.
  /// - 같은 칸에 요청이 겹치면 덜 반영된 사람(처음 코스에서 표시가 적은 사람)이 먼저, 같으면 주인공이 먼저,
  ///   주인공도 없으면 원래 칸을 그대로 둔다 (모두 같은 곳을 원했으면 그곳으로)
  /// - 고른 요청은 덜 반영된 사람 것부터 하나씩 얹으며 [check]를 다시 본다
  static FlowMergeResult merge({
    required List<SatisfactionStop> stops,
    required List<SlotRequest> requests,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    int walkMinutes = 10,
  }) {
    final shares = {
      for (final MapEntry(key: id, value: taste) in tastes.entries) id: sharesOf(taste, stops).length,
    };
    int rank(SlotRequest r) => shares[r.memberId] ?? 0;
    int byPriority(SlotRequest a, SlotRequest b) {
      final byShares = rank(a).compareTo(rank(b));
      if (byShares != 0) return byShares;
      return (b.memberId == honoreeId ? 1 : 0).compareTo(a.memberId == honoreeId ? 1 : 0);
    }

    final outcomes = <String, RequestOutcome>{};
    final winners = <SlotRequest>[];
    final followers = <SlotRequest, List<SlotRequest>>{};
    final bySlot = <String, List<SlotRequest>>{};
    for (final r in requests) {
      (bySlot[r.place.slot] ??= []).add(r);
    }
    for (final group in bySlot.values) {
      group.sort(byPriority);
      final top = group.first;
      final rivals = group.where((r) => r != top && rank(r) == rank(top) && r.place.name != top.place.name);
      if (rivals.isNotEmpty && top.memberId != honoreeId) {
        for (final r in group) {
          outcomes[r.memberId] = RequestOutcome.tied;
        }
        continue;
      }
      winners.add(top);
      for (final r in group.skip(1)) {
        if (r.place.name == top.place.name) {
          (followers[top] ??= []).add(r);
        } else {
          outcomes[r.memberId] = RequestOutcome.overlapped;
        }
      }
    }

    winners.sort(byPriority);
    var current = List.of(stops);
    for (final w in winners) {
      final verdict = check(
        stops: current,
        place: w.place,
        tastes: tastes,
        requesterId: w.memberId,
        honoreeId: honoreeId,
        walkMinutes: walkMinutes,
      );
      final outcome = verdict == ChangeVerdict.ok ? RequestOutcome.applied : RequestOutcome.blocked;
      if (outcome == RequestOutcome.applied) current = replaced(current, w.place);
      for (final r in [w, ...?followers[w]]) {
        outcomes[r.memberId] = outcome;
      }
    }
    return FlowMergeResult(current, outcomes);
  }
}

/// 이 칸을 바꿔도 되는지
enum ChangeVerdict {
  ok,

  /// 누군가의 못 먹는 것·술자리에 걸린다
  must,

  /// 친구를 0.5 아래로 내리거나, 주인공·가장 덜 맞는 사람을 내리거나, 평균이 오르지 않는다
  lowersFriend,
}

/// 한 사람의 '이 칸 바꾸기' 요청
class SlotRequest {
  final String memberId;
  final SatisfactionStop place;

  const SlotRequest(this.memberId, this.place);
}

/// 합친 뒤 요청마다의 결과
enum RequestOutcome {
  /// 반영됨
  applied,

  /// 같은 칸을 더 덜 반영된 친구가 다른 곳으로 바꾸자고 해서 빠짐
  overlapped,

  /// 같은 칸 요청이 표시 개수까지 같고 주인공도 없어서 원래 칸을 그대로 둠
  tied,

  /// 다른 요청과 합쳐 보니 받아들일 수 없어서 빠짐
  blocked,
}

class FlowMergeResult {
  final List<SatisfactionStop> stops;

  /// 요청한 사람 → 결과
  final Map<String, RequestOutcome> outcomes;

  const FlowMergeResult(this.stops, this.outcomes);
}
