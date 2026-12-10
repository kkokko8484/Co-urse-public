import 'dart:convert';
import 'dart:math' as math;

import 'package:course_app/data/activity_catalog.dart';
import 'package:course_app/models/models.dart';
import 'package:course_app/models/transport.dart';
import 'package:course_app/models/visit.dart';
import 'package:course_app/services/ai_course_service.dart';
import 'package:course_app/services/cafe_seating.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/firestore_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/place_conditions.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:course_app/services/tmap_service.dart';
import 'package:course_app/services/visit_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 2026-11-24 버그 점검: 혼자 코스 추천 엔진을 가짜 카카오 검색(MockClient)·가짜 AI·가짜 TMAP·가짜 Google로 돌려 본다.
/// (AI는 기획·고르기를 마음대로 정하고, TMAP은 없거나 정한 분, Google은 정한 영업 상태)

const double _meterPerDegree = 6371000 * math.pi / 180;

/// [base]에서 동쪽 [east]m, 북쪽 [north]m 떨어진 좌표 (경도, 위도)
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

/// 가짜 카카오 검색에 나오는 가게
class _Spot {
  final String name;
  final String category;
  final (double, double) at;

  /// 이 가게가 나오는 검색어 (비어 있으면 모든 검색어)
  final Set<String> queries;

  /// 검색 결과 순서 (작을수록 앞, 카카오 정확도순 흉내)
  final int rank;

  const _Spot(this.name, this.category, this.at, {this.queries = const {}, this.rank = 0});

  Map<String, dynamic> toJson() => {
        'id': name,
        'place_name': name,
        'category_name': category,
        'address_name': '서울 마포구 테스트동 1',
        'road_address_name': '서울 마포구 테스트로 1',
        'phone': '',
        'place_url': '',
        'x': '${at.$1}',
        'y': '${at.$2}',
        'distance': '0',
        'category_group_code': '',
      };
}

/// 가짜 카카오 키워드 검색: 검색어에 맞고 반경 안인 가게를 순서대로 [pageSize]곳까지
class _FakeKakao {
  final List<_Spot> spots;
  final int pageSize;
  bool failAll = false;
  final Set<String> failQueries = {};
  final List<String> asked = [];

  _FakeKakao(this.spots, {this.pageSize = 15});

  Future<http.Response> handle(http.Request request) async {
    final params = request.url.queryParameters;
    final query = params['query'] ?? '';
    asked.add(query);
    if (failAll || failQueries.contains(query)) return http.Response('error', 500);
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
      jsonEncode({'documents': [for (final s in hits.take(pageSize)) s.toJson()]}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Future<T> run<T>(Future<T> Function() body) => http.runWithClient(body, () => MockClient(handle));
}

/// 가짜 AI: 기획은 [planResult], 고르기는 칸마다 [pickIndex]번째 후보 (null이면 못 고름 = AI 실패)
class _FakeAi extends AiCourseService {
  final AiCoursePlan? planResult;
  final int? pickIndex;
  final List<AiCoursePlan> pickPlans = [];

  _FakeAi({this.planResult, this.pickIndex});

  @override
  Future<AiCoursePlan?> plan(CourseFlowData data, {required int maxStops}) async => planResult;

  @override
  Future<AiCoursePick?> pick(
    CourseFlowData data,
    AiCoursePlan plan,
    Map<String, List<AiCandidate>> candidates, {
    String? fixed,
    String? note,
    Set<String> rideSlots = const {},
  }) async {
    pickPlans.add(plan);
    final index = pickIndex;
    if (index == null) return null;
    return AiCoursePick(
      title: '',
      summary: '',
      picks: {
        for (final e in candidates.entries)
          if (e.value.length > index) e.key: (e.value[index].id, 'AI가 고른 이유'),
      },
    );
  }
}

/// 가짜 AI: [name]이 후보에 있으면 그곳을, 없으면 첫 후보를 고른다. 칸마다 보여 준 후보 이름을 [shown]에 남긴다
class _NameAi extends _FakeAi {
  final String name;
  final Map<String, List<String>> shown = {};

  _NameAi(this.name) : super(pickIndex: 0);

  @override
  Future<AiCoursePick?> pick(
    CourseFlowData data,
    AiCoursePlan plan,
    Map<String, List<AiCandidate>> candidates, {
    String? fixed,
    String? note,
    Set<String> rideSlots = const {},
  }) async {
    pickPlans.add(plan);
    for (final e in candidates.entries) {
      shown[e.key] = [for (final c in e.value) c.place.name];
    }
    return AiCoursePick(
      title: '',
      summary: '',
      picks: {
        for (final e in candidates.entries)
          if (e.value.isNotEmpty) e.key: ((e.value.where((c) => c.place.name == name).firstOrNull ?? e.value.first).id, 'AI가 고른 이유'),
      },
    );
  }
}

/// 가짜 AI: [slots] 칸만 첫 후보를 고르고 코스 소개를 쓴다 (나머지 칸은 못 고름 = 코드가 고른다)
class _SummaryAi extends _FakeAi {
  final Set<String> slots;

  _SummaryAi(this.slots) : super(pickIndex: 0);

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
        summary: 'AI가 쓴 소개',
        picks: {
          for (final e in candidates.entries)
            if (slots.contains(e.key) && e.value.isNotEmpty) e.key: (e.value.first.id, 'AI가 고른 이유'),
        },
      );
}

/// 가짜 AI: 칸마다 첫 후보를 고르고 이유 [reason]·소개 [summary]를 쓴다 (2026-12-07 S6)
class _ReasonAi extends _FakeAi {
  final String reason;
  final String summary;

  _ReasonAi(this.reason, {this.summary = ''}) : super(pickIndex: 0);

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
        summary: summary,
        picks: {
          for (final e in candidates.entries)
            if (e.value.isNotEmpty) e.key: (e.value.first.id, reason),
        },
      );
}

/// 가짜 TMAP: 모든 길을 [minutes]분으로 (null이면 경로 없음 → 엔진이 직선거리로 어림)
class _FakeTmap extends TmapService {
  final int? minutes;

  _FakeTmap([this.minutes]);

  @override
  Future<TmapWalkRoute?> pedestrianRoute({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    String startName = '출발지',
    String endName = '도착지',
  }) async =>
      minutes == null ? null : TmapWalkRoute(distanceMeters: 1000, durationSeconds: minutes! * 60);
}

/// 가짜 Google: 가게 이름 → 정보 (없으면 Google에 없는 가게)
class _FakePlaceInfo extends PlaceInfoService {
  final Map<String, GooglePlace?> byName;

  _FakePlaceInfo([this.byName = const {}]);

  @override
  Future<GooglePlace?> lookup(KakaoPlace place) async => byName[place.name];

  @override
  Future<Map<String, GooglePlace?>> lookupAll(List<KakaoPlace> places) async => {
        for (final p in places) PlaceInfoService.keyOf(p): byName[p.name],
      };
}

GooglePlace _google(String name, {String status = 'OPERATIONAL', int reviews = 50}) => GooglePlace(
      id: 'g-$name',
      name: name,
      address: '',
      lat: 0,
      lng: 0,
      rating: 4.2,
      userRatingCount: reviews,
      primaryType: 'cafe',
      googleMapsUri: '',
      photoNames: const [],
      businessStatus: status,
    );

SelectedLocation _meeting((double, double) at) =>
    SelectedLocation(displayName: '만나는 곳', address: '서울 마포구 테스트로 1', x: at.$1, y: at.$2);

CourseFlowData _flow(
  (double, double) at, {
  List<String> slots = const [],
  int hour = 18,
  int hours = 4,
  int walk = 20,
}) =>
    CourseFlowData(mode: FlowMode.solo)
      ..date = DateTime(2026, 12, 5)
      ..startTime = TimeOfDay(hour: hour, minute: 0)
      ..durationHours = hours
      ..maxWalkMinutes = walk
      ..meetingLocation = _meeting(at)
      ..situation = '가벼운 모임'
      ..courseSlots.addAll(slots);

CourseStop _stopOf(String category, String name, (double, double) at, {String time = '18:00 ~ 22:00'}) => CourseStop(
      category: category,
      timeRange: time,
      name: name,
      info: '',
      icon: Icons.place,
      color: Colors.orange,
      x: at.$1,
      y: at.$2,
    );

const _korean = '음식점 > 한식';
const _coffee = '음식점 > 카페 > 커피전문점';
const _park = '여행 > 공원';
const _tower = '여행 > 관광,명소 > 전망대';

