import '../models/group_opinion.dart';
import 'group_consensus.dart';
import 'group_recommend_service.dart';

/// 합칠 요청 하나 (참여 기록의 [GroupRequest] + 낸 사람). 낸 사람은 계산에만 쓰고 결과에는 남기지 않는다.
typedef MergeRequest = ({String id, String userId, String slot, int priority, List<GroupPoolPlace> pool});

/// 요청을 한 번에 합친 결과: 합친 코스, 요청 id → 결과([GroupOpinionResult]의 outcome 값), 고른 조합의 표시
typedef RequestMergeOutcome = ({List<GroupPoolPlace> course, Map<String, String> outcomes, String signature});

/// 모임 'AI에게 수정 요청하기 → 마감에 한 번에 합치기' 계산 (2026-12-07 사용자와 정한 규칙).
/// 화면·Firestore·검색과 상관없는 순수 계산이다 (test/group_request_merge_test.dart).
///
/// 1. 요청을 정리한다: 한 사람이 같은 칸에 둘 이상이면 순위가 높은 것만, 한 사람 최대 3개. 코스에 없는 칸은 '바꿀 것 없음'.
///    요청마다 미리 찾아 둔 후보 중 처음 코스에 있는 곳·누군가의 꼭 지킬 조건에 걸리는 곳은 뺀다.
/// 2. 칸마다 선택지 = '그대로' + 그 칸 요청들의 후보 (같은 곳은 하나로. 한 곳이 여러 요청을 함께 반영할 수 있다).
///    칸마다 [optionsPerSlot]개까지: 반영하는 요청 수 → 1순위 요청을 반영하는지 → 칸 안 순위 → 장소 key 순.
/// 3. 모든 조합을 만들고 받아들일 수 있는 것만 남긴다 ([acceptable]):
///    - 같은 곳이 두 칸에 들어가지 않고, 바뀐 칸 앞뒤가 걷는 기준(85%) 안
///    - 0.5 이상이던 사람이 0.5 아래로 내려가지 않고, 주인공·처음에 0.5 미만이던 사람·가장 덜 맞던 사람은 조금도 내려가지 않음
///    - 평균(주인공 2배)이 내려가지 않음 (요청한 사람이 설문으로는 이미 만족도 1이어도 요청은 받는다.
///      그런 조합은 4번의 '반영한 요청 수'로 처음 코스보다 앞선다)
///    요청한 사람은 자기 요청이 반영된 칸을 '맞는 곳'으로 센다 (내 요청 때문에 내가 손해 보는 것은 손해가 아니다).
///    처음 코스(바꾸기 없음)는 늘 남는다.
/// 4. 남은 조합 중 공평 순서로 가장 나은 것: 0.5 미만인 사람 수 → 주인공 → 가장 덜 맞는 사람 → 평균
///    → 반영한 요청 수 → 반영한 1순위 요청 수 → 덜 걷고 더 확인된 곳 ([GroupConsensus.placeCost]) → 조합 표시 순.
///    낸 시각·낸 순서·사람 id는 어디에도 쓰지 않는다 (요청을 어떤 순서로 넣어도 결과가 같다).
/// 5. 요청마다 결과를 정한다 ([GroupOpinionResult]: applied / sameSlot / blocked / unchanged / travel / harmsAlone / harmsTogether).
class GroupRequestMerge {
  GroupRequestMerge._();

  /// 칸마다 견줄 선택지 수 ('그대로' 빼고)
  static const optionsPerSlot = 6;

  static const _eps = 1e-9;

  /// [MergeRequest]로 바꾼다 (참여 기록에서 읽은 요청 → 계산용)
  static MergeRequest of(String userId, GroupRequest r) =>
      (id: r.id, userId: userId, slot: r.slot, priority: r.priority, pool: r.pool);

  /// 한 사람이 같은 칸에 둘 이상이면 순위가 높은 것만, 한 사람 최대 [GroupRequest.maxPerMember]개 (저장 단계에서도 막지만 한 번 더)
  static List<MergeRequest> normalize(Iterable<MergeRequest> requests) {
    final byUser = <String, List<MergeRequest>>{};
    for (final r in requests) {
      (byUser[r.userId] ??= []).add(r);
    }
    final out = <MergeRequest>[];
    for (final list in byUser.values) {
      list.sort((a, b) {
        final byPriority = a.priority.compareTo(b.priority);
        return byPriority != 0 ? byPriority : a.id.compareTo(b.id);
      });
      final kept = <MergeRequest>[];
      for (final r in list) {
        if (kept.any((k) => k.slot == r.slot)) continue;
        if (kept.length >= GroupRequest.maxPerMember) break;
        kept.add(r);
      }
      out.addAll(kept);
    }
    out.sort((a, b) => a.id.compareTo(b.id));
    return out;
  }

