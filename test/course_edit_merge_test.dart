import 'package:course_app/models/group.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GroupStop _g(String category, String name, {String info = ''}) => GroupStop(
      category: category,
      timeRange: '',
      name: name,
      info: info,
      placeId: name,
      placeUrl: '',
    );

CourseEditProposal _p(
  String user,
  List<GroupStop> stops, {
  int minute = 0,
  List<String>? approvals,
  List<String> rejections = const [],
  CourseEditStatus status = CourseEditStatus.open,
  int baseVersion = 0,
}) =>
    CourseEditProposal(
      id: '$user$minute',
      byUserId: user,
      byNickname: user,
      changes: const ['바꿈'],
      title: '코스',
      stops: stops,
      baseVersion: baseVersion,
      approvals: approvals ?? [user],
      rejections: rejections,
      status: status,
      createdAt: DateTime(2026, 11, 13, 12, minute),
    );

GroupSession _session({
  GroupStatus status = GroupStatus.confirmed,
  List<CourseEditProposal> proposals = const [],
  int courseVersion = 0,
  int round = 1,
  int? stalledRound,
  DateTime? stalledAt,
}) =>
    GroupSession(
      id: 's',
      hostId: 'a',
      title: '모임',
      status: status,
      situation: null,
      date: DateTime(2026, 11, 20),
      startTime: const TimeOfDay(hour: 18, minute: 0),
      durationHours: 4,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      round: round,
      editProposals: proposals,
      courseVersion: courseVersion,
      voteStalledRound: stalledRound,
      voteStalledAt: stalledAt,
    );

