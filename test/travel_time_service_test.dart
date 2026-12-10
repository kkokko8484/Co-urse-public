import 'dart:convert';

import 'package:course_app/models/transport.dart';
import 'package:course_app/services/travel_time_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-03 이동 시안: 탈것 구간 시간 (카카오 미래 운행 정보·실시간 길찾기·대중교통, 가짜 응답으로)

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

/// 카카오모빌리티 길찾기 응답 (summary=true, 12/03 받은 모양 그대로)
Map<String, dynamic> _road({int duration = 2151, int distance = 9015, int taxi = 14700, int toll = 0, int code = 0}) => {
      'trans_id': 'test',
      'routes': [
        {
          'result_code': code,
          'result_msg': code == 0 ? '길찾기 성공' : '경로를 찾을 수 없음',
          if (code == 0)
            'summary': {
              'priority': 'RECOMMEND',
              'fare': {'taxi': taxi, 'toll': toll},
              'distance': distance,
              'duration': duration,
            },
        },
      ],
    };

/// 카카오 대중교통 길찾기 응답 (12/03 받은 모양 그대로). 경로마다 (초, 요금, 종류)
Map<String, dynamic> _transit(List<(int, int, String)> routes) => {
      'status': 'OK',
      'properties': {'total': routes.length, 'landingURL': 'https://map.kakao.com/link/by/traffic/test'},
      'routes': [
        for (final (seconds, fare, type) in routes)
          {
            'properties': {'type': type, 'totalDistance': 9770, 'totalTime': seconds, 'transfers': 1, 'fare': {'value': fare}},
          },
      ],
    };

