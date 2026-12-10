import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/seoul_areas.dart';
import '../models/transport.dart';
import 'travel_time_service.dart';

/// 만나는 곳에서 갈 수 있는 동네 하나
class AreaReach {
  final TownArea area;

  /// 걸리는 분. 걸어서 가까운 동네는 걷는 분, 아니면 고른 탈것으로 가는 분.
  final int minutes;

  /// 걸어서 가까워 늘 들어가는 동네 (탈것 규칙: 걸어서 15분 안이면 걷는다)
  final bool walkable;

  /// API를 못 써서 직선거리로 어림한 값
  final bool estimated;

  /// 만나는 곳에서 동네 가운데까지 직선거리(km)
  final double km;

  const AreaReach({
    required this.area,
    required this.minutes,
    required this.km,
    this.walkable = false,
    this.estimated = false,
  });
}

/// '어디까지 갈까요?' 계산 결과
class ReachResult {
  final TransportMode mode;

  /// 기준 시각 (약속 시간)
  final DateTime at;

  /// 걸어서 가까운 동네와 탈것으로 30분 안 동네, 가까운 순
  final List<AreaReach> areas;

  const ReachResult({required this.mode, required this.at, required this.areas});

  TimeBand get band => TimeBand.of(at);

  /// 걸어서 가까워 늘 들어가는 동네
  List<AreaReach> get walkable => areas.where((a) => a.walkable).toList();

  /// 탈것으로 [range] 안에 가는 동네 (걸어서 가까운 동네는 빼고)
  List<AreaReach> riding(ReachRange range) =>
      areas.where((a) => !a.walkable && a.minutes <= range.minutes).toList();

  /// 30분 안이지만 20분은 넘는 동네 ('30분 안' 카드의 '여기에 …')
  List<AreaReach> get onlyWithin30 =>
      areas.where((a) => !a.walkable && a.minutes > ReachRange.within20.minutes && a.minutes <= ReachRange.within30.minutes).toList();

  /// 어림값이 섞였는지 (화면에 '약'을 붙이거나 다시 재기)
  bool get anyEstimated => areas.any((a) => a.estimated);

  /// '어디까지' 제목 옆 칩: 토 낮 12시 기준
  String get basisLabel => '${ReachLabels.when(at)} 기준';

  /// '20분 안' 카드 목록: 서촌 · 혜화 · 이태원 · 한남동 · 홍대 등 12곳
  String nearLabel({int maxNames = 5}) {
    final list = riding(ReachRange.within20);
    return list.isEmpty ? '걸어서 가까운 곳만 있어요' : ReachLabels.names(list, maxNames: maxNames);
  }

  /// '30분 안' 카드 목록: 여기에 서울숲 · 성수 · 여의도 · 연남동
  String farLabel({int maxNames = 5}) {
    final list = onlyWithin30;
    return list.isEmpty ? '20분 안과 같아요' : '여기에 ${ReachLabels.names(list, maxNames: maxNames)}';
  }
}

/// '어디까지' 화면 문구
class ReachLabels {
  ReachLabels._();

  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  /// 만나는 곳에서 이만큼(km) 안의 동네는 '만나는 곳 그 동네'라서 '걸어서 가까운 …'에 넣지 않는다
  static const double hereKm = 0.5;

  /// 받침이 있는지 (한글이 아니면 없다고 본다)
  static bool _hasFinal(String word) {
    if (word.isEmpty) return false;
    final c = word.runes.last;
    if (c < 0xAC00 || c > 0xD7A3) return false;
    return (c - 0xAC00) % 28 != 0;
  }

  /// 은/는
  static String topic(String word) => _hasFinal(word) ? '은' : '는';

  /// 이/가
  static String subject(String word) => _hasFinal(word) ? '이' : '가';

