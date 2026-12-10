import 'dart:convert';
import 'dart:math' as math;

import 'package:course_app/data/seoul_areas.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:course_app/services/reach_service.dart';
import 'package:course_app/services/ride_leg_service.dart';
import 'package:course_app/services/tmap_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-07 기기 확인: '대중교통 30분 안'으로 골랐는데 카페 → 먼 서점이 대중교통 37분이었고,
/// AI가 고른 근처 문구점(0.54)과만 견줘서 더 나은 근처 후보(0.84)가 있는데도 타고 가는 서점(0.74)을 골랐다.
/// 고친 뒤: 먼 곳은 앞 장소에서 실제로 잰 탈것 시간이 고른 '어디까지' 안이어야 하고,
/// 앞 장소에서 걸어갈 수 있는 근처 후보 중 가장 나은 곳보다 확실히 나아야 한다.

const double _meterPerDegree = 6371000 * math.pi / 180;

(double, double) _at((double, double) base, {double east = 0, double north = 0}) => (
      base.$1 + east / (_meterPerDegree * math.cos(base.$2 * math.pi / 180)),
      base.$2 + north / _meterPerDegree,
    );

double _distance((double, double) a, (double, double) b) {
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.$2 - a.$2);
  final dLng = rad(b.$1 - a.$1);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.$2)) * math.cos(rad(b.$2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * 6371000 * math.asin(math.sqrt(h));
}

class _Spot {
  final String name;
  final String category;
  final (double, double) at;
  final int rank;

  const _Spot(this.name, this.category, this.at, {this.rank = 0});

  Map<String, dynamic> toJson() => {
        'id': name,
        'place_name': name,
        'category_name': category,
        'address_name': '서울 종로구 테스트동 1',
        'road_address_name': '서울 종로구 테스트로 1',
        'phone': '',
        'place_url': '',
        'x': '${at.$1}',
        'y': '${at.$2}',
        'distance': '0',
        'category_group_code': '',
      };
}

/// 가짜 카카오 검색: 반경 안인 가게를 순서대로
Future<T> _withKakao<T>(List<_Spot> spots, Future<T> Function() body) => http.runWithClient(
      body,
      () => MockClient((request) async {
        final params = request.url.queryParameters;
        final x = double.tryParse(params['x'] ?? '');
        final y = double.tryParse(params['y'] ?? '');
        final radius = double.tryParse(params['radius'] ?? '') ?? 20000;
        final hits = [
          for (final s in spots)
            if (x == null || y == null || _distance((x, y), s.at) <= radius) s,
        ]..sort((a, b) => a.rank.compareTo(b.rank));
        return http.Response(
          jsonEncode({'documents': [for (final s in hits) s.toJson()]}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

/// 가짜 AI: 정한 칸만 기획하고, 칸마다 [name]이 후보에 있으면 그곳, 없으면 첫 후보
class _NameAi extends AiCourseService {
  final List<String> slots;
  final String name;

  _NameAi(this.slots, this.name);

  @override
  Future<AiCoursePlan?> plan(CourseFlowData data, {required int maxStops}) async => null;

  @override
  Future<AiCoursePick?> pick(
    CourseFlowData data,
    AiCoursePlan plan,
    Map<String, List<AiCandidate>> candidates, {
    String? fixed,
    String? note,
    Set<String> rideSlots = const {},
  }) async =>
      AiCoursePick(
        title: '',
        summary: '',
        picks: {
          for (final e in candidates.entries)
            if (e.value.isNotEmpty)
              e.key: ((e.value.where((c) => c.place.name == name).firstOrNull ?? e.value.first).id, ''),
        },
      );
}

class _FakeTmap extends TmapService {
  @override
  Future<TmapWalkRoute?> pedestrianRoute({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    String startName = '출발지',
    String endName = '도착지',
  }) async =>
      null;
}

class _FakePlaceInfo extends PlaceInfoService {
  final Map<String, (double, int)> byName;

  _FakePlaceInfo(this.byName);

  GooglePlace? _of(String name) {
    final v = byName[name];
    if (v == null) return null;
    return GooglePlace(
      id: 'g-$name',
      name: name,
      address: '',
      lat: 0,
      lng: 0,
      rating: v.$1,
      userRatingCount: v.$2,
      primaryType: 'cafe',
      googleMapsUri: '',
      photoNames: const [],
      businessStatus: 'OPERATIONAL',
    );
  }

  @override
  Future<GooglePlace?> lookup(KakaoPlace place) async => _of(place.name);

  @override
  Future<Map<String, GooglePlace?>> lookupAll(List<KakaoPlace> places) async => {
        for (final p in places) PlaceInfoService.keyOf(p): _of(p.name),
      };
}

/// 가짜 '어디까지': 만나는 곳에서 연남동이 대중교통 25분 (실제 기기에서 본 값)
class _FakeReach extends ReachService {
  _FakeReach() : super(areas: const []);

  @override
  Future<ReachResult> reach({
    required double x,
    required double y,
    required TransportMode mode,
    required DateTime at,
    bool avoidLongWalk = false,
  }) async {
    final area = seoulAreas.firstWhere((a) => a.name == '연남동');
    return ReachResult(mode: mode, at: at, areas: [
      AreaReach(area: area, minutes: 25, km: _distance((x, y), (area.lng, area.lat)) / 1000),
    ]);
  }
}

/// 가짜 탈것 구간 재기: 모든 구간을 [minutes]분으로. 잰 구간 수를 센다
class _FakeRideLegs extends RideLegService {
  final int minutes;
  int measured = 0;

  _FakeRideLegs(this.minutes);

  @override
  Future<RideLegInfo> measure({
    required TransportMode mode,
    required (double, double) from,
    required (double, double) to,
    required DateTime departAt,
    (double, double)? carNear,
  }) async {
    measured++;
    return RideLegInfo(mode: mode, minutes: minutes, meters: 5000);
  }
}

const _korean = '음식점 > 한식';
const _coffee = '음식점 > 카페 > 커피전문점';

void main() {
  late DebugPrintCallback originalPrint;

  setUp(() {
    CourseApiService.resetHistory();
    originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });

  tearDown(() => debugPrint = originalPrint);

  // 만나는 곳: 경복궁 서쪽 (배화여대 근처). 연남동까지 직선 약 5km
  const meeting = (126.9690, 37.5790);
  final yeonnam = seoulAreas.firstWhere((a) => a.name == '연남동');
  final yeonnamAt = (yeonnam.lng, yeonnam.lat);

  CourseFlowData flow({List<String> priorities = const [], List<String> withWhom = const []}) =>
      CourseFlowData(mode: FlowMode.solo)
    ..priorities.addAll(priorities)
    ..withWhom.addAll(withWhom)
    ..date = DateTime(2026, 12, 12)
    ..startTime = const TimeOfDay(hour: 15, minute: 0)
    ..durationHours = 4
    ..maxWalkMinutes = 15
    ..transportMode = TransportMode.transit
    ..reachRange = ReachRange.within30
    ..meetingLocation = SelectedLocation(displayName: '만나는 곳', address: '서울 종로구 테스트로 1', x: meeting.$1, y: meeting.$2)
    ..situation = '가벼운 모임'
    ..courseSlots.addAll(['식사', '카페']);

  final spots = [
    _Spot('삼계탕집', _korean, _at(meeting, north: 100)),
    _Spot('동네카페', _coffee, _at(meeting, north: 300), rank: 0),
    _Spot('좋은동네카페', _coffee, _at(meeting, north: 400), rank: 1),
    _Spot('연남유명카페', _coffee, _at(yeonnamAt, north: 50)),
    _Spot('연남둘째카페', _coffee, _at(yeonnamAt, north: 150), rank: 1),
  ];

  // 별점·리뷰 수: 연남유명카페 > 좋은동네카페 > 동네카페
  final info = _FakePlaceInfo({
    '삼계탕집': (4.4, 800),
    '동네카페': (3.9, 6),
    '좋은동네카페': (4.7, 3000),
    '연남유명카페': (4.7, 3000),
  });

  Future<List<String>> run({
    required int rideMinutes,
    required String aiPick,
    Map<String, (double, int)>? override,
    List<String> priorities = const [],
    List<String> withWhom = const [],
  }) async {
    final legs = _FakeRideLegs(rideMinutes);
    final api = CourseApiService(
      ai: _NameAi(['식사', '카페'], aiPick),
      tmap: _FakeTmap(),
      placeInfo: override == null ? info : _FakePlaceInfo(override),
      reach: _FakeReach(),
      rideLegs: legs,
    );
    final course = await _withKakao(
      spots,
      () => api.buildCourse(flow(priorities: priorities, withWhom: withWhom), isAlternate: false),
    );
    return [for (final s in course?.stops ?? const <CourseStop>[]) s.name];
  }

  test('근처 후보보다 확실히 나은 먼 곳이어도 앞 장소에서 대중교통 37분이면 (30분 안 넘음) 근처 그대로', () async {
    final names = await run(
      rideMinutes: 37,
      aiPick: '동네카페',
      override: {'삼계탕집': (4.4, 800), '동네카페': (3.9, 6), '연남유명카페': (4.7, 3000)},
    );
    expect(names, isNot(contains('연남유명카페')));
    expect(names.last, '동네카페');
  });

  test('같은 먼 곳이 앞 장소에서 25분이면 (30분 안) 타고 간다', () async {
    final names = await run(
      rideMinutes: 25,
      aiPick: '동네카페',
      override: {'삼계탕집': (4.4, 800), '동네카페': (3.9, 6), '연남유명카페': (4.7, 3000)},
    );
    expect(names.last, '연남유명카페');
  });

  test('AI가 고른 근처 곳보다는 낫지만 더 나은 근처 후보보다 확실히 낫지 않으면 타고 가지 않는다', () async {
    final names = await run(rideMinutes: 25, aiPick: '동네카페');
    expect(names, isNot(contains('연남유명카페')));
    // 2026-12-10부터 동네카페(3.9점·리뷰 6개)는 평점·리뷰 기준을 넘는 좋은동네카페가 근처에 있어 후보에서 빠진다
    expect(names.last, '좋은동네카페');
  });

  // 2026-12-08 혼자 코스 시험 S09 (여의도·아이와 함께): 더 이름난 홍대 카페로 대중교통 23분을 타고 갔다
  test('아이와 함께면 카페 칸은 근처에 카페가 있는 한 점수만 높은 먼 카페로 타고 가지 않는다', () async {
    final names = await run(
      rideMinutes: 25,
      aiPick: '동네카페',
      override: {'삼계탕집': (4.4, 800), '동네카페': (3.9, 6), '연남유명카페': (4.7, 3000)},
      withWhom: ['아이와 함께'],
    );
    expect(names, isNot(contains('연남유명카페')));
    expect(names.last, '동네카페');
  });

  test('아이와 함께여도 근처에 카페가 없으면 먼 카페로 채운다', () async {
    final legs = _FakeRideLegs(25);
    final api = CourseApiService(
      ai: _NameAi(['식사', '카페'], '연남유명카페'),
      tmap: _FakeTmap(),
      placeInfo: _FakePlaceInfo({'삼계탕집': (4.4, 800), '연남유명카페': (4.7, 3000)}),
      reach: _FakeReach(),
      rideLegs: legs,
    );
    final course = await _withKakao(
      [spots.first, ...spots.where((s) => s.name.startsWith('연남'))],
      () => api.buildCourse(flow(withWhom: ['아이와 함께']), isAlternate: false),
    );
    expect(course!.stops.last.name, startsWith('연남'));
  });

  test('중요한 것으로 접근성을 골랐으면 근처에 그 칸 장소가 있는 한 타고 가지 않는다', () async {
    final names = await run(
      rideMinutes: 25,
      aiPick: '동네카페',
      override: {'삼계탕집': (4.4, 800), '동네카페': (3.9, 6), '연남유명카페': (4.7, 3000)},
      priorities: ['접근성'],
    );
    expect(names.last, '동네카페');
  });

  group('다시 추천: 타고 가는 곳을 바꿀 때도 앞 장소에서 고른 시간 안', () {
    CourseStop stopAt(String name, (double, double) at) => CourseStop(
          category: '카페',
          timeRange: '17:00 ~ 19:00',
          name: name,
          info: '',
          icon: Icons.local_cafe,
          color: Colors.brown,
          x: at.$1,
          y: at.$2,
        );
    final previous = _at(meeting, north: 100);
    final farStop = stopAt('연남유명카페', _at(yeonnamAt, north: 50));

    Future<CourseStop?> replace(int rideMinutes) {
      final api = CourseApiService(
        ai: _NameAi(['카페'], ''),
        tmap: _FakeTmap(),
        placeInfo: info,
        reach: _FakeReach(),
        rideLegs: _FakeRideLegs(rideMinutes),
      );
      return _withKakao(
        spots,
        () => api.findAlternative(flow(), farStop, {'연남유명카페'}, nearX: previous.$1, nearY: previous.$2),
      );
    }

    test('먼 동네의 다른 곳이 25분이면 그 동네에서 바꾼다', () async {
      expect((await replace(25))?.name, '연남둘째카페');
    });

    test('먼 동네가 37분이면 그 동네 곳은 쓰지 않고 앞 장소 근처에서 찾는다', () async {
      final found = await replace(37);
      expect(found, isNotNull);
      expect(found!.name, isNot('연남둘째카페'));
      expect(['동네카페', '좋은동네카페'], contains(found.name));
    });
  });
}

