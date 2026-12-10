// 대기실 '우리 코스' 의견 받기 영역 (lib/screens/group_opinion_section.dart).
// 2026-12-07 'AI에게 수정 요청하기 → 마감에 한 번에 합치기': 칸마다 [이 칸 바꾸기] 대신 코스 아래 버튼 하나,
// 말로 요청(1인 3개·한 칸 하나), 장소는 보여 주지 않음, 결과는 이름 없이.
// 2026-12-08 B안: 요청은 AI가 묻고 칩으로 답한다 (말로 해도 칩으로 확인받는다). 결과는 내 요청을 맨 위에 이유까지.
// 2026-12-08 가독성 C안: 마감 상자 한 줄, 흩어진 안내는 'AI가 이렇게 짠 이유' 띠 하나 + 창, 카드엔 배지만.
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/screens/group_opinion_section.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/group_request_pick.dart';
import 'package:course_app/widgets/course_reasons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _meeting = DateTime(2030, 12, 20, 18);

const _stops = [
  GroupStop(
    category: '식사',
    timeRange: '18:00 ~ 19:30',
    name: '아주 긴 이름의 한식 전문 식당 본점',
    info: '',
    placeId: '1',
    placeUrl: '',
    tasteMarks: {
      'b': ['한식'],
      'c': ['한식', '단체석'],
    },
  ),
  GroupStop(category: '카페', timeRange: '19:40 ~ 20:40', name: '동네 카페', info: '', placeId: '2', placeUrl: ''),
  GroupStop(category: '활동', timeRange: '20:50 ~ 21:00', name: '보드게임 카페', info: '', placeId: '3', placeUrl: ''),
];

GroupSession _session({
  DateTime? mergingAt,
  List<GroupOpinionResult> results = const [],
  GroupStatus? status,
  List<GroupStop> stops = _stops,
  String slotNote = '',
  List<String> cautions = const [],
  String summary = '',
  Map<String, String> reasons = const {},
}) =>
    GroupSession(
      id: 's',
      hostId: 'a',
      title: '연말 모임',
      status: status ?? GroupStatus.voting,
      situation: null,
      date: DateTime(_meeting.year, _meeting.month, _meeting.day),
      startTime: TimeOfDay(hour: _meeting.hour, minute: _meeting.minute),
      durationHours: 3,
      meetingLocation: null,
      deadline: null,
      inviteCode: 'ABCDEF',
      expectedCount: 3,
      round: 1,
      candidates: [
        GroupCandidate(
          id: 'A',
          title: '모두의 취향을 맞춘 식사·카페·활동 코스',
          stops: stops,
          satisfaction: const {'a': 0.9, 'b': 0.7, 'c': 0.4},
          score: 1,
          walkMinutes: 8,
          notice: '술자리를 피하고 싶은 친구가 있어서 술집 대신 카페로 짰어요',
          slotNote: slotNote,
          cautions: cautions,
          summary: summary,
          reasons: reasons,
        ),
      ],
      opinionFlow: true,
      mergingAt: mergingAt,
      opinionResults: results,
    );

GroupMember _m(String id, {GroupOpinion? opinion, List<GroupRequest> requests = const []}) => GroupMember(
      sessionId: 's',
      userId: id,
      nickname: id == 'a' ? '방장' : '친구$id',
      isHost: id == 'a',
      isCompleted: true,
      joinedAt: DateTime(2030, 12, 18),
      opinion: opinion,
      requests: requests,
    );

GroupOpinion _like(String id) => GroupOpinion(userId: id, kind: GroupOpinion.like, at: DateTime(2030, 12, 19), round: 1);

GroupRequest _req(String id, {String slot = '카페', String phrase = '조용한 카페', int priority = 1}) => GroupRequest(
      id: id,
      round: 1,
      slot: slot,
      text: '$slot은 $phrase로 바꿔 줘',
      summary: '$slot: $phrase',
      priority: priority,
      pool: [GroupPoolPlace(slot: slot, placeId: '9$id', name: '조용한 북카페', categoryName: '음식점 > 카페', x: 127, y: 37.5)],
      at: DateTime(2030, 12, 19),
    );

