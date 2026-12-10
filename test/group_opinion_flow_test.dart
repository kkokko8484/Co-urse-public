// 모임 코스 짜기 최종 방식(2026-12-03): 코스 1개 → 각자 의견 한 번 → 마감에 한 번 합쳐 확정 → 확정 뒤에는 방장이 정한다
// (reports/모임 코스 짜기 최종 방식 2026-12-03.md, lib/services/group_service.dart 의견 받기 부분)
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_service.dart';
import 'package:course_app/services/notification_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _meeting = DateTime(2026, 12, 20, 18);

GroupCandidate _course() => const GroupCandidate(
      id: 'A',
      title: '모두의 취향을 맞춘 식사·카페 코스',
      stops: [
        GroupStop(category: '식사', timeRange: '18:00 ~ 19:30', name: '한식집', info: '', placeId: '1', placeUrl: ''),
        GroupStop(category: '카페', timeRange: '19:40 ~ 20:40', name: '동네 카페', info: '', placeId: '2', placeUrl: ''),
      ],
      satisfaction: {'a': 0.8, 'b': 0.7, 'c': 0.6},
      score: 1,
      walkMinutes: 8,
    );

GroupSession _session({
  GroupStatus status = GroupStatus.voting,
  bool opinionFlow = true,
  int round = 1,
  DateTime? mergingAt,
  DateTime? voteDeadline,
  List<CourseEditProposal> editProposals = const [],
  int courseVersion = 0,
}) =>
    GroupSession(
      id: 's',
      hostId: 'a',
      title: '연말 모임',
      status: status,
      situation: null,
      date: DateTime(_meeting.year, _meeting.month, _meeting.day),
      startTime: TimeOfDay(hour: _meeting.hour, minute: _meeting.minute),
      durationHours: 3,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      expectedCount: 3,
      round: round,
      voteDeadline: voteDeadline,
      candidates: [_course()],
      confirmedCandidateId: status == GroupStatus.confirmed ? 'A' : null,
      opinionFlow: opinionFlow,
      mergingAt: mergingAt,
      editProposals: editProposals,
      courseVersion: courseVersion,
    );

GroupOpinion _like(String userId, {int round = 1}) =>
    GroupOpinion(userId: userId, kind: GroupOpinion.like, at: DateTime(2026, 12, 19, 10), round: round);

GroupOpinion _change(String userId, {int round = 1}) => GroupOpinion(
      userId: userId,
      kind: GroupOpinion.change,
      slot: '카페',
      place: const GroupPoolPlace(slot: '카페', placeId: '9', name: '새 카페', categoryName: '음식점 > 카페', x: 127, y: 37.5),
      words: '조용한 카페',
      at: DateTime(2026, 12, 19, 10),
      round: round,
    );

GroupMember _m(String id, {bool done = true, GroupOpinion? opinion, List<String> votes = const [], int voteRound = -1}) =>
    GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id,
      isHost: id == 'a',
      isCompleted: done,
      joinedAt: DateTime(2026, 12, 18),
      votes: votes,
      voteRound: voteRound,
      opinion: opinion,
    );

CourseEditProposal _proposal(String id, String by, CourseEditStatus status, {int baseVersion = 0}) => CourseEditProposal(
      id: id,
      byUserId: by,
      byNickname: by == 'b' ? '민지' : by,
      changes: const ['카페: 동네 카페 → 새 카페'],
      title: '코스',
      stops: const [],
      baseVersion: baseVersion,
      approvals: [by],
      rejections: const [],
      status: status,
      createdAt: DateTime(2026, 12, 19, 12),
    );

