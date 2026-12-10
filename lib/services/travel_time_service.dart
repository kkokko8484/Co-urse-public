import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';
import '../models/transport.dart';
import '../utils/kst.dart';

/// 차로 가는 한 구간 (택시·자차)
class RoadTrip {
  /// 걸리는 시간(초)
  final int seconds;

  /// 차로 가는 거리(m)
  final int meters;

  /// 카카오가 주는 택시 예상 요금. 심야 할증이 없는 낮 요금이다.
  /// (12/03 실측: 금 밤 11시에도 낮과 같은 요금이 나옴. T맵은 할증을 넣어 35~40% 비쌌음)
  final int dayTaxiFare;

  /// 통행료
  final int tollFare;

  /// 이 구간을 출발하는 시각 (심야 할증 계산에 쓴다)
  final DateTime departAt;

  /// 약속 시각 기준 예측(카카오 미래 운행 정보)이면 true, 지금 교통(실시간)이면 false
  final bool predicted;

  /// API를 못 써서 직선거리로 어림한 값이면 true
  final bool estimated;

  const RoadTrip({
    required this.seconds,
    required this.meters,
    required this.dayTaxiFare,
    required this.tollFare,
    required this.departAt,
    this.predicted = false,
    this.estimated = false,
  });

  /// 걸리는 분 (반올림)
  int get minutes => (seconds / 60).round();

  /// 출발 시각의 심야 할증을 넣은 택시 요금 (100원 단위)
  int get taxiFare => TravelTimeService.taxiFareAt(dayTaxiFare, departAt);

  /// 출발 시각만 바꾼 복사본 (같은 10분 칸에서 잰 값을 다른 출발 시각에 쓸 때)
  RoadTrip departingAt(DateTime time) => RoadTrip(
        seconds: seconds,
        meters: meters,
        dayTaxiFare: dayTaxiFare,
        tollFare: tollFare,
        departAt: time,
        predicted: predicted,
        estimated: estimated,
      );
}

/// 지하철·버스를 한 번 타는 것 (카카오 대중교통 길찾기 steps 하나). 예: 지하철 2호선 홍대입구 → 합정 1정거장
class TransitRide {
  /// SUBWAY 또는 BUS
  final String kind;

  /// 노선 이름 (지하철 '2호선', 버스 '271'). 같은 구간에 탈 수 있는 버스가 여럿이면 첫 번째
  final String line;

  /// 노선 종류 (버스 '간선'·'지선'·'광역' 등). 모르면 빈 문자열
  final String lineType;

  /// 타는 곳·내리는 곳 이름
  final String from;
  final String to;

  /// 타고 가는 정거장 수
  final int stops;

  /// 같은 구간에 탈 수 있는 다른 버스 ([line] 말고). 지하철은 비어 있다
  final List<String> otherLines;

  /// 탄 다음 처음 서는 곳 (실시간 도착에서 방향을 고를 때 쓴다). 모르면 빈 문자열
  final String next;

  /// 타는 곳 좌표 (경도, 위도). 서울 밖 버스 실시간 도착을 찾을 때 쓴다 (2026-12-09). 모르면 null
  final double? fromX;
  final double? fromY;

  const TransitRide({
    required this.kind,
    required this.line,
    this.lineType = '',
    this.from = '',
    this.to = '',
    this.stops = 0,
    this.otherLines = const [],
    this.next = '',
    this.fromX,
    this.fromY,
  });

  bool get isSubway => kind == 'SUBWAY';
}

/// 대중교통 구간의 한 단계: 걷기 또는 타기 (2026-12-07 '타는 법' 안내).
/// 카카오 대중교통 길찾기 steps 하나, 또는 장소 ↔ 첫·마지막 정류장 사이 걷기(앱이 직선으로 어림).
class TransitStep {
  /// 타는 것. 걷기면 null
  final TransitRide? ride;

