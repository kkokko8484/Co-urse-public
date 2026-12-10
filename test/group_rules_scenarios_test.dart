// 모임 코스 새 규칙(2026-12-03 저녁) 실제 상황 10가지 (reports/모임 코스 규칙 바꾸기 2026-12-03.md)
// 1 두 명 일식 vs 한식 · 2 두 명 같은 음식 · 3 여섯 명 다양한 취향 · 4 같은 칸에 여러 친구 · 5 서로 다른 칸
// 6 만족도를 낮추는 요청 · 7 못 먹는 음식·예산 위반 후보 · 8 요청 없음 · 9 응답 안 한 사람 · 10 AI·API 오류
// 처음 코스(rankCourses) → 의견(merge) → 확정 시점(opinionAction)·이유 한 줄을 계산만으로 확인한다 (검색·AI·Firestore 없음).
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// 만나는 곳 (경도, 위도). 위도 0.001도 ≈ 111m
const _meetX = 127.0;
const _meetY = 37.5;
const TravelRule _rule = (hopMeters: 1000, firstMeters: 1000, meeting: (_meetX, _meetY));

GroupPoolPlace _place(String slot, String name, String category, {double dy = 0, int rank = 0, String verified = ''}) =>
    GroupPoolPlace(
      slot: slot,
      placeId: name,
      name: name,
      categoryName: category,
      x: _meetX,
      y: _meetY + dy,
      rank: rank,
      verified: verified,
    );

GroupPoolPlace _meal(String name, String food, {double dy = 0, int rank = 0, String verified = ''}) =>
    _place('식사', name, '음식점 > $food', dy: dy, rank: rank, verified: verified);

GroupPoolPlace _activity(String name, String category, {double dy = 0, int rank = 0}) =>
    _place('활동', name, category, dy: dy, rank: rank);

GroupPoolPlace _cafe(String name, {double dy = 0, int rank = 0}) =>
    _place('카페', name, '음식점 > 카페 > 커피전문점', dy: dy, rank: rank);

GroupOpinion _change(String userId, GroupPoolPlace place, {int minute = 0}) => GroupOpinion(
      userId: userId,
      kind: GroupOpinion.change,
      slot: place.slot,
      place: place,
      at: DateTime(2026, 12, 3, 10, minute),
      round: 1,
    );

GroupOpinion _like(String userId) =>
    GroupOpinion(userId: userId, kind: GroupOpinion.like, at: DateTime(2026, 12, 3, 10), round: 1);

/// 처음 코스 1개 (칸마다 후보를 꼭 지킬 조건으로 거른 뒤, 앱과 같은 순서로)
List<GroupPoolPlace> _draftOf(
  List<String> order,
  Map<String, List<GroupPoolPlace>> pool,
  Map<String, MemberTaste> tastes, {
  String? honoreeId,
}) =>
    GroupConsensus.rankCourses(
      order: order,
      options: GroupConsensus.cleanPool(pool, tastes),
      tastes: tastes,
      honoreeId: honoreeId,
      rule: _rule,
    ).first.stops;

List<String> _names(List<GroupPoolPlace> course) => [for (final p in course) p.name];

String _outcome(MergeOutcome out, String userId) => out.results[userId]!.outcome;

/// (0.5 미만 수, 최저, 평균) 순서로 a가 b보다 나은지
bool _better(({int low, double lowest, double mean}) a, ({int low, double lowest, double mean}) b) {
  if (a.low != b.low) return a.low < b.low;
  if ((a.lowest - b.lowest).abs() > 1e-9) return a.lowest > b.lowest;
  return a.mean > b.mean + 1e-9;
}

/// 이동 규칙을 지키는 모든 조합을 직접 늘어놓고 찾은 가장 나은 (0.5 미만 수, 최저, 평균). rankCourses와 따로 센다.
({int low, double lowest, double mean}) _bestPossible(
  List<String> order,
  Map<String, List<GroupPoolPlace>> options,
  Map<String, MemberTaste> tastes, {
  String? honoreeId,
}) {
  ({int low, double lowest, double mean})? best;
  void walk(List<GroupPoolPlace> picked) {
    if (picked.length == order.length) {
      final s = GroupConsensus.summaryOf(GroupConsensus.satisfactionOf(picked, tastes), honoreeId: honoreeId);
      if (best == null || _better(s, best!)) best = s;
      return;
    }
    for (final p in options[order[picked.length]]!) {
      if (picked.any((x) => GroupConsensus.samePlace(x, p))) continue;
      if (!GroupConsensus.walkable([...picked, p], _rule)) continue;
      walk([...picked, p]);
    }
  }

  walk(const []);
  return best!;
}

