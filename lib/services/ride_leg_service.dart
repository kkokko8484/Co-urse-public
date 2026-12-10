import 'dart:math' as math;

import '../models/models.dart';
import '../models/transport.dart';
import '../utils/kst.dart';
import 'parking_service.dart';
import 'ride_legs.dart';
import 'travel_time_service.dart';

/// 코스의 탈것 구간 하나를 화면에 보여 줄 것 (2026-12-05 이동 수단, 시안 v17 '추천 결과 · 대중교통·택시·자차').
/// 잰 시간·요금은 저장하지 않는다 (카카오 약관, [TravelTimeService]). 화면을 열 때마다 메모리 기억에서 꺼내거나 다시 잰다.
class RideLegInfo {
  final TransportMode mode;

  /// 걸리는 분 (대중교통은 역까지 걷고 기다리는 시간 포함)
  final int minutes;

  /// 가는 거리(m)
  final int meters;

  /// API를 못 써서 직선거리로 어림했는지 (화면에 '약')
  final bool estimated;

  /// 대중교통 1인 요금 / 택시 한 대 요금(심야 할증 포함). 모르면 0
  final int fare;

  /// 대중교통 요금이 범위로 오면 큰 값
  final int? fareMax;

  /// 대중교통으로 타는 것들 (지하철·버스 차례대로)
  final List<TransitRide> rides;
  final int transfers;

  /// 같은 구간을 걸으면 몇 분인지 (직선 어림, 코스 엔진과 같은 식)
  final int walkMinutes;

  /// 택시: 대중교통으로 가면 몇 분인지 (어림. 대중교통 길찾기 무료 한도를 이 줄에 쓰지 않는다)
  final int transitMinutes;

  /// 카카오맵 대중교통 길찾기 링크 (잰 값에만)
  final String? kakaoMapUrl;

  /// 자차: 처음 세운 주차장 (1번 장소 둘레). 못 찾았으면 null
  final ParkingLot? carFrom;

  /// 자차: 앞 장소에서 처음 세운 주차장까지 걷는 분
  final int walkToCarMinutes;

  /// 자차: 도착해서 세울 주차장. 못 찾았으면 null
  final ParkingLot? carTo;

  /// 자차: 주차장을 찾아봤는지 (어림값만 쓰는 화면은 찾지 않는다)
  final bool parkingChecked;

  /// 대중교통으로 실제 지나가는 길 (경도, 위도). 앞 장소에서 시작해 다음 장소에서 끝난다.
  /// 잰 값에만 있고, 어림·택시·자차는 비어 있다 (지도는 그때 직선으로 잇는다)
  final List<(double, double)> path;

  /// 대중교통 타는 법: 앞 장소 → 첫 정류장 걷기, 타기·갈아타며 걷기, 마지막 정류장 → 다음 장소 걷기.
  /// 잰 값에만 있다 (2026-12-07)
  final List<TransitStep> steps;

  const RideLegInfo({
    required this.mode,
    required this.minutes,
    required this.meters,
    this.estimated = false,
    this.fare = 0,
    this.fareMax,
    this.rides = const [],
    this.transfers = 0,
    this.walkMinutes = 0,
    this.transitMinutes = 0,
    this.kakaoMapUrl,
    this.carFrom,
    this.walkToCarMinutes = 0,
    this.carTo,
    this.parkingChecked = false,
    this.path = const [],
    this.steps = const [],
  });

  /// '지하철' · '버스' · '대중교통' · '택시' · '차'
  String get kindLabel {
    switch (mode) {
      case TransportMode.taxi:
        return '택시';
      case TransportMode.car:
        return '차';
      case TransportMode.walk:
      case TransportMode.transit:
        if (rides.isEmpty) return '대중교통';
        if (rides.every((r) => r.isSubway)) return '지하철';
        if (rides.every((r) => !r.isSubway)) return '버스';
        return '대중교통';
    }
  }

  String get minutesLabel => estimated ? '약 $minutes분' : '$minutes분';

  /// 요금: 대중교통 '1,550원' · '1,500~2,500원', 택시 '약 6,800원'. 모르면 빈 글자
  String get fareLabel {
    if (mode == TransportMode.taxi) return fare > 0 ? '약 ${won(fare)}원' : '';
    if (mode != TransportMode.transit) return '';
    final max = fareMax;
    if (max != null && max > fare) return fare > 0 ? '${won(fare)}~${won(max)}원' : '~${won(max)}원';
    return fare > 0 ? '${won(fare)}원' : '';
  }