  /// 걸리는 시간(초). 타기는 타고 가는 시간만 (기다리는 시간 빼고)
  final int seconds;

  /// 거리(m)
  final int meters;

  /// 걷기: 어디까지 (정류장·역·장소 이름)
  final String walkTo;

  /// 걷기: 나가거나 들어갈 출구 ('8번 출구'). 모르면 빈 글자
  final String exit;

  /// 걷기를 앱이 직선으로 어림했으면 true ('약')
  final bool estimated;

  const TransitStep({
    this.ride,
    required this.seconds,
    required this.meters,
    this.walkTo = '',
    this.exit = '',
    this.estimated = false,
  });

  bool get isWalk => ride == null;

  /// 분 (반올림, 최소 1분)
  int get minutes => math.max(1, (seconds / 60).round());
}

/// 지하철·버스로 가는 한 구간
class TransitTrip {
  /// 걸리는 시간(초). 역까지 걷기·기다리기를 포함한다.
  final int seconds;

  /// 가는 거리(m)
  final int meters;

  /// 1인 요금 (요금이 범위로 오면 작은 값)
  final int fare;

  /// 요금이 범위로 오면 큰 값 (버스 경로는 {min, max}로 온다). 아니면 null
  final int? fareMax;

  /// 타는 것들 (지하철·버스 차례대로). 어림이면 비어 있다
  final List<TransitRide> rides;

  /// 갈아타는 횟수
  final int transfers;

  /// SUBWAY · BUS · BUS_AND_SUBWAY (어림이면 빈 문자열)
  final String type;

  /// 카카오맵 대중교통 길찾기 링크(응답의 landingURL). 일정 상세의 길 안내 버튼에 쓴다.
  final String? kakaoMapUrl;

  /// API를 못 써서 직선거리로 어림한 값이면 true
  final bool estimated;

  /// 실제로 지나가는 길 (경도, 위도): 버스·지하철·갈아타며 걷는 길을 차례대로 이은 것. 어림이면 비어 있다.
  /// 일정 상세 지도에 직선 대신 그린다 (2026-12-07). 메모리에만 두고 저장하지 않는다.
  final List<(double, double)> path;

  /// 걷기·타기 단계 (카카오 steps 차례대로, 처음·마지막 장소까지 걷기는 빠져 있다)
  final List<TransitStep> steps;

  const TransitTrip({
    required this.seconds,
    required this.meters,
    required this.fare,
    required this.transfers,
    required this.type,
    this.kakaoMapUrl,
    this.estimated = false,
    this.fareMax,
    this.rides = const [],
    this.path = const [],
    this.steps = const [],
  });

  /// 걸리는 분 (반올림)
  int get minutes => (seconds / 60).round();
}

