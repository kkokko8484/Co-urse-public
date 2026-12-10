import 'package:course_app/models/group.dart';
import 'package:course_app/screens/group_vote_section.dart';
import 'package:course_app/services/group_service.dart';
import 'package:course_app/utils/kst.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-11-26
/// - 모임 투표에서 모두 투표했는데 과반이 없으면, 투표 영역 위쪽 안내 상자 대신 팝업으로 알린다
/// (같은 날 넣은 '분위기는 하나만' 테스트는 2026-12-03 분위기를 칸별 자리 조건으로 바꿔서 test/place_conditions_test.dart로 옮겼다)
void main() {
  /// 작은 휴대폰 화면 (넘치면 테스트가 실패한다)
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  group('과반이 없어요: 기다리는 중인지', () {
    final meeting = Kst.now().add(const Duration(days: 2));

    test('모두 투표했는데 과반이 없으면 기다리는 중', () {
      final session = _session(meeting);
      expect(GroupService.isWaitingForMajority(session, _split), isTrue);
    });

    test('아직 투표하지 않은 사람이 있으면 아니다', () {
      final members = [_m('a', votes: ['A']), _m('b', votes: ['B']), _m('c')];
      expect(GroupService.isWaitingForMajority(_session(meeting), members), isFalse);
    });

    test("과반 코스가 있거나 '다 별로예요'가 과반이면 아니다 (바로 정해진다)", () {
      final majority = [_m('a', votes: ['A']), _m('b', votes: ['A', 'B']), _m('c', votes: ['C'])];
      expect(GroupService.isWaitingForMajority(_session(meeting), majority), isFalse);
      final none = [_m('a', votes: [voteNone]), _m('b', votes: [voteNone]), _m('c', votes: ['C'])];
      expect(GroupService.isWaitingForMajority(_session(meeting), none), isFalse);
    });

    test('설문을 안 내고 투표도 안 한 사람은 기다리지 않는다 (투표 대상만 센다)', () {
      final members = [..._split, _m('late', done: false)];
      expect(GroupService.isWaitingForMajority(_session(meeting), members), isTrue);
    });

    test('기다리는 10분이 지났거나 투표 마감이 지났으면 곧 정해지니 아니다', () {
      final now = Kst.now();
      final stalled = _session(meeting, stalledAt: now.subtract(const Duration(minutes: 5)));
      expect(GroupService.isWaitingForMajority(stalled, _split, now: now), isTrue);
      expect(
        GroupService.isWaitingForMajority(stalled, _split, now: now.add(const Duration(minutes: 6))),
        isFalse,
      );

      final closed = _session(meeting, voteDeadline: now.subtract(const Duration(minutes: 1)));
      expect(GroupService.isWaitingForMajority(closed, _split, now: now), isFalse);
    });

    test('투표 중이 아니면 아니다', () {
      expect(GroupService.isWaitingForMajority(_session(meeting, status: GroupStatus.confirmed), _split), isFalse);
    });
  });

  group('과반이 없어요 팝업', () {
    final meeting = Kst.now().add(const Duration(days: 2));
    late ValueNotifier<(GroupSession?, List<GroupMember>)> state;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      state = ValueNotifier((_session(meeting), _partly));
    });

    Future<void> pumpLobby(WidgetTester tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: ValueListenableBuilder<(GroupSession?, List<GroupMember>)>(
            valueListenable: state,
            builder: (_, s, __) => VoteStallPopup(
              session: s.$1,
              members: s.$2,
              child: const Center(child: Text('대기실')),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> change(WidgetTester tester, GroupSession? session, List<GroupMember> members) async {
      state.value = (session, members);
      await tester.pumpAndSettle();
    }

    final popupTitle = find.text('과반이 없어요');

    testWidgets('마지막 사람이 투표해 과반이 없으면 팝업이 뜨고, 확인을 누르면 닫히고 다시 뜨지 않는다', (tester) async {
      await pumpLobby(tester);
      expect(popupTitle, findsNothing);

      await change(tester, _session(meeting), _split);
      expect(popupTitle, findsOneWidget);
      expect(find.textContaining('다른 코스도 괜찮으면 더 골라 주세요'), findsOneWidget);
      // 자동으로 정하는 시각을 아직 모르면 '10분 안에'
      expect(find.textContaining('10분 안에 과반이 없으면 가장 많이 고른 코스로 정해요'), findsOneWidget);

      await tapText(tester, '확인');
      expect(popupTitle, findsNothing);
      expect(find.text('대기실'), findsOneWidget);

      // 누가 표를 바꿔도 그대로 과반이 없으면 같은 라운드에는 다시 띄우지 않는다
      final changed = [..._split.take(2), _m('c', votes: [voteNone])];
      expect(GroupService.isWaitingForMajority(_session(meeting), changed), isTrue);
      await change(tester, _session(meeting), changed);
      expect(popupTitle, findsNothing);

      // 대기실을 다시 열어도 (이 기기에서 이미 봤으면) 다시 띄우지 않는다
      await pumpLobby(tester);
      expect(popupTitle, findsNothing);
    });

    testWidgets('새 후보(다음 라운드)에서 또 과반이 없으면 다시 뜬다', (tester) async {
      await pumpLobby(tester);
      await change(tester, _session(meeting), _split);
      await tapText(tester, '확인');

      await change(tester, _session(meeting, round: 2), _split2);
      expect(popupTitle, findsOneWidget);
    });

    testWidgets('자동으로 정하는 시각을 알게 되면 팝업 글이 그 시각으로 바뀐다 (주인공이 있으면 주인공 표 먼저)', (tester) async {
      await pumpLobby(tester);
      await change(tester, _session(meeting, honoreeId: 'a'), _split);
      expect(find.textContaining('10분 안에'), findsOneWidget);

      final stalledAt = Kst.now();
      await change(tester, _session(meeting, honoreeId: 'a', stalledAt: stalledAt), _split);
      final at = formatDeadline(stalledAt.add(GroupSession.voteStallGrace));
      expect(find.textContaining('$at 과반이 없으면 가장 많이 고른 코스로 정해요'), findsOneWidget);
      expect(find.textContaining('같은 표면 주인공이 고른 코스, 그다음 아무도 크게 아쉽지 않은 코스'), findsOneWidget);
      expect(find.textContaining('10분 안에'), findsNothing);
    });

    testWidgets('떠 있는 동안 누가 표를 바꿔 과반이 나오면 팝업이 저절로 닫힌다', (tester) async {
      await pumpLobby(tester);
      await change(tester, _session(meeting), _split);
      expect(popupTitle, findsOneWidget);

      // 누군가 표를 바꿔 과반이 나옴
      await change(tester, _session(meeting), [..._split.take(2), _m('c', votes: ['A'])]);
      expect(popupTitle, findsNothing);
      expect(find.text('대기실'), findsOneWidget);
    });

    testWidgets('떠 있는 동안 확정(투표 끝)되거나 모임이 사라져도 닫힌다', (tester) async {
      await pumpLobby(tester);
      await change(tester, _session(meeting), _split);
      expect(popupTitle, findsOneWidget);
      await change(tester, _session(meeting, status: GroupStatus.confirmed), _split);
      expect(popupTitle, findsNothing);

      await change(tester, _session(meeting, round: 2), _split2);
      expect(popupTitle, findsOneWidget);
      await change(tester, null, _split2);
      expect(popupTitle, findsNothing);
    });

    testWidgets('다른 화면(후보 자세히 보기 등)이 위에 있으면 대기실로 돌아왔을 때 뜬다', (tester) async {
      await pumpLobby(tester);
      Navigator.of(tester.element(find.text('대기실'))).push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('자세히 보기'))),
      );
      await tester.pumpAndSettle();

      await change(tester, _session(meeting), _split);
      expect(popupTitle, findsNothing);
      expect(find.text('자세히 보기'), findsOneWidget);

      Navigator.of(tester.element(find.text('자세히 보기'))).pop();
      await tester.pumpAndSettle();
      expect(popupTitle, findsOneWidget);
    });

    testWidgets('투표 영역 위쪽에는 더 이상 과반 안내 상자가 없다', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GroupVoteSection(
              session: _session(meeting),
              members: _split,
              myUserId: 'a',
              onSubmit: (_) async {},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('괜찮은 코스를 모두 골라 주세요'), findsOneWidget);
      expect(find.textContaining('과반이 없어요'), findsNothing);
    });
  });
}

