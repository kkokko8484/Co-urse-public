import 'package:course_app/models/group.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/services/group_service.dart';
import 'package:course_app/services/weather_service.dart';
import 'package:course_app/utils/kst.dart';
import 'package:course_app/widgets/deadline_setting.dart';
import 'package:course_app/widgets/invite_code_card.dart';
import 'package:course_app/widgets/meeting_info_card.dart';
import 'package:course_app/widgets/situation_description.dart';
import 'package:course_app/widgets/survey_wait_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08 모임 만들기·대기실 가독성 B안: 마감은 요약 상자로, 대기실은 마감 상자 한 줄 + 안내 띠 + 작은 초대 상자.

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
    );

GroupSession _session({
  DateTime? date,
  DateTime? deadline,
  DateTime? voteDeadline,
  bool voteOn = true,
  int expected = 2,
  GroupStatus status = GroupStatus.collecting,
}) =>
    GroupSession(
      id: 's',
      hostId: 'h',
      title: '12/10 광화문 모임',
      status: status,
      situation: '평소처럼 편하게',
      date: date ?? DateTime(2026, 12, 10),
      startTime: const TimeOfDay(hour: 18, minute: 0),
      durationHours: 4,
      meetingLocation: const SelectedLocation(displayName: '광화문', address: '서울 종로구', x: 126.977, y: 37.571),
      deadline: deadline,
      voteDeadline: voteDeadline,
      voteDeadlineEnabled: voteOn,
      inviteCode: '57YT7H',
      expectedCount: expected,
    );

GroupMember _member(String id, {bool done = false}) => GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id,
      isHost: id == 'h',
      isCompleted: done,
      joinedAt: DateTime(2026, 12, 8, 17),
    );