void main() {
  final base = [_g('식사', '토속촌'), _g('카페', '스타벅스'), _g('활동', '서울숲')];
  final cafeChange = [_g('식사', '토속촌'), _g('카페', '블루보틀'), _g('활동', '서울숲')];
  final noActivity = [_g('식사', '토속촌'), _g('카페', '스타벅스')];
  final settle = GroupService.settleEditRound;

  group('수정 요청: 요청마다 따로 찬반', () {
    test('2명: 내 요청은 자동 찬성 1/2, 친구가 찬성하면 통과 → 모든 요청이 정해져 끝', () {
      final waiting = settle([_p('a', cafeChange)], 2, courseVersion: 0);
      expect(waiting.proposals.single.status, CourseEditStatus.open);
      expect(waiting.done, isFalse);

      final voted = settle([_p('a', cafeChange).withVote('b', approve: true)], 2, courseVersion: 0);
      expect(voted.proposals.single.status, CourseEditStatus.accepted);
      expect(voted.done, isTrue);
      expect(voted.accepted.length, 1);
    });

    test('두 요청을 각각 찬반: 하나는 통과, 하나는 빠지면 통과한 것만 반영', () {
      final result = settle([
        _p('a', cafeChange, approvals: ['a', 'b']),
        _p('b', noActivity, minute: 1, approvals: ['b'], rejections: ['a']),
      ], 2, courseVersion: 0);
      expect(result.proposals.map((p) => p.status), [CourseEditStatus.accepted, CourseEditStatus.rejected]);
      expect(result.done, isTrue);
      expect(result.accepted.map((p) => p.byUserId), ['a']);
    });

    test('아직 찬반 중인 요청이 있으면 기다린다', () {
      final result = settle([
        _p('a', cafeChange, approvals: ['a', 'b']),
        _p('b', noActivity, minute: 1),
      ], 3, courseVersion: 0);
      expect(result.done, isFalse);
      expect(result.accepted, isEmpty);
    });

    // 2026-11-26 모임 시나리오 시험: 과반 찬성을 기다리면 요청 대부분이 아무도 반대하지 않았는데 시간이 다 돼서 빠졌다.
    test('시간이 다 되면 반대가 더 많지 않은 요청은 통과 (반대하는 사람만 누르면 된다)', () {
      final round = settle([_p('a', cafeChange, approvals: ['a', 'b']), _p('b', noActivity, minute: 1)], 3,
          courseVersion: 0, timeUp: true);
      expect(round.done, isTrue);
      expect(round.proposals[1].status, CourseEditStatus.accepted);
      expect(round.accepted.map((p) => p.byUserId), ['a', 'b']);
    });

    test('시간이 다 됐을 때 찬반이 같거나 반대가 많으면 빠진다 (지금 코스 그대로)', () {
      final tie = settle([_p('b', noActivity, approvals: ['b'], rejections: ['c'])], 4, courseVersion: 0, timeUp: true);
      expect(tie.proposals.single.status, CourseEditStatus.rejected);
      expect(tie.accepted, isEmpty);
    });

    test('방장이 먼저 정리하면 아직 찬반 중인 요청은 빠지고 통과한 것만', () {
      final round = settle([_p('a', cafeChange, approvals: ['a', 'b']), _p('b', noActivity, minute: 1)], 3,
          courseVersion: 0, force: true);
      expect(round.done, isTrue);
      expect(round.proposals[1].status, CourseEditStatus.rejected);
      expect(round.accepted.map((p) => p.byUserId), ['a']);
    });

    test('절반 이상이 반대하면 마감 전이라도 바로 빠진다', () {
      // 2명: 친구가 반대하면 찬성 1 · 반대 1이라 더는 통과할 수 없다
      expect(settle([_p('a', cafeChange).withVote('b', approve: false)], 2, courseVersion: 0).proposals.single.status,
          CourseEditStatus.rejected);
      // 4명: 2명이 반대해도 남은 1명이 찬성하면 2 : 2라 통과할 수 없다
      expect(
          settle([_p('a', cafeChange, rejections: ['b', 'c'])], 4, courseVersion: 0).proposals.single.status,
          CourseEditStatus.rejected);
      // 5명: 2명 반대면 아직 통과할 수 있다 (3 : 2)
      expect(
          settle([_p('a', cafeChange, rejections: ['b', 'c'])], 5, courseVersion: 0).proposals.single.status,
          CourseEditStatus.open);
    });

    test('방장이 통과시킨 요청은 찬성 수와 상관없이 통과', () {
      final result = settle([_p('b', cafeChange, status: CourseEditStatus.accepted)], 4, courseVersion: 0);
      expect(result.done, isTrue);
      expect(result.accepted.single.byUserId, 'b');
    });

    test('그사이 코스가 바뀌었으면 예전 요청은 빠진다', () {
      final result = settle([_p('a', cafeChange, approvals: ['a', 'b'], baseVersion: 0)], 2, courseVersion: 1);
      expect(result.proposals.single.status, CourseEditStatus.rejected);
      expect(result.done, isFalse);
    });

    test('같은 버튼을 다시 누르면 찬반 취소', () {
      final p = _p('a', cafeChange).withVote('b', approve: false);
      expect(p.rejectedBy('b'), isTrue);
      expect(p.withVote('b', approve: false).rejectedBy('b'), isFalse);
      expect(p.withVote('b', approve: true).approvedBy('b'), isTrue);
    });
  });

  group('통과한 요청 합치기', () {
    final merge = GroupService.mergeEdits;

    test('서로 다른 칸을 바꾼 요청은 둘 다 들어간다', () {
      final result = merge(base, [_p('소정', cafeChange), _p('d', noActivity, minute: 1)]);
      expect(result.stops.map((s) => s.name), ['토속촌', '블루보틀']);
      expect(result.changes, ['카페: 스타벅스 → 블루보틀 · 소정', '활동 빼기 (서울숲) · d']);
    });

    test('같은 칸을 다르게 바꿨으면 찬성한 사람이 많은 쪽', () {
      final result = merge(base, [
        _p('먼저', [_g('식사', '토속촌'), _g('카페', '테라로사'), _g('활동', '서울숲')], approvals: ['먼저', 'x']),
        _p('나중', cafeChange, minute: 5, approvals: ['나중', 'x', 'y']),
      ]);
      expect(result.stops[1].name, '블루보틀');
    });

    // 2026-11-24 버그 점검 M14: 찬성 수가 같으면 나중에 올린 쪽(최신 의도). 여기서는 나중 요청이 덜 아쉬운 쪽이기도 하다.
    test('찬성 수도 같으면 먼저 올린 쪽이 아니라 나중에 올린 쪽', () {
      // 2026-12-03: 분위기 대신 칸별 자리 조건 (카페 디저트 맛집 → 디저트카페가 더 맞는다)
      const dessert = MemberTaste(conditions: ['카페:디저트 맛집']);
      final result = merge(
        base,
        [
          _p('먼저', [_g('식사', '토속촌'), _g('카페', '그냥카페', info: '카페'), _g('활동', '서울숲')], approvals: ['먼저', 'x']),
          _p('나중', [_g('식사', '토속촌'), _g('카페', '케이크가게', info: '디저트카페'), _g('활동', '서울숲')],
              minute: 5, approvals: ['나중', 'x']),
        ],
        tastes: const [dessert, dessert],
      );
      expect(result.stops[1].name, '케이크가게');
    });

    test('없던 칸을 추가하면 끝에 붙는다', () {
      final result = merge(noActivity, [_p('소정', base)]);
      expect(result.stops.map((s) => s.name), ['토속촌', '스타벅스', '서울숲']);
      expect(result.changes, ['활동 추가 (서울숲) · 소정']);
    });
  });

  group('모임 화면에 보일 요청', () {
    test('지금 코스에 대한 찬반 중·통과 요청만, 올린 순서로', () {
      final s = _session(courseVersion: 1, proposals: [
        _p('b', cafeChange, minute: 2, baseVersion: 1),
        _p('a', noActivity, minute: 1, baseVersion: 1, status: CourseEditStatus.accepted),
        _p('c', cafeChange, minute: 3, baseVersion: 1, status: CourseEditStatus.rejected),
        _p('d', cafeChange, minute: 0, baseVersion: 0),
      ]);
      expect(s.activeProposals.map((p) => p.byUserId), ['a', 'b']);
      expect(s.activeProposalOf('b')?.byUserId, 'b');
      expect(s.activeProposalOf('c'), isNull);
    });
  });

  group('투표: 과반이 없으면 10분 뒤 자동으로 정한다', () {
    test('멈춘 라운드면 멈춘 시각 + 10분', () {
      final at = DateTime(2026, 11, 13, 12);
      final s = _session(status: GroupStatus.voting, round: 2, stalledRound: 2, stalledAt: at);
      expect(s.stallDecideAt, at.add(const Duration(minutes: 10)));
    });

    test('다른 라운드에서 멈췄던 거면 해당 없음', () {
      final s = _session(status: GroupStatus.voting, round: 3, stalledRound: 2, stalledAt: DateTime(2026, 11, 13));
      expect(s.stallDecideAt, isNull);
    });
  });
}
