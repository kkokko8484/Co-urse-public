import 'dart:convert';
import 'dart:math' as math;

import 'package:course_app/models/models.dart';
import 'package:course_app/models/weather.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:course_app/services/tmap_service.dart';
import 'package:course_app/services/weather_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-12-07 날씨 (docs/specs/weather.md): 혼자 코스 엔진이 비 오는 날 활동을 실내로 고르는지
/// (가짜 카카오·AI·TMAP·Google, engine_flow_test.dart와 같은 방식)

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
  final Set<String> queries;
  final int rank;

  const _Spot(this.name, this.category, this.at, {this.queries = const {}, this.rank = 0});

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

class _FakeKakao {
  final List<_Spot> spots;
  final List<String> asked = [];

  _FakeKakao(this.spots);

  Future<http.Response> handle(http.Request request) async {
    final params = request.url.queryParameters;
    final query = params['query'] ?? '';
    asked.add(query);
    final x = double.tryParse(params['x'] ?? '');
    final y = double.tryParse(params['y'] ?? '');
    final radius = double.tryParse(params['radius'] ?? '') ?? 20000;
    final hits = [
      for (final s in spots)
        if ((s.queries.isEmpty || s.queries.contains(query)) &&
            (x == null || y == null || _distance((x, y), s.at) <= radius))
          s,
    ]..sort((a, b) => a.rank.compareTo(b.rank));
    return http.Response(
      jsonEncode({'documents': [for (final s in hits.take(15)) s.toJson()]}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Future<T> run<T>(Future<T> Function() body) => http.runWithClient(body, () => MockClient(handle));
}

/// 가짜 AI: 기획 없음, 고르기는 칸마다 첫 후보. 기획을 부를 때 날씨를 알았는지 적어 둔다.
class _FakeAi extends AiCourseService {
  final List<CourseWeather?> weatherAtPlan = [];

  @override
  Future<AiCoursePlan?> plan(CourseFlowData data, {required int maxStops}) async {
    weatherAtPlan.add(data.weather);
    return null;
  }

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
            if (e.value.isNotEmpty) e.key: (e.value.first.id, 'AI가 고른 이유'),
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
      const TmapWalkRoute(distanceMeters: 500, durationSeconds: 6 * 60);
}

class _FakePlaceInfo extends PlaceInfoService {
  @override
  Future<GooglePlace?> lookup(KakaoPlace place) async => _google(place.name);

  @override
  Future<Map<String, GooglePlace?>> lookupAll(List<KakaoPlace> places) async => {
        for (final p in places) PlaceInfoService.keyOf(p): _google(p.name),
      };
}

GooglePlace _google(String name) => GooglePlace(
      id: 'g-$name',
      name: name,
      address: '',
      lat: 0,
      lng: 0,
      rating: 4.4,
      userRatingCount: 300,
      primaryType: 'tourist_attraction',
      googleMapsUri: '',
      photoNames: const [],
      businessStatus: 'OPERATIONAL',
    );

CourseWeather _rain(DateTime from, DateTime to) => CourseWeather(
      from: from,
      to: to,
      hours: [
        HourWeather(time: DateTime(from.year, from.month, from.day, from.hour), temp: 5, rainChance: 80, code: 63, precip: 2),
      ],
    );

CourseWeather _clear(DateTime from, DateTime to) => CourseWeather(
      from: from,
      to: to,
      hours: [HourWeather(time: DateTime(from.year, from.month, from.day, from.hour), temp: 12, rainChance: 0, code: 0)],
    );

void main() {
  const base = (126.9770, 37.5796); // 경복궁 근처
  late DebugPrintCallback originalPrint;

  setUp(() {
    CourseApiService.resetHistory();
    originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });

  tearDown(() {
    debugPrint = originalPrint;
    WeatherService.fake = null;
  });

  CourseFlowData flow() => CourseFlowData(mode: FlowMode.solo)
    ..date = DateTime(2026, 12, 9)
    ..startTime = const TimeOfDay(hour: 14, minute: 0)
    ..durationHours = 2
    ..maxWalkMinutes = 20
    ..meetingLocation = SelectedLocation(displayName: '경복궁역', address: '서울 종로구', x: base.$1, y: base.$2)
    ..withWhom.add('친구')
    ..courseSlots.add('활동');

  // 궁(야외)은 모든 검색어에 맨 앞, 볼링장(실내)은 '볼링장'으로만 나온다
  final palaceAndBowling = _FakeKakao([
    _Spot('경복궁', '여행 > 관광,명소 > 문화유적 > 고궁,궁', _at(base, north: 200), rank: 0),
    _Spot('스트라이크볼링장', '스포츠,레저 > 볼링장', _at(base, east: 300), queries: {'볼링장'}, rank: 1),
  ]);

  CourseApiService api(_FakeAi ai) => CourseApiService(ai: ai, tmap: _FakeTmap(), placeInfo: _FakePlaceInfo());

  test('맑은 날: 궁이 그대로 활동', () async {
    WeatherService.fake = (lat, lng, from, to) => _clear(from, to);
    final ai = _FakeAi();
    final data = flow();
    final course = await palaceAndBowling.run(() => api(ai).buildCourse(data, isAlternate: false));
    expect(course!.stops.single.name, '경복궁');
    expect(course.notice, isNot(contains('비 예보')));
    expect(ai.weatherAtPlan.single?.concern, isNull);
  });

  test('비 오는 날: 실내 놀거리를 더 찾아 볼링장으로, 안내에 우산', () async {
    WeatherService.fake = (lat, lng, from, to) => _rain(from, to);
    final ai = _FakeAi();
    final data = flow();
    palaceAndBowling.asked.clear();
    final course = await palaceAndBowling.run(() => api(ai).buildCourse(data, isAlternate: false));
    expect(course!.stops.single.name, '스트라이크볼링장');
    expect(palaceAndBowling.asked, contains('볼링장'));
    expect(course.notice, contains('비 예보(80%)가 있어서 활동은 실내로 골랐어요. 장소 사이는 걸어가니 우산을 챙기세요'));
    // AI 기획도 날씨를 보고 짰다
    expect(ai.weatherAtPlan.single?.concern, WeatherConcern.rain);
    expect(data.weather?.avoidOutdoor, isTrue);
  });

  test('비 오는데 근처에 실내 활동이 하나도 없으면 야외를 넣고 알린다', () async {
    WeatherService.fake = (lat, lng, from, to) => _rain(from, to);
    final onlyPalace = _FakeKakao([
      _Spot('경복궁', '여행 > 관광,명소 > 문화유적 > 고궁,궁', _at(base, north: 200)),
    ]);
    final course = await onlyPalace.run(() => api(_FakeAi()).buildCourse(flow(), isAlternate: false));
    expect(course!.stops.single.name, '경복궁');
    expect(course.notice, contains('실내 활동을 찾았는데 근처에 없어 경복궁을 넣었어요'));
  });

  test('날씨를 모르면(예보 실패) 지금처럼', () async {
    WeatherService.fake = (lat, lng, from, to) => null;
    final course = await palaceAndBowling.run(() => api(_FakeAi()).buildCourse(flow(), isAlternate: false));
    expect(course!.stops.single.name, '경복궁');
  });

  test('채팅 수정처럼 직접 말한 종류는 비가 와도 그대로 찾는다 (다시 찾기)', () async {
    WeatherService.fake = (lat, lng, from, to) => _rain(from, to);
    final data = flow();
    final stop = CourseStop(
      category: '활동',
      timeRange: '14:00 ~ 16:00',
      name: '스트라이크볼링장',
      info: '',
      icon: Icons.place,
      color: Colors.orange,
      x: _at(base, east: 300).$1,
      y: _at(base, east: 300).$2,
    );
    final found = await palaceAndBowling.run(
      () => api(_FakeAi()).findAlternative(data, stop, {'스트라이크볼링장'}, queries: const ['궁']),
    );
    expect(found?.name, '경복궁');
    expect(data.weather?.avoidOutdoor, isTrue); // 다시 찾기도 날씨를 받아 둔다
  });
}