  /// 첫 줄. 대중교통 '지하철 13분' (노선 배지·요금은 화면이 뒤에 붙인다) · 택시 '택시 13분 · 약 6,800원' · 자차 '차로 28분 · 6.4km'
  String get headline {
    switch (mode) {
      case TransportMode.taxi:
        return fareLabel.isEmpty ? '택시 $minutesLabel' : '택시 $minutesLabel · $fareLabel';
      case TransportMode.car:
        return '차로 $minutesLabel · ${(meters / 1000).toStringAsFixed(1)}km';
      case TransportMode.walk:
      case TransportMode.transit:
        return '$kindLabel $minutesLabel';
    }
  }

  /// 둘째 줄 (왜 탈것으로 잇는지).
  /// 대중교통 '홍대입구 → 합정 1정거장 · 걸으면 25분이라 지하철로 이어요', 택시 '걸으면 50분, 대중교통도 약 35분이라 택시로 이어요'.
  /// 자차는 [toCarLine]·[parkLine]을 쓴다 (빈 글자)
  String get reason {
    switch (mode) {
      case TransportMode.taxi:
        return '걸으면 $walkMinutes분, 대중교통도 약 $transitMinutes분이라 택시로 이어요';
      case TransportMode.car:
        return '';
      case TransportMode.walk:
      case TransportMode.transit:
        final parts = <String>[];
        if (rides.isNotEmpty && rides.first.from.isNotEmpty && rides.last.to.isNotEmpty) {
          final stops = rides.fold<int>(0, (n, r) => n + r.stops);
          parts.add('${rides.first.from} → ${rides.last.to}${stops > 0 ? ' $stops정거장' : ''}');
        }
        if (transfers > 0) parts.add('갈아타기 $transfers번');
        parts.add('걸으면 $walkMinutes분이라 $kindLabel${ro(kindLabel)} 이어요');
        return parts.join(' · ');
    }
  }

  /// 만나는 곳 → 다른 동네 가게(1번) 구간의 둘째 줄 (2026-12-09 시안 '③ 어디서 만나요'·'④ 추천 코스').
  /// 걸어서는 못 가는 거리라 '걸으면 N분' 없이: 대중교통 '배화여중고 → 대림(구로구청) · 갈아타기 2번',
  /// 택시 '대중교통으로는 약 50분이에요'. 자차는 [parkLine]을 쓴다. 모르면 빈 글자
  String get startReason {
    switch (mode) {
      case TransportMode.taxi:
        return transitMinutes > 0 ? '대중교통으로는 약 $transitMinutes분이에요' : '';
      case TransportMode.car:
        return '';
      case TransportMode.walk:
      case TransportMode.transit:
        final parts = <String>[];
        if (rides.isNotEmpty && rides.first.from.isNotEmpty && rides.last.to.isNotEmpty) {
          parts.add('${rides.first.from} → ${rides.last.to}');
        }
        if (transfers > 0) parts.add('갈아타기 $transfers번');
        return parts.join(' · ');
    }
  }

  /// 자차: '주차한 곳까지 도보 6분' (처음 세운 주차장을 알 때만)
  String? get toCarLine =>
      mode == TransportMode.car && carFrom != null ? '주차한 곳까지 도보 $walkToCarMinutes분' : null;

  /// 자차: '서울숲 공영주차장에 주차 · 3번까지 도보 2분' (찾아봤는데 없으면 가서 찾아야 한다고, 안 찾아봤으면 세우고 걷는다고만)
  String parkLine(int toNumber) {
    final lot = carTo;
    if (lot != null) return '${lot.name}에 주차 · $toNumber번까지 도보 ${lot.walkMinutes}분';
    return parkingChecked ? '$toNumber번 근처 주차장은 가서 찾아야 해요' : '$toNumber번 근처 주차장에 세우고 걸어요';
  }

