import 'package:course_app/models/group.dart';
import 'package:course_app/services/group_service.dart';
import 'package:course_app/utils/kst.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GroupMember _m(String id, {bool surveyed = true, List<String>? votes, int round = 1}) => GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id,
      isHost: false,
      isCompleted: surveyed,
      joinedAt: DateTime(2026, 11, 24),
      votes: votes ?? const [],
      voteRound: votes == null ? -1 : round,
    );

GroupSession _session({DateTime? generatingAt, DateTime? generatingBeat}) => GroupSession(
      id: 's',
      hostId: 'a',
      title: '모임',
      status: GroupStatus.voting,
      situation: null,
      date: DateTime(2026, 11, 28),
      startTime: const TimeOfDay(hour: 18, minute: 0),
      durationHours: 4,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      round: 1,
      generatingAt: generatingAt,
      generatingBeat: generatingBeat,
    );

void main() {
  group('M16: 투표 대상은 설문을 낸 사람 + 투표한 사람', () {
    test('설문을 안 내고 투표도 안 한 사람(투표 중에 들어온 사람)은 기다리지 않는다', () {
      final members = [
        _m('a', votes: ['A']),
        _m('b'),
        _m('late', surveyed: false),
        _m('lateVoter', surveyed: false, votes: ['B']),
      ];
      expect(_session().votersAmong(members).map((m) => m.userId), ['a', 'b', 'lateVoter']);
    });

    test('지난 라운드 표만 있으면 이번 투표 대상이 아니다 (설문을 안 냈으면)', () {
      final members = [_m('a', votes: ['A']), _m('old', surveyed: false, votes: ['A'], round: 0)];
      expect(_session().votersAmong(members).map((m) => m.userId), ['a']);
    });

    test('투표 대상이 아무도 없으면 모두로 본다', () {
      final members = [_m('x', surveyed: false), _m('y', surveyed: false)];
      expect(_session().votersAmong(members), hasLength(2));
    });

    test('응답한 2명이 같은 코스를 고르면, 늦게 들어온 2명 때문에 멈추지 않는다', () {
      final members = [
        _m('a', votes: ['A']),
        _m('b', votes: ['A']),
        _m('late1', surveyed: false),
        _m('late2', surveyed: false),
      ];
      final voters = _session().votersAmong(members);
      bool decide(int count) => GroupService.canDecideNow(
            approvals: const {'A': 2},
            noneCount: 0,
            voted: 2,
            memberCount: count,
          );
      expect(decide(members.length), isFalse); // 예전: 4명 중 2명이라 과반이 아님
      expect(decide(voters.length), isTrue);
    });
  });

  group('M20: 후보 만들기 이어받기는 마지막 소식 기준 3분', () {
    final now = Kst.now();

    test('시작한 지 오래돼도 30초 전에 소식이 있으면 이어받지 않는다', () {
      final session = _session(
        generatingAt: now.subtract(const Duration(minutes: 10)),
        generatingBeat: now.subtract(const Duration(seconds: 30)),
      );
      expect(session.isGeneratingStale, isFalse);
    });

    test('소식이 3분 넘게 없으면 이어받는다', () {
      final session = _session(
        generatingAt: now.subtract(const Duration(minutes: 10)),
        generatingBeat: now.subtract(const Duration(minutes: 4)),
      );
      expect(session.isGeneratingStale, isTrue);
    });

    test('예전 모임(소식 없음)은 시작 시각으로, 2분이 넘어도 3분 전에는 기다린다', () {
      expect(_session(generatingAt: now.subtract(const Duration(minutes: 2, seconds: 30))).isGeneratingStale, isFalse);
      expect(_session(generatingAt: now.subtract(const Duration(minutes: 4))).isGeneratingStale, isTrue);
      expect(_session().isGeneratingStale, isTrue);
    });
  });
}
