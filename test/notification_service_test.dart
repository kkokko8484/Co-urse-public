import 'package:course_app/models/group.dart';
import 'package:course_app/services/notification_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 5, 15, 0);

GroupSession _session(
  GroupStatus status, {
  DateTime? voteDeadline,
  DateTime? deadline,
  int round = 0,
}) =>
    GroupSession(
      id: 's1',
      hostId: 'host',
      title: '11/7 생일 모임',
      status: status,
      situation: '생일',
      date: DateTime(2026, 11, 7),
      startTime: const TimeOfDay(hour: 18, minute: 0),
      durationHours: 4,
      meetingLocation: null,
      deadline: deadline,
      inviteCode: 'ABC',
      round: round,
      voteDeadline: voteDeadline,
    );

GroupMember _me({bool surveyed = false, List<String> votes = const [], int voteRound = -1}) =>
    GroupMember(
      sessionId: 's1',
      userId: 'me',
      nickname: '나',
      isHost: false,
      isCompleted: surveyed,
      joinedAt: _now,
      votes: votes,
      voteRound: voteRound,
    );

void main() {
  group('모임 알림', () {
    List<AppNotification> notes(GroupSession s, GroupMember me) =>
        NotificationService.fromGroups([(s, me)], _now);

    test('설문 안 했으면 설문 알림, 했으면 없음', () {
      final n = notes(_session(GroupStatus.collecting, deadline: DateTime(2026, 11, 5, 18)), _me());
      expect(n.single.title, '취향 설문에 답해 주세요');
      expect(n.single.body, '11/7 생일 모임 · 오늘 18:00까지');
      expect(notes(_session(GroupStatus.collecting), _me(surveyed: true)), isEmpty);
    });

    test('투표 안 했으면 후보 알림, 마감 1시간 안이면 마감 임박', () {
      expect(notes(_session(GroupStatus.voting), _me()).single.title, '후보 코스가 나왔어요');
      final soon = notes(
        _session(GroupStatus.voting, voteDeadline: DateTime(2026, 11, 5, 15, 40)),
        _me(),
      ).single;
      expect(soon.title, '투표 마감이 얼마 안 남았어요');
      expect(soon.priority, 0);
    });

    test('이번 라운드에 투표했으면 알림 없음, 지난 라운드 표는 다시 알림', () {
      expect(notes(_session(GroupStatus.voting, round: 1), _me(votes: ['A'], voteRound: 1)), isEmpty);
      final again = notes(_session(GroupStatus.voting, round: 1), _me(votes: ['A'], voteRound: 0));
      expect(again.single.id, 'g:s1:vote:1');
    });

    test('확정·취소 알림', () {
      expect(notes(_session(GroupStatus.confirmed), _me()).single.title, '코스가 확정됐어요');
      expect(notes(_session(GroupStatus.cancelled), _me()).single.title, '모임이 취소됐어요');
      expect(notes(_session(GroupStatus.generating), _me()), isEmpty);
    });
  });

  group('일정 알림', () {
    List<AppNotification> notes(DateTime start) =>
        NotificationService.fromSchedules([(id: 'd1', title: '성수동에서 연인과 보내는 저녁', start: start)], _now);

    test('오늘·내일 일정만', () {
      expect(notes(DateTime(2026, 11, 5, 18)).single.title, '오늘 일정이 있어요');
      expect(notes(DateTime(2026, 11, 6, 12, 30)).single.body, '12:30 성수동에서 연인과 보내는 저녁');
      expect(notes(DateTime(2026, 11, 8, 18)), isEmpty);
    });

    test('이미 시작한 일정은 빼기', () {
      expect(notes(DateTime(2026, 11, 5, 14)), isEmpty);
    });

    // 2026-11-24 버그 점검 L12: 날짜만으로 며칠 뒤인지 센다 (달이 바뀌어도)
    test('달이 바뀌어도 다음 날 일정은 내일 일정', () {
      final n = NotificationService.fromSchedules(
        [(id: 'd2', title: '연말 모임', start: DateTime(2026, 12, 1, 9))],
        DateTime(2026, 11, 30, 22),
      );
      expect(n.single.title, '내일 일정이 있어요');
      expect(n.single.id, 's:d2:tomorrow');
    });
  });
}