/// 탈것 구간 시간 — 카카오모빌리티 자동차 길찾기(택시·자차)와 카카오 대중교통 길찾기. (2026-12-03 이동 시안)
///
/// - 차: 약속까지 30분 넘게 남았으면 '미래 운행 정보 길찾기'에 출발 시각을 넣어 그 시간대 예상 시간을 받는다.
///   더 가까우면 지금 교통(실시간 자동차 길찾기)으로 잰다.
///   무료 한도(2026-12 카카오모빌리티 가격표): 미래 운행 정보 하루 5,000건, 자동차 길찾기 하루 10,000건.
/// - 대중교통: 출발 시각을 넣을 수 없다. 지하철은 시간대가 바뀌어도 거의 같다. 무료 하루 1,000건.
/// - 받은 결과는 저장하지 않는다. 카카오모빌리티 담당자 답변(데브톡)이
///   '실시간 연산 및 화면 표시 후 그 즉시 저장 없이 사용하는 것은 가능'이라서,
///   같은 구간을 되묻지 않도록 앱이 켜져 있는 동안 메모리에만 1시간 둔다.
///   상업 서비스로 쓰려면 카카오모빌리티와 제휴해야 한다(같은 답변). 지금은 비상업 학생 프로젝트.
/// - API를 못 쓰면 null. 부르는 쪽은 [estimateRoad]·[estimateTransit] 어림값을 쓴다.
class TravelTimeService {
  /// [now]: 지금 한국 시각 (기본 [Kst.now]). 출발 시각(한국 시각)과 견줘 미래 운행 정보로 물을지 정하므로
  /// 기기 시간대가 한국이 아니어도(에뮬레이터 GMT) 같은 기준이어야 한다.
  ///
  /// [viaServer]: 대중교통 길찾기를 서버 함수 transitRoute로 물을지 (기본: 웹이면 그렇다).
  /// 카카오 대중교통 길찾기는 브라우저에서 CORS로 막혀서 웹은 서버를 거친다 (2026-12-08).
  /// [askServer]: 테스트용 서버 대신 (좌표 → 서버 답 {ok, json | reason}).
  TravelTimeService({
    String? apiKey,
    DateTime Function()? now,
    bool? viaServer,
    Future<Object?> Function(Map<String, double> points)? askServer,
  })  : _apiKey = apiKey ?? ApiKeys.kakaoRestApiKey,
        _now = now ?? Kst.now,
        _viaServer = viaServer ?? kIsWeb,
        _askServer = askServer ?? _callServer;

  final String _apiKey;
  final DateTime Function() _now;
  final bool _viaServer;
  final Future<Object?> Function(Map<String, double> points) _askServer;

  static Future<Object?> _callServer(Map<String, double> points) async {
    final result = await FirebaseFunctions.instanceFor(region: 'asia-northeast3')
        .httpsCallable('transitRoute', options: HttpsCallableOptions(timeout: const Duration(seconds: 15)))
        .call(points);
    return result.data;
  }

  /// 요청 하나를 기다리는 최대 시간
  static const Duration timeout = Duration(seconds: 10);

  /// 출발까지 이보다 많이 남았으면 미래 예측, 아니면 실시간으로 잰다
  static const Duration predictAfter = Duration(minutes: 30);

  /// 받은 결과를 메모리에 두는 시간
  static const Duration rememberFor = Duration(hours: 1);

  static const String _futureUrl = 'https://apis-navi.kakaomobility.com/v1/future/directions';
  static const String _directionsUrl = 'https://apis-navi.kakaomobility.com/v1/directions';
  static const String _transitUrl = 'https://dapi.kakao.com/v2/routing/publictraffic';

  bool get isConfigured => _apiKey.isNotEmpty;

  /// 앱 전체가 함께 쓰는 기억 (구간 이름 → (받은 때, 결과))
  static final Map<String, (DateTime, Object)> _remembered = {};

  /// 같은 구간을 동시에 물으면 요청 하나만 보낸다
  static final Map<String, Future<Object?>> _asking = {};

  /// 키 문제·한도 초과가 나면 잠깐 묻지 않는다
  static DateTime? _roadPausedUntil;
  static DateTime? _transitPausedUntil;

  /// 테스트용: 기억과 쉬는 시간을 모두 지운다
  @visibleForTesting
  static void forgetAll() {
    _remembered.clear();
    _asking.clear();
    _roadPausedUntil = null;
    _transitPausedUntil = null;
  }

  /// 차로 가는 시간·거리·택시 요금. 출발 시각 [departAt] 기준.
  /// 출발이 30분보다 멀면 그 시각 예측, 아니면 지금 교통. 실패하면 null.
  Future<RoadTrip?> road({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    required DateTime departAt,
  }) async {
    if (!isConfigured) return null;
    final now = _now();
    final paused = _roadPausedUntil;
    if (paused != null && now.isBefore(paused)) return null;

    final predicted = departAt.isAfter(now.add(predictAfter));
    // 미래는 출발 시각을, 실시간은 지금을 10분 칸으로 맞춰 기억한다.
    final slot = tenMinuteSlot(predicted ? departAt : now);
    final key = 'road|${_point(startX, startY)}>${_point(endX, endY)}|${predicted ? 'future' : 'now'}|${kakaoTime(slot)}';
    final trip = await _remember<RoadTrip>(
      key,
      () => _requestRoad(startX, startY, endX, endY, predicted ? slot : null, departAt),
    );
    return trip?.departingAt(departAt);
  }

