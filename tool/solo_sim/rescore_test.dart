// 혼자 코스 시험 결과 다시 채점 (요금 없음, 2026-12-08)
// solo_sim_main.dart가 저장한 코스(칸·업종·확인한 정보)를 지금 엔진 규칙으로 다시 채점해서 <label>/_rescored.json에 쓴다.
// 실행: flutter test tool/solo_sim/rescore_test.dart --dart-define=LABEL=이름
import 'dart:convert';
import 'dart:io';

import 'package:course_app/models/models.dart';
import 'package:course_app/services/chain_store.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:flutter_test/flutter_test.dart';

const _label = String.fromEnvironment('LABEL', defaultValue: 'solo');

List<String> _strings(Object? v) => [for (final e in (v as List<dynamic>? ?? const [])) e.toString()];

/// 앱이 흐름에 넣는 값과 같게 (UserPreferences.fromMap이 하는 정리 + applyPreferences)
CourseFlowData _flow(Map<String, dynamic> s) {
  final p = (s['prefs'] as Map<String, dynamic>? ?? const {});
  final data = CourseFlowData(mode: FlowMode.solo);
  data.courseSlots.addAll(_strings(s['slots']));
  data.withWhom.addAll(_strings(s['with']));
  data.applyPreferences(UserPreferences.fromMap({
    'foodTypes': _strings(p['foods']),
    'conditions': _strings(p['conditions']),
    'activities': _strings(p['activities']),
    'priorities': _strings(p['priorities']),
    'budget': p['budget'],
    'avoidFactors': _strings(p['avoid']),
    'dietaryRestrictions': _strings(p['dietary']),
    'dietaryStrict': p['strict'] == true,
  }));
  data.cafeKind = s['cafeKind'] as String?;
  return data;
}

/// 확인한 정보 줄의 1인 가격 범위 시작(만원). "1인 1~2만원" → 1, "1인 ~1만원" → 0. 없으면 null
double? _priceStart(String verified) {
  final m = RegExp(r'1인 (~)?(\d+(?:\.\d+)?)').firstMatch(verified);
  if (m == null) return null;
  return m.group(1) != null ? 0 : double.parse(m.group(2)!);
}

/// 엔진의 예산 넘음(PlaceInfoService.overBudget)과 같은 기준을 확인한 정보 줄로
bool _overBudget(String verified, String category, String? budget) {
  final max = switch (budget) { '1~2만원' => 2.0, '2~3만원' => 3.0, '3~5만원' => 5.0, _ => null };
  if (max == null) return false;
  final start = _priceStart(verified);
  if (start != null) return start >= max;
  final cap = switch (budget) { '1~2만원' => 1, '2~3만원' => 2, '3~5만원' => 3, _ => null };
  final level = GroupRecommendService.priceRankOf(verified);
  return level != null && cap != null && level > cap;
}