  /// 1,550 → '1,550'
  static String won(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  /// 받침이 없거나 ㄹ받침이면 '로', 아니면 '으로' (지하철로 · 버스로 · 대중교통으로)
  static String ro(String word) {
    if (word.isEmpty) return '로';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '로';
    final last = (code - 0xAC00) % 28;
    return last == 0 || last == 8 ? '로' : '으로';
  }
}

/// 탈것 구간 재기: 대중교통·택시는 [TravelTimeService], 자차는 주차장([ParkingService])까지 함께.
/// API를 못 쓰면 어림값([estimate]). 같은 구간은 두 서비스가 메모리에 1시간 기억해서 다시 묻지 않는다.
class RideLegService {
  RideLegService({TravelTimeService? travel, ParkingService? parking})
      : _travel = travel ?? TravelTimeService(),
        _parking = parking ?? ParkingService();

  final TravelTimeService _travel;
  final ParkingService _parking;

  /// 코스 장소의 (경도, 위도). 좌표가 없으면 null
  static (double, double)? coordOf(CourseStop stop) => stop.hasCoordinate ? (stop.x!, stop.y!) : null;

  /// 장소 사이 구간마다(i → i+1) 탈것 구간인지 ([RideLegs.isRide]: 이동 방법이 탈것이고 걸어서 [walkLimit]분이 넘으면)
  /// [startRide]: 만나는 곳 → 1번을 이미 탈것으로 가면 장소 사이는 모두 걷는다 ([RideLegs.startIsRide], 탈것은 한 코스에 한 번)
  static List<bool> ridesOf(List<CourseStop> stops, TransportMode mode, int walkLimit, {bool startRide = false}) => [
        for (var i = 0; i + 1 < stops.length; i++)
          !startRide && RideLegs.isRide(mode, walkLimit, coordOf(stops[i]), coordOf(stops[i + 1])),
      ];

  /// i번 장소에서 떠나는 시각: 약속 날짜 + 그 칸이 끝나는 시각 ("18:00 ~ 19:30" → 19:30). 모르면 그날 낮 12시
  static DateTime departAt(DateTime? date, String timeRange) {
    final day = date ?? Kst.now();
    final end = RideLegs.parseRange(timeRange)?.$2;
    return end == null
        ? DateTime(day.year, day.month, day.day, 12)
        : DateTime(day.year, day.month, day.day).add(Duration(minutes: end));
  }

  /// API 없이 바로 쓰는 어림값 (화면에 먼저 보여 주고 [measure]로 바꾼다)
  RideLegInfo estimate({
    required TransportMode mode,
    required (double, double) from,
    required (double, double) to,
    required DateTime departAt,
  }) {
    final km = TravelTimeService.straightKm(from.$1, from.$2, to.$1, to.$2);
    final walk = TransportRules.walkMinutesFor(km * 1000);
    if (mode == TransportMode.transit || mode == TransportMode.walk) {
      final trip = _travel.estimateTransit(startX: from.$1, startY: from.$2, endX: to.$1, endY: to.$2);
      return RideLegInfo(
        mode: TransportMode.transit,
        minutes: trip.minutes,
        meters: trip.meters,
        estimated: true,
        fare: trip.fare,
        walkMinutes: walk,
      );
    }
    final road = _travel.estimateRoad(startX: from.$1, startY: from.$2, endX: to.$1, endY: to.$2, departAt: departAt);
    return RideLegInfo(
      mode: mode,
      minutes: road.minutes,
      meters: road.meters,
      estimated: true,
      fare: mode == TransportMode.taxi ? road.taxiFare : 0,
      walkMinutes: walk,
      transitMinutes: TravelTimeService.estimateTransitMinutes(km),
    );
  }

