// 모임 'AI에게 수정 요청하기 → 마감에 한 번에 합치기' 계산 (lib/services/group_request_merge.dart, 2026-12-07)
import 'dart:math';

import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_request_merge.dart';
import 'package:flutter_test/flutter_test.dart';

const _rule = (hopMeters: 1500, firstMeters: 1500, meeting: (127.0, 37.5));

const _foods = ['한식', '일식', '중식', '양식', '분식'];
const _activities = ['방탈출', '보드게임', '전시', '볼링'];

GroupPoolPlace _meal(String id, String food, {double dx = 0, int rank = 0}) => GroupPoolPlace(
      slot: '식사',
      placeId: id,
      name: '$food집$id',
      categoryName: '음식점 > $food',
      x: 127.0 + dx,
      y: 37.5,
      rank: rank,
    );

GroupPoolPlace _cafe(String id, {double dx = 0.002}) =>
    GroupPoolPlace(slot: '카페', placeId: id, name: '카페$id', categoryName: '음식점 > 카페', x: 127.0 + dx, y: 37.5);

GroupPoolPlace _act(String id, String kind, {double dx = 0.004}) =>
    GroupPoolPlace(slot: '활동', placeId: id, name: '$kind$id', categoryName: '가정,생활 > 여가시설 > $kind', x: 127.0 + dx, y: 37.5);

MergeRequest _r(String id, String user, String slot, List<GroupPoolPlace> pool, {int priority = 1}) =>
    (id: id, userId: user, slot: slot, priority: priority, pool: pool);

/// 합치기 코드와 따로 쓴 손해 검사: 고른 코스에서 누구도 손해 보지 않았는지
String? _harm(
  List<GroupPoolPlace> draft,
  List<GroupPoolPlace> course,
  Map<String, MemberTaste> tastes,
  List<MergeRequest> requests,
  Map<String, String> outcomes,
  String? honoree,
) {
  final before = GroupConsensus.satisfactionOf(draft, tastes);
  final wanted = <String, Set<String>>{};
  for (final r in requests) {
    if (outcomes[r.id] == GroupOpinionResult.applied) (wanted[r.userId] ??= {}).add(r.slot);
  }
  final stops = [for (final p in course) GroupConsensus.stopOf(p)];
  final walk = GroupConsensus.walkMinutesOf(course);
  final lowest = before.values.reduce(min);
  var sumBefore = 0.0, sumAfter = 0.0, w = 0.0;
  for (final e in tastes.entries) {
    final was = before[e.key]!;
    final raw = GroupRecommendService.memberSatisfaction(e.value, stops, walkMinutes: walk, wanted: wanted[e.key] ?? {});
    // 요청한 사람은 자기 요청으로 손해 보지 않는다 (2026-12-08, 합치기 규칙 3번)
    final now = wanted.containsKey(e.key) && raw < was ? was : raw;
    final weight = e.key == honoree ? 2.0 : 1.0;
    sumBefore += weight * was;
    sumAfter += weight * now;
    w += weight;
    final guarded = e.key == honoree || was < 0.5 - 1e-9 || (was - lowest).abs() < 1e-9;
    if (guarded && now < was - 1e-9) return '${e.key} 보호 대상인데 $was → $now';
    if (was >= 0.5 - 1e-9 && now < 0.5 - 1e-9) return '${e.key} 0.5 아래로 $was → $now';
  }
  final changed = [for (var i = 0; i < draft.length; i++) if (!GroupConsensus.samePlace(draft[i], course[i])) i];
  if (changed.isNotEmpty && sumAfter / w < sumBefore / w - 1e-9) return '평균이 내려감';
  return null;
}

