// 2026-11-26 모임 페르소나 시험(2~6명 16개 모임 + 투표·수정 요청 시뮬레이션)에서 찾아 고친 것
import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/screens/group_vote_section.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GroupCandidate _c(String id, Map<String, double> sat) => GroupCandidate(
      id: id,
      title: id,
      stops: const [],
      satisfaction: sat,
      score: sat.values.reduce((a, b) => a + b),
      walkMinutes: 5,
    );

GroupMember _m(String id, List<String>? votes, {int round = 1}) => GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id,
      isHost: id == 'a',
      isCompleted: true,
      joinedAt: DateTime(2026, 11, 26, 12),
      votes: votes ?? const [],
      voteRound: votes == null ? -1 : round,
    );

GroupSession _voting(int round, {DateTime? meeting, DateTime? editUntil, DateTime? scheduleSetAt}) {
  final at = meeting ?? DateTime(2026, 11, 28, 18);
  return GroupSession(
    id: 's',
    hostId: 'a',
    title: '모임',
    status: GroupStatus.voting,
    situation: '가벼운 모임',
    date: DateTime(at.year, at.month, at.day),
    startTime: TimeOfDay(hour: at.hour, minute: at.minute),
    durationHours: 3,
    meetingLocation: null,
    deadline: null,
    inviteCode: 'ABCDEF',
    expectedCount: 3,
    round: round,
    candidates: [
      _c('A', {'a': 0.6, 'b': 0.3, 'c': 0.3}),
      _c('B', {'a': 0.5, 'b': 0.4, 'c': 0.4}),
      _c('C', {'a': 0.4, 'b': 0.5, 'c': 0.2}),
    ],
    editRoundUntil: editUntil,
    scheduleSetAt: scheduleSetAt,
  );
}

KakaoPlace _place(String id, String name, String category, double x, double y) => KakaoPlace(
      id: id,
      name: name,
      categoryName: category,
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: x,
      y: y,
      distance: 0,
    );