  /// 잰 값. 못 재면 어림값.
  /// 자차는 [carNear](1번 장소) 둘레 주차장에 세워 둔 차로 떠나서 [to] 둘레 주차장에 세운다 (못 찾으면 장소에서 장소로).
  Future<RideLegInfo> measure({
    required TransportMode mode,
    required (double, double) from,
    required (double, double) to,
    required DateTime departAt,
    (double, double)? carNear,
  }) async {
    final base = estimate(mode: mode, from: from, to: to, departAt: departAt);
    switch (mode) {
      case TransportMode.walk:
      case TransportMode.transit:
        final trip = await _travel.transit(startX: from.$1, startY: from.$2, endX: to.$1, endY: to.$2);
        if (trip == null) return base;
        return RideLegInfo(
          mode: TransportMode.transit,
          minutes: trip.minutes,
          meters: trip.meters,
          fare: trip.fare,
          fareMax: trip.fareMax,
          rides: trip.rides,
          transfers: trip.transfers,
          walkMinutes: base.walkMinutes,
          kakaoMapUrl: trip.kakaoMapUrl,
          // 카카오 길은 첫 정류장·역에서 시작하므로 장소에서 걸어가는 짧은 앞뒤를 붙인다
          path: trip.path.isEmpty ? const [] : [from, ...trip.path, to],
          steps: withEndWalks(trip, from, to),
        );
      case TransportMode.taxi:
        final trip = await _travel.road(startX: from.$1, startY: from.$2, endX: to.$1, endY: to.$2, departAt: departAt);
        if (trip == null) return base;
        return RideLegInfo(
          mode: mode,
          minutes: trip.minutes,
          meters: trip.meters,
          fare: trip.taxiFare,
          walkMinutes: base.walkMinutes,
          transitMinutes: base.transitMinutes,
        );
      case TransportMode.car:
        final lots = await Future.wait([
          carNear == null ? Future<ParkingLot?>.value(null) : _parking.nearest(carNear.$1, carNear.$2),
          _parking.nearest(to.$1, to.$2),
        ]);
        final carFrom = lots[0];
        final carTo = lots[1];
        final start = carFrom == null ? from : (carFrom.x, carFrom.y);
        final end = carTo == null ? to : (carTo.x, carTo.y);
        final walkToCar = carFrom == null
            ? 0
            : math.max(1, TransportRules.walkMinutesFor(RideLegs.metersBetween(from, start)));
        final leaveAt = departAt.add(Duration(minutes: walkToCar));
        final road = await _travel.road(startX: start.$1, startY: start.$2, endX: end.$1, endY: end.$2, departAt: leaveAt) ??
            _travel.estimateRoad(startX: start.$1, startY: start.$2, endX: end.$1, endY: end.$2, departAt: leaveAt);
        return RideLegInfo(
          mode: mode,
          minutes: road.minutes,
          meters: road.meters,
          estimated: road.estimated,
          walkMinutes: base.walkMinutes,
          carFrom: carFrom,
          walkToCarMinutes: walkToCar,
          carTo: carTo,
          parkingChecked: true,
        );
    }
  }

  /// 카카오 단계 앞뒤에 장소 ↔ 첫·마지막 정류장 걷기를 붙인다 (카카오 길은 첫 정류장에서 시작해 마지막 정류장·역에서 끝난다).
  /// 거리는 직선 × 1.3, 분은 코스 엔진과 같은 걷기 속도. 30m 안이면 붙이지 않는다.
  /// [toName]: 마지막 걷기의 도착 이름 (보통 다음 장소, 비우면 '도착지')
  static List<TransitStep> withEndWalks(TransitTrip trip, (double, double) from, (double, double) to, {String toName = ''}) {
    if (trip.steps.isEmpty || trip.path.isEmpty) return trip.steps;
    TransitStep? walk((double, double) a, (double, double) b, String name) {
      final straight = RideLegs.metersBetween(a, b);
      if (straight < 30) return null;
      final meters = (straight * 1.3).round();
      return TransitStep(
        seconds: TransportRules.walkMinutesFor(straight) * 60,
        meters: meters,
        walkTo: name,
        estimated: true,
      );
    }

    final firstRide = trip.steps.firstWhere((s) => s.ride != null, orElse: () => trip.steps.first).ride;
    final firstName = firstRide == null ? '' : '${firstRide.from} ${firstRide.isSubway ? '역' : '정류장'}';
    final before = trip.steps.first.isWalk ? null : walk(from, trip.path.first, firstName);
    final after = walk(trip.path.last, to, toName);
    return [
      if (before != null) before,
      ...trip.steps,
      if (after != null) after,
    ];
  }

  /// 자차: 1번 장소 둘레에서 처음 세울 주차장 (일정 상세 맨 위 줄 · 결과 화면 만나는 곳 줄)
  Future<ParkingLot?> startParking((double, double) firstStop) => _parking.nearest(firstStop.$1, firstStop.$2);
}