  /// 바꾼 코스를 받아들일 수 있는지 ([before]: 처음 코스 만족도, [after]: 요청한 칸을 맞는 곳으로 센 바꾼 코스 만족도)
  /// - 0.5 이상이던 사람이 0.5 아래로 내려가지 않는다
  /// - 주인공, 처음에 0.5 미만이던 사람, 처음에 가장 덜 맞던 사람은 조금도 내려가지 않는다
  /// - 평균(주인공 2배)이 내려가지 않는다
  static bool acceptable(Map<String, double> before, Map<String, double> after, {String? honoreeId}) {
    if (before.isEmpty) return false;
    final lowest = before.values.reduce((a, b) => a < b ? a : b);
    for (final MapEntry(key: id, value: was) in before.entries) {
      final now = after[id] ?? was;
      final guarded = id == honoreeId || was < GroupConsensus.lowLine - _eps || (was - lowest).abs() <= _eps;
      if (guarded && now < was - _eps) return false;
      if (was >= GroupConsensus.lowLine - _eps && now < GroupConsensus.lowLine - _eps) return false;
    }
    final s0 = GroupConsensus.summaryOf(before, honoreeId: honoreeId);
    final s1 = GroupConsensus.summaryOf(after, honoreeId: honoreeId);
    return s1.mean >= s0.mean - _eps;
  }

  /// [course]에서 사람마다 만족도. [wanted]: 사람마다 자기 요청이 반영된 칸
  static Map<String, double> satisfactionWith(
    List<GroupPoolPlace> course,
    Map<String, MemberTaste> tastes,
    Map<String, Set<String>> wanted,
  ) {
    final stops = [for (final p in course) GroupConsensus.stopOf(p)];
    final walk = GroupConsensus.walkMinutesOf(course);
    return {
      for (final e in tastes.entries)
        e.key: GroupRecommendService.memberSatisfaction(
          e.value,
          stops,
          walkMinutes: walk,
          wanted: wanted[e.key] ?? const {},
        ),
    };
  }

  static String _keyOf(GroupPoolPlace p) => p.placeId.isNotEmpty ? p.placeId : p.name;