void main() {
  /// 작은 휴대폰 화면 (넘치면 테스트가 실패한다)
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<void> show(
    WidgetTester tester,
    GroupSession session,
    List<GroupMember> members,
    String me, {
    Future<GroupConsensusState?> Function(String sessionId)? load,
  }) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [GroupOpinionSection(session: session, members: members, myUserId: me, loadConsensus: load)],
        ),
      ),
    ));
    // 합치는 중에는 도는 원이 있어서 끝까지 기다리지 않고 한 번 그린다
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('우리 코스', () {
    testWidgets('아직 응답 안 했으면 [이대로 좋아요]와 코스 아래 [AI에게 수정 요청하기] 하나 (칸마다 버튼 없음)', (tester) async {
      await show(tester, _session(), [_m('a'), _m('b', opinion: _like('b')), _m('c')], 'c');
      expect(find.text('우리 코스'), findsOneWidget);
      expect(find.text('이대로 좋아요'), findsOneWidget);
      expect(find.text('이 칸 바꾸기'), findsNothing);
      expect(find.text('AI에게 수정 요청하기'), findsOneWidget);
      // 고정 안내 줄은 뺐다 (2026-12-08 C안)
      expect(find.text('마감 뒤 모두의 요청을 함께 보고 코스 하나로 정해요.'), findsNothing);
      // 마감 상자 한 줄: 남은 시간 · 확정 시각 | 응답 수 (요청 수는 뺐다)
      expect(find.textContaining(RegExp(r'남았어요 · .+ 확정$')), findsOneWidget);
      expect(find.text('응답 1/3명'), findsOneWidget);
      expect(find.textContaining('수정 요청 없음'), findsNothing);
      expect(find.textContaining('그대로 확정돼요'), findsOneWidget);
      // 구성 바꿈(술집 대신 카페)은 'AI가 이렇게 짠 이유' 띠의 미리 보기에
      expect(find.text('AI가 이렇게 짠 이유'), findsOneWidget);
      expect(find.text('술집 대신 카페로 · 모두의 취향 반영'), findsOneWidget);
      expect(find.text('술자리를 피하고 싶은 친구가 있어서 술집 대신 카페로 짰어요'), findsNothing);
      // 띠는 마감 상자 아래, 첫 장소 위
      final banner = tester.getTopLeft(find.text('AI가 이렇게 짠 이유')).dy;
      expect(banner, greaterThan(tester.getTopLeft(find.text('응답 1/3명')).dy));
      expect(banner, lessThan(tester.getTopLeft(find.text('아주 긴 이름의 한식 전문 식당 본점')).dy));
      expect(find.textContaining('친구b'), findsNothing);
      expect(find.textContaining('지금 마치기'), findsNothing);
      // 버튼은 코스 카드들 아래
      expect(
        tester.getTopLeft(find.text('AI에게 수정 요청하기')).dy,
        greaterThan(tester.getTopLeft(find.text('보드게임 카페')).dy),
      );
    });

    testWidgets('내 취향이 반영된 곳에만 내 표시 (다른 친구 표시는 안 보인다)', (tester) async {
      await show(tester, _session(), [_m('a'), _m('b'), _m('c')], 'c');
      expect(find.text('내 취향 반영 · 한식 · 단체석'), findsOneWidget);
      expect(find.text('내 취향 반영 · 한식'), findsNothing);
      await show(tester, _session(), [_m('a'), _m('b'), _m('c')], 'a');
      expect(find.textContaining('내 취향 반영'), findsNothing);
    });

    testWidgets('요청을 냈으면 내 요청 목록(정리한 한 줄·순서·지우기), 다른 사람에게는 수만 보인다', (tester) async {
      final mine = [_req('r1'), _req('r2', slot: '식사', phrase: '파스타', priority: 2)];
      await show(tester, _session(), [_m('a'), _m('b', requests: mine), _m('c')], 'b');
      expect(find.text('내 수정 요청 2/3'), findsOneWidget);
      expect(find.text('카페: 조용한 카페'), findsOneWidget);
      expect(find.text('식사: 파스타'), findsOneWidget);
      expect(find.byTooltip('요청 지우기'), findsNWidgets(2));
      expect(find.byTooltip('순서 올리기'), findsOneWidget);
      // 요청을 보냈다는 상자는 뺐다 (내 요청 상자가 곧 내 응답, 확정 시각은 마감 상자에)
      expect(find.textContaining('보냈어요'), findsNothing);
      expect(find.text('이대로 좋아요'), findsNothing);
      // 장소 이름은 보여 주지 않는다
      expect(find.textContaining('조용한 북카페'), findsNothing);
      expect(find.text('응답 1/3명'), findsOneWidget);

      await show(tester, _session(), [_m('a'), _m('b', requests: mine), _m('c')], 'c');
      expect(find.textContaining('파스타'), findsNothing);
      // 다른 사람에게는 요청 수도 보이지 않고, 마감에 합친다는 말만
      expect(find.textContaining('수정 요청 2개'), findsNothing);
      expect(find.textContaining('모두의 요청을 한 번에 합쳐 확정돼요'), findsOneWidget);
    });

    testWidgets('예전 [한 칸 바꾸기] 의견도 요청 하나로 읽는다', (tester) async {
      final old = GroupOpinion(
        userId: 'b',
        kind: GroupOpinion.change,
        slot: '카페',
        place: const GroupPoolPlace(slot: '카페', placeId: '9', name: '조용한 북카페', categoryName: '음식점 > 카페'),
        at: DateTime(2030, 12, 19),
        round: 1,
      );
      await show(tester, _session(), [_m('a'), _m('b', opinion: old), _m('c')], 'b');
      expect(find.text('내 수정 요청 1/3'), findsOneWidget);
      expect(find.text('카페: 조용한 북카페'), findsOneWidget);
    });

    testWidgets('좋아요를 눌렀으면 확정 시각과 [취소], 방장은 지금 마칠 수 있고, 합치는 중이면 버튼 대신 안내', (tester) async {
      await show(tester, _session(), [_m('a', opinion: _like('a')), _m('b'), _m('c')], 'a');
      expect(find.text('이대로 좋다고 했어요'), findsOneWidget);
      expect(find.text('취소'), findsOneWidget);
      expect(find.text('의견 받기 지금 마치기'), findsOneWidget);

      await show(tester, _session(mergingAt: DateTime(2030, 12, 19, 12)), [_m('a'), _m('b'), _m('c')], 'a');
      expect(find.text('모두의 요청을 모아 코스를 정하고 있어요...'), findsOneWidget);
      expect(find.text('이대로 좋아요'), findsNothing);
      expect(find.text('AI에게 수정 요청하기'), findsNothing);
      expect(find.text('의견 받기 지금 마치기'), findsNothing);
    });

    testWidgets('모두에게 지킨 것 (2026-12-07): 띠 미리 보기와 창에, 누가 무엇을 못 먹는지는 안 보인다', (tester) async {
      const near = [
        GroupStop(category: '식사', timeRange: '18:00 ~ 19:30', name: '한식집', info: '', placeId: '1', placeUrl: '', x: 127, y: 37.5),
        GroupStop(
            category: '카페', timeRange: '19:40 ~ 20:40', name: '동네 카페', info: '', placeId: '2', placeUrl: '', x: 127, y: 37.502),
      ];
      const state = GroupConsensusState(
        round: 1,
        order: ['식사', '카페'],
        pool: {},
        draft: [
          GroupPoolPlace(slot: '식사', placeId: '1', name: '한식집', categoryName: '음식점 > 한식', x: 127, y: 37.5),
          GroupPoolPlace(slot: '카페', placeId: '2', name: '동네 카페', categoryName: '음식점 > 카페 > 커피전문점', x: 127, y: 37.502),
        ],
        tastes: {
          'a': MemberTaste(),
          'b': MemberTaste(dietary: ['해산물']),
          'c': MemberTaste(dietary: ['해산물', '견과류']),
        },
        rule: (hopMeters: 1000, firstMeters: 1000, meeting: (127.0, 37.5)),
        maxWalkMinutes: 20,
        budget: '1~2만원',
      );
      final asked = <String>[];
      final semantics = tester.ensureSemantics();
      await show(tester, _session(stops: near), [_m('a'), _m('b'), _m('c')], 'c', load: (id) async {
        asked.add(id);
        return state;
      });
      expect(find.text('술집 대신 카페로 · 못 먹는 음식 피함'), findsOneWidget);
      expect(find.bySemanticsLabel('AI가 이렇게 짠 이유. 술집 대신 카페로 · 못 먹는 음식 피함. 누르면 자세히'), findsOneWidget);
      expect(asked, ['s']);
      semantics.dispose();

      await tester.tap(find.text('AI가 이렇게 짠 이유'));
      await tester.pumpAndSettle();
      final sheet = find.byType(CourseReasonsSheet);
      expect(find.descendant(of: sheet, matching: find.text('모두에게 지킨 것')), findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('예산 1~2만원 · 못 먹는 음식 2가지 피함 · 걸어서 20분 안')),
        findsOneWidget,
      );
      expect(find.textContaining('해산물'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await show(tester, _session(stops: near), [_m('a'), _m('b'), _m('c')], 'x', load: (id) async => throw Exception('권한 없음'));
      expect(find.text('술집 대신 카페로 · 걸어서 20분 안'), findsOneWidget);
      expect(find.textContaining('예산'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('주의·대신 넣은 곳은 카드에 배지만, 자세한 말은 띠를 누르면 나오는 창에 (AI 소개·내 이유와 함께)', (tester) async {
      const allergy = '못 먹는 음식이 있는 친구가 있어요. 알레르기 성분은 메뉴에서 직접 확인해 주세요';
      const swap = '고른 활동(방탈출)은 그 시간에 걸어갈 거리에서 여는 곳을 찾지 못해서, 대신 보드게임 카페를 넣었어요';
      final session = _session(
        slotNote: swap,
        cautions: const [allergy],
        summary: '든든한 한식 뒤 카페와 보드게임으로 이어지는 코스예요.',
        reasons: const {'c': '한식과 단체석을 원한 취향에 맞췄어요.', 'b': '다른 친구에게 쓴 이유'},
      );
      await show(tester, session, [_m('a'), _m('b'), _m('c')], 'c');
      // 먹는 곳(식사·카페)엔 알레르기 확인, 활동엔 대신 넣은 곳. 안내 문장은 코스 아래에 따로 늘어놓지 않는다
      expect(find.text('알레르기 확인'), findsNWidgets(2));
      expect(find.text('대신 넣은 곳'), findsOneWidget);
      expect(find.text(allergy), findsNothing);
      expect(find.text(swap), findsNothing);
      expect(find.text('술집 대신 카페로 · 대신 넣은 활동'), findsOneWidget);

      await tester.tap(find.text('AI가 이렇게 짠 이유'));
      await tester.pumpAndSettle();
      final sheet = find.byType(CourseReasonsSheet);
      Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));
      expect(inSheet('든든한 한식 뒤 카페와 보드게임으로 이어지는 코스예요.'), findsOneWidget);
      expect(inSheet('모두의 설문 답을 섞어 짰어요. 식사는 2명의 취향과 맞아요'), findsOneWidget);
      expect(inSheet('나에게 맞춘 점'), findsOneWidget);
      expect(inSheet('한식과 단체석을 원한 취향에 맞췄어요.'), findsOneWidget);
      expect(find.textContaining('다른 친구에게 쓴 이유'), findsNothing);
      expect(inSheet('고른 활동 대신 넣은 곳'), findsOneWidget);
      expect(inSheet(swap), findsOneWidget);
      expect(inSheet('가기 전에 확인해 주세요'), findsOneWidget);
      expect(inSheet(allergy), findsOneWidget);
      // 주의는 이유 아래
      expect(
        tester.getTopLeft(inSheet('가기 전에 확인해 주세요')).dy,
        greaterThan(tester.getTopLeft(inSheet(swap)).dy),
      );
    });

    testWidgets('모임에 없는 사람에게는 버튼 없이 코스만', (tester) async {
      await show(tester, _session(), [_m('a'), _m('b'), _m('c')], 'x');
      expect(find.text('동네 카페'), findsOneWidget);
      expect(find.text('이대로 좋아요'), findsNothing);
      expect(find.text('AI에게 수정 요청하기'), findsNothing);
    });

    testWidgets('확정 뒤 결과: 이름 없이 요청마다 한 줄, 내 요청은 맨 위에 이유까지 바로, 다른 사람 이유는 눌러서', (tester) async {
      phone(tester);
      final session = _session(status: GroupStatus.confirmed, results: const [
        GroupOpinionResult(requestId: 'r1', slot: '카페', summary: '카페: 조용한 카페', outcome: 'applied'),
        GroupOpinionResult(requestId: 'r3', slot: '활동', summary: '활동: 구경·쇼핑', outcome: 'sameSlot'),
        GroupOpinionResult(requestId: 'r2', slot: '식사', summary: '식사: 양식 · 파스타', outcome: 'harmsAlone'),
      ]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: GroupOpinionResults(session: session, myUserId: 'c', myRequestIds: const {'r2'})),
      ));
      expect(find.text('수정 요청 결과'), findsOneWidget);
      expect(find.textContaining('카페: 조용한 카페'), findsOneWidget);
      expect(find.textContaining('반영했어요'), findsOneWidget);
      expect(find.textContaining('그대로 뒀어요'), findsNWidgets(3), reason: '그대로 둔 요청 두 줄 + 내 요청의 이유 한 줄');
      expect(find.text('내 요청'), findsOneWidget);
      // 내 요청이 맨 위, 반영되지 않은 이유도 바로
      expect(
        tester.getTopLeft(find.textContaining('식사: 양식 · 파스타')).dy,
        lessThan(tester.getTopLeft(find.textContaining('카페: 조용한 카페')).dy),
      );
      expect(find.text('바꾸면 손해를 보는 친구가 있어서 그대로 뒀어요'), findsOneWidget);
      // 다른 사람 요청의 이유는 눌러야
      expect(find.textContaining('같은 칸의 다른 요청'), findsNothing);
      await tester.tap(find.text('이유 자세히 보기'));
      await tester.pump();
      expect(find.text('같은 칸의 다른 요청이 모두에게 더 잘 맞아서 그쪽을 반영했어요'), findsOneWidget);
    });

    testWidgets('확정 뒤 결과: 반영되지 않은 것이 내 요청뿐이면 [이유 자세히 보기]는 없다', (tester) async {
      phone(tester);
      final session = _session(status: GroupStatus.confirmed, results: const [
        GroupOpinionResult(requestId: 'r1', slot: '카페', summary: '카페: 조용한 카페', outcome: 'applied'),
        GroupOpinionResult(requestId: 'r2', slot: '식사', summary: '식사: 양식 · 파스타', outcome: 'harmsAlone'),
      ]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: GroupOpinionResults(session: session, myUserId: 'c', myRequestIds: const {'r2'})),
      ));
      expect(find.text('바꾸면 손해를 보는 친구가 있어서 그대로 뒀어요'), findsOneWidget);
      expect(find.text('이유 자세히 보기'), findsNothing);
    });

    testWidgets('예전 결과(12/03 방식)는 바뀐 곳 한 줄로', (tester) async {
      phone(tester);
      final session = _session(status: GroupStatus.confirmed, results: const [
        GroupOpinionResult(userId: 'b', slot: '카페', from: '동네 카페', to: '조용한 북카페', outcome: 'applied'),
      ]);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupOpinionResults(session: session, myUserId: 'b'))));
      expect(find.text('의견으로 바뀐 곳 · 카페: 동네 카페 → 조용한 북카페'), findsOneWidget);
    });
  });

  group('AI에게 수정 요청하기 창 (2026-12-08 B안: AI가 묻고 칩으로 답하기)', () {
    // 활동 칸이 20:40에 시작하는 코스 (12/10 광화문 모임과 같은 시각)
    final evening = DateTime(2030, 12, 20, 20, 40);

    Future<({List<List<GroupRequest>> saved, List<(RequestPick, String)> taken})> open(
      WidgetTester tester, {
      Future<RequestTaken> Function(RequestPick pick)? take,
      Future<RequestUnderstanding> Function(String text)? understand,
      List<GroupRequest> current = const [],
    }) async {
      phone(tester);
      final saved = <List<GroupRequest>>[];
      final taken = <(RequestPick, String)>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: GroupRequestChatSheet(
            slots: const ['식사', '카페', '활동'],
            times: {'활동': (range: '20:40 ~ 22:00', at: evening, minutes: 80)},
            current: () => current,
            take: (pick, existing, text) async {
              taken.add((pick, text));
              if (take != null) return take(pick);
              return (
                added: [_req('n${taken.length}', slot: pick.slot, phrase: pick.phrase)],
                reply: RequestReplies.taken(pick.slot, pick.phrase),
              );
            },
            understand: understand ?? (text) async => (picks: const <RequestPick>[], structure: false),
            save: (list) async {
              saved.add(list);
              return true;
            },
          ),
        ),
      ));
      return (saved: saved, taken: taken);
    }

    Future<void> tapChip(WidgetTester tester, String value) async {
      await tester.tap(find.byKey(ValueKey('request-chip-$value')));
      await tester.pumpAndSettle();
    }

    Future<void> say(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.byTooltip('보내기'));
      await tester.pumpAndSettle();
    }

    testWidgets('칸 → 음식 갈래 → 세부를 누르면 그 값으로 받아 저장하고, 코드가 정한 답 한 줄 (장소 이름 없음)', (tester) async {
      final r = await open(tester);
      expect(find.text('어느 칸을 바꿀까요?'), findsOneWidget);
      await tapChip(tester, '식사');
      expect(find.text('어떤 음식으로 바꿀까요?'), findsOneWidget);
      await tapChip(tester, '양식');
      expect(find.text('양식 중에 특히?'), findsOneWidget);
      expect(r.taken, isEmpty);
      await tapChip(tester, '파스타');
      expect(r.taken.single.$1, const RequestPick('식사', '파스타'));
      expect(r.taken.single.$2, '', reason: '칩으로 고르면 말은 남기지 않는다');
      expect(find.text('양식 · 파스타'), findsOneWidget);
      expect(find.text("식사를 '양식 · 파스타'로 바꾸고 싶다고 기억해 둘게요. 근처에 그런 곳이 있어요."), findsOneWidget);
      expect(r.saved.single.single.summary, '식사: 양식 · 파스타');
      expect(find.textContaining('조용한 북카페'), findsNothing);
      expect(find.text('1. 식사: 양식 · 파스타'), findsOneWidget);
      // 남긴 뒤에는 다시 칸부터 묻는다 (묻던 말은 기록으로 남는다)
      expect(find.text('어느 칸을 바꿀까요?'), findsNWidgets(2));
    });

    testWidgets('같은 칸을 또 고르면 그 칸 요청을 새 것으로 바꾸고 순위는 그대로', (tester) async {
      final current = [_req('r1', slot: '식사', phrase: '파스타'), _req('r2', priority: 2)];
      final r = await open(tester, current: current);
      await tapChip(tester, '카페');
      await tapChip(tester, '디저트 맛집');
      expect(r.taken.single.$1, const RequestPick('카페', '디저트 맛집'));
      expect([for (final x in r.saved.single) x.summary], ['식사: 파스타', '카페: 디저트 맛집']);
      expect(r.saved.single.last.priority, 2);
    });

    testWidgets('활동: 그 칸 시각에 대부분 닫는 칩은 흐리고 누르면 이유 한 줄, 하위에는 머무는 시간', (tester) async {
      final r = await open(tester);
      await tapChip(tester, '활동');
      expect(find.text('20:40~22:00 · 80분 · 흐린 것은 그 시간에 대부분 닫아요'), findsOneWidget);
      await tapChip(tester, '구경·쇼핑');
      expect(find.text('구경·쇼핑 중에 특히?'), findsOneWidget);
      expect(find.text('60~120분'), findsOneWidget);
      await tapChip(tester, '소품샵');
      expect(find.text('소품샵은 20:40에는 대부분 닫아서 이 칸에선 찾지 않아요.'), findsOneWidget);
      expect(r.taken, isEmpty);
      await tapChip(tester, '백화점·쇼핑몰');
      expect(r.taken.single.$1, const RequestPick('활동', '백화점·쇼핑몰'));
    });

    testWidgets('말로 하면 "이렇게 알아들었어요" 카드에서 세부를 고르고 [이대로 남기기]를 눌러야 남긴다', (tester) async {
      final r = await open(
        tester,
        understand: (text) async => (picks: const [RequestPick('활동', '구경·쇼핑')], structure: false),
      );
      await say(tester, '쇼핑하는 곳으로 바꿔 줘');
      expect(find.text('이렇게 알아들었어요.'), findsOneWidget);
      expect(find.text('구경·쇼핑 중에 특히?'), findsOneWidget);
      expect(r.taken, isEmpty, reason: '확인하기 전에는 남기지 않는다');
      await tapChip(tester, '백화점·쇼핑몰');
      await tester.tap(find.text('이대로 남기기'));
      await tester.pumpAndSettle();
      expect(r.taken.single, (const RequestPick('활동', '백화점·쇼핑몰'), '쇼핑하는 곳으로 바꿔 줘'));
      expect(find.text('이렇게 알아들었어요: 활동 → 백화점·쇼핑몰'), findsOneWidget);
      expect(r.saved.single.single.summary, '활동: 백화점·쇼핑몰');
    });

    testWidgets('[다시 고를게요]를 누르면 남기지 않고 칸부터 다시 묻는다', (tester) async {
      final r = await open(
        tester,
        understand: (text) async => (picks: const [RequestPick('식사', '양식')], structure: false),
      );
      await say(tester, '양식 먹고 싶어');
      expect(find.text('이렇게 알아들었어요.'), findsOneWidget);
      await tester.tap(find.text('다시 고를게요'));
      await tester.pumpAndSettle();
      expect(find.text('이렇게 알아들었어요.'), findsNothing);
      expect(find.text('어느 칸을 바꿀까요?'), findsOneWidget);
      expect(r.taken, isEmpty);
    });

    testWidgets('말을 칩 값으로 못 바꾸면 칩으로 고르라고, 칸을 빼거나 더하는 말이면 방장 안내', (tester) async {
      final r = await open(
        tester,
        understand: (text) async => text.contains('빼')
            ? (picks: const <RequestPick>[], structure: true)
            : (picks: const <RequestPick>[], structure: false),
      );
      await say(tester, '너무 비싸');
      expect(find.text(RequestReplies.unclear), findsOneWidget);
      await say(tester, '활동은 빼 줘');
      expect(find.text(RequestReplies.structure), findsOneWidget);
      expect(r.taken, isEmpty);
      expect(find.text('어느 칸을 바꿀까요?'), findsOneWidget);
    });

    testWidgets('근처에 없으면 저장하지 않고 다른 걸 고르라고 한다', (tester) async {
      final r = await open(
        tester,
        take: (pick) async => (added: const <GroupRequest>[], reply: RequestReplies.notFound(pick)),
      );
      await tapChip(tester, '식사');
      await tapChip(tester, '아시아');
      await tapChip(tester, '인도·커리');
      expect(find.text('근처에서 리뷰로 확인된 인도·커리 가게를 찾지 못했어요. 다른 걸 골라 주세요.'), findsOneWidget);
      expect(r.saved, isEmpty);
    });
  });
}