  /// 대표 동네(탐색 칩 순서)를 먼저, 나머지는 가까운 순으로 [max]곳까지 '·'로 잇는다
  static String shortNames(Iterable<AreaReach> list, {int max = 2}) {
    int rank(AreaReach a) {
      final i = featuredAreaNames.indexOf(a.area.name);
      return i < 0 ? featuredAreaNames.length : i;
    }

    final sorted = [...list]..sort((a, b) {
        final byRank = rank(a).compareTo(rank(b));
        return byRank != 0 ? byRank : a.minutes.compareTo(b.minutes);
      });
    return sorted.take(max).map((a) => a.area.name).join('·');
  }

  /// '어디까지' 카드 아래 안내 (12/03 이동 시안 문구).
  /// - 대중교통: 지하철·버스로 잰 시간이에요. 지하철은 시간대가 바뀌어도 거의 같아요. 걸어서 가까운 연남동은 늘 들어가요.
  /// - 차(택시·자차): 약속 시간에 맞춰 차로 가는 시간을 재요. 걸어서 가까운 인사동은 늘 들어가요.
  /// - 차 + 평일 출퇴근 시간: 금요일 저녁은 퇴근길이라 오래 걸려요. 토요일 낮엔 30분 안이던 서울숲·성수·홍대가 빠졌어요.
  ///   ([weekendNoon]: 같은 곳에서 토 낮 12시 기준으로 어림한 결과. 빠진 동네가 없으면 첫 문장 + 걸어서 가까운 곳)
  static String caption(ReachResult result, {required TransportMode mode, ReachResult? weekendNoon}) {
    final near = shortNames(result.walkable.where((a) => a.km > hereKm));
    final always = near.isEmpty ? '' : ' 걸어서 가까운 $near${topic(near)} 늘 들어가요.';
    if (!mode.onRoad) return '지하철·버스로 잰 시간이에요. 지하철은 시간대가 바뀌어도 거의 같아요.$always';

    if (result.band == TimeBand.weekdayRush) {
      final at = result.at;
      final morning = at.hour < 12;
      final rush = '${_weekdays[at.weekday - 1]}요일 ${morning ? '아침' : '저녁'}은 '
          '${morning ? '출근길' : '퇴근길'}이라 오래 걸려요.';
      final now = {for (final a in result.areas) a.area.name};
      final dropped = weekendNoon?.riding(ReachRange.within30).where((a) => !now.contains(a.area.name)) ?? const [];
      final names = shortNames(dropped, max: 3);
      if (names.isNotEmpty) return '$rush 토요일 낮엔 30분 안이던 $names${subject(names)} 빠졌어요.';
      return '$rush$always';
    }
    return '약속 시간에 맞춰 차로 가는 시간을 재요.$always';
  }

  /// [at]이 든 주의 토요일 낮 12시 (퇴근길 안내에서 비교할 때)
  static DateTime weekendNoonOf(DateTime at) {
    final saturday = at.add(Duration(days: (DateTime.saturday - at.weekday) % 7));
    return DateTime(saturday.year, saturday.month, saturday.day, 12);
  }

  /// 요일과 때: 토 낮 12시 · 금 저녁 6시 · 토 오후 2시 30분.
  /// 0시는 전날 밤 12시로 쓴다 (토 0시 → 금 밤 12시).
  static String when(DateTime t) {
    final hour = t.hour;
    final day = hour == 0 ? t.subtract(const Duration(hours: 1)) : t;
    final (part, shown) = switch (hour) {
      0 => ('밤', 12),
      < 6 => ('새벽', hour),
      < 12 => ('오전', hour),
      12 => ('낮', 12),
      < 18 => ('오후', hour - 12),
      < 21 => ('저녁', hour - 12),
      _ => ('밤', hour - 12),
    };
    final minute = t.minute == 0 ? '' : ' ${t.minute}분';
    return '${_weekdays[day.weekday - 1]} $part $shown시$minute';
  }

