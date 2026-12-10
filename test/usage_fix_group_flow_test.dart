import 'package:course_app/models/group.dart';
import 'package:course_app/screens/group_survey_screen.dart';
import 'package:course_app/services/firestore_service.dart';
import 'package:course_app/services/group_service.dart';
import 'package:course_app/utils/kst.dart';
import 'package:course_app/widgets/deadline_setting.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-25 사용 테스트 G7~G14: '친구들과 함께'(모임) 흐름 고친 것
void main() {
  DateTime day(int d, int hour, int minute) => DateTime(2026, 11, d, hour, minute);

  group('G7 응답·투표 마감 기본값: 약속까지 남은 시간에 맞춰 넉넉하게', () {
    test('보고서 상황: 수 00:42에 토 18:00 약속 → 응답 목 09:00, 투표 금 09:00 (전에는 토 16:00·16:30)', () {
      final d = GroupService.defaultDeadlines(day(28, 18, 0), now: day(25, 0, 42));
      // 지금+24시간은 목 00:50(밤)이라 아침 9시로 미룬다
      expect(d.survey, day(26, 9, 0));
      // 응답 마감과 약속 사이 중간은 하루가 넘어서 투표 시간은 최대 하루
      expect(d.vote, day(27, 9, 0));
    });

    test('1~3일 남으면 지금+12시간, 투표 마감은 응답 마감과 약속 사이 대략 중간', () {
      final d = GroupService.defaultDeadlines(day(26, 18, 0), now: day(24, 9, 0));
      expect(d.survey, day(24, 21, 0));
      expect(d.vote, day(25, 19, 30));
    });

    test('하루 안이면 남은 시간의 1/3 (16시에 20시 약속 → 응답 17:20, 투표 18:40)', () {
      final d = GroupService.defaultDeadlines(day(24, 20, 0), now: day(24, 16, 0));
      expect(d.survey, day(24, 17, 20));
      expect(d.vote, day(24, 18, 40));
    });

    test('1시간 남으면 응답 최소 20분, 투표 30분 (19시에 20시 약속 → 19:20·19:50)', () {
      final d = GroupService.defaultDeadlines(day(24, 20, 0), now: day(24, 19, 0));
      expect(d.survey, day(24, 19, 20));
      expect(d.vote, day(24, 19, 50));
    });

    test('40분 남으면(만들 수 있는 가장 가까운 약속) 순서 규칙이 먼저: 응답 19:40 · 투표 19:50', () {
      final d = GroupService.defaultDeadlines(day(24, 20, 0), now: day(24, 19, 20));
      expect(d.survey, day(24, 19, 40));
      expect(d.vote, day(24, 19, 50));
    });

    test('밤 사이에 걸리는 마감은 아침 9시로 (22시에 내일 19시 약속)', () {
      final d = GroupService.defaultDeadlines(day(25, 19, 0), now: day(24, 22, 0));
      expect(d.survey, day(25, 9, 0));
      expect(d.vote, day(25, 14, 0));
    });

    test('일주일 뒤 약속도 투표 시간은 최대 하루', () {
      final d = GroupService.defaultDeadlines(DateTime(2026, 12, 1, 18, 0), now: day(24, 12, 0));
      expect(d.survey, day(25, 12, 0));
      expect(d.vote, day(26, 12, 0));
    });

    test('10분 단위로 올린다', () {
      final d = GroupService.defaultDeadlines(day(28, 18, 0), now: day(24, 12, 3));
      expect(d.survey, day(25, 12, 10));
      expect(d.vote, day(26, 12, 10));
    });

    test('어떤 때 만들어도 기본값은 순서 규칙 안 (응답 < 투표 < 약속, 10분씩) + 고를 수 있는 범위 안', () {
      final nows = [day(24, 0, 5), day(24, 7, 59), day(24, 12, 3), day(24, 14, 0), day(24, 18, 27), day(24, 23, 41)];
      final leads = [40, 41, 45, 50, 60, 75, 90, 120, 180, 240, 360, 600, 60 * 23, 60 * 24, 60 * 25, 60 * 47,
        60 * 72, 60 * 73, 60 * 24 * 5, 60 * 24 * 10];
      for (final now in nows) {
        for (final minutes in leads) {
          // 약속은 고르는 화면처럼 정각 분으로
          final raw = now.add(Duration(minutes: minutes));
          final start = DateTime(raw.year, raw.month, raw.day, raw.hour, raw.minute);
          if (start.difference(now) < const Duration(minutes: 40)) continue;
          final d = GroupService.defaultDeadlines(start, now: now);
          final why = '$now 에 $start 약속';
          expect(d.survey.isAfter(now), isTrue, reason: why);
          expect(d.vote.difference(d.survey) >= GroupService.deadlineGap, isTrue, reason: why);
          expect(start.difference(d.vote) >= GroupService.deadlineGap, isTrue, reason: why);
          expect(d.survey.second == 0 && d.vote.second == 0, isTrue, reason: why);
          expect(
            GroupService.deadlineProblem(meetingStart: start, survey: d.survey, vote: d.vote, now: now),
            isNull,
            reason: why,
          );
          // 투표 마감을 끈 모임도 응답 마감은 고를 수 있는 범위 안 (약속 40분 전까지)
          if (start.difference(now) >= const Duration(minutes: 50)) {
            final off = GroupService.surveyDeadline(start, now: now, voteOn: false);
            expect(
              GroupService.deadlineProblem(meetingStart: start, survey: off, voteOn: false, now: now),
              isNull,
              reason: '$why (투표 마감 끔)',
            );
          }
        }
      }
    });
  });

  group('G7 방장이 고를 때는 순서만 막는다', () {
    final meeting = day(24, 20, 0);
    final now = day(24, 12, 0);
    String? problem({DateTime? survey, DateTime? vote, bool voteOn = true}) =>
        GroupService.deadlineProblem(meetingStart: meeting, survey: survey, vote: vote, voteOn: voteOn, now: now);

    test('전에는 막던 약속 1시간 전 응답 마감·15분 전 투표 마감도 고를 수 있다', () {
      expect(problem(survey: day(24, 19, 0), vote: day(24, 19, 45)), isNull);
    });

    test('응답 마감은 약속 20분 전까지 (투표 마감이 들어갈 자리)', () {
      expect(problem(survey: day(24, 19, 40)), isNull);
      expect(problem(survey: day(24, 19, 50)), contains('오늘 19:40까지만'));
    });

    test('투표 마감을 끄면 응답 마감은 약속 40분 전까지 (투표는 약속 30분 전에 끝나서)', () {
      expect(problem(survey: day(24, 19, 20), voteOn: false), isNull);
      final text = problem(survey: day(24, 19, 30), voteOn: false)!;
      expect(text, contains('오늘 19:20까지만'));
      expect(text, contains('의견 마감을 끄면'));
    });

    test('투표 마감은 응답 마감 10분 뒤부터 약속 10분 전까지', () {
      expect(problem(survey: day(24, 18, 0), vote: day(24, 18, 5)), GroupService.voteOrderProblem);
      expect(problem(survey: day(24, 18, 0), vote: day(24, 18, 10)), isNull);
      expect(problem(vote: day(24, 19, 50)), isNull);
      expect(problem(vote: day(24, 19, 55)), contains('오늘 19:50까지만'));
    });

    test('이름표: 응답 마감 끝은 약속 20분 전(투표 마감을 끄면 40분 전), 투표 마감 끝은 10분 전', () {
      expect(surveyLatestLabel(voteOn: true), '약속 20분 전');
      expect(surveyLatestLabel(voteOn: false), '약속 40분 전');
      expect(voteLatestLabel, '약속 10분 전');
      expect(voteEarliestLabel, '응답 마감 10분 뒤');
      expect(GroupService.surveyLatest(meeting), day(24, 19, 40));
      expect(GroupService.surveyLatest(meeting, voteOn: false), day(24, 19, 20));
      expect(GroupService.voteLatest(meeting), day(24, 19, 50));
    });
  });

  group('G7 저절로 진행: 고정 간격은 마감을 껐을 때의 안전장치로만', () {
    final meeting = day(24, 20, 0);
    final three = [_m('a', done: true), _m('b'), _m('c')];

    test('방장 응답 마감이 안전장치(약속 1시간 30분 전)보다 늦으면 그 마감까지 기다린다', () {
      final session = _session(meeting, deadline: day(24, 19, 0), scheduleSetAt: day(24, 9, 0), expected: 3);
      expect(GroupService.surveyForcedEnd(session), day(24, 19, 0));
      // 전에는 18:30이 지나면 한 명 응답으로 후보를 만들었다
      expect(GroupService.surveyStep(session, three, now: day(24, 18, 45)), SurveyStep.waiting);
      expect(GroupService.surveyStep(session, three, now: day(24, 19, 1)), SurveyStep.forcedEnd);
    });

    test('방장 마감이 더 이르면 지금처럼: 2명 이상이면 진행, 1명이면 안전장치까지 기다린다', () {
      final session = _session(meeting, deadline: day(24, 15, 0), scheduleSetAt: day(24, 9, 0), expected: 3);
      expect(GroupService.surveyForcedEnd(session), day(24, 18, 30));
      expect(GroupService.surveyStep(session, three, now: day(24, 16, 0)), SurveyStep.waiting);
      final two = [_m('a', done: true), _m('b', done: true), _m('c')];
      expect(GroupService.surveyStep(session, two, now: day(24, 16, 0)), SurveyStep.deadlinePassed);
      expect(GroupService.surveyStep(session, three, now: day(24, 18, 31)), SurveyStep.forcedEnd);
      final none = [_m('a'), _m('b'), _m('c')];
      expect(GroupService.surveyStep(session, none, now: day(24, 18, 31)), SurveyStep.cancel);
    });

    test('마감을 끈 모임은 안전장치 (약속 1시간 30분 전)', () {
      final session = _session(meeting, scheduleSetAt: day(24, 9, 0), expected: 3);
      expect(GroupService.surveyForcedEnd(session), day(24, 18, 30));
      expect(GroupService.surveyStep(session, three, now: day(24, 18, 29)), SurveyStep.waiting);
      expect(GroupService.surveyStep(session, three, now: day(24, 18, 31)), SurveyStep.forcedEnd);
    });

    test('H6: 가까운 약속은 정한 뒤 조금 더 받고, 강제 마감이 정한 때보다 앞이면 취소하지 않는다', () {
      final close = _session(meeting, scheduleSetAt: day(24, 19, 20), expected: 3);
      expect(GroupService.surveyForcedEnd(close), day(24, 19, 25));
      expect(GroupService.canCancelForNoResponse(close), isTrue);
      // 2026-12-09: 30분 안에 정한 모임은 번개 모임 (저절로 끝나지 않고 방장이 마친다)
      final flash = _session(meeting, scheduleSetAt: day(24, 19, 40), expected: 3);
      expect(GroupService.surveyForcedEnd(flash), GroupService.noAutoEnd);
      expect(GroupService.surveyStep(flash, [_m('a'), _m('b')], now: day(24, 21, 0)), SurveyStep.waiting);
    });

    test('19시에 20시 모임을 기본값으로 만들면 안전장치(19:15)보다 방장 마감(19:20)이 먼저다', () {
      final d = GroupService.defaultDeadlines(meeting, now: day(24, 19, 0));
      final session = _session(meeting, deadline: d.survey, scheduleSetAt: day(24, 19, 0), expected: 3);
      expect(session.surveyCutoff, day(24, 19, 15));
      expect(GroupService.surveyForcedEnd(session), day(24, 19, 20));
      expect(GroupService.surveyStep(session, three, now: day(24, 19, 16)), SurveyStep.waiting);
    });

    test('투표는 방장 마감에 끝나고(약속 30분 전보다 늦어도), 껐으면 약속 30분 전', () {
      final on = _session(meeting, status: GroupStatus.voting, voteDeadline: day(24, 19, 50));
      expect(GroupService.voteForcedEnd(on), day(24, 19, 50));
      final off = _session(meeting, status: GroupStatus.voting, voteDeadline: null, voteDeadlineEnabled: false);
      expect(GroupService.voteForcedEnd(off), day(24, 19, 30));
    });
  });

  group('G8 주인공', () {
    test('주인공이 아직 투표하지 않았으면 과반으로 미리 확정하지 않는다', () {
      bool decide({required bool honoreePending}) => GroupService.canDecideNow(
            approvals: const {'A': 3, 'B': 1},
            noneCount: 0,
            voted: 3,
            memberCount: 4,
            honoreePending: honoreePending,
          );
      expect(decide(honoreePending: false), isTrue);
      expect(decide(honoreePending: true), isFalse);
    });

    test("'다 별로예요' 과반은 주인공 표로 바뀌지 않아서 기다리지 않는다", () {
      expect(
        GroupService.canDecideNow(approvals: const {}, noneCount: 3, voted: 3, memberCount: 4, honoreePending: true),
        isTrue,
      );
    });

    test('기다릴 주인공: 투표 대상인데 이번 라운드에 투표하지 않은 주인공만', () {
      final session = _session(day(28, 18, 0), status: GroupStatus.voting, honoreeId: 'h');
      final members = [_m('a', done: true, votes: ['A']), _m('h', done: true)];
      expect(GroupService.pendingHonoree(session, session.votersAmong(members))?.userId, 'h');

      final voted = [_m('a', done: true, votes: ['A']), _m('h', done: true, votes: ['B'])];
      expect(GroupService.pendingHonoree(session, session.votersAmong(voted)), isNull);

      // 설문도 안 내고 투표도 안 한 주인공은 투표 대상이 아니라 기다리지 않는다
      final skipped = [_m('a', done: true, votes: ['A']), _m('b', done: true, votes: ['A']), _m('h')];
      expect(GroupService.pendingHonoree(session, session.votersAmong(skipped)), isNull);
    });

    test('대기실 안내: 과반 코스가 있는데 주인공을 기다리는 중이면 그 주인공', () {
      final session = _session(day(28, 18, 0), status: GroupStatus.voting, honoreeId: 'h');
      final members = [
        _m('a', done: true, votes: ['A']),
        _m('b', done: true, votes: ['A']),
        _m('c', done: true, votes: ['A']),
        _m('h', done: true),
      ];
      expect(GroupService.honoreeToWaitFor(session, members)?.userId, 'h');
      // 과반이 없으면 주인공 때문에 기다리는 게 아니다
      final split = [_m('a', done: true, votes: ['A']), _m('b', done: true, votes: ['B']), _m('h', done: true)];
      expect(GroupService.honoreeToWaitFor(session, split), isNull);
    });

    test('가장 많이 고른 코스가 같으면 주인공이 고른 코스를 먼저', () {
      // A가 '아무도 크게 아쉽지 않은' 코스지만, 같은 표면 주인공이 고른 B
      final session = _session(
        day(28, 18, 0),
        status: GroupStatus.voting,
        honoreeId: 'h',
        candidates: [_c('A', minSatisfaction: 0.8), _c('B', minSatisfaction: 0.2), _c('C', minSatisfaction: 0.5)],
      );
      final members = [
        _m('a', done: true, votes: ['A']),
        _m('b', done: true, votes: ['A']),
        _m('h', done: true, votes: ['B']),
        _m('d', done: true, votes: ['B']),
      ];
      final result = GroupService.rankForConfirm(session, members);
      expect(result.ranked.first.id, 'B');
      expect(result.tieBreak, '주인공이 고른');

      // 주인공이 없으면 전처럼 아무도 크게 아쉽지 않은 A
      final noHonoree = _session(day(28, 18, 0), status: GroupStatus.voting, candidates: session.candidates);
      final plain = GroupService.rankForConfirm(noHonoree, members);
      expect(plain.ranked.first.id, 'A');
      expect(plain.tieBreak, '아무도 크게 아쉽지 않은');
    });

    test('표가 많은 코스가 먼저다 (주인공 표는 같은 표일 때만)', () {
      final session = _session(
        day(28, 18, 0),
        status: GroupStatus.voting,
        honoreeId: 'h',
        candidates: [_c('A'), _c('B')],
      );
      final members = [
        _m('a', done: true, votes: ['A']),
        _m('b', done: true, votes: ['A']),
        _m('h', done: true, votes: ['B']),
      ];
      final result = GroupService.rankForConfirm(session, members);
      expect(result.ranked.first.id, 'A');
      expect(result.tieBreak, isNull);
    });
  });

  group('G9 술집 칸 안내', () {
    test('2명 모임: 예상 인원 2명이거나 지금 참여한 사람이 2명', () {
      final two = _session(day(28, 18, 0), expected: 2);
      final four = _session(day(28, 18, 0), expected: 4);
      expect(GroupService.isTwoPersonGroup(two), isTrue);
      expect(GroupService.isTwoPersonGroup(two, memberCount: 1), isTrue);
      expect(GroupService.isTwoPersonGroup(two, memberCount: 2), isTrue);
      expect(GroupService.isTwoPersonGroup(two, memberCount: 3), isFalse);
      expect(GroupService.isTwoPersonGroup(four, memberCount: 2), isTrue);
      expect(GroupService.isTwoPersonGroup(four, memberCount: 3), isFalse);
      expect(GroupService.isTwoPersonGroup(four), isFalse);
    });

    test('설문의 술자리 안내: 2명 모임이면 누가 골랐는지 알 수 있다고 덧붙인다', () {
      expect(barNoteText(twoPeople: true), contains('2명 모임이라 누가 골랐는지 알 수 있어요'));
      expect(barNoteText(twoPeople: false), isNot(contains('2명 모임')));
      expect(barNoteText(twoPeople: false), contains('누가 골랐는지는 알리지 않아요'));
    });

    test("대기실 '약속 정보' 코스 구성: 후보가 나오면 실제로 짠 칸 순서", () {
      final before = _session(day(28, 18, 0), courseSlots: ['식사', '술집']);
      expect(GroupService.courseLabelFor(before), '식사 → 술집');

      const notice = '술자리를 피하고 싶은 친구가 있어서 술집 대신 카페로 짰어요';
      final voting = _session(
        day(28, 18, 0),
        status: GroupStatus.voting,
        courseSlots: ['식사', '술집'],
        candidates: [_c('A', notice: notice), _c('B', notice: notice)],
      );
      expect(GroupService.courseLabelFor(voting), '식사 → 카페 (술집 대신)');

      // 2명 모임은 안내 글이 달라도('이번 코스는 …') 같은 줄
      final twoPeople = _session(
        day(28, 18, 0),
        status: GroupStatus.voting,
        courseSlots: ['식사', '술집'],
        candidates: [_c('A', notice: '이번 코스는 술집 대신 카페로 짰어요')],
      );
      expect(GroupService.courseLabelFor(twoPeople), '식사 → 카페 (술집 대신)');

      // 확정되면 확정 코스의 칸 (함께 고쳐 순서가 바뀐 것까지)
      final confirmed = _session(
        day(28, 18, 0),
        status: GroupStatus.confirmed,
        courseSlots: ['식사', '술집'],
        confirmedCandidateId: 'A',
        candidates: [_c('A', notice: notice, slots: ['카페', '식사'])],
      );
      expect(GroupService.courseLabelFor(confirmed), '카페 (술집 대신) → 식사');
    });

    test('술집을 그대로 짰으면 방장이 고른 구성 그대로 (카페 종류 포함)', () {
      final session = _session(
        day(28, 18, 0),
        status: GroupStatus.voting,
        courseSlots: ['식사', '카페', '술집'],
        // 2026-12-03: 카페 종류는 동네 카페 / 프랜차이즈
        cafeKind: '동네',
        candidates: [_c('A')],
      );
      expect(GroupService.courseLabelFor(session), '식사 → 동네 카페 → 술집');
    });
  });

  // G10 주인공 팝업(축하할 날 모임에만 저절로 뜨던 것)은 2026-12-08부터 모든 모임에서
  // 대기실 안 '주인공' 칸으로 한 번 묻는다 (test/honoree_prompt_test.dart)

  group('G11 마지막 응답 안내', () {
    test('이 응답으로 모두 응답했으면 후보를 만들고 있다고 알린다', () {
      final session = _session(day(28, 18, 0), scheduleSetAt: day(24, 9, 0), expected: 3);
      final all = [_m('a', done: true), _m('b', done: true), _m('c', done: true)];
      final step = GroupService.surveyStep(session, all, now: day(24, 10, 0));
      expect(step, SurveyStep.everyoneResponded);
      expect(submittedMessage(step), '모두 응답했어요. 코스를 만들고 있어요.');
    });

    test('아직 남은 사람이 있으면 전처럼', () {
      final session = _session(day(28, 18, 0), scheduleSetAt: day(24, 9, 0), expected: 3);
      final some = [_m('a', done: true), _m('b', done: true), _m('c')];
      final step = GroupService.surveyStep(session, some, now: day(24, 10, 0));
      expect(step, SurveyStep.waiting);
      expect(submittedMessage(step), '응답 완료! 모두 응답하면 코스를 보여드릴게요.');
    });

    test('마감이 지나 응답한 사람 기준으로 시작되면 그렇게 알린다', () {
      expect(submittedMessage(SurveyStep.deadlinePassed), contains('응답한 사람 기준으로 코스를 만들고 있어요'));
      expect(submittedMessage(SurveyStep.forcedEnd), contains('응답한 사람 기준으로 코스를 만들고 있어요'));
    });
  });

  group('G14 확정된 모임과 일정 삭제', () {
    final now = Kst.now();
    final today = DateTime(now.year, now.month, now.day);

    test("'참여 중인 모임'에 확정된 모임도 약속 날짜가 지나기 전까지 (진행 중인 모임 먼저)", () {
      final collecting = _session(today.add(const Duration(days: 3, hours: 18)), id: 'collecting');
      final confirmed = _session(today.add(const Duration(days: 1, hours: 18)), id: 'confirmed', status: GroupStatus.confirmed);
      final confirmedToday = _session(today.add(const Duration(hours: 23)), id: 'today', status: GroupStatus.confirmed);
      final past = _session(today.subtract(const Duration(hours: 6)), id: 'past', status: GroupStatus.confirmed);
      final cancelled = _session(today.add(const Duration(days: 2, hours: 18)), id: 'cancelled', status: GroupStatus.cancelled);
      final all = [confirmed, past, collecting, cancelled, confirmedToday];

      expect(GroupService.listedSessions(all).map((s) => s.id), ['collecting']);
      expect(
        GroupService.listedSessions(all, includeConfirmed: true).map((s) => s.id),
        ['collecting', 'confirmed', 'today'],
      );
    });

    test('일정을 지울 때 함께 지우는 코스: 내 것이고 모임 코스가 아닐 때만', () {
      expect(FirestoreService.isMySoloCourse({'userId': 'me'}, 'me'), isTrue);
      expect(FirestoreService.isMySoloCourse({'userId': 'me', 'groupSessionId': 's1'}, 'me'), isFalse);
      expect(FirestoreService.isMySoloCourse({'userId': 'host'}, 'me'), isFalse);
      expect(FirestoreService.isMySoloCourse(null, 'me'), isFalse);
    });
  });

  group('G7 마감 칸: 투표 마감은 응답 마감 10분 뒤부터', () {
    testWidgets('고를 수 있는 범위를 "…부터 …까지"로 보여 준다', (tester) async {
      final now = Kst.now();
      final base = DateTime(now.year, now.month, now.day).add(const Duration(days: 2));
      final earliest = base.add(const Duration(hours: 9, minutes: 10));
      final latest = base.add(const Duration(hours: 17, minutes: 50));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DeadlineSetting(
              title: '투표 마감 시간 설정',
              enabled: true,
              value: base.add(const Duration(hours: 12)),
              earliest: earliest,
              earliestLabel: voteEarliestLabel,
              latest: latest,
              latestLabel: voteLatestLabel,
              onNote: voteDeadlineOnNote,
              offNote: voteDeadlineOffNote,
              onChanged: (_, __) {},
            ),
          ),
        ),
      ));
      expect(find.textContaining('응답 마감 10분 뒤('), findsOneWidget);
      expect(find.textContaining('09:10)부터'), findsOneWidget);
      expect(find.textContaining('17:50(약속 10분 전)까지 고를 수 있어요'), findsOneWidget);
    });
  });
}