Map<String, dynamic> _score(CourseFlowData d, Map<String, dynamic> course, Map<String, dynamic> loc) {
  final stops = (course['stops'] as List<dynamic>).cast<Map<String, dynamic>>();
  final taste = MemberTaste(
    foods: List.of(d.foodTypes),
    conditions: d.activeConditions,
    activities: List.of(d.activities),
    avoid: List.of(d.avoidFactors),
    dietary: List.of(d.dietaryRestrictions),
    strictDietary: List.of(d.strictDietary),
  );
  final sat = [
    for (final s in stops)
      (
        slot: CourseApiService.slotOf(s['slot'] as String),
        category: s['cat'] as String,
        name: s['name'] as String,
        price: GroupRecommendService.priceRankOf(s['verified'] as String),
        busy: GroupRecommendService.busyOf(s['verified'] as String),
        verified: s['verified'] as String,
      ),
  ];
  // 장소 사이 직선거리 합 → 도보 분 (만나는 곳 → 1번은 빼고, 모임 만족도와 같은 어림)
  var meters = 0.0;
  for (var i = 1; i < stops.length; i++) {
    final a = stops[i - 1], b = stops[i];
    if (a['x'] == null || b['x'] == null) continue;
    meters += GroupConsensus.metersBetween(
        (a['x'] as num).toDouble(), (a['y'] as num).toDouble(), (b['x'] as num).toDouble(), (b['y'] as num).toDouble());
  }
  final walk = (meters / GroupConsensus.metersPerMinute).round();
  final value = GroupRecommendService.memberSatisfaction(taste, sat, walkMinutes: walk);

  final problems = <String>[];
  final names = <String>{};
  for (final s in stops) {
    final slot = CourseApiService.slotOf(s['slot'] as String);
    final cat = s['cat'] as String;
    final name = s['name'] as String;
    final verified = s['verified'] as String;
    if (!names.add(name)) problems.add('같은 곳 두 번: $name');
    if (slot == '식사' || slot == '카페' || slot == '술집') {
      if (CourseApiService.isExcludedCategory(cat, d.dietaryRestrictions)) problems.add('못 먹는 음식 업종: $name ($cat)');
      if (CourseApiService.isExcludedName(name, d.dietaryRestrictions)) problems.add('못 먹는 음식 이름: $name');
      final strict = CourseApiService.dietaryAllergyConflict(cat, d.strictDietary);
      if (strict != null) problems.add('알레르기 재료 업종: $name ($cat, $strict)');
    }
    if (CourseApiService.hitsAvoidWords(cat, d.avoidFactors)) problems.add('피할 것 업종: $name ($cat)');
    if (d.avoidFactors.contains('술자리') && slot == '술집') problems.add('술자리 피함인데 술집: $name');
    if (GroupRecommendService.busyOf(verified) && CourseApiService.avoidsBusy(d.avoidFactors, slot)) {
      problems.add('웨이팅 피함인데 웨이팅 후기 많음: $name');
    }
    if (slot != '활동' && _overBudget(verified, cat, d.budget)) problems.add('예산(${d.budget}) 넘음: $name · $verified');
    if (verified.contains(CourseApiService.overBudgetLabel)) problems.add('예산 넘는 곳 다시 넣음: $name');
    if (slot == '카페' && d.cafeKind != null) {
      final chain = ChainStore.isChain(name, cat);
      if (d.cafeKind == '동네' && chain) problems.add('동네 카페인데 체인: $name');
      if (d.cafeKind == '프랜차이즈' && !chain) problems.add('프랜차이즈인데 개인 카페: $name');
    }
    // 고른 자리 조건이 '없다'는 후기
    for (final c in d.activeConditions) {
      if (PlaceConditions.slotOf(c) != slot) continue;
      final label = PlaceConditions.labelOf(c);
      if (PlaceConditions.verdictsIn(verified)[label] == ConditionVerdict.no) problems.add('$label 없다는 후기: $name');
    }
    if (s['x'] == null) problems.add('좌표 없음: $name');
  }
  for (final w in d.courseSlots) {
    if (!stops.any((s) => CourseApiService.slotOf(s['slot'] as String) == w)) problems.add('고른 칸 빠짐: $w');
  }
  return {
    'satisfaction': value,
    'label': GroupRecommendService.fitLabel(value),
    'fit': GroupRecommendService.fitDetail(taste, sat),
    'problems': problems,
    'walk': walk,
  };
}

void main() {
  test('혼자 코스 시험 결과 다시 채점 ($_label)', () {
    final root = Directory('build/solo_sim_results/$_label');
    final scenarios = {
      for (final s in (jsonDecode(File('tool/solo_sim/solo_scenarios.json').readAsStringSync()) as List<dynamic>)
          .cast<Map<String, dynamic>>())
        s['id'] as String: s,
    };
    final out = <String, dynamic>{};
    for (final f in root.listSync().whereType<File>().where((f) => RegExp(r'S\d+\.json$').hasMatch(f.path))) {
      final r = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final s = scenarios[r['id']]!;
      final d = _flow(s);
      final loc = s['location'] as Map<String, dynamic>;
      final entry = <String, dynamic>{'foods': d.foodTypes, 'conditions': d.activeConditions};
      if (r['course'] is Map) entry['course'] = _score(d, r['course'] as Map<String, dynamic>, loc);
      if (r['again'] is Map) entry['again'] = _score(d, r['again'] as Map<String, dynamic>, loc);
      if (r['swap'] is Map && (r['swap'] as Map)['eval'] is Map) {
        entry['swap'] = _score(d, (r['swap'] as Map)['eval'] as Map<String, dynamic>, loc);
      }
      out[r['id'] as String] = entry;
    }
    File('${root.path}/_rescored.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
    // ignore: avoid_print
    print('다시 채점 ${out.length}개 → ${root.path}/_rescored.json');
  });
}