  /// 동네 이름 목록. 대표 동네(탐색 칩 순서)를 먼저, 나머지는 가까운 순.
  /// [maxNames]보다 많으면 '… 등 N곳'.
  static String names(List<AreaReach> list, {int maxNames = 5}) {
    int rank(AreaReach a) {
      final i = featuredAreaNames.indexOf(a.area.name);
      return i < 0 ? featuredAreaNames.length : i;
    }

    final sorted = [...list]..sort((a, b) {
        final byRank = rank(a).compareTo(rank(b));
        return byRank != 0 ? byRank : a.minutes.compareTo(b.minutes);
      });
    final shown = sorted.take(maxNames).map((a) => a.area.name).join(' · ');
    return list.length > maxNames ? '$shown 등 ${list.length}곳' : shown;
  }
}

/// '어디까지 갈까요?' — 만나는 곳에서 탈것으로 20분·30분 안에 가는 서울 동네(탐색 동네 70곳).
///
/// - 요청할 때마다 약속 시각 기준으로 잰다 (차·택시: 카카오 미래 운행 정보, 대중교통: 카카오 대중교통).
///   잰 값은 저장하지 않는다 ([TravelTimeService] 설명).
/// - 걸어서 15분 안(걷는 거리가 먼 곳 피하기면 10분)인 동네는 탈것 없이 늘 들어간다.
/// - 차는 직선 14km, 대중교통은 직선 10km보다 먼 동네는 재지 않는다 (12/03 실측 48쌍에서 30분 안에 든 적 없음).
/// - 어림으로 20분·30분을 가르기 어려운 동네(어림값이 경계에 가까운 곳)부터 차는 [maxLive]곳,
///   대중교통은 [maxLiveTransit]곳까지만 API로 잰다. 나머지와 실패한 곳·[deadline]을 넘긴 곳은 어림값을 쓴다.
///   (어림 오차는 평균 3~5분이라 11분처럼 확실한 곳은 재도 칸이 안 바뀐다. 앱 키 하나를 모든 사용자가 같이 쓴다)
class ReachService {
  ReachService({
    TravelTimeService? travel,
    List<TownArea>? areas,
    this.maxLive = 40,
    this.maxLiveTransit = 15,
    this.concurrency = 6,
    this.deadline = const Duration(seconds: 8),
  })  : _travel = travel ?? TravelTimeService(),
        _areas = areas,
        _remember = travel == null && areas == null;

  static const double roadCutoffKm = 14;
  static const double transitCutoffKm = 10;

  /// 앱이 켜져 있는 동안 잰 결과를 기억할지. 만나는 곳 화면에서 잰 것을 코스 엔진이 다시 재지 않게 한다.
  /// (실제 서비스만. 테스트용 가짜 서비스를 넣으면 기억하지 않는다)
  final bool _remember;

  /// 기억 (기준 이름 → (잰 때, 결과)). 저장하지 않고 메모리에만 둔다 ([TravelTimeService] 설명).
  static final Map<String, (DateTime, ReachResult)> _kept = {};
  static final Map<String, Future<ReachResult>> _measuringNow = {};

  /// 다 잰 결과는 1시간, 어림이 섞인 결과(API 실패·마감)는 10분 기억한다
  static const Duration _keepPartial = Duration(minutes: 10);

  /// 같은 결과를 쓰는 기준: 만나는 곳(약 10m) · 차/대중교통(택시와 자차는 같다) · 약속 시각(10분 칸) · 걷는 거리 피하기
  static String keyFor({
    required double x,
    required double y,
    required TransportMode mode,
    required DateTime at,
    bool avoidLongWalk = false,
  }) =>
      '${x.toStringAsFixed(4)},${y.toStringAsFixed(4)}|${mode.onRoad ? 'road' : 'transit'}|'
      '${TravelTimeService.kakaoTime(TravelTimeService.tenMinuteSlot(at))}|$avoidLongWalk';

  /// 테스트용: 기억을 지운다
  @visibleForTesting
  static void forgetAll() {
    _kept.clear();
    _measuringNow.clear();
  }