void main() {
  final before = _meeting.subtract(const Duration(days: 1));

  group('의견 받기: 언제 합치나', () {
    // 2026-12-03 새 규칙 ⑧: 조기 확정은 모두 [좋아요]일 때만. 바꾸자는 의견이 있으면 마감에 한 번 합친다
    // (예전: 모두 의견을 내면 바꾸자는 의견이 있어도 바로 합쳤다)
    test('모두 좋아요면 바로 정하고, 바꾸자는 의견이 있으면 모두 냈어도 마감까지 기다린다', () {
      final waiting = [_m('a', opinion: _like('a')), _m('b', opinion: _like('b')), _m('c')];
      expect(GroupService.opinionAction(_session(), waiting, now: before), OpinionAction.wait);
      final likes = [_m('a', opinion: _like('a')), _m('b', opinion: _like('b')), _m('c', opinion: _like('c'))];
      expect(GroupService.opinionAction(_session(), likes, now: before), OpinionAction.finish);
      final withChange = [_m('a', opinion: _like('a')), _m('b', opinion: _change('b')), _m('c', opinion: _like('c'))];
      expect(GroupService.opinionAction(_session(), withChange, now: before), OpinionAction.wait);
      final late = _meeting.subtract(const Duration(minutes: 20));
      expect(GroupService.opinionAction(_session(), withChange, now: late), OpinionAction.finish);
    });

    test('남은 시간 한 줄', () {
      final at = DateTime(2026, 12, 19, 12);
      expect(GroupService.timeLeftText(at.add(const Duration(days: 2, hours: 3)), now: at), '2일 3시간 남았어요');
      expect(GroupService.timeLeftText(at.add(const Duration(days: 1)), now: at), '1일 남았어요');
      expect(GroupService.timeLeftText(at.add(const Duration(hours: 3, minutes: 20)), now: at), '3시간 20분 남았어요');
      expect(GroupService.timeLeftText(at.add(const Duration(minutes: 45)), now: at), '45분 남았어요');
      expect(GroupService.timeLeftText(at.add(const Duration(seconds: 30)), now: at), '곧 마감돼요');
      expect(GroupService.timeLeftText(at.subtract(const Duration(minutes: 5)), now: at), '곧 마감돼요');
    });

    test('지난 코스(라운드)에 낸 의견은 세지 않는다', () {
      final old = [_m('a', opinion: _like('a', round: 0)), _m('b', opinion: _like('b')), _m('c', opinion: _like('c'))];
      expect(GroupService.opinionAction(_session(), old, now: before), OpinionAction.wait);
    });

    test('설문을 안 내고 의견도 안 낸 사람은 기다리지 않는다', () {
      final members = [_m('a', opinion: _like('a')), _m('b', opinion: _like('b')), _m('late', done: false)];
      expect(GroupService.opinionAction(_session(), members, now: before), OpinionAction.finish);
      expect(_session().opinionVotersAmong(members).map((m) => m.userId), ['a', 'b']);
    });

    test('마감(마감을 껐으면 약속 30분 전)이 지나면 의견이 없어도 합친다', () {
      final none = [_m('a'), _m('b'), _m('c')];
      expect(GroupService.opinionAction(_session(), none, now: before), OpinionAction.wait);
      final late = _meeting.subtract(const Duration(minutes: 20));
      expect(GroupService.opinionAction(_session(), none, now: late), OpinionAction.finish);
      final deadline = _meeting.subtract(const Duration(hours: 5));
      expect(
        GroupService.opinionAction(_session(voteDeadline: deadline), none, now: deadline.add(const Duration(minutes: 1))),
        OpinionAction.finish,
      );
    });

    test('누가 합치는 중이거나 예전 투표 방식 모임이면 여기서 정하지 않는다', () {
      final all = [_m('a', opinion: _like('a')), _m('b', opinion: _like('b')), _m('c', opinion: _like('c'))];
      expect(GroupService.opinionAction(_session(mergingAt: before), all, now: before), OpinionAction.wait);
      expect(GroupService.opinionAction(_session(opinionFlow: false), all, now: before), OpinionAction.wait);
    });

    test('의견 받기 모임에는 과반 없음 팝업·주인공 기다림이 없다', () {
      final split = [
        _m('a', votes: ['A'], voteRound: 1),
        _m('b', votes: ['B'], voteRound: 1),
        _m('c', votes: ['C'], voteRound: 1),
      ];
      expect(GroupService.isWaitingForMajority(_session(), split, now: before), isFalse);
      expect(GroupService.honoreeToWaitFor(_session(), split), isNull);
    });
  });

  group('확정 이유 한 줄', () {
    const applied = GroupOpinionResult(userId: 'b', slot: '카페', from: '동네 카페', to: '새 카페', outcome: 'applied');
    GroupOpinionResult result(String userId, String outcome) =>
        GroupOpinionResult(userId: userId, slot: '카페', from: '동네 카페', to: '새 카페', outcome: outcome);

    test('바뀐 칸이 있으면 그 칸을', () {
      expect(GroupService.opinionConfirmReason([_change('b')], [applied]), '친구 의견으로 카페 칸을 바꿔서 정했어요');
    });

    // 2026-12-03 새 규칙: '다른 친구에게 손해' 대신 모두의 만족도를 견준 결과로 말한다
    test('바꾸자는 의견이 모두 빠졌으면 처음 코스로 (빠진 이유가 하나면 그 이유)', () {
      expect(
        GroupService.opinionConfirmReason([_change('b')], [result('b', 'notBetter')]),
        '바꾸자는 의견과 모두의 만족도를 견줘 보니 처음 코스가 더 나아서, 처음 코스로 정했어요',
      );
      expect(
        GroupService.opinionConfirmReason([_change('b')], [result('b', 'harm')]),
        '바꾸자는 의견과 모두의 만족도를 견줘 보니 처음 코스가 더 나아서, 처음 코스로 정했어요',
      );
      expect(
        GroupService.opinionConfirmReason([_change('b')], [result('b', 'travel')]),
        '바꾸자는 곳이 앞뒤 장소와 너무 멀어져서, 처음 코스로 정했어요',
      );
      expect(
        GroupService.opinionConfirmReason([_change('b')], [result('b', 'blocked')]),
        '바꾸자는 곳이 모두가 지키기로 한 조건(못 먹는 음식·예산 등)에 걸려서, 처음 코스로 정했어요',
      );
      expect(
        GroupService.opinionConfirmReason(
          [_change('b'), _change('c')],
          [result('b', 'travel'), result('c', 'notBetter')],
          byHost: true,
        ),
        '방장이 의견 받기를 마쳤어요. 바꾸자는 의견을 모두의 만족도와 거리·조건으로 견줘 보니 처음 코스가 가장 나아서, 처음 코스로 정했어요',
      );
    });

    test('모두 좋아요 / 의견 없음 / 방장이 마침', () {
      expect(GroupService.opinionConfirmReason([_like('a'), _like('b')], const []), '모두 좋다고 해서 처음 코스로 정했어요');
      expect(GroupService.opinionConfirmReason(const [], const []), '바꾸자는 의견이 없어서 처음 코스로 정했어요');
      expect(
        GroupService.opinionConfirmReason(const [], const [], byHost: true),
        '방장이 의견 받기를 마쳤어요. 바꾸자는 의견이 없어서 처음 코스로 정했어요',
      );
    });
  });

  group('저장', () {
    test('참여자 문서의 의견은 그 라운드에서만 쓴다', () {
      final member = GroupMember.fromMap({
        'sessionId': 's',
        'userId': 'b',
        'nickname': '민지',
        'isHost': false,
        'isCompleted': true,
        'opinion': _change('b', round: 2).toMap(),
      });
      expect(member.opinion!.isChange, isTrue);
      expect(member.opinion!.words, '조용한 카페');
      expect(member.opinionIn(2)!.place!.name, '새 카페');
      expect(member.opinionIn(1), isNull);
      expect(GroupMember.fromMap({'userId': 'c', 'opinion': 'x'}).opinion, isNull);
    });

    test('계산 재료(예산 포함)를 저장했다 읽으면 같다', () {
      const meal = GroupPoolPlace(slot: '식사', placeId: '1', name: '한식집', categoryName: '음식점 > 한식', x: 127, y: 37.5);
      const cafe = GroupPoolPlace(slot: '카페', placeId: '2', name: '동네 카페', categoryName: '음식점 > 카페', x: 127.001, y: 37.5);
      const state = GroupConsensusState(
        round: 1,
        order: ['식사', '카페'],
        pool: {
          '식사': [meal],
          '카페': [cafe],
        },
        draft: [meal, cafe],
        tastes: {'a': MemberTaste(foods: ['한식'], dietary: ['갑각류'])},
        rule: (hopMeters: 750, firstMeters: 700, meeting: (127.0, 37.5)),
        maxWalkMinutes: 15,
        budget: '2만원 이하',
      );
      final back = GroupConsensusState.fromMap(state.toMap())!;
      expect(back.round, 1);
      expect(back.order, ['식사', '카페']);
      expect([for (final p in back.draft) p.name], ['한식집', '동네 카페']);
      expect(back.pool['카페']!.single.name, '동네 카페');
      expect(back.tastes['a']!.dietary, ['갑각류']);
      expect(back.rule.hopMeters, 750);
      expect(back.rule.meeting, (127.0, 37.5));
      expect(back.maxWalkMinutes, 15);
      expect(back.budget, '2만원 이하');
    });
  });

  group('확정 뒤에는 방장이 정한다', () {
    test('찬반·마감 없이 방장이 받은 제안만 반영하고, 아직 안 정한 제안은 그대로 기다린다', () {
      final round = GroupService.settleEditRound(
        [
          _proposal('p1', 'b', CourseEditStatus.open, baseVersion: 1),
          _proposal('p2', 'c', CourseEditStatus.accepted, baseVersion: 1),
        ],
        3,
        courseVersion: 1,
        timeUp: true,
        hostDecides: true,
      );
      expect(round.proposals.first.status, CourseEditStatus.open, reason: '시간이 지나도 저절로 통과하지 않는다');
      expect(round.accepted.map((p) => p.id), ['p2']);
      expect(round.done, isFalse);
    });

    test('그사이 코스가 바뀌어 맞지 않는 제안만 빠진다', () {
      final round = GroupService.settleEditRound(
        [_proposal('p1', 'b', CourseEditStatus.open, baseVersion: 0)],
        3,
        courseVersion: 1,
        hostDecides: true,
      );
      expect(round.proposals.single.status, CourseEditStatus.rejected);
      expect(round.accepted, isEmpty);
    });

    test('예전 투표 방식 모임은 그대로: 시간이 다 되면 반대가 더 많지 않은 요청은 통과', () {
      final round = GroupService.settleEditRound(
        [_proposal('p1', 'b', CourseEditStatus.open, baseVersion: 1)],
        3,
        courseVersion: 1,
        timeUp: true,
      );
      expect(round.accepted.map((p) => p.id), ['p1']);
    });
  });

  group('알림', () {
    final now = DateTime(2026, 12, 19, 15);
    List<String> titles(GroupSession s, GroupMember me) =>
        [for (final n in NotificationService.fromGroups([(s, me)], now)) n.title];

    test('코스가 나오면 의견을 내 달라고, 냈거나 합치는 중이면 알리지 않는다', () {
      expect(titles(_session(), _m('b')), ['모두에게 맞춘 코스가 나왔어요']);
      expect(titles(_session(), _m('b', opinion: _like('b'))), isEmpty);
      expect(titles(_session(mergingAt: now), _m('b')), isEmpty);
    });

    test('마감이 1시간 안이면 마감을 알린다', () {
      final session = _session(voteDeadline: now.add(const Duration(minutes: 40)));
      expect(titles(session, _m('b')), ['의견 마감이 얼마 안 남았어요']);
    });

    test('확정 뒤 제안은 방장에게만 (찬반을 부탁하지 않는다)', () {
      final session = _session(
        status: GroupStatus.confirmed,
        editProposals: [_proposal('p1', 'b', CourseEditStatus.open)],
      );
      expect(titles(session, _m('a')), ['코스를 바꾸자는 제안이 왔어요', '코스가 확정됐어요']);
      expect(titles(session, _m('c')), ['코스가 확정됐어요']);
    });
  });

  test('합친 결과 한 줄은 의견을 낸 사람에게', () {
    const travel = GroupOpinionResult(userId: 'b', slot: '카페', from: '동네 카페', to: '새 카페', outcome: 'travel');
    expect(travel.message, '새 카페로 바꾸면 앞뒤 장소와 너무 멀어져서 그대로 뒀어요');
    expect(GroupRecommendService.flowFor(_session(), _stateWithBudget()).budget, '2만원 이하');
  });
}

GroupConsensusState _stateWithBudget() => const GroupConsensusState(
      round: 1,
      order: ['식사'],
      pool: {},
      draft: [],
      tastes: {
        'a': MemberTaste(avoid: ['시끄러운 곳'], dietary: ['갑각류']),
        'b': MemberTaste(dislikes: ['회']),
      },
      rule: (hopMeters: 750, firstMeters: 700, meeting: null),
      maxWalkMinutes: 15,
      budget: '2만원 이하',
    );