final _meeting = DateTime(2026, 12, 20, 18);
final _dayBefore = _meeting.subtract(const Duration(days: 1));
final _afterDeadline = _meeting.subtract(const Duration(minutes: 20));

GroupSession _session({DateTime? mergingAt}) => GroupSession(
      id: 's',
      hostId: 'a',
      title: '연말 모임',
      status: GroupStatus.voting,
      situation: null,
      date: DateTime(_meeting.year, _meeting.month, _meeting.day),
      startTime: TimeOfDay(hour: _meeting.hour, minute: _meeting.minute),
      durationHours: 3,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      expectedCount: 4,
      round: 1,
      candidates: const [
        GroupCandidate(
          id: 'A',
          title: '모두의 코스',
          stops: [GroupStop(category: '식사', timeRange: '18:00 ~ 19:30', name: '한식집', info: '', placeId: '한식집', placeUrl: '')],
          satisfaction: {},
          score: 1,
          walkMinutes: 0,
        ),
      ],
      opinionFlow: true,
      mergingAt: mergingAt,
    );

GroupMember _member(String id, {bool surveyDone = true, GroupOpinion? opinion}) => GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id,
      isHost: id == 'a',
      isCompleted: surveyDone,
      joinedAt: DateTime(2026, 12, 18),
      opinion: opinion,
    );