void main() {
  final draft = [_meal('m0', '한식'), _cafe('c0'), _act('a0', '방탈출')];

  test('혼자 요청: 아무도 손해 보지 않으면 반영, 요청한 사람에게는 그 칸이 맞는 곳으로 센다', () {
    // a는 양식을 좋아하지 않지만 파스타를 요청했다 (내 요청은 나에게 손해가 아니다)
    final tastes = {
      'a': const MemberTaste(foods: ['한식']),
      'b': const MemberTaste(activities: ['방탈출']),
    };
    final out = GroupRequestMerge.merge(
      draft: draft,
      requests: [_r('r1', 'a', '식사', [_meal('m1', '양식')])],
      tastes: tastes,
      rule: _rule,
    );
    expect(out.outcomes['r1'], GroupOpinionResult.applied);
    expect(out.course[0].placeId, 'm1');
  });

  test('바꾸면 다른 친구가 0.5 아래로 떨어지면 그대로 (harmsAlone)', () {
    final tastes = {
      'a': const MemberTaste(foods: ['일식']),
      'b': const MemberTaste(foods: ['한식']),
    };
    final out = GroupRequestMerge.merge(
      draft: draft,
      requests: [_r('r1', 'a', '식사', [_meal('m1', '양식')])],
      tastes: tastes,
      rule: _rule,
    );
    expect(out.outcomes['r1'], GroupOpinionResult.harmsAlone);
    expect(out.course[0].placeId, 'm0');
  });

  test('주인공은 조금도 내려가지 않는다', () {
    final tastes = {
      'a': const MemberTaste(),
      'h': const MemberTaste(activities: ['방탈출']),
    };
    final out = GroupRequestMerge.merge(
      draft: draft,
      requests: [_r('r1', 'a', '활동', [_act('a1', '볼링')])],
      tastes: tastes,
      honoreeId: 'h',
      rule: _rule,
    );
    expect(out.outcomes['r1'], isNot(GroupOpinionResult.applied));
    expect(out.course[2].placeId, 'a0');
  });

  test('꼭 지킬 조건(못 먹는 음식)에 걸리는 후보만 있으면 blocked', () {
    final tastes = {
      'a': const MemberTaste(),
      'b': const MemberTaste(dietary: ['해산물']),
    };
    final seafood = GroupPoolPlace(
        slot: '식사', placeId: 's1', name: '바다횟집', categoryName: '음식점 > 한식 > 해물,생선 > 회', x: 127.0, y: 37.5);
    final out = GroupRequestMerge.merge(
      draft: draft,
      requests: [_r('r1', 'a', '식사', [seafood])],
      tastes: tastes,
      rule: _rule,
    );
    expect(out.outcomes['r1'], GroupOpinionResult.blocked);
  });

  test('앞뒤 장소와 너무 먼 후보만 있으면 travel', () {
    final out = GroupRequestMerge.merge(
      draft: draft,
      requests: [_r('r1', 'a', '카페', [_cafe('c9', dx: 0.05)])],
      tastes: {'a': const MemberTaste(), 'b': const MemberTaste()},
      rule: _rule,
    );
    expect(out.outcomes['r1'], GroupOpinionResult.travel);
  });

  test('같은 칸 두 요청: 하나가 반영되면 다른 하나는 sameSlot, 같은 곳을 원하면 둘 다 반영', () {
    final tastes = {'a': const MemberTaste(), 'b': const MemberTaste(), 'c': const MemberTaste()};
    final shared = _cafe('c5');
    final out = GroupRequestMerge.merge(
      draft: draft,
      requests: [
        _r('r1', 'a', '카페', [shared]),
        _r('r2', 'b', '카페', [_cafe('c6'), shared]),
      ],
      tastes: tastes,
      rule: _rule,
    );
    expect(out.outcomes['r1'], GroupOpinionResult.applied);
    expect(out.outcomes['r2'], GroupOpinionResult.applied);
    expect(out.course[1].placeId, 'c5');

    final split = GroupRequestMerge.merge(
      draft: draft,
      requests: [
        _r('r1', 'a', '카페', [_cafe('c5')]),
        _r('r2', 'b', '카페', [_cafe('c6')]),
      ],
      tastes: tastes,
      rule: _rule,
    );
    expect({split.outcomes['r1'], split.outcomes['r2']}, {GroupOpinionResult.applied, GroupOpinionResult.sameSlot});
  });

  test('한 사람 같은 칸 둘이면 순위 높은 것만, 3개 넘으면 뒤는 버린다', () {
    final list = GroupRequestMerge.normalize([
      _r('x1', 'a', '식사', [_meal('m1', '양식')], priority: 2),
      _r('x2', 'a', '식사', [_meal('m2', '일식')], priority: 1),
      _r('x3', 'a', '카페', [_cafe('c1')], priority: 3),
      _r('x4', 'a', '활동', [_act('a1', '볼링')], priority: 4),
      _r('x5', 'a', '술집', [_cafe('c2')], priority: 5),
    ]);
    expect([for (final r in list) r.id]..sort(), ['x2', 'x3', 'x4']);
  });

  test('실제 길: 넘으면 다음 조합, 4번 넘으면 처음 코스, 길찾기 예외면 어림으로 통과한 조합 그대로', () async {
    final tastes = {'a': const MemberTaste(), 'b': const MemberTaste()};
    final requests = [
      _r('r1', 'a', '카페', [_cafe('c5'), _cafe('c6')]),
    ];
    var calls = 0;
    final rejectAll = await GroupRequestMerge.mergeChecked(
      draft: draft,
      requests: requests,
      tastes: tastes,
      rule: _rule,
      checkLegs: (course, legs) async {
        calls++;
        return false;
      },
    );
    expect(rejectAll.course[1].placeId, 'c0');
    expect(rejectAll.outcomes['r1'], GroupOpinionResult.travel);
    expect(calls, 2); // 후보 둘을 차례로 재 보고 처음 코스로

    final secondOk = await GroupRequestMerge.mergeChecked(
      draft: draft,
      requests: requests,
      tastes: tastes,
      rule: _rule,
      checkLegs: (course, legs) async => course[1].placeId != 'c5' && course[1].placeId != GroupRequestMerge.merge(
            draft: draft, requests: requests, tastes: tastes, rule: _rule).course[1].placeId,
    );
    expect(secondOk.outcomes['r1'], GroupOpinionResult.applied);

    final error = await GroupRequestMerge.mergeChecked(
      draft: draft,
      requests: requests,
      tastes: tastes,
      rule: _rule,
      checkLegs: (course, legs) async => throw Exception('TMAP 실패'),
    );
    expect(error.outcomes['r1'], GroupOpinionResult.applied);
  });

  group('무작위 모임', () {
    final rand = Random(7);
    MemberTaste taste() => MemberTaste(
          foods: [_foods[rand.nextInt(_foods.length)], if (rand.nextBool()) _foods[rand.nextInt(_foods.length)]],
          activities: [if (rand.nextBool()) _activities[rand.nextInt(_activities.length)]],
          avoid: [if (rand.nextInt(4) == 0) '걷는 거리가 먼 곳'],
        );
    GroupPoolPlace place(String slot, String id) => switch (slot) {
          '식사' => _meal(id, _foods[rand.nextInt(_foods.length)], dx: rand.nextDouble() * 0.004, rank: rand.nextInt(5)),
          '카페' => _cafe(id, dx: 0.001 + rand.nextDouble() * 0.004),
          _ => _act(id, _activities[rand.nextInt(_activities.length)], dx: 0.003 + rand.nextDouble() * 0.004),
        };

    test('300번: 손해 0, 요청·사람 순서를 섞어도 같은 결과, 반영된 요청이 있으면 그 칸은 그 요청의 후보', () {
      var appliedTotal = 0;
      for (var round = 0; round < 300; round++) {
        final n = 3 + rand.nextInt(6);
        final tastes = {for (var i = 0; i < n; i++) 'u$i': taste()};
        final honoree = rand.nextBool() ? 'u${rand.nextInt(n)}' : null;
        final base = [place('식사', 'd0'), place('카페', 'd1'), place('활동', 'd2')];
        final requests = <MergeRequest>[];
        var id = 0;
        for (final user in tastes.keys) {
          final slots = (['식사', '카페', '활동']..shuffle(rand)).take(rand.nextInt(4));
          var priority = 1;
          for (final slot in slots) {
            requests.add(_r(
              'q${id++}',
              user,
              slot,
              [for (var k = 0; k < 1 + rand.nextInt(5); k++) place(slot, 'p$round-$id-$k')],
              priority: priority++,
            ));
          }
        }
        final out = GroupRequestMerge.merge(draft: base, requests: requests, tastes: tastes, honoreeId: honoree, rule: _rule);
        expect(_harm(base, out.course, tastes, requests, out.outcomes, honoree), isNull, reason: 'round $round');
        for (final r in requests) {
          expect(out.outcomes.containsKey(r.id), isTrue, reason: '결과가 빠진 요청 ${r.id}');
          if (out.outcomes[r.id] == GroupOpinionResult.applied) {
            appliedTotal++;
            final k = base.indexWhere((p) => p.slot == r.slot);
            expect(r.pool.any((p) => GroupConsensus.samePlace(p, out.course[k])), isTrue);
          }
        }
        final shuffled = GroupRequestMerge.merge(
          draft: base,
          requests: [...requests]..shuffle(rand),
          tastes: Map.fromEntries(tastes.entries.toList()..shuffle(rand)),
          honoreeId: honoree,
          rule: _rule,
        );
        expect(shuffled.signature, out.signature, reason: 'round $round 순서');
        expect(shuffled.outcomes, out.outcomes, reason: 'round $round 결과');
      }
      expect(appliedTotal, greaterThan(0));
    });

    test('최악: 8명×3개·후보 5곳·4칸도 1초 안', () {
      final draft4 = [place('식사', 'd0'), place('카페', 'd1'), place('활동', 'd2'), _cafe('d3', dx: 0.006)];
      final fourth = draft4[3];
      final d4 = [draft4[0], draft4[1], draft4[2], GroupPoolPlace.fromMap({...fourth.toMap(), 'slot': '술집'})];
      final tastes = {for (var i = 0; i < 8; i++) 'u$i': taste()};
      final requests = <MergeRequest>[];
      var id = 0;
      for (final user in tastes.keys) {
        var priority = 1;
        for (final slot in ['식사', '카페', '활동']) {
          requests.add(_r('q${id++}', user, slot, [for (var k = 0; k < 5; k++) place(slot, 'w$id-$k')],
              priority: priority++));
        }
      }
      final watch = Stopwatch()..start();
      GroupRequestMerge.merge(draft: d4, requests: requests, tastes: tastes, rule: _rule);
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(1000), reason: '${watch.elapsedMilliseconds}ms');
    });
  });

  group('저장', () {
    test('결과는 userId·이름·원문 없이 요청 id·칸·정리한 한 줄·결과만', () {
      const r = GroupOpinionResult(requestId: 'r1', slot: '카페', summary: '카페: 조용한 카페', outcome: 'applied');
      expect(r.toMap(), {'requestId': 'r1', 'slot': '카페', 'summary': '카페: 조용한 카페', 'outcome': 'applied'});
      // 요청 결과는 userId가 있어도 읽지 않는다
      final read = GroupOpinionResult.fromMap({'requestId': 'r1', 'userId': 'u', 'slot': '카페', 'outcome': 'applied'});
      expect(read.userId, '');
    });

    test('예전 의견(kind change)만 있는 참여 기록도 요청 1개로, 저장 목록은 한 칸 하나·최대 3개', () {
      final member = GroupMember.fromMap({
        'userId': 'b',
        'opinion': {
          'kind': 'change',
          'slot': '카페',
          'place': _cafe('c9').toMap(),
          'round': 2,
          'at': 0,
        },
      });
      final list = member.requestsIn(2);
      expect(list.single.slot, '카페');
      expect(list.single.pool.single.placeId, 'c9');
      expect(member.respondedIn(2), isTrue);
      expect(member.likedIn(2), isFalse);

      GroupRequest req(String id, String slot, int p) => GroupRequest(
          id: id, round: 1, slot: slot, text: '', summary: slot, priority: p, pool: [_cafe(id)], at: DateTime(2030));
      final normalized =
          GroupRequest.normalized([req('a', '식사', 2), req('b', '식사', 1), req('c', '카페', 3), req('d', '활동', 4), req('e', '술집', 5)]);
      expect([for (final r in normalized) r.id], ['b', 'c', 'd']);
      expect([for (final r in normalized) r.priority], [1, 2, 3]);
    });
  });
}
