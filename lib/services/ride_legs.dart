import '../data/seoul_areas.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../utils/kst.dart';
import 'reach_service.dart';
import 'travel_time_service.dart';

/// 코스 구간을 걸을지 탈것으로 갈지, 탈것 구간 시간을 얼마나 비울지 (2026-12-05 이동 수단 연결, docs/specs/transport_modes.md 8절).
/// - 구간 나누기는 저장하지 않고 그때그때 정한다: 이동 방법이 탈것이고 걸어서 [walkLimit]분(직선 어림)이 넘으면 탈것 구간.
///   코스 엔진·결과 화면·일정 화면이 모두 이 규칙을 쓴다. (잰 이동 시간은 저장하지 않는다: 카카오 약관)
/// - 코스 엔진은 탈것 구간을 한 번만 만든다 ([TransportRules.maxRidesPerCourse]): 마지막 장소로 가는 먼 곳 후보,
///   또는 '어디까지' 안의 한강공원으로 가는 구간 (2026-12-05 한강공원 규칙. 혼자 코스는 가운데 칸일 수도 있다)
class RideLegs {
  RideLegs._();

  /// '어디까지' 동네에서 먼 곳 후보를 찾는 반경(m): 동네 가운데에서 걸어서 10분 남짓
  static const int farAreaRadius = 700;

  /// 먼 곳 후보를 찾는 동네 수 (Google 확인 요금 때문에 동네마다 3곳만 확인한다)
  static const int farAreaCount = 2;

  /// 탈것으로 간 뒤 마지막 장소에 이만큼(분)은 머물러야 먼 곳으로 간다
  static const int minStayAfterRide = 40;

  /// [a]→[b] (경도, 위도) 구간이 탈것 구간인지: 탈것을 고른 코스에서 걸어서 [walkLimit]분(직선 어림)이 넘으면
  static bool isRide(TransportMode mode, int walkLimit, (double, double)? a, (double, double)? b) {
    if (!mode.usesRide || a == null || b == null) return false;
    return TransportRules.walkMinutesFor(metersBetween(a, b)) > walkLimit;
  }

  /// 두 좌표(경도, 위도) 사이 직선거리(m)
  static double metersBetween((double, double) a, (double, double) b) =>
      TravelTimeService.straightKm(a.$1, a.$2, b.$1, b.$2) * 1000;

  /// 탈것 구간 어림 시간(분): 차는 출발 시각의 시간대 어림식, 대중교통은 시간대와 상관없는 어림식 (API를 부르지 않는다)
  static int estimateMinutes(TransportMode mode, double km, DateTime departAt) => mode.onRoad
      ? TravelTimeService.estimateRoadMinutes(km, TimeBand.of(departAt))
      : TravelTimeService.estimateTransitMinutes(km);

  /// 탈것 구간 앞에 비울 시간(분, 5분 단위로 올림): 어림 시간 + 타고 내리는 5분 (자차는 주차하고 걷는 10분 더)
  static int gapMinutes(TransportMode mode, double km, DateTime departAt) {
    final raw = estimateMinutes(mode, km, departAt) + 5 + (mode == TransportMode.car ? 10 : 0);
    return (raw + 4) ~/ 5 * 5;
  }

  /// 만나는 곳 → 1번을 탈것으로 가는지 (2026-12-09 탐색 '다른 동네'에서 고른 가게).
  /// 가게까지 탈것으로 가기로 한 약속([CourseFlowData.ridesToStart])에서 1번이 걸어서
  /// 20분([TransportRules.walkToStartMaxMinutes]) 넘게 떨어져 있으면. 결과 화면에서 1번을 바꾸거나 순서를 바꿔도
  /// 1번이 여전히 멀면 탄다 (모두 그 가게 근처 장소라서).
  /// 탈것은 한 코스에 한 번이라 이때 장소 사이는 모두 걷는다 ([withRides]·[RideLegService.ridesOf]의 startRide).
  /// 다른 동네 가게가 아닌 약속은 [ridesToStart]가 false라 늘 false다 (예전 코스·일정은 그대로)
  static bool rideToFirst({required bool ridesToStart, (double, double)? meeting, (double, double)? first}) {
    if (!ridesToStart || meeting == null || first == null) return false;
    final meters = TransportRules.straightMeters(meeting.$1, meeting.$2, first.$1, first.$2);
    return TransportRules.walkMinutesFor(meters) > TransportRules.walkToStartMaxMinutes;
  }