void main() {
  test('1. 두 명이 일식 vs 한식: 둘 다 괜찮은 곳이 있으면 그곳, 한쪽만 좋은 바꾸기는 반영하지 않는다', () {
    final tastes = {
      'a': const MemberTaste(foods: ['일식']),
      'b': const MemberTaste(foods: ['한식']),
    };
    final sushi = _meal('스시집', '일식 > 초밥', dy: 0.001, rank: 0);
    final korean = _meal('한식당', '한식', dy: 0.001, rank: 1);
    final buffet = _meal('뷔페 레스토랑', '뷔페', dy: 0.002, rank: 2);
    final draft = _draftOf(const ['식사'], {
      '식사': [sushi, korean, buffet],
    }, tastes);
    // 스시집·한식당은 한 사람이 0.2, 뷔페는 둘 다 0.5 → 0.5 미만이 0명인 뷔페 (평점 순위는 가장 뒤여도)
    expect(_names(draft), ['뷔페 레스토랑']);
    // 둘 다 고른 음식이 아니라 취향 표시는 없다 (없는 표시를 지어내지 않는다)
    expect(GroupConsensus.marksFor(draft, tastes).single, isEmpty);

    final out = GroupConsensus.merge(
      draft: draft,
      opinions: [_change('a', sushi), _change('b', korean, minute: 1)],
      tastes: tastes,
      rule: _rule,
    );
    expect(_names(out.course), ['뷔페 레스토랑']);
    expect(_outcome(out, 'a'), GroupOpinionResult.notBetter);
    expect(_outcome(out, 'b'), GroupOpinionResult.notBetter);
  });

  test('1-2. 두 명이 일식 vs 한식인데 둘 다 괜찮은 곳이 없으면: 평점·거리로 한쪽, 다른 쪽이 바꾸자고 하면 동점이라 반영', () {
    final tastes = {
      'a': const MemberTaste(foods: ['일식']),
      'b': const MemberTaste(foods: ['한식']),
    };
    final sushi = _meal('스시집', '일식 > 초밥', dy: 0.001);
    final korean = _meal('한식당', '한식', dy: 0.002);
    final draft = _draftOf(const ['식사'], {
      '식사': [korean, sushi],
    }, tastes);
    // 만족도로는 같다 (한 사람 1, 한 사람 0.2) → 더 가까운 스시집
    expect(_names(draft), ['스시집']);
    expect(GroupConsensus.marksFor(draft, tastes).single, {
      'a': ['일식'],
    });

    // 한식을 고른 b가 바꾸자고 하면 만족도는 같고 반영한 의견이 하나 더 많다 (규칙 ⑦-4). 좋아요는 표로 세지 않는다.
    final out = GroupConsensus.merge(
      draft: draft,
      opinions: [_like('a'), _change('b', korean)],
      tastes: tastes,
      rule: _rule,
    );
    expect(_outcome(out, 'b'), GroupOpinionResult.applied);
    expect(_names(out.course), ['한식당']);
  });

  test('2. 두 명이 같은 음식: 평점·거리가 나은 곳, 같은 음식 안에서 바꾸자는 의견은 받고 다른 음식은 받지 않는다', () {
    final tastes = {
      'a': const MemberTaste(foods: ['한식']),
      'b': const MemberTaste(foods: ['한식']),
    };
    final best = _meal('평점 좋은 한식당', '한식', dy: 0.003, rank: 0);
    final near = _meal('가까운 한식당', '한식', dy: 0.001, rank: 2);
    final japanese = _meal('일식당', '일식', dy: 0.001, rank: 0);
    final draft = _draftOf(const ['식사'], {
      '식사': [near, japanese, best],
    }, tastes);
    // 순위 0 + 333m vs 순위 2 + 111m → 평점 좋은 곳 (일식당은 두 사람 모두 0.2)
    expect(_names(draft), ['평점 좋은 한식당']);
    // 한 곳에 두 사람 모두 표시된다
    expect(GroupConsensus.marksFor(draft, tastes).single.keys, unorderedEquals(['a', 'b']));

    final same = GroupConsensus.merge(draft: draft, opinions: [_change('a', near)], tastes: tastes, rule: _rule);
    expect(_outcome(same, 'a'), GroupOpinionResult.applied);

    final other = GroupConsensus.merge(draft: draft, opinions: [_change('a', japanese)], tastes: tastes, rule: _rule);
    expect(_outcome(other, 'a'), GroupOpinionResult.notBetter);
    expect(_names(other.course), ['평점 좋은 한식당']);
  });

  group('3. 여섯 명이 다양한 취향', () {
    // f는 오늘의 주인공. b는 해산물을 못 먹고, c는 술자리를 피하고, e는 곱창이 싫다.
    final tastes = {
      'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
      'b': const MemberTaste(foods: ['일식'], dietary: ['해산물']),
      'c': const MemberTaste(foods: ['양식'], avoid: ['술자리']),
      'd': const MemberTaste(foods: ['중식', '한식']),
      'e': const MemberTaste(foods: ['한식', '일식'], dislikes: ['곱창']),
      'f': const MemberTaste(foods: ['양식', '일식'], activities: ['보드게임']),
    };
    const order = ['식사', '활동', '카페'];
    final escape = _activity('키이스케이프', '여가시설 > 방탈출카페', dy: 0.004, rank: 0);
    final board = _activity('보드게임 카페', '음식점 > 카페 > 테마카페 > 보드카페', dy: 0.004, rank: 1);
    final pasta = _meal('파스타 하우스', '양식 > 이탈리안', dy: 0.002, rank: 1);
    final chinese = _meal('중화반점', '중식 > 중국요리', dy: 0.001, rank: 2);
    final pool = {
      '식사': [
        _meal('스시 오마카세', '일식 > 초밥', dy: 0.001, rank: 0), // b 못 먹음
        _meal('돈까스 상회', '일식 > 돈까스,우동', dy: 0.001, rank: 1),
        _meal('한식 밥상', '한식', dy: 0.002, rank: 0),
        _meal('곱창 골목', '한식 > 곱창,막창', dy: 0.001, rank: 0), // e 싫음
        pasta,
        chinese,
        _meal('스테이크 하우스', '양식 > 스테이크', dy: 0.001, rank: 0, verified: CourseApiService.overBudgetLabel),
      ],
      '활동': [escape, board, _activity('근린공원', '여행 > 공원', dy: 0.003, rank: 0)],
      '카페': [_cafe('카페 A', dy: 0.006, rank: 0), _cafe('카페 B', dy: 0.005, rank: 1)],
    };

    test('처음 코스는 꼭 지킬 조건을 지키고, 모든 조합 중 0.5 미만 수 → 최저 → 평균이 가장 낫다', () {
      final draft = _draftOf(order, pool, tastes, honoreeId: 'f');
      expect(draft.map((p) => p.slot), order);
      for (final p in draft) {
        expect(GroupConsensus.blockedReason(p, tastes), isNull, reason: p.name);
      }
      final got = GroupConsensus.summaryOf(GroupConsensus.satisfactionOf(draft, tastes), honoreeId: 'f');
      final best = _bestPossible(order, GroupConsensus.cleanPool(pool, tastes), tastes, honoreeId: 'f');
      expect(got.low, best.low);
      expect(got.lowest, closeTo(best.lowest, 1e-9));
      expect(got.mean, closeTo(best.mean, 1e-9));
    });

    test('여러 의견을 합친 결과는 가능한 바꾸기 조합 중 가장 낫고, 의견 순서와 상관없다', () {
      final draft = _draftOf(order, pool, tastes, honoreeId: 'f');
      final opinions = [
        _change('a', escape, minute: 1),
        _change('f', board, minute: 2),
        _change('c', pasta, minute: 3),
        _change('d', chinese, minute: 4),
        _like('b'),
        // e는 아무 의견도 내지 않았다
      ];
      final out = GroupConsensus.merge(draft: draft, opinions: opinions, tastes: tastes, honoreeId: 'f', rule: _rule);
      final reversed = GroupConsensus.merge(
        draft: draft,
        opinions: opinions.reversed.toList(),
        tastes: tastes,
        honoreeId: 'f',
        rule: _rule,
      );
      expect(_names(reversed.course), _names(out.course));

      // 바꾸자는 의견마다 결과가 하나씩, 칸마다 많아야 하나만 바뀐다
      expect(out.results.keys, unorderedEquals(['a', 'f', 'c', 'd']));
      expect(out.applied.map((c) => c.slot).toSet(), hasLength(out.applied.length));
      // 꼭 지킬 조건에 걸리는 곳이 들어가지 않는다
      for (final p in out.course) {
        expect(GroupConsensus.blockedReason(p, tastes), isNull, reason: p.name);
      }
      // 바꾸기 조합을 직접 늘어놓는다 (칸마다 그대로 또는 바꾸자는 곳 하나, 처음 코스 포함)
      List<double> keyOf(List<GroupPoolPlace> course, List<GroupOpinion> taken) => GroupConsensus.mergeKey(
            course,
            GroupConsensus.satisfactionOf(course, tastes),
            reflected: taken.length,
            honoreeId: 'f',
            meeting: _rule.meeting,
          );
      final changes = [
        for (final o in opinions)
          if (o.isChange && !draft.any((p) => GroupConsensus.samePlace(p, o.place!))) o,
      ];
      var combos = <List<GroupOpinion>>[[]];
      for (final o in changes) {
        combos = [
          ...combos,
          for (final c in combos)
            if (!c.any((x) => x.slot == o.slot)) [...c, o],
        ];
      }
      List<double>? best;
      for (final combo in combos) {
        var course = draft;
        for (final o in combo) {
          course = GroupConsensus.replaced(course, course.indexWhere((p) => p.slot == o.slot), o.place!);
        }
        final changed = [for (final o in combo) course.indexWhere((p) => p.slot == o.slot)];
        if (!GroupConsensus.walkableAround(course, changed, _rule)) continue;
        final key = keyOf(course, combo);
        if (best == null || GroupConsensus.compareKeys(key, best) < 0) best = key;
      }
      final taken = [
        for (final c in out.applied)
          for (final o in changes)
            if (o.slot == c.slot && GroupConsensus.samePlace(o.place!, c.place)) o,
      ];
      final got = keyOf(out.course, taken);
      expect(GroupConsensus.compareKeys(got, best!), 0);
      // 처음 코스보다 나빠지지 않는다
      expect(GroupConsensus.compareKeys(got, keyOf(draft, const [])), lessThanOrEqualTo(0));
    });
  });

  test('4. 같은 칸에 여러 친구: 같은 곳은 묶어서 세고, 모두에게 더 나은 쪽 하나만 (먼저 낸 순서는 상관없다)', () {
    final tastes = {
      'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
      'b': const MemberTaste(foods: ['한식'], activities: ['볼링']),
      'c': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
      'd': const MemberTaste(foods: ['한식']),
    };
    final draft = [_meal('한식집', '한식'), _activity('공원', '여행 > 공원', dy: 0.002), _cafe('카페', dy: 0.004)];
    final escape = _activity('키이스케이프', '여가시설 > 방탈출카페', dy: 0.002);
    final bowling = _activity('볼링장', '스포츠,레저 > 볼링장', dy: 0.002);
    // b가 가장 먼저 냈어도 방탈출(a·c 둘에게 맞음)이 모두에게 더 낫다
    final out = GroupConsensus.merge(
      draft: draft,
      opinions: [_change('b', bowling, minute: 0), _change('a', escape, minute: 5), _change('c', escape, minute: 9)],
      tastes: tastes,
      rule: _rule,
    );
    expect(out.course[1].name, '키이스케이프');
    expect(out.applied.single.by, unorderedEquals(['a', 'c']));
    expect(_outcome(out, 'a'), GroupOpinionResult.applied);
    expect(_outcome(out, 'c'), GroupOpinionResult.applied);
    expect(_outcome(out, 'b'), GroupOpinionResult.conflict);
    expect(out.results['b']!.message, '같은 칸을 다른 곳으로 바꾸는 쪽이 모두에게 더 잘 맞아서 볼링장으로는 못 바꿨어요');
  });

  test('5. 서로 다른 칸: 함께 견줘서 둘 다 넣는 게 낫다면 둘 다 (하나만이면 누가 0.5 아래로 떨어져도)', () {
    // a·c·d는 일식, b는 한식·볼링. 처음 코스는 한식집이라 일식 세 사람이 0.2
    final tastes = {
      'a': const MemberTaste(foods: ['일식']),
      'b': const MemberTaste(foods: ['한식'], activities: ['볼링']),
      'c': const MemberTaste(foods: ['일식']),
      'd': const MemberTaste(foods: ['일식']),
    };
    final draft = [_meal('한식집', '한식'), _activity('공원', '여행 > 공원', dy: 0.002), _cafe('카페', dy: 0.004)];
    final out = GroupConsensus.merge(
      draft: draft,
      opinions: [
        _change('a', _meal('일식집', '일식')),
        _change('b', _activity('볼링장', '스포츠,레저 > 볼링장', dy: 0.002), minute: 1),
      ],
      tastes: tastes,
      rule: _rule,
    );
    // 식사만 바꾸면 b가 0.73 → 0.24지만, 볼링장까지 함께 바꾸면 b도 0.51 → 모두 0.5 이상
    expect(_names(out.course), ['일식집', '볼링장', '카페']);
    expect(_outcome(out, 'a'), GroupOpinionResult.applied);
    expect(_outcome(out, 'b'), GroupOpinionResult.applied);
    final sat = GroupConsensus.satisfactionOf(out.course, tastes);
    expect(sat.values.every((v) => v >= GroupConsensus.lowLine), isTrue);
  });

  test('6. 만족도를 낮추는 요청: 반영하지 않고, 고를 때 미리 알려 주고, 결과도 그렇게 말한다', () {
    final tastes = {
      'a': const MemberTaste(foods: ['일식']),
      'b': const MemberTaste(foods: ['한식']),
      'c': const MemberTaste(foods: ['한식']),
    };
    final draft = [_meal('한식집', '한식')];
    final japanese = _meal('일식집', '일식');
    // 고를 때: 빼지 않고 '반영되지 않을 수 있어요'로 알린다
    expect(GroupConsensus.rankOptions(
      userId: 'a',
      course: draft,
      index: 0,
      options: [japanese],
      tastes: tastes,
      rule: _rule,
    ), [japanese]);
    expect(
      GroupConsensus.wouldApply(course: draft, index: 0, place: japanese, tastes: tastes),
      isFalse,
    );
    // 마감에: 0.5 미만이 1명 → 2명이라 처음 코스 그대로
    final out = GroupConsensus.merge(draft: draft, opinions: [_change('a', japanese)], tastes: tastes, rule: _rule);
    expect(out.course, draft);
    expect(out.results['a']!.message, '모두의 만족도를 견줘 보니 지금 한식집은 그대로 두는 게 더 나았어요');
    expect(
      GroupService.opinionConfirmReason([_change('a', japanese)], out.results.values.toList()),
      '바꾸자는 의견과 모두의 만족도를 견줘 보니 처음 코스가 더 나아서, 처음 코스로 정했어요',
    );
  });

  test('7. 못 먹는 음식·예산을 넘는 후보: 처음 코스·바꿀 곳·합치기 어디에도 들어가지 않는다', () {
    final tastes = {
      'a': const MemberTaste(foods: ['일식']),
      'b': const MemberTaste(foods: ['한식'], dietary: ['해산물']),
    };
    final sushi = _meal('초밥집', '일식 > 초밥', dy: 0.001, rank: 0);
    final pricey = _meal('비싼 한정식', '한식 > 한정식', dy: 0.001, rank: 0, verified: CourseApiService.overBudgetLabel);
    final ramen = _meal('라멘집', '일식 > 일본식라면', dy: 0.001, rank: 2);
    final korean = _meal('한식당', '한식', dy: 0.001, rank: 1);
    final pool = {
      '식사': [sushi, pricey, ramen, korean],
    };
    final draft = _draftOf(const ['식사'], pool, tastes);
    expect(_names(draft), ['한식당']);

    final backups = GroupConsensus.backupsFor(userId: 'a', course: draft, pool: pool, tastes: tastes, rule: _rule);
    expect(_names(backups['식사']!), ['라멘집']);

    final out = GroupConsensus.merge(
      draft: draft,
      opinions: [_change('a', sushi), _change('b', pricey, minute: 1)],
      tastes: tastes,
      rule: _rule,
    );
    expect(_outcome(out, 'a'), GroupOpinionResult.blocked);
    expect(_outcome(out, 'b'), GroupOpinionResult.blocked);
    expect(out.course, draft);
    expect(out.results['a']!.message, '초밥집은 모두가 지키기로 한 조건(못 먹는 음식·예산 등)에 걸려서 그대로 뒀어요');

    // 근처에 예산에 맞는 식당이 하나도 없으면 칸을 비우지 않고 넣는다 (2026-11-25 사용 테스트 S29)
    expect(_names(_draftOf(const ['식사'], {
      '식사': [pricey],
    }, tastes)), ['비싼 한정식']);
  });

  group('8. 요청 없음', () {
    test('모두 좋아요면 마감을 기다리지 않고 처음 코스로 정한다', () {
      final members = [
        _member('a', opinion: _like('a')),
        _member('b', opinion: _like('b')),
        _member('c', opinion: _like('c')),
      ];
      expect(GroupService.opinionAction(_session(), members, now: _dayBefore), OpinionAction.finish);
      final draft = [_meal('한식집', '한식')];
      final out = GroupConsensus.merge(
        draft: draft,
        opinions: [for (final m in members) m.opinion!],
        tastes: {'a': const MemberTaste(foods: ['한식'])},
        rule: _rule,
      );
      expect(out.course, draft);
      expect(
        GroupService.opinionConfirmReason([for (final m in members) m.opinion!], out.results.values.toList()),
        '모두 좋다고 해서 처음 코스로 정했어요',
      );
    });

    test('아무도 의견을 안 내면 마감까지 기다렸다가 처음 코스로 정한다', () {
      final members = [_member('a'), _member('b'), _member('c')];
      expect(GroupService.opinionAction(_session(), members, now: _dayBefore), OpinionAction.wait);
      expect(GroupService.opinionAction(_session(), members, now: _afterDeadline), OpinionAction.finish);
      expect(GroupService.opinionConfirmReason(const [], const []), '바꾸자는 의견이 없어서 처음 코스로 정했어요');
    });
  });

  test('9. 응답 안 한 사람: 끝없이 기다리지 않고 마감에 정하고, 말 안 한 사람의 만족도도 지킨다', () {
    final members = [
      _member('a', opinion: _like('a')),
      _member('b', opinion: _change('b', _meal('일식집', '일식'))),
      _member('c'), // 설문은 냈지만 의견은 안 냈다
      _member('d', surveyDone: false), // 설문도 안 냈다 (기다리지 않는다)
    ];
    expect(_session().opinionVotersAmong(members).map((m) => m.userId), ['a', 'b', 'c']);
    expect(GroupService.opinionAction(_session(), members, now: _dayBefore), OpinionAction.wait);
    expect(GroupService.opinionAction(_session(), members, now: _afterDeadline), OpinionAction.finish);

    // c는 말하지 않았지만 한식을 골랐다: b의 일식집은 a·c를 0.2로 떨어뜨려 반영하지 않는다
    final out = GroupConsensus.merge(
      draft: [_meal('한식집', '한식')],
      opinions: [for (final m in members) if (m.opinion != null) m.opinion!],
      tastes: {
        'a': const MemberTaste(foods: ['한식']),
        'b': const MemberTaste(foods: ['일식']),
        'c': const MemberTaste(foods: ['한식']),
      },
      rule: _rule,
    );
    expect(_outcome(out, 'b'), GroupOpinionResult.notBetter);

    // 좋아요만 있고 한 명이 말이 없으면 모두 좋다는 게 아니라서 마감까지 (그 뒤에는 정한다)
    final quiet = [_member('a', opinion: _like('a')), _member('b', opinion: _like('b')), _member('c')];
    expect(GroupService.opinionAction(_session(), quiet, now: _dayBefore), OpinionAction.wait);
    expect(GroupService.opinionAction(_session(), quiet, now: _afterDeadline), OpinionAction.finish);
  });

  group('10. AI·API 오류', () {
    final tastes = {
      'a': const MemberTaste(foods: ['한식'], activities: ['방탈출']),
      'b': const MemberTaste(foods: ['한식'], activities: ['볼링']),
      'c': const MemberTaste(foods: ['한식']),
    };
    final draft = [_meal('뷔페', '뷔페'), _activity('공원', '여행 > 공원', dy: 0.002), _cafe('카페', dy: 0.004)];
    final cafe2 = _cafe('카페2', dy: 0.005);
    final opinions = [_change('a', _activity('키이스케이프', '여가시설 > 방탈출카페', dy: 0.002)), _change('c', cafe2)];

    Future<MergeOutcome> mergeWith(Future<bool> Function(List<GroupPoolPlace>, Set<int>) check, {int tries = 4}) =>
        GroupConsensus.mergeChecked(
          draft: draft,
          opinions: opinions,
          tastes: tastes,
          rule: _rule,
          checkLegs: check,
          tries: tries,
        );

    test('길찾기가 실패(예외)해도 직선 어림으로 정해서 확정이 멈추지 않는다', () async {
      final out = await mergeWith((_, __) async => throw Exception('TMAP 응답 없음'));
      expect(_names(out.course), ['뷔페', '키이스케이프', '카페2']);
      expect(_outcome(out, 'a'), GroupOpinionResult.applied);
    });

    test('실제 길로 넘는 조합은 건너뛰고 다음으로 나은 조합 (넘은 의견은 이동으로 알린다)', () async {
      var calls = 0;
      final out = await mergeWith((course, legs) async {
        calls++;
        return !course.any((p) => p.name == '카페2');
      });
      expect(_names(out.course), ['뷔페', '키이스케이프', '카페']);
      expect(_outcome(out, 'a'), GroupOpinionResult.applied);
      expect(_outcome(out, 'c'), GroupOpinionResult.travel);
      expect(calls, 2);
    });

    test('계속 넘으면 정해진 횟수 안에서 처음 코스로 정한다 (길찾기를 끝없이 부르지 않는다)', () async {
      var calls = 0;
      final out = await mergeWith((_, __) async {
        calls++;
        return false;
      }, tries: 1);
      expect(out.course, draft);
      expect(out.results.values.map((r) => r.outcome), everyElement(GroupOpinionResult.travel));
      expect(calls, 1);
    });

    test('합치기 자체가 실패하면 처음 코스로 정한다고 알리고, 멈춘 합치기는 3분 뒤 다른 앱이 이어받는다', () {
      expect(GroupService.mergeFailedReason(), '의견을 합치지 못해서 처음 코스로 정했어요');
      expect(GroupService.mergeFailedReason(byHost: true), '방장이 의견 받기를 마쳤어요. 의견을 합치지 못해서 처음 코스로 정했어요');
      expect(_session(mergingAt: DateTime(2020)).isMergingStale, isTrue);
      expect(_session(mergingAt: DateTime(2100)).isMergingStale, isFalse);
      // 합치는 중에는 의견을 받지 않는다
      expect(_session(mergingAt: DateTime(2100)).collectingOpinions, isFalse);
    });

    test('응답이 하나도 없고 검색·AI를 하나도 못 써도 마감이 지나면 정한다', () {
      final members = [_member('a'), _member('b'), _member('c')];
      expect(GroupService.opinionAction(_session(), members, now: _afterDeadline), OpinionAction.finish);
    });
  });
}
