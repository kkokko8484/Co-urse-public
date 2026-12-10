import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_reservation.dart';
import 'package:course_app/services/notification_service.dart';
import 'package:course_app/services/reservation_hint.dart';
import 'package:course_app/widgets/group_reservation_row.dart';
import 'package:course_app/widgets/reservation_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-07 모임 예약 담당 (docs/specs/reservation.md 4절)
final _now = DateTime(2026, 12, 7, 15, 0);

GroupStop _stop(String name, {String placeId = '', String verified = ''}) => GroupStop(
      category: '활동',
      timeRange: '14:00~15:30',
      name: name,
      info: '방탈출카페 · 서울 마포구 서교동 1',
      placeId: placeId,
      placeUrl: 'http://place.map.kakao.com/$placeId',
      x: 126.92,
      y: 37.55,
      verified: verified,
    );

final _escape = _stop('셜록홈즈 방탈출', placeId: '111', verified: '예약제 업종 · 최근 3개월 블로그 12개(협찬 제외)');
final _diner = _stop('홍대 국밥', placeId: '222', verified: '비싼 편 · 예약 후기 많음');
final _cafe = _stop('동네 카페', placeId: '333', verified: '최근 3개월 블로그 5개');

GroupSession _session({
  GroupStatus status = GroupStatus.confirmed,
  DateTime? date,
  Map<String, GroupReservation> reservations = const {},
  String hostId = 'host',
}) =>
    GroupSession(
      id: 's1',
      hostId: hostId,
      title: '토요일 모임',
      status: status,
      situation: null,
      date: date ?? DateTime(2026, 12, 12),
      startTime: const TimeOfDay(hour: 14, minute: 0),
      durationHours: 4,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      candidates: [
        GroupCandidate(
          id: 'c1',
          title: '홍대 방탈출 코스',
          stops: [_escape, _diner, _cafe],
          satisfaction: const {},
          score: 0,
          walkMinutes: 10,
        ),
      ],
      confirmedCandidateId: 'c1',
      reservations: reservations,
    );

class _FakeStore implements ReservationStore {
  final calls = <String>[];
  ReservationClaim claimResult = ReservationClaim.ok;
  bool markResult = true;
  Object? error;

  @override
  Future<ReservationClaim> claim(String sessionId, GroupStop stop, {required String nickname, bool takeOver = false}) async {
    calls.add('claim:$sessionId:${stop.reservationKey}:$nickname:$takeOver');
    if (error != null) throw error!;
    return claimResult;
  }

  @override
  Future<bool> mark(String sessionId, GroupStop stop, {required bool done}) async {
    calls.add('mark:${stop.reservationKey}:$done');
    if (error != null) throw error!;
    return markResult;
  }

  @override
  Future<bool> release(String sessionId, GroupStop stop) async {
    calls.add('release:${stop.reservationKey}');
    if (error != null) throw error!;
    return true;
  }
}

