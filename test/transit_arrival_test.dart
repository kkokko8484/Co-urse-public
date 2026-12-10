import 'package:course_app/models/transport.dart';
import 'package:course_app/services/ride_leg_service.dart';
import 'package:course_app/services/transit_arrival_service.dart';
import 'package:course_app/services/travel_time_service.dart';
import 'package:course_app/widgets/transit_steps_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 버스·지하철 실시간 도착 (2026-12-08): 서버 답 읽기, 방향용 다음 정류장, '타는 법' 창 표시
void main() {
  group('서버 답 읽기', () {
    test('ok인 답만 도착 목록으로', () {
      expect(
        TransitArrivalService.parse({
          'ok': true,
          'arrivals': [
            {'text': '3분 후', 'sub': '2정거장 전'},
            {'text': '12분 후', 'sub': ''},
          ],
        }).map((a) => a.label),
        ['3분 후 · 2정거장 전', '12분 후'],
      );
      expect(TransitArrivalService.parse({'ok': false, 'reason': 'no-match'}), isEmpty);
      expect(TransitArrivalService.parse(null), isEmpty);
    });

    test('서버에 타는 곳·노선·다음 정류장을 보내고, 4곳까지만 묻는다', () async {
      List<Map<String, String>>? sent;
      final service = TransitArrivalService(call: (rides) async {
        sent = rides;
        return [for (final _ in rides) {'ok': true, 'arrivals': [{'text': '곧 도착'}]}];
      });
      final rides = List.generate(
        6,
        (i) => TransitRide(kind: 'BUS', line: '7016', from: '정류장$i', next: '다음$i'),
      );
      final got = await service.arrivals(rides);
      expect(sent!.length, 4);
      expect(sent!.first, {'kind': 'BUS', 'line': '7016', 'from': '정류장0', 'next': '다음0'});
      expect(got!.length, 4);
    });

    test('서버 오류면 null', () async {
      final service = TransitArrivalService(call: (_) async => throw Exception('down'));
      expect(await service.arrivals(const [TransitRide(kind: 'SUBWAY', line: '2호선', from: '시청')]), isNull);
    });
  });

  test('카카오 응답의 두 번째 정류장이 다음 정류장 (방향 고르기용)', () {
    final steps = TravelTimeService.stepsOf([
      {
        'properties': {
          'type': 'SUBWAY',
          'time': 600,
          'distance': 5000,
          'stops': [
            {'name': '시청'},
            {'name': '충정로(경기대입구)'},
            {'name': '아현'},
          ],
          'vehicles': [
            {'name': '2호선', 'type': ''},
          ],
        },
      },
    ]);
    expect(steps.single.ride!.next, '충정로(경기대입구)');
    expect(steps.single.ride!.to, '아현');
  });

  test('서울 밖 지하철은 도시 이름을 붙이고, 타는 곳 좌표를 같이 둔다 (2026-12-09 전국)', () {
    Map<String, dynamic> step(String line, List<double> point) => {
          'properties': {
            'type': 'SUBWAY',
            'time': 455,
            'distance': 3700,
            'stops': [
              {'name': 'A'},
              {'name': 'B'},
            ],
            'vehicles': [
              {'name': line, 'type': '일반'},
            ],
          },
          'path': {
            'points': [point],
          },
        };
    final steps = TravelTimeService.stepsOf([
      step('1호선', [129.0593, 35.1579]), // 부산 서면 (카카오는 '1호선'으로만 준다)
      step('3호선', [128.5900, 35.8569]), // 대구 명덕
      step('2호선', [126.9237, 37.5571]), // 서울 홍대입구
      step('1호선', [127.0005, 37.2656]), // 수원 (수도권 1호선은 그대로)
    ]);
    expect([for (final s in steps) s.ride!.line], ['부산 1호선', '대구 3호선', '2호선', '1호선']);
    expect(steps.first.ride!.fromX, 129.0593);
    expect(steps.first.ride!.fromY, 35.1579);
  });

  group('타는 법 창', () {
    const info = RideLegInfo(
      mode: TransportMode.transit,
      minutes: 25,
      meters: 5300,
      steps: [
        TransitStep(seconds: 300, meters: 300, walkTo: '시청'),
        TransitStep(
          seconds: 600,
          meters: 5000,
          ride: TransitRide(kind: 'SUBWAY', line: '2호선', from: '시청', to: '아현', stops: 2, next: '충정로'),
        ),
      ],
    );

    Future<void> pump(WidgetTester tester, TransitArrivalService service) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TransitStepsSheet(
            info: info,
            fromName: '카페',
            toNumber: 2,
            toName: '식당',
            onOpenMap: () {},
            arrivalService: service,
          ),
        ),
      ));
    }

    testWidgets('도착 시간을 타는 곳 아래에 보여 주고 새로고침하면 다시 묻는다', (tester) async {
      var calls = 0;
      await pump(
        tester,
        TransitArrivalService(call: (_) async {
          calls++;
          return [
            {
              'ok': true,
              'arrivals': [
                {'text': '2분 후', 'sub': '성수행'},
                {'text': '9분 후', 'sub': '성수행'},
              ],
            },
          ];
        }),
      );
      await tester.pump();
      expect(find.text('2분 후 · 성수행'), findsOneWidget);
      expect(find.text('다음 9분 후'), findsOneWidget);
      expect(find.textContaining('실시간 도착 ·'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('transit-refresh')));
      await tester.pump();
      expect(calls, 2);
    });

    testWidgets('못 받으면 카카오맵 안내로 돌아간다', (tester) async {
      await pump(tester, TransitArrivalService(call: (_) async => throw Exception('down')));
      await tester.pump();
      expect(find.text('버스·지하철 실시간 도착은 카카오맵에서 볼 수 있어요'), findsOneWidget);
    });
  });
}
