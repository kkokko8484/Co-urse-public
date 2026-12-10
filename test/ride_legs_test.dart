import 'dart:convert';
import 'dart:math' as math;

import 'package:course_app/app_colors.dart';
import 'package:course_app/data/seoul_areas.dart';
import 'package:course_app/models/group.dart';
import 'package:course_app/models/group_opinion.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/group_consensus.dart';
import 'package:course_app/services/group_recommend_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/parking_service.dart';
import 'package:course_app/services/reach_service.dart';
import 'package:course_app/services/ride_leg_service.dart';
import 'package:course_app/services/ride_legs.dart';
import 'package:course_app/services/travel_time_service.dart';
import 'package:course_app/widgets/course_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-05 이동 수단 연결 (docs/specs/transport_modes.md 8절, 시안 v17):
/// 탈것 구간 나누기 · 탈것 구간 앞 시간 비우기 · 탈것 줄 글자 · 주차장 고르기 · 모임 먼 곳 비교

const _baseX = 126.9235; // 홍대입구역 근처
const _baseY = 37.5571;

/// 기준점에서 북쪽으로 [km] 떨어진 (경도, 위도). 직선거리가 정확히 [km]가 된다.
(double, double) _north(double km) => (_baseX, _baseY + km / 6371 * 180 / math.pi);

