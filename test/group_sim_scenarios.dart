// 모임 시뮬레이션 재료 읽기 (예전 test/group_final_flow_simulation_test.dart에서 옮김, 2026-12-07).
// 실제 추천 엔진이 만든 코스(build/group_sim_results/<SIM_LABEL>)와 페르소나 설문(tool/group_sim/scenarios.json)을 시나리오로 읽는다.
// 테스트 파일이 아니라 다른 시뮬레이션 테스트가 가져다 쓴다 (test/group_multi_request_sim_test.dart).
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:course_app/models/group.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_recommend_service.dart';


const label = String.fromEnvironment('SIM_LABEL', defaultValue: 'final');
const minGain = 0.05; // 이보다 덜 좋아지면 바꾸자고 하지 않는다

/// 코스를 보고 반응하는 사람의 성향 (group_flow_simulation_test.dart의 투표 성향과 같은 비율·늦는 정도)
class Persona {
  const Persona(this.kind, {required this.threshold, required this.likeP, required this.neverP, required this.meanDelay});

  final String kind;

  /// 이 만족도 이상이면 괜찮다고 본다 (아래면 바꿀 곳을 찾는다)
  final double threshold;

  /// 괜찮을 때 [이대로 좋아요]까지 누를 확률 (아니면 보기만 한다)
  final double likeP;

  /// 마감까지 끝내 열어 보지 않을 확률
  final double neverP;

  /// 열어 보기까지 평균 몇 분
  final double meanDelay;
}

const personas = [
  (Persona('무난', threshold: 0.45, likeP: 0.8, neverP: 0.05, meanDelay: 20), 25),
  (Persona('보통', threshold: 0.55, likeP: 0.6, neverP: 0.08, meanDelay: 40), 30),
  (Persona('하나만', threshold: 0.55, likeP: 0.5, neverP: 0.08, meanDelay: 30), 20),
  (Persona('까다로움', threshold: 0.7, likeP: 0.4, neverP: 0.05, meanDelay: 25), 15),
  (Persona('늦음', threshold: 0.5, likeP: 0.3, neverP: 0.35, meanDelay: 180), 10),
];

Persona drawPersona(Random rnd) {
  var r = rnd.nextInt(100);
  for (final (p, w) in personas) {
    if (r < w) return p;
    r -= w;
  }
  return personas[1].$1;
}

/// 약속까지 남은 시간 (급한 모임 20%, 하루 40%, 사흘 40%)


List<String> strings(Object? v) => [for (final e in (v as List<dynamic>? ?? const [])) e.toString()];

/// 직선거리 × 1.3, 시속 4km (앱의 WalkInfo 어림값과 같은 기준)
double walkMinutes((double, double) a, (double, double) b) {
  const r = 6371000.0;
  double rad(double d) => d * pi / 180;
  final dLat = rad(b.$2 - a.$2);
  final dLon = rad(b.$1 - a.$1);
  final h = sin(dLat / 2) * sin(dLat / 2) + cos(rad(a.$2)) * cos(rad(b.$2)) * sin(dLon / 2) * sin(dLon / 2);
  final meters = 2 * r * asin(min(1, sqrt(h)));
  return meters * 1.3 / (4000 / 60);
}

class Scenario {
  Scenario(this.id, this.desc, this.honoree, this.tastes, this.courses, this.criteria, this.engineSats, this.pools, this.xy, this.meet,
      this.walkLimit);

  final String id;
  final String desc;
  final String? honoree;
  final Map<String, MemberTaste> tastes;
  final List<List<SatisfactionStop>> courses;
  final List<String> criteria;

  /// 엔진이 후보를 만들 때 계산한 만족도 (다시 계산한 값과 비교용)
  final List<Map<String, double>> engineSats;
  final Map<String, List<SatisfactionStop>> pools;
  final Map<String, (double, double)> xy;
  final (double, double) meet;
  final int walkLimit;

  int get size => tastes.length;

  double sat(String id, List<SatisfactionStop> stops) =>
      GroupRecommendService.memberSatisfaction(tastes[id]!, stops, walkMinutes: totalWalk(stops).round());

  Map<String, double> sats(List<SatisfactionStop> stops) => {for (final id in tastes.keys) id: sat(id, stops)};

  double totalWalk(List<SatisfactionStop> stops) {
    var total = 0.0;
    for (var i = 1; i < stops.length; i++) {
      final a = xy[stops[i - 1].name];
      final b = xy[stops[i].name];
      if (a != null && b != null) total += walkMinutes(a, b);
    }
    return total;
  }