void main() {
  late DebugPrintCallback originalPrint;

  setUp(() {
    CourseApiService.resetHistory();
    // 검색 응답 전체를 찍는 로그가 많아서 테스트에서는 끈다
    originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });

  tearDown(() => debugPrint = originalPrint);

  CourseApiService api({AiCourseService? ai, TmapService? tmap, PlaceInfoService? info}) => CourseApiService(
        ai: ai ?? _FakeAi(),
        tmap: tmap ?? _FakeTmap(),
        placeInfo: info ?? _FakePlaceInfo(),
      );

  group('H1. 이미 보여 준 곳은 빼지 않고 뒤로만, 새 흐름·조건이 바뀌면 기록을 비운다', () {
    const base = (126.9101, 37.5601);
    final kakao = _FakeKakao([
      _Spot('센다이', _korean, _at(base, north: 30), rank: 0),
      _Spot('국밥집', _korean, _at(base, north: 300), rank: 1),
      _Spot('백반집', _korean, _at(base, north: 400), rank: 2),
    ]);

    test('같은 흐름의 다시 추천은 안 본 곳 먼저, 걷는 시간을 바꾸면 처음 곳(같은 건물)이 다시 나온다', () async {
      final service = api();
      final data = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      Future<String> first() async =>
          (await kakao.run(() => service.buildCourse(data, isAlternate: false)))!.stops.first.name;

      expect(await first(), '센다이');
      expect(await first(), '국밥집'); // 다시 추천: 안 본 곳 먼저
      data.maxWalkMinutes = 10; // 조건이 바뀌면 기록을 비운다 (전에는 센다이가 빠졌다)
      expect(await first(), '센다이');
    });

    test('다시 추천에서 고른 음식에 맞는 곳이 본 곳뿐이면 그곳을 다시 쓴다 (빼지 않고 순서에만 쓴다)', () async {
      const near = (126.9111, 37.5611);
      final kakaoFood = _FakeKakao([
        _Spot('한식당', _korean, _at(near, north: 100), queries: {'한식 맛집', '한식', '맛집'}, rank: 0),
        _Spot('파스타집', '음식점 > 양식 > 이탈리안', _at(near, north: 150), queries: {'맛집', '파스타'}, rank: 1),
      ]);
      final service = api();
      final data = _flow(near, slots: ['식사'])..foodTypes.add('한식');
      Future<String> first() async =>
          (await kakaoFood.run(() => service.buildCourse(data, isAlternate: false)))!.stops.first.name;

      expect(await first(), '한식당');
      // 전에는 본 곳(한식당)을 빼서 한식을 골랐는데 파스타집이 나왔다
      expect(await first(), '한식당');
    });

    test('새 흐름(다른 CourseFlowData)은 기록 없이 시작한다', () async {
      final service = api();
      final first = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      await kakao.run(() => service.buildCourse(first, isAlternate: false));
      final again = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      final course = await kakao.run(() => service.buildCourse(again, isAlternate: false));
      expect(course!.stops.first.name, '센다이');
    });

    test('모임 후보는 혼자 코스 기록의 영향을 받지 않는다', () async {
      final service = api();
      final solo = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      await kakao.run(() => service.buildCourse(solo, isAlternate: false)); // 센다이를 보여 줌
      final group = CourseFlowData(mode: FlowMode.friends)
        ..date = DateTime(2026, 12, 5)
        ..startTime = const TimeOfDay(hour: 18, minute: 0)
        ..meetingLocation = _meeting(base);
      final built = await kakao.run(() => service.buildGroupCourse(
            data: group,
            plan: const AiCoursePlan(slots: ['식사'], queries: {}, concept: ''),
            note: '',
            maxWalkMinutes: 20,
          ));
      expect(built!.stops.first.place.name, '센다이');
    });
  });

  group('H2. 다시 추천·빠진 칸 넣기는 앞·뒤 두 구간 모두 걷는 시간 기준 안', () {
    const base = (126.9202, 37.5502);
    final next = _at(base, north: 800);
    final kakao = _FakeKakao([
      _Spot('남쪽카페', _coffee, _at(base, north: -300), queries: {'카페', '커피'}, rank: 0),
      _Spot('북쪽카페', _coffee, _at(base, north: 400), queries: {'카페', '커피'}, rank: 1),
      _Spot('먼카페', _coffee, _at(base, east: 1500), queries: {'카페', '커피'}, rank: -1),
    ]);
    final data = _flow(base, slots: ['식사', '카페', '활동'], walk: 10);
    final stop = _stopOf('카페', '원래카페', base);

    test('다음 장소까지 걸어서 10분이 넘는 곳은 고르지 않는다', () async {
      final found = await kakao.run(() => api().findAlternative(
            data,
            stop,
            {'원래카페'},
            nearX: base.$1,
            nearY: base.$2,
            nextX: next.$1,
            nextY: next.$2,
          ));
      expect(found!.name, '북쪽카페');
    });

    test('다음 장소가 없으면 앞 장소 기준만 (예전과 같음)', () async {
      final found = await kakao.run(() => api().findAlternative(data, stop, {'원래카페'}, nearX: base.$1, nearY: base.$2));
      expect(found!.name, '남쪽카페');
    });

    test('앞 장소 좌표가 없으면 만나는 곳 기준으로 같은 검사 (전에는 2km 안에서 확인 없이 골랐다)', () async {
      final found = await kakao.run(() => api().findAlternative(data, stop, {'원래카페'}));
      expect(found!.name, isNot('먼카페'));
    });
  });

  group('H3. 기본 검색어 결과도 칸에 맞는 곳만', () {
    test('보드게임카페 검색에 섞여 나온 커피 전문점은 활동 칸에 넣지 않는다', () async {
      const base = (126.9303, 37.5403);
      final kakao = _FakeKakao([
        _Spot('커피집', _coffee, _at(base, east: 100), queries: {'보드게임카페'}, rank: 0),
        _Spot('보드게임천국', '음식점 > 카페 > 테마카페 > 보드게임카페', _at(base, east: 150),
            queries: {'보드게임카페'}, rank: 1),
      ]);
      final data = _flow(base, slots: ['활동']);
      final found = await kakao.run(() => api().findAlternative(
            data,
            _stopOf('활동', '', base),
            {},
            nearX: base.$1,
            nearY: base.$2,
          ));
      expect(found!.name, '보드게임천국');
    });
  });

  group('H4. 활동 다시 추천: 후보가 다 빠지면 다른 종류로 넓혀 찾는다', () {
    test('경의선숲길 → 와우산 다음에 없음이 아니라 다른 활동', () async {
      const base = (126.9404, 37.5304);
      final kakao = _FakeKakao([
        _Spot('경의선숲길', _park, _at(base, north: 200), queries: {'공원'}, rank: 0),
        _Spot('와우산', _park, _at(base, north: 300), queries: {'공원'}, rank: 1),
        _Spot('놀거리존', '여가시설 > 오락시설', _at(base, east: 250), queries: {'놀거리'}, rank: 2),
      ]);
      final data = _flow(base, slots: ['활동']);
      final found = await kakao.run(() => api().findAlternative(
            data,
            _stopOf('활동', '경의선숲길', _at(base, north: 200)),
            {'경의선숲길', '와우산'},
            nearX: base.$1,
            nearY: base.$2,
          ));
      expect(found!.name, '놀거리존');
    });
  });

  group('M1. 확인한 5곳이 다 닫았으면, 확인 안 한 곳도 영업 여부를 조회해서 넣는다', () {
    test('6번째(닫음)는 건너뛰고 7번째(열림)', () async {
      const base = (126.9505, 37.5205);
      final names = [for (var i = 1; i <= 7; i++) '카페$i'];
      final kakao = _FakeKakao([
        for (var i = 0; i < names.length; i++)
          _Spot(names[i], _coffee, _at(base, north: 50.0 + i * 40), queries: {'카페', '커피'}, rank: i),
      ]);
      final info = _FakePlaceInfo({
        for (final n in names.take(6)) n: _google(n, status: 'CLOSED_PERMANENTLY'),
        // 카페7은 Google에 없음 (모르는 가게는 막지 않는다)
      });
      final course = await kakao.run(() => api(info: info).buildCourse(_flow(base, slots: ['카페']), isAlternate: false));
      expect(course!.stops.single.name, '카페7');
    });
  });

  group('M2. AI 기획이 실패해도 AI가 후보 중에서 고른다', () {
    test('기본 기획(칸 순서)으로 AI 고르기를 부른다', () async {
      const base = (126.9606, 37.5106);
      final kakao = _FakeKakao([
        _Spot('첫째집', _korean, _at(base, north: 100), rank: 0),
        _Spot('둘째집', _korean, _at(base, north: 150), rank: 1),
        _Spot('셋째집', _korean, _at(base, north: 200), rank: 2),
      ]);
      final ai = _FakeAi(pickIndex: 1);
      final course = await kakao.run(() => api(ai: ai).buildCourse(_flow(base, slots: ['식사']), isAlternate: false));
      expect(course!.stops.single.name, '둘째집');
      expect(course.stops.single.reason, 'AI가 고른 이유');
      expect(course.aiGenerated, isTrue);
      expect(ai.pickPlans.first.slots, ['식사']);
    });
  });

  group('M3. 1번 반경을 넓혀도 앞 반경에서 찾은 후보를 버리지 않는다', () {
    test('700m에서 찾은 가까운 카페가 1km 결과에 밀려나지 않는다', () async {
      const base = (126.9707, 37.5007);
      // 검색 한 번에 2곳만 나오고, 반경을 넓히면 먼 곳이 정확도순 앞에 온다
      final kakao = _FakeKakao([
        _Spot('가까운카페', _coffee, _at(base, north: 300), queries: {'카페', '커피'}, rank: 5),
        _Spot('조금카페', _coffee, _at(base, north: 600), queries: {'카페', '커피'}, rank: 6),
        _Spot('먼카페1', _coffee, _at(base, north: 900), queries: {'카페', '커피'}, rank: 0),
        _Spot('먼카페2', _coffee, _at(base, north: 950), queries: {'카페', '커피'}, rank: 1),
      ], pageSize: 2);
      final course = await kakao.run(() => api().buildCourse(_flow(base, slots: ['카페']), isAlternate: false));
      expect(course!.stops.single.name, '가까운카페');
      expect(course.notice, isEmpty);
    });
  });

  group('M5. 고른 활동이 있는지는 뺄 곳을 뺀 뒤에 본다', () {
    test('바꾸려는 전망대 말고 다른 야경 장소를 찾는다', () async {
      const base = (126.9808, 37.4908);
      final kakao = _FakeKakao([
        _Spot('서울전망대', _tower, _at(base, north: 100), queries: {'루프탑', '야경', '전망대'}, rank: 0),
        _Spot('근린공원', _park, _at(base, north: 150), queries: {'루프탑'}, rank: 1),
        _Spot('남산전망대', _tower, _at(base, north: 200), queries: {'야경', '전망대'}, rank: 2),
      ]);
      final service = api(
        ai: _FakeAi(planResult: const AiCoursePlan(slots: ['활동'], queries: {'활동': ['루프탑']}, concept: '')),
      );
      final data = _flow(base, slots: ['활동'], hour: 20, hours: 3)..activities.add('야경');
      final course = await kakao.run(() => service.buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '서울전망대');

      final found = await kakao.run(() => service.findAlternative(
            data,
            _stopOf('활동', '서울전망대', _at(base, north: 100), time: '20:00 ~ 23:00'),
            {'서울전망대'},
            nearX: base.$1,
            nearY: base.$2,
          ));
      expect(found!.name, '남산전망대');
    });
  });

  group('M7. 아주 가까운 구간(직선 100m 미만)은 TMAP 대신 어림값', () {
    test('같은 건물 카페는 TMAP이 15분이라고 해도 빠지지 않는다', () async {
      const base = (126.9909, 37.4809);
      final restaurant = _at(base, north: 20);
      final kakao = _FakeKakao([
        _Spot('1층식당', _korean, restaurant, queries: {'맛집', '음식점'}, rank: 0),
        _Spot('지하카페', _coffee, _at(restaurant, north: 50), queries: {'카페', '커피'}, rank: 0),
        _Spot('먼카페', _coffee, _at(restaurant, north: 300), queries: {'카페', '커피'}, rank: 1),
      ]);
      final course = await kakao.run(() => api(tmap: _FakeTmap(15))
          .buildCourse(_flow(base, slots: ['식사', '카페'], walk: 10), isAlternate: false));
      expect(course!.stops.map((s) => s.name), ['1층식당', '지하카페']);
    });
  });

  group('속도(2026-11-25): AI가 1번을 고르는 동안 2·3번을 미리 준비해도 결과는 차례로 할 때와 같다', () {
    // 1번 후보는 동쪽식당(1등)·서쪽식당(2등). 카페는 식당마다 그 근처(200m)에만 있다. 걷는 시간 10분 = 반경 500m
    const base = (127.0300, 37.4900);
    final east = _at(base, east: 300);
    final west = _at(base, east: -300);
    List<_Spot> spots() => [
          _Spot('동쪽식당', _korean, east, queries: {'맛집', '음식점'}, rank: 0),
          _Spot('서쪽식당', _korean, west, queries: {'맛집', '음식점'}, rank: 1),
          _Spot('동쪽카페1', _coffee, _at(east, east: 200), queries: {'카페', '커피'}, rank: 0),
          _Spot('동쪽카페2', _coffee, _at(east, north: 200), queries: {'카페', '커피'}, rank: 1),
          _Spot('서쪽카페1', _coffee, _at(west, east: -200), queries: {'카페', '커피'}, rank: 2),
          _Spot('서쪽카페2', _coffee, _at(west, north: 200), queries: {'카페', '커피'}, rank: 3),
        ];

    test('AI가 1번으로 맨 위 후보를 고르면 미리 준비한 2번을 그대로 쓴다 (카페를 한 번만 찾음)', () async {
      final kakao = _FakeKakao(spots());
      final course = await kakao.run(() => api(ai: _FakeAi(pickIndex: 0), tmap: _FakeTmap(5))
          .buildCourse(_flow(base, slots: ['식사', '카페'], walk: 10), isAlternate: false));
      expect(course!.stops.map((s) => s.name), ['동쪽식당', '동쪽카페1']);
      expect(kakao.asked.where((q) => q == '카페'), hasLength(1));
    });

    test('AI가 다른 곳을 고르면 미리 준비한 것은 버리고 실제 1번 근처에서 2번을 다시 찾는다', () async {
      final kakao = _FakeKakao(spots());
      final course = await kakao.run(() => api(ai: _FakeAi(pickIndex: 1), tmap: _FakeTmap(5))
          .buildCourse(_flow(base, slots: ['식사', '카페'], walk: 10), isAlternate: false));
      // 동쪽 카페(서쪽식당에서 600m 넘게)가 아니라 서쪽식당 근처 카페 중 AI가 고른 곳
      expect(course!.stops.map((s) => s.name), ['서쪽식당', '서쪽카페2']);
      expect(kakao.asked.where((q) => q == '카페'), hasLength(2));
    });

    test('AI가 실패하면 코드도 맨 위 후보를 고르므로 미리 준비한 것을 쓴다', () async {
      final kakao = _FakeKakao(spots());
      final course = await kakao.run(() => api(tmap: _FakeTmap(5))
          .buildCourse(_flow(base, slots: ['식사', '카페'], walk: 10), isAlternate: false));
      expect(course!.stops.map((s) => s.name), ['동쪽식당', '동쪽카페1']);
      expect(kakao.asked.where((q) => q == '카페'), hasLength(1));
    });
  });

  group('체인 빼기 (2026-11-26: 모임 후보에 본죽&비빔밥cafe가 나왔다)', () {
    const base = (127.0560, 37.5446);
    const bonjuk = '본죽&비빔밥cafe 테스트점';
    const bonjukCategory = '음식점 > 한식 > 죽 > 본죽&비빔밥cafe';
    const starbucks = '스타벅스 테스트점';
    // 체인이 더 가깝고 검색 결과도 앞이다
    List<_Spot> spots() => [
          _Spot(bonjuk, bonjukCategory, _at(base, north: 60), rank: 0),
          _Spot('동네한식당', _korean, _at(base, north: 250), rank: 1),
          _Spot(starbucks, '음식점 > 카페 > 커피전문점 > 스타벅스', _at(base, north: 300), rank: 2),
          _Spot('동네카페', _coffee, _at(base, north: 350), rank: 3),
        ];

    test('AI가 맨 위 후보를 골라도, AI가 못 골라 코드가 골라도 식사·카페는 체인이 아닌 곳', () async {
      for (final ai in [_FakeAi(pickIndex: 0), _FakeAi()]) {
        CourseApiService.resetHistory();
        final kakao = _FakeKakao(spots());
        final data = _flow(base, slots: ['식사', '카페'])..foodTypes.add('한식');
        final course = await kakao.run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
        expect(course!.stops.map((s) => s.name), ['동네한식당', '동네카페'], reason: ai.pickIndex == null ? 'AI 실패' : 'AI 고름');
      }
    });

    test('모임 후보도 같은 기준 (AI에게 보여 주는 후보에서 체인을 뺀다)', () async {
      final kakao = _FakeKakao(spots());
      final ai = _FakeAi(pickIndex: 0);
      final group = CourseFlowData(mode: FlowMode.friends)
        ..date = DateTime(2026, 12, 5)
        ..startTime = const TimeOfDay(hour: 18, minute: 0)
        ..meetingLocation = _meeting(base);
      final built = await kakao.run(() => api(ai: ai, tmap: _FakeTmap(5)).buildGroupCourse(
            data: group,
            plan: const AiCoursePlan(slots: ['식사', '카페'], queries: {}, concept: ''),
            note: '',
            maxWalkMinutes: 20,
          ));
      expect(built!.stops.map((s) => s.place.name), ['동네한식당', '동네카페']);
    });

    test('체인밖에 없는 동네면 칸을 비우지 않고 체인을 쓴다', () async {
      final kakao = _FakeKakao([_Spot(bonjuk, bonjukCategory, _at(base, north: 60))]);
      final data = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, bonjuk);
    });
  });

  group('L2. 검색 실패는 빈 결과가 아니라 연결 문제로', () {
    const base = (127.0010, 37.4710);
    List<_Spot> cafes() => [
          _Spot('동네카페', _coffee, _at(base, north: 100), queries: {'카페', '커피'}),
        ];

    test('모든 검색이 실패하면 코스 만들기가 예외로 알린다 (화면이 연결 문제로 안내)', () async {
      final kakao = _FakeKakao(cafes())..failAll = true;
      await expectLater(
        kakao.run(() => api().buildCourse(_flow(base, slots: ['카페']), isAlternate: false)),
        throwsA(isA<CourseSearchException>()),
      );
    });

    test('한 칸의 검색만 실패하면 나머지로 코스를 만들고, 그 칸은 연결 문제로 빠졌다고 알린다', () async {
      final kakao = _FakeKakao([
        _Spot('동네식당', _korean, _at(base, north: 50), queries: {'맛집', '음식점'}),
        ...cafes(),
      ])
        ..failQueries.addAll(['카페', '커피']);
      final course =
          await kakao.run(() => api().buildCourse(_flow(base, slots: ['식사', '카페']), isAlternate: false));
      expect(course!.stops.map((s) => s.name), ['동네식당']);
      expect(course.notice, contains('연결'));
      expect(course.notice, contains('카페를'));
      expect(course.notice, isNot(contains('갈 만한')));
    });

    test('검색어 하나가 실패해도 다른 검색어로 찾으면 코스를 만든다', () async {
      final kakao = _FakeKakao(cafes())..failQueries.add('카페');
      final course = await kakao.run(() => api().buildCourse(_flow(base, slots: ['카페']), isAlternate: false));
      expect(course!.stops.single.name, '동네카페');
    });

    test('직접 찾기 검색도 모두 실패하면 예외 (결과 없음과 구분)', () async {
      final failing = _FakeKakao(cafes())..failAll = true;
      await expectLater(
        failing.run(() => api().searchForEdit(_flow(base), ['카페', '커피'])),
        throwsA(isA<CourseSearchException>()),
      );
      final working = _FakeKakao(cafes());
      expect(await working.run(() => api().searchForEdit(_flow(base), ['카페'])), hasLength(1));
    });

    test('다시 추천도 검색이 실패하면 예외 (걸어갈 곳이 없음과 구분)', () async {
      final kakao = _FakeKakao(cafes())..failAll = true;
      await expectLater(
        kakao.run(() => api().findAlternative(
              _flow(base, slots: ['카페']),
              _stopOf('카페', '원래카페', base),
              {'원래카페'},
              nearX: base.$1,
              nearY: base.$2,
            )),
        throwsA(isA<CourseSearchException>()),
      );
    });
  });

  group('다녀온 코스 기억하기 (2026-12-03): 아쉬웠다고 남긴 가게는 혼자 추천에서만 뺀다', () {
    const base = (126.9245, 37.5612);
    List<_Spot> spots() => [
          _Spot('모퉁이 식당', _korean, _at(base, north: 40), rank: 0),
          _Spot('국밥집', _korean, _at(base, north: 250), rank: 1),
        ];
    const skipped = VisitPrefs(skipped: [SkippedPlace(key: 'n모퉁이식당', name: '모퉁이 식당')]);

    tearDown(() => VisitService.instance.prefs.value = VisitPrefs.initial);

    test('추천 후보에서 그 가게를 빼고, 결과에 뺀 이름을 남긴다', () async {
      VisitService.instance.prefs.value = skipped;
      final kakao = _FakeKakao(spots());
      final data = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '국밥집');
      expect(course.skippedPlaces, ['모퉁이 식당']);
    });

    test('기록이 없으면 그대로 고르고 안내도 없다', () async {
      final kakao = _FakeKakao(spots());
      final data = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '모퉁이 식당');
      expect(course.skippedPlaces, isEmpty);
    });

    test('비슷한 곳 추천에서도 빼고, 직접 찾기에서는 찾는 대로 보여 준다', () async {
      VisitService.instance.prefs.value = skipped;
      final kakao = _FakeKakao(spots());
      final data = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      final found = await kakao.run(() => api(tmap: _FakeTmap(5)).findAlternative(
            data,
            _stopOf('식사', '원래 식당', base),
            {'원래 식당'},
            nearX: base.$1,
            nearY: base.$2,
          ));
      expect(found!.name, '국밥집');
      final searched = await kakao.run(() => api().searchForEdit(_flow(base), ['모퉁이 식당']));
      expect(searched.map((p) => p.name), contains('모퉁이 식당'));
    });
  });

  group('다녀온 곳은 같은 등급 안에서만 뒤로 (2026-12-07): 빼지 않고, 좋았어요를 남긴 곳은 그대로', () {
    const base = (126.9245, 37.5612);
    List<_Spot> spots() => [
          _Spot('모퉁이 식당', _korean, _at(base, north: 40), rank: 0),
          _Spot('국밥집', _korean, _at(base, north: 250), rank: 1),
        ];
    SavedScheduleRecord went(String name, {VisitRecord visit = VisitRecord.empty}) => SavedScheduleRecord(
          id: 's-$name',
          courseId: 'c-$name',
          title: '지난 코스',
          estimatedDuration: '4시간',
          date: DateTime(2026, 11, 28),
          startTime: '18:00',
          endTime: '22:00',
          participants: const ['나'],
          stops: [SavedCoursePlace(id: name, name: name, category: '식사', timeRange: '18:00 ~ 19:20', info: '')],
          visit: visit,
        );
    CourseFlowData korean() => _flow(base, slots: ['식사'])..foodTypes.add('한식');

    tearDown(() {
      VisitService.instance.noteSchedules(const []);
      VisitService.instance.prefs.value = VisitPrefs.initial;
    });

    test('같은 등급이면 안 가 본 곳이 먼저: AI가 맨 위 후보를 골라도, AI가 못 골라 코드가 골라도', () async {
      VisitService.instance.noteSchedules([went('모퉁이 식당')]);
      for (final ai in [_FakeAi(pickIndex: 0), _FakeAi()]) {
        CourseApiService.resetHistory();
        final kakao = _FakeKakao(spots());
        final course = await kakao.run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
        expect(course!.stops.single.name, '국밥집', reason: ai.pickIndex == null ? 'AI 실패' : 'AI 고름');
        // 빼는 것이 아니라서 '빼고 골랐어요' 안내는 없다
        expect(course.skippedPlaces, isEmpty);
      }
    });

    test('좋았어요를 남긴 곳·기록하기를 끈 때는 그대로', () async {
      VisitService.instance.noteSchedules([went('모퉁이 식당', visit: const VisitRecord(course: CourseVerdict.liked))]);
      final liked = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
      expect(liked!.stops.single.name, '모퉁이 식당');

      CourseApiService.resetHistory();
      VisitService.instance.noteSchedules([went('모퉁이 식당')]);
      VisitService.instance.prefs.value = const VisitPrefs(recording: false);
      final notRecording = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
      expect(notRecording!.stops.single.name, '모퉁이 식당');
    });

    test('다른 곳이 없으면 다녀온 곳도 그대로 쓴다 (빼지 않는다)', () async {
      VisitService.instance.noteSchedules([went('모퉁이 식당')]);
      final kakao = _FakeKakao([_Spot('모퉁이 식당', _korean, _at(base, north: 40))]);
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
      expect(course!.stops.single.name, '모퉁이 식당');
    });

    test('AI가 다녀온 곳을 고르려 해도: 같은 등급 이상의 새 곳이 3곳 이상이면 AI에게 보여 주지 않고, 모자라면 보여 준다 (12/07 기기 확인)',
        () async {
      VisitService.instance.noteSchedules([went('모퉁이 식당')]);
      List<_Spot> withFresh(int n) => [
            _Spot('모퉁이 식당', _korean, _at(base, north: 40), rank: 0),
            for (var i = 0; i < n; i++) _Spot('새 식당 $i', _korean, _at(base, north: 80 + 40.0 * i), rank: i + 1),
          ];
      // 새 곳 3곳: AI 후보에 모퉁이 식당이 없어 고를 수 없다
      final three = _NameAi('모퉁이 식당');
      final course = await _FakeKakao(withFresh(3))
          .run(() => api(ai: three, tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
      expect(three.shown['식사'], isNot(contains('모퉁이 식당')));
      expect(three.shown['식사'], hasLength(3));
      expect(course!.stops.single.name, isNot('모퉁이 식당'));

      // 새 곳 2곳: 뒤에 두고 보여 준다 (AI가 고르면 그대로 쓴다)
      CourseApiService.resetHistory();
      final two = _NameAi('모퉁이 식당');
      final fewer = await _FakeKakao(withFresh(2))
          .run(() => api(ai: two, tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
      expect(two.shown['식사']!.last, '모퉁이 식당');
      expect(fewer!.stops.single.name, '모퉁이 식당');
    });

    test('등급이 더 나쁜 곳보다는 앞에 선다: 검증된 다녀온 곳이 검증이 약한 새 곳보다 먼저', () async {
      VisitService.instance.noteSchedules([went('모퉁이 식당')]);
      // 모퉁이 식당은 Google 리뷰 50개, 국밥집은 Google에 없고 블로그 글도 없다 (검증 약함)
      final info = _FakePlaceInfo({'모퉁이 식당': _google('모퉁이 식당')});
      final course = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5), info: info).buildCourse(korean(), isAlternate: false));
      expect(course!.stops.single.name, '모퉁이 식당');
    });
  });

  group('칸별 자리 조건 (2026-12-03 설문 바꾸기 3단계)', () {
    const base = (126.9201, 37.5501);
    tearDown(() {
      PlaceConditionService.debugCheck = null;
      PlaceConditionService.debugSeats = null;
    });

    test('식사 단체석: 후기로 된다는 곳이 먼저, 안 된다는 곳은 뒤로 (빼지는 않는다), 근거는 확인한 정보 줄에', () async {
      final asked = <String>[];
      PlaceConditionService.debugCheck = (place, label) async {
        asked.add('${place.name}/$label');
        return switch (place.name) {
          '단체석없는집' => const ConditionEvidence('단체석', ConditionVerdict.no, quote: '…단체석은 없어요…'),
          '회식하기좋은집' => const ConditionEvidence('단체석', ConditionVerdict.yes, quote: '…단체석 완비…'),
          _ => const ConditionEvidence('단체석', ConditionVerdict.unknown),
        };
      };
      final kakao = _FakeKakao([
        _Spot('단체석없는집', _korean, _at(base, north: 50), rank: 0),
        _Spot('모르는집', _korean, _at(base, north: 80), rank: 1),
        _Spot('회식하기좋은집', _korean, _at(base, north: 120), rank: 2),
      ]);
      final data = _flow(base, slots: ['식사'])
        ..foodTypes.add('한식')
        ..conditions.add('식사:단체석');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '회식하기좋은집');
      expect(course.stops.single.verified, contains('단체석 있다는 후기 "…단체석 완비…"'));
      expect(asked, containsAll(['단체석없는집/단체석', '모르는집/단체석', '회식하기좋은집/단체석']));
    });

    test('안 된다는 곳밖에 없으면 그래도 그곳을 쓴다 (칸을 비우지 않는다)', () async {
      PlaceConditionService.debugCheck =
          (place, label) async => const ConditionEvidence('주차', ConditionVerdict.no, quote: '…주차 불가…');
      final kakao = _FakeKakao([_Spot('골목한식당', _korean, _at(base, north: 50))]);
      final data = _flow(base, slots: ['식사'])
        ..foodTypes.add('한식')
        ..conditions.add('주차');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '골목한식당');
      expect(course.stops.single.verified, contains('주차 안 된다는 후기'));
    });

    test('카페 디저트 맛집: 디저트카페를 더 찾아 앞에 세운다 (업종으로 보는 조건이라 후기 검색은 하지 않는다)', () async {
      var checks = 0;
      PlaceConditionService.debugCheck = (place, label) async {
        checks++;
        return ConditionEvidence(label, ConditionVerdict.unknown);
      };
      // 2026-12-05 카페 앉을 자리: 디저트카페는 좌석 있다는 후기가 있어야 카페 칸에 넣는다 (아래 '카페 앉을 자리' 묶음).
      // 이 테스트는 디저트 맛집 조건의 순서를 보는 것이라 케이크집에 좌석 후기를 준다 (테스트에는 블로그 검색 키가 없다)
      PlaceConditionService.debugSeats = (place) async => place.name == '케이크집'
          ? const SeatEvidence(SeatVerdict.yes, quote: '…2층 좌석…', yesBlogs: 2)
          : const SeatEvidence.unknown();
      final kakao = _FakeKakao([
        _Spot('동네카페', _coffee, _at(base, north: 60), queries: {'카페', '커피', '로스터리카페'}, rank: 0),
        _Spot('케이크집', '음식점 > 카페 > 디저트카페', _at(base, north: 200), queries: {'디저트카페'}, rank: 1),
      ]);
      final data = _flow(base, slots: ['카페'])..conditions.add('카페:디저트 맛집');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(kakao.asked, contains('디저트카페'));
      expect(course!.stops.single.name, '케이크집');
      expect(checks, 0);
    });

    test('자리 조건을 안 고르면 후기 검색을 하지 않는다', () async {
      var checks = 0;
      PlaceConditionService.debugCheck = (place, label) async {
        checks++;
        return ConditionEvidence(label, ConditionVerdict.unknown);
      };
      final kakao = _FakeKakao([_Spot('동네한식당', _korean, _at(base, north: 50))]);
      final data = _flow(base, slots: ['식사'])..foodTypes.add('한식');
      await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(checks, 0);
    });
  });

  group('카페 앉을 자리 (2026-12-05: 포장만 하는 한정선이 카페 칸에 들어갔다)', () {
    const base = (126.9301, 37.5401);
    const dessert = '음식점 > 카페 > 테마카페 > 디저트카페';
    tearDown(() => PlaceConditionService.debugSeats = null);

    Future<RecommendedCourse?> build(_FakeKakao kakao, CourseFlowData data, {PlaceInfoService? info}) =>
        kakao.run(() => api(tmap: _FakeTmap(5), info: info).buildCourse(data, isAlternate: false));

    test('좌석 없이 포장만 한다는 후기가 있는 곳은 빼고, 앉을 수 있는 카페를 넣는다', () async {
      final asked = <String>[];
      PlaceConditionService.debugSeats = (place) async {
        asked.add(place.name);
        return place.name == '포장떡카페'
            ? const SeatEvidence(SeatVerdict.no, quote: '…좌석 없이 포장 전용으로만 운영됩니다…', noBlogs: 1)
            : const SeatEvidence.unknown();
      };
      final kakao = _FakeKakao([
        _Spot('포장떡카페', _coffee, _at(base, north: 50), rank: 0),
        _Spot('동네카페', _coffee, _at(base, north: 120), rank: 1),
      ]);
      final course = await build(kakao, _flow(base, slots: ['카페']));
      expect(course!.stops.single.name, '동네카페');
      expect(asked, containsAll(['포장떡카페', '동네카페']));
    });

    test('디저트카페는 좌석 있다는 후기가 있어야 넣는다 (모르면 뺀다)', () async {
      PlaceConditionService.debugSeats = (place) async => place.name == '빙수집'
          ? const SeatEvidence(SeatVerdict.yes, quote: '…바 테이블 좌석이 쭉 이어져…', yesBlogs: 2)
          : const SeatEvidence.unknown();
      final kakao = _FakeKakao([
        _Spot('케이크집', dessert, _at(base, north: 50), rank: 0),
        _Spot('빙수집', dessert, _at(base, north: 120), rank: 1),
      ]);
      final course = await build(kakao, _flow(base, slots: ['카페']));
      expect(course!.stops.single.name, '빙수집');
    });

    test('보통 카페는 좌석 얘기가 없어도 넣는다 (대부분 앉을 자리가 있다)', () async {
      PlaceConditionService.debugSeats = (place) async => const SeatEvidence.unknown();
      final kakao = _FakeKakao([_Spot('동네카페', _coffee, _at(base, north: 50))]);
      final course = await build(kakao, _flow(base, slots: ['카페']));
      expect(course!.stops.single.name, '동네카페');
    });

    test('이름이 테이크아웃 전문이면 찾을 때부터 뺀다', () async {
      final asked = <String>[];
      PlaceConditionService.debugSeats = (place) async {
        asked.add(place.name);
        return const SeatEvidence(SeatVerdict.yes, quote: '…좌석이 넉넉…', yesBlogs: 1);
      };
      final kakao = _FakeKakao([
        _Spot('커피 테이크아웃 전문점', _coffee, _at(base, north: 50), rank: 0),
        _Spot('동네카페', _coffee, _at(base, north: 120), rank: 1),
      ]);
      final course = await build(kakao, _flow(base, slots: ['카페']));
      expect(course!.stops.single.name, '동네카페');
      expect(asked, isNot(contains('커피 테이크아웃 전문점')));
    });

    test('앉을 자리가 없는 곳밖에 없으면 카페를 넣지 않는다 (예산·영업시간처럼 다시 넣지 않는다)', () async {
      PlaceConditionService.debugSeats = (place) async => const SeatEvidence.unknown();
      final kakao = _FakeKakao([
        _Spot('찹쌀떡집', dessert, _at(base, north: 50), queries: {'카페', '커피'}),
        _Spot('동네한식당', _korean, _at(base, north: 80), queries: {'한식', '한식 맛집', '맛집', '음식점'}),
      ]);
      final course = await build(kakao, _flow(base, slots: ['식사', '카페'], hour: 12)..foodTypes.add('한식'));
      final names = course!.stops.map((s) => s.name);
      expect(names, contains('동네한식당'));
      expect(names, isNot(contains('찹쌀떡집')));
    });

    test('확인 안 한 후보(6번째부터)도 쓰기 전에 앉을 자리를 본다', () async {
      final names = [for (var i = 1; i <= 7; i++) '카페$i'];
      PlaceConditionService.debugSeats = (place) async => place.name == '카페6'
          ? const SeatEvidence(SeatVerdict.no, quote: '…홀 좌석 없음…', noBlogs: 1)
          : const SeatEvidence.unknown();
      final kakao = _FakeKakao([
        for (var i = 0; i < names.length; i++)
          _Spot(names[i], _coffee, _at(base, north: 50.0 + i * 40), queries: {'카페', '커피'}, rank: i),
      ]);
      // 앞의 5곳(확인하는 곳)은 문을 닫았고, 6번째는 열었지만 앉을 자리가 없다
      final info = _FakePlaceInfo({
        for (final n in names.take(5)) n: _google(n, status: 'CLOSED_PERMANENTLY'),
        '카페6': _google('카페6'),
        '카페7': _google('카페7'),
      });
      final course = await build(kakao, _flow(base, slots: ['카페']), info: info);
      expect(course!.stops.single.name, '카페7');
    });
  });

  group('한강공원 (2026-12-05: 고른 거리 안에 한강공원이 있으면 공원·광장 대신 한강공원)', () {
    const park = '여행 > 공원 > 도시근린공원';

    test('걷기만: 만나는 곳에서 걸어서 갈 수 있으면 동네 공원 대신 한강공원 (공원 안 가장 가까운 지점)', () async {
      const gate = (126.9075, 37.5480); // 망원한강공원 지점에서 200m 안
      final kakao = _FakeKakao([_Spot('망원동근린공원', park, _at(gate, north: 300))]);
      final data = _flow(gate, slots: ['활동'], hour: 14)..activities.add('큰 공원');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      final stop = course!.stops.single;
      expect(stop.name, '망원한강공원');
      expect(stop.x, closeTo(126.907444, 0.0005));
      expect(stop.y, closeTo(37.546444, 0.0005));
    });

    test('고른 걷는 시간 안에 한강공원이 없으면 동네 공원 그대로', () async {
      const inland = (127.0170, 37.5890); // 성북구 안쪽: 가장 가까운 한강공원도 5km 넘게
      final kakao = _FakeKakao([_Spot('성북근린공원', park, _at(inland, north: 300))]);
      final data = _flow(inland, slots: ['활동'], hour: 14)..activities.add('큰 공원');
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '성북근린공원');
    });

    test('공원이 아닌 활동(전망대)은 바꾸지 않는다', () async {
      const gate = (126.9075, 37.5480);
      final kakao = _FakeKakao([_Spot('망원전망대', _tower, _at(gate, north: 300))]);
      final data = _flow(gate, slots: ['활동'], hour: 14);
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '망원전망대');
    });

    test("대중교통: 걸어서는 멀어도 '어디까지' 안이면 2번 활동을 한강공원으로 (탈것 구간, 시간을 비운다)", () async {
      const hongdae = (126.9237, 37.5571); // 망원한강공원까지 걸어서 어림 29분, 대중교통 어림 18분
      final kakao = _FakeKakao([
        _Spot('홍대카페', _coffee, _at(hongdae, north: 60), rank: 0),
        _Spot('연남근린공원', park, _at(hongdae, north: 300), rank: 0),
      ]);
      final data = _flow(hongdae, slots: ['카페', '활동'], hour: 13)
        ..activities.add('큰 공원')
        ..transportMode = TransportMode.transit;
      final course = await kakao.run(() => api(tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      final stops = course!.stops;
      expect(stops.map((s) => s.name), ['홍대카페', '망원한강공원']);
      // 타고 가는 만큼 2번이 늦게 시작한다 (칸 시간이 이어지지 않는다)
      final cafeEnd = stops[0].timeRange.split('~').last.trim();
      final parkStart = stops[1].timeRange.split('~').first.trim();
      expect(parkStart, isNot(cafeEnd));
    });
  });

  group('바뀐 설문 반영 확인 (2026-12-07) 엔진 고친 것', () {
    const base = (126.9140, 37.5495); // 합정역 근처
    const korean = {'한식 맛집', '한식', '맛집', '음식점'};
    const japanese = {'일식 맛집', '일식'};
    tearDown(() => PlaceConditionService.debugSeats = null);

    CourseFlowData groupFlow({List<String> foods = const [], List<String> slots = const ['식사']}) =>
        CourseFlowData(mode: FlowMode.friends)
          ..date = DateTime(2026, 12, 6)
          ..startTime = const TimeOfDay(hour: 18, minute: 0)
          ..durationHours = 3
          ..maxWalkMinutes = 15
          ..meetingLocation = _meeting(base)
          ..situation = '오랜만의 만남'
          ..foodTypes.addAll(foods)
          ..courseSlots.addAll(slots);

    test('6-1 모임 식사: 한 사람이 고른 음식의 확인한 곳이 모두 빠지면 그 음식으로 더 찾아 다시 확인한다 (G2 일식)', () async {
      final kakao = _FakeKakao([
        for (var i = 0; i < 4; i++) _Spot('한식당$i', _korean, _at(base, north: 60.0 + i * 50), queries: korean, rank: i),
        for (var i = 0; i < 6; i++)
          _Spot(i == 5 ? '스시오' : '일식당$i', '음식점 > 일식', _at(base, east: 60.0 + i * 50), queries: japanese, rank: i),
      ]);
      // 일식당0~4는 문을 닫았다 (G2: 일식 2곳이 예산·영업시간으로 빠지자 일식 후보가 0이 됐다)
      final info = _FakePlaceInfo({
        for (var i = 0; i < 4; i++) '한식당$i': _google('한식당$i'),
        for (var i = 0; i < 5; i++) '일식당$i': _google('일식당$i', status: 'CLOSED_PERMANENTLY'),
        '스시오': _google('스시오'),
      });
      final pool = await kakao.run(() => api(info: info).groupSlotPool(
            '식사',
            null,
            groupFlow(foods: ['한식', '일식']),
            center: _meeting(base),
            radii: const [750, 1500],
            time: '18:00 ~ 19:30',
          ));
      final names = pool.places.map((e) => e.$1.name).toList();
      expect(names, contains('스시오'));
      expect(names.where((n) => n.startsWith('일식당')), isEmpty);
    });

    test('6-2 모임 술집: 조용한 바와 왁자지껄로 갈리면 호프·포차도 찾아서 후보에 둘 다 넣는다 (G2)', () async {
      List<_Spot> spots() => [
            for (var i = 0; i < 6; i++)
              _Spot('와인바$i', '음식점 > 술집 > 와인바', _at(base, north: 50.0 + i * 40),
                  queries: {'와인바', '칵테일바', '술집', '이자카야'}, rank: i),
            _Spot('합정포차', '음식점 > 술집 > 실내포장마차', _at(base, east: 120), queries: {'포차', '호프'}),
          ];
      final info = _FakePlaceInfo({
        for (var i = 0; i < 6; i++) '와인바$i': _google('와인바$i'),
        '합정포차': _google('합정포차'),
      });
      Future<List<String>> poolNames({required bool split}) async {
        final data = groupFlow(slots: ['술집'])..conditions.add('술집:조용한 바');
        if (split) data.otherConditions.add('술집:왁자지껄');
        final pool = await _FakeKakao(spots()).run(() => api(info: info).groupSlotPool(
              '술집',
              null,
              data,
              center: _meeting(base),
              radii: const [750, 1500],
              time: '19:30 ~ 21:00',
            ));
        return pool.places.map((e) => e.$1.name).toList();
      }

      expect(await poolNames(split: true), contains('합정포차'));
      // 조건이 하나뿐이면 지금처럼 그 조건의 종류만 더 찾는다
      expect(await poolNames(split: false), isNot(contains('합정포차')));
    });

    test('6-6 혼자: AI가 못 고르면 직접 적은 음식(칼국수)에 맞는 곳을 칩 음식(한식)에만 맞는 곳보다 먼저 (S2)', () async {
      final kakao = _FakeKakao([
        _Spot('곰탕집', '음식점 > 한식 > 곰탕', _at(base, north: 60), rank: 0),
        _Spot('칼국수집', '음식점 > 한식 > 국수 > 칼국수', _at(base, north: 90), rank: 1),
      ]);
      final data = _flow(base, slots: ['식사'], hour: 12)..foodTypes.addAll(['한식', '칼국수']);
      final course = await kakao.run(() => api().buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, '칼국수집');
    });

    test('6-6 혼자: 코드가 대신 고른 칸이 있으면 AI가 쓴 코스 소개를 쓰지 않는다 (S1·S3·S5)', () async {
      final kakao = _FakeKakao([
        _Spot('국밥집', _korean, _at(base, north: 60), queries: korean),
        _Spot('동네카페', _coffee, _at(base, north: 120), queries: {'카페', '커피'}),
      ]);
      PlaceConditionService.debugSeats = (place) async => const SeatEvidence(SeatVerdict.yes, quote: '…좌석이 넉넉…', yesBlogs: 1);
      Future<String> summaryWith(Set<String> aiSlots) async {
        CourseApiService.resetHistory();
        final data = _flow(base, slots: ['식사', '카페'], hour: 12)..foodTypes.add('한식');
        final course = await kakao.run(() => api(ai: _SummaryAi(aiSlots)).buildCourse(data, isAlternate: false));
        expect(course!.stops.map((s) => s.name), ['국밥집', '동네카페']);
        return course.summary;
      }

      expect(await summaryWith({'식사', '카페'}), 'AI가 쓴 소개');
      expect(await summaryWith({'식사'}), '', reason: '카페는 코드가 골라서 소개가 코스와 다를 수 있다');
    });

    test("8 알레르기: '조금도 안 돼요'면 밀가루를 많이 쓰는 분식집도 후보에서 뺀다, 주메뉴만이면 뒤로만", () async {
      final kakao = _FakeKakao([
        _Spot('국밥집', '음식점 > 한식 > 국밥', _at(base, north: 60), queries: korean, rank: 0),
        _Spot('동네분식', '음식점 > 분식', _at(base, north: 90), queries: korean, rank: 1),
      ]);
      Future<String> second({required bool strict}) async {
        CourseApiService.resetHistory();
        // 분식도 골랐다 (한식만 고르면 국밥집이 있어서 분식집은 AI에게 보이지 않는다: 2026-12-07 고른 취향 먼저)
        final data = _flow(base, slots: ['식사'], hour: 12)
          ..foodTypes.addAll(['한식', '분식'])
          ..dietaryRestrictions.add('밀가루');
        if (strict) data.strictDietary.add('밀가루');
        // AI는 후보 중 두 번째를 고른다 (없으면 코드가 고른다)
        final course = await kakao.run(() => api(ai: _FakeAi(pickIndex: 1)).buildCourse(data, isAlternate: false));
        return course!.stops.single.name;
      }

      expect(await second(strict: false), '동네분식');
      expect(await second(strict: true), '국밥집');
    });
  });

  group('결정 B (2026-12-07): 공원·산책을 골랐고 고른 거리 안이면 한강공원을 활동 후보에 직접 넣는다 (G3 망원역)', () {
    // 망원역: 망원한강공원의 가장 가까운 지점까지 직선 약 1,045m (걸어서 어림 20분). 1번 반경(700m)보다 멀다
    const station = (126.9105, 37.5561);
    const street = '여행 > 관광,명소 > 테마거리';
    // 카카오 검색에는 공원이 하나도 나오지 않는다 (G3: '공원' 검색이 어린이·근린공원만 돌려줘서 큰 공원 후보가 없었다)
    List<_Spot> nearby((double, double) at) => [
          _Spot('망리단길', street, _at(at, north: 200), rank: 0),
          _Spot('망원동 골목', street, _at(at, east: 300), rank: 1),
          _Spot('합정 골목', street, _at(at, north: -400), rank: 2),
        ];
    // 한강공원은 Google 리뷰가 많다 (실제 망원한강공원 수만 개)
    final info = _FakePlaceInfo({
      '망원한강공원': _google('망원한강공원', reviews: 20000),
      for (final n in ['망리단길', '망원동 골목', '합정 골목']) n: _google(n),
    });
    // 실제 길 시간은 앱이 켜져 있는 동안 기억해서, TMAP 시간을 다르게 줄 테스트는 만나는 곳을 몇 m씩 옮긴다
    // (옮겨도 가장 가까운 공원 지점까지 걸어서 어림 20분 그대로)
    Future<RecommendedCourse?> build((double, double) at, CourseFlowData data, int tmapMinutes) =>
        _FakeKakao(nearby(at)).run(() => api(tmap: _FakeTmap(tmapMinutes), info: info).buildCourse(data, isAlternate: false));

    test('혼자: 걸어서 기준 안(실제 길 18분)이면 1번 반경 밖이어도 한강공원 (가깝다는 이유로 바꾸지 않는다)', () async {
      final data = _flow(station, slots: ['활동'], hour: 14)..activities.add('한강·큰 공원');
      final course = await build(station, data, 18);
      final stop = course!.stops.single;
      expect(stop.name, '망원한강공원');
      // 만나는 곳에서 가장 가까운 공원 지점
      expect(stop.x, closeTo(126.900028, 0.0005));
      expect(stop.y, closeTo(37.551725, 0.0005));
    });

    test("예전 답 '큰 공원'·산책·명소 '알아서'도 같다", () async {
      for (final wanted in ['큰 공원', '산책·명소']) {
        CourseApiService.resetHistory();
        final data = _flow(station, slots: ['활동'], hour: 14)..activities.add(wanted);
        final course = await build(station, data, 18);
        expect(course!.stops.single.name, '망원한강공원', reason: wanted);
      }
    });

    test('실제 길로 고른 시간을 넘으면 다른 1번 후보처럼 가까운 곳으로', () async {
      final here = _at(station, east: 3);
      final data = _flow(here, slots: ['활동'], hour: 14)..activities.add('한강·큰 공원');
      final course = await build(here, data, 25);
      expect(course!.stops.single.name, isNot('망원한강공원'));
    });

    test('고른 걷는 시간(10분) 밖이면 넣지 않는다', () async {
      final here = _at(station, east: 6);
      final data = _flow(here, slots: ['활동'], hour: 14, walk: 10)..activities.add('한강·큰 공원');
      final course = await build(here, data, 5);
      expect(course!.stops.single.name, isNot('망원한강공원'));
    });

    test('공원·산책을 고르지 않았으면 넣지 않는다 (수목원은 한강공원이 대신하지 못한다)', () async {
      final here = _at(station, east: 9);
      for (final wanted in <String?>[null, '수목원·식물원']) {
        CourseApiService.resetHistory();
        final data = _flow(here, slots: ['활동'], hour: 14);
        if (wanted != null) data.activities.add(wanted);
        final course = await build(here, data, 5);
        expect(course!.stops.single.name, isNot('망원한강공원'), reason: '$wanted');
      }
    });

    test('모임: 활동 후보 모음에도 들어간다 (모임 만족도·이동 규칙은 다른 후보와 같이 본다)', () async {
      final kakao = _FakeKakao(nearby(station));
      final data = CourseFlowData(mode: FlowMode.friends)
        ..date = DateTime(2026, 12, 6)
        ..startTime = const TimeOfDay(hour: 14, minute: 0)
        ..durationHours = 4
        ..maxWalkMinutes = 20
        ..meetingLocation = _meeting(station)
        ..situation = '여유롭게 쉬기'
        ..courseSlots.add('활동')
        ..activities.addAll(['산책·명소', '한강·큰 공원']);
      final pool = await kakao.run(() => api(info: info).groupSlotPool(
            '활동',
            null,
            data,
            center: _meeting(station),
            radii: const [1000, 1500, 2000],
            time: '14:00 ~ 18:00',
          ));
      expect(pool.places.map((e) => e.$1.name), contains('망원한강공원'));
    });

    test('한강공원은 업종이 도시근린공원이어도 작은 동네 공원으로 치지 않는다', () {
      KakaoPlace place(String name, String category, {String id = ''}) => KakaoPlace(
            id: id,
            name: name,
            categoryName: category,
            addressName: '',
            roadAddressName: '',
            phone: '',
            placeUrl: '',
            x: 0,
            y: 0,
            distance: 0,
          );
      expect(CourseApiService.isSmallPark(place('망원한강공원', '여행 > 공원 > 도시근린공원', id: '8126939')), isFalse);
      expect(CourseApiService.isSmallPark(place('망원동근린공원', '여행 > 공원 > 도시근린공원')), isTrue);
    });
  });

  group('코스 규칙 다듬기 (2026-12-07 S6): 바란 활동과 다른 곳이면 이유·소개에 바란 활동을 쓰지 않는다', () {
    // 여의도: 미디어아트를 골랐는데 근처에 없어서 전시관(ALT. 1 더현대서울)이 들어갔고, 안내는 "근처에 미디어아트 전시가 없어서
    // 같은 전시 중에서 전시장으로 골랐어요"인데 AI 이유는 "감각적인 미디어아트를 즐길 수 있는 전시 공간"이었다
    const base = (126.9246, 37.5260);
    const hall = '문화,예술 > 문화시설 > 전시관';
    const wrongReason = '감각적인 미디어아트를 즐길 수 있는 전시 공간';
    KakaoPlace place(String name, String category) => KakaoPlace(
          id: name,
          name: name,
          categoryName: category,
          addressName: '',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: 0,
          y: 0,
          distance: 0,
        );

    test('낱말: 미디어아트를 바랐는데 전시관이면 미디어아트 낱말만 ("전시"는 장소와 맞아서 문제 삼지 않는다)', () {
      final words = CourseApiService.unmetActivityWords(['미디어아트'], place('ALT. 1 더현대서울', hall));
      expect(words, containsAll(['미디어아트', '몰입형']));
      expect(words, isNot(contains('전시')));
      expect(CourseApiService.mentionsAny(wrongReason, words), isTrue);
      expect(CourseApiService.mentionsAny('감각적인 미디어 아트 공간', words), isTrue);
      expect(CourseApiService.mentionsAny('연인과 천천히 둘러보기 좋은 전시 공간', words), isFalse);
    });

    test('바란 활동에 맞는 곳이면 낱말이 없다', () {
      expect(CourseApiService.unmetActivityWords(['미디어아트'], place('빛의 미디어아트관', hall)), isEmpty);
      expect(CourseApiService.unmetActivityWords(['전시·미술관'], place('ALT. 1 더현대서울', hall)), isEmpty);
      expect(CourseApiService.unmetActivityWords(['전시'], place('ALT. 1 더현대서울', hall)), isEmpty);
      expect(CourseApiService.unmetActivityWords(const [], place('ALT. 1 더현대서울', hall)), isEmpty);
      // 둘 중 하나만 맞으면 맞지 않는 쪽 낱말만 (방탈출과 전시를 골랐는데 전시관)
      expect(
        CourseApiService.unmetActivityWords(['방탈출', '전시·미술관'], place('ALT. 1 더현대서울', hall)),
        containsAll(['방탈출', '이스케이프']),
      );
    });

    Future<RecommendedCourse?> build(String name, AiCourseService ai) {
      final kakao = _FakeKakao([_Spot(name, hall, _at(base, north: 200))]);
      final info = _FakePlaceInfo({name: _google(name, reviews: 300)});
      final data = _flow(base, slots: ['활동'], hour: 15)..activities.add('미디어아트');
      return kakao.run(() => api(ai: ai, info: info).buildCourse(data, isAlternate: false));
    }

    test('처음 코스: AI 이유가 바란 미디어아트를 말하면 쓰지 않고, 같은 말을 한 소개도 쓰지 않는다', () async {
      final course = await build(
        'ALT. 1 더현대서울',
        _ReasonAi(wrongReason, summary: '널찍한 카페에서 담소를 나누고 미디어아트를 즐기는 데이트'),
      );
      final stop = course!.stops.single;
      expect(stop.name, 'ALT. 1 더현대서울');
      expect(course.notice, contains('미디어아트 전시가 없어서'));
      // (테스트에는 진짜 AI가 없어서 다시 쓰기도 실패한다: 이유 상자를 숨긴다)
      expect(stop.reason, isNot(contains('미디어아트')));
      expect(course.summary, isNot(contains('미디어아트')));
    });

    test('바란 활동에 맞는 곳이면 AI 이유·소개를 그대로 쓴다', () async {
      final course = await build(
        '빛의 미디어아트관',
        _ReasonAi(wrongReason, summary: '미디어아트를 즐기는 데이트'),
      );
      expect(course!.stops.single.reason, wrongReason);
      expect(course.summary, '미디어아트를 즐기는 데이트');
    });

    test('바란 활동과 다른 곳이어도 그 말을 하지 않은 이유는 그대로 쓴다', () async {
      final course = await build('ALT. 1 더현대서울', _ReasonAi('연인과 천천히 둘러보기 좋은 전시 공간'));
      expect(course!.stops.single.reason, '연인과 천천히 둘러보기 좋은 전시 공간');
    });
  });

  // 2026-12-07 사용자 의견: 내 취향에서 인형뽑기·가챠 하나만 골랐는데 보드게임카페 '레드버튼'이 추천됐다.
  // 사용자 요청: 고른 취향을 가장 먼저 지키고 알아서 다른 것으로 바꾸지 않기. 사정이 있어 바꾸면 코스 안내로 알리기
  group('고른 취향 그대로 (인형뽑기·가챠만 골랐는데 보드게임카페 레드버튼)', () {
    const base = (126.8650, 37.4770); // 광명 하안동 근처
    const board = '가정,생활 > 여가시설 > 보드카페';
    const claw = '가정,생활 > 여가시설 > 뽑기방';
    const capsule = '가정,생활 > 여가시설 > 뽑기방 > 랜덤캡슐토이';
    const photo = '가정,생활 > 사진 > 사진관,포토스튜디오 > 즉석사진';
    const hall = '문화,예술 > 문화시설 > 전시관';
    // 어느 검색어로 찾아도 맨 앞에 나온다
    final redButton = _Spot('레드버튼 광명하안점', board, _at(base, north: 60));
    final gallery = _Spot('하안 갤러리', hall, _at(base, north: 200), rank: 1);

    Future<RecommendedCourse?> build(List<_Spot> spots, List<String> activities, AiCourseService ai) {
      final data = _flow(base, slots: ['활동'], hour: 15, hours: 2)..activities.addAll(activities);
      return _FakeKakao(spots).run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
    }

    test('근처에 뽑기방·가챠샵이 있으면 AI에게 보드게임카페를 보여 주지 않고, AI가 못 골라도 뽑기방·가챠샵', () async {
      final spots = [
        redButton,
        _Spot('뽑기천국 하안점', claw, _at(base, north: 300), queries: {'인형뽑기'}, rank: 1),
        _Spot('캡슐토이랜드', capsule, _at(base, east: 300), queries: {'가챠샵'}, rank: 1),
      ];
      final ai = _NameAi('레드버튼 광명하안점');
      final course = await build(spots, ['인형뽑기·가챠'], ai);
      expect(ai.shown['활동'] ?? const <String>[], isNot(contains('레드버튼 광명하안점')));
      expect(course!.stops.single.name, isIn(['뽑기천국 하안점', '캡슐토이랜드']));
      expect(course.notice, isNot(contains('인형뽑기·가챠')));

      CourseApiService.resetHistory();
      final fallback = await build(spots, ['인형뽑기·가챠'], _FakeAi());
      expect(fallback!.stops.single.name, isIn(['뽑기천국 하안점', '캡슐토이랜드']));
    });

    test('근처에 없으면 같은 놀이에서 고르고 그렇다고 알린다 (한 번만)', () async {
      final course = await build([redButton], ['인형뽑기·가챠'], _FakeAi(pickIndex: 0));
      expect(course!.stops.single.name, '레드버튼 광명하안점');
      expect(course.notice, contains('근처에 인형뽑기·가챠가 없어서 같은 놀이 중에서 보드게임 카페로 골랐어요'));
      expect(course.notice, isNot(contains('코스 가까이에서 찾지 못했어요')));
    });

    test('다른 활동도 골랐으면 한 칸은 그 활동, 인형뽑기·가챠는 가는 길에 들를 곳으로 (없으면 없다고)', () async {
      final nearby = await build(
        [redButton, gallery, _Spot('뽑기천국 하안점', claw, _at(base, north: 250), queries: {'인형뽑기'}, rank: 1)],
        ['인형뽑기·가챠', '전시'],
        _NameAi('레드버튼 광명하안점'),
      );
      expect(nearby!.stops.single.name, '하안 갤러리');
      expect(nearby.notice, contains('인형뽑기·가챠(뽑기천국 하안점)가 있어요'));

      CourseApiService.resetHistory();
      final none = await build([redButton, gallery], ['인형뽑기·가챠', '전시'], _NameAi('레드버튼 광명하안점'));
      expect(none!.stops.single.name, '하안 갤러리');
      expect(none.notice, contains('인형뽑기·가챠는 코스 가까이에서 찾지 못했어요'));
    });

    test('셀프사진관만 골랐으면 즉석사진(인생네컷 등)을 한 칸으로 넣는다 (전에는 활동 후보에서 늘 뺐다)', () async {
      final course = await build(
        [redButton, _Spot('포토이즘박스 하안점', photo, _at(base, north: 150), queries: {'셀프사진관'}, rank: 1)],
        ['셀프사진관'],
        _NameAi('레드버튼 광명하안점'),
      );
      expect(course!.stops.single.name, '포토이즘박스 하안점');
    });

    group('음식', () {
      const sushi = '음식점 > 일식 > 초밥,롤';
      CourseFlowData korean() => _flow(base, slots: ['식사'], hour: 12, hours: 2)..foodTypes.add('한식');

      test('고른 음식(한식)이 근처에 체인뿐이어도 다른 음식의 개인 가게보다 먼저 (AI가 못 골라도)', () async {
        final spots = [
          _Spot('스시하루', sushi, _at(base, north: 50), rank: 0),
          _Spot('본죽 하안점', '음식점 > 한식 > 죽 > 본죽&비빔밥cafe', _at(base, north: 120), rank: 1),
        ];
        final ai = _NameAi('스시하루');
        final course = await _FakeKakao(spots).run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
        expect(ai.shown['식사'] ?? const <String>[], isNot(contains('스시하루')));
        expect(course!.stops.single.name, '본죽 하안점');
        expect(course.notice, isNot(contains('고른 음식')));

        CourseApiService.resetHistory();
        final fallback = await _FakeKakao(spots).run(() => api(tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
        expect(fallback!.stops.single.name, '본죽 하안점');
      });

      test('고른 음식이 근처에 없으면 다른 음식으로 고르고 그렇다고 알린다', () async {
        final course = await _FakeKakao([_Spot('스시하루', sushi, _at(base, north: 50))])
            .run(() => api(tmap: _FakeTmap(5)).buildCourse(korean(), isAlternate: false));
        expect(course!.stops.single.name, '스시하루');
        expect(course.notice, contains('근처에서 고른 음식(한식)을 찾지 못해서 다른 음식으로 골랐어요'));
      });
    });
  });

  group('규칙 다시 짜기 (2026-12-07: 화장실 같은 당연한 조건이 맛집보다 앞에 섰다)', () {
    const base = (126.9251, 37.5451);
    tearDown(() => PlaceConditionService.debugCheck = null);

    // 리뷰가 많은 곳(점수 높음)과 적은 곳(점수 낮음). 두 곳 모두 검증은 된 곳이다.
    final info = _FakePlaceInfo({
      '유명한식당': _google('유명한식당', reviews: 3000),
      // 2026-12-10 카카오 기준(식사 리뷰 25개)에도 못 미치게
      '작은식당': _google('작은식당', reviews: 20),
    });
    List<_Spot> spots() => [
          _Spot('작은식당', _korean, _at(base, north: 50), rank: 0),
          _Spot('유명한식당', _korean, _at(base, north: 120), rank: 1),
        ];
    CourseFlowData meal(String condition) => _flow(base, slots: ['식사'])
      ..foodTypes.add('한식')
      ..conditions.add(condition);

    test('매장 안 화장실: 있다는 후기만으로는 더 나은 곳을 앞지르지 못한다 (후기에 말이 없는 건 감점하지 않는다)', () async {
      PlaceConditionService.debugCheck = (place, label) async => place.name == '작은식당'
          ? const ConditionEvidence('매장 안 화장실', ConditionVerdict.yes, quote: '…내부 화장실 있음…')
          : const ConditionEvidence('매장 안 화장실', ConditionVerdict.unknown);
      final course = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5), info: info).buildCourse(meal('매장 안 화장실'), isAlternate: false));
      expect(course!.stops.single.name, '유명한식당');
    });

    test('매장 안 화장실: 없다는 후기가 있는 곳은 뒤로 (더 나은 곳이어도)', () async {
      PlaceConditionService.debugCheck = (place, label) async => place.name == '유명한식당'
          ? const ConditionEvidence('매장 안 화장실', ConditionVerdict.no, quote: '…화장실은 건물 밖 공용…')
          : const ConditionEvidence('매장 안 화장실', ConditionVerdict.unknown);
      // 2026-12-10부터 평점·리뷰 기준(카카오 식사 3.5점·리뷰 25개)이 자리 조건보다 앞이라, 두 곳 모두 기준을 넘게 둔다
      final bothTrusted = _FakePlaceInfo({
        '유명한식당': _google('유명한식당', reviews: 3000),
        '작은식당': _google('작은식당', reviews: 60),
      });
      final course = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5), info: bothTrusted).buildCourse(meal('매장 안 화장실'), isAlternate: false));
      expect(course!.stops.single.name, '작은식당');
    });

    test('2026-12-10: 평점·리뷰 기준을 넘는 곳이 있으면 화장실 없다는 후기보다 그 기준이 먼저', () async {
      PlaceConditionService.debugCheck = (place, label) async => place.name == '유명한식당'
          ? const ConditionEvidence('매장 안 화장실', ConditionVerdict.no, quote: '…화장실은 건물 밖 공용…')
          : const ConditionEvidence('매장 안 화장실', ConditionVerdict.unknown);
      final course = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5), info: info).buildCourse(meal('매장 안 화장실'), isAlternate: false));
      expect(course!.stops.single.name, '유명한식당');
    });

    test('단체석 있다는 후기는 15% 가산: 점수 차가 크지 않으면 앞에, 훨씬 나은 곳은 이기지 못한다', () async {
      PlaceConditionService.debugCheck = (place, label) async => place.name == '작은식당'
          ? const ConditionEvidence('단체석', ConditionVerdict.yes, quote: '…단체석 완비…')
          : const ConditionEvidence('단체석', ConditionVerdict.unknown);
      // 리뷰 3000 vs 30: 점수 차가 15%보다 크다 → 유명한식당
      final far = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5), info: info).buildCourse(meal('식사:단체석'), isAlternate: false));
      expect(far!.stops.single.name, '유명한식당');
      // 리뷰 60 vs 50: 점수 차가 작다 → 단체석 후기 있는 작은식당
      CourseApiService.resetHistory();
      final close = _FakePlaceInfo({
        '유명한식당': _google('유명한식당', reviews: 60),
        '작은식당': _google('작은식당', reviews: 50),
      });
      final near = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5), info: close).buildCourse(meal('식사:단체석'), isAlternate: false));
      expect(near!.stops.single.name, '작은식당');
    });

    test('중요한 것 가성비: 가격 정보로 가성비 좋은 곳에 15% 가산 (가격을 모르는 곳은 싸다고 보지 않는다)', () async {
      GooglePlace priced(String name, int reviews, {int? end}) => GooglePlace(
            id: 'g-$name',
            name: name,
            address: '',
            lat: 0,
            lng: 0,
            rating: 4.2,
            userRatingCount: reviews,
            primaryType: 'restaurant',
            googleMapsUri: '',
            photoNames: const [],
            businessStatus: 'OPERATIONAL',
            priceStart: end == null ? null : 10000,
            priceEnd: end,
          );
      final cheap = _FakePlaceInfo({
        '작은식당': priced('작은식당', 50, end: 20000),
        '유명한식당': priced('유명한식당', 60),
      });
      CourseFlowData value() => _flow(base, slots: ['식사'])
        ..foodTypes.add('한식')
        ..priorities.add('가성비');
      final course = await _FakeKakao(spots())
          .run(() => api(tmap: _FakeTmap(5), info: cheap).buildCourse(value(), isAlternate: false));
      expect(course!.stops.single.name, '작은식당');
      // 가성비를 안 고르면 그대로 점수 순
      CourseApiService.resetHistory();
      final plain = await _FakeKakao(spots()).run(() => api(tmap: _FakeTmap(5), info: cheap)
          .buildCourse(_flow(base, slots: ['식사'])..foodTypes.add('한식'), isAlternate: false));
      expect(plain!.stops.single.name, '유명한식당');
    });

    test('하고 싶은 활동을 골랐으면 AI 검색어 중 고른 활동이 아닌 것(코인노래방)은 쓰지 않는다', () async {
      final kakao = _FakeKakao([
        _Spot('노래천국', '가정,생활 > 노래방 > 코인노래방', _at(base, north: 60), queries: {'코인노래방'}),
        _Spot('동네책방', '문화,예술 > 도서 > 서점', _at(base, north: 90), queries: {'서점', '독립서점'}),
      ]);
      final data = _flow(base, slots: ['활동'])..activities.add('책·음악');
      final course = await kakao.run(() => api(
            ai: _FakeAi(planResult: const AiCoursePlan(slots: ['활동'], queries: {'활동': ['코인노래방', '서점']}, concept: '')),
            tmap: _FakeTmap(5),
          ).buildCourse(data, isAlternate: false));
      expect(kakao.asked, isNot(contains('코인노래방')));
      expect(kakao.asked, contains('서점'));
      expect(course!.stops.single.name, '동네책방');
    });

    test('검색어 거르기: 고른 활동을 찾는 말인지', () {
      expect(ActivityCatalog.queryFits('서점', ['책·음악']), isTrue);
      expect(ActivityCatalog.queryFits('보드게임카페', ['책·음악', '이색 체험']), isFalse);
      expect(ActivityCatalog.queryFits('보드게임카페', ['놀이']), isTrue);
      expect(ActivityCatalog.queryFits('영화관', ['영화']), isTrue);
    });
  });

  // 2026-12-07 사용자 의견: 코스 장소마다 AI 한 줄이 "화장실 접근성이 좋고…", "매장 안 화장실이 편리함"이었다
  group('추천 이유에 화장실 얘기를 쓰지 않는다', () {
    const base = (126.9780, 37.5665);
    Future<RecommendedCourse?> build(AiCourseService ai) {
      final kakao = _FakeKakao([_Spot('모퉁이 식당', _korean, _at(base, north: 150))]);
      final info = _FakePlaceInfo({'모퉁이 식당': _google('모퉁이 식당', reviews: 300)});
      return kakao.run(() => api(ai: ai, info: info).buildCourse(_flow(base, slots: ['식사']), isAlternate: false));
    }

    test('AI 이유가 화장실 얘기면 쓰지 않는다 (AI가 고른 곳이라 소개는 그대로)', () async {
      final course = await build(_ReasonAi('화장실 접근성이 좋고 혼자 식사하기 편한 곳', summary: '혼자 즐기는 편안한 저녁'));
      expect(course!.stops.single.name, '모퉁이 식당');
      // (테스트에는 진짜 AI가 없어서 다시 쓰기도 실패한다: 이유 상자를 숨긴다)
      expect(course.stops.single.reason, isEmpty);
      expect(course.summary, '혼자 즐기는 편안한 저녁');
    });

    test('화장실 얘기가 없으면 AI 이유를 그대로 쓴다', () async {
      final course = await build(_ReasonAi('혼자 식사하기 편한 동네 식당'));
      expect(course!.stops.single.reason, '혼자 식사하기 편한 동네 식당');
    });
  });
  group('혼자 먹기 어려운 곳 (2026-12-08 혼자 코스 시험 S01: 혼자 한식에 곱창타운, 다시 추천에 통큰갈비)', () {
    const base = (126.9246, 37.5571);
    const gopchang = '음식점 > 한식 > 육류,고기 > 곱창,막창';
    const galbi = '음식점 > 한식 > 육류,고기 > 갈비';
    const gukbap = '음식점 > 한식 > 국밥';
    const baekban = '음식점 > 한식 > 한정식';
    final gop = _Spot('마포곱창타운', gopchang, _at(base, north: 50), rank: 0);
    final gal = _Spot('통큰갈비', galbi, _at(base, north: 80), rank: 1);
    final guk = _Spot('합천돼지국밥', gukbap, _at(base, north: 120), rank: 2);
    final bae = _Spot('동네백반', baekban, _at(base, north: 150), rank: 3);

    Future<(RecommendedCourse?, _NameAi)> build(List<_Spot> spots, List<String> who, List<String> foods,
        {String pick = '마포곱창타운'}) async {
      final ai = _NameAi(pick);
      final data = _flow(base, slots: ['식사'], hour: 12, hours: 2)
        ..withWhom.addAll(who)
        ..foodTypes.addAll(foods);
      final course =
          await _FakeKakao(spots).run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      return (course, ai);
    }

    test('혼자 한식이면 곱창·고기구이는 AI에게 보여 주지 않고 혼자 먹기 좋은 곳에서 고른다', () async {
      final (course, ai) = await build([gop, gal, guk, bae], ['혼자'], ['한식']);
      expect(ai.shown['식사'], isNot(contains('마포곱창타운')));
      expect(ai.shown['식사'], isNot(contains('통큰갈비')));
      expect(course!.stops.single.name, isIn(['합천돼지국밥', '동네백반']));
    });

    test('혼자 먹기 좋은 곳이 한 곳뿐이어도 그곳, AI가 못 골라도 코드가 그곳을 먼저', () async {
      final (course, _) = await build([gop, gal, guk], ['혼자'], ['한식']);
      expect(course!.stops.single.name, '합천돼지국밥');
      CourseApiService.resetHistory();
      final data = _flow(base, slots: ['식사'], hour: 12, hours: 2)
        ..withWhom.add('혼자')
        ..foodTypes.add('한식');
      final fallback = await _FakeKakao([gop, gal, guk])
          .run(() => api(ai: _FakeAi(), tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(fallback!.stops.single.name, '합천돼지국밥');
    });

    test('혼자 먹기 좋은 곳이 없으면 칸이 비지 않게 그대로 넣는다', () async {
      final (course, _) = await build([gop, gal], ['혼자'], ['한식']);
      expect(course!.stops.single.name, '마포곱창타운');
    });

    test('고기구이를 직접 고른 혼자는 그대로 (바란 것이다)', () async {
      final (course, ai) = await build([gop, gal, guk, bae], ['혼자'], ['고기구이'], pick: '통큰갈비');
      expect(ai.shown['식사'], contains('통큰갈비'));
      expect(course!.stops.single.name, '통큰갈비');
    });

    test('친구와 함께면 그대로', () async {
      final (course, ai) = await build([gop, gal, guk, bae], ['친구'], ['한식']);
      expect(ai.shown['식사'], contains('마포곱창타운'));
      expect(course!.stops.single.name, '마포곱창타운');
    });

    // 2026-12-08 (S01 다시 추천): 1순위 한식 후보가 통큰갈비·고삼이라 AI에게는 고삼이 하나만 보였고, 고삼이가 앞 장소에서 멀자
    // 코드가 1순위라는 이유로 통큰갈비를 2순위 일식 가게보다 앞에 두어 골랐다
    final sushi = _Spot('동네스시', '음식점 > 일식 > 초밥,롤', _at(base, north: 200), rank: 4);
    final ramen = _Spot('골목라멘', '음식점 > 일식 > 일본식라면', _at(base, north: 230), rank: 5);

    test('1순위 한식이 갈비·곱창집뿐이면 2순위 일식 가게를 AI에게 보여 준다', () async {
      final (course, ai) = await build([gop, gal, sushi, ramen], ['혼자'], ['한식', '일식']);
      expect(ai.shown['식사'], unorderedEquals(['동네스시', '골목라멘']));
      expect(course!.stops.single.name, isIn(['동네스시', '골목라멘']));
    });

    test('AI가 못 고르면 코드도 1순위 갈비·곱창집보다 2순위 일식 가게를 먼저', () async {
      final data = _flow(base, slots: ['식사'], hour: 12, hours: 2)
        ..withWhom.add('혼자')
        ..foodTypes.addAll(['한식', '일식']);
      final course = await _FakeKakao([gop, gal, sushi, ramen])
          .run(() => api(ai: _FakeAi(), tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(course!.stops.single.name, isIn(['동네스시', '골목라멘']));
    });

    test('1순위 한식에 혼자 먹기 좋은 곳이 한 곳이면 그곳과 2순위 가게를 같이 보여 준다 (갈비집은 빼고)', () async {
      final (_, ai) = await build([gop, gal, guk, sushi, ramen], ['혼자'], ['한식', '일식']);
      expect(ai.shown['식사'], containsAll(['합천돼지국밥', '동네스시']));
      expect(ai.shown['식사'], isNot(contains('통큰갈비')));
      expect(ai.shown['식사'], isNot(contains('마포곱창타운')));
    });

    test('업종으로 알아보기: 고기구이·곱창·족발·샤브샤브는 어렵고, 갈비탕·국밥·백반은 괜찮다', () {
      KakaoPlace place(String name, String category) => KakaoPlace(
            id: name,
            name: name,
            categoryName: category,
            addressName: '',
            roadAddressName: '',
            phone: '',
            placeUrl: '',
            x: 0,
            y: 0,
            distance: 0,
          );
      expect(CourseApiService.sharedDishPlace(place('마포곱창타운', gopchang)), isTrue);
      expect(CourseApiService.sharedDishPlace(place('원조족발', '음식점 > 한식 > 족발,보쌈')), isTrue);
      expect(CourseApiService.sharedDishPlace(place('채선당', '음식점 > 샤브샤브')), isTrue);
      expect(CourseApiService.sharedDishPlace(place('왕갈비탕', galbi)), isFalse);
      expect(CourseApiService.sharedDishPlace(place('합천돼지국밥', gukbap)), isFalse);
      expect(CourseApiService.sharedDishPlace(place('김치찌개집', '음식점 > 한식 > 찌개,전골')), isFalse);
    });
  });

  group('궁·큰 공원은 가장 가까운 문으로 거리를 잰다 (2026-12-08 혼자 코스 시험 S14: 광화문역·궁·걷기 10분)', () {
    const station = (126.9768, 37.571);
    const palace = '여행 > 관광,명소 > 문화유적 > 고궁,궁';
    // 카카오 경복궁 대표 좌표는 흥례문 뒤라 광화문역에서 735m (광화문은 551m)
    final spots = [
      _Spot('역앞한정식', '음식점 > 한식 > 한정식', _at(station, north: 100), rank: 0),
      _Spot('경복궁', palace, (126.97689786832184, 37.577613288258206), rank: 1),
      _Spot('청진공원', '여행 > 공원 > 도시근린공원', _at(station, east: 300, north: 50), rank: 2),
    ];
    CourseFlowData data({List<String> slots = const ['활동'], bool palaceChosen = true}) =>
        _flow(station, slots: slots, hour: 12, hours: 3, walk: 10)
          ..withWhom.add('부모님')
          ..activities.addAll(palaceChosen ? ['궁·한옥·성곽'] : const []);

    test('1번: 가깝다는 이유로 고른 활동이 아닌 공원(304m)으로 바꾸지 않고, 코스 자리는 광화문', () async {
      final ai = _NameAi('경복궁');
      final course = await _FakeKakao(spots).run(() => api(ai: ai, tmap: _FakeTmap(8)).buildCourse(data(), isAlternate: false));
      final stop = course!.stops.single;
      expect(stop.name, '경복궁');
      expect((stop.x, stop.y), (126.97685309595215, 37.57596445980707), reason: '광화문');
    });

    test('2번: 대표 좌표가 반경(500m) 밖이어도 광화문이 반경 안이면 고른 궁을 후보에 넣는다', () async {
      final ai = _NameAi('경복궁');
      final course = await _FakeKakao(spots)
          .run(() => api(ai: ai, tmap: _FakeTmap(8)).buildCourse(data(slots: ['식사', '활동']), isAlternate: false));
      expect(ai.shown['활동'], contains('경복궁'));
      expect(course!.stops.map((s) => s.name), ['역앞한정식', '경복궁']);
      expect((course.stops.last.x, course.stops.last.y), (126.97685309595215, 37.57596445980707));
    });

    test('궁을 고르지 않았으면 반경 밖 경복궁을 일부러 넣지는 않는다', () async {
      final ai = _NameAi('경복궁');
      await _FakeKakao(spots).run(() => api(ai: ai, tmap: _FakeTmap(8))
          .buildCourse(data(slots: ['식사', '활동'], palaceChosen: false), isAlternate: false));
      expect(ai.shown['활동'] ?? const <String>[], isNot(contains('경복궁')));
    });
  });

  group('예산에 맞는 곳이 없으면 어림 가격이 싼 곳부터 다시 넣는다 (2026-12-08 혼자 코스 시험 S22: 스테이크 + 1~2만원)', () {
    const base = (126.9246, 37.5571);
    const steak = '음식점 > 양식 > 스테이크,립';
    GooglePlace priced(String name, {int? start, String level = ''}) => GooglePlace(
          id: 'g-$name',
          name: name,
          address: '',
          lat: 0,
          lng: 0,
          rating: 4.5,
          userRatingCount: 300,
          primaryType: 'restaurant',
          googleMapsUri: '',
          photoNames: const [],
          businessStatus: 'OPERATIONAL',
          priceLevel: level,
          priceStart: start,
        );
    // 셋 다 1~2만원 예산을 넘는다: 1인 10만원부터 / 가격 모름(스테이크 업종이라 비싼 편으로 어림) / 가격대 '보통'
    final spots = [
      _Spot('프라임스테이크', steak, _at(base, north: 50), rank: 0),
      _Spot('동네스테이크', steak, _at(base, north: 100), rank: 1),
      _Spot('보통경양식', '음식점 > 양식', _at(base, north: 150), rank: 2),
    ];
    final info = _FakePlaceInfo({
      '프라임스테이크': priced('프라임스테이크', start: 100000),
      '동네스테이크': priced('동네스테이크'),
      '보통경양식': priced('보통경양식', level: 'PRICE_LEVEL_MODERATE'),
    });
    CourseFlowData data() => _flow(base, slots: ['식사'], hour: 12, hours: 2)
      ..withWhom.add('혼자')
      ..budget = '1~2만원';

    test('AI에게는 어림 가격이 싼 순으로 보여 주고, 1인 10만원부터인 곳은 맨 뒤', () async {
      final ai = _NameAi('없는가게');
      await _FakeKakao(spots).run(() => api(ai: ai, tmap: _FakeTmap(5), info: info).buildCourse(data(), isAlternate: false));
      expect(ai.shown['식사'], ['보통경양식', '동네스테이크', '프라임스테이크']);
    });

    test('AI가 못 고르면 코드도 어림 가격이 가장 싼 곳을 고르고, 안내는 예산보다 비쌀 수 있다고 한다', () async {
      final course = await _FakeKakao(spots)
          .run(() => api(ai: _FakeAi(), tmap: _FakeTmap(5), info: info).buildCourse(data(), isAlternate: false));
      expect(course!.stops.single.name, '보통경양식');
      expect(course.notice, contains('근처에 예산에 맞는 식사가 없어서 예산보다 비쌀 수 있는 곳을 넣었어요'));
    });
  });

  group('카페 칸에 스터디카페·스터디룸은 넣지 않는다 (2026-12-08 혼자 코스 시험 S01: 카공에 셀스스터디룸)', () {
    const base = (126.9246, 37.5571);
    const studyRoom = '서비스,산업 > 전문대행 > 공간대여 > 스터디카페,스터디룸';
    KakaoPlace place(String name, String category) => KakaoPlace(
          id: name,
          name: name,
          categoryName: category,
          addressName: '',
          roadAddressName: '',
          phone: '',
          placeUrl: '',
          x: 0,
          y: 0,
          distance: 0,
        );

    test('업종에 카페가 들어 있어도 공간대여 스터디룸은 카페도 활동도 아니다 (음식점 업종의 카페는 그대로)', () {
      expect(CourseApiService.fitsSlot(place('셀스스터디룸 홍대점', studyRoom), '카페'), isFalse);
      expect(CourseApiService.fitsSlot(place('셀스스터디룸 홍대점', studyRoom), '활동'), isFalse);
      expect(CourseApiService.fitsSlot(place('카페공명 연남점', '음식점 > 카페 > 커피전문점'), '카페'), isTrue);
      expect(CourseApiService.fitsSlot(place('카페꼼마 홍대점', '음식점 > 카페 > 테마카페 > 디저트카페'), '카페'), isTrue);
    });

    test('검색에서 스터디룸이 먼저 나와도 카페 칸 후보는 카페만', () async {
      final room = _Spot('셀스스터디룸', studyRoom, _at(base, north: 60), rank: 0);
      final cafe = _Spot('조용한카페', '음식점 > 카페 > 커피전문점', _at(base, north: 120), rank: 1);
      final ai = _NameAi('셀스스터디룸');
      final data = _flow(base, slots: ['카페'], hour: 14, hours: 2)..withWhom.add('혼자');
      final course = await _FakeKakao([room, cafe])
          .run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(data, isAlternate: false));
      expect(ai.shown['카페'], isNot(contains('셀스스터디룸')));
      expect(course!.stops.single.name, '조용한카페');
    });
  });

  group('식사 칸은 업종·이름이 고른 음식인 곳을 먼저 확인한다 (2026-12-08 혼자 코스 시험 S02: 파스타 → 중식·스테이크집)', () {
    const base = (126.9246, 37.5571);
    const italian = '음식점 > 양식 > 이탈리안';
    // 카카오는 메뉴로도 찾아서 '파스타'로 찾으면 업종이 다른 곳(중식·스테이크·샐러드 등)이 먼저 나온다
    final menuOnly = [
      _Spot('희희 더블해피니스', '음식점 > 중식', _at(base, north: 40), queries: {'파스타'}, rank: 0),
      _Spot('미도인', '음식점 > 양식 > 스테이크,립', _at(base, north: 60), queries: {'파스타'}, rank: 1),
      _Spot('스케줄', '음식점 > 양식', _at(base, north: 80), queries: {'파스타'}, rank: 2),
      _Spot('동네중식', '음식점 > 중식', _at(base, north: 100), queries: {'파스타'}, rank: 3),
      _Spot('분식집', '음식점 > 분식', _at(base, north: 120), queries: {'파스타'}, rank: 4),
      _Spot('샐러드집', '음식점 > 양식 > 샐러드', _at(base, north: 140), queries: {'파스타'}, rank: 5),
    ];
    final italians = [
      _Spot('까망', italian, _at(base, north: 200), queries: {'이탈리안'}, rank: 10),
      _Spot('마리오네', italian, _at(base, north: 300), queries: {'이탈리안'}, rank: 11),
    ];
    final japanese = [
      _Spot('스시집', '음식점 > 일식 > 초밥,롤', _at(base, north: 160), queries: {'일식 맛집', '일식'}, rank: 6),
      _Spot('라멘집', '음식점 > 일식 > 일본식라면', _at(base, north: 180), queries: {'일식 맛집', '일식'}, rank: 7),
    ];

    CourseFlowData data(List<String> foods) => _flow(base, slots: ['식사'], hour: 18, hours: 2)
      ..withWhom.add('연인')
      ..foodTypes.addAll(foods);

    test('1순위 파스타·2순위 일식: AI 기획 없이 찾아도 이탈리안 가게를 확인해서 AI에게 그곳만 보여 준다', () async {
      final ai = _NameAi('스케줄');
      final course = await _FakeKakao([...menuOnly, ...japanese, ...italians])
          .run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(data(['파스타', '일식']), isAlternate: false));
      expect(ai.shown['식사'], unorderedEquals(['까망', '마리오네']));
      expect(course!.stops.single.name, isIn(['까망', '마리오네']));
    });

    test('AI가 못 골라도 코드가 이탈리안 가게를 먼저', () async {
      final course = await _FakeKakao([...menuOnly, ...japanese, ...italians])
          .run(() => api(ai: _FakeAi(), tmap: _FakeTmap(5)).buildCourse(data(['파스타', '일식']), isAlternate: false));
      expect(course!.stops.single.name, isIn(['까망', '마리오네']));
    });

    test('이탈리안 가게가 없으면 파스타로 찾은 곳을 그대로 쓴다 (1순위만 고름)', () async {
      final ai = _NameAi('스케줄');
      final course = await _FakeKakao(menuOnly)
          .run(() => api(ai: ai, tmap: _FakeTmap(5)).buildCourse(data(['파스타']), isAlternate: false));
      expect(ai.shown['식사'], contains('스케줄'));
      expect(course!.stops.single.name, '스케줄');
    });
  });

  group('걸어서 먼 곳을 바꿀 때도 체인은 마지막 (2026-12-08 혼자 코스 시험 S04: 자차로 한강공원 뒤 카페가 투썸플레이스)', () {
    const base = (126.9246, 37.5571);
    KakaoPlace cafe(String name, double north, {String category = _coffee}) {
      final at = _at(base, north: north);
      return KakaoPlace(
        id: name,
        name: name,
        categoryName: category,
        addressName: '',
        roadAddressName: '',
        phone: '',
        placeUrl: '',
        x: at.$1,
        y: at.$2,
        distance: 0,
      );
    }

    // 걸어서 10분 = 직선 약 515m 안 (TMAP이 없으면 직선 × 1.3으로 어림)
    final chain = cafe('스타벅스 테스트점', 100, category: '$_coffee > 스타벅스');
    final farPlain = cafe('먼동네카페', 900);
    final nearPlain = cafe('골목카페', 200);

    test('이미 찾은 곳에 걸어갈 개인 카페가 없으면 둘레를 다시 찾아 개인 카페를 넣는다', () async {
      var asked = 0;
      final hit = await api().pickWithinWalk(base, [farPlain, chain], 10, avoidChain: true, around: () async {
        asked++;
        return (places: [chain, nearPlain], accept: null);
      });
      expect(hit!.$1.name, '골목카페');
      expect(asked, 1);
    });

    test('둘레에도 개인 카페가 없으면 칸이 비지 않게 체인', () async {
      final hit = await api().pickWithinWalk(base, [farPlain, chain], 10,
          avoidChain: true, around: () async => (places: [farPlain], accept: null));
      expect(hit!.$1.name, '스타벅스 테스트점');
    });

    test('이미 찾은 곳에 걸어갈 개인 카페가 있으면 다시 찾지 않는다', () async {
      var asked = 0;
      final hit = await api().pickWithinWalk(base, [chain, nearPlain], 10, avoidChain: true, around: () async {
        asked++;
        return (places: <KakaoPlace>[], accept: null);
      });
      expect(hit!.$1.name, '골목카페');
      expect(asked, 0);
    });

    test('체인을 피하지 않는 칸(카페 종류 프랜차이즈 등)은 예전처럼 먼저 걸어갈 수 있는 곳', () async {
      final hit = await api().pickWithinWalk(base, [farPlain, chain], 10,
          avoidChain: false, around: () async => (places: [nearPlain], accept: null));
      expect(hit!.$1.name, '스타벅스 테스트점');
    });
  });
}

