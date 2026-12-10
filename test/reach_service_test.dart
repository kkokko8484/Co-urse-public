import 'dart:convert';
import 'dart:math' as math;

import 'package:course_app/data/seoul_areas.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/reach_service.dart';
import 'package:course_app/services/travel_time_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-03 이동 시안: '어디까지 갈까요?' — 만나는 곳에서 탈것으로 20분·30분 안에 가는 동네

const _meetX = 126.9897; // 만나는 곳(익선동 근처) 경도
const _meetY = 37.5741; // 위도

/// 시험용 동네: (이름, 만나는 곳에서 북쪽으로 직선 km, 차로 걸리는 분, 대중교통으로 걸리는 분)
const _plan = [
  ('근처', 0.5, 3, 8), // 걸어서 10분 → 늘 들어감
  ('경계', 0.75, 4, 9), // 걸어서 15분 → 늘 들어감 (걷는 거리 먼 곳 피하기면 탈것으로)
  ('서촌', 2.0, 12, 17),
  ('홍대', 2.5, 15, 22), // 대표 동네
  ('혜화', 3.0, 18, 20),
  ('성수', 5.0, 26, 28), // 대표 동네
  ('여의도', 8.0, 29, 33), // 대표 동네
  ('잠실', 12.0, 45, 50), // 차 30분 넘음 → 뺌, 대중교통은 직선 10km 넘어 재지 않음
  ('먼곳', 20.0, 70, 80), // 직선 14km 넘음 → 재지 않음
];

final _areas = [
  for (final (name, km, _, _) in _plan)
    TownArea(
      'T-$name',
      name,
      official: name,
      gu: '종로구',
      region: SeoulRegion.downtown,
      lat: _meetY + km / 6371 * 180 / math.pi,
      lng: _meetX,
    ),
];

/// 목적지 위도로 시험용 동네 이름을 찾는다
String _nameAt(String latitude) => _areas.firstWhere((a) => a.lat == double.parse(latitude)).name;

int _carMinutes(String name) => _plan.firstWhere((p) => p.$1 == name).$3;
int _transitMinutes(String name) => _plan.firstWhere((p) => p.$1 == name).$4;

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Response _roadReply(int minutes) => _json({
      'routes': [
        {
          'result_code': 0,
          'result_msg': '길찾기 성공',
          'summary': {
            'fare': {'taxi': 10000, 'toll': 0},
            'distance': 5000,
            'duration': minutes * 60,
          },
        },
      ],
    });

http.Response _transitReply(int minutes) => _json({
      'status': 'OK',
      'properties': {'total': 1, 'landingURL': 'https://map.kakao.com/link/by/traffic/test'},
      'routes': [
        {
          'properties': {'type': 'SUBWAY', 'totalDistance': 5000, 'totalTime': minutes * 60, 'transfers': 0, 'fare': {'value': 1550}},
        },
      ],
    });

/// 차 길찾기 요청의 목적지 동네
String _roadDestination(http.Request request) => _nameAt(request.url.queryParameters['destination']!.split(',')[1]);

List<String> _names(Iterable<AreaReach> list) => [for (final a in list) a.area.name];

AreaReach _find(ReachResult result, String name) => result.areas.firstWhere((a) => a.area.name == name);

