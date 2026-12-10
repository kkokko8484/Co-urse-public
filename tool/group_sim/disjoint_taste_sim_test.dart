// 취향이 하나도 안 겹치는 3명 모임: 지금 방식 vs '칸 나눠 갖기' vs '모르는 식당 0.3' (2026-12-08)
// 실행: flutter test tool/group_sim/disjoint_taste_sim_test.dart --dart-define=POOLS=<pools.json 경로> --dart-define=OUT=<결과 json 경로>
// pools.json: 동네마다 카카오에서 받은 식사·카페·활동 후보 (scratchpad fetch.py). 엔진의 진짜 계산 함수
// (GroupConsensus.rankCourses·satisfactionOf·fairKey, GroupRecommendService.matchedFood·activityFit)를 그대로 쓴다.
// Google·블로그 확인은 하지 않으니 칸 안 순위는 카카오 정확도 순서, 자리 조건은 '모름'이다.
import 'dart:convert';
import 'dart:io';

import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _pools = String.fromEnvironment('POOLS');
const _out = String.fromEnvironment('OUT');

/// (이름, 음식, 활동). 세 사람은 음식도 활동도 하나도 겹치지 않는다.
const _groups = <String, List<(String, String, String)>>{
  'G1': [('A', '한식', '전시·미술관'), ('B', '일식', '방탈출'), ('C', '양식', '도자기')],
  'G2': [('A', '중식', '보드게임'), ('B', '분식', '소품샵'), ('C', '아시아', '셀프사진관')],
  'G3': [('A', '한식', '노래방'), ('B', '양식', '전시·미술관'), ('C', '일식', '서점')],
  'G4': [('A', '분식', '방탈출'), ('B', '중식', '갤러리'), ('C', '샐러드', '소품샵')],
};

/// 칸마다 후보 수 (엔진 groupSlotPool의 checks=8과 같게)
const _perSlot = 8;

void main() {
  test('취향이 안 겹치는 3명 모임', () {
    final data = jsonDecode(File(_pools).readAsStringSync()) as Map<String, dynamic>;
    final rows = <Map<String, dynamic>>[];

    for (final areaEntry in data.entries) {
      final area = areaEntry.value as Map<String, dynamic>;
      final meeting = ((area['x'] as num).toDouble(), (area['y'] as num).toDouble());
      final pools = area['pools'] as Map<String, dynamic>;

      for (final g in _groups.entries) {
        final people = g.value;
        final tastes = {for (final (id, food, act) in people) id: MemberTaste(foods: [food], activities: [act])};

        // 엔진처럼: 사람마다 고른 음식·활동 검색 결과에서 앞의 것부터 하나씩 번갈아, 식사는 '맛집' 결과도 섞어 8곳
        List<GroupPoolPlace> pick(String slot, List<String> tags) {
          final raw = (pools[slot] as List).cast<Map<String, dynamic>>();
          final byTag = {for (final t in tags) t: raw.where((p) => p['q'] == t).toList()..sort((a, b) => (a['rank'] as int).compareTo(b['rank'] as int))};
          final out = <Map<String, dynamic>>[];
          for (var i = 0; out.length < _perSlot && i < 15; i++) {
            for (final t in tags) {
              final list = byTag[t]!;
              if (i < list.length && out.length < _perSlot && !out.any((o) => o['id'] == list[i]['id'])) out.add(list[i]);
            }
          }
          return [
            for (var i = 0; i < out.length; i++)
              GroupPoolPlace(
                slot: slot,
                placeId: out[i]['id'] as String,
                name: out[i]['name'] as String,
                categoryName: out[i]['cat'] as String,
                x: (out[i]['x'] as num).toDouble(),
                y: (out[i]['y'] as num).toDouble(),
                rank: i,
              ),
          ];
        }

        final options = {
          '식사': pick('식사', ['맛집', for (final p in people) p.$2]),
          '카페': pick('카페', ['카페']),
          '활동': pick('활동', [for (final p in people) p.$3]),
        };
        // 15분 걷기 기준 (hop 750m), 만나는 곳 → 1번 1km
        final TravelRule rule = (hopMeters: 750, firstMeters: 1000, meeting: meeting);
        final all = GroupConsensus.rankCourses(
          order: const ['식사', '카페', '활동'],
          options: options,
          tastes: tastes,
          rule: rule,
          limit: 1 << 30,
        );
        if (all.isEmpty) continue;

        for (final honoree in [null, 'A']) {
          // 지금 방식: 엔진 공평 순서 그대로 (주인공이 있으면 주인공 반영)
          List<double> key(RankedCourse c) => GroupConsensus.fairKey(c.stops, c.satisfaction, honoreeId: honoree, meeting: meeting);
          RankedCourse best(int Function(RankedCourse, RankedCourse) cmp) => (List.of(all)..sort(cmp)).first;

          final current = best((a, b) => GroupConsensus.compareKeys(key(a), key(b)));

          // '모르는 식당 0.3': 음식 종류를 모르는 식당을 0.5 대신 0.3으로 친 만족도로 같은 순서
          Map<String, double> strictOf(RankedCourse c) => {for (final id in tastes.keys) id: strictSat(tastes[id]!, c.stops)};
          List<double> strictKey(RankedCourse c) => GroupConsensus.fairKey(c.stops, strictOf(c), honoreeId: honoree, meeting: meeting);
          final strict = best((a, b) => GroupConsensus.compareKeys(strictKey(a), strictKey(b)));

          // '칸 나눠 갖기': 자기 칸(음식이나 활동이 딱 맞는 칸)이 있는 사람이 많은 코스 → 주인공이 식사를 가져가는 코스 →
          // 그다음은 지금 공평 순서
          List<double> splitKey(RankedCourse c) {
            final owners = ownersOf(tastes, c.stops);
            final mealOwner = owners.$1;
            return [
              owners.$3.toDouble(),
              honoree == null ? 0 : (mealOwner.contains(honoree) ? 1 : 0),
              ...key(c),
            ];
          }
          final split = best((a, b) => GroupConsensus.compareKeys(splitKey(a), splitKey(b)));

          for (final (name, c) in [('current', current), ('strict', strict), ('split', split)]) {
            final owners = ownersOf(tastes, c.stops);
            rows.add({
              'area': areaEntry.key,
              'group': g.key,
              'honoree': honoree,
              'policy': name,
              'course': [for (final s in c.stops) '${s.slot}:${s.name}(${s.categoryName.split(' > ').skip(1).join('>')})'],
              'sat': c.satisfaction,
              'strictSat': strictOf(c),
              'mealOwners': owners.$1.toList(),
              'actOwners': owners.$2.toList(),
              'ownersCount': owners.$3,
              'mealKnown': mealKnown(c.stops),
            });
          }
        }
      }
    }
    File(_out).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(rows));
    // ignore: avoid_print
    print('rows ${rows.length}');
  });
}

