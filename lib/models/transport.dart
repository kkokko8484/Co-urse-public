/// 이동 방법과 '어디까지' — 2026-12-03 이동 시안(만나는 곳 화면)에서 정한 것.
///
/// - 이동 방법은 만나는 곳 화면에서 하나만 고른다. 혼자·모임 모두 같은 자리에서 묻는다.
/// - 걷기만: 지금처럼 '장소 사이 걷는 시간'(10·15·20분)만 묻는다.
/// - 탈것(대중교통·택시·자차): '어디까지 갈까요?' — 만나는 곳에서 20분 / 30분 안. 갈 수 있는 동네 이름과 함께 보여 준다.
/// - 동네 목록과 탈것 구간 시간은 약속 요일·시각 기준으로 잰다.
///   (12/03 실측: 홍대입구역→성수역 차로 금 낮 12시 36분, 금 저녁 6시 59분, 토 오후 2시 46분, 금 밤 11시 25분)
///
/// 자세한 내용은 docs/specs/transport_modes.md.
library;

import 'dart:math' as math;

/// 이동 방법
enum TransportMode {
  walk('걷기만'),
  transit('대중교통'),
  taxi('택시'),
  car('자차');

  const TransportMode(this.label);

  /// 화면에 쓰는 이름
  final String label;

  /// 탈것을 쓰는지. 걷기만이 아니면 '어디까지'를 묻는다.
  bool get usesRide => this != TransportMode.walk;

  /// 차도로 다니는지(택시·자차). 이때는 약속 시각에 따라 걸리는 시간이 크게 달라진다.
  bool get onRoad => this == TransportMode.taxi || this == TransportMode.car;

  /// 저장해 둔 이름으로 찾는다. 모르는 이름이면 걷기만.
  static TransportMode fromName(String? name) =>
      TransportMode.values.firstWhere((m) => m.name == name, orElse: () => TransportMode.walk);
}

/// '어디까지 갈까요?' — 만나는 곳에서 탈것으로 몇 분 안까지 갈지
enum ReachRange {
  within20(20),
  within30(30);

  const ReachRange(this.minutes);

  final int minutes;

  /// 화면에 쓰는 이름 (예: 20분 안)
  String get label => '$minutes분 안';

  /// 저장해 둔 분으로 찾는다. 20분보다 길면 30분 안, 아니면 20분 안.
  static ReachRange fromMinutes(int? minutes) =>
      minutes != null && minutes > 20 ? within30 : within20;
}

/// 차가 막히는 정도로 나눈 시간대. 탈것 시간을 API로 못 잴 때 이 칸별 어림식을 쓴다.
enum TimeBand {
  weekdayDay('평일 낮'),
  weekdayRush('평일 출퇴근 시간'),
  weekendDay('주말 낮'),
  night('밤');

  const TimeBand(this.label);

  final String label;

  /// [t]가 드는 시간대. 기기 시각(한국)을 그대로 쓴다.
  /// - 밤: 22시~새벽 6시 (요일 상관없음)
  /// - 평일 출퇴근: 월~금 7~10시, 17~20시
  /// - 주말 낮: 토·일 6~22시
  /// - 나머지는 평일 낮
  /// 공휴일은 아직 평일로 본다.
  static TimeBand of(DateTime t) {
    final hour = t.hour;
    if (hour >= 22 || hour < 6) return night;
    final weekend = t.weekday == DateTime.saturday || t.weekday == DateTime.sunday;
    if (weekend) return weekendDay;
    if ((hour >= 7 && hour < 10) || (hour >= 17 && hour < 20)) return weekdayRush;
    return weekdayDay;
  }
}

/// 약속 정보에 쓰는 이동 한 줄
class TransportLabels {
  TransportLabels._();

  /// 걷기만: '걸어서 20분 이내', 탈것: '자차 · 만나는 곳에서 20분 안' (모임 만들기 시안의 요약 줄)
  static String summary(TransportMode mode, {required int walkMinutes, required ReachRange reach}) =>
      mode.usesRide ? '${mode.label} · 만나는 곳에서 ${reach.label}' : '걸어서 $walkMinutes분 이내';
}

/// 사용자에게 고르게 하지 않고 정해 두는 이동 규칙 (12/03 이동 시안 ①줄 메모)
class TransportRules {
  TransportRules._();

  /// 다음 장소가 걸어서 이 분 안이면 탈것 대신 걷는다
  static const int walkUnderMinutes = 15;

  /// '걷는 거리가 먼 곳' 피하기를 골랐을 때
  static const int walkUnderMinutesAvoidingLongWalk = 10;

  /// 코스 하나에서 탈것으로 멀리 옮기는 횟수
  static const int maxRidesPerCourse = 1;

  /// 먼 곳은 근처 후보보다 점수가 이 비율만큼 높을 때만 고른다 (확실히 나을 때만). 엔진에 붙일 때 다시 맞출 값.
  static const double farMustBeatNearBy = 0.15;

  /// 걷기로 이을 최대 분
  static int walkLimit({bool avoidLongWalk = false}) =>
      avoidLongWalk ? walkUnderMinutesAvoidingLongWalk : walkUnderMinutes;

  /// 걸어서 [walkMinutes]분인 구간을 탈것 없이 걸을지
  static bool shouldWalk(int walkMinutes, {bool avoidLongWalk = false}) =>
      walkMinutes <= walkLimit(avoidLongWalk: avoidLongWalk);

  /// 먼 곳 후보([farScore])가 근처 후보([nearScore])보다 확실히 나은지. 점수는 클수록 좋은 값.
  static bool farIsWorthIt(double farScore, double nearScore) =>
      farScore > nearScore && farScore - nearScore >= nearScore.abs() * farMustBeatNearBy;

  /// 다른 동네에서 고른 가게(1번)가 만나는 곳에서 걸어서 이 분을 넘으면 그 가게까지는 탈것으로 간다 (2026-12-09).
  /// 걷기만의 가장 긴 걷는 시간과 같다. 이때 만나는 곳 화면은 '걷기만'을 막는다.
  static const int walkToStartMaxMinutes = 20;

  /// 두 좌표(경도, 위도) 사이 직선거리(m)
  static double straightMeters(double x1, double y1, double x2, double y2) {
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(y2 - y1);
    final dLng = rad(x2 - x1);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(y1)) * math.cos(rad(y2)) * math.pow(math.sin(dLng / 2), 2);
    return 2 * 6371000 * math.asin(math.sqrt(h));
  }

  /// 직선거리(m) → 걷는 분. 코스 엔진(CourseApiService.walkMinutesFor)과 같은 식:
  /// 실제 길은 직선보다 30% 길고, 분당 67m(시속 4km)로 걷는다.
  static int walkMinutesFor(double meters) => (meters * 1.3 / 67).round();
}