  final TravelTimeService _travel;
  /// 테스트가 넣은 동네 목록 (null이면 만나는 곳에 따라 [_poolFor])
  final List<TownArea>? _areas;

  /// 잴 동네: 만나는 곳이 서울이면 서울 70곳만(전국으로 넓히기 전과 같은 결과), 서울 밖이면 전국 목록.
  /// (2026-12-09 전국: 서울 코스가 경기 동네로 바뀌지 않게 서울은 그대로 둔다)
  List<TownArea> _poolFor(double x, double y) =>
      _areas ?? (provinceNear(y, x) == Province.seoul ? seoulAreas : allAreas);

  /// 차(택시·자차)로 한 번에 API로 잴 최대 동네 수. 미래 운행 정보 무료 하루 5,000건 → 약 125번.
  final int maxLive;

  /// 대중교통으로 한 번에 잴 최대 동네 수. 대중교통 길찾기 무료 하루 1,000건 → 약 66번.
  final int maxLiveTransit;

  /// 동시에 보내는 요청 수
  final int concurrency;

  /// 전체를 기다리는 최대 시간. 넘으면 남은 동네는 어림값.
  final Duration deadline;

  /// API 없이 어림값으로만 바로 계산한다. 화면에 먼저 보여 주고 [reach]로 바꾸는 데 쓴다.
  ReachResult estimate({
    required double x,
    required double y,
    required TransportMode mode,
    required DateTime at,
    bool avoidLongWalk = false,
  }) {
    final (walkable, toMeasure) = _split(x, y, mode, avoidLongWalk);
    return _result(mode, at, [
      ...walkable,
      for (final (area, km) in toMeasure) _estimate(area, km, mode, at),
    ]);
  }

  /// 약속 시각 [at]에 만나는 곳(경도 [x], 위도 [y])에서 [mode]로 30분 안에 가는 동네.
  /// 같은 기준([keyFor])으로 얼마 전에 쟀으면 다시 재지 않는다 (택시·자차는 같은 결과를 쓴다).
  Future<ReachResult> reach({
    required double x,
    required double y,
    required TransportMode mode,
    required DateTime at,
    bool avoidLongWalk = false,
  }) async {
    if (!_remember || !mode.usesRide) {
      return _reachNow(x: x, y: y, mode: mode, at: at, avoidLongWalk: avoidLongWalk);
    }
    final key = keyFor(x: x, y: y, mode: mode, at: at, avoidLongWalk: avoidLongWalk);
    ReachResult asMode(ReachResult r) => ReachResult(mode: mode, at: at, areas: r.areas);

    final kept = _kept[key];
    if (kept != null) {
      final age = DateTime.now().difference(kept.$1);
      final keepFor = kept.$2.anyEstimated ? _keepPartial : TravelTimeService.rememberFor;
      if (age < keepFor) return asMode(kept.$2);
    }
    final running = _measuringNow[key];
    if (running != null) return asMode(await running);

    final future = _reachNow(x: x, y: y, mode: mode, at: at, avoidLongWalk: avoidLongWalk);
    _measuringNow[key] = future;
    try {
      final result = await future;
      if (_kept.length > 50) _kept.clear();
      _kept[key] = (DateTime.now(), result);
      return result;
    } finally {
      _measuringNow.remove(key);
    }
  }