  /// [rideToFirst]를 약속 정보로. [first]: 지금 코스의 1번 장소 좌표 (경도, 위도)
  static bool startIsRide(CourseFlowData data, (double, double)? first) {
    final meeting = data.meetingLocation;
    return rideToFirst(
      ridesToStart: data.ridesToStart,
      meeting: meeting == null ? null : (meeting.x, meeting.y),
      first: first,
    );
  }

  /// 만나는 곳 → 1번을 탈것으로 갈 때([startIsRide]) 1번 앞에 비울 시간(분, [gapMinutes]). 아니면 0 (2026-12-09).
  /// 코스 엔진과 결과 화면이 같은 값을 쓴다 (API를 부르지 않는 어림이라 어디서나 같다)
  /// 탈것 없이 걸어가도 다른 동네에서 고른 가게([StartPlace.away])가 걸어서 [walkLeadMinMinutes]분 넘게 떨어져 있으면
  /// 걸어가는 시간(5분 단위로 올림)만큼 비운다 (2026-12-10: 모임 '이 장소로 코스 짜기'에서 만나는 곳이 가게와 멀어도
  /// 1번이 약속 시각에 바로 시작했다)
  static int startLeadMinutes(CourseFlowData data, (double, double)? first) {
    final meeting = data.meetingLocation;
    if (meeting == null || first == null) return 0;
    if (startIsRide(data, first)) {
      return gapMinutes(data.transportMode, metersBetween((meeting.x, meeting.y), first) / 1000, meetAt(data));
    }
    final start = data.startPlace;
    if (start == null || !start.away || start.isEvent) return 0;
    final walk = TransportRules.walkMinutesFor(metersBetween((meeting.x, meeting.y), first));
    // 걸어서 30분이 넘는 곳은 걸어갈 거리로 보지 않는다 (탈것을 고르게 하는 건 만나는 곳 화면이 한다)
    return walk > walkLeadMinMinutes && walk <= walkLeadMaxMinutes ? (walk + 4) ~/ 5 * 5 : 0;
  }

  /// 다른 동네에서 고른 가게까지 탈것으로 가는지 ([startIsRide]를 그 가게 좌표로)
  static bool awayIsRide(CourseFlowData data) {
    final start = data.startPlace;
    return start != null && start.away && startIsRide(data, (start.x, start.y));
  }

  /// 만나는 곳 → 고른 가게를 걸어갈 때 이보다 오래 걸려야 1번 앞을 비운다 (분)
  static const int walkLeadMinMinutes = 10;
  static const int walkLeadMaxMinutes = 30;

  /// 다른 동네에서 고른 가게까지 가는 시간 ([startLeadMinutes]를 그 가게 좌표로). 칸 시간을 나눌 때 기본으로 쓴다
  static int awayLead(CourseFlowData data) {
    final start = data.startPlace;
    if (start == null || !start.away) return 0;
    return startLeadMinutes(data, (start.x, start.y));
  }

  /// 만나는 곳에서 떠나는 시각: 약속 날짜(없으면 오늘) + 시작 시각
  static DateTime meetAt(CourseFlowData data) {
    final day = data.date ?? Kst.now();
    return DateTime(day.year, day.month, day.day, data.startTime.hour, data.startTime.minute);
  }

  /// 걸어서 잇는 코스가 만나는 곳에서 몇 구간까지 걸어가는지 ([farAreas]): 탈것은 마지막 장소로 가는 한 번이라
  /// 그 앞 장소는 만나는 곳 → 1번 → 2번처럼 걸어서 두 번까지 간 곳일 수 있다
  static const int courseWalkLegs = 2;

  /// '어디까지' 결과에서 먼 곳 후보를 찾을 동네: 탈것으로 [range] 안(걸어서 가까운 동네는 빼고),
  /// 대표 동네(탐색 칩 순서) 먼저, 그다음 가까운 순으로 [max]곳.
  /// 걸어서 잇는 코스로도 닿는 동네(만나는 곳에서 걸어서 [walkLimit]×[courseWalkLegs]분 안)는 맨 뒤로 미룬다
  /// (2026-12-05 기기 확인: 가좌역에서 대중교통 20분 안의 연남동·홍대를 먼 곳으로 찾았는데, 근처 코스가 이미 연남동이라
  ///  찾은 곳이 모두 걸어서 닿아 탈것 구간이 생기지 않았다. 그런 동네만 있으면 그대로 쓴다)
  static List<AreaReach> farAreas(ReachResult reach, ReachRange range, {int max = farAreaCount, int? walkLimit}) {
    final courseWalk = (walkLimit ?? TransportRules.walkLimit()) * courseWalkLegs;
    int rank(AreaReach a) {
      final i = featuredAreaNames.indexOf(a.area.name);
      return i < 0 ? featuredAreaNames.length : i;
    }

    int onFoot(AreaReach a) => TransportRules.walkMinutesFor(a.km * 1000) <= courseWalk ? 1 : 0;

    final list = reach.riding(range)
      ..sort((a, b) {
        final byFoot = onFoot(a).compareTo(onFoot(b));
        if (byFoot != 0) return byFoot;
        final byRank = rank(a).compareTo(rank(b));
        return byRank != 0 ? byRank : a.minutes.compareTo(b.minutes);
      });
    return list.take(max).toList();
  }