CourseStop _stop(String name, double km, String time, {bool coord = true}) {
  final p = _north(km);
  return CourseStop(
    category: '식사',
    timeRange: time,
    name: name,
    info: '',
    icon: Icons.restaurant,
    color: Colors.orange,
    x: coord ? p.$1 : null,
    y: coord ? p.$2 : null,
  );
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  final saturday = DateTime(2026, 12, 5);

  setUp(() {
    TravelTimeService.forgetAll();
    ParkingService.forgetAll();
  });

  group('탈것 구간 나누기 (RideLegs.isRide)', () {
    test('탈것을 고르고 걸어서 기준(15분)이 넘는 구간만', () {
      final a = _north(0);
      expect(RideLegs.isRide(TransportMode.transit, 15, a, _north(0.75)), isFalse, reason: '걸어서 15분');
      expect(RideLegs.isRide(TransportMode.transit, 15, a, _north(0.8)), isTrue, reason: '걸어서 16분');
      expect(RideLegs.isRide(TransportMode.taxi, 15, a, _north(3)), isTrue);
      expect(RideLegs.isRide(TransportMode.car, 15, a, _north(3)), isTrue);
    });

    test('걷기만이면 멀어도, 좌표를 모르면 탈것 구간이 아니다', () {
      expect(RideLegs.isRide(TransportMode.walk, 15, _north(0), _north(3)), isFalse);
      expect(RideLegs.isRide(TransportMode.transit, 15, null, _north(3)), isFalse);
      expect(RideLegs.isRide(TransportMode.transit, 15, _north(0), null), isFalse);
    });

    test('걷는 거리가 먼 곳 피하기면 걸어서 10분이 넘을 때부터', () {
      final limit = TransportRules.walkLimit(avoidLongWalk: true);
      expect(limit, 10);
      expect(RideLegs.isRide(TransportMode.transit, limit, _north(0), _north(0.6)), isTrue, reason: '걸어서 12분');
      expect(RideLegs.isRide(TransportMode.transit, 15, _north(0), _north(0.6)), isFalse);
    });

    test('코스 화면들이 쓰는 구간 목록 (RideLegService.ridesOf)', () {
      final stops = [
        _stop('A', 0, '12:00 ~ 13:30'),
        _stop('B', 0.3, '13:30 ~ 15:00'),
        _stop('C', 3.3, '15:00 ~ 17:00'),
      ];
      expect(RideLegService.ridesOf(stops, TransportMode.transit, 15), [false, true]);
      expect(RideLegService.ridesOf(stops, TransportMode.walk, 15), [false, false]);
      final noCoord = [stops[0], stops[1], _stop('C', 3.3, '15:00 ~ 17:00', coord: false)];
      expect(RideLegService.ridesOf(noCoord, TransportMode.car, 15), [false, false]);
    });
  });

  group('탈것 구간 앞 시간 비우기', () {
    test('비울 시간 = 어림 시간 + 타고 내리기 5분 (자차는 주차 10분 더), 5분 단위로 올림', () {
      final sat14 = DateTime(2026, 12, 5, 14);
      // 대중교통 13.6 + 2.6 × 3km = 21분 → 26 → 30
      expect(RideLegs.gapMinutes(TransportMode.transit, 3, sat14), 30);
      // 주말 낮 5.2 + 2.9 × 3km = 14분 → 택시 19 → 20, 자차 29 → 30
      expect(RideLegs.gapMinutes(TransportMode.taxi, 3, sat14), 20);
      expect(RideLegs.gapMinutes(TransportMode.car, 3, sat14), 30);
    });

    test('탈것 구간으로 가는 칸만 늦게 시작한다 (그 칸이 짧아진다)', () {
      final coords = [_north(0), _north(0.3), _north(3.3)];
      const times = ['12:00 ~ 13:30', '13:30 ~ 15:00', '15:00 ~ 17:00'];
      final shifted = RideLegs.withRides(
        mode: TransportMode.transit,
        walkLimit: 15,
        coords: coords,
        times: times,
        date: saturday,
      );
      expect(shifted, ['12:00 ~ 13:30', '13:30 ~ 15:00', '15:30 ~ 17:00']);

      expect(RideLegs.withRides(mode: TransportMode.walk, walkLimit: 15, coords: coords, times: times, date: saturday), times);
      expect(
        RideLegs.withRides(mode: TransportMode.transit, walkLimit: 15, coords: coords.take(2).toList(), times: times),
        times,
        reason: '좌표와 칸 수가 다르면 그대로',
      );
    });

    test('장소에는 30분은 남긴다', () {
      expect(RideLegs.shiftTimes(['18:00 ~ 19:00', '19:00 ~ 19:40'], [0, 30]), ['18:00 ~ 19:00', '19:10 ~ 19:40']);
      expect(RideLegs.shiftTimes(['18:00 ~ 19:00', '19:00 ~ 19:30'], [0, 30]), ['18:00 ~ 19:00', '19:00 ~ 19:30']);
    });

    test('늦춘 시작을 되돌린다 (모임 의견을 합쳐 탈것 구간이 바뀌었을 때)', () {
      expect(
        RideLegs.unshiftTimes(['12:00 ~ 13:30', '13:30 ~ 15:00', '15:30 ~ 17:00']),
        ['12:00 ~ 13:30', '13:30 ~ 15:00', '15:00 ~ 17:00'],
      );
      expect(RideLegs.unshiftTimes(['12:00 ~ 13:00', '16:00 ~ 17:00']), ['12:00 ~ 13:00', '16:00 ~ 17:00'],
          reason: '2시간 넘게 떨어진 칸은 그대로');
      expect(RideLegs.unshiftTimes(['22:00 ~ 23:30', '23:50 ~ 01:00']), ['22:00 ~ 23:30', '23:30 ~ 01:00'], reason: '자정 넘김');
    });

    test('칸 시간 읽기와 구간 출발 시각', () {
      expect(RideLegs.parseRange('18:00 ~ 19:30'), (1080, 1170));
      expect(RideLegs.parseRange('23:00 ~ 01:00'), (1380, 1500));
      expect(RideLegs.parseRange('시간 미정'), isNull);

      expect(RideLegService.departAt(saturday, '18:00 ~ 19:30'), DateTime(2026, 12, 5, 19, 30));
      expect(RideLegService.departAt(saturday, '23:00 ~ 01:00'), DateTime(2026, 12, 6, 1));
      expect(RideLegService.departAt(saturday, ''), DateTime(2026, 12, 5, 12));
    });
  });

  group('먼 곳 후보 동네 (RideLegs.farAreas)', () {
    TownArea area(String name) =>
        TownArea('T-$name', name, official: name, gu: '마포구', region: SeoulRegion.values.first, lat: _baseY, lng: _baseX);
    AreaReach reach(String name, int minutes, {bool walkable = false}) =>
        AreaReach(area: area(name), minutes: minutes, km: minutes / 5, walkable: walkable);

    test('걸어서 가까운 동네는 빼고, 대표 동네 먼저, 그다음 가까운 순으로 2곳', () {
      final result = ReachResult(
        mode: TransportMode.transit,
        at: DateTime(2026, 12, 5, 12),
        areas: [reach('연남동', 10, walkable: true), reach('서촌', 12), reach('망원', 14), reach('성수', 19), reach('여의도', 27)],
      );
      expect([for (final a in RideLegs.farAreas(result, ReachRange.within20)) a.area.name], ['성수', '서촌']);
      expect([for (final a in RideLegs.farAreas(result, ReachRange.within30)) a.area.name], ['성수', '여의도']);
    });

    // 2026-12-05 기기 확인: 가좌역에서 대중교통 20분 안 [연남동 0.95km · 홍대 1.55km · DMC 2.3km · 신촌·이대 2.6km]
    // 대표 동네(연남동·홍대)를 먼저 찾았는데 근처 코스가 이미 연남동이라 탈것 구간이 생기지 않았다.
    test('걸어서 잇는 코스로도 닿는 동네(걸어서 15분×2 안)는 뒤로, 그런 곳만 있으면 그대로', () {
      AreaReach at(String name, double km, int minutes) => AreaReach(area: area(name), minutes: minutes, km: km, walkable: false);
      final gajwa = ReachResult(
        mode: TransportMode.transit,
        at: DateTime(2026, 12, 5, 15),
        areas: [at('연남동', 0.95, 16), at('홍대', 1.55, 19), at('DMC', 2.3, 18), at('신촌·이대', 2.6, 20)],
      );
      // 연남동 걸어서 18분·홍대 30분 → 뒤로, DMC 45분·신촌·이대 50분 → 앞 (대표 동네가 아니라 가까운 순)
      expect([for (final a in RideLegs.farAreas(gajwa, ReachRange.within20)) a.area.name], ['DMC', '신촌·이대']);
      // 오래 걷기 싫으면(10분) 10×2 = 20분까지만 걸어서 닿는다고 본다: 홍대(30분)는 다시 앞으로, 대표 동네라 맨 앞
      expect(
        [for (final a in RideLegs.farAreas(gajwa, ReachRange.within20, walkLimit: 10)) a.area.name],
        ['홍대', 'DMC'],
      );
      final onlyNear = ReachResult(
        mode: TransportMode.transit,
        at: DateTime(2026, 12, 5, 15),
        areas: [at('연남동', 0.95, 16), at('홍대', 1.55, 19)],
      );
      expect([for (final a in RideLegs.farAreas(onlyNear, ReachRange.within20)) a.area.name], ['연남동', '홍대']);
    });
  });

  group('탈것 줄 글자 (RideLegInfo)', () {
    const line2 = TransitRide(kind: 'SUBWAY', line: '수도권 2호선', from: '홍대입구', to: '합정', stops: 1);
    const bus271 = TransitRide(kind: 'BUS', line: '271', lineType: '간선', from: '합정역', to: '망원시장', stops: 3);

    test('지하철: 첫 줄 시간, 둘째 줄 어디서 어디까지와 왜 타는지', () {
      const info = RideLegInfo(
        mode: TransportMode.transit,
        minutes: 13,
        meters: 2600,
        fare: 1550,
        rides: [line2],
        walkMinutes: 25,
      );
      expect(info.kindLabel, '지하철');
      expect(info.headline, '지하철 13분');
      expect(info.fareLabel, '1,550원');
      expect(info.reason, '홍대입구 → 합정 1정거장 · 걸으면 25분이라 지하철로 이어요');
      expect(info.toCarLine, isNull);
    });

    test('버스 요금이 범위로 오면 범위로, 갈아타면 횟수도', () {
      const bus = RideLegInfo(mode: TransportMode.transit, minutes: 18, meters: 3000, fare: 1500, fareMax: 2500, rides: [bus271], walkMinutes: 20);
      expect(bus.kindLabel, '버스');
      expect(bus.fareLabel, '1,500~2,500원');
      expect(bus.reason, '합정역 → 망원시장 3정거장 · 걸으면 20분이라 버스로 이어요');

      const mixed = RideLegInfo(
        mode: TransportMode.transit,
        minutes: 24,
        meters: 4000,
        fare: 0,
        fareMax: 2500,
        rides: [line2, bus271],
        transfers: 1,
        walkMinutes: 40,
      );
      expect(mixed.kindLabel, '대중교통');
      expect(mixed.headline, '대중교통 24분');
      expect(mixed.fareLabel, '~2,500원');
      expect(mixed.reason, '홍대입구 → 망원시장 4정거장 · 갈아타기 1번 · 걸으면 40분이라 대중교통으로 이어요');
    });

    test("어림값은 '약'", () {
      const info = RideLegInfo(mode: TransportMode.transit, minutes: 21, meters: 3900, estimated: true, fare: 1550, walkMinutes: 58);
      expect(info.headline, '대중교통 약 21분');
      expect(info.reason, '걸으면 58분이라 대중교통으로 이어요');
    });

    test('택시: 시간·요금, 걸을 때와 대중교통과 견준 이유', () {
      const info = RideLegInfo(mode: TransportMode.taxi, minutes: 13, meters: 4000, fare: 6800, walkMinutes: 50, transitMinutes: 35);
      expect(info.kindLabel, '택시');
      expect(info.headline, '택시 13분 · 약 6,800원');
      expect(info.reason, '걸으면 50분, 대중교통도 약 35분이라 택시로 이어요');
      expect(const RideLegInfo(mode: TransportMode.taxi, minutes: 13, meters: 4000).headline, '택시 13분');
    });

    test('자차: 주차한 곳까지 걷기 · 차로 가는 시간과 거리 · 도착해서 세울 곳', () {
      const from = ParkingLot(name: '홍대 공영주차장', x: _baseX, y: _baseY, public: true, meters: 300);
      const to = ParkingLot(name: '서울숲 공영주차장', x: _baseX, y: _baseY, public: true, meters: 100);
      const info = RideLegInfo(
        mode: TransportMode.car,
        minutes: 28,
        meters: 6400,
        carFrom: from,
        walkToCarMinutes: 6,
        carTo: to,
        parkingChecked: true,
      );
      expect(info.kindLabel, '차');
      expect(info.headline, '차로 28분 · 6.4km');
      expect(info.reason, '');
      expect(info.toCarLine, '주차한 곳까지 도보 6분');
      expect(info.parkLine(3), '서울숲 공영주차장에 주차 · 3번까지 도보 2분');

      const notFound = RideLegInfo(mode: TransportMode.car, minutes: 28, meters: 6400, parkingChecked: true);
      expect(notFound.toCarLine, isNull);
      expect(notFound.parkLine(3), '3번 근처 주차장은 가서 찾아야 해요');
      const notLooked = RideLegInfo(mode: TransportMode.car, minutes: 28, meters: 6400);
      expect(notLooked.parkLine(3), '3번 근처 주차장에 세우고 걸어요');
    });

    test('금액 쉼표와 조사 (로/으로)', () {
      expect(RideLegInfo.won(500), '500');
      expect(RideLegInfo.won(1550), '1,550');
      expect(RideLegInfo.won(1234567), '1,234,567');
      expect(RideLegInfo.ro('지하철'), '로');
      expect(RideLegInfo.ro('버스'), '로');
      expect(RideLegInfo.ro('대중교통'), '으로');
      expect(RideLegInfo.ro('KTX'), '로');
      expect(RideLegInfo.ro(''), '로');
    });
  });

  group('탈것 구간 재기 (RideLegService)', () {
    final unconfigured = RideLegService(travel: TravelTimeService(apiKey: ''));
    final from = _north(0);
    final to = _north(3);
    final sat14 = DateTime(2026, 12, 5, 14);

    test('어림: 대중교통은 시간대와 상관없이, 택시는 약속 시간대·요금까지', () {
      final transit = unconfigured.estimate(mode: TransportMode.transit, from: from, to: to, departAt: sat14);
      expect(transit.mode, TransportMode.transit);
      expect(transit.estimated, isTrue);
      expect(transit.minutes, 21);
      expect(transit.fare, 1550);
      expect(transit.walkMinutes, 58, reason: '3km × 1.3 ÷ 67m');

      final taxi = unconfigured.estimate(mode: TransportMode.taxi, from: from, to: to, departAt: sat14);
      expect(taxi.minutes, 14, reason: '주말 낮 5.2 + 2.9 × 3km');
      expect(taxi.meters, 4050);
      expect(taxi.fare, 7900, reason: '기본 4,800 + 거리 + 막힘');
      expect(taxi.transitMinutes, 21);
      expect(taxi.headline, '택시 약 14분 · 약 7,900원');
    });

    test('키가 없으면 API를 부르지 않고 어림값 (자차는 주차장도 못 찾았다고)', () async {
      final transit = await unconfigured.measure(mode: TransportMode.transit, from: from, to: to, departAt: sat14);
      expect(transit.estimated, isTrue);
      expect(transit.minutes, 21);

      final car = await unconfigured.measure(mode: TransportMode.car, from: from, to: to, departAt: sat14, carNear: from);
      expect(car.estimated, isTrue);
      expect(car.minutes, 14);
      expect(car.parkingChecked, isTrue);
      expect(car.carFrom, isNull);
      expect(car.parkLine(2), '2번 근처 주차장은 가서 찾아야 해요');
      expect(await unconfigured.startParking(from), isNull);
    });

    test('대중교통 잰 값: 타는 노선·정거장·범위 요금·카카오맵 링크', () async {
      final calls = <http.Request>[];
      final service = RideLegService(travel: TravelTimeService(apiKey: 'test-key', now: () => sat14));
      final info = await http.runWithClient(
        () => service.measure(mode: TransportMode.transit, from: from, to: to, departAt: sat14),
        () => MockClient((request) async {
          calls.add(request);
          return _json({
            'status': 'OK',
            'properties': {'total': 1, 'landingURL': 'https://map.kakao.com/link/by/traffic/test'},
            'routes': [
              {
                'properties': {
                  'type': 'BUS_AND_SUBWAY',
                  'totalDistance': 3500,
                  'totalTime': 1080,
                  'transfers': 1,
                  'fare': {'min': 1500, 'max': 2500},
                },
                'steps': [
                  {
                    'properties': {'type': 'WALK'},
                  },
                  {
                    'properties': {
                      'type': 'SUBWAY',
                      'stops': [
                        {'name': '홍대입구'},
                        {'name': '합정'},
                      ],
                      'vehicles': [
                        {'name': '수도권 2호선', 'type': '수도권'},
                      ],
                    },
                  },
                  {
                    'properties': {
                      'type': 'BUS',
                      'stops': [
                        {'name': '합정역'},
                        {'name': '망원역'},
                        {'name': '망원우체국'},
                        {'name': '망원시장'},
                      ],
                      'vehicles': [
                        {'name': '271', 'type': '간선'},
                      ],
                    },
                  },
                ],
              },
            ],
          });
        }),
      );

      expect(calls, hasLength(1));
      expect(calls.single.url.path, '/v2/routing/publictraffic');
      expect(info.estimated, isFalse);
      expect(info.minutes, 18);
      expect(info.fare, 1500);
      expect(info.fareMax, 2500);
      expect([for (final r in info.rides) '${r.kind} ${r.line} ${r.from}→${r.to} ${r.stops}'], [
        'SUBWAY 수도권 2호선 홍대입구→합정 1',
        'BUS 271 합정역→망원시장 3',
      ]);
      expect(info.kakaoMapUrl, 'https://map.kakao.com/link/by/traffic/test');
      expect(info.headline, '대중교통 18분');
      expect(info.fareLabel, '1,500~2,500원');
      expect(info.reason, '홍대입구 → 망원시장 4정거장 · 갈아타기 1번 · 걸으면 58분이라 대중교통으로 이어요');

      // 같은 구간은 메모리에서 꺼낸다 (다시 묻지 않는다)
      await http.runWithClient(
        () => service.measure(mode: TransportMode.transit, from: from, to: to, departAt: sat14),
        () => MockClient((request) async {
          calls.add(request);
          return _json({});
        }),
      );
      expect(calls, hasLength(1));
    });
  });

  group('주차장 고르기 (ParkingService)', () {
    KakaoPlace lot(String name, int distance, {double x = 127.0, double y = 37.5}) => KakaoPlace(
          id: name,
          name: name,
          categoryName: '교통,수송 > 교통시설 > 주차장',
          addressName: '',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: x,
          y: y,
          distance: distance,
        );

    test('가장 가까운 곳, 공영이 150m 안쪽으로만 더 멀면 공영', () {
      expect(ParkingService.pick([lot('A 주차장', 120), lot('B 공영주차장', 250)], 127.0, 37.5)?.name, 'B 공영주차장');
      expect(ParkingService.pick([lot('A 주차장', 120), lot('B 공영주차장', 300)], 127.0, 37.5)?.name, 'A 주차장');
      expect(ParkingService.pick([lot('B 공영주차장', 80), lot('A 주차장', 120)], 127.0, 37.5)?.public, isTrue);
    });

    test('좌표가 없는 곳은 빼고, 없으면 null', () {
      expect(ParkingService.pick([lot('좌표 없음', 50, x: 0, y: 0)], 127.0, 37.5), isNull);
      expect(ParkingService.pick(const [], 127.0, 37.5), isNull);
    });

    test('걷는 분은 최소 1분', () {
      expect(const ParkingLot(name: '바로 앞', x: 127, y: 37.5, meters: 0).walkMinutes, 1);
      expect(const ParkingLot(name: '조금 먼', x: 127, y: 37.5, meters: 400).walkMinutes, 8);
    });

    test('카카오 키가 없으면 묻지 않고 null', () async {
      expect(await ParkingService().nearest(127.0, 37.5), isNull);
    });
  });

  group('코스 엔진 칸 (CourseApiService)', () {
    CourseFlowData flow(TransportMode mode) => CourseFlowData(mode: FlowMode.solo)..transportMode = mode;

    test('탈것은 마지막 칸으로 가는 한 번만', () {
      expect(CourseApiService.rideSlotFor(flow(TransportMode.transit), ['식사', '카페', '활동']), '활동');
      expect(CourseApiService.rideSlotFor(flow(TransportMode.car), ['식사', '카페']), '카페');
      expect(CourseApiService.rideSlotFor(flow(TransportMode.transit), ['식사']), isNull);
      expect(CourseApiService.rideSlotFor(flow(TransportMode.walk), ['식사', '카페', '활동']), isNull);
    });

    test('자차면 술집을 맨 끝으로 (1번으로 고정한 술집은 그대로)', () {
      expect(CourseApiService.orderForTransport(flow(TransportMode.car), ['술집', '식사', '카페']), ['식사', '카페', '술집']);
      expect(CourseApiService.orderForTransport(flow(TransportMode.car), ['술집', '식사'], startSlot: '술집'), ['술집', '식사']);
      expect(CourseApiService.orderForTransport(flow(TransportMode.taxi), ['술집', '식사', '카페']), ['술집', '식사', '카페']);
      expect(CourseApiService.orderForTransport(flow(TransportMode.car), ['식사', '카페']), ['식사', '카페']);
    });

    test('탈것이면 걷는 기준이 15분(걷는 거리가 먼 곳 피하기면 10분)', () {
      final data = flow(TransportMode.transit)..maxWalkMinutes = 20;
      expect(data.walkLimit, 15);
      data.avoidFactors.add('걷는 거리가 먼 곳');
      expect(data.walkLimit, 10);
      expect((flow(TransportMode.walk)..maxWalkMinutes = 20).walkLimit, 20);
    });
  });

  group('모임: 탈것으로 가는 곳 (GroupConsensus)', () {
    GroupPoolPlace place(String id, double km, {bool ride = false}) {
      final p = _north(km);
      return GroupPoolPlace(slot: '식사', placeId: id, name: id, categoryName: '', x: p.$1, y: p.$2, ride: ride);
    }

    test('탈것으로 가는 곳까지는 걷는 거리에 넣지 않는다', () {
      expect(GroupConsensus.gapMeters(place('a', 0), place('b', 3, ride: true)), 0);
      expect(GroupConsensus.gapMeters(place('a', 0), place('b', 3)), closeTo(3000, 1));
      expect(GroupConsensus.legMeters([place('a', 0), place('b', 0.3), place('c', 3.3, ride: true)]), closeTo(300, 1));
    });

    test('먼 곳 코스는 공평 순서로 확실히 나을 때만', () {
      // 0.5 미만인 사람이 줄면
      expect(GroupConsensus.farIsClearlyBetter((low: 0, lowest: 0.6, mean: 0.7), (low: 1, lowest: 0.45, mean: 0.7)), isTrue);
      // 2026-12-07 (G2, 사용자 "모두의 만족도가 높은 게 낫지 않나"): 0.5 미만인 사람이 줄면 가장 덜 맞는 사람이 더 낮아져도 간다.
      // 처음 코스를 고르는 공평 순서(0.5 미만 수 → 주인공 → 가장 덜 맞는 사람)와 같다. 12/05~12/07에는 막았다.
      expect(GroupConsensus.farIsClearlyBetter((low: 1, lowest: 0.40, mean: 0.7), (low: 2, lowest: 0.45, mean: 0.6)), isTrue);
      // 0.5 미만인 사람이 늘면 아니다
      expect(GroupConsensus.farIsClearlyBetter((low: 1, lowest: 0.45, mean: 0.9), (low: 0, lowest: 0.55, mean: 0.6)), isFalse);
      // 같으면 가장 덜 맞는 사람이 15% 넘게 (0.60 → 0.69 이상)
      expect(GroupConsensus.farIsClearlyBetter((low: 0, lowest: 0.70, mean: 0.7), (low: 0, lowest: 0.60, mean: 0.7)), isTrue);
      expect(GroupConsensus.farIsClearlyBetter((low: 0, lowest: 0.68, mean: 0.9), (low: 0, lowest: 0.60, mean: 0.7)), isFalse);
      // 그것도 같으면 평균이 15% 넘게
      expect(GroupConsensus.farIsClearlyBetter((low: 0, lowest: 0.6, mean: 0.81), (low: 0, lowest: 0.6, mean: 0.70)), isTrue);
      expect(GroupConsensus.farIsClearlyBetter((low: 0, lowest: 0.6, mean: 0.80), (low: 0, lowest: 0.6, mean: 0.70)), isFalse);
    });

    test('G2 강남 4명 (12/07 기기): 0.5 미만 1명인 먼 곳이 0.5 미만 2명인 근처 코스보다 낫다', () {
      // 먼 곳 노랑저고리 → 노스텔지어 / 근처 우동명가 → 바틀드 (민지·준호·서연·지훈)
      final far = GroupConsensus.summaryOf({'민지': 1.00, '준호': 1.00, '서연': 0.20, '지훈': 0.51});
      final near = GroupConsensus.summaryOf({'민지': 0.30, '준호': 0.47, '서연': 0.73, '지훈': 0.57});
      expect((far.low, near.low), (1, 2));
      expect(far.lowest < near.lowest, isTrue);
      expect(GroupConsensus.farIsClearlyBetter(far, near), isTrue);
      // 거꾸로(근처가 먼 곳 숫자)면 가지 않는다
      expect(GroupConsensus.farIsClearlyBetter(near, far), isFalse);
    });

    test('0.5 미만인 사람 수가 같으면 주인공이 0.5 아래가 아닌 쪽 (12/07 결정 A, 처음 코스와 같은 순서)', () {
      // 먼 곳은 주인공을 지키고 근처는 못 지키면, 가장 덜 맞는 사람이 조금 낮아도 먼 곳
      expect(
        GroupConsensus.farIsClearlyBetter((low: 1, lowest: 0.30, mean: 0.7), (low: 1, lowest: 0.32, mean: 0.7),
            farKeepsHonoree: true, nearKeepsHonoree: false),
        isTrue,
      );
      // 근처가 주인공을 지키면, 먼 곳이 가장 덜 맞는 사람을 15% 넘게 올려도 근처 그대로
      expect(
        GroupConsensus.farIsClearlyBetter((low: 1, lowest: 0.45, mean: 0.7), (low: 1, lowest: 0.30, mean: 0.7),
            farKeepsHonoree: false, nearKeepsHonoree: true),
        isFalse,
      );
      // 둘 다 지키면(주인공이 없을 때와 같다) 15% 규칙
      expect(
        GroupConsensus.farIsClearlyBetter((low: 1, lowest: 0.45, mean: 0.7), (low: 1, lowest: 0.30, mean: 0.7)),
        isTrue,
      );
      // 0.5 미만인 사람 수가 먼저다: 먼 곳이 주인공을 지켜도 0.5 미만이 늘면 가지 않는다
      expect(
        GroupConsensus.farIsClearlyBetter((low: 2, lowest: 0.45, mean: 0.7), (low: 1, lowest: 0.30, mean: 0.7),
            farKeepsHonoree: true, nearKeepsHonoree: false),
        isFalse,
      );
    });
  });

  group('노선 색 (RideStyle)', () {
    test('지하철은 노선 색, 긴 이름부터 맞춘다', () {
      expect(RideStyle.lineColor(const TransitRide(kind: 'SUBWAY', line: '수도권 2호선')), const Color(0xFF00843D));
      expect(RideStyle.lineColor(const TransitRide(kind: 'SUBWAY', line: '인천2호선')), const Color(0xFFED8B00));
      expect(RideStyle.lineColor(const TransitRide(kind: 'SUBWAY', line: '수도권 9호선')), const Color(0xFFBDB092));
    });

    test('버스는 종류 색, 모르면 회색', () {
      expect(RideStyle.lineColor(const TransitRide(kind: 'BUS', line: '271', lineType: '간선')), const Color(0xFF3D5BAB));
      expect(RideStyle.lineColor(const TransitRide(kind: 'BUS', line: '7016', lineType: '지선')), const Color(0xFF5BB025));
      expect(RideStyle.lineColor(const TransitRide(kind: 'BUS', line: '100')), AppColors.textSecondary);
    });

    test("배지 글자: '수도권'을 떼고, 밝은 노선 색에는 검은 글자", () {
      expect(RideStyle.lineLabel(const TransitRide(kind: 'SUBWAY', line: '수도권 2호선')), '2호선');
      expect(RideStyle.lineLabel(const TransitRide(kind: 'BUS', line: '271')), '271');
      expect(RideStyle.lineTextColor(const Color(0xFF00843D)), Colors.white);
      expect(RideStyle.lineTextColor(const Color(0xFFBDB092)), AppColors.textPrimary);
    });
  });

  // 8절 3번: AI 지시 문장에 이동 방법과 탈것 구간 (먼 곳은 AI가 고른 뒤 코드가 바꾸므로 '걸어서'라고 쓰지 않게)
  group('AI 지시 문장 (이동 방법·탈것 구간)', () {
    CourseFlowData flow(TransportMode mode) => CourseFlowData(mode: FlowMode.solo)..transportMode = mode;

    test('걷기만이면 말투 규칙에 이동 줄이 없다 (예전 문장 그대로)', () {
      expect(AiCourseService.wordingRules(flow(TransportMode.walk)), isNot(contains('이동:')));
    });

    test('탈것이면 어떤 탈것으로 먼 곳만 옮겨 가는지, 걷기만 하는 코스라고·시간·요금은 쓰지 말라고', () {
      final transit = AiCourseService.wordingRules(flow(TransportMode.transit));
      expect(transit, contains('- 이동: 가까운 곳은 걷고, 걸어서 가기 먼 곳만 대중교통으로 한 번 옮겨 가.'));
      expect(transit, contains('걷기만 하는 코스'));
      expect(transit, contains('이동 시간·요금은 쓰지 마'));
      expect(AiCourseService.wordingRules(flow(TransportMode.taxi)), contains('먼 곳만 택시로 한 번 옮겨 가'));
      expect(AiCourseService.wordingRules(flow(TransportMode.car)), contains('먼 곳만 차로 한 번 옮겨 가'));
    });

    test('탈것 표시: 대중교통으로 · 택시로 · 차로 이동', () {
      expect(AiCourseService.rideMark(TransportMode.transit), '대중교통으로 이동');
      expect(AiCourseService.rideMark(TransportMode.taxi), '택시로 이동');
      expect(AiCourseService.rideMark(TransportMode.car), '차로 이동');
    });

    test("거리 규칙: 걸어서 고르는 칸은 예전 그대로, 탈것으로 가는 칸만 고를 때는 '조금 걷지만' 대신 탈것", () {
      expect(
        AiCourseService.distanceRule(15),
        '- 후보는 모두 걸어서 15분 안이야. 거리보다 이 사람의 취향과 검증된 정도(위쪽 후보)를 우선해.\n'
        '  11분 넘게 걷는 곳을 고르면 이유에 "조금 걷지만 ~" 하고 짧게 밝혀.',
      );
      final ride = AiCourseService.distanceRule(15, ride: '대중교통으로');
      expect(ride, contains('이 칸은 앞 장소에서 대중교통으로 옮겨 가는 곳이야'));
      expect(ride, isNot(contains('조금 걷지만')));
    });

    test('혼자 코스: 앞 장소에서 탈것으로 가는 장소 번호 (걷기만·좌표 없음은 빈 집합)', () {
      final stops = [_stop('A', 0, '12:00 ~ 13:30'), _stop('B', 0.3, '13:30 ~ 15:00'), _stop('C', 3.3, '15:30 ~ 17:00')];
      expect(CourseApiService.rideStops(TransportMode.transit, 15, stops), {2});
      expect(CourseApiService.rideStops(TransportMode.walk, 15, stops), isEmpty);
      expect(
        CourseApiService.rideStops(TransportMode.transit, 15, [stops[0], stops[1], _stop('C', 3.3, '15:30 ~ 17:00', coord: false)]),
        isEmpty,
      );
    });

    test("모임 후보 줄: 탈것으로 가는 곳에만 '(대중교통으로 이동)'", () {
      GroupStop stop(String name, double km, String time, String category) {
        final p = _north(km);
        return GroupStop(
          category: category,
          timeRange: time,
          name: name,
          info: '',
          placeId: name,
          placeUrl: '',
          x: p.$1,
          y: p.$2,
        );
      }

      final stops = [
        stop('A', 0, '12:00 ~ 13:30', '식사'),
        stop('B', 0.3, '13:30 ~ 15:00', '카페'),
        stop('C', 3.3, '15:30 ~ 17:00', '술집'),
      ];
      expect(
        GroupRecommendService.stopsLine(stops, TransportMode.transit),
        '12:00 식사 A → 13:30 카페 B → (대중교통으로 이동) 15:30 술집 C',
      );
      expect(GroupRecommendService.stopsLine(stops, TransportMode.walk), '12:00 식사 A → 13:30 카페 B → 15:30 술집 C');
    });
  });

  group('대중교통 실제 길 (2026-12-07)', () {
    test('steps의 path.points를 차례대로 잇고 이어지는 같은 점은 하나만', () {
      final steps = [
        {
          'properties': {'type': 'BUS'},
          'path': {
            'points': [
              [126.971, 37.580],
              [126.972, 37.577],
            ],
          },
        },
        {
          'properties': {'type': 'WALKING'},
          'path': {
            'points': [
              [126.972, 37.577],
              [126.975, 37.563],
            ],
          },
        },
        {
          'properties': {'type': 'SUBWAY'},
        },
      ];
      expect(TravelTimeService.pathOf(steps), [(126.971, 37.580), (126.972, 37.577), (126.975, 37.563)]);
    });

    test('타는 법: 버스 → 갈아타며 걷기(출구) → 지하철, 같이 탈 수 있는 버스', () {
      final steps = [
        {
          'properties': {
            'type': 'BUS',
            'time': 666,
            'distance': 2327,
            'stops': [
              {'name': '통인시장종로구보건소'},
              {'name': '경복궁역2번출구'},
              {'name': '시청역8번출구'},
            ],
            'vehicles': [
              {'name': '7016', 'type': '지선'},
              {'name': '1711', 'type': '지선'},
            ],
          },
        },
        {
          'properties': {
            'type': 'WALKING',
            'guidance': '시청시청역까지 도보로 이동 (8번 출구)',
            'time': 254,
            'distance': 205,
            'stops': [
              {'name': '시청역8번출구'},
              {'name': '시청'},
            ],
          },
        },
        {
          'properties': {
            'type': 'SUBWAY',
            'time': 570,
            'distance': 4900,
            'stops': [
              {'name': '시청'},
              {'name': '충정로'},
              {'name': '홍대입구'},
            ],
            'vehicles': [
              {'name': '2호선', 'type': '일반'},
            ],
          },
        },
      ];
      final parsed = TravelTimeService.stepsOf(steps);
      expect(parsed.length, 3);
      expect(parsed[0].ride!.line, '7016');
      expect(parsed[0].ride!.otherLines, ['1711']);
      expect(parsed[0].ride!.stops, 2);
      expect(parsed[0].minutes, 11);
      expect(parsed[1].isWalk, isTrue);
      expect(parsed[1].walkTo, '시청');
      expect(parsed[1].exit, '8번 출구');
      expect(parsed[2].ride!.isSubway, isTrue);
      expect(parsed[2].ride!.to, '홍대입구');
      // ridesOf는 타는 것만
      expect(TravelTimeService.ridesOf(steps).map((r) => r.line), ['7016', '2호선']);
    });

    test('타는 법 앞뒤에 장소 ↔ 첫·마지막 정류장 걷기를 붙인다 (30m 안이면 안 붙임)', () {
      const ride = TransitRide(kind: 'BUS', line: '7016', from: '통인시장');
      const trip = TransitTrip(
        seconds: 1800,
        meters: 7000,
        fare: 1550,
        transfers: 0,
        type: 'BUS',
        path: [(126.971, 37.580), (126.925, 37.557)],
        steps: [TransitStep(ride: ride, seconds: 600, meters: 5000)],
      );
      final steps = RideLegService.withEndWalks(trip, (126.9705, 37.5806), (126.9240, 37.5560));
      expect(steps.length, 3);
      expect(steps.first.isWalk, isTrue);
      expect(steps.first.walkTo, '통인시장 정류장');
      expect(steps.first.estimated, isTrue);
      expect(steps.last.isWalk, isTrue);
      final near = RideLegService.withEndWalks(trip, (126.971, 37.580), (126.925, 37.557));
      expect(near.length, 1);
    });

    test('점이 없거나 하나뿐이면 빈 길 (지도는 직선으로)', () {
      expect(TravelTimeService.pathOf(null), isEmpty);
      expect(
        TravelTimeService.pathOf([
          {
            'path': {
              'points': [
                [126.9, 37.5],
              ],
            },
          },
        ]),
        isEmpty,
      );
    });
  });
}
