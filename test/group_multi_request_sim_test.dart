// 한 사람이 여러 칸(최대 3개)을 바꾸자고 할 때, 마감에 한 번에 합치는 방법 — 시험용 원형 (2026-12-07)
//
// 앱 코드(lib)는 바꾸지 않는다. 합치는 함수 원형([multiMerge])을 이 파일 안에 두고, 최종 흐름 시뮬레이션과 같은 재료
// (실제 추천 엔진이 만든 16모임 코스 + 근처 대체 가게, build/group_sim_results/final)로 돌려 본다. 재료가 없으면 건너뛴다.
//
// 합치는 방법: 요청을 하나씩 얹지 않는다. 칸마다 '그대로' 또는 요청된 곳 하나를 넣은 모든 조합을 한꺼번에 견준다.
// 1. 아무도 손해 보지 않는 조합만 남긴다. 손해는 '남의 요청 때문에' 생긴 것만 센다 (내 요청으로 바뀐 칸은 처음 곳으로 되돌려 놓고 본다).
//    기본 (2026-12-07 정한 규칙, FinalFlow.acceptable과 같다): 못 먹는 것·술자리 / 0.5 이상이던 친구가 0.5 아래로 /
//    주인공·가장 덜 맞던 친구가 조금이라도 내려감 / 평균(주인공 2배)이 오르지 않음.
//    '내 취향 반영' 표시(예전 '몫')가 사라지는 것은 손해로 세지 않는다 (12/03 밤 규칙: 표시는 바꾸기를 막지 않는다)
//    엄격: 위에 더해 누구든 조금이라도 내려가면 손해
//    바뀐 곳 앞뒤가 걸어서 이어지지 않는 조합도 뺀다
// 2. 남은 조합 중 고르는 순서. 먼저 낸 순서는 보지 않는다.
//    ① 모두의 만족도 (앱과 같은 순서: 0.5 미만 적게 → 주인공이 0.5 아래가 아닌 것 → 최저 높게 → 평균(주인공 2배) 높게)
//    ② 덜 반영된 사람(처음 코스의 취향 표시가 적은 사람, 같으면 주인공)부터, 요청이 하나라도 받아들여진 사람 수
//    ③ 각자 1순위 요청이 받아들여진 수  ④ 받아들여진 요청 수  ⑤ 덜 걷는 쪽
//    ⑥ 그래도 같으면 그 조합들끼리 다른 칸은 그대로 두고 나머지 칸만 다시 고른다
// 3. 요청마다 결과와 이유를 남긴다 (반영 / 같은 칸에 다른 요청 / 이 요청만으로도 손해 / 다른 요청과 같이 넣으면 손해 / 걷는 시간 …)
//
// 확인하는 것: 손해 0건, 요청 순서를 섞어도 결과가 똑같음, 계산 시간, 요청 1·2·3개일 때 반영 정도
// (지금 함수 FinalFlow.merge, '하나씩 얹는 방식'과 비교)
import 'dart:io';
import 'dart:math';

import 'package:course_app/services/group_final_flow.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'group_sim_scenarios.dart' as sim;

const runs = 100;

/// 한 사람의 요청 하나. [priority] 1이 1순위.
class MultiRequest {
  MultiRequest(this.memberId, this.place, this.priority);

  final String memberId;
  final SatisfactionStop place;
  final int priority;

  @override
  String toString() => '$memberId ${place.slot}→${place.name} ($priority순위)';
}

enum MultiOutcome {
  applied('반영'),
  sameSlot('같은 칸에 다른 요청이 들어감'),
  harmsAlone('이 요청만으로도 친구가 손해'),
  harmsTogether('다른 요청과 같이 넣으면 친구가 손해'),
  walk('걷는 시간이 넘음'),
  must('못 먹는 것·술자리'),
  tied('같은 칸 요청끼리 모든 기준이 같아 그대로'),
  unchanged('바꿀 것 없음'),
  missed('넣어도 되는데 빠짐(있으면 안 됨)');

  const MultiOutcome(this.label);

  final String label;
}

class MultiMergeResult {
  MultiMergeResult(this.stops, this.outcomes, {required this.combos, required this.valid, required this.tieRounds});

  final List<SatisfactionStop> stops;
  final Map<MultiRequest, MultiOutcome> outcomes;

  /// 견준 조합 수
  final int combos;

  /// 그중 아무도 손해 보지 않는 조합 수
  final int valid;

  /// 동점이라 칸을 그대로 둔 횟수
  final int tieRounds;
}

/// 칸 하나에 요청된 곳 하나 (같은 곳을 요청한 사람은 함께 센다)
class _Option {
  _Option(this.index, this.place);

  final int index;
  final SatisfactionStop place;
  final by = <String>{};
  final requests = <MultiRequest>[];
}

typedef _Combo = ({List<SatisfactionStop> course, Map<int, _Option> chosen, List<double> key});