void main() {
  final now = DateTime(2026, 11, 26, 12);

  group('투표: 새 후보는 두 번까지', () {
    final members = [_m('a', [voteNone]), _m('b', [voteNone]), _m('c', ['A'])];

    test('첫 묶음에서 다 별로예요가 많으면 새 후보', () {
      final r = GroupService.votingResult(_voting(1), members, now: now);
      expect(r.regenerate, isTrue);
    });

    test('세 번째(마지막) 묶음에서는 새 후보 없이 지금 후보 중에서 정한다', () {
      final last = _voting(3);
      final r = GroupService.votingResult(last, [for (final m in members) _m(m.userId, m.votes, round: 3)], now: now);
      expect(r.regenerate, isFalse);
      expect(r.best.id, 'A');
      expect(r.reason, contains('새 후보는 2번까지'));
    });

    test('남은 횟수와 마지막 묶음 표시', () {
      expect(_voting(1).newCandidatesLeft, 2);
      expect(_voting(2).newCandidatesLeft, 1);
      expect(_voting(3).newCandidatesLeft, 0);
      expect(_voting(2).isLastVoteRound, isFalse);
      expect(_voting(3).isLastVoteRound, isTrue);
    });

    test('방장이 투표를 마치면 다 별로예요가 많아도 다시 추천하지 않는다', () {
      final r = GroupService.votingResult(_voting(1), members, now: now, byHost: true);
      expect(r.regenerate, isFalse);
      expect(r.best.id, 'A');
      expect(r.reason, startsWith('방장이 투표를 마쳐서'));
    });

    // 2026-12-09 번개 모임은 시각으로 끝나지 않는다: 방장이 마치기 전 '다 별로예요'가 많으면 시간이 지나도 다시 추천하고,
    // 방장이 마치면 방장 문구로 정한다
    test('번개 모임: 시간이 지나도 시각 규칙 대신 다시 추천, 방장이 마치면 방장 문구', () {
      final meeting = DateTime(2026, 11, 28, 19);
      final flash = _voting(1, meeting: meeting, scheduleSetAt: DateTime(2026, 11, 28, 18, 45));
      expect(flash.isFlash, isTrue);
      final late = DateTime(2026, 11, 28, 18, 58);
      expect(GroupService.votingResult(flash, members, now: late).regenerate, isTrue);
      final byHost = GroupService.votingResult(flash, members, now: late, byHost: true);
      expect(byHost.regenerate, isFalse);
      expect(byHost.reason, startsWith('방장이 투표를 마쳐서'));
    });

    test('방장이 아무 표 없이 마치면 아무도 크게 아쉽지 않은 코스', () {
      final r = GroupService.votingResult(_voting(1), [_m('a', null), _m('b', null), _m('c', null)], now: now, byHost: true);
      expect(r.regenerate, isFalse);
      expect(r.best.id, 'B'); // 최저 만족도 0.4
      expect(r.reason, contains('표가 없어서'));
    });
  });

  group('투표 화면', () {
    Future<void> pump(WidgetTester tester, int round, String me) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GroupVoteSection(
              session: _voting(round),
              members: [_m('a', null), _m('b', null), _m('c', null)],
              myUserId: me,
              onSubmit: (_) async {},
            ),
          ),
        ),
      ));
    }

    testWidgets('첫 묶음: 다 별로예요 버튼과 남은 횟수, 방장에게만 투표 지금 마치기', (tester) async {
      await pump(tester, 1, 'a');
      expect(find.textContaining('다 별로예요 · 새 후보 받기'), findsOneWidget);
      expect(find.text('새 후보는 2번 더 받을 수 있어요'), findsOneWidget);
      expect(find.text('투표 지금 마치기'), findsOneWidget);
      await pump(tester, 1, 'b');
      expect(find.text('투표 지금 마치기'), findsNothing);
    });

    testWidgets('마지막 묶음: 다 별로예요 대신 마지막 후보 안내', (tester) async {
      await pump(tester, 3, 'b');
      expect(find.textContaining('다 별로예요'), findsNothing);
      expect(find.textContaining('마지막 후보예요'), findsOneWidget);
    });
  });

  group('수정 요청 반대 마감', () {
    test('새 요청을 올리면 그 요청도 30분을 온전히 받는다', () {
      final session = _voting(1, editUntil: now.add(const Duration(minutes: 5)));
      expect(GroupService.editRoundUntilFor(session, startRound: true, now: now), now.add(const Duration(minutes: 30)));
    });

    test('이미 더 늦은 마감이 있으면 그대로, 찬반만 할 때는 마감을 바꾸지 않는다', () {
      final later = now.add(const Duration(minutes: 40));
      final session = _voting(1, editUntil: later);
      expect(GroupService.editRoundUntilFor(session, startRound: true, now: now), later);
      expect(GroupService.editRoundUntilFor(_voting(1), startRound: false, now: now), isNull);
    });

    test('약속 시각은 넘기지 않는다', () {
      final meeting = now.add(const Duration(minutes: 20));
      final session = _voting(1, meeting: meeting);
      expect(GroupService.editRoundUntilFor(session, startRound: true, now: now), meeting);
    });
  });

  group('못 먹는 음식·시끄러운 곳', () {
    test('업종은 카페인데 이름이 베이커리면 밀가루를 못 먹는 사람에게서 뺀다', () {
      expect(CourseApiService.isExcludedName('비니베이커리', const ['밀가루']), isTrue);
      expect(CourseApiService.isExcludedName('스타벅스 성수역점', const ['밀가루']), isFalse);
      expect(CourseApiService.isExcludedName('비니베이커리', const ['갑각류']), isFalse);
    });

    test('볼링장도 시끄러운 곳', () {
      expect(CourseApiService.hitsAvoidWords('스포츠,레저 > 볼링장', const ['시끄러운 곳']), isTrue);
    });

    test('문구점(사무용품)은 활동 칸에 넣지 않는다', () {
      expect(CourseApiService.isActivityNoise(_place('s', '여의도대교문구', '가정,생활 > 문구,사무용품', 126.92, 37.52)), isTrue);
      expect(CourseApiService.isActivityNoise(_place('t', '성수 갤러리', '문화,예술 > 미술관', 127.05, 37.54)), isFalse);
    });
  });

  group('모두가 덜 아쉽게 한 칸 바꾸기 (GroupRecommendService.balance)', () {
    // 성수역 근처 (서로 200~400m)
    final korean = _place('k', '무녹', '음식점 > 한식 > 퓨전한식', 127.0560, 37.5446);
    final japanese = _place('j', '텐동식당', '음식점 > 일식 > 일식집', 127.0565, 37.5450);
    final arcade = _place('o', '럭키팝', '가정,생활 > 여가시설 > 오락실', 127.0580, 37.5440);
    final gallery = _place('g', '성수 갤러리', '문화,예술 > 미술관', 127.0585, 37.5445);
    const tastes = {
      'jihoon': MemberTaste(foods: ['일식', '양식'], activities: ['전시'], avoid: ['시끄러운 곳']),
      'minsu': MemberTaste(foods: ['한식', '분식'], activities: ['게임·오락']),
    };
    GroupCourseBuild build(List<GroupBuiltStop> stops) => GroupCourseBuild(
          stops: stops,
          title: '',
          summary: '',
          aiGenerated: true,
          alternatives: const {},
          options: {
            '식사': [AiCandidate(id: 'p1', place: korean, meters: 0), AiCandidate(id: 'p2', place: japanese, meters: 0)],
            '활동': [AiCandidate(id: 'p3', place: arcade, meters: 0), AiCandidate(id: 'p4', place: gallery, meters: 0)],
          },
        );

    double low(GroupCourseBuild b) {
      final stops = [
        for (final s in b.stops)
          (slot: s.slot, category: s.place.categoryName, name: s.place.name, price: null, busy: false, verified: ''),
      ];
      return tastes.values.map((t) => GroupRecommendService.memberSatisfaction(t, stops, walkMinutes: 5)).reduce((a, b) => a < b ? a : b);
    }

    test("'모두의 취향'이 한 사람에게 쏠렸으면 확인된 다른 후보로 바꿔 덜 맞는 사람을 올린다", () {
      final a = build([
        GroupBuiltStop(slot: '식사', place: korean, reason: '', verified: ''),
        GroupBuiltStop(slot: '활동', place: arcade, reason: '', verified: ''),
      ]);
      final out = GroupRecommendService.balance(
        [('A', a)],
        tastes: tastes,
        maxHopMeters: 1300,
        meeting: const SelectedLocation(displayName: '성수역', address: '', x: 127.0559, y: 37.5446),
      );
      final after = out.single.$2;
      expect(low(after), greaterThan(low(a) + 0.05));
      // 한식(민수)은 두고 시끄러운 오락실 대신 갤러리(지훈)로, 또는 일식으로 바꿔 한 사람에게 몰리지 않게
      expect(after.stops.map((s) => s.place.name), isNot(containsAll(['무녹', '럭키팝'])));
    });

    test('다른 후보가 쓴 곳이나 걷는 거리 밖의 곳으로는 바꾸지 않는다', () {
      final a = build([
        GroupBuiltStop(slot: '식사', place: korean, reason: '', verified: ''),
        GroupBuiltStop(slot: '활동', place: arcade, reason: '', verified: ''),
      ]);
      final b = build([
        GroupBuiltStop(slot: '식사', place: japanese, reason: '', verified: ''),
        GroupBuiltStop(slot: '활동', place: gallery, reason: '', verified: ''),
      ]);
      final out = GroupRecommendService.balance([('A', a), ('B', b)], tastes: tastes, maxHopMeters: 1300);
      final names = [for (final (_, x) in out) ...x.stops.map((s) => s.place.name)];
      expect(names.toSet().length, names.length); // 겹치지 않음
      final far = GroupRecommendService.balance([('A', a)], tastes: tastes, maxHopMeters: 50);
      expect(far.single.$2.stops.map((s) => s.place.name), ['무녹', '럭키팝']);
    });
  });
}