  /// 요청을 한 번에 합친다 (클래스 설명 1~5).
  /// [rejected]: 실제 길로 확인해서 넘은 조합 표시 (건너뛴다). [keepDraft]: 실제 길 확인이 여러 번 넘어서 처음 코스로 정할 때
  static RequestMergeOutcome merge({
    required List<GroupPoolPlace> draft,
    required List<MergeRequest> requests,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required TravelRule rule,
    Set<String> rejected = const {},
    bool keepDraft = false,
    int optionsPerSlot = GroupRequestMerge.optionsPerSlot,
  }) {
    final valid = normalize(requests);
    final outcomes = <String, String>{};
    final usable = <String, List<GroupPoolPlace>>{};
    final slotIndex = <String, int>{};

    // 1. 정리
    for (final r in valid) {
      final k = draft.indexWhere((p) => p.slot == r.slot);
      if (k < 0) {
        outcomes[r.id] = GroupOpinionResult.unchanged;
        continue;
      }
      slotIndex[r.id] = k;
      final from = k == 0 ? rule.meeting : GroupConsensus.coordOf(draft[k - 1]);
      var blocked = false;
      final list = <GroupPoolPlace>[];
      for (final raw in r.pool) {
        final p = GroupConsensus.atNearestPoint(
          GroupPoolPlace.fromMap({...raw.toMap(), 'slot': r.slot}),
          from,
        );
        if (draft.any((d) => GroupConsensus.samePlace(d, p))) continue;
        if (list.any((x) => GroupConsensus.samePlace(x, p))) continue;
        if (GroupConsensus.blockedReason(p, tastes, current: draft[k]) != null) {
          blocked = true;
          continue;
        }
        list.add(p);
      }
      if (list.isEmpty) {
        outcomes[r.id] = blocked ? GroupOpinionResult.blocked : GroupOpinionResult.unchanged;
        continue;
      }
      usable[r.id] = list;
    }
    final live = [for (final r in valid) if (usable.containsKey(r.id)) r];

    // 2. 칸마다 선택지
    final options = <int, List<({GroupPoolPlace place, Set<String> covers})>>{};
    for (final r in live) {
      final k = slotIndex[r.id]!;
      final list = options.putIfAbsent(k, () => []);
      for (final p in usable[r.id]!) {
        final at = list.indexWhere((o) => GroupConsensus.samePlace(o.place, p));
        if (at >= 0) {
          list[at].covers.add(r.id);
        } else {
          list.add((place: p, covers: {r.id}));
        }
      }
    }
    final priorityOf = {for (final r in live) r.id: r.priority};
    final userOf = {for (final r in live) r.id: r.userId};
    for (final list in options.values) {
      list.sort((a, b) {
        final byCount = b.covers.length.compareTo(a.covers.length);
        if (byCount != 0) return byCount;
        final aFirst = a.covers.any((id) => priorityOf[id] == 1) ? 1 : 0;
        final bFirst = b.covers.any((id) => priorityOf[id] == 1) ? 1 : 0;
        if (aFirst != bFirst) return bFirst.compareTo(aFirst);
        final byRank = a.place.rank.compareTo(b.place.rank);
        return byRank != 0 ? byRank : _keyOf(a.place).compareTo(_keyOf(b.place));
      });
      if (list.length > optionsPerSlot) list.removeRange(optionsPerSlot, list.length);
    }

    final before = GroupConsensus.satisfactionOf(draft, tastes);
    final slots = options.keys.toList()..sort();

    String signatureOf(Map<int, GroupPoolPlace> picks) => [
          for (final k in (picks.keys.toList()..sort())) '${draft[k].slot}=${_keyOf(picks[k]!)}',
        ].join('|');

    // 요청이 반영된 칸: 그 칸에 들어간 곳이 그 요청의 후보에 있으면
    Set<String> appliedIn(Map<int, GroupPoolPlace> picks) => {
          for (final r in live)
            if (picks[slotIndex[r.id]] case final p?)
              if (usable[r.id]!.any((x) => GroupConsensus.samePlace(x, p))) r.id,
        };

    ({List<GroupPoolPlace> course, Map<String, double> after, Set<String> applied})? evaluate(
      Map<int, GroupPoolPlace> picks,
    ) {
      if (picks.isEmpty) return (course: draft, after: before, applied: const {});
      final course = [for (var i = 0; i < draft.length; i++) picks[i] ?? draft[i]];
      for (var a = 0; a < course.length; a++) {
        for (var b = a + 1; b < course.length; b++) {
          if (GroupConsensus.samePlace(course[a], course[b])) return null;
        }
      }
      if (!GroupConsensus.walkableAround(course, picks.keys, rule)) return null;
      final applied = appliedIn(picks);
      final wanted = <String, Set<String>>{};
      for (final id in applied) {
        (wanted[userOf[id]!] ??= {}).add(draft[slotIndex[id]!].slot);
      }
      // 요청한 사람은 자기 요청으로 손해 보지 않는다 (위 3번). 이미 맞던 자리 조건(1)보다 '요청한 칸' 몫((조건+1)/2)이 낮게
      // 나와서, 혼자 요청한 사람의 요청이 '손해 보는 친구가 있어요'로 막혔다 (2026-12-08 시연 시나리오 점검 P05)
      final raw = satisfactionWith(course, tastes, wanted);
      final after = {
        for (final e in raw.entries)
          e.key: wanted.containsKey(e.key) && (before[e.key] ?? 0) > e.value ? before[e.key]! : e.value,
      };
      if (!acceptable(before, after, honoreeId: honoreeId)) return null;
      return (course: course, after: after, applied: applied);
    }

    List<double> keyOf(List<GroupPoolPlace> course, Map<String, double> after, Set<String> applied) {
      final s = GroupConsensus.summaryOf(after, honoreeId: honoreeId);
      return [
        -s.low.toDouble(),
        GroupConsensus.honoreeKept(after, honoreeId),
        s.lowest,
        s.mean,
        applied.length.toDouble(),
        applied.where((id) => priorityOf[id] == 1).length.toDouble(),
        -GroupConsensus.placeCost(course, rule.meeting),
      ];
    }

    // 3·4. 모든 조합을 견준다
    ({Map<int, GroupPoolPlace> picks, List<GroupPoolPlace> course, Set<String> applied, List<double> key, String sig})?
        best;
    final baseline = (
      picks: <int, GroupPoolPlace>{},
      course: draft,
      applied: <String>{},
      key: keyOf(draft, before, const {}),
      sig: '',
    );
    if (!keepDraft) {
      void walk(int i, Map<int, GroupPoolPlace> picks) {
        if (i == slots.length) {
          final sig = signatureOf(picks);
          if (picks.isEmpty || rejected.contains(sig)) return;
          final result = evaluate(picks);
          if (result == null) return;
          final key = keyOf(result.course, result.after, result.applied);
          final current = best;
          final better = current == null ||
              GroupConsensus.compareKeys(key, current.key) < 0 ||
              (GroupConsensus.compareKeys(key, current.key) == 0 && sig.compareTo(current.sig) < 0);
          if (better) {
            best = (picks: Map.of(picks), course: result.course, applied: result.applied, key: key, sig: sig);
          }
          return;
        }
        final k = slots[i];
        walk(i + 1, picks);
        for (final o in options[k]!) {
          walk(i + 1, {...picks, k: o.place});
        }
      }

      walk(0, const {});
    }
    final found = best;
    final chosen =
        found != null && GroupConsensus.compareKeys(found.key, baseline.key) < 0 ? found : baseline;

    // 5. 요청마다 결과
    for (final r in live) {
      final k = slotIndex[r.id]!;
      if (chosen.applied.contains(r.id)) {
        outcomes[r.id] = GroupOpinionResult.applied;
        continue;
      }
      if (chosen.picks.containsKey(k)) {
        outcomes[r.id] = GroupOpinionResult.sameSlot;
        continue;
      }
      var allTravel = true;
      var anyAcceptable = false;
      var allHarmAlone = true;
      for (final c in usable[r.id]!) {
        final picks = {...chosen.picks, k: c};
        final course = [for (var i = 0; i < draft.length; i++) picks[i] ?? draft[i]];
        final walkOk = GroupConsensus.walkableAround(course, picks.keys, rule) &&
            !keepDraft &&
            !rejected.contains(signatureOf(picks));
        if (!walkOk) continue;
        allTravel = false;
        if (evaluate(picks) != null) anyAcceptable = true;
        if (evaluate({k: c}) != null) allHarmAlone = false;
      }
      outcomes[r.id] = allTravel
          ? GroupOpinionResult.travel
          : anyAcceptable
              ? GroupOpinionResult.harmsTogether
              : allHarmAlone
                  ? GroupOpinionResult.harmsAlone
                  : GroupOpinionResult.harmsTogether;
    }
    return (course: chosen.course, outcomes: outcomes, signature: chosen.sig);
  }