/// 세 명 모두 투표했는데 코스마다 1표씩 (과반 없음)
final _split = [_m('a', votes: ['A']), _m('b', votes: ['B']), _m('c', votes: ['C'])];

/// 2라운드에서 과반 없음
final _split2 = [
  _m('a', votes: ['A'], round: 2),
  _m('b', votes: ['B'], round: 2),
  _m('c', votes: ['C'], round: 2),
];

/// 아직 한 명이 투표하지 않음
final _partly = [_m('a', votes: ['A']), _m('b', votes: ['B']), _m('c')];

GroupMember _m(String id, {bool done = true, List<String>? votes, int round = 1}) => GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id,
      isHost: id == 'a',
      isCompleted: done,
      joinedAt: DateTime(2026, 11, 24),
      votes: votes ?? const [],
      voteRound: votes == null ? -1 : round,
    );

GroupCandidate _c(String id) => GroupCandidate(
      id: id,
      title: '$id 코스',
      stops: [
        for (final slot in const ['식사', '카페'])
          GroupStop(category: slot, timeRange: '18:00 ~ 19:00', name: '$id $slot', info: '', placeId: '$id$slot', placeUrl: ''),
      ],
      satisfaction: const {'a': 0.9, 'b': 0.6},
      score: 1,
      walkMinutes: 10,
    );

GroupSession _session(
  DateTime meeting, {
  GroupStatus status = GroupStatus.voting,
  int round = 1,
  String? honoreeId,
  DateTime? stalledAt,
  DateTime? voteDeadline,
}) =>
    GroupSession(
      id: 's',
      hostId: 'a',
      title: '모임',
      status: status,
      situation: null,
      date: DateTime(meeting.year, meeting.month, meeting.day),
      startTime: TimeOfDay(hour: meeting.hour, minute: meeting.minute),
      durationHours: 3,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      honoreeId: honoreeId,
      expectedCount: 3,
      round: round,
      voteDeadline: voteDeadline,
      candidates: [_c('A'), _c('B'), _c('C')],
      voteStalledRound: stalledAt == null ? null : round,
      voteStalledAt: stalledAt,
    );