  /// 지하철·버스로 가는 시간·요금. 출발 시각과 상관없다. 실패하면 null.
  /// 웹은 서버 함수 transitRoute가 서버의 키로 묻는다.
  Future<TransitTrip?> transit({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
  }) async {
    if (!isConfigured && !_viaServer) return null;
    final paused = _transitPausedUntil;
    if (paused != null && _now().isBefore(paused)) return null;
    final key = 'transit|${_point(startX, startY)}>${_point(endX, endY)}';
    return _remember<TransitTrip>(key, () => _requestTransit(startX, startY, endX, endY));
  }

  Future<T?> _remember<T extends Object>(String key, Future<T?> Function() ask) async {
    final kept = _remembered[key];
    if (kept != null && _now().difference(kept.$1) < rememberFor) return kept.$2 as T;
    final asking = _asking[key];
    if (asking != null) return (await asking) as T?;

    final request = ask();
    _asking[key] = request;
    try {
      final result = await request;
      if (result != null) {
        _forgetOld();
        _remembered[key] = (_now(), result);
      }
      return result;
    } finally {
      _asking.remove(key);
    }
  }

  /// 기억이 많이 쌓이면 1시간 지난 것을 지운다
  void _forgetOld() {
    if (_remembered.length < 2000) return;
    final now = _now();
    _remembered.removeWhere((_, v) => now.difference(v.$1) >= rememberFor);
  }

