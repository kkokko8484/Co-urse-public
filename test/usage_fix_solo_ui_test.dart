import 'dart:async';

import 'package:course_app/data/dummy_data.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/screens/location_search_screen.dart';
import 'package:course_app/screens/meeting_place_screen.dart';
import 'package:course_app/screens/schedule_screen.dart';
import 'package:course_app/screens/situation_screen.dart';
import 'package:course_app/screens/who_with_screen.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/widgets/option_grid.dart';
import 'package:course_app/widgets/primary_button.dart';
import 'package:course_app/widgets/selectable_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-25 사용 테스트 (혼자 코스 화면·문구)
/// - S9: 장소 검색 — 검색어를 다 지우면 처음 안내로, 기준 위치 50km 안 결과를 먼저 (먼 결과도 뒤에 남긴다)
/// - S10: 위치가 없을 때 '어디서 만나요?'의 큰 버튼은 '장소 선택하기', 위치 상자도 눌러서 고른다
/// - S11: '누구와'는 하나만 고른다
/// - S12: 고른 상황 칩 아래에 한 줄 설명
/// - G15: 일정 탭에서 그 날만 비었을 때의 안내
void main() {
  // 서울시청에서 약 7km
  const seongsuStation = SelectedLocation(displayName: '성수역 2호선', address: '서울 성동구 성수동2가 300-1', x: 127.0560, y: 37.5446);

  KakaoPlace place(String id, String name, double x, double y) => KakaoPlace(
        id: id,
        name: name,
        categoryName: '',
        addressName: '$name 주소',
        roadAddressName: '',
        phone: '',
        placeUrl: '',
        x: x,
        y: y,
        distance: 0,
      );

  KakaoAddress address(String name, double x, double y) => KakaoAddress(addressName: name, roadAddressName: '', x: x, y: y);

  // 'seongsu'를 카카오는 전북 '성수면'으로 읽는다 (서울에서 약 200km)
  final jinan1 = place('j1', '풍혈냉천', 127.39, 35.80);
  final jinan2 = place('j2', '만덕산', 127.33, 35.86);
  final station = place('s1', '성수역 2호선', 127.0560, 37.5446);

  /// 작은 휴대폰 화면 (넘치면 테스트가 실패한다)
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// 장소 검색 화면에 보이는 결과 이름 (위에서부터)
  List<String> shownResults(WidgetTester tester) => [
        for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) (tile.title! as Text).data!,
      ];

  Future<void> searchFor(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  tearDown(CourseApiServiceLocation.clear);

  group('S9 장소 검색', () {
    testWidgets('기준 위치가 없으면 서울시청 좌표로 찾고, 영문 seongsu는 역 이름으로 다시 찾아 성수역을 먼저 보여 준다 (먼 결과도 남긴다)',
        (tester) async {
      final calls = <(String, double, double)>[];
      await pumpScreen(
        tester,
        LocationSearchScreen(
          searchKeyword: (q, x, y) async {
            calls.add((q, x, y));
            return switch (q) {
              'seongsu' => [jinan1, jinan2],
              // 다시 찾은 결과에 처음 결과와 같은 곳이 있으면 한 번만
              'seongsu station' => [station, jinan1],
              _ => <KakaoPlace>[],
            };
          },
          searchAddress: (_) async => [],
        ),
      );

      await searchFor(tester, 'seongsu');

      expect(calls, [('seongsu', 126.9780, 37.5665), ('seongsu station', 126.9780, 37.5665)]);
      expect(shownResults(tester), ['성수역 2호선', '풍혈냉천', '만덕산']);
    });

    testWidgets('홈 기준 위치 좌표를 넘기고, 50km 안 → 밖 순서로 놓되 묶음 안은 카카오 순서 그대로', (tester) async {
      CourseApiServiceLocation.setLocation(seongsuStation);
      final calls = <(String, double, double)>[];
      await pumpScreen(
        tester,
        LocationSearchScreen(
          searchKeyword: (q, x, y) async {
            calls.add((q, x, y));
            return [
              place('1', '성수 부산점', 129.04, 35.11), // 밖
              place('2', '성수동 카페거리', 127.044, 37.545), // 안
              place('3', '임실 성수면', 127.28, 35.62), // 밖
              place('4', '판교 성수 공방', 127.1112, 37.3947), // 안 (약 17km)
            ];
          },
          searchAddress: (_) async => [],
        ),
      );

      await searchFor(tester, '성수');

      // 한글 검색어는 다시 찾지 않는다
      expect(calls, [('성수', 127.0560, 37.5446)]);
      expect(shownResults(tester), ['성수동 카페거리', '판교 성수 공방', '성수 부산점', '임실 성수면']);
    });

    testWidgets('주소 검색 결과도 가까운 곳부터', (tester) async {
      await pumpScreen(
        tester,
        LocationSearchScreen(
          searchKeyword: (q, x, y) async => [],
          searchAddress: (_) async => [
            address('대전 중구 중앙로 1', 127.42, 36.33),
            address('서울 중구 세종대로 110', 126.978, 37.566),
          ],
        ),
      );

      await searchFor(tester, '세종대로 110');

      expect(shownResults(tester), ['서울 중구 세종대로', '대전 중구 중앙로']);
    });

    testWidgets('검색어를 다 지우면 지난 결과·"결과 없어요" 없이 처음 안내로 돌아간다', (tester) async {
      await pumpScreen(
        tester,
        LocationSearchScreen(
          searchKeyword: (q, x, y) async => q == '성수' ? [station] : [],
          searchAddress: (_) async => [],
        ),
      );
      const guide = '주소나 장소를 검색해보세요.';

      await searchFor(tester, '성수');
      expect(shownResults(tester), ['성수역 2호선']);
      expect(find.text(guide), findsNothing);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNothing);
      expect(find.text(guide), findsOneWidget);

      await searchFor(tester, 'zzzz');
      expect(find.text('"zzzz" 검색 결과가 없어요'), findsOneWidget);

      // 띄어쓰기만 남아도 지운 것으로 본다
      await tester.enterText(find.byType(TextField), '  ');
      await tester.pumpAndSettle();
      expect(find.text('"zzzz" 검색 결과가 없어요'), findsNothing);
      expect(find.text(guide), findsOneWidget);
    });

    testWidgets('검색 중에 지우면 늦게 온 결과는 버린다', (tester) async {
      final pending = Completer<List<KakaoPlace>>();
      await pumpScreen(
        tester,
        LocationSearchScreen(
          searchKeyword: (q, x, y) => pending.future,
          searchAddress: (_) async => [],
        ),
      );

      await tester.enterText(find.byType(TextField), '성수');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('주소나 장소를 검색해보세요.'), findsOneWidget);

      pending.complete([station]);
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNothing);
      expect(find.text('주소나 장소를 검색해보세요.'), findsOneWidget);
    });
  });

  group('S10 어디서 만나요? (위치가 없을 때)', () {
    testWidgets("큰 버튼이 '장소 선택하기'이고, 버튼과 위치 상자로 장소 검색을 연다", (tester) async {
      final data = CourseFlowData(mode: FlowMode.solo);
      await pumpScreen(tester, MeetingPlaceScreen(data: data, stepIndex: 2, stepTotal: 6));

      expect(find.text('장소 선택하기'), findsOneWidget);
      expect(find.text('여기서 만나요'), findsNothing);
      // 작은 '장소 선택하기 >'는 큰 버튼과 겹쳐서 뺐다
      expect(find.text('장소 선택하기 >'), findsNothing);
      expect(tester.widget<PrimaryButton>(find.byType(PrimaryButton)).onPressed, isNotNull);

      // 큰 버튼 → 장소 검색. 안 고르고 돌아오면 그대로
      await tapText(tester, '장소 선택하기');
      expect(find.text('만날 장소 선택'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('장소 선택하기'), findsOneWidget);

      // 위치 상자 → 장소 검색
      await tapText(tester, '아직 위치가 설정되지 않았어요');
      expect(find.byType(LocationSearchScreen), findsOneWidget);

      // 고르고 돌아온다.
      // (기준 위치가 없을 때 고른 곳을 저장하는 부분은 로그인 확인(Firebase)을 거쳐서, 테스트에서는 그사이 기준 위치가 정해진 경우로 돌린다)
      CourseApiServiceLocation.setLocation(const SelectedLocation(displayName: '서울시청', address: '', x: 126.978, y: 37.5665));
      Navigator.of(tester.element(find.byType(LocationSearchScreen))).pop(seongsuStation);
      await tester.pumpAndSettle();

      expect(find.text('성수역 2호선'), findsOneWidget);
      expect(find.text('여기서 만나요'), findsOneWidget);
      expect(find.text('장소 선택하기'), findsNothing);
      expect(find.text('다른 장소 선택 >'), findsOneWidget);

      await tapText(tester, '여기서 만나요');
      expect(data.meetingLocation?.displayName, '성수역 2호선');
      expect(find.text('누구와 함께하나요?'), findsOneWidget);
    });

    testWidgets("기준 위치가 있으면 전처럼 '여기서 만나요'와 '다른 장소 선택 >'", (tester) async {
      CourseApiServiceLocation.setLocation(seongsuStation);
      await pumpScreen(tester, MeetingPlaceScreen(data: CourseFlowData(mode: FlowMode.solo), stepIndex: 2, stepTotal: 6));

      expect(find.text('성수역 2호선'), findsOneWidget);
      expect(find.text('여기서 만나요'), findsOneWidget);
      expect(find.text('다른 장소 선택 >'), findsOneWidget);
      expect(find.text('장소 선택하기'), findsNothing);
    });
  });

  group('S11 누구와는 하나만', () {
    List<String> selectedChips(WidgetTester tester) => [
          for (final chip in tester.widgetList<SelectableChip>(find.byType(SelectableChip)))
            if (chip.selected) chip.label,
        ];

    testWidgets('다른 칩을 누르면 바뀌고, 다음에는 하나만 넘어간다', (tester) async {
      final data = CourseFlowData(mode: FlowMode.solo);
      await pumpScreen(tester, WhoWithScreen(data: data, stepIndex: 3, stepTotal: 6));

      expect(find.text('함께하는 사람을 하나만 골라 주세요.'), findsOneWidget);
      expect(find.textContaining('복수 선택'), findsNothing);

      // 칩은 카카오맵 '함께 간 사람' 말로 보인다 (2026-12-10). 저장 값은 '친구'
      await tapText(tester, '친구·지인');
      expect(selectedChips(tester), ['친구·지인']);
      await tapText(tester, '연인·데이트');
      expect(selectedChips(tester), ['연인·데이트']);

      // 고른 칩을 다시 누르면 풀리고, 아무것도 없으면 다음을 못 누른다
      await tapText(tester, '연인·데이트');
      expect(selectedChips(tester), isEmpty);
      expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, '다음')).onPressed, isNull);

      await tapText(tester, '직장 모임');
      await tapText(tester, '다음');
      expect(data.withWhom, ['회사 동료']);
      expect(find.text('어떤 상황인가요?'), findsOneWidget);
    });

    testWidgets("'기타' + 직접 입력은 그대로: 아무것도 안 고르고 적으면 '기타'", (tester) async {
      final data = CourseFlowData(mode: FlowMode.solo);
      await pumpScreen(tester, WhoWithScreen(data: data, stepIndex: 3, stepTotal: 6));

      await tester.enterText(find.byType(TextField), '동호회 사람들');
      await tester.pumpAndSettle();
      expect(selectedChips(tester), ['기타']);

      await tapText(tester, '다음');
      expect(data.withWhom, ['기타']);
      expect(data.withWhomNote, '동호회 사람들');
      expect(data.withWhomLabels, ['동호회 사람들']);
    });

    testWidgets("기타 예시에 이미 칩으로 있는 '부모님'이 없다", (tester) async {
      await pumpScreen(tester, WhoWithScreen(data: CourseFlowData(mode: FlowMode.solo), stepIndex: 3, stepTotal: 6));

      final hint = tester.widget<CustomNoteField>(find.byType(CustomNoteField)).hintText;
      expect(hint, contains('예:'));
      expect(OptionSets.withWhom, contains('부모님'));
      // '기타를 선택하셨나요?' 안내의 '기타'는 빼고 본다
      for (final chip in OptionSets.withWhom.where((c) => c != '기타')) {
        expect(hint, isNot(contains(chip)), reason: "'$chip'은 이미 칩이다");
      }
    });

    testWidgets('예전처럼 여러 개가 들어 있던 흐름이면 첫 번째만 고른 채로 연다', (tester) async {
      final data = CourseFlowData(mode: FlowMode.solo)..withWhom.addAll(['친구', '연인']);
      await pumpScreen(tester, WhoWithScreen(data: data, stepIndex: 3, stepTotal: 6));

      expect(selectedChips(tester), ['친구·지인']);
      await tapText(tester, '다음');
      expect(data.withWhom, ['친구']);
    });
  });

  group('S12 상황 칩 설명', () {
    test('칩마다 서로 다른 설명이 있다 (2026-12-03 겹치지 않는 새 목록)', () {
      // 엔진·제목 지도에서 칩 값을 키로 쓴다 (예전 값은 SurveyValues.situation으로 옮긴다)
      expect(OptionSets.situations, ['평소처럼 편하게', '축하할 날', '오랜만의 만남', '신나게 놀기', '여유롭게 쉬기', '기타']);
      expect(OptionSets.situationDescriptions.keys.toSet(), OptionSets.situations.toSet());
      for (final s in OptionSets.situations) {
        expect(OptionSets.situationDescriptions[s], isNotEmpty, reason: s);
      }
      final descriptions = OptionSets.situationDescriptions.values.toList();
      expect(descriptions.toSet(), hasLength(descriptions.length));
    });

    testWidgets('고른 칩 아래에 한 줄 설명이 나오고, 다른 칩을 고르면 바뀐다', (tester) async {
      await pumpScreen(tester, SituationScreen(data: CourseFlowData(mode: FlowMode.solo), stepIndex: 4, stepTotal: 6));

      // 2026-12-09 모임 만들기 가독성 B안을 상황별에도: 설명은 한 줄, 상황 뜻은 주황 상자 없이 회색 한 줄
      expect(find.text('상황에 맞춰 코스를 짜 드려요'), findsOneWidget);

      // 고르기 전에는 설명이 없다
      for (final d in OptionSets.situationDescriptions.values) {
        expect(find.textContaining(d), findsNothing);
      }

      await tapText(tester, '축하할 날');
      expect(find.text('생일·기념일·합격처럼 축하할 일이 있는 날'), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsNothing);

      await tapText(tester, '평소처럼 편하게');
      expect(find.text('특별한 일 없이 편하게 만나는 날'), findsOneWidget);
      expect(find.textContaining('축하할 일이 있는 날'), findsNothing);

      await tapText(tester, '오랜만의 만남');
      expect(find.text('오랜만에 만나 이야기를 많이 나누는 날'), findsOneWidget);

      // 선택을 풀면 설명도 사라진다
      await tapText(tester, '오랜만의 만남');
      expect(find.textContaining('이야기를 많이 나누는 날'), findsNothing);
    });
  });

  group('G15 일정 탭 빈 날 안내', () {
    test('일정이 하나도 없을 때만 예전 안내를 쓴다', () {
      final none = scheduleEmptyMessage(hasAnySchedule: false, showAll: false, pastDay: false, hasUpcoming: false);
      expect(none.title, '아직 저장된 일정이 없어요');
      expect(none.body, '마음에 드는 코스를 저장하고\n약속을 한곳에서 관리해보세요.');
      expect(
        scheduleEmptyMessage(hasAnySchedule: false, showAll: true, pastDay: false, hasUpcoming: false).title,
        '아직 저장된 일정이 없어요',
      );
      expect(
        scheduleEmptyMessage(hasAnySchedule: false, showAll: false, pastDay: true, hasUpcoming: false).title,
        '지난 일정이 없어요',
      );
    });

    test('다른 날에 일정이 있으면 그 날만 비었다고 알려 준다', () {
      final future = scheduleEmptyMessage(hasAnySchedule: true, showAll: false, pastDay: false, hasUpcoming: true);
      expect(future.title, '이 날은 예정된 코스가 없어요');
      expect(future.body, contains("'전체 보기'"));

      final past = scheduleEmptyMessage(hasAnySchedule: true, showAll: false, pastDay: true, hasUpcoming: true);
      expect(past.title, '이 날은 저장된 코스가 없어요');

      // 지난 일정만 있으면 '전체 보기'(다가오는 일정)에는 없으니 달력의 주황 점 날짜로 안내
      // (2026-12-09 A안: 일정 있는 날이 연한 주황 동그라미에서 숫자 아래 주황 점으로 바뀌었다)
      final onlyPast = scheduleEmptyMessage(hasAnySchedule: true, showAll: false, pastDay: false, hasUpcoming: false);
      expect(onlyPast.title, '이 날은 예정된 코스가 없어요');
      expect(onlyPast.body, '달력에서 주황 점이 있는 날짜를 누르면\n저장한 코스를 볼 수 있어요.');
      expect(onlyPast.body, isNot(contains('연한 주황')));

      for (final m in [future, past, onlyPast]) {
        expect(m.title, isNot('아직 저장된 일정이 없어요'));
        expect(m.body, isNot(contains('저장하고')));
      }
    });

    test('전체 보기가 비었는데 지난 일정이 있으면 "다가오는 일정이 없어요"', () {
      final m = scheduleEmptyMessage(hasAnySchedule: true, showAll: true, pastDay: false, hasUpcoming: false);
      expect(m.title, '다가오는 일정이 없어요');
      expect(m.body, contains('지난 일정'));
    });
  });
}