  Future<ReachResult> _reachNow({
    required double x,
    required double y,
    required TransportMode mode,
    required DateTime at,
    required bool avoidLongWalk,
  }) async {
    final (walkable, toMeasure) = _split(x, y, mode, avoidLongWalk);
    // 어림값이 20분·30분 경계에 가까운 동네부터 (같으면 가까운 순)
    final candidates = [
      for (final (area, km) in toMeasure) (area: area, km: km, guess: _estimate(area, km, mode, at)),
    ]..sort((a, b) {
        final byGap = boundaryGap(a.guess.minutes).compareTo(boundaryGap(b.guess.minutes));
        return byGap != 0 ? byGap : a.km.compareTo(b.km);
      });
    final cap = mode.onRoad ? maxLive : maxLiveTransit;
    final live = candidates.take(cap).toList();

    final stopAt = DateTime.now().add(deadline);
    final measured = await _pool(live, (c) async {
      final left = stopAt.difference(DateTime.now());
      if (left <= Duration.zero) return c.guess;
      return _measure(x, y, c.area, c.km, mode, at, c.guess).timeout(left, onTimeout: () => c.guess);
    });

    return _result(mode, at, [
      ...walkable,
      ...measured,
      for (final c in candidates.skip(cap)) c.guess,
    ]);
  }

  /// [minutes]가 '20분 안'·'30분 안' 경계에서 떨어진 분 (작을수록 어림으로 가르기 어렵다)
  static int boundaryGap(int minutes) =>
      ReachRange.values.map((r) => (minutes - r.minutes).abs()).reduce(math.min);

  /// 걸어서 가까운 동네와 탈것으로 잴 동네(가까운 순)로 나눈다
  (List<AreaReach>, List<(TownArea, double)>) _split(double x, double y, TransportMode mode, bool avoidLongWalk) {
    final walkLimit = TransportRules.walkLimit(avoidLongWalk: avoidLongWalk);
    final cutoff = mode.onRoad ? roadCutoffKm : transitCutoffKm;
    final walkable = <AreaReach>[];
    final toMeasure = <(TownArea, double)>[];
    for (final area in _poolFor(x, y)) {
      final km = TravelTimeService.straightKm(x, y, area.lng, area.lat);
      final walk = TransportRules.walkMinutesFor(km * 1000);
      if (walk <= walkLimit) {
        walkable.add(AreaReach(area: area, minutes: walk, km: km, walkable: true));
      } else if (mode.usesRide && km <= cutoff) {
        toMeasure.add((area, km));
      }
    }
    toMeasure.sort((a, b) => a.$2.compareTo(b.$2));
    return (walkable, toMeasure);
  }

  /// API로 잰다. 못 받으면 [guess](어림값).
  Future<AreaReach> _measure(
    double x,
    double y,
    TownArea area,
    double km,
    TransportMode mode,
    DateTime at,
    AreaReach guess,
  ) async {
    final minutes = mode.onRoad
        ? (await _travel.road(startX: x, startY: y, endX: area.lng, endY: area.lat, departAt: at))?.minutes
        : (await _travel.transit(startX: x, startY: y, endX: area.lng, endY: area.lat))?.minutes;
    if (minutes == null) return guess;
    return AreaReach(area: area, minutes: minutes, km: km);
  }

  AreaReach _estimate(TownArea area, double km, TransportMode mode, DateTime at) => AreaReach(
        area: area,
        minutes: mode.onRoad
            ? TravelTimeService.estimateRoadMinutes(km, TimeBand.of(at))
            : TravelTimeService.estimateTransitMinutes(km),
        km: km,
        estimated: true,
      );

  /// 30분 넘는 동네를 빼고 가까운 순으로
  ReachResult _result(TransportMode mode, DateTime at, List<AreaReach> all) {
    final kept = all.where((a) => a.walkable || a.minutes <= ReachRange.within30.minutes).toList()
      ..sort((a, b) => a.minutes != b.minutes ? a.minutes.compareTo(b.minutes) : a.km.compareTo(b.km));
    return ReachResult(mode: mode, at: at, areas: kept);
  }

  /// [items]를 [concurrency]개씩 동시에 처리한다 (순서는 그대로)
  Future<List<R>> _pool<T, R>(List<T> items, Future<R> Function(T) work) async {
    final results = List<R?>.filled(items.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < items.length) {
        final i = next++;
        results[i] = await work(items[i]);
      }
    }

    await Future.wait([for (var k = 0; k < math.min(concurrency, items.length); k++) worker()]);
    return [for (final r in results) r as R];
  }
}