  Future<RoadTrip?> _requestRoad(
    double startX,
    double startY,
    double endX,
    double endY,
    DateTime? futureSlot,
    DateTime departAt,
  ) async {
    final uri = Uri.parse(futureSlot != null ? _futureUrl : _directionsUrl).replace(queryParameters: {
      'origin': '$startX,$startY',
      'destination': '$endX,$endY',
      'priority': 'RECOMMEND',
      'summary': 'true',
      if (futureSlot != null) 'departure_time': kakaoTime(futureSlot),
    });
    try {
      final response = await http.get(uri, headers: {'Authorization': 'KakaoAK $_apiKey'}).timeout(timeout);
      if (response.statusCode != 200) {
        debugPrint('카카오 자동차 길찾기 오류: ${response.statusCode}');
        _roadPausedUntil = _pauseFor(response.statusCode);
        return null;
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final routes = decoded is Map<String, dynamic> ? decoded['routes'] : null;
      final route = routes is List && routes.isNotEmpty ? routes.first : null;
      if (route is! Map<String, dynamic> || route['result_code'] != 0) {
        debugPrint('카카오 자동차 길찾기 결과 없음: ${route is Map<String, dynamic> ? route['result_msg'] : '-'}');
        return null;
      }
      final summary = route['summary'];
      if (summary is! Map<String, dynamic>) return null;
      final duration = summary['duration'];
      final distance = summary['distance'];
      if (duration is! num || distance is! num) return null;
      final fare = summary['fare'];
      return RoadTrip(
        seconds: duration.round(),
        meters: distance.round(),
        dayTaxiFare: fare is Map<String, dynamic> && fare['taxi'] is num ? (fare['taxi'] as num).round() : 0,
        tollFare: fare is Map<String, dynamic> && fare['toll'] is num ? (fare['toll'] as num).round() : 0,
        departAt: departAt,
        predicted: futureSlot != null,
      );
    } catch (e) {
      debugPrint('카카오 자동차 길찾기 실패: $e');
      return null;
    }
  }

  Future<TransitTrip?> _requestTransit(double startX, double startY, double endX, double endY) async {
    if (_viaServer) return _requestTransitViaServer(startX, startY, endX, endY);
    final uri = Uri.parse(_transitUrl).replace(queryParameters: {
      'start_x': '$startX',
      'start_y': '$startY',
      'end_x': '$endX',
      'end_y': '$endY',
    });
    try {
      final response = await http.get(uri, headers: {'Authorization': 'KakaoAK $_apiKey'}).timeout(timeout);
      if (response.statusCode != 200) {
        // 무료 한도(하루 1,000건)를 넘기면 400 + code -10 (12/02 확인)
        debugPrint('카카오 대중교통 길찾기 오류: ${response.statusCode}');
        _transitPausedUntil = _pauseFor(response.statusCode, quotaCode: _quotaExceeded(response));
        return null;
      }
      return parseTransit(jsonDecode(utf8.decode(response.bodyBytes)));
    } catch (e) {
      debugPrint('카카오 대중교통 길찾기 실패: $e');
      return null;
    }
  }

  /// 웹: 서버 함수 transitRoute에 묻는다. 서버 답 {ok:true, json:'카카오 답(가장 빠른 경로 하나)'}
  /// 또는 {ok:false, reason: quota·key·busy·error·no-route·bad}. 이유에 따라 휴대폰과 같이 잠깐 쉰다.
  Future<TransitTrip?> _requestTransitViaServer(double startX, double startY, double endX, double endY) async {
    try {
      final answer = await _askServer({'startX': startX, 'startY': startY, 'endX': endX, 'endY': endY})
          .timeout(timeout + const Duration(seconds: 5));
      if (answer is! Map) return null;
      if (answer['ok'] != true) {
        final reason = answer['reason']?.toString() ?? '';
        if (reason != 'no-route') debugPrint('서버 대중교통 길찾기 오류: $reason');
        _transitPausedUntil = switch (reason) {
          'quota' => _now().add(const Duration(hours: 1)),
          'key' => _now().add(const Duration(minutes: 10)),
          'busy' => _now().add(const Duration(minutes: 1)),
          _ => null,
        };
        return null;
      }
      final json = answer['json'];
      return json is String ? parseTransit(jsonDecode(json)) : null;
    } catch (e) {
      // 함수가 없거나 망이 끊기면 1분 동안 어림값으로 (구간마다 기다리지 않게)
      debugPrint('서버 대중교통 길찾기 실패: $e');
      _transitPausedUntil = _now().add(const Duration(minutes: 1));
      return null;
    }
  }

  /// 카카오 대중교통 길찾기 답 → 가장 빠른 경로 (휴대폰이 바로 받은 답과 서버가 건넨 답을 같이 읽는다)
  @visibleForTesting
  static TransitTrip? parseTransit(Object? decoded) {
    try {
      if (decoded is! Map<String, dynamic>) return null;
      final routes = decoded['routes'];
      if (routes is! List) return null;

      // 여러 경로 중 가장 빠른 것
      Map<String, dynamic>? best;
      Object? bestSteps;
      num? bestSeconds;
      for (final route in routes.whereType<Map<String, dynamic>>()) {
        final properties = route['properties'];
        if (properties is! Map<String, dynamic>) continue;
        final seconds = properties['totalTime'];
        if (seconds is num && (bestSeconds == null || seconds < bestSeconds)) {
          best = properties;
          bestSteps = route['steps'];
          bestSeconds = seconds;
        }
      }
      if (best == null || bestSeconds == null) return null;

      // 요금: 지하철은 {value}, 버스는 {min, max}로 온다 (12/05 홍대입구 → 합정 응답)
      final fare = best['fare'];
      num? fareOf(String key) => fare is Map<String, dynamic> && fare[key] is num ? fare[key] as num : null;
      final summary = decoded['properties'];
      return TransitTrip(
        seconds: bestSeconds.round(),
        meters: (best['totalDistance'] as num?)?.round() ?? 0,
        fare: (fareOf('value') ?? fareOf('min'))?.round() ?? 0,
        fareMax: fareOf('value') == null ? fareOf('max')?.round() : null,
        transfers: (best['transfers'] as num?)?.round() ?? 0,
        type: best['type']?.toString() ?? '',
        kakaoMapUrl: summary is Map<String, dynamic> ? summary['landingURL']?.toString() : null,
        rides: ridesOf(bestSteps),
        path: pathOf(bestSteps),
        steps: stepsOf(bestSteps),
      );
    } catch (e) {
      debugPrint('카카오 대중교통 길찾기 답 읽기 실패: $e');
      return null;
    }
  }

  /// 카카오 대중교통 길찾기 경로의 steps → 타는 것들 (지하철·버스만, 차례대로)
  /// steps[].properties: type(SUBWAY·BUS), stops[{name}], vehicles[{name, type}]
  static List<TransitRide> ridesOf(Object? steps) => [
        for (final s in stepsOf(steps))
          if (s.ride != null) s.ride!,
      ];

  /// 카카오 대중교통 길찾기 경로의 steps → 걷기·타기 단계 (차례대로).
  /// 걷기(WALKING)는 stops 마지막이 가는 곳, guidance 끝 '(8번 출구)'가 출구 (12/07 응답:
  /// '시청시청역까지 도보로 이동 (8번 출구)', stops ['시청역8번출구', '시청'])
  static List<TransitStep> stepsOf(Object? steps) {
    if (steps is! List) return const [];
    final result = <TransitStep>[];
    for (final step in steps.whereType<Map<String, dynamic>>()) {
      final p = step['properties'];
      if (p is! Map<String, dynamic>) continue;
      final kind = p['type']?.toString() ?? '';
      final stops = [
        for (final s in (p['stops'] is List ? p['stops'] as List : const []))
          if (s is Map) s['name']?.toString() ?? '',
      ];
      final seconds = (p['time'] as num?)?.round() ?? 0;
      final meters = (p['distance'] as num?)?.round() ?? 0;
      if (kind == 'WALKING') {
        final exit = RegExp(r'\((\d+번\s*출구)\)').firstMatch(p['guidance']?.toString() ?? '')?.group(1) ?? '';
        result.add(TransitStep(
          seconds: seconds,
          meters: meters,
          walkTo: stops.isEmpty ? '' : stops.last,
          exit: exit,
        ));
        continue;
      }
      if (kind != 'SUBWAY' && kind != 'BUS') continue;
      final vehicles = [for (final v in (p['vehicles'] is List ? p['vehicles'] as List : const [])) if (v is Map) v];
      final points = step['path'] is Map ? (step['path'] as Map)['points'] : null;
      final first = points is List && points.isNotEmpty && points.first is List ? points.first as List : const [];
      final hasFirst = first.length >= 2 && first[0] is num && first[1] is num;
      result.add(TransitStep(
        seconds: seconds,
        meters: meters,
        ride: TransitRide(
          kind: kind,
          line: subwayLineWithCity(
            kind,
            vehicles.isEmpty ? '' : vehicles.first['name']?.toString() ?? '',
            hasFirst ? (first[0] as num).toDouble() : null,
            hasFirst ? (first[1] as num).toDouble() : null,
          ),
          lineType: vehicles.isEmpty ? '' : vehicles.first['type']?.toString() ?? '',
          from: stops.isEmpty ? '' : stops.first,
          to: stops.isEmpty ? '' : stops.last,
          stops: math.max(0, stops.length - 1),
          otherLines: [for (final v in vehicles.skip(1)) v['name']?.toString() ?? ''].where((s) => s.isNotEmpty).toList(),
          next: stops.length > 1 ? stops[1] : '',
          fromX: hasFirst ? (first[0] as num).toDouble() : null,
          fromY: hasFirst ? (first[1] as num).toDouble() : null,
        ),
      ));
    }
    return result;
  }

  /// 카카오 대중교통 길찾기 경로의 steps → 지나가는 길 (경도, 위도).
  /// steps[].path.points: [[경도, 위도], ...] (버스·지하철·WALKING 모두, 12/07 통인시장 → 홍대입구 응답).
  /// 이어지는 곳에서 같은 점이 두 번 오면 하나만 둔다.
  static List<(double, double)> pathOf(Object? steps) {
    if (steps is! List) return const [];
    final points = <(double, double)>[];
    for (final step in steps.whereType<Map<String, dynamic>>()) {
      final path = step['path'];
      final list = path is Map<String, dynamic> ? path['points'] : null;
      if (list is! List) continue;
      for (final p in list) {
        if (p is! List || p.length < 2 || p[0] is! num || p[1] is! num) continue;
        final point = ((p[0] as num).toDouble(), (p[1] as num).toDouble());
        if (points.isNotEmpty && points.last == point) continue;
        points.add(point);
      }
    }
    return points.length >= 2 ? points : const [];
  }

  static bool _quotaExceeded(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map<String, dynamic> && decoded['code'] == -10;
    } catch (_) {
      return false;
    }
  }

