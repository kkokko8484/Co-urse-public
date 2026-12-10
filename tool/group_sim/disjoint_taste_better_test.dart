// 취향이 안 겹치는 3명 모임: '남는 사람 챙기기' 방안 시험 (2026-12-08)
// 실행: flutter test tool/group_sim/disjoint_taste_better_test.dart --dart-define-from-file=dart_defines.json
//        --dart-define=POOLS=<pools.json> --dart-define=OUT=<결과 json>
// 카페 후보는 카카오에서 새로 받고, 자리 조건(넓은 자리·콘센트·카공)은 앱과 같은 블로그 후기 판정(PlaceConditionService,
// AI 읽기는 빼고 정해 둔 표현만)으로, 디저트는 업종으로 확인한다. 식사·활동 후보는 disjoint_taste_sim_test와 같은 pools.json.
//
// 세 방식:
//  now    지금: 카페 후보 = '카페' + 합친 자리 조건 하나(주인공→방장→응답 순 첫 사람 것)의 검색어, 공평 순서 그대로
//  pool   카페 후보만 넓힘: 사람마다 고른 카페 조건의 검색어를 하나씩 (음식·활동처럼)
//  mine   pool + 가장 덜 맞는 사람이 지난 모임에서도 가장 덜 맞았으면 뒤로 (바로 앞 한 번만 봄)
//  fair   pool + 지금까지 가장 덜 맞은 횟수가 적은 사람이 남는 코스를 앞으로 (누적해서 돌아가며)
// 모임마다 동네 8곳을 차례로 8번 만난다고 보고, 누가 몇 번 '가장 덜 맞는 사람'이 됐는지 센다.
@Tags(['network'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:flutter_test/flutter_test.dart';

const _pools = String.fromEnvironment('POOLS');
const _out = String.fromEnvironment('OUT');

/// (이름, 음식, 활동, 카페 자리 조건). 음식·활동·카페 조건 모두 서로 안 겹친다.
const _groups = <String, List<(String, String, String, String)>>{
  'G1': [('A', '한식', '전시·미술관', '넓은 자리'), ('B', '일식', '방탈출', '콘센트·카공'), ('C', '양식', '도자기', '디저트 맛집')],
  'G2': [('A', '중식', '보드게임', '디저트 맛집'), ('B', '분식', '소품샵', '넓은 자리'), ('C', '아시아', '셀프사진관', '콘센트·카공')],
  'G3': [('A', '한식', '노래방', '콘센트·카공'), ('B', '양식', '전시·미술관', '디저트 맛집'), ('C', '일식', '서점', '넓은 자리')],
  'G4': [('A', '분식', '방탈출', '넓은 자리'), ('B', '중식', '갤러리', '디저트 맛집'), ('C', '샐러드', '소품샵', '콘센트·카공')],
};

const _perSlot = 8;
const _cafeLabels = ['넓은 자리', '콘센트·카공', '디저트 맛집'];

void main() {
  test('남는 사람 챙기기', () async {
    final data = jsonDecode(File(_pools).readAsStringSync()) as Map<String, dynamic>;
    final kakao = KakaoLocalService();
    // AI 읽기는 빼고 정해 둔 표현으로만 (Gemini를 부르지 않는다)
    final conditions = PlaceConditionService(ai: (_, __, ___) async => <String, dynamic>{});

    // 동네마다 카페 후보: 검색어별 결과 + 가게마다 후기 판정 (확인한 정보 줄)
    final cafeByArea = <String, Map<String, List<GroupPoolPlace>>>{};
    for (final e in data.entries) {
      final area = e.value as Map<String, dynamic>;
      final x = (area['x'] as num).toDouble(), y = (area['y'] as num).toDouble();
      final byQuery = <String, List<KakaoPlace>>{};
      for (final q in ['카페', '대형카페', '디저트카페', '베이커리']) {
        byQuery[q] = await kakao.searchKeyword(q, x: x, y: y, radius: 1000);
      }
      final unique = <String, KakaoPlace>{for (final list in byQuery.values) for (final p in list) p.id: p};
      final places = unique.values.toList();
      final evidence = await conditions.checkPlaces(places, _cafeLabels);
      final verified = {
        for (var i = 0; i < places.length; i++)
          places[i].id: evidence[i].map(PlaceConditions.evidenceText).where((t) => t.isNotEmpty).join(' · '),
      };
      cafeByArea[e.key] = {
        for (final q in byQuery.entries)
          q.key: [
            for (var i = 0; i < q.value.length; i++)
              GroupPoolPlace(
                slot: '카페',
                placeId: q.value[i].id,
                name: q.value[i].name,
                categoryName: q.value[i].categoryName,
                x: q.value[i].x,
                y: q.value[i].y,
                rank: i,
                verified: verified[q.value[i].id] ?? '',
              ),
          ],
      };
      // ignore: avoid_print
      print('${e.key}: 카페 ${places.length}곳, 후기 근거 ${verified.values.where((v) => v.isNotEmpty).length}곳');
    }

    final rows = <Map<String, dynamic>>[];
    for (final g in _groups.entries) {
      final people = g.value;
      final tastes = {
        for (final (id, food, act, cond) in people)
          id: MemberTaste(foods: [food], activities: [act], conditions: [PlaceConditions.key('카페', cond)]),
      };
      for (final honoree in [null, 'A']) {
        String? lastWorst; // mine: 지난 모임에서 가장 덜 맞았던 사람
        final worstCount = <String, int>{}; // fair: 지금까지 가장 덜 맞았던 횟수
        for (final areaEntry in data.entries) {
          final area = areaEntry.value as Map<String, dynamic>;
          final meeting = ((area['x'] as num).toDouble(), (area['y'] as num).toDouble());
          final pools = area['pools'] as Map<String, dynamic>;
          final cafes = cafeByArea[areaEntry.key]!;

          List<GroupPoolPlace> mixPlaces(Map<String, List<GroupPoolPlace>> byTag, List<String> tags) {
            final out = <GroupPoolPlace>[];
            for (var i = 0; out.length < _perSlot && i < 15; i++) {
              for (final t in tags) {
                final list = byTag[t] ?? const [];
                if (i < list.length && out.length < _perSlot && !out.any((o) => o.placeId == list[i].placeId)) out.add(list[i]);
              }
            }
            return [
              for (var i = 0; i < out.length; i++)
                GroupPoolPlace(slot: out[i].slot, placeId: out[i].placeId, name: out[i].name, categoryName: out[i].categoryName,
                    x: out[i].x, y: out[i].y, rank: i, verified: out[i].verified),
            ];
          }

          Map<String, List<GroupPoolPlace>> rawBy(String slot) {
            final raw = (pools[slot] as List).cast<Map<String, dynamic>>();
            final out = <String, List<GroupPoolPlace>>{};
            for (final p in raw) {
              (out[p['q'] as String] ??= []).add(GroupPoolPlace(
                slot: slot,
                placeId: p['id'] as String,
                name: p['name'] as String,
                categoryName: p['cat'] as String,
                x: (p['x'] as num).toDouble(),
                y: (p['y'] as num).toDouble(),
                rank: p['rank'] as int,
              ));
            }
            for (final l in out.values) {
              l.sort((a, b) => a.rank.compareTo(b.rank));
            }
            return out;
          }

          final meal = mixPlaces(rawBy('식사'), ['맛집', for (final p in people) p.$2]);
          final act = mixPlaces(rawBy('활동'), [for (final p in people) p.$3]);
          List<String> extra(String cond) => cond == '콘센트·카공' ? const [] : PlaceConditions.extraQueries('카페', cond);
          // 지금: 합친 카페 조건은 하나 (모두 1표면 주인공 → 응답 순 첫 사람)
          final first = honoree == null ? people.first : people.firstWhere((p) => p.$1 == honoree);
          final cafeNow = mixPlaces(cafes, ['카페', ...extra(first.$4)]);
          final cafeWide = mixPlaces(cafes, ['카페', for (final p in people) ...extra(p.$4)]);

          const TravelRule base = (hopMeters: 750, firstMeters: 1000, meeting: null);
          final TravelRule rule = (hopMeters: base.hopMeters, firstMeters: base.firstMeters, meeting: meeting);
          List<RankedCourse> all(List<GroupPoolPlace> cafe) => GroupConsensus.rankCourses(
                order: const ['식사', '카페', '활동'],
                options: {'식사': meal, '카페': cafe, '활동': act},
                tastes: tastes,
                rule: rule,
                limit: 1 << 30,
              );
          List<double> key(RankedCourse c) => GroupConsensus.fairKey(c.stops, c.satisfaction, honoreeId: honoree, meeting: meeting);
          String worstOf(RankedCourse c) =>
              (c.satisfaction.entries.toList()..sort((a, b) => a.value != b.value ? a.value.compareTo(b.value) : a.key.compareTo(b.key))).first.key;

          final nowAll = all(cafeNow), wideAll = all(cafeWide);
          if (nowAll.isEmpty || wideAll.isEmpty) continue;
          RankedCourse best(List<RankedCourse> list, List<double> Function(RankedCourse) k) =>
              (List.of(list)..sort((a, b) => GroupConsensus.compareKeys(k(a), k(b)))).first;

          final now = best(nowAll, key);
          final pool = best(wideAll, key);
          // 내 방안: 공평 순서 1~4(0.5 미만 인원·주인공·최저·평균)가 같으면, 지난번에도 가장 덜 맞았던 사람이 또 가장 덜 맞는 코스를 뒤로
          final last = lastWorst;
          List<double> mineKey(RankedCourse c) {
            final k = key(c);
            return [...k.take(4), last != null && worstOf(c) == last ? -1 : 0, ...k.skip(4)];
          }
          final mine = best(wideAll, mineKey);
          lastWorst = worstOf(mine);
          // 누적 방식: 공평 순서 1~4가 같으면, 지금까지 가장 덜 맞은 횟수가 적은 사람이 남는 코스를 앞으로
          List<double> fairKey(RankedCourse c) {
            final k = key(c);
            return [...k.take(4), -(worstCount[worstOf(c)] ?? 0).toDouble(), ...k.skip(4)];
          }
          final fair = best(wideAll, fairKey);
          worstCount[worstOf(fair)] = (worstCount[worstOf(fair)] ?? 0) + 1;

          for (final (name, c) in [('now', now), ('pool', pool), ('mine', mine), ('fair', fair)]) {
            final stops = [for (final s in c.stops) GroupConsensus.stopOf(s)];
            final own = <String, List<String>>{
              for (final e in tastes.entries)
                e.key: [
                  for (final s in c.stops)
                    if ((s.slot == '식사' && GroupRecommendService.matchedFood(e.value.foods, s.categoryName, s.name) != null) ||
                        (s.slot == '활동' && GroupRecommendService.activityFit(e.value.activities, s.categoryName, s.name) >= 1) ||
                        (s.slot == '카페' && GroupRecommendService.matchedConditions(e.value, GroupConsensus.stopOf(s)).isNotEmpty))
                      s.slot,
                ],
            };
            rows.add({
              'group': g.key,
              'area': areaEntry.key,
              'honoree': honoree,
              'policy': name,
              'course': [for (final s in c.stops) '${s.slot}:${s.name}${s.verified.isEmpty ? '' : ' [${s.verified}]'}'],
              'sat': c.satisfaction,
              'own': own,
              'worst': worstOf(c),
              'stops': stops.length,
            });
          }
        }
      }
    }
    File(_out).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(rows));
    // ignore: avoid_print
    print('rows ${rows.length}');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