  /// 걸어서 이어지는지: 장소 사이 걷는 시간 기준, 1번 장소는 만나는 곳에서 13분 안
  bool walkable(List<SatisfactionStop> stops) {
    final first = xy[stops.first.name];
    if (first != null && walkMinutes(meet, first) > 13) return false;
    for (var i = 1; i < stops.length; i++) {
      final a = xy[stops[i - 1].name];
      final b = xy[stops[i].name];
      if (a != null && b != null && walkMinutes(a, b) > walkLimit) return false;
    }
    return true;
  }
}

/// 실제 엔진 결과 + 페르소나 설문 → 시나리오
Scenario? loadScenario(Map<String, dynamic> s, File result) {
  final out = jsonDecode(result.readAsStringSync()) as Map<String, dynamic>;
  if (out['candidates'] == null) return null;
  final xy = <String, (double, double)>{};
  // 대체 가게 검색에 같은 가게가 나왔으면 그 전체 업종을 쓴다
  final fullCategory = <String, String>{
    for (final list in ((out['pools'] ?? const {}) as Map<String, dynamic>).values)
      for (final p in (list as List<dynamic>).cast<Map<String, dynamic>>()) p['name'] as String: p['category'] as String,
  };
  SatisfactionStop fromStop(GroupStop st) {
    if (st.x != null && st.y != null) xy[st.name] = (st.x!, st.y!);
    final kind = st.info.split(' · ').first;
    return (
      slot: CourseApiService.slotOf(st.category),
      // 저장된 코스에는 업종의 마지막 단계만 있어서, 없으면 식당은 찾을 때 쓴 음식 종류를 앞에 붙인다
      category: fullCategory[st.name] ?? [if (st.foodType != null) st.foodType!, kind].join(' > '),
      name: st.name,
      price: GroupRecommendService.priceRankOf(st.verified),
      busy: GroupRecommendService.busyOf(st.verified),
      // 자리 조건 근거도 이 줄에서 읽는다 (2026-12-03)
      verified: st.verified,
    );
  }

  final candidates = [
    for (final c in (out['candidates'] as List<dynamic>)) GroupCandidate.fromMap((c as Map).cast<String, dynamic>()),
  ];
  final pools = <String, List<SatisfactionStop>>{};
  ((out['pools'] ?? const {}) as Map<String, dynamic>).forEach((slot, list) {
    pools[slot] = [
      for (final p in (list as List<dynamic>).cast<Map<String, dynamic>>())
        () {
          xy[p['name'] as String] = ((p['x'] as num).toDouble(), (p['y'] as num).toDouble());
          return (
            slot: slot,
            category: p['category'] as String,
            name: p['name'] as String,
            price: null,
            busy: false,
            verified: (p['verified'] ?? '') as String,
          );
        }(),
    ];
  });

  MemberTaste tasteOf(Map<String, dynamic> m) {
    final p = m['prefs'] as Map<String, dynamic>;
    final note = (m['note'] ?? '') as String;
    return MemberTaste(
      foods: strings(p['foods']),
      // 2026-12-03 분위기(moods)는 없앴다. 시나리오의 moods는 읽지 않고, 칸별 자리 조건은 'conditions' (tool/group_sim/group_sim_main.dart와 같게)
      conditions: strings(p['conditions']),
      activities: strings(p['activities']),
      avoid: strings(p['avoid']),
      dietary: strings(p['dietary']),
      // 메모의 "○○는 싫어요"·"○○는 별로" (엔진은 AI가 읽는다)
      dislikes: [if (note.contains('회는')) '회', if (note.contains('고기는')) '고기'],
    );
  }

  final loc = s['location'] as Map<String, dynamic>;
  return Scenario(
    s['id'] as String,
    s['desc'] as String,
    s['honoree'] as String?,
    {for (final m in (s['members'] as List<dynamic>).cast<Map<String, dynamic>>()) m['id'] as String: tasteOf(m)},
    [for (final c in candidates) [for (final st in c.stops) fromStop(st)]],
    [for (final c in candidates) c.criterion],
    [for (final c in candidates) c.satisfaction],
    pools,
    xy,
    ((loc['x'] as num).toDouble(), (loc['y'] as num).toDouble()),
    (out['walkLimit'] as num?)?.toInt() ?? ((s['walk'] as num?)?.toInt() ?? 20),
  );
}

/// 한 사람의 [이 칸 바꾸기]: 내 몫이 없는 칸부터 두 칸까지 본다. 앱이 먼저 보여 주는 후보 3곳(모두에게 좋은 순)에서

List<Scenario> loadAll(Directory dir) {
  final scenarios = (jsonDecode(File('tool/group_sim/scenarios.json').readAsStringSync()) as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final loaded = <Scenario>[];
  for (final s in scenarios) {
    final f = File('${dir.path}/${s['id']}.json');
    if (!f.existsSync()) continue;
    final sc = loadScenario(s, f);
    if (sc != null && sc.courses.isNotEmpty) loaded.add(sc);
  }
  return loaded;
}