  /// 오류에 따라 잠깐 묻지 않을 때까지의 시각 (쉬지 않으면 null)
  /// 키 문제(401·403) 10분, 너무 잦은 요청(429) 1분, 하루 한도 초과 1시간.
  DateTime? _pauseFor(int status, {bool quotaCode = false}) {
    final now = _now();
    if (quotaCode) return now.add(const Duration(hours: 1));
    if (status == 401 || status == 403) return now.add(const Duration(minutes: 10));
    if (status == 429) return now.add(const Duration(minutes: 1));
    return null;
  }

  // ── 어림 (API를 못 쓸 때) ──

  /// 시간대별 차 어림식: 분 = a + b × 직선km.
  /// 12/03 서울 동네 48쌍(직선 1.2~14km)을 카카오 미래 운행 정보로 잰 값에 맞춘 것.
  /// 평균 오차 2.4~4.9분, '20분 안·30분 안·30분 넘음' 칸을 맞게 가른 비율 80~85%.
  static const Map<TimeBand, (double, double)> roadFit = {
    TimeBand.weekdayDay: (6.0, 2.2), // 수 13시
    TimeBand.weekdayRush: (4.5, 4.1), // 금 18시
    TimeBand.weekendDay: (5.2, 2.9), // 토 14시
    TimeBand.night: (5.7, 1.9), // 금 23시
  };

