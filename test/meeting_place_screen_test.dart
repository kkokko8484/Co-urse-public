import 'dart:math' as math;

import 'package:course_app/data/seoul_areas.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/screens/meeting_place_screen.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/reach_service.dart';
import 'package:course_app/services/travel_time_service.dart';
import 'package:course_app/widgets/selectable_chip.dart';
import 'package:course_app/widgets/soft_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-05 이동 수단 (시안 v17 '만나는 곳', docs/specs/transport_modes.md):
/// '어떻게 다닐까요?' 걷기만·대중교통·택시·자차 → 걷기만은 장소 사이 걷는 시간, 탈것은 '어디까지 갈까요?' (20분 / 30분 안).
/// 카카오 키 없는 서비스와 시험용 동네로 돌려서 API를 부르지 않는다 (어림값만).

const _meetX = 126.9235; // 홍대입구역 근처
const _meetY = 37.5571;

/// 시험용 동네: (이름, 만나는 곳에서 북쪽으로 직선 km)
/// - 연남동 0.75km: 걸어서 15분 → 늘 들어감
/// - 서촌 2km: 대중교통 19분 · 차(토 낮) 11분 · 차(금 저녁) 13분
/// - 성수 5km: 대중교통 27분 · 차(토 낮) 20분 · 차(금 저녁) 25분
/// - 여의도 8km: 대중교통 34분 · 차(토 낮) 28분 · 차(금 저녁) 37분
const _plan = [('연남동', 0.75), ('서촌', 2.0), ('성수', 5.0), ('여의도', 8.0)];

final _areas = [
  for (final (name, km) in _plan)
    TownArea(
      'T-$name',
      name,
      official: name,
      gu: '마포구',
      region: SeoulRegion.values.first,
      lat: _meetY + km / 6371 * 180 / math.pi,
      lng: _meetX,
    ),
];

const _meeting = SelectedLocation(displayName: '홍대입구역 2호선', address: '서울 마포구 동교동', x: _meetX, y: _meetY);