void main() {
  group('예약 담당 값', () {
    test('모임 문서 값 읽기: 맡은 사람이 없는 값·이상한 값은 버린다', () {
      final map = GroupReservation.mapOf({
        '111': {'userId': 'u1', 'nickname': '민수', 'place': '셜록홈즈 방탈출', 'status': 'done'},
        '222': {'userId': 'u2', 'nickname': '지은', 'place': '홍대 국밥', 'status': 'doing'},
        '333': {'nickname': '이름만'},
        '444': 'x',
        '555': null,
      });
      expect(map.keys, ['111', '222']);
      expect(map['111']!.done, isTrue);
      expect(map['222']!.done, isFalse);
      expect(GroupReservation.mapOf(null), isEmpty);
      expect(GroupReservation.mapOf('x'), isEmpty);
      expect(GroupReservation.mapOf(const []), isEmpty);
    });

    test('저장 값과 한 줄 문장 (내 것이면 "내가")', () {
      const doing = GroupReservation(userId: 'u1', nickname: '민수', place: '셜록홈즈 방탈출');
      expect(doing.toMap(), {'userId': 'u1', 'nickname': '민수', 'place': '셜록홈즈 방탈출', 'status': 'doing'});
      expect(doing.statusText('u1'), '내가 예약하기로 했어요');
      expect(doing.statusText('u2'), '민수님이 예약하기로 했어요');
      expect(doing.statusText(null), '민수님이 예약하기로 했어요');
      const done = GroupReservation(userId: 'u1', nickname: '', place: '', done: true);
      expect(done.toMap()['status'], 'done');
      expect(done.statusText('u1'), '✓ 내가 예약했어요');
      expect(done.statusText('u9'), '✓ 참여자님이 예약했어요');
      expect(done.isMine(''), isFalse);
    });

    test('장소 키: 카카오 장소 id, 없으면 이름', () {
      expect(_escape.reservationKey, '111');
      expect(_stop('이름만 있는 곳').reservationKey, 'name_이름만 있는 곳');
      const r = GroupReservation(userId: 'u1', nickname: '민수', place: '셜록홈즈 방탈출');
      final session = _session(reservations: {'111': r});
      expect(session.reservationOf(_escape), same(r));
      expect(session.reservationOf(_diner), isNull);
    });

    test('담당을 보여 줄 곳: 확정 코스의 예약 필수·추천인 곳만, 약속이 시작됐으면 없다', () {
      final spots = GroupReservationRow.stopsOf(_session(), _now);
      expect([for (final (stop, _) in spots) stop.name], ['셜록홈즈 방탈출', '홍대 국밥']);
      expect(spots.first.$2.isMust, isTrue);
      expect(spots.last.$2.isMust, isFalse);
      expect(GroupReservationRow.stopsOf(_session(status: GroupStatus.voting), _now), isEmpty);
      // 약속 당일 14시가 지났으면 없다
      expect(GroupReservationRow.stopsOf(_session(date: DateTime(2026, 12, 7)), _now), isEmpty);
      expect(GroupReservationRow.stopsOf(_session(date: DateTime(2026, 12, 7)), DateTime(2026, 12, 7, 13, 59)), hasLength(2));
    });

    test('주소: 장소 정보 줄의 "분류 · 주소"에서', () {
      expect(GroupReservationRow.addressOf(_escape), '서울 마포구 서교동 1');
      expect(
        GroupReservationRow.addressOf(const GroupStop(
          category: '식사',
          timeRange: '',
          name: 'a',
          info: '주소 없음',
          placeId: '',
          placeUrl: '',
        )),
        '',
      );
    });
  });

  group('예약 담당 줄', () {
    Future<_FakeStore> pump(
      WidgetTester tester, {
      Map<String, GroupReservation> reservations = const {},
      String? me = 'u1',
      String hostId = 'host',
      _FakeStore? store,
    }) async {
      final fake = store ?? _FakeStore();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: GroupReservationRow(
            session: _session(reservations: reservations, hostId: hostId),
            stop: _escape,
            hint: ReservationHint.ofVerified(_escape.verified)!,
            myUserId: me,
            myNickname: '민수',
            store: fake,
          ),
        ),
      ));
      return fake;
    }

    testWidgets('아무도 안 맡았으면 [내가 예약할게요] → 맡고 바로 예약 안내 창', (tester) async {
      final store = await pump(tester);
      expect(find.text('예약 필수'), findsOneWidget);
      expect(find.text('아직 맡은 사람이 없어요'), findsOneWidget);
      await tester.tap(find.text('내가 예약할게요'));
      await tester.pumpAndSettle();
      expect(store.calls, ['claim:s1:111:민수:false']);
      expect(find.text('네이버 지도에서 예약하기'), findsOneWidget);
    });

    testWidgets('그 사이 다른 사람이 맡았으면 알리고 창은 안 연다', (tester) async {
      final store = _FakeStore()..claimResult = ReservationClaim.taken;
      await pump(tester, store: store);
      await tester.tap(find.text('내가 예약할게요'));
      await tester.pumpAndSettle();
      expect(find.text('방금 다른 사람이 맡았어요.'), findsOneWidget);
      expect(find.text('네이버 지도에서 예약하기'), findsNothing);
    });

    testWidgets('내가 하기로 했으면 [예약 완료] [예약하러 가기] [그만두기]', (tester) async {
      final store = await pump(tester, reservations: {
        '111': const GroupReservation(userId: 'u1', nickname: '민수', place: '셜록홈즈 방탈출'),
      });
      expect(find.text('내가 예약하기로 했어요'), findsOneWidget);
      expect(find.text('내가 예약할게요'), findsNothing);
      await tester.tap(find.text('예약 완료'));
      await tester.pumpAndSettle();
      expect(store.calls, ['mark:111:true']);
      expect(find.text('예약했다고 표시했어요. 모두에게 보여요.'), findsOneWidget);

      await tester.tap(find.text('그만두기'));
      await tester.pump();
      expect(store.calls.last, 'release:111');

      await tester.tap(find.text('예약하러 가기'));
      await tester.pumpAndSettle();
      expect(find.text('카카오맵에서 보기'), findsOneWidget);
    });

    testWidgets('내가 예약했으면 표시와 [완료 취소]만', (tester) async {
      final store = await pump(tester, reservations: {
        '111': const GroupReservation(userId: 'u1', nickname: '민수', place: '셜록홈즈 방탈출', done: true),
      });
      expect(find.text('✓ 내가 예약했어요'), findsOneWidget);
      expect(find.text('예약 완료'), findsNothing);
      await tester.tap(find.text('완료 취소'));
      await tester.pump();
      expect(store.calls, ['mark:111:false']);
    });

    testWidgets('다른 사람이 맡았으면 누가 맡았는지만, 방장은 [내가 대신 할게요]', (tester) async {
      const other = {'111': GroupReservation(userId: 'u2', nickname: '지은', place: '셜록홈즈 방탈출')};
      await pump(tester, reservations: other);
      expect(find.text('지은님이 예약하기로 했어요'), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(ElevatedButton), findsNothing);

      final store = await pump(tester, reservations: other, hostId: 'u1');
      await tester.tap(find.text('내가 대신 할게요'));
      await tester.pumpAndSettle();
      expect(find.text('대신 예약할까요?'), findsOneWidget);
      await tester.tap(find.text('대신 할게요'));
      await tester.pumpAndSettle();
      expect(store.calls, ['claim:s1:111:민수:true']);
    });

    testWidgets('다른 사람이 예약을 마쳤으면 방장도 버튼 없이 표시만', (tester) async {
      await pump(tester, hostId: 'u1', reservations: {
        '111': const GroupReservation(userId: 'u2', nickname: '지은', place: '셜록홈즈 방탈출', done: true),
      });
      expect(find.text('✓ 지은님이 예약했어요'), findsOneWidget);
      expect(find.text('내가 대신 할게요'), findsNothing);
    });

    testWidgets('로그인 정보가 없으면 버튼 없이 표시만', (tester) async {
      await pump(tester, me: null);
      expect(find.text('아직 맡은 사람이 없어요'), findsOneWidget);
      expect(find.text('내가 예약할게요'), findsNothing);
      // 표시를 누르면 예약 안내는 볼 수 있다
      await tester.tap(find.byType(ReservationChip));
      await tester.pumpAndSettle();
      expect(find.text('네이버 지도에서 예약하기'), findsOneWidget);
    });

    testWidgets('저장이 실패하면 알리고 버튼을 다시 쓸 수 있다', (tester) async {
      final store = _FakeStore()..error = Exception('끊김');
      await pump(tester, store: store);
      await tester.tap(find.text('내가 예약할게요'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('네이버 지도에서 예약하기'), findsNothing);
      final button = tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '내가 예약할게요'));
      expect(button.onPressed, isNotNull);
    });
  });

  group('앱 안 알림', () {
    GroupMember me() => GroupMember(
          sessionId: 's1',
          userId: 'u1',
          nickname: '민수',
          isHost: false,
          isCompleted: true,
          joinedAt: _now,
        );

    List<String> titles(GroupSession s, {DateTime? now}) =>
        [for (final n in NotificationService.fromGroups([(s, me())], now ?? _now)) n.title];

    test('예약 필수인데 아무도 안 맡았으면 맡아 달라고 (추천만인 곳은 조용히)', () {
      final n = NotificationService.fromGroups([(_session(), me())], _now);
      final needed = n.where((x) => x.title == '예약할 곳이 있어요').toList();
      expect(needed, hasLength(1));
      expect(needed.single.body, '토요일 모임 · 셜록홈즈 방탈출 · 예약하고 가야 하는 곳이에요. 누가 할지 정해 주세요');
      expect(needed.single.id, 'g:s1:reserve-needed:111');
    });

    test('다른 사람이 예약을 마치면 알리고, 내가 한 건 알리지 않는다', () {
      final byOther = _session(reservations: {
        '111': const GroupReservation(userId: 'u2', nickname: '지은', place: '셜록홈즈 방탈출', done: true),
      });
      final n = NotificationService.fromGroups([(byOther, me())], _now);
      expect(n.where((x) => x.title == '예약을 마쳤어요').single.body, '토요일 모임 · 지은님이 셜록홈즈 방탈출 예약을 마쳤어요');
      expect(titles(byOther), isNot(contains('예약할 곳이 있어요')));

      final byMe = _session(reservations: {
        '111': const GroupReservation(userId: 'u1', nickname: '민수', place: '셜록홈즈 방탈출', done: true),
      });
      expect(titles(byMe), isNot(contains('예약을 마쳤어요')));
      // 하기로만 했으면 '맡아 달라'도 '마쳤어요'도 없다
      final doing = _session(reservations: {
        '111': const GroupReservation(userId: 'u2', nickname: '지은', place: '셜록홈즈 방탈출'),
      });
      expect(titles(doing), isNot(contains('예약할 곳이 있어요')));
      expect(titles(doing), isNot(contains('예약을 마쳤어요')));
    });

    test('약속이 시작됐으면 예약 알림은 없다', () {
      expect(titles(_session(), now: DateTime(2026, 12, 12, 14, 0)), ['코스가 확정됐어요']);
    });
  });
}