  /// 대중교통 어림식 (같은 48쌍, 평균 오차 3.8분, 칸 맞음 88%). 역까지 걷고 기다리는 시간 때문에 시작값이 크다.
  static const (double, double) transitFit = (13.6, 2.6);

  /// 서울 지하철·버스 기본요금 (카드, 12/03 카카오 응답 기준)
  static const int baseTransitFare = 1550;

  static int estimateRoadMinutes(double km, TimeBand band) {
    final (a, b) = roadFit[band]!;
    return (a + b * km).round();
  }

  static int estimateTransitMinutes(double km) => (transitFit.$1 + transitFit.$2 * km).round();

  /// 차 구간 어림. 차로 가는 길은 직선보다 35% 길게 본다.
  RoadTrip estimateRoad({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    required DateTime departAt,
  }) {
    final km = straightKm(startX, startY, endX, endY);
    final meters = (km * 1000 * 1.35).round();
    final minutes = estimateRoadMinutes(km, TimeBand.of(departAt));
    return RoadTrip(
      seconds: minutes * 60,
      meters: meters,
      dayTaxiFare: estimateDayTaxiFare(meters, minutes),
      tollFare: 0,
      departAt: departAt,
      estimated: true,
    );
  }

  /// 대중교통 구간 어림
  TransitTrip estimateTransit({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
  }) {
    final km = straightKm(startX, startY, endX, endY);
    return TransitTrip(
      seconds: estimateTransitMinutes(km) * 60,
      meters: (km * 1000 * 1.3).round(),
      fare: baseTransitFare,
      transfers: 0,
      type: '',
      estimated: true,
    );
  }