  /// [merge]로 고른 조합의 바뀐 칸 앞뒤 구간을 실제 길([checkLegs], 앱은 TMAP)로 확인하면서 합친다.
  /// 넘으면 그 조합을 빼고 다음으로 나은 조합을, [tries]번 넘으면 처음 코스로 정한다.
  /// [checkLegs]가 실패(예외)하면 직선 어림으로 이미 확인한 조합이라 그대로 쓴다 (확정이 멈추지 않게).
  static Future<RequestMergeOutcome> mergeChecked({
    required List<GroupPoolPlace> draft,
    required List<MergeRequest> requests,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required TravelRule rule,
    required Future<bool> Function(List<GroupPoolPlace> course, Set<int> legs) checkLegs,
    int tries = 4,
    void Function(String message)? log,
  }) async {
    final rejected = <String>{};
    for (var attempt = 0;; attempt++) {
      final merged = merge(
        draft: draft,
        requests: requests,
        tastes: tastes,
        honoreeId: honoreeId,
        rule: rule,
        rejected: rejected,
        keepDraft: attempt >= tries,
      );
      if (merged.signature.isEmpty) return merged;
      final legs = <int>{
        for (var i = 0; i < merged.course.length; i++)
          if (!GroupConsensus.samePlace(merged.course[i], draft[i])) ...[i, i + 1],
      };
      try {
        if (await checkLegs(merged.course, legs)) return merged;
      } catch (e) {
        log?.call('실제 길 확인 실패, 직선 어림으로 정함: $e');
        return merged;
      }
      log?.call('실제 길로 기준을 넘어서 다음 조합으로: ${merged.signature}');
      rejected.add(merged.signature);
    }
  }
}