GroupMember _m(String id, {bool done = false, List<String>? votes, int round = 1}) => GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id,
      isHost: id == 'a',
      isCompleted: done,
      joinedAt: DateTime(2026, 11, 24),
      votes: votes ?? const [],
      voteRound: votes == null ? -1 : round,
    );

GroupCandidate _c(String id, {double minSatisfaction = 0.5, String notice = '', List<String>? slots}) => GroupCandidate(
      id: id,
      title: '$id 코스',
      stops: [
        for (final slot in slots ?? const ['식사', '카페'])
          GroupStop(category: slot, timeRange: '', name: '$id $slot', info: '', placeId: '$id$slot', placeUrl: ''),
      ],
      satisfaction: {'x': minSatisfaction, 'y': 0.9},
      score: 1,
      walkMinutes: 10,
      notice: notice,
    );

GroupSession _session(
  DateTime meeting, {
  String id = 's',
  GroupStatus status = GroupStatus.collecting,
  String? situation,
  DateTime? deadline,
  DateTime? scheduleSetAt,
  int expected = 2,
  DateTime? voteDeadline,
  bool voteDeadlineEnabled = true,
  String? honoreeId,
  List<String> courseSlots = const [],
  String? cafeKind,
  List<GroupCandidate> candidates = const [],
  String? confirmedCandidateId,
}) =>
    GroupSession(
      id: id,
      hostId: 'a',
      title: '모임',
      status: status,
      situation: situation,
      date: DateTime(meeting.year, meeting.month, meeting.day),
      startTime: TimeOfDay(hour: meeting.hour, minute: meeting.minute),
      durationHours: 3,
      meetingLocation: null,
      courseSlots: courseSlots,
      cafeKind: cafeKind,
      deadline: deadline,
      inviteCode: 'ABCDEF',
      honoreeId: honoreeId,
      expectedCount: expected,
      round: 1,
      voteDeadline: voteDeadline,
      voteDeadlineEnabled: voteDeadlineEnabled,
      candidates: candidates,
      confirmedCandidateId: confirmedCandidateId,
      scheduleSetAt: scheduleSetAt,
    );