void main() {
  final now = DateTime(2026, 12, 3, 13); // 목 오후 1시
  final saturdayNoon = DateTime(2026, 12, 5, 12);
  final fridayEvening = DateTime(2026, 12, 4, 18);
  late List<http.Request> calls;

  setUp(() {
    TravelTimeService.forgetAll();
    calls = [];
  });

  ReachService service({
    int maxLive = 40,
    int maxLiveTransit = 15,
    Duration deadline = const Duration(seconds: 8),
  }) =>
      ReachService(
        travel: TravelTimeService(apiKey: 'test-key', now: () => now),
        areas: _areas,
        maxLive: maxLive,
        maxLiveTransit: maxLiveTransit,
        deadline: deadline,
      );

  Future<T> withKakao<T>(Future<T> Function() body, Future<http.Response> Function(http.Request) answer) =>
      http.runWithClient(body, () => MockClient((request) {
            calls.add(request);
            return answer(request);
          }));

  Future<http.Response> roadAnswer(http.Request request) async => _roadReply(_carMinutes(_roadDestination(request)));

  test('자차 · 토 낮 12시: 걸어서 가까운 곳은 늘 넣고, 차로 20분·30분 안을 나누고, 30분 넘는 곳은 뺀다', () async {
    final result = await withKakao(
      () => service().reach(x: _meetX, y: _meetY, mode: TransportMode.car, at: saturdayNoon),
      roadAnswer,
    );

    expect(calls, hasLength(6), reason: '걸어서 가까운 2곳과 직선 14km 넘는 1곳은 묻지 않음');
    expect(calls.every((c) => c.url.path == '/v1/future/directions'), isTrue);
    expect(calls.every((c) => c.url.queryParameters['departure_time'] == '202612051200'), isTrue);

    expect(_names(result.areas), ['근처', '서촌', '경계', '홍대', '혜화', '성수', '여의도'], reason: '분, 같으면 가까운 순');
    expect(_names(result.walkable), ['근처', '경계']);
    expect(_find(result, '경계').minutes, 15, reason: '걷는 분');
    expect(_names(result.riding(ReachRange.within20)), ['서촌', '홍대', '혜화']);
    expect(_names(result.riding(ReachRange.within30)), ['서촌', '홍대', '혜화', '성수', '여의도']);
    expect(_names(result.onlyWithin30), ['성수', '여의도']);
    expect(result.anyEstimated, isFalse);
    expect(result.band, TimeBand.weekendDay);

    expect(result.basisLabel, '토 낮 12시 기준');
    expect(result.nearLabel(), '홍대 · 서촌 · 혜화', reason: '대표 동네 먼저, 나머지는 가까운 순');
    expect(result.nearLabel(maxNames: 2), '홍대 · 서촌 등 3곳');
    expect(result.farLabel(), '여기에 성수 · 여의도');
  });

  test('시간을 못 받은 동네는 약속 시간대 어림식으로 채운다', () async {
    final result = await withKakao(
      () => service().reach(x: _meetX, y: _meetY, mode: TransportMode.taxi, at: saturdayNoon),
      (request) async {
        final name = _roadDestination(request);
        if (name == '혜화' || name == '성수') return _json({'msg': 'error'}, 500);
        return _roadReply(_carMinutes(name));
      },
    );

    // 주말 낮 어림식 5.2 + 2.9 × km
    expect(_find(result, '혜화').minutes, 14);
    expect(_find(result, '혜화').estimated, isTrue);
    expect(_find(result, '성수').minutes, 20);
    expect(_find(result, '서촌').estimated, isFalse);
    expect(result.anyEstimated, isTrue);
    expect(_names(result.riding(ReachRange.within20)), ['서촌', '혜화', '홍대', '성수']);
    expect(result.nearLabel(), '성수 · 홍대 · 서촌 · 혜화');
    expect(result.farLabel(), '여기에 여의도');
  });

  test('20분·30분 경계에 가까운 동네부터 maxLive곳까지만 재고, 나머지는 어림', () async {
    final result = await withKakao(
      () => service(maxLive: 2).reach(x: _meetX, y: _meetY, mode: TransportMode.car, at: saturdayNoon),
      roadAnswer,
    );

    // 주말 낮 어림: 서촌 11 · 홍대 12 · 혜화 14 · 성수 20 · 여의도 28 · 잠실 40
    expect([for (final c in calls) _roadDestination(c)]..sort(), ['성수', '여의도']);
    expect(_find(result, '성수').estimated, isFalse);
    expect(_find(result, '성수').minutes, 26, reason: '어림은 20분이었지만 재 보니 26분');
    expect(_find(result, '서촌').estimated, isTrue);
    expect(_find(result, '서촌').minutes, 11);
    expect(_names(result.riding(ReachRange.within20)), ['서촌', '홍대', '혜화']);
    expect(_names(result.onlyWithin30), ['성수', '여의도']);
    expect(_names(result.areas), isNot(contains('잠실')), reason: '어림 40분');
  });

  test('대중교통은 한 번에 maxLiveTransit곳까지 (무료 한도가 하루 1,000건)', () async {
    final result = await withKakao(
      () => service(maxLiveTransit: 3).reach(x: _meetX, y: _meetY, mode: TransportMode.transit, at: saturdayNoon),
      (request) async => _transitReply(_transitMinutes(_nameAt(request.url.queryParameters['end_y']!))),
    );

    // 대중교통 어림 13.6 + 2.6 × km: 서촌 19 · 홍대 20 · 혜화 21 · 성수 27 · 여의도 34
    expect([for (final c in calls) _nameAt(c.url.queryParameters['end_y']!)]..sort(), ['서촌', '혜화', '홍대']);
    expect(_find(result, '성수').estimated, isTrue);
    expect(_names(result.areas), isNot(contains('여의도')), reason: '어림 34분');
    expect(ReachService.boundaryGap(25), 5);
    expect(ReachService.boundaryGap(19), 1);
    expect(ReachService.boundaryGap(40), 10);
  });

  test('기다리는 시간(deadline)을 넘긴 동네는 어림값', () async {
    final result = await withKakao(
      () => service(deadline: const Duration(milliseconds: 100))
          .reach(x: _meetX, y: _meetY, mode: TransportMode.car, at: saturdayNoon),
      (request) async {
        final name = _roadDestination(request);
        if (name == '여의도') await Future<void>.delayed(const Duration(milliseconds: 400));
        return _roadReply(_carMinutes(name));
      },
    );

    expect(_find(result, '여의도').estimated, isTrue);
    expect(_find(result, '여의도').minutes, 28);
    expect(_find(result, '성수').estimated, isFalse);
    // 늦게 온 답이 다음 시험의 기억에 섞이지 않게 기다린다
    await Future<void>.delayed(const Duration(milliseconds: 500));
  });

  test('걷는 거리가 먼 곳 피하기면 걸어서 10분 안만 늘 넣는다', () async {
    final result = await withKakao(
      () => service().reach(x: _meetX, y: _meetY, mode: TransportMode.car, at: saturdayNoon, avoidLongWalk: true),
      roadAnswer,
    );

    expect(calls, hasLength(7));
    expect(_names(result.walkable), ['근처']);
    expect(_names(result.riding(ReachRange.within20)), ['경계', '서촌', '홍대', '혜화']);
    expect(_find(result, '경계').minutes, 4, reason: '차로 4분');
  });

  test('대중교통은 대중교통 길찾기로, 직선 10km 안만 잰다', () async {
    final result = await withKakao(
      () => service().reach(x: _meetX, y: _meetY, mode: TransportMode.transit, at: fridayEvening),
      (request) async => _transitReply(_transitMinutes(_nameAt(request.url.queryParameters['end_y']!))),
    );

    expect(calls, hasLength(5), reason: '서촌·홍대·혜화·성수·여의도 (잠실 12km는 안 잼)');
    expect(calls.every((c) => c.url.path == '/v2/routing/publictraffic'), isTrue);
    expect(_names(result.riding(ReachRange.within20)), ['서촌', '혜화']);
    expect(_names(result.onlyWithin30), ['홍대', '성수']);
    expect(_names(result.areas), isNot(contains('여의도')), reason: '33분');
    expect(result.farLabel(), '여기에 성수 · 홍대');
  });

  test('걷기만이면 묻지 않고 걸어서 가까운 동네만', () async {
    final result = await withKakao(
      () => service().reach(x: _meetX, y: _meetY, mode: TransportMode.walk, at: saturdayNoon),
      roadAnswer,
    );

    expect(calls, isEmpty);
    expect(_names(result.areas), ['근처', '경계']);
    expect(result.riding(ReachRange.within30), isEmpty);
    expect(result.nearLabel(), '걸어서 가까운 곳만 있어요');
    expect(result.farLabel(), '20분 안과 같아요');
  });

  test('estimate()는 API 없이 바로 — 금 저녁 6시는 토 낮 12시보다 20분 안 동네가 적다', () {
    final s = service();
    final saturday = s.estimate(x: _meetX, y: _meetY, mode: TransportMode.car, at: saturdayNoon);
    final friday = s.estimate(x: _meetX, y: _meetY, mode: TransportMode.car, at: fridayEvening);

    expect(_names(saturday.riding(ReachRange.within20)), ['서촌', '홍대', '혜화', '성수']);
    expect(_names(saturday.onlyWithin30), ['여의도']);
    expect(_names(friday.riding(ReachRange.within20)), ['서촌', '홍대', '혜화']);
    expect(_names(friday.onlyWithin30), ['성수'], reason: '출퇴근 시간 4.5 + 4.1 × 5km = 25분');
    expect(_names(friday.areas), isNot(contains('여의도')));

    expect(saturday.riding(ReachRange.within30).every((a) => a.estimated), isTrue);
    expect(saturday.walkable.every((a) => !a.estimated), isTrue);
    expect(friday.basisLabel, '금 저녁 6시 기준');
  });

  test('기준 시각 문구', () {
    expect(ReachLabels.when(DateTime(2026, 12, 5, 12)), '토 낮 12시');
    expect(ReachLabels.when(DateTime(2026, 12, 4, 18)), '금 저녁 6시');
    expect(ReachLabels.when(DateTime(2026, 12, 5, 14, 30)), '토 오후 2시 30분');
    expect(ReachLabels.when(DateTime(2026, 12, 7, 9)), '월 오전 9시');
    expect(ReachLabels.when(DateTime(2026, 12, 7, 20, 50)), '월 저녁 8시 50분');
    expect(ReachLabels.when(DateTime(2026, 12, 7, 21)), '월 밤 9시');
    expect(ReachLabels.when(DateTime(2026, 12, 4, 23)), '금 밤 11시');
    expect(ReachLabels.when(DateTime(2026, 12, 5, 0)), '금 밤 12시', reason: '토 0시는 금요일 밤');
    expect(ReachLabels.when(DateTime(2026, 12, 5, 1)), '토 새벽 1시');
  });
}
