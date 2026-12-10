import 'package:course_app/models/group.dart';
import 'package:course_app/services/group_service.dart';
import 'package:course_app/widgets/deadline_setting.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-24 버그 점검 H6·M17·M18·M19: 약속이 가까운 모임의 마감
void main() {
  final meeting = DateTime(2026, 11, 24, 20, 0);
  DateTime at(int hour, int minute) => DateTime(2026, 11, 24, hour, minute);

  group('설문 강제 마감: 약속이 가까워도 정한 뒤 응답 받을 시간을 남긴다 (H6)', () {
    test('정한 때를 모르면 예전처럼 약속 1시간 30분 전', () {
      expect(surveyCutoffFor(meeting), at(18, 30));
    });

    test('여유가 있으면 그대로 약속 1시간 30분 전', () {
      expect(surveyCutoffFor(meeting, since: at(16, 0)), at(18, 30));
      expect(surveyCutoffFor(meeting, since: at(18, 0)), at(18, 30));
    });

    test('약속 1시간 전에 만들면 만든 뒤 15분 (투표 강제 마감 19:30보다 앞)', () {
      expect(surveyCutoffFor(meeting, since: at(19, 0)), at(19, 15));
      expect(surveyCutoffFor(meeting, since: at(18, 20)), at(18, 35));
    });

    test('더 가까우면 투표 강제 마감까지 남은 시간의 절반 (투표할 시간도 남긴다)', () {
      expect(surveyCutoffFor(meeting, since: at(19, 20)), at(19, 25));
      expect(surveyCutoffFor(meeting, since: at(19, 20)).isBefore(voteCutoffFor(meeting)), isTrue);
    });

    test('19시에 20시 모임을 만들어도 대기실이 열리자마자 취소되지 않는다', () {
      final session = _session(meeting, scheduleSetAt: at(19, 0));
      expect(session.surveyCutoff, at(19, 15));
      expect(session.surveyCutoff.isAfter(at(19, 0)), isTrue);
      expect(session.canCancelForNoResponse, isTrue);
    });

    test('정한 때를 모르면 취소하지 않는다', () {
      // 정한 때를 모르면(서버 시각이 아직 안 채워짐) 취소하지 않는다
      expect(_session(meeting).canCancelForNoResponse, isFalse);
    });
  });

  group('모임 만들기: 지난 시각만 막고, 30분 안이면 번개 모임 (H6 → 2026-12-09)', () {
    test('40분 안이어도 만들 수 있고, 30분 안이면 번개 모임 안내가 나온다', () {
      expect(GroupService.meetingStartProblem(meeting, now: at(19, 47)), isNull);
      expect(GroupService.flashNotice(meeting, now: at(19, 47)), contains('번개'));
      expect(GroupService.flashNotice(meeting, now: at(19, 25)), isNull);
      expect(GroupService.meetingStartProblem(meeting, now: at(16, 0)), isNull);
    });

    test('이미 지난 약속은 지났다고 안내', () {
      expect(GroupService.meetingStartProblem(meeting, now: at(20, 1)), contains('지났어요'));
    });
  });

  // 2026-11-25 사용 테스트 G7: 기본값을 약속 시각 기준(약속 2시간 전)에서 약속까지 남은 시간에 맞춘 넉넉한 값으로 바꿨다.
  // (자세한 경우는 usage_fix_group_flow_test.dart)
  group('응답 마감 기본값은 약속까지 남은 시간에 맞춘다 (M17 → G7)', () {
    test('20시 약속을 16시에 만들면 남은 시간의 1/3 뒤 17:20 (16:30처럼 지금 기준으로 너무 빠르지 않게)', () {
      expect(GroupService.surveyDeadline(meeting, now: at(16, 0)), at(17, 20));
    });

    test('약속이 가까워도 최소 20분, 투표 마감이 들어갈 약속 20분 전은 넘지 않는다', () {
      expect(GroupService.surveyDeadline(meeting, now: at(17, 50)), at(18, 40));
      expect(GroupService.surveyDeadline(meeting, now: at(19, 0)), at(19, 20));
      expect(GroupService.surveyDeadline(meeting, now: at(19, 20)), at(19, 40));
    });

    test('며칠 뒤 약속은 약속 당일이 아니라 하루 동안 응답을 받는다', () {
      final later = DateTime(2026, 11, 28, 18, 0);
      expect(GroupService.surveyDeadline(later, now: at(16, 0)), DateTime(2026, 11, 25, 16, 0));
    });

    test('기본 응답·투표 마감은 지난 시각이 되지 않고, 모두 고를 수 있는 범위 안 (H6·M17)', () {
      final now = at(12, 0);
      for (final minutes in [40, 45, 50, 60, 90, 120, 240, 60 * 24 * 3]) {
        final start = now.add(Duration(minutes: minutes));
        final survey = GroupService.surveyDeadline(start, now: now);
        final vote = GroupService.defaultVoteDeadline(survey, start);
        expect(survey.isAfter(now), isTrue, reason: '$minutes분 전 응답 마감');
        expect(vote.isAfter(survey), isTrue, reason: '$minutes분 전 투표 마감');
        expect(
          GroupService.deadlineProblem(meetingStart: start, survey: survey, vote: vote, now: now),
          isNull,
          reason: '$minutes분 전',
        );
      }
    });
  });

  group('마감 확인 문구 (M17·M19, G7: 순서만 막는다)', () {
    final now = at(16, 0);
    String? problem({DateTime? survey, DateTime? vote}) =>
        GroupService.deadlineProblem(meetingStart: meeting, survey: survey, vote: vote, now: now);

    test('지난 마감은 다시 고르게 한다', () {
      expect(problem(survey: at(15, 59)), contains('이미 지났어요'));
      expect(problem(vote: at(15, 0)), contains('이미 지났어요'));
    });

    test('범위를 넘으면 언제까지 고를 수 있는지 알려 준다 (\'전\'이 겹치지 않게)', () {
      // 전에는 응답은 약속 1시간 30분 전(18:30), 투표는 30분 전(19:30)까지만 골랐다
      expect(problem(survey: at(19, 0)), isNull);
      final survey = problem(survey: at(19, 50))!;
      expect(survey, contains('오늘 19:40까지만'));
      expect(survey, isNot(contains('전 전')));
      expect(problem(vote: at(19, 45)), isNull);
      expect(problem(vote: at(19, 55)), contains('오늘 19:50까지만'));
    });

    test('투표 마감은 응답 마감보다 10분 이상 뒤', () {
      expect(problem(survey: at(18, 0), vote: at(18, 0)), contains('응답 마감보다 10분 이상 뒤로'));
      expect(problem(survey: at(18, 0), vote: at(18, 5)), contains('응답 마감보다 10분 이상 뒤로'));
      expect(problem(survey: at(18, 0), vote: at(18, 10)), isNull);
    });
  });

  group('마감을 옮겼다는 안내 (M18)', () {
    test('분이 있으면 "으로", 정각이면 "로"', () {
      final now = at(16, 0);
      expect(deadlineWithRo(at(20, 30), now: now), '오늘 20:30으로');
      expect(deadlineWithRo(at(22, 0), now: now), '오늘 22:00로');
    });

    test('강제 마감 이름표: 평소에만 \'약속 1시간 30분 전\'', () {
      expect(surveyCutoffLabelFor(meeting, surveyCutoffFor(meeting, since: at(16, 0))), surveyCutoffLabel);
      expect(surveyCutoffLabelFor(meeting, surveyCutoffFor(meeting, since: at(19, 0))), isEmpty);
    });
  });

  // 2026-12-09: 약속까지 30분 안이면 번개 모임(마감 없이 방장이 마친다), 30~40분이면 40분 남은 약속처럼 짧은 마감
  group('약속이 가까운 모임', () {
    final seven = DateTime(2026, 12, 9, 19, 0);
    DateTime t(int hour, int minute) => DateTime(2026, 12, 9, hour, minute);

    test('30분 안이면 번개 모임: 저절로 끝나지 않는다', () {
      expect(isFlashMeeting(seven, since: t(18, 47)), isTrue);
      expect(isFlashMeeting(seven, since: t(18, 31)), isTrue);
      expect(isFlashMeeting(seven, since: t(18, 30)), isFalse);
      final session = _session(seven, scheduleSetAt: t(18, 47));
      expect(session.isFlash, isTrue);
      expect(GroupService.surveyForcedEnd(session), GroupService.noAutoEnd);
      expect(GroupService.voteForcedEnd(session), GroupService.noAutoEnd);
      // 오래 지나도 아무도 응답하지 않았다고 취소하지 않는다
      expect(GroupService.surveyStep(session, [_member('a')], now: t(23, 0)), SurveyStep.waiting);
    });

    test('이미 모여서 지금 바로 짜도 된다 (약속 5분 전)', () {
      expect(GroupService.meetingStartProblem(seven, now: t(18, 55)), isNull);
      expect(GroupService.flashNotice(seven, now: t(18, 55)), contains('방장'));
    });

    test('30~40분이면 40분 남은 약속처럼: 18:25에 19:00 → 응답 18:45, 의견 18:55', () {
      final d = GroupService.defaultDeadlines(seven, now: t(18, 25));
      expect(d.survey, t(18, 45));
      expect(d.vote, t(18, 55));
      expect(GroupService.deadlineProblem(meetingStart: seven, survey: d.survey, vote: d.vote, now: t(18, 25)), isNull);
      expect(GroupService.voteLatest(seven, since: t(18, 25)), t(18, 55));
      expect(_session(seven, scheduleSetAt: t(18, 25)).isFlash, isFalse);
    });

    test('40분 넘게 남으면 예전과 같다', () {
      expect(_session(seven, scheduleSetAt: t(18, 20)).deadlineAnchor, seven);
      expect(GroupService.voteLatest(seven, since: t(18, 20)), t(18, 50));
    });
  });
}

GroupMember _member(String id) =>
    GroupMember(sessionId: 's', userId: id, nickname: id, isHost: false, isCompleted: false, joinedAt: DateTime(2026, 12, 9));

GroupSession _session(DateTime meeting, {DateTime? scheduleSetAt}) => GroupSession(
      id: 's',
      hostId: 'h',
      title: '모임',
      status: GroupStatus.collecting,
      situation: null,
      date: DateTime(meeting.year, meeting.month, meeting.day),
      startTime: TimeOfDay(hour: meeting.hour, minute: meeting.minute),
      durationHours: 4,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      scheduleSetAt: scheduleSetAt,
    );