void main() {
  setUp(TravelTimeService.forgetAll);
  tearDown(CourseApiServiceLocation.clear);

  CourseFlowData solo({DateTime? date, TimeOfDay? start}) {
    final data = CourseFlowData(mode: FlowMode.solo)
      ..meetingLocation = _meeting
      ..date = date ?? DateTime(2026, 12, 5);
    if (start != null) data.startTime = start;
    return data;
  }

  Future<void> pumpScreen(WidgetTester tester, CourseFlowData data) async {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MeetingPlaceScreen(
        data: data,
        stepIndex: 2,
        stepTotal: 6,
        reachService: ReachService(travel: TravelTimeService(apiKey: ''), areas: _areas),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  List<String> selectedChips(WidgetTester tester) => [
        for (final chip in tester.widgetList<SelectableChip>(find.byType(SelectableChip)))
          if (chip.selected) chip.label,
      ];

  testWidgets('걷기만이 기본: 장소 사이 걷는 시간만 고르고, 다음 단계로 넘긴다', (tester) async {
    final data = solo();
    await pumpScreen(tester, data);

    expect(find.text('어떻게 다닐까요?'), findsOneWidget);
    for (final mode in TransportMode.values) {
      expect(find.text(mode.label), findsOneWidget);
    }
    expect(find.text('만나는 곳 근처를 걸어서만 다녀요'), findsOneWidget);
    expect(find.text('장소 사이 걷는 시간'), findsOneWidget);
    expect(selectedChips(tester), ['20분 이내']);
    expect(find.text('어디까지 갈까요?'), findsNothing);

    await tapText(tester, '15분 이내');
    expect(selectedChips(tester), ['15분 이내']);

    await tapText(tester, '여기서 만나요');
    expect(data.transportMode, TransportMode.walk);
    expect(data.maxWalkMinutes, 15);
    expect(data.meetingLocation?.displayName, '홍대입구역 2호선');
    expect(find.text('누구와 함께하나요?'), findsOneWidget);
  });

  testWidgets('대중교통: 걷는 시간 대신 어디까지 (20분 / 30분 안)와 갈 수 있는 동네', (tester) async {
    final data = solo(start: const TimeOfDay(hour: 12, minute: 0)); // 토 낮 12시
    await pumpScreen(tester, data);

    await tapText(tester, '대중교통');
    expect(find.text('가까운 곳은 걷고, 먼 곳만 한 번 타고 가요'), findsOneWidget);
    expect(find.text('장소 사이 걷는 시간'), findsNothing);
    expect(find.text('어디까지 갈까요?'), findsOneWidget);
    expect(find.text('토 낮 12시 기준'), findsOneWidget);
    expect(find.text('20분 안'), findsOneWidget);
    expect(find.text('30분 안'), findsOneWidget);
    expect(find.text('서촌'), findsOneWidget, reason: '대중교통 19분');
    expect(find.text('여기에 성수'), findsOneWidget, reason: '대중교통 27분 (여의도 34분은 빠진다)');
    expect(find.text('지하철·버스로 잰 시간이에요. 지하철은 시간대가 바뀌어도 거의 같아요. 걸어서 가까운 연남동은 늘 들어가요.'), findsOneWidget);

    await tapText(tester, '30분 안');
    await tapText(tester, '여기서 만나요');
    expect(data.transportMode, TransportMode.transit);
    expect(data.reachRange, ReachRange.within30);
    expect(data.maxWalkMinutes, 20, reason: '걷는 시간은 고르지 않았다');
    expect(data.walkLimit, 15, reason: '탈것은 걸어서 15분이 넘으면 탄다');
  });

  testWidgets('자차 · 토 낮 12시: 차로 잰 동네, 택시와 같은 결과', (tester) async {
    final data = solo(start: const TimeOfDay(hour: 12, minute: 0));
    await pumpScreen(tester, data);

    await tapText(tester, '자차');
    expect(find.text('가까운 곳은 걷고, 먼 곳만 차로 옮겨요 · 주차장도 같이 찾아요'), findsOneWidget);
    expect(find.text('성수 · 서촌'), findsOneWidget, reason: '차로 20분 · 11분, 대표 동네(성수) 먼저');
    expect(find.text('여기에 여의도'), findsOneWidget);
    expect(find.text('약속 시간에 맞춰 차로 가는 시간을 재요. 걸어서 가까운 연남동은 늘 들어가요.'), findsOneWidget);

    await tapText(tester, '택시');
    expect(find.text('가까운 곳은 걷고, 먼 곳만 택시로 한 번 옮겨요'), findsOneWidget);
    expect(find.text('여기에 여의도'), findsOneWidget);
  });

  testWidgets('자차 · 금 저녁 6시: 퇴근길이라 토 낮엔 30분 안이던 동네가 빠졌다고', (tester) async {
    final data = solo(date: DateTime(2026, 12, 4)); // 금, 기본 시작 18:00
    await pumpScreen(tester, data);

    await tapText(tester, '자차');
    expect(find.text('금 저녁 6시 기준'), findsOneWidget);
    expect(find.text('서촌'), findsOneWidget, reason: '차로 13분');
    expect(find.text('여기에 성수'), findsOneWidget, reason: '차로 25분 (여의도 37분은 빠진다)');
    expect(find.text('금요일 저녁은 퇴근길이라 오래 걸려요. 토요일 낮엔 30분 안이던 여의도가 빠졌어요.'), findsOneWidget);
  });

  testWidgets("자차인데 술집 칸이 있으면 '운전하면 술은 못 마셔요'", (tester) async {
    final data = solo()..courseSlots.addAll(['식사', '술집']);
    await pumpScreen(tester, data);

    expect(find.byType(SoftNotice), findsNothing);
    await tapText(tester, '자차');
    expect(find.text('운전하면 술은 못 마셔요'), findsOneWidget);
    await tapText(tester, '택시');
    expect(find.text('운전하면 술은 못 마셔요'), findsNothing);
  });

  testWidgets('탈것에서 걷기만으로 돌아오면 걷는 시간 칩이 다시 나온다', (tester) async {
    final data = solo()..transportMode = TransportMode.taxi;
    await pumpScreen(tester, data);

    expect(find.text('어디까지 갈까요?'), findsOneWidget, reason: '앞에서 고른 이동 방법을 그대로 보여 준다');
    await tapText(tester, '걷기만');
    expect(find.text('어디까지 갈까요?'), findsNothing);
    expect(find.text('장소 사이 걷는 시간'), findsOneWidget);

    await tapText(tester, '여기서 만나요');
    expect(data.transportMode, TransportMode.walk);
  });

  testWidgets('다음 단계에서 이동 방법을 바꾸고 돌아오면 바꾼 값을 보여 준다 (모임 6명+ 자차 → 택시)', (tester) async {
    final data = solo();
    await pumpScreen(tester, data);

    await tapText(tester, '자차');
    await tapText(tester, '여기서 만나요');
    expect(data.transportMode, TransportMode.car);
    expect(find.text('누구와 함께하나요?'), findsOneWidget);

    // 다음 단계가 이동 방법을 바꾸고(모임 만들기의 [택시로 바꾸기]) 뒤로 돌아온다
    data.transportMode = TransportMode.taxi;
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();

    expect(find.text('가까운 곳은 걷고, 먼 곳만 택시로 한 번 옮겨요'), findsOneWidget);
    await tapText(tester, '여기서 만나요');
    expect(data.transportMode, TransportMode.taxi, reason: '여기서 다시 넘어가도 자차로 되돌리지 않는다');
  });
}