void main() {
  // 12/8(화) 17:12, 약속 12/10(목) 18:00 (스크린샷과 같은 모임)
  final now = DateTime(2026, 12, 8, 17, 12);
  final deadline = DateTime(2026, 12, 9, 9);
  final voteDeadline = DateTime(2026, 12, 10, 9);

  group('대기실 마감 상자·안내 띠 문구 (SurveyWaitInfo)', () {
    test('보통: 마감 시각 | 응답 수, 띠는 모두 응답하면 바로, 창에는 규칙 세 줄', () {
      final info = SurveyWaitInfo.of(
        _session(deadline: deadline, voteDeadline: voteDeadline),
        [_member('h')],
        now: now,
      );
      expect(info.title, '내일 09:00 마감');
      expect(info.count, '응답 0/2명');
      expect(info.banner, '모두 응답하면 AI가 바로 코스를 짜요');
      expect([for (final r in info.rules) r.title], [
        '2명이 모두 응답하면 바로',
        '내일 09:00까지 다 안 모이면',
        '코스가 나오면 12/10(목) 09:00까지',
      ]);
      expect(info.rules[1].body, '응답한 사람(2명 이상) 기준으로 짜요');
      expect(info.rules[2].body, '좋아요·수정 요청을 받아 코스를 확정해요');
    });

    test('응답 마감을 껐으면 안전장치(약속 1시간 30분 전)가 마감, 아무도 없으면 취소된다고 알린다', () {
      final info = SurveyWaitInfo.of(_session(voteDeadline: voteDeadline), [_member('h')], now: now);
      expect(info.title, '12/10(목) 16:30 마감');
      expect(info.rules[1].title, '12/10(목) 16:30(약속 1시간 30분 전)에는');
      expect(info.rules[1].body, contains('아무도 응답하지 않으면 모임이 취소돼요'));
    });

    test('방장 마감이 안전장치보다 늦으면 그 마감에 응답한 사람 기준으로 (G7)', () {
      final late = DateTime(2026, 12, 10, 17);
      final info = SurveyWaitInfo.of(_session(deadline: late, voteDeadline: DateTime(2026, 12, 10, 17, 30)), [_member('h')], now: now);
      expect(info.title, '12/10(목) 17:00 마감');
      expect(info.rules[1].title, '12/10(목) 17:00에는');
      expect(info.rules[1].body, startsWith('다 모이지 않아도 응답한 사람 기준으로 짜요'));
    });

    test('방장 마감이 지났으면: 한 명만 더 (아무도 없으면 두 명이)', () {
      final after = DateTime(2026, 12, 9, 10);
      final session = _session(deadline: deadline, voteDeadline: voteDeadline);
      final one = SurveyWaitInfo.of(session, [_member('h', done: true), _member('a')], now: after);
      expect(one.title, '마감이 지났어요');
      expect(one.count, '응답 1/2명');
      expect(one.banner, '한 명만 더 응답하면 바로 코스를 짜요');
      expect(one.rules[1].title, '마감이 지났어요');

      final none = SurveyWaitInfo.of(session, [_member('h'), _member('a')], now: after);
      expect(none.banner, '두 명이 응답하면 바로 코스를 짜요');
    });

    test('예상보다 많이 들어오면 들어온 친구가 모두 응답할 때까지 (응답 수는 들어온 사람 기준)', () {
      final info = SurveyWaitInfo.of(
        _session(deadline: deadline, voteDeadline: voteDeadline),
        [_member('h', done: true), _member('a', done: true), _member('b')],
        now: now,
      );
      expect(info.count, '응답 2/3명');
      expect(info.banner, '들어온 친구가 모두 응답하면 바로 코스를 짜요');
      expect(info.rules.first.title, '들어온 친구가 모두 응답하면 바로');
    });

    test('의견 마감을 껐으면 약속 30분 전까지 의견을 받는다', () {
      final info = SurveyWaitInfo.of(_session(deadline: deadline, voteOn: false), [_member('h')], now: now);
      expect(info.rules[2].title, '코스가 나오면 12/10(목) 17:30(약속 30분 전)까지');
    });
  });

  testWidgets('마감 상자 한 줄 + 안내 띠, 띠를 누르면 규칙 창', (tester) async {
    final today = Kst.now();
    final day = DateTime(today.year, today.month, today.day).add(const Duration(days: 4));
    final due = DateTime(day.year, day.month, day.day - 1, 9);
    await tester.pumpWidget(_wrap(SurveyWaitSection(
      session: _session(date: day, deadline: due, voteDeadline: DateTime(day.year, day.month, day.day, 9)),
      members: [_member('h')],
    )));
    expect(find.text('${formatDeadlineShort(due)} 마감'), findsOneWidget);
    expect(find.text('응답 0/2명'), findsOneWidget);
    expect(find.text(SurveyWaitRulesSheet.title), findsNothing);

    await tester.tap(find.text('모두 응답하면 AI가 바로 코스를 짜요'));
    await tester.pumpAndSettle();
    expect(find.text(SurveyWaitRulesSheet.title), findsOneWidget);
    expect(find.text('2명이 모두 응답하면 바로'), findsOneWidget);
    expect(find.text('${formatDeadlineShort(due)}까지 다 안 모이면'), findsOneWidget);
  });

  testWidgets('초대 상자: 코드 가운데, 아래 한 줄에 [복사] [카카오톡] [문자], 설명 줄은 없다', (tester) async {
    var kakao = 0, sms = 0, copy = 0;
    await tester.pumpWidget(_wrap(InviteCodeCard(
      code: '57YT7H',
      onKakao: () => kakao++,
      onSms: () => sms++,
      onCopy: () => copy++,
    )));
    expect(find.text('57YT7H'), findsOneWidget);
    expect(find.textContaining('카카오톡이 열리면'), findsNothing);

    await tester.tap(find.text('복사'));
    await tester.tap(find.text('카카오톡'));
    await tester.tap(find.text('문자'));
    expect((kakao, sms, copy), (1, 1, 1));
  });

  testWidgets('모임 만들기 마감 요약 상자: 두 줄 + [바꾸기], 꺼 둔 마감은 마감 없음, 문제는 빨간 글자', (tester) async {
    var taps = 0;
    Widget summary({String? error}) => _wrap(DeadlineSummary(
          rows: [('응답 마감', deadline), ('의견 마감', null)],
          note: '약속 시간에 맞춰 정해 뒀어요',
          error: error,
          onTap: () => taps++,
        ));
    await tester.pumpWidget(summary());
    expect(find.text('12월 9일 (수) 09:00'), findsOneWidget);
    expect(find.text('마감 없음'), findsOneWidget);
    expect(find.text('약속 시간에 맞춰 정해 뒀어요'), findsOneWidget);
    await tester.tap(find.text('바꾸기'));
    expect(taps, 1);

    await tester.pumpWidget(summary(error: '응답 마감이 이미 지났어요'));
    expect(find.text('응답 마감이 이미 지났어요'), findsOneWidget);
    expect(find.text('약속 시간에 맞춰 정해 뒀어요'), findsNothing);
  });

  testWidgets('모임 만들기 상황 뜻은 회색 한 줄 (상자·상황 이름 없이)', (tester) async {
    await tester.pumpWidget(_wrap(const SituationDescription(situation: '평소처럼 편하게', plain: true)));
    expect(find.text('특별한 일 없이 편하게 만나는 날'), findsOneWidget);
    expect(find.byIcon(Icons.info_outline_rounded), findsNothing);
  });

  group('응답 모으는 대기실의 약속 정보', () {
    tearDown(() => WeatherService.fake = null);

    testWidgets('접으면 마감 배지가 없고, [자세히]로 펴도 없다 (마감은 마감 상자에)', (tester) async {
      WeatherService.fake = (lat, lng, f, t) => null;
      final session = _session(deadline: deadline, voteDeadline: voteDeadline);
      await tester.pumpWidget(_wrap(MeetingInfoCard(session: session, compact: true, onEdit: () {})));
      await tester.pumpAndSettle();
      expect(find.text('12월 10일 (목) 18:00 ~ 22:00'), findsOneWidget);
      expect(find.textContaining('취향 응답 마감'), findsNothing);

      await tester.tap(find.text('자세히'));
      await tester.pumpAndSettle();
      expect(find.text('약속 정보'), findsOneWidget);
      expect(find.text('수정'), findsOneWidget);
      expect(find.textContaining('취향 응답 마감'), findsNothing);
    });

    testWidgets('접지 않는 카드는 전처럼 마감 배지', (tester) async {
      WeatherService.fake = (lat, lng, f, t) => null;
      await tester.pumpWidget(_wrap(MeetingInfoCard(session: _session(deadline: deadline, voteDeadline: voteDeadline))));
      await tester.pumpAndSettle();
      expect(find.textContaining('취향 응답 마감'), findsOneWidget);
    });
  });
}