  /// 서울 택시 낮 요금 어림: 기본 4,800원(1.6km) + 131m마다 100원 + 막혀서 늦은 만큼 1분에 200원.
  /// (막힘 없는 속도는 1km에 2분으로 본다. 12/03 익선동→서울숲 카카오 14,400원을 어림식으로 약 13,200원)
  static int estimateDayTaxiFare(int meters, int minutes) {
    final distanceFare = 4800 + math.max(0, meters - 1600) / 131 * 100;
    final slowMinutes = math.max(0.0, minutes - meters / 1000 * 2);
    return ((distanceFare + slowMinutes * 200) / 100).round() * 100;
  }

  // ── 택시 심야 할증 ──

  /// 서울 택시 심야 할증 비율 (2022-12-01부터): 22~23시 20%, 23~02시 40%, 02~04시 20%
  static double nightSurchargeRate(DateTime time) {
    final hour = time.hour;
    if (hour == 23 || hour == 0 || hour == 1) return 0.4;
    if (hour == 22 || hour == 2 || hour == 3) return 0.2;
    return 0;
  }

  /// 낮 요금 [dayFare]에 [time]의 심야 할증을 넣은 요금 (100원 단위)
  static int taxiFareAt(int dayFare, DateTime time) {
    if (dayFare <= 0) return 0;
    return (dayFare * (1 + nightSurchargeRate(time)) / 100).round() * 100;
  }

  // ── 작은 도구 ──

  /// 두 점(경도 x, 위도 y) 사이 직선거리(km)
  static double straightKm(double x1, double y1, double x2, double y2) {
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(y2 - y1);
    final dLng = rad(x2 - x1);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(y1)) * math.cos(rad(y2)) * math.pow(math.sin(dLng / 2), 2);
    return 2 * 6371 * math.asin(math.sqrt(h));
  }

  /// 10분 단위로 내린 시각 (예: 18:07 → 18:00)
  static DateTime tenMinuteSlot(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 10);

  /// 카카오 departure_time 형식 (yyyyMMddHHmm, 한국 시각)
  static String kakaoTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}${two(t.hour)}${two(t.minute)}';
  }

  /// 좌표를 소수 5자리(약 1m)로 맞춘 이름
  static String _point(double x, double y) => '${x.toStringAsFixed(5)},${y.toStringAsFixed(5)}';
}

/// 서울 밖 도시철도는 카카오가 '1호선'처럼 도시 이름 없이 준다 → 타는 곳 좌표로 도시 이름을 붙인다
/// ('부산 1호선'). 그래야 노선 색이 서울 1호선 색이 되지 않고, 서버도 서울 실시간 정보에 묻지 않는다 (2026-12-09).
/// 부산·대구·대전·광주만 붙인다 (수도권 1호선이 다니는 수원 등은 그대로). 이미 도시 이름이 있으면 그대로.
String subwayLineWithCity(String kind, String line, double? x, double? y) {
  if (kind != 'SUBWAY' || x == null || y == null) return line;
  final bare = line.trim();
  if (!RegExp(r'^\d+호선$').hasMatch(bare)) return line;
  for (final (city, lat, lng) in _metroSubwayCities) {
    // 도심에서 25km 안 (부산 1호선 끝 다대포~노포도 도심에서 약 20km)
    if (TravelTimeService.straightKm(x, y, lng, lat) <= 25) return '$city $bare';
  }
  return line;
}

const List<(String, double, double)> _metroSubwayCities = [
  ('부산', 35.1579, 129.0594),
  ('대구', 35.8690, 128.5935),
  ('대전', 36.3504, 127.3845),
  ('광주', 35.1468, 126.9206),
];