/// [a]가 [b]보다 나으면 양수 (앞에서부터 클수록 좋다, 소수 여섯째 자리까지)
int compareKey(List<double> a, List<double> b) {
  for (var i = 0; i < min(a.length, b.length); i++) {
    final x = (a[i] * 1e6).round();
    final y = (b[i] * 1e6).round();
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

MultiMergeResult multiMerge({
  required List<SatisfactionStop> draft,
  required List<MultiRequest> requests,
  required Map<String, MemberTaste> tastes,
  String? honoreeId,
  required double Function(String id, List<SatisfactionStop> stops) sat,
  required bool Function(List<SatisfactionStop> course, Set<int> changed) walkable,
  required double Function(List<SatisfactionStop> course) walkCost,
  bool strict = false,
}) {
  final outcomes = <MultiRequest, MultiOutcome>{};
  final ids = tastes.keys.toList()..sort();

  // 1. 정리: 한 사람이 같은 칸에 두 곳을 냈으면 순위가 높은 것만 본다 (화면에서 막을 일)
  final own = <String, MultiRequest>{};
  for (final r in requests) {
    final k = '${r.memberId}|${r.place.slot}';
    final prev = own[k];
    if (prev == null ||
        r.priority < prev.priority ||
        (r.priority == prev.priority && r.place.name.compareTo(prev.place.name) < 0)) {
      if (prev != null) outcomes[prev] = MultiOutcome.unchanged;
      own[k] = r;
    } else {
      outcomes[r] = MultiOutcome.unchanged;
    }
  }
  final options = <int, List<_Option>>{};
  for (final r in own.values) {
    final i = draft.indexWhere((s) => s.slot == r.place.slot);
    if (i < 0 || draft.any((s) => s.name == r.place.name)) {
      outcomes[r] = MultiOutcome.unchanged;
      continue;
    }
    if (tastes.values.any((t) => FinalFlow.breaksMust(t, r.place))) {
      outcomes[r] = MultiOutcome.must;
      continue;
    }
    final list = options.putIfAbsent(i, () => []);
    _Option? option;
    for (final o in list) {
      if (o.place.name == r.place.name) option = o;
    }
    if (option == null) {
      option = _Option(i, r.place);
      list.add(option);
    }
    option.by.add(r.memberId);
    option.requests.add(r);
  }
  for (final list in options.values) {
    list.sort((a, b) => a.place.name.compareTo(b.place.name));
  }
  final slots = options.keys.toList()..sort();

  final before = {for (final id in ids) id: sat(id, draft)};
  final lowest = before.values.reduce(min);
  final shares = {for (final id in ids) id: FinalFlow.sharesOf(tastes[id]!, draft)};
  // 덜 반영된 단계: 처음 코스의 취향 표시가 적을수록 앞, 같으면 주인공이 앞
  int levelOf(String id) => shares[id]!.length * 2 + (id == honoreeId ? 0 : 1);
  final levels = {for (final id in ids) levelOf(id)}.toList()..sort();

  // 남의 요청 때문에 손해 보는 사람이 없는지. 내 요청으로 바뀐 칸은 처음 곳으로 되돌려 놓고 본다
  bool harmless(List<SatisfactionStop> course, Map<int, _Option> chosen) {
    for (final id in ids) {
      final seen = [
        for (var i = 0; i < course.length; i++) (chosen[i]?.by.contains(id) ?? false) ? draft[i] : course[i],
      ];
      var touched = false;
      for (var i = 0; i < seen.length; i++) {
        if (seen[i].name != draft[i].name) touched = true;
      }
      if (!touched) continue;
      final after = sat(id, seen);
      final protected = strict || (before[id]! - lowest).abs() <= 1e-9 || id == honoreeId;
      if (after < before[id]! - 1e-9 && (protected || (before[id]! >= FinalFlow.enough - 1e-9 && after < FinalFlow.enough - 1e-9))) {
        return false;
      }
    }
    // 바뀐 코스는 평균(주인공 2배)이 올라야 한다
    if (course.indexed.any((e) => e.$2.name != draft[e.$1].name)) {
      final now = {for (final id in ids) id: sat(id, course)};
      if (FinalFlow.weightedMean(now, honoreeId: honoreeId) <= FinalFlow.weightedMean(before, honoreeId: honoreeId) + 1e-9) {
        return false;
      }
    }
    return true;
  }

  List<double> keyOf(List<SatisfactionStop> course, Map<int, _Option> chosen) {
    final applied = <String>{for (final o in chosen.values) ...o.by};
    final s = {for (final id in ids) id: sat(id, course)};
    return [
      ...FinalFlow.fairKey(s, honoreeId: honoreeId),
      for (final l in levels) applied.where((id) => levelOf(id) == l).length.toDouble(),
      chosen.values.fold<int>(0, (n, o) => n + o.requests.where((r) => r.priority == 1).length).toDouble(),
      chosen.values.fold<int>(0, (n, o) => n + o.requests.length).toDouble(),
      -walkCost(course),
    ];
  }

  // 2. 모든 조합: 칸마다 그대로 또는 요청된 곳 하나
  var combos = 0;
  final valid = <_Combo>[];
  void visit(int d, List<SatisfactionStop> course, Map<int, _Option> chosen) {
    if (d == slots.length) {
      combos++;
      if (chosen.isNotEmpty) {
        if (course.map((s) => s.name).toSet().length != course.length) return;
        if (!walkable(course, chosen.keys.toSet())) return;
        if (!harmless(course, chosen)) return;
      }
      valid.add((course: course, chosen: chosen, key: keyOf(course, chosen)));
      return;
    }
    final i = slots[d];
    visit(d + 1, course, chosen);
    for (final o in options[i]!) {
      visit(d + 1, FinalFlow.replaced(course, o.place), {...chosen, i: o});
    }
  }

  visit(0, List.unmodifiable(draft), const <int, _Option>{});

  // 3. 가장 나은 조합. 동점이면 그 조합들끼리 다른 칸은 그대로 두고 다시 고른다 (처음 코스는 늘 남아 있어서 끝난다)
  final fixed = <int>{};
  var tieRounds = 0;
  late _Combo best;
  while (true) {
    final pool = [
      for (final c in valid)
        if (fixed.every((i) => !c.chosen.containsKey(i))) c,
    ];
    var top = pool.first;
    for (final c in pool) {
      if (compareKey(c.key, top.key) > 0) top = c;
    }
    final ties = [
      for (final c in pool)
        if (compareKey(c.key, top.key) == 0) c,
    ];
    if (ties.length == 1) {
      best = top;
      break;
    }
    for (final i in slots) {
      if (ties.map((c) => c.chosen[i]?.place.name ?? '').toSet().length > 1) fixed.add(i);
    }
    tieRounds++;
  }

  // 4. 요청마다 결과와 이유: 고른 조합에 이 요청만 더 넣어 본다
  final course = best.course;
  final chosen = best.chosen;
  for (final i in slots) {
    for (final o in options[i]!) {
      final MultiOutcome outcome;
      if (identical(chosen[i], o)) {
        outcome = MultiOutcome.applied;
      } else if (chosen.containsKey(i)) {
        outcome = MultiOutcome.sameSlot;
      } else {
        final withIt = FinalFlow.replaced(course, o.place);
        final chosenWith = {...chosen, i: o};
        if (withIt.map((s) => s.name).toSet().length != withIt.length) {
          outcome = MultiOutcome.unchanged;
        } else if (!walkable(withIt, chosenWith.keys.toSet())) {
          outcome = MultiOutcome.walk;
        } else if (!harmless(withIt, chosenWith)) {
          outcome = harmless(FinalFlow.replaced(draft, o.place), {i: o})
              ? MultiOutcome.harmsTogether
              : MultiOutcome.harmsAlone;
        } else if (fixed.contains(i)) {
          outcome = MultiOutcome.tied;
        } else {
          outcome = MultiOutcome.missed;
        }
      }
      for (final r in o.requests) {
        outcomes[r] = outcome;
      }
    }
  }
  return MultiMergeResult(course, outcomes, combos: combos, valid: valid.length, tieRounds: tieRounds);
}

// ── 시뮬레이션 ──

/// 바뀐 곳 앞뒤 구간만 걸어서 이어지는지 본다 (1번 장소는 만나는 곳에서 13분 안)
bool walkableAround(sim.Scenario sc, List<SatisfactionStop> course, Set<int> changed) {
  bool legOk(int j) {
    if (j < 0 || j >= course.length) return true;
    final a = j == 0 ? sc.meet : sc.xy[course[j - 1].name];
    final b = sc.xy[course[j].name];
    if (a == null || b == null) return true;
    return sim.walkMinutes(a, b) <= (j == 0 ? 13 : sc.walkLimit);
  }

  for (final i in changed) {
    if (!legOk(i) || !legOk(i + 1)) return false;
  }
  return true;
}

/// 하나씩 얹는 방식: 주어진 순서대로, 지금 코스 기준으로 손해 검사(FinalFlow.check). 칸마다 먼저 온 요청이 차지한다.
List<SatisfactionStop> naiveMerge(sim.Scenario sc, List<SatisfactionStop> draft, List<MultiRequest> order) {
  var current = List.of(draft);
  final changed = <int>{};
  for (final r in order) {
    final i = current.indexWhere((s) => s.slot == r.place.slot);
    if (i < 0 || changed.contains(i) || current.any((s) => s.name == r.place.name)) continue;
    final verdict = FinalFlow.check(
        stops: current, place: r.place, tastes: sc.tastes, requesterId: r.memberId, honoreeId: sc.honoree);
    if (verdict != ChangeVerdict.ok) continue;
    final next = FinalFlow.replaced(current, r.place);
    if (!walkableAround(sc, next, {...changed, i})) continue;
    current = next;
    changed.add(i);
  }
  return current;
}

/// 결과만 보고 '아무도 손해 보지 않음'을 따로 확인한다. 어긴 내용을 돌려준다
List<String> violations(sim.Scenario sc, List<SatisfactionStop> draft, MultiMergeResult m, List<MultiRequest> requests,
    double Function(String, List<SatisfactionStop>) sat,
    {required bool strict}) {
  final out = <String>[];
  final lowest = sc.tastes.keys.map((id) => sat(id, draft)).reduce(min);
  if (m.stops.indexed.any((e) => e.$2.name != draft[e.$1].name)) {
    final start = {for (final id in sc.tastes.keys) id: sat(id, draft)};
    final end = {for (final id in sc.tastes.keys) id: sat(id, m.stops)};
    if (FinalFlow.weightedMean(end, honoreeId: sc.honoree) <= FinalFlow.weightedMean(start, honoreeId: sc.honoree) + 1e-9) {
      out.add('바뀌었는데 평균이 오르지 않음');
    }
  }
  for (final id in sc.tastes.keys) {
    final mine = {
      for (final r in requests)
        if (r.memberId == id && m.outcomes[r] == MultiOutcome.applied) r.place.slot,
    };
    final seen = [for (var i = 0; i < draft.length; i++) mine.contains(draft[i].slot) ? draft[i] : m.stops[i]];
    final start = sat(id, draft);
    final after = sat(id, seen);
    final protected = strict || (start - lowest).abs() <= 1e-9 || id == sc.honoree;
    if (protected && after < start - 1e-9) out.add('$id가 내려감 ${start.toStringAsFixed(3)}→${after.toStringAsFixed(3)}');
    if (!protected && start >= FinalFlow.enough - 1e-9 && after < FinalFlow.enough - 1e-9) out.add('$id가 0.5 아래로');
    for (final s in m.stops) {
      if (!draft.contains(s) && FinalFlow.breaksMust(sc.tastes[id]!, s)) out.add('${s.name}이 $id의 꼭 지킬 조건에 걸림');
    }
  }
  final changed = {
    for (var i = 0; i < draft.length; i++)
      if (m.stops[i].name != draft[i].name) i,
  };
  if (changed.isNotEmpty && !walkableAround(sc, m.stops, changed)) out.add('걸어서 이어지지 않음');
  for (final i in changed) {
    if (!requests.any((r) => r.place.name == m.stops[i].name && m.outcomes[r] == MultiOutcome.applied)) {
      out.add('${m.stops[i].name}: 반영된 요청 없이 바뀜');
    }
  }
  return out;
}

/// 사람마다 칸마다 바꾸자고 할 곳
/// - shown: 앱이 보여 주는 후보에서 고른 곳 (혼자 바꿔도 손해 없고 걸어서 이어지는 곳을 모두에게 좋은 순으로 3곳 → 그중 나한테 가장 좋은 곳)
/// - selfish: 미리 확인을 무시하고 나한테만 가장 좋은 곳
class SlotWish {
  SlotWish(this.slot, {required this.hasShare, this.shown, this.shownGain = 0, this.selfish, this.selfishGain = 0});

  final String slot;
  final bool hasShare;
  final SatisfactionStop? shown;
  final double shownGain;
  final SatisfactionStop? selfish;
  final double selfishGain;
}

List<SlotWish> wishesOf(
    sim.Scenario sc, String member, List<SatisfactionStop> course, double Function(String, List<SatisfactionStop>) sat) {
  final mine = FinalFlow.sharesOf(sc.tastes[member]!, course);
  final before = sat(member, course);
  final used = {for (final s in course) s.name};
  final out = <SlotWish>[];
  for (var index = 0; index < course.length; index++) {
    final slot = course[index].slot;
    final seen = <String>{};
    final shown = <(SatisfactionStop, double, double)>[];
    SatisfactionStop? selfish;
    var selfishGain = 0.0;
    for (final place in [
      for (final c in sc.courses)
        for (final s in c)
          if (s.slot == slot) s,
      ...?sc.pools[slot],
    ]) {
      if (used.contains(place.name) || !seen.add(place.name)) continue;
      final after = FinalFlow.replaced(course, place);
      final gain = sat(member, after) - before;
      if (gain < sim.minGain) continue;
      if (gain > selfishGain) {
        selfish = place;
        selfishGain = gain;
      }
      final verdict = FinalFlow.check(
          stops: course, place: place, tastes: sc.tastes, requesterId: member, honoreeId: sc.honoree);
      if (verdict != ChangeVerdict.ok || !walkableAround(sc, after, {index})) continue;
      final all = {for (final id in sc.tastes.keys) id: sat(id, after)};
      shown.add((place, gain, FinalFlow.weightedMean(all, honoreeId: sc.honoree) + all.values.reduce(min)));
    }
    shown.sort((a, b) => b.$3.compareTo(a.$3));
    final top = shown.take(3).toList()..sort((a, b) => b.$2.compareTo(a.$2));
    out.add(SlotWish(slot,
        hasShare: mine.containsKey(slot),
        shown: top.isEmpty ? null : top.first.$1,
        shownGain: top.isEmpty ? 0 : top.first.$2,
        selfish: selfish,
        selfishGain: selfishGain));
  }
  // 1순위: 내 몫이 없는 칸 먼저, 그 안에서 나한테 더 좋아지는 순
  out.sort((a, b) {
    final byShare = (a.hasShare ? 1 : 0).compareTo(b.hasShare ? 1 : 0);
    if (byShare != 0) return byShare;
    return max(b.shownGain, b.selfishGain).compareTo(max(a.shownGain, a.selfishGain));
  });
  return out;
}

List<MultiRequest> pickRequests(List<SlotWish> wishes, String member, int k, Random rnd, double insistP) {
  final out = <MultiRequest>[];
  for (final w in wishes) {
    if (out.length >= k) break;
    final insist = insistP > 0 && rnd.nextDouble() < insistP;
    final place = insist ? (w.selfish ?? w.shown) : w.shown;
    if (place == null) continue;
    out.add(MultiRequest(member, place, out.length + 1));
  }
  return out;
}

/// 칸마다 모두에게 인기 있는 곳 5개 (손해 검사는 안 한다)
Map<int, List<SatisfactionStop>> popularPlaces(
    sim.Scenario sc, List<SatisfactionStop> draft, double Function(String, List<SatisfactionStop>) sat) {
  final used = {for (final s in draft) s.name};
  final out = <int, List<SatisfactionStop>>{};
  for (var i = 0; i < draft.length; i++) {
    final seen = <String>{};
    final scored = <(SatisfactionStop, double)>[];
    for (final p in [
      for (final c in sc.courses)
        for (final s in c)
          if (s.slot == draft[i].slot) s,
      ...?sc.pools[draft[i].slot],
    ]) {
      if (used.contains(p.name) || !seen.add(p.name)) continue;
      final after = FinalFlow.replaced(draft, p);
      final all = {for (final id in sc.tastes.keys) id: sat(id, after)};
      scored.add((p, FinalFlow.weightedMean(all, honoreeId: sc.honoree) + all.values.reduce(min)));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    out[i] = [for (final s in scored.take(5)) s.$1];
  }
  return out;
}

/// 일부러 어렵게: 모두가(아쉽지 않은 사람도) 칸마다 최대 3칸, 인기 있는 곳 5개 중 아무거나 요청한다. 순위도 아무렇게나.
/// 같은 곳·같은 칸 요청이 많이 겹치고, 따로는 괜찮지만 같이 넣으면 손해인 경우도 생긴다.
List<MultiRequest> stressRequests(
    sim.Scenario sc, List<SatisfactionStop> draft, Map<int, List<SatisfactionStop>> popular, Random rnd) {
  final out = <MultiRequest>[];
  for (final id in sc.tastes.keys) {
    final idx = [
      for (var i = 0; i < draft.length; i++)
        if (popular[i]!.isNotEmpty) i,
    ]..shuffle(rnd);
    var priority = 0;
    for (final i in idx.take(3)) {
      out.add(MultiRequest(id, popular[i]![rnd.nextInt(popular[i]!.length)], ++priority));
    }
  }
  return out..shuffle(rnd);
}

class Tally {
  int groups = 0;
  int people = 0;
  int wanted = 0; // 처음 코스가 아쉬운 사람
  int requesters = 0; // 그중 요청을 낸 사람
  int requests = 0;
  int applied = 0;
  int firsts = 0; // 1순위 요청
  int firstsApplied = 0;
  int requestersApplied = 0; // 요청이 하나라도 반영된 사람
  int oldRequests = 0; // (1개일 때) 지금 함수 FinalFlow.merge
  int oldApplied = 0;
  int belowStart = 0;
  int belowEnd = 0;
  double minStart = 0;
  double minEnd = 0;
  int lowered = 0; // 반영된 요청이 없는데 만족도가 조금이라도 내려간 사람 (기본 기준에선 0.5 아래로는 안 감)
  int naiveRuns = 0;
  int naiveDiffer = 0; // 하나씩 얹는 방식: 순서만 바꿨는데 결과가 달라진 모임
  int shuffleDiffer = 0; // 이 방법: 순서를 섞었더니 결과가 달라진 모임 (0이어야 한다)
  int violated = 0; // 손해 규칙을 어긴 모임 (0이어야 한다)
  int maxCombos = 0;
  int tieGroups = 0;
  final reasons = <MultiOutcome, int>{};

  static Tally sum(Iterable<Tally> all) {
    final t = Tally();
    for (final o in all) {
      t
        ..groups += o.groups
        ..people += o.people
        ..wanted += o.wanted
        ..requesters += o.requesters
        ..requests += o.requests
        ..applied += o.applied
        ..firsts += o.firsts
        ..firstsApplied += o.firstsApplied
        ..requestersApplied += o.requestersApplied
        ..oldRequests += o.oldRequests
        ..oldApplied += o.oldApplied
        ..belowStart += o.belowStart
        ..belowEnd += o.belowEnd
        ..minStart += o.minStart
        ..minEnd += o.minEnd
        ..lowered += o.lowered
        ..naiveRuns += o.naiveRuns
        ..naiveDiffer += o.naiveDiffer
        ..shuffleDiffer += o.shuffleDiffer
        ..violated += o.violated
        ..maxCombos = max(t.maxCombos, o.maxCombos)
        ..tieGroups += o.tieGroups;
      o.reasons.forEach((k, v) => t.reasons.update(k, (n) => n + v, ifAbsent: () => v));
    }
    return t;
  }

  String pct(int a, int b) => b == 0 ? '-' : '${(a * 100 / b).round()}%';

  String line(int k) {
    final reasonText = (reasons.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .map((e) => '${e.key.label} ${pct(e.value, requests)}')
        .join(' · ');
    return '요청 $k개까지 | 아쉬운 사람 중 요청 ${pct(requesters, wanted)} · 요청한 사람 1명당 ${(requests / max(1, requesters)).toStringAsFixed(2)}개\n'
        '  요청 반영 ${pct(applied, requests)}${oldRequests > 0 ? ' (지금 함수 ${pct(oldApplied, oldRequests)})' : ''}'
        ' · 1순위 반영 ${pct(firstsApplied, firsts)} · 하나라도 반영된 사람 ${pct(requestersApplied, requesters)}\n'
        '  0.5 미만(모임당) ${(belowStart / groups).toStringAsFixed(2)}→${(belowEnd / groups).toStringAsFixed(2)}명'
        ' · 최저 ${(minStart / groups).toStringAsFixed(3)}→${(minEnd / groups).toStringAsFixed(3)}'
        ' · 반영 없이 조금 내려간 사람 ${pct(lowered, people)}\n'
        '  손해 규칙 어김 $violated번 · 순서 섞어서 달라짐 $shuffleDiffer번'
        ' · (비교) 하나씩 얹으면 순서 따라 달라짐 ${pct(naiveDiffer, naiveRuns)}'
        ' · 최대 조합 $maxCombos개 · 동점 처리 $tieGroups번\n'
        '  결과: $reasonText';
  }
}

Map<int, Tally> simulate(List<sim.Scenario> loaded,
    {required int k, required double insistP, required bool strict, required int seed}) {
  final rnd = Random(seed);
  final bySize = <int, Tally>{};
  var printed = 0;
  for (final sc in loaded) {
    final cache = <String, double>{};
    double sat(String id, List<SatisfactionStop> stops) =>
        cache.putIfAbsent('$id|${stops.map((s) => s.name).join('>')}', () => sc.sat(id, stops));
    final ids = sc.tastes.keys.toList();
    final sats = [
      for (final c in sc.courses) {for (final id in ids) id: sat(id, c)},
    ];
    final pick = FinalFlow.pickInitial(sats, honoreeId: sc.honoree);
    final draft = sc.courses[pick];
    final start = sats[pick];
    final wishes = {for (final id in ids) id: wishesOf(sc, id, draft, sat)};
    final t = bySize.putIfAbsent(sc.size, Tally.new);
    MultiMergeResult merge(List<MultiRequest> rs) => multiMerge(
          draft: draft,
          requests: rs,
          tastes: sc.tastes,
          honoreeId: sc.honoree,
          sat: sat,
          walkable: (c, changed) => walkableAround(sc, c, changed),
          walkCost: sc.totalWalk,
          strict: strict,
        );
    String names(List<SatisfactionStop> c) => c.map((s) => s.name).join(' → ');

    for (var run = 0; run < runs; run++) {
      final requests = <MultiRequest>[];
      for (final id in ids) {
        final p = sim.drawPersona(rnd);
        if (rnd.nextDouble() < p.neverP || start[id]! >= p.threshold) continue;
        t.wanted++;
        final mine = pickRequests(wishes[id]!, id, k, rnd, insistP);
        if (mine.isEmpty) continue;
        t.requesters++;
        requests.addAll(mine);
      }
      requests.shuffle(rnd);

      final m = merge(requests);
      final again = merge(List.of(requests)..shuffle(rnd));
      if (names(m.stops) != names(again.stops) || requests.any((r) => m.outcomes[r] != again.outcomes[r])) {
        t.shuffleDiffer++;
      }
      final bad = violations(sc, draft, m, requests, sat, strict: strict);
      if (bad.isNotEmpty) {
        t.violated++;
        if (printed++ < 5) printOnFailure('${sc.id} 손해: ${bad.join(', ')} | 요청 $requests');
      }
      if (k == 1) {
        final old = FinalFlow.merge(
            stops: draft,
            requests: [for (final r in requests) SlotRequest(r.memberId, r.place)],
            tastes: sc.tastes,
            honoreeId: sc.honoree);
        t.oldRequests += requests.length;
        t.oldApplied += old.outcomes.values.where((o) => o == RequestOutcome.applied).length;
      }
      if (requests.length >= 2) {
        t.naiveRuns++;
        final a = naiveMerge(sc, draft, requests);
        final b = naiveMerge(sc, draft, List.of(requests)..shuffle(rnd));
        if (names(a) != names(b)) t.naiveDiffer++;
      }

      final end = {for (final id in ids) id: sat(id, m.stops)};
      final applied = [
        for (final r in requests)
          if (m.outcomes[r] == MultiOutcome.applied) r,
      ];
      t
        ..groups += 1
        ..people += ids.length
        ..requests += requests.length
        ..applied += applied.length
        ..firsts += requests.where((r) => r.priority == 1).length
        ..firstsApplied += applied.where((r) => r.priority == 1).length
        ..requestersApplied += applied.map((r) => r.memberId).toSet().length
        ..belowStart += start.values.where((x) => x < FinalFlow.enough).length
        ..belowEnd += end.values.where((x) => x < FinalFlow.enough).length
        ..minStart += start.values.reduce(min)
        ..minEnd += end.values.reduce(min)
        ..lowered += ids.where((id) => !applied.any((r) => r.memberId == id) && end[id]! < start[id]! - 1e-9).length
        ..maxCombos = max(t.maxCombos, m.combos)
        ..tieGroups += m.tieRounds > 0 ? 1 : 0;
      for (final r in requests) {
        t.reasons.update(m.outcomes[r]!, (n) => n + 1, ifAbsent: () => 1);
      }
    }
  }
  return bySize;
}

void main() {
  final dir = Directory('build/group_sim_results/${sim.label}');
  final ready = dir.existsSync() && File('${dir.path}/_DONE.json').existsSync();
  final skip = ready ? false : '재료 없음: tool/group_sim/final_flow_sim_main.dart를 먼저 돌려 build/group_sim_results/${sim.label} 을 만든다';

  test('여러 요청 한 번에 합치기: 요청 1·2·3개 × (기본 기준 / 엄격 기준 / 30%는 미리 확인 무시)', () {
    final loaded = sim.loadAll(dir);
    expect(loaded, isNotEmpty);
    final out = StringBuffer('\n[여러 요청 합치기] 모임 ${loaded.length}개 × $runs번씩 (실제 엔진 코스: ${sim.label})\n');
    const modes = [
      ('기본 기준 · 앱이 보여 주는 후보에서 고름', false, 0.0),
      ('엄격 기준(아무도 조금도 안 내려감) · 앱 후보에서 고름', true, 0.0),
      ('기본 기준 · 요청의 30%는 미리 확인을 무시하고 나한테만 좋은 곳', false, 0.3),
    ];
    for (final (name, strict, insistP) in modes) {
      out.writeln('\n■ $name');
      for (final k in [1, 2, 3]) {
        final bySize = simulate(loaded, k: k, insistP: insistP, strict: strict, seed: 20261207);
        final t = Tally.sum(bySize.values);
        expect(t.violated, 0, reason: '$name, $k개: 손해 규칙 어김');
        expect(t.shuffleDiffer, 0, reason: '$name, $k개: 순서를 섞었더니 결과가 달라짐');
        expect(t.reasons[MultiOutcome.missed] ?? 0, 0, reason: '$name, $k개: 넣어도 되는데 빠진 요청');
        out.writeln(t.line(k));
        final sizes = bySize.keys.toList()..sort();
        out.writeln('  모임 크기별 요청 반영: ${[
          for (final size in sizes) '$size명 ${bySize[size]!.pct(bySize[size]!.applied, bySize[size]!.requests)}',
        ].join(' · ')}');
      }
    }
    // ignore: avoid_print
    print(out);
  }, skip: skip);

  test('일부러 어렵게: 모두가 3칸씩 (인기 있는 곳 5개 중 아무거나) — 손해·순서·빠짐 점검, 하나씩 얹는 방식과 비교', () {
    final loaded = sim.loadAll(dir);
    final rnd = Random(11);
    var merges = 0, requestsTotal = 0, maxRequests = 0, maxCombos = 0, violated = 0, shuffleDiffer = 0;
    var naiveDiffer = 0, ties = 0, changedGroups = 0, appliedTotal = 0, peopleApplied = 0, people = 0;
    final reasons = <MultiOutcome, int>{};
    for (final sc in loaded) {
      final cache = <String, double>{};
      double sat(String id, List<SatisfactionStop> stops) =>
          cache.putIfAbsent('$id|${stops.map((s) => s.name).join('>')}', () => sc.sat(id, stops));
      final sats = [
        for (final c in sc.courses) {for (final id in sc.tastes.keys) id: sat(id, c)},
      ];
      final draft = sc.courses[FinalFlow.pickInitial(sats, honoreeId: sc.honoree)];
      final popular = popularPlaces(sc, draft, sat);
      String names(List<SatisfactionStop> c) => c.map((s) => s.name).join(' → ');
      MultiMergeResult merge(List<MultiRequest> rs) => multiMerge(
            draft: draft,
            requests: rs,
            tastes: sc.tastes,
            honoreeId: sc.honoree,
            sat: sat,
            walkable: (c, changed) => walkableAround(sc, c, changed),
            walkCost: sc.totalWalk,
          );
      for (var run = 0; run < 200; run++) {
        final requests = stressRequests(sc, draft, popular, rnd);
        final m = merge(requests);
        final again = merge(List.of(requests)..shuffle(rnd));
        merges++;
        people += sc.size;
        requestsTotal += requests.length;
        maxRequests = max(maxRequests, requests.length);
        maxCombos = max(maxCombos, m.combos);
        if (m.tieRounds > 0) ties++;
        if (names(m.stops) != names(draft)) changedGroups++;
        if (names(m.stops) != names(again.stops) || requests.any((r) => m.outcomes[r] != again.outcomes[r])) {
          shuffleDiffer++;
        }
        final bad = violations(sc, draft, m, requests, sat, strict: false);
        if (bad.isNotEmpty && violated++ < 5) printOnFailure('${sc.id} 손해: ${bad.join(', ')}');
        final applied = [
          for (final r in requests)
            if (m.outcomes[r] == MultiOutcome.applied) r,
        ];
        appliedTotal += applied.length;
        peopleApplied += applied.map((r) => r.memberId).toSet().length;
        for (final r in requests) {
          reasons.update(m.outcomes[r]!, (n) => n + 1, ifAbsent: () => 1);
        }
        if (names(naiveMerge(sc, draft, requests)) != names(naiveMerge(sc, draft, List.of(requests)..shuffle(rnd)))) {
          naiveDiffer++;
        }
      }
    }
    expect(violated, 0, reason: '손해 규칙 어김');
    expect(shuffleDiffer, 0, reason: '순서를 섞었더니 결과가 달라짐');
    expect(reasons[MultiOutcome.missed] ?? 0, 0, reason: '넣어도 되는데 빠진 요청');
    String pct(int a, int b) => b == 0 ? '-' : '${(a * 100 / b).round()}%';
    final reasonText = (reasons.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .map((e) => '${e.key.label} ${pct(e.value, requestsTotal)}')
        .join(' · ');
    // ignore: avoid_print
    print('\n[일부러 어렵게] 합치기 $merges번 · 한 번에 요청 평균 ${(requestsTotal / merges).toStringAsFixed(1)}개(최대 $maxRequests개)'
        ' · 조합 최대 $maxCombos개\n'
        '  손해 규칙 어김 $violated번 · 순서 섞어서 달라짐 $shuffleDiffer번 · 동점 처리 $ties번'
        ' · 코스가 바뀐 모임 ${pct(changedGroups, merges)}\n'
        '  요청 반영 ${pct(appliedTotal, requestsTotal)} · 요청이 하나라도 반영된 사람 ${pct(peopleApplied, people)}\n'
        '  (비교) 하나씩 얹는 방식은 순서만 바꿔도 결과가 달라짐 ${pct(naiveDiffer, merges)}\n'
        '  결과: $reasonText');
  }, skip: skip);

  test('계산 시간: 일부러 어렵게 요청한 경우, 캐시 없이', () {
    final loaded = sim.loadAll(dir);
    final rnd = Random(7);
    var maxCombos = 0, maxRequests = 0;
    final times = <double>[];
    for (final sc in loaded) {
      final sats = [for (final c in sc.courses) sc.sats(c)];
      final draft = sc.courses[FinalFlow.pickInitial(sats, honoreeId: sc.honoree)];
      final popular = popularPlaces(sc, draft, sc.sat);
      for (var run = 0; run < 30; run++) {
        final requests = stressRequests(sc, draft, popular, rnd);
        final sw = Stopwatch()..start();
        final m = multiMerge(
          draft: draft,
          requests: requests,
          tastes: sc.tastes,
          honoreeId: sc.honoree,
          sat: sc.sat,
          walkable: (c, changed) => walkableAround(sc, c, changed),
          walkCost: sc.totalWalk,
        );
        sw.stop();
        times.add(sw.elapsedMicroseconds / 1000);
        maxCombos = max(maxCombos, m.combos);
        maxRequests = max(maxRequests, requests.length);
      }
    }
    times.sort();
    // ignore: avoid_print
    print('\n[계산 시간, 캐시 없이] 합치기 ${times.length}번 · 한 번에 요청 최대 $maxRequests개 · 조합 최대 $maxCombos개'
        ' · 걸린 시간 중앙 ${times[times.length ~/ 2].toStringAsFixed(1)}ms · 느린 1% ${times[(times.length * 0.99).floor()].toStringAsFixed(1)}ms'
        ' · 최대 ${times.last.toStringAsFixed(1)}ms (첫 실행 준비 시간 포함)');
  }, skip: skip);
}