void main() {
  final now = DateTime(2026, 12, 3, 13); // 목 오후 1시
  const ikseon = (126.9897, 37.5741);
  const seoulForest = (127.0374, 37.5444);
  late List<http.Request> calls;

  setUp(() {
    TravelTimeService.forgetAll();
    calls = [];
  });

  Future<T> withKakao<T>(Future<T> Function() body, Future<http.Response> Function(http.Request) answer) =>
      http.runWithClient(body, () => MockClient((request) {
            calls.add(request);
            return answer(request);
          }));

  TravelTimeService service({String apiKey = 'test-key'}) => TravelTimeService(apiKey: apiKey, now: () => now);

  Future<RoadTrip?> road(TravelTimeService s, DateTime departAt) => s.road(
        startX: ikseon.$1,
        startY: ikseon.$2,
        endX: seoulForest.$1,
        endY: seoulForest.$2,
        departAt: departAt,
      );

  group('차 (택시·자차)', () {
    test('약속이 30분보다 멀면 미래 운행 정보에 출발 시각(10분 단위)을 넣어 묻는다', () async {
      final trip = await withKakao(() => road(service(), DateTime(2026, 12, 4, 18, 7)), (_) async => _json(_road()));

      final url = calls.single.url;
      expect(url.host, 'apis-navi.kakaomobility.com');
      expect(url.path, '/v1/future/directions');
      expect(url.queryParameters['departure_time'], '202612041800');
      expect(url.queryParameters['origin'], '126.9897,37.5741');
      expect(url.queryParameters['destination'], '127.0374,37.5444');
      expect(calls.single.headers['Authorization'], 'KakaoAK test-key');

      expect(trip!.minutes, 36, reason: '2151초');
      expect(trip.meters, 9015);
      expect(trip.predicted, isTrue);
      expect(trip.estimated, isFalse);
      expect(trip.dayTaxiFare, 14700);
      expect(trip.taxiFare, 14700, reason: '저녁 6시는 할증 없음');
      expect(trip.departAt, DateTime(2026, 12, 4, 18, 7));
    });

    test('곧 출발하면 지금 교통(실시간 길찾기)으로 묻는다', () async {
      final trip = await withKakao(
        () => road(service(), now.add(const Duration(minutes: 10))),
        (_) async => _json(_road(duration: 1917, distance: 8761, taxi: 14400)),
      );
      expect(calls.single.url.path, '/v1/directions');
      expect(calls.single.url.queryParameters.containsKey('departure_time'), isFalse);
      expect(trip!.minutes, 32);
      expect(trip.predicted, isFalse);
    });

    test('밤 11시에 출발하면 택시 요금에 심야 할증 40%를 넣는다', () async {
      final trip = await withKakao(() => road(service(), DateTime(2026, 12, 4, 23)), (_) async => _json(_road()));
      expect(trip!.dayTaxiFare, 14700);
      expect(trip.taxiFare, 20600);
    });

    test('같은 구간·같은 10분 칸은 한 번만 묻고, 출발 시각은 부른 쪽 것을 쓴다', () async {
      final s = service();
      final first = await withKakao(() => road(s, DateTime(2026, 12, 4, 18, 1)), (_) async => _json(_road()));
      final second = await withKakao(() => road(s, DateTime(2026, 12, 4, 18, 9)), (_) async => _json(_road()));
      expect(calls, hasLength(1));
      expect(first!.departAt, DateTime(2026, 12, 4, 18, 1));
      expect(second!.departAt, DateTime(2026, 12, 4, 18, 9));

      await withKakao(() => road(s, DateTime(2026, 12, 4, 18, 10)), (_) async => _json(_road()));
      expect(calls, hasLength(2), reason: '다른 10분 칸');
    });

    test('같은 구간을 동시에 물으면 요청 하나만 보낸다', () async {
      final s = service();
      final trips = await withKakao(
        () => Future.wait([road(s, DateTime(2026, 12, 5, 14)), road(s, DateTime(2026, 12, 5, 14))]),
        (_) async => _json(_road()),
      );
      expect(calls, hasLength(1));
      expect(trips.every((t) => t?.minutes == 36), isTrue);
    });

    test('경로가 없거나 서버 오류면 null', () async {
      final s = service();
      expect(await withKakao(() => road(s, DateTime(2026, 12, 5, 14)), (_) async => _json(_road(code: 104))), isNull);
      expect(await withKakao(() => road(s, DateTime(2026, 12, 5, 15)), (_) async => _json({'msg': 'error'}, 500)), isNull);
    });

    test('키가 틀리면(401) 10분 동안 다시 묻지 않는다', () async {
      final s = service();
      expect(await withKakao(() => road(s, DateTime(2026, 12, 5, 14)), (_) async => _json({'msg': 'unauthorized'}, 401)), isNull);
      expect(await withKakao(() => road(s, DateTime(2026, 12, 5, 16)), (_) async => _json(_road())), isNull);
      expect(calls, hasLength(1));
    });

    test('키가 없으면 묻지 않고 null', () async {
      final trip = await withKakao(() => road(service(apiKey: ''), DateTime(2026, 12, 5, 14)), (_) async => _json(_road()));
      expect(trip, isNull);
      expect(calls, isEmpty);
    });
  });

  group('대중교통', () {
    test('가장 빠른 경로의 시간·요금·환승·카카오맵 링크', () async {
      final trip = await withKakao(
        () => service().transit(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2),
        (_) async => _json(_transit([(2600, 1650, 'BUS'), (2200, 1550, 'BUS_AND_SUBWAY'), (2400, 1550, 'SUBWAY')])),
      );
      final url = calls.single.url;
      expect(url.host, 'dapi.kakao.com');
      expect(url.path, '/v2/routing/publictraffic');
      expect(url.queryParameters['start_x'], '126.9897');
      expect(url.queryParameters['end_y'], '37.5444');
      expect(trip!.minutes, 37, reason: '2200초');
      expect(trip.fare, 1550);
      expect(trip.type, 'BUS_AND_SUBWAY');
      expect(trip.transfers, 1);
      expect(trip.kakaoMapUrl, 'https://map.kakao.com/link/by/traffic/test');
    });

    test('하루 한도(code -10)를 넘기면 1시간 동안 다시 묻지 않는다', () async {
      final s = service();
      Future<TransitTrip?> ask() =>
          s.transit(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2);
      expect(await withKakao(ask, (_) async => _json({'code': -10, 'msg': 'API limit has been exceeded.'}, 400)), isNull);
      expect(await withKakao(ask, (_) async => _json(_transit([(2200, 1550, 'SUBWAY')]))), isNull);
      expect(calls, hasLength(1));
    });

    // 2026-12-08: 카카오 대중교통 길찾기는 브라우저에서 CORS로 막혀서 웹은 서버 함수 transitRoute로 묻는다
    test('웹은 카카오 대신 서버 함수에 좌표를 보내고, 받은 카카오 답을 휴대폰과 같이 읽는다', () async {
      final asked = <Map<String, double>>[];
      final s = TravelTimeService(
        apiKey: '',
        now: () => now,
        viaServer: true,
        askServer: (points) async {
          asked.add(points);
          return {'ok': true, 'json': jsonEncode(_transit([(2200, 1550, 'BUS_AND_SUBWAY')]))};
        },
      );
      final trip = await withKakao(
        () => s.transit(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2),
        (_) async => _json({}, 500),
      );
      expect(calls, isEmpty, reason: '카카오에 바로 묻지 않는다');
      expect(asked.single, {'startX': 126.9897, 'startY': 37.5741, 'endX': 127.0374, 'endY': 37.5444});
      expect(trip!.minutes, 37);
      expect(trip.fare, 1550);
      expect(trip.kakaoMapUrl, 'https://map.kakao.com/link/by/traffic/test');

      // 같은 구간은 기억한 것을 쓴다
      await s.transit(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2);
      expect(asked, hasLength(1));
    });

    test('웹: 서버가 하루 한도라고 하면 1시간, 함수 오류면 1분 동안 다시 묻지 않는다', () async {
      var answer = <String, Object>{'ok': false, 'reason': 'quota'};
      var asks = 0;
      var clock = now;
      final s = TravelTimeService(
        apiKey: '',
        now: () => clock,
        viaServer: true,
        askServer: (_) async {
          asks++;
          if (answer.isEmpty) throw Exception('함수 없음');
          return answer;
        },
      );
      Future<TransitTrip?> ask() =>
          s.transit(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2);

      expect(await ask(), isNull);
      clock = clock.add(const Duration(minutes: 59));
      expect(await ask(), isNull);
      expect(asks, 1, reason: '1시간 안');

      answer = {};
      clock = clock.add(const Duration(minutes: 2));
      expect(await ask(), isNull);
      expect(asks, 2);
      clock = clock.add(const Duration(seconds: 30));
      expect(await ask(), isNull);
      expect(asks, 2, reason: '함수 오류 뒤 1분 안');

      answer = {'ok': true, 'json': jsonEncode(_transit([(1800, 1500, 'SUBWAY')]))};
      clock = clock.add(const Duration(minutes: 1));
      expect((await ask())!.minutes, 30);
      expect(asks, 3);
    });
  });

  group('어림 (API를 못 쓸 때)', () {
    test('시간대별 차 어림식과 대중교통 어림식 (12/03 서울 동네 48쌍에 맞춤)', () {
      expect(TravelTimeService.estimateRoadMinutes(5, TimeBand.weekdayDay), 17);
      expect(TravelTimeService.estimateRoadMinutes(5, TimeBand.weekdayRush), 25);
      expect(TravelTimeService.estimateRoadMinutes(5, TimeBand.weekendDay), 20);
      expect(TravelTimeService.estimateRoadMinutes(5, TimeBand.night), 15);
      expect(TravelTimeService.estimateTransitMinutes(5), 27);
    });

    test('차 구간 어림은 출발 시각의 시간대 식을 쓴다', () {
      final s = service();
      final km = TravelTimeService.straightKm(ikseon.$1, ikseon.$2, seoulForest.$1, seoulForest.$2);
      expect(km, closeTo(5.34, 0.05));
      final rush = s.estimateRoad(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2, departAt: DateTime(2026, 12, 4, 18));
      final saturday = s.estimateRoad(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2, departAt: DateTime(2026, 12, 5, 12));
      expect(rush.estimated, isTrue);
      expect(rush.minutes, TravelTimeService.estimateRoadMinutes(km, TimeBand.weekdayRush));
      expect(saturday.minutes, TravelTimeService.estimateRoadMinutes(km, TimeBand.weekendDay));
      expect(rush.minutes, greaterThan(saturday.minutes));
      expect(rush.dayTaxiFare, greaterThan(4800));
    });

    test('대중교통 어림은 기본요금', () {
      final trip = service().estimateTransit(startX: ikseon.$1, startY: ikseon.$2, endX: seoulForest.$1, endY: seoulForest.$2);
      expect(trip.estimated, isTrue);
      expect(trip.fare, 1550);
    });

    test('택시 낮 요금 어림: 익선동→서울숲 실시간 8,761m·32분이면 약 13,200원 (카카오 14,400원)', () {
      expect(TravelTimeService.estimateDayTaxiFare(8761, 32), 13200);
      expect(TravelTimeService.estimateDayTaxiFare(1000, 2), 4800, reason: '기본요금 안, 막힘 없음');
      expect(TravelTimeService.estimateDayTaxiFare(1000, 5), 5400, reason: '막혀서 3분 늦으면 1분에 200원');
    });
  });

  test('서울 택시 심야 할증: 22~23시 20%, 23~02시 40%, 02~04시 20%', () {
    double rate(int hour, [int minute = 0]) => TravelTimeService.nightSurchargeRate(DateTime(2026, 12, 4, hour, minute));
    expect(rate(21, 59), 0);
    expect(rate(22), 0.2);
    expect(rate(23), 0.4);
    expect(rate(1, 59), 0.4);
    expect(rate(2), 0.2);
    expect(rate(3, 59), 0.2);
    expect(rate(4), 0);
    expect(TravelTimeService.taxiFareAt(10000, DateTime(2026, 12, 4, 22, 30)), 12000);
    expect(TravelTimeService.taxiFareAt(0, DateTime(2026, 12, 4, 23)), 0);
  });

  test('카카오 출발 시각 형식과 10분 칸', () {
    expect(TravelTimeService.kakaoTime(DateTime(2026, 1, 5, 9, 7)), '202601050907');
    expect(TravelTimeService.tenMinuteSlot(DateTime(2026, 1, 5, 9, 7)), DateTime(2026, 1, 5, 9));
    expect(TravelTimeService.tenMinuteSlot(DateTime(2026, 1, 5, 9, 59)), DateTime(2026, 1, 5, 9, 50));
  });
}