  /// 코스 칸 시간에 탈것 구간을 넣는다: 탈것 구간으로 가는 장소는 그만큼 늦게 시작한다 (그 장소가 짧아진다).
  /// [coords]: 장소 좌표 (칸 순서), [times]: 칸 시간("18:00 ~ 19:30"), [date]: 약속 날짜 (차 막히는 시간대를 본다)
  static List<String> withRides({
    required TransportMode mode,
    required int walkLimit,
    required List<(double, double)?> coords,
    required List<String> times,
    DateTime? date,
    bool startRide = false,
  }) {
    // 만나는 곳 → 1번을 이미 탈것으로 가면([startIsRide]) 장소 사이는 걷는다 (탈것은 한 코스에 한 번)
    if (startRide || !mode.usesRide || coords.length != times.length || coords.length < 2) return times;
    final day = date ?? Kst.now();
    final gaps = List<int>.filled(times.length, 0);
    for (var i = 1; i < coords.length; i++) {
      final a = coords[i - 1];
      final b = coords[i];
      if (a == null || b == null || !isRide(mode, walkLimit, a, b)) continue;
      final end = parseRange(times[i - 1])?.$2;
      final departAt = end == null
          ? DateTime(day.year, day.month, day.day, 12)
          : DateTime(day.year, day.month, day.day).add(Duration(minutes: end));
      gaps[i] = gapMinutes(mode, metersBetween(a, b) / 1000, departAt);
    }
    return shiftTimes(times, gaps);
  }

  /// 칸 [i]의 시작을 [gapsBefore][i]분 늦춘다. 장소에는 30분은 남긴다.
  static List<String> shiftTimes(List<String> times, List<int> gapsBefore) {
    return [
      for (var i = 0; i < times.length; i++)
        if (i >= gapsBefore.length || gapsBefore[i] <= 0)
          times[i]
        else
          () {
            final range = parseRange(times[i]);
            if (range == null) return times[i];
            final (start, end) = range;
            final shifted = start + gapsBefore[i] > end - 30 ? end - 30 : start + gapsBefore[i];
            return shifted <= start ? times[i] : '${_fmt(shifted)} ~ ${_fmt(end)}';
          }(),
    ];
  }

  /// [withRides]로 늦춘 시작을 되돌린다: 칸 시간은 이어져 있어서, 앞 칸이 끝난 뒤 [maxGap]분 안에 시작하는 칸은
  /// 앞 칸이 끝날 때 시작한 것으로 본다 (모임 의견을 합쳐 탈것 구간이 바뀌었을 때 다시 넣으려고)
  static List<String> unshiftTimes(List<String> times, {int maxGap = 120}) => [
        for (var i = 0; i < times.length; i++)
          if (i == 0)
            times[i]
          else
            () {
              final previous = parseRange(times[i - 1]);
              final current = parseRange(times[i]);
              if (previous == null || current == null) return times[i];
              final previousEnd = previous.$2 % (24 * 60);
              final gap = (current.$1 - previousEnd) % (24 * 60);
              if (gap <= 0 || gap > maxGap) return times[i];
              return '${_fmt(previousEnd)} ~ ${_fmt(current.$2)}';
            }(),
      ];

  /// "18:00 ~ 19:30" → (1080, 1170) 분. 끝이 시작보다 이르면 자정을 넘긴 것이라 하루를 더한다. 못 읽으면 null
  static (int, int)? parseRange(String range) {
    final m = RegExp(r'(\d{1,2}):(\d{2})\s*~\s*(\d{1,2}):(\d{2})').firstMatch(range);
    if (m == null) return null;
    final start = int.parse(m[1]!) * 60 + int.parse(m[2]!);
    var end = int.parse(m[3]!) * 60 + int.parse(m[4]!);
    if (end < start) end += 24 * 60;
    return (start, end);
  }

  static String _fmt(int minutes) {
    final m = minutes % (24 * 60);
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }
}
