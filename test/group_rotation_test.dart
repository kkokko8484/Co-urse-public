// 같은 사람들이 다시 모이면 돌아가며 챙기기 (2026-12-08, reports/취향 안 겹치는 모임 시뮬레이션 2026-12-08.md 5절 '누적해서 돌리기').
// 취향이 안 겹쳐서 누군가 남을 때, 공평 순서 1~4(0.5 미만 인원·주인공·최저·평균)가 같은 코스 중에서
// 같은 사람들끼리의 지난 모임에서 덜 아쉬웠던 사람이 남는 코스를 앞으로 둔다. 만족도는 하나도 깎지 않는다.
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _meetX = 127.0;
const _meetY = 37.5;

GroupPoolPlace _place(String slot, String name, String category, {double dy = 0, int rank = 0}) => GroupPoolPlace(
      slot: slot,
      placeId: name,
      name: name,
      categoryName: category,
      x: _meetX,
      y: _meetY + dy,
      rank: rank,
    );

const TravelRule _rule = (hopMeters: 1000, firstMeters: 1000, meeting: (_meetX, _meetY));

void main() {
  test('지난 모임은 사람이 똑같은 곳만, 0.5 미만이었던 횟수를 센다', () {
    final counts = GroupConsensus.pastLowCounts([
      {'a': 0.73, 'b': 0.51, 'c': 0.24}, // c가 아쉬웠다
      {'a': 0.42, 'b': 0.73, 'c': 0.51}, // a
      {'a': 0.80, 'b': 0.30, 'c': 0.45}, // b·c
      {'a': 0.20, 'b': 0.90}, // 두 명만 모인 모임: 다른 모임
      {'a': 0.20, 'b': 0.90, 'c': 0.90, 'd': 0.30}, // 네 명 모임: 다른 모임
      {'a': 0.20, 'b': 0.90, 'x': 0.90}, // 다른 사람이 낀 모임
    ], {'a', 'b', 'c'});
    expect(counts, {'c': 2, 'a': 1, 'b': 1});
    expect(GroupConsensus.pastLowCounts([{'a': 0.2}], {'a'}), isEmpty, reason: '혼자는 세지 않는다');
  });

  group('공평 순서 다섯째 값', () {
    const pastLow = {'c': 2, 'a': 1};
    int compare(Map<String, double> x, Map<String, double> y, {Map<String, int> past = pastLow}) =>
        GroupConsensus.compareKeys(
          GroupConsensus.fairKey(const [], x, pastLow: past),
          GroupConsensus.fairKey(const [], y, pastLow: past),
        );
    final leaveC = {'a': 0.73, 'b': 0.51, 'c': 0.24};
    final leaveB = {'a': 0.73, 'b': 0.24, 'c': 0.51};

    test('1~4가 같으면 지난번에 덜 아쉬웠던 사람이 남는 코스가 앞', () {
      expect(compare(leaveB, leaveC), lessThan(0), reason: 'c는 지난 모임에서 두 번 아쉬웠고 b는 0번');
      expect(compare(leaveB, leaveC, past: const {}), 0, reason: '기록이 없으면 예전처럼 같다 (가게 순위·거리로 가른다)');
    });

    test('만족도를 깎아 가며 돌리지는 않는다', () {
      // 가장 덜 맞는 사람이 더 낮아지면 지난 기록과 상관없이 뒤
      expect(compare(leaveC, {'a': 0.73, 'b': 0.20, 'c': 0.55}), lessThan(0));
      // 0.5 미만인 사람이 늘면 뒤
      expect(compare(leaveC, {'a': 0.45, 'b': 0.45, 'c': 0.90}), lessThan(0));
    });

    test('0.5 미만인 사람이 없으면 기록은 순서를 바꾸지 않는다 (시연 P01처럼 모두 0.9 넘는 모임)', () {
      expect(GroupConsensus.leftOutCost({'a': 0.91, 'b': 1.0, 'c': 1.0}, pastLow), 0);
      expect(
        compare({'a': 0.91, 'b': 1.0, 'c': 1.0}, {'a': 1.0, 'b': 1.0, 'c': 0.91}),
        compare({'a': 0.91, 'b': 1.0, 'c': 1.0}, {'a': 1.0, 'b': 1.0, 'c': 0.91}, past: const {}),
      );
    });
  });

  group('취향이 하나도 안 겹치는 세 명 (식사·활동 두 칸)', () {
    final tastes = {
      'a': const MemberTaste(foods: ['한식'], activities: ['전시·미술관']),
      'b': const MemberTaste(foods: ['일식'], activities: ['방탈출']),
      'c': const MemberTaste(foods: ['양식'], activities: ['도자기']),
    };
    final options = {
      '식사': [
        _place('식사', '한식집', '음식점 > 한식', dy: 0.001),
        _place('식사', '초밥집', '음식점 > 일식 > 초밥,롤', dy: 0.0012, rank: 1),
        _place('식사', '파스타집', '음식점 > 양식 > 이탈리안', dy: 0.0014, rank: 2),
      ],
      '활동': [
        _place('활동', '미술관', '문화,예술 > 미술관', dy: 0.002),
        _place('활동', '방탈출카페', '여가시설 > 방탈출카페', dy: 0.0022, rank: 1),
        _place('활동', '도자기공방', '문화,예술 > 공방 > 도자기공방', dy: 0.0024, rank: 2),
      ],
    };
    List<RankedCourse> rank(Map<String, int> pastLow) => GroupConsensus.rankCourses(
          order: const ['식사', '활동'],
          options: options,
          tastes: tastes,
          rule: _rule,
          limit: 100,
          pastLow: pastLow,
        );
    String leftOut(RankedCourse c) => (c.satisfaction.entries.toList()..sort((x, y) => x.value.compareTo(y.value))).first.key;
    List<double> head(RankedCourse c) => c.key.take(4).toList();

    test('지난번에 남았던 사람은 이번에 남지 않는다, 만족도(1~4)는 그대로', () {
      final plain = rank(const {}).first;
      final who = leftOut(plain);
      expect(plain.satisfaction[who], lessThan(GroupConsensus.lowLine), reason: '두 칸이라 한 명은 자기 칸이 없다');

      final rotated = rank({who: 1}).first;
      expect(leftOut(rotated), isNot(who));
      expect(GroupConsensus.compareKeys(head(rotated), head(plain)), 0, reason: '공평 순서 1~4는 같다');
      expect(
        GroupRecommendService.rotationNotice(rotated, plain, {who: 1}),
        GroupRecommendService.rotationNoticeText,
      );
      expect(GroupRecommendService.rotationNotice(plain, plain, {who: 1}), '', reason: '바뀌지 않았으면 알리지 않는다');
      expect(GroupRecommendService.rotationNotice(rotated, null, const {}), '');
    });

    test('누적: 횟수가 가장 적은 사람이 남는다', () {
      final past = {'a': 2, 'b': 1, 'c': 3};
      expect(leftOut(rank(past).first), 'b');
    });
  });

  group('지난 모임 만족도 읽기', () {
    GroupSession session(
      String id,
      GroupStatus status,
      List<GroupCandidate> candidates, {
      String? confirmed,
    }) =>
        GroupSession(
          id: id,
          hostId: 'a',
          title: '모임',
          status: status,
          situation: null,
          date: DateTime(2026, 12, 1),
          startTime: const TimeOfDay(hour: 18, minute: 0),
          durationHours: 3,
          meetingLocation: null,
          courseSlots: const ['식사', '활동'],
          cafeKind: null,
          deadline: null,
          inviteCode: 'ABC123',
          candidates: candidates,
          confirmedCandidateId: confirmed,
        );
    GroupCandidate candidate(String id, Map<String, double> satisfaction) => GroupCandidate(
          id: id,
          title: '코스',
          stops: const [],
          satisfaction: satisfaction,
          score: 0,
          walkMinutes: 0,
        );

    test('확정된 모임의 확정 코스만, 확정 뒤 고쳐서 만족도가 지워진 모임은 뺀다', () {
      final got = GroupService.confirmedSatisfactions([
        session('s1', GroupStatus.confirmed, [
          candidate('A', {'a': 0.9, 'b': 0.3}),
          candidate('B', {'a': 0.1, 'b': 0.1}),
        ], confirmed: 'A'),
        session('s2', GroupStatus.voting, [candidate('A', {'a': 0.2, 'b': 0.9})]),
        session('s3', GroupStatus.confirmed, [candidate('A', const {})], confirmed: 'A'),
        session('s4', GroupStatus.cancelled, [candidate('A', {'a': 0.2, 'b': 0.9})], confirmed: 'A'),
      ]);
      expect(got, [
        {'a': 0.9, 'b': 0.3},
      ]);
    });
  });
}