/// (식사가 딱 맞는 사람, 활동이 딱 맞는 사람, 둘 중 하나라도 자기 칸이 있는 사람 수)
(Set<String>, Set<String>, int) ownersOf(Map<String, MemberTaste> tastes, List<GroupPoolPlace> stops) {
  final meal = stops.where((s) => s.slot == '식사').firstOrNull;
  final act = stops.where((s) => s.slot == '활동').firstOrNull;
  final mealOwners = <String>{
    if (meal != null)
      for (final e in tastes.entries)
        if (GroupRecommendService.matchedFood(e.value.foods, meal.categoryName, meal.name) != null) e.key,
  };
  final actOwners = <String>{
    if (act != null)
      for (final e in tastes.entries)
        if (GroupRecommendService.activityFit(e.value.activities, act.categoryName, act.name) >= 1) e.key,
  };
  return (mealOwners, actOwners, {...mealOwners, ...actOwners}.length);
}

/// 식당이 일곱 음식 종류 중 하나로 읽히는지 (아니면 엔진은 모두에게 0.5 '모름')
bool mealKnown(List<GroupPoolPlace> stops) {
  final meal = stops.where((s) => s.slot == '식사').firstOrNull;
  if (meal == null) return false;
  return GroupRecommendService.matchedFood(const ['한식', '양식', '일식', '중식', '분식', '아시아', '샐러드'], meal.categoryName, meal.name) != null;
}

/// 엔진 만족도와 같은 식(음식 0.4·활동 0.25)인데, 음식 종류를 모르는 식당만 0.5 대신 0.3
double strictSat(MemberTaste t, List<GroupPoolPlace> stops) {
  final meal = stops.where((s) => s.slot == '식사').firstOrNull;
  final act = stops.where((s) => s.slot == '활동').firstOrNull;
  var total = 0.0, w = 0.0;
  if (meal != null) {
    final m = GroupRecommendService.matchedFood(t.foods, meal.categoryName, meal.name) != null
        ? 1.0
        : (mealKnown(stops) ? 0.2 : 0.3);
    total += 0.4 * m;
    w += 0.4;
  }
  if (act != null) {
    total += 0.25 * GroupRecommendService.activityFit(t.activities, act.categoryName, act.name);
    w += 0.25;
  }
  return w == 0 ? 0.6 : total / w;
}
