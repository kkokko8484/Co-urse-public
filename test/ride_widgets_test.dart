import 'dart:math' as math;

import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/parking_service.dart';
import 'package:course_app/services/ride_leg_service.dart';
import 'package:course_app/services/travel_time_service.dart';
import 'package:course_app/widgets/course_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-05 이동 수단 연결: 코스 화면의 탈것 줄·이동 요약 칩·자차 첫 줄 (시안 v17 '추천 결과 · 대중교통·택시·자차').
/// 카카오 키가 없는 테스트에서는 API를 부르지 않고 어림값을 보여 준다.

const _baseX = 126.9235;
const _baseY = 37.5571;

CourseStop _stop(String name, double kmNorth, String time, {bool coord = true}) => CourseStop(
      category: '식사',
      timeRange: time,
      name: name,
      info: '',
      icon: Icons.restaurant,
      color: Colors.orange,
      x: coord ? _baseX : null,
      y: coord ? _baseY + kmNorth / 6371 * 180 / math.pi : null,
    );

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(360 * 3, 780 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child))));
}

void main() {
  final saturday = DateTime(2026, 12, 5);
  final a = _stop('A', 0, '12:00 ~ 13:30');
  final b = _stop('B', 0.3, '13:30 ~ 15:00');
  final c = _stop('C', 3.3, '15:30 ~ 17:00');

  setUp(() {
    TravelTimeService.forgetAll();
    ParkingService.forgetAll();
  });

  group('탈것 줄 글자 (RideLines)', () {
    testWidgets('지하철: 시간 · 노선 배지 · 요금, 아래 줄에 왜 타는지', (tester) async {
      await _pump(
        tester,
        const RideLines(
          toNumber: 2,
          info: RideLegInfo(
            mode: TransportMode.transit,
            minutes: 13,
            meters: 2600,
            fare: 1550,
            walkMinutes: 25,
            rides: [TransitRide(kind: 'SUBWAY', line: '수도권 2호선', from: '홍대입구', to: '합정', stops: 1)],
          ),
        ),
      );
      expect(find.textContaining('지하철 13분'), findsOneWidget);
      expect(find.textContaining('· 1,550원'), findsOneWidget);
      expect(find.text('2호선'), findsOneWidget);
      // 배지는 글자 폭만큼만 (줄 끝까지 늘어나면 시간·배지·요금이 세 줄로 깨진다)
      expect(tester.getSize(find.byType(TransitLineBadge)).width, lessThan(60));
      expect(
        (tester.getCenter(find.byType(TransitLineBadge)).dy - tester.getCenter(find.byIcon(Icons.directions_subway_outlined)).dy).abs(),
        lessThan(4),
        reason: '배지가 아이콘·시간과 같은 줄',
      );
      expect(find.byIcon(Icons.directions_subway_outlined), findsOneWidget);
      expect(find.text('홍대입구 → 합정 1정거장 · 걸으면 25분이라 지하철로 이어요'), findsOneWidget);
    });

    testWidgets('택시: 요금은 첫 줄에 한 번만', (tester) async {
      await _pump(
        tester,
        const RideLines(
          toNumber: 3,
          info: RideLegInfo(mode: TransportMode.taxi, minutes: 13, meters: 4000, fare: 6800, walkMinutes: 50, transitMinutes: 35),
        ),
      );
      expect(find.textContaining('택시 13분 · 약 6,800원'), findsOneWidget);
      expect(find.textContaining('6,800원'), findsOneWidget);
      expect(find.byIcon(Icons.local_taxi_outlined), findsOneWidget);
      expect(find.text('걸으면 50분, 대중교통도 약 35분이라 택시로 이어요'), findsOneWidget);
    });

    testWidgets('자차: 주차한 곳까지 · 차로 · 도착해서 세울 곳 세 줄', (tester) async {
      await _pump(
        tester,
        const RideLines(
          toNumber: 3,
          info: RideLegInfo(
            mode: TransportMode.car,
            minutes: 28,
            meters: 6400,
            carFrom: ParkingLot(name: '홍대 공영주차장', x: _baseX, y: _baseY, public: true, meters: 300),
            walkToCarMinutes: 6,
            carTo: ParkingLot(name: '서울숲 공영주차장', x: _baseX, y: _baseY, public: true, meters: 100),
            parkingChecked: true,
          ),
        ),
      );
      expect(find.text('주차한 곳까지 도보 6분'), findsOneWidget);
      expect(find.textContaining('차로 28분 · 6.4km'), findsOneWidget);
      expect(find.text('서울숲 공영주차장에 주차 · 3번까지 도보 2분'), findsOneWidget);
      expect(find.byType(ParkingIcon), findsOneWidget);
    });
  });

  group('탈것 줄 (RideRow)', () {
    testWidgets('어림값을 먼저 보여 준다 (키가 없으면 그대로)', (tester) async {
      await _pump(
        tester,
        RideRow(mode: TransportMode.transit, from: b, to: c, toNumber: 3, departAt: DateTime(2026, 12, 5, 15)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('대중교통 약 21분'), findsOneWidget);
      expect(find.textContaining('· 1,550원'), findsOneWidget);
      expect(find.text('걸으면 58분이라 대중교통으로 이어요'), findsOneWidget);
    });

    testWidgets('자차: 잰 뒤에는 주차장을 찾아봤다고 (못 찾으면 가서 찾아야 한다고)', (tester) async {
      await _pump(
        tester,
        RideRow(mode: TransportMode.car, from: b, to: c, toNumber: 3, departAt: DateTime(2026, 12, 5, 15), carStart: a),
      );
      expect(find.text('3번 근처 주차장에 세우고 걸어요'), findsOneWidget, reason: '어림값');
      await tester.pumpAndSettle();
      expect(find.text('3번 근처 주차장은 가서 찾아야 해요'), findsOneWidget);
      expect(find.textContaining('차로 약 14분'), findsOneWidget, reason: '주말 낮 5.2 + 2.9 × 3km');
    });

    testWidgets('모임 대기실처럼 measure가 false면 어림값만', (tester) async {
      await _pump(
        tester,
        RideRow(
          mode: TransportMode.car,
          from: b,
          to: c,
          toNumber: 3,
          departAt: DateTime(2026, 12, 5, 15),
          carStart: a,
          measure: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3번 근처 주차장에 세우고 걸어요'), findsOneWidget);
    });

    testWidgets('좌표를 모르면 이동 정보 없음', (tester) async {
      await _pump(
        tester,
        RideRow(
          mode: TransportMode.taxi,
          from: b,
          to: _stop('C', 3.3, '15:30 ~ 17:00', coord: false),
          toNumber: 3,
          departAt: DateTime(2026, 12, 5, 15),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('이동 정보 없음'), findsOneWidget);
    });
  });

  group('자차 첫 줄 (CarStartRow)', () {
    testWidgets('1번 근처 주차장을 찾고, 못 찾으면 가서 찾아야 한다고', (tester) async {
      await _pump(tester, CarStartRow(first: a));
      expect(find.text('1번 근처 주차장 찾는 중…'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('1번 근처 주차장은 가서 찾아야 해요'), findsOneWidget);
      expect(find.byType(ParkingIcon), findsOneWidget);
    });
  });

  group('이동 요약 칩 (CourseMoveChips)', () {
    const walks = [WalkInfo(meters: 390, minutes: 6), null];

    testWidgets('대중교통: 걷기 합계(만나는 곳에서 1번 + 장소 사이)와 탈것 횟수·시간', (tester) async {
      await _pump(
        tester,
        CourseMoveChips(
          mode: TransportMode.transit,
          stops: [a, b, c],
          rides: const [false, true],
          walks: walks,
          startMinutes: 4,
          date: saturday,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('걷기 10분'), findsOneWidget);
      expect(find.text('대중교통 1번 · 약 21분'), findsOneWidget);
      expect(find.textContaining('주차'), findsNothing);
    });

    testWidgets('자차: 만나는 곳 대신 주차장에서 걷고, 주차 횟수도', (tester) async {
      await _pump(
        tester,
        CourseMoveChips(
          mode: TransportMode.car,
          stops: [a, b, c],
          rides: const [false, true],
          walks: walks,
          startMinutes: 4,
          date: saturday,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('걷기 6분'), findsOneWidget, reason: '주차장을 못 찾으면 장소 사이 걷기만');
      expect(find.text('차 1번 · 약 14분'), findsOneWidget);
      expect(find.text('주차 2번'), findsOneWidget);
    });

    testWidgets('탈것 구간이 없으면 칩을 두지 않는다', (tester) async {
      await _pump(
        tester,
        CourseMoveChips(
          mode: TransportMode.transit,
          stops: [a, b],
          rides: const [false],
          walks: const [WalkInfo(meters: 390, minutes: 6)],
          startMinutes: 4,
          date: saturday,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('걷기'), findsNothing);
    });
  });

  group('도보 줄 덧붙임 (WalkRow.note)', () {
    testWidgets("자차 코스 첫 도보 줄: '차는 주차장에 두고 걸어요'", (tester) async {
      await _pump(tester, const WalkRow(walk: WalkInfo(meters: 390, minutes: 6), limit: 15, note: '차는 주차장에 두고 걸어요'));
      expect(find.text('도보 6분 · 390m'), findsOneWidget);
      expect(find.text(' · 차는 주차장에 두고 걸어요'), findsOneWidget);
    });

    testWidgets('멀다는 주의가 있으면 주의가 먼저', (tester) async {
      await _pump(tester, const WalkRow(walk: WalkInfo(meters: 1400, minutes: 21), limit: 15, note: '차는 주차장에 두고 걸어요'));
      expect(find.text('조금 멀어요'), findsOneWidget);
      expect(find.text(' · 차는 주차장에 두고 걸어요'), findsNothing);
    });
  });
}
