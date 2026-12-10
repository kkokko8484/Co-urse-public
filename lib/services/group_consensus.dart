import 'dart:math';

import '../data/activity_catalog.dart';
import '../data/han_river_parks.dart';
import '../models/group_opinion.dart';
import '../models/transport.dart';
import 'course_api_service.dart';
import 'group_recommend_service.dart';

/// 이동 규칙 (걷기). 모두 직선거리(m)로 어림한다. 고른 코스는 부르는 쪽이 실제 길(TMAP)로 다시 잰다.
/// - hopMeters: 장소 사이 최대 (방장이 정한 걷는 시간 × 분당 50m, CourseApiService.hopMetersFor)
/// - firstMeters: 만나는 곳 → 1번 최대 ([GroupConsensus.firstLimitFor])
/// - meeting: 만나는 곳 (경도, 위도). 모르면 null (1번 거리를 재지 않는다)
typedef TravelRule = ({int hopMeters, int firstMeters, (double, double)? meeting});

/// 공평 순서로 줄 세운 코스 하나: 칸 순서대로 장소, 사람마다 만족도, 공평 순서 값([GroupConsensus.fairKey])
typedef RankedCourse = ({List<GroupPoolPlace> stops, Map<String, double> satisfaction, List<double> key});

/// 합칠 때 반영한(또는 견준) 바꾸기 하나: 칸, 새 장소, 이 바꾸기를 낸 사람들 (같은 곳으로 바꾸자고 한 사람은 함께 센다)
typedef AppliedChange = ({String slot, GroupPoolPlace place, List<String> by});

/// 합치기에서 견주는 코스 하나: 처음 코스에 바꾸기 몇 개를 넣은 것 (하나도 안 넣으면 처음 코스)
/// - satisfaction: 사람마다 만족도 (설문으로 짐작한 그대로. 바꾸자고 한 사람도 같다)
/// - key: [GroupConsensus.mergeKey] (앞에서부터 클수록 좋다)
/// - signature: 어떤 바꾸기를 넣었는지 (실제 길로 넘은 조합을 다시 고르지 않게)
typedef MergePlan = ({
  List<GroupPoolPlace> course,
  List<AppliedChange> applied,
  Map<String, double> satisfaction,
  List<double> key,
  String signature,
});

/// 의견을 한 번에 합친 결과: 합친 코스, 반영한 바꾸기(칸 순서), 의견마다 결과(userId → 결과), 고른 조합의 [MergePlan.signature]
typedef MergeOutcome = ({
  List<GroupPoolPlace> course,
  List<AppliedChange> applied,
  Map<String, GroupOpinionResult> results,
  String signature,
});

/// 모임 코스 '처음부터 1개 + 의견 한 번' 계산 (2026-12-03 최종 방식, reports/모임 코스 짜기 최종 방식 2026-12-03.md,
/// 같은 날 저녁 새 규칙: reports/모임 코스 규칙 바꾸기 2026-12-03.md).
/// 화면·Firestore·검색과 상관없는 계산만 모았다 (test/group_consensus_test.dart, test/group_rules_scenarios_test.dart).
/// - [rankCourses]: 칸마다 모은 후보로 만들 수 있는 모든 조합 중 이동 규칙을 지키는 것을 공평 순서로 (처음 코스 1개)
/// - [backupsFor]·[rankOptions]: 한 칸 바꾸기에서 보여 줄 곳 (꼭 지킬 조건과 걷는 거리만 거른다)
/// - [merge]: 바꾸자는 의견을 한 번에 합치기 (바꾸기 조합을 모두 견줘 모두의 만족도가 가장 나은 것)
/// - [tasteMarks]: 장소마다 '내 취향 반영' 표시
/// 만족도는 앱의 [GroupRecommendService.memberSatisfaction] 그대로다.
class GroupConsensus {
  GroupConsensus._();

  /// 만족도가 이보다 낮으면 '아쉬운 사람'
  static const lowLine = 0.5;

  /// 바꿀 곳과 합치기는 직선 어림이라, 실제 길이 돌아가도 넘지 않게 이동 기준의 85% 안만 쓴다
  /// (예전 GroupRecommendService.balance와 같은 여유)
  static const backupMargin = 0.85;

  /// 사람마다, 칸마다 먼저 보여 줄 바꿀 곳 수 (모자라면 화면이 근처에서 더 찾는다)
  static const backupCount = 3;

  /// 걷는 속도 (분당 m, 직선 기준). 모임 후보의 도보 시간(walkMinutes)과 같은 어림
  static const metersPerMinute = 67.0;

  /// 만족도가 같은 코스끼리 견줄 때, 칸 안 순위 한 단계를 걷는 거리 몇 m로 볼지 ([placeCost]).
  /// 500m ≈ 걸어서 7~8분: 평점·후기로 한 단계 나은 곳이면 그만큼은 더 걸을 만하다고 본다 (2026-12-03 새 규칙 ④).
  static const metersPerRank = 500.0;

  static const _eps = 1e-9;

  // ── 거리 ──

  /// 두 좌표(경도, 위도) 사이 직선거리 (m)
  static double metersBetween(double ax, double ay, double bx, double by) {
    const earth = 6371000.0;
    double rad(double deg) => deg * pi / 180;
    final dLat = rad(by - ay);
    final dLng = rad(bx - ax);
    final h = sin(dLat / 2) * sin(dLat / 2) + cos(rad(ay)) * cos(rad(by)) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * earth * asin(sqrt(h));
  }

  /// 두 장소 사이 걷는 직선거리 (좌표를 모르면 0: 재지 않는다).
  /// [b]가 탈것으로 가는 곳([GroupPoolPlace.ride])이면 걷지 않는 구간이라 0 (걷는 기준·도보 시간에 넣지 않는다, 2026-12-05)
  static double gapMeters(GroupPoolPlace a, GroupPoolPlace b) =>
      !b.ride && a.hasCoord && b.hasCoord ? metersBetween(a.x, a.y, b.x, b.y) : 0;

  /// 만나는 곳에서 장소까지 직선거리 (모르면 0)
  static double fromMeeting((double, double)? meeting, GroupPoolPlace p) =>
      meeting == null || !p.hasCoord ? 0 : metersBetween(meeting.$1, meeting.$2, p.x, p.y);

  /// 장소 사이 직선거리 합 (m, 만나는 곳 → 1번은 빼고)
  static double legMeters(List<GroupPoolPlace> course) {
    var sum = 0.0;
    for (var i = 1; i < course.length; i++) {
      sum += gapMeters(course[i - 1], course[i]);
    }
    return sum;
  }

  /// 장소 사이 도보 시간 어림 (분). 만족도의 '걷기 싫음'과 후보 카드의 도보 시간에 쓴다.
  static int walkMinutesOf(List<GroupPoolPlace> course) => (legMeters(course) / metersPerMinute).round();

  /// 이동 규칙을 지키는지: 장소 사이가 [TravelRule.hopMeters] 안, 만나는 곳 → 1번이 [TravelRule.firstMeters] 안
  static bool walkable(List<GroupPoolPlace> course, TravelRule rule) {
    for (var i = 1; i < course.length; i++) {
      if (gapMeters(course[i - 1], course[i]) > rule.hopMeters) return false;
    }
    if (course.isNotEmpty && fromMeeting(rule.meeting, course.first) > rule.firstMeters) return false;
    return true;
  }

  /// 바뀐 칸([changed]) 앞뒤 구간만 여유 있는 이동 규칙([withMargin]) 안인지.
  /// 안 바뀐 구간은 처음 코스 그대로라 다시 보지 않는다 (처음 코스는 기준 100%로 짜서 85%를 넘는 구간이 있을 수 있다)
  static bool walkableAround(List<GroupPoolPlace> course, Iterable<int> changed, TravelRule rule) {
    final travel = withMargin(rule);
    for (final k in changed) {
      if (k < 0 || k >= course.length) continue;
      if (k == 0) {
        if (fromMeeting(travel.meeting, course[0]) > travel.firstMeters) return false;
      } else if (gapMeters(course[k - 1], course[k]) > travel.hopMeters) {
        return false;
      }
      if (k + 1 < course.length && gapMeters(course[k], course[k + 1]) > travel.hopMeters) return false;
    }
    return true;
  }

  /// 바꿀 곳·합치기에 쓰는 여유 있는 이동 규칙 (기준의 85%. 1번은 처음 코스의 1번 기준보다 좁히지 않는다)
  static TravelRule withMargin(TravelRule rule) {
    final hop = (rule.hopMeters * backupMargin).round();
    return (hopMeters: hop, firstMeters: max(rule.firstMeters, hop), meeting: rule.meeting);
  }

  /// 만나는 곳 → 1번 직선 최대 (docs/specs/course_distance_rules.md 1번: 13분(700m) 안을 먼저, 모자라면 넓힌다).
  /// [radii](가까운 것부터, CourseApiService.firstRadiiFor) 중 그 안에 [candidates]가 3곳 이상인 첫 반경. 없으면 마지막 반경.
  static int firstLimitFor(List<GroupPoolPlace> candidates, (double, double)? meeting, List<int> radii) {
    if (radii.isEmpty) return 0;
    for (final r in radii) {
      if (candidates.where((p) => fromMeeting(meeting, p) <= r).length >= 3) return r;
    }
    return radii.last;
  }

  // ── 만족도 ──

  static SatisfactionStop stopOf(GroupPoolPlace p) => (
        slot: p.slot,
        category: p.categoryName,
        name: p.name,
        price: GroupRecommendService.priceRankOf(p.verified),
        busy: GroupRecommendService.busyOf(p.verified),
        verified: p.verified,
      );

  /// 사람마다 이 코스 만족도 (userId → 0~1). 처음 코스·한 칸 바꾸기·합치기 모두 이 값 하나로 견준다.
  /// 바꾸자고 한 사람도 설문으로 짐작한 그대로 본다: 그 칸을 '맞는 것(1)'으로 올려 보던 가정은 시뮬레이션에서
  /// 다른 친구를 더 많이 아쉽게 만들어서 뺐다 (reports/모임 코스 규칙 바꾸기 2026-12-03.md 6절). 바꾸자는 뜻은 [mergeKey]의
  /// '반영한 의견 수'로 센다.
  static Map<String, double> satisfactionOf(List<GroupPoolPlace> course, Map<String, MemberTaste> tastes) {
    final stops = [for (final p in course) stopOf(p)];
    final walk = walkMinutesOf(course);
    return {
      for (final e in tastes.entries)
        e.key: GroupRecommendService.memberSatisfaction(e.value, stops, walkMinutes: walk),
    };
  }

  /// 만족도 요약: 0.5 미만인 사람 수, 가장 덜 맞는 사람의 만족도, 평균 (주인공 2배)
  static ({int low, double lowest, double mean}) summaryOf(Map<String, double> satisfaction, {String? honoreeId}) {
    var low = 0;
    var lowest = satisfaction.isEmpty ? 0.0 : double.infinity;
    var sum = 0.0;
    var weights = 0.0;
    for (final e in satisfaction.entries) {
      if (e.value < lowLine - _eps) low++;
      lowest = min(lowest, e.value);
      final w = e.key == honoreeId ? 2.0 : 1.0;
      sum += w * e.value;
      weights += w;
    }
    return (low: low, lowest: lowest, mean: weights == 0 ? 0 : sum / weights);
  }

  /// 장소 확인 정도와 거리를 하나로 (작을수록 좋다): 칸 안 순위 합 + 걷는 거리(m, 만나는 곳 → 1번 포함) ÷ [metersPerRank].
  /// 칸 안 순위는 평점(리뷰가 적으면 3.8 쪽으로 당긴 값)·리뷰 수·최근 블로그 글·체인 여부로 매긴 순서라
  /// 리뷰 2개의 5.0이 리뷰 500개의 4.7보다 앞서지 않는다 (PlaceInfoService.qualityScore).
  /// '매우 비쌈' 한 곳의 비용 (칸 안 순위로 3칸 뒤만큼)
  static const double veryExpensiveCost = 3;

  static double placeCost(List<GroupPoolPlace> course, (double, double)? meeting) {
    final rankSum = course.fold<int>(0, (t, p) => t + p.rank);
    final meters = legMeters(course) + (course.isEmpty ? 0 : fromMeeting(meeting, course.first));
    // 만족도가 같으면 '매우 비쌈'(1인 10만원~ 등)은 뒤로 (2026-12-08 시연 시나리오 점검 P06: 예산을 안 정한 친구 모임에
    // 파인다이닝 시그니엘 비채나가 뽑혔다). 예산을 넘는 곳은 이미 후보에서 빠지고, 여기서는 같은 만족도끼리만 가른다.
    final pricey = course.where((p) => GroupRecommendService.priceRankOf(p.verified) == 4).length;
    return rankSum + meters / metersPerRank + pricey * veryExpensiveCost;
  }

  /// 처음 코스를 고르는 공평 순서 값. 앞에서부터 클수록 좋다 ([compareKeys]):
  /// 1. 만족도 0.5 미만인 사람이 적은 것  2. 주인공이 0.5 아래가 아닌 것 ([honoreeKept])
  /// 3. 가장 덜 맞는 사람의 만족도가 높은 것  4. 평균(주인공 2배)이 높은 것
  /// 5. 앞의 넷이 같으면 같은 사람들끼리의 지난 모임에서 덜 아쉬웠던 사람이 남는 것 ([leftOutCost], [pastLow]가 있을 때만)
  /// 6. 그래도 같으면 평점·후기로 더 확인되고 덜 걷는 것 ([placeCost]: 순위와 거리를 함께 본다)
  /// 0.5 미만인 사람 수를 먼저 보므로, 주인공을 지키려고 아쉬운 사람을 늘리지는 않는다.
  static List<double> fairKey(
    List<GroupPoolPlace> course,
    Map<String, double> satisfaction, {
    String? honoreeId,
    (double, double)? meeting,
    Map<String, int> pastLow = const {},
  }) {
    final s = summaryOf(satisfaction, honoreeId: honoreeId);
    return [
      -s.low.toDouble(),
      honoreeKept(satisfaction, honoreeId),
      s.lowest,
      s.mean,
      -leftOutCost(satisfaction, pastLow).toDouble(),
      -placeCost(course, meeting),
    ];
  }

  /// 같은 사람들이 다시 모이면 돌아가며 챙기기 (2026-12-08, reports/취향 안 겹치는 모임 시뮬레이션 2026-12-08.md 5절
  /// '누적해서 돌리기'): 이 코스에서 0.5 미만('조금 아쉬워요')인 사람들이 같은 사람들끼리 확정했던 지난 모임에서
  /// 0.5 미만이었던 횟수([pastLow], [pastLowCounts])의 합. 작을수록 좋다.
  /// 공평 순서 1~4가 같은 코스끼리만 가른다 ([fairKey] 다섯째 값): 만족도는 하나도 깎지 않고, 취향이 안 겹쳐서 누군가 남을 때
  /// 같은 사람만 계속 남지 않게 한다 (시뮬레이션: 한 사람이 8번 중 5번 연달아 남던 모임이 세 명 3·3·2번으로 고르게 나뉨).
  /// 0.5 미만인 사람이 없는 코스는 0이라 순서가 바뀌지 않는다.
  static int leftOutCost(Map<String, double> satisfaction, Map<String, int> pastLow) {
    if (pastLow.isEmpty) return 0;
    var cost = 0;
    for (final e in satisfaction.entries) {
      if (e.value < lowLine - _eps) cost += pastLow[e.key] ?? 0;
    }
    return cost;
  }

  /// 같은 사람들끼리 확정했던 지난 모임에서 사람마다 0.5 미만이었던 횟수 ([leftOutCost]).
  /// [past]: 지난 모임마다 확정한 코스의 사람별 만족도 (모임 문서에 남는 값, GroupService.confirmedSatisfactions).
  /// 만족도를 잰 사람이 [people]과 똑같은 모임만 센다 (한 명이라도 다르면 다른 모임). 0.5 미만이 없으면 빈 맵.
  static Map<String, int> pastLowCounts(Iterable<Map<String, double>> past, Set<String> people) {
    final counts = <String, int>{};
    if (people.length < 2) return counts;
    for (final satisfaction in past) {
      if (satisfaction.length != people.length || !people.every(satisfaction.containsKey)) continue;
      for (final e in satisfaction.entries) {
        if (e.value < lowLine - _eps) counts[e.key] = (counts[e.key] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// 주인공이 정해져 있는데 이 코스에서 주인공의 만족도가 0.5([lowLine]) 아래면 -1, 아니면 0 (공평 순서의 둘째 값).
  /// 2026-12-07 사용자 결정 (바뀐 설문 반영 확인 7절 결정 A, 안 1): 축하할 날에 주인공이 '조금 아쉬워요'인 코스를
  /// 0.5 미만인 사람 수가 같은 다른 코스보다 뒤로 보낸다. G1 합정 생일 모임에서 주인공 0.44 코스가
  /// '가장 덜 맞는 사람'(0.44 > 0.30) 기준으로 이겼다. 주인공은 '축하할 날'에 방장이 정한다 (다른 모임에서 직접 정해도 같다).
  static double honoreeKept(Map<String, double> satisfaction, String? honoreeId) {
    final value = honoreeId == null ? null : satisfaction[honoreeId];
    return value != null && value < lowLine - _eps ? -1 : 0;
  }

  /// 합치기에서 견주는 값. 앞에서부터 클수록 좋다 ([compareKeys]):
  /// 1. 0.5 미만인 사람이 적은 것  2. 주인공이 0.5 아래가 아닌 것 ([honoreeKept])
  /// 3. 가장 덜 맞는 사람의 만족도가 높은 것  4. 평균(주인공 2배)이 높은 것
  /// 5. 앞의 넷이 같으면 반영한 의견(사람 수)이 많은 것  6. 그래도 같으면 [placeCost]가 작은 것
  /// 먼저 낸 의견을 앞세우지 않는다.
  static List<double> mergeKey(
    List<GroupPoolPlace> course,
    Map<String, double> satisfaction, {
    required int reflected,
    String? honoreeId,
    (double, double)? meeting,
  }) {
    final s = summaryOf(satisfaction, honoreeId: honoreeId);
    return [
      -s.low.toDouble(),
      honoreeKept(satisfaction, honoreeId),
      s.lowest,
      s.mean,
      reflected.toDouble(),
      -placeCost(course, meeting),
    ];
  }

  /// 탈것을 고른 모임에서 마지막 칸을 먼 곳(탈것으로 가는 곳)으로 바꾼 코스의 만족도 요약([far])이
  /// 근처로만 짠 코스([near])보다 확실히 나은지 (2026-12-05 이동 수단, docs/specs/transport_modes.md 8절).
  /// 처음 코스를 고르는 공평 순서([fairKey])와 같은 순서로 본다. 아니면 근처 코스 그대로:
  /// 1. 0.5 미만인 사람 수가 다르면 적은 쪽
  /// 2. 같으면 주인공이 0.5 아래가 아닌 쪽 ([farKeepsHonoree]·[nearKeepsHonoree], [honoreeKept]. 주인공이 없으면 둘 다 true)
  /// 3. 그것도 같으면 가장 덜 맞는 사람의 만족도가 [TransportRules.farMustBeatNearBy](15%) 넘게 높을 때
  /// 4. 그것도 같으면 평균(주인공 2배)이 15% 넘게 높을 때
  /// 먼 곳은 타고 가야 해서 '확실히 나을 때만' 간다: 0.5 미만인 사람이 줄거나 주인공을 지키는 것처럼 순서가 바뀌는 차이이거나,
  /// 3·4처럼 15% 넘게 나을 때다.
  /// 2026-12-07 (바뀐 설문 확인 G2, 사용자 "모두의 만족도가 높은 게 낫지 않나"): 전에는 1에서 가장 덜 맞는 사람도
  /// 낮아지지 않아야 했다. 그래서 강남 4명 모임에서 0.5 미만 1명인 먼 곳 코스(1.00·1.00·0.20·0.51)를 막고
  /// 0.5 미만 2명인 근처 코스(0.30·0.47·0.73·0.57)를 썼다. 근처 코스를 고르는 순서(1. 0.5 미만 수 → … → 가장 덜 맞는 사람)와 달랐다.
  /// 부르는 쪽은 걷는 시간을 두 코스에 똑같이 넣어 견준다 (장소가 맞는지만 보고, 덜 걸어서 오른 만족도는 세지 않는다).
  static bool farIsClearlyBetter(
    ({int low, double lowest, double mean}) far,
    ({int low, double lowest, double mean}) near, {
    bool farKeepsHonoree = true,
    bool nearKeepsHonoree = true,
  }) {
    if (far.low != near.low) return far.low < near.low;
    if (farKeepsHonoree != nearKeepsHonoree) return farKeepsHonoree;
    if ((far.lowest - near.lowest).abs() > 1e-6) return TransportRules.farIsWorthIt(far.lowest, near.lowest);
    return TransportRules.farIsWorthIt(far.mean, near.mean);
  }

  /// [a]가 [b]보다 나으면 음수 (정렬하면 좋은 것이 앞). 소수 여섯째 자리까지만 본다.
  static int compareKeys(List<double> a, List<double> b) {
    for (var i = 0; i < min(a.length, b.length); i++) {
      final x = (a[i] * 1e6).round();
      final y = (b[i] * 1e6).round();
      if (x != y) return y.compareTo(x);
    }
    return 0;
  }

  // ── 처음 코스 1개 고르기 ──

  /// 칸마다 모은 후보([options])로 만들 수 있는 모든 조합 중 이동 규칙([rule])을 지키는 것을 공평 순서로 [limit]개.
  /// - 같은 장소를 두 칸에 넣지 않는다.
  /// - 후보가 없는 칸은 빼고 짠다. 모든 칸을 넣은 조합이 하나도 없을 때만 한 칸씩 빼 본다 (뺀 칸은 부르는 쪽이 알린다).
  /// 부르는 쪽은 앞에서부터 실제 길로 확인해서 처음 통과한 코스를 쓴다.
  static List<RankedCourse> rankCourses({
    required List<String> order,
    required Map<String, List<GroupPoolPlace>> options,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required TravelRule rule,
    int limit = 8,
    Map<String, int> pastLow = const {},
  }) {
    final available = [for (final s in order) if ((options[s] ?? const []).isNotEmpty) s];
    for (var size = available.length; size >= 1; size--) {
      final ranked = <RankedCourse>[];
      // 같은 수의 칸이면 어느 칸을 빼든 함께 줄 세운다 (모든 칸이 들어가는 조합이 있으면 그것만)
      for (final subset in _subsetsOf(available, size)) {
        ranked.addAll(_rankFor(subset, options, tastes, honoreeId, rule, pastLow));
      }
      if (ranked.isNotEmpty) {
        ranked.sort((a, b) => compareKeys(a.key, b.key));
        return ranked.take(limit).toList();
      }
    }
    return const [];
  }

  /// 1번 반경을 정하고 그 반경으로 줄 세운다. [firstLimitFor]가 고른 반경(후보 3곳 기준)에서 시작해서,
  /// 고른 걷는 시간 안([TravelRule.hopMeters])까지 넓힌 반경의 첫 코스가 공평 순서로 앞서고 넓힐 만큼 나으면 그 반경을 쓴다
  /// ([_clearlyBetter]: 0.5 미만 인원이 줄거나, 주인공을 지키거나, 가장 덜 맞는 사람·평균이 [widerFirstGain] 이상 높을 때).
  /// 2026-12-08 광화문 모임(10분): 1번 400m 안에 식당이 3곳이라 400m로 정해졌고, 두 사람이 모두 고른 족발집(445m)이
  /// 45m 차이로 빠져서 다음 활동까지 이어지는 돈가스집 하나만 남았다.
  static ({TravelRule rule, List<RankedCourse> ranked}) rankWithFirstRadius({
    required List<String> order,
    required Map<String, List<GroupPoolPlace>> options,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required int hopMeters,
    required (double, double)? meeting,
    required List<int> firstRadii,
    Map<String, int> pastLow = const {},
  }) {
    final firstSlot = order.firstWhere((s) => (options[s] ?? const []).isNotEmpty, orElse: () => '');
    final start = firstSlot.isEmpty ? (firstRadii.isEmpty ? hopMeters : firstRadii.first) : firstLimitFor(options[firstSlot]!, meeting, firstRadii);
    TravelRule ruleFor(int first) => (hopMeters: hopMeters, firstMeters: first, meeting: meeting);
    var rule = ruleFor(start);
    var ranked =
        rankCourses(order: order, options: options, tastes: tastes, honoreeId: honoreeId, rule: rule, pastLow: pastLow);
    final wider = {
      for (final r in firstRadii)
        if (r > start && r <= hopMeters) r,
      if (hopMeters > start) hopMeters,
    }.toList()
      ..sort();
    for (final r in wider) {
      final next = rankCourses(
          order: order, options: options, tastes: tastes, honoreeId: honoreeId, rule: ruleFor(r), pastLow: pastLow);
      if (next.isEmpty) continue;
      if (ranked.isEmpty || _clearlyBetter(next.first, ranked.first, honoreeId)) {
        rule = ruleFor(r);
        ranked = next;
      }
    }
    return (rule: rule, ranked: ranked);
  }

  /// 넓힌 반경의 코스가 넓힐 만큼 나은지 차이 (만족도 0~1에서 0.05). 고른 걷는 시간 안이라 탈것으로 먼 곳 갈 때(15%)보다 낮다.
  static const double widerFirstGain = 0.05;

  static bool _clearlyBetter(RankedCourse a, RankedCourse b, String? honoreeId) {
    // 칸 수가 더 많은 코스가 나오면 그쪽 (빠진 칸이 채워진다)
    if (a.stops.length != b.stops.length) return a.stops.length > b.stops.length;
    // 공평 순서(0.5 미만 인원 → 주인공 → 가장 덜 맞는 사람 → 평균)로 앞서야 하고
    if (compareKeys(a.key.take(4).toList(), b.key.take(4).toList()) >= 0) return false;
    final sa = summaryOf(a.satisfaction, honoreeId: honoreeId);
    final sb = summaryOf(b.satisfaction, honoreeId: honoreeId);
    // 0.5 미만 인원이 줄거나 주인공을 지키면 넓힌다. 아니면 가장 덜 맞는 사람이나 평균이 0.05 이상 높을 때만
    if (sa.low != sb.low) return true;
    if (honoreeKept(a.satisfaction, honoreeId) != honoreeKept(b.satisfaction, honoreeId)) return true;
    return sa.lowest - sb.lowest >= widerFirstGain - _eps || sa.mean - sb.mean >= widerFirstGain - _eps;
  }

  /// [available]에서 [size]개를 고른 칸 묶음들 (순서는 [available] 그대로)
  static List<List<String>> _subsetsOf(List<String> available, int size) {
    final all = <List<String>>[];
    void walk(int start, List<String> picked) {
      if (picked.length == size) {
        all.add(List.of(picked));
        return;
      }
      for (var i = start; i < available.length; i++) {
        walk(i + 1, [...picked, available[i]]);
      }
    }

    walk(0, const []);
    return all;
  }

  static List<RankedCourse> _rankFor(
    List<String> slots,
    Map<String, List<GroupPoolPlace>> options,
    Map<String, MemberTaste> tastes,
    String? honoreeId,
    TravelRule rule,
    Map<String, int> pastLow,
  ) {
    final out = <RankedCourse>[];
    void walk(List<GroupPoolPlace> picked) {
      if (picked.length == slots.length) {
        final course = List<GroupPoolPlace>.unmodifiable(picked);
        final sat = satisfactionOf(course, tastes);
        out.add((
          stops: course,
          satisfaction: sat,
          key: fairKey(course, sat, honoreeId: honoreeId, meeting: rule.meeting, pastLow: pastLow),
        ));
        return;
      }
      for (final raw in options[slots[picked.length]]!) {
        // 한강공원은 앞 장소(1번이면 만나는 곳)에서 가장 가까운 지점으로 잰다 ([atNearestPoint])
        final option = atNearestPoint(raw, picked.isEmpty ? rule.meeting : coordOf(picked.last));
        if (picked.any((p) => samePlace(p, option))) continue;
        if (picked.isEmpty) {
          if (fromMeeting(rule.meeting, option) > rule.firstMeters) continue;
        } else if (gapMeters(picked.last, option) > rule.hopMeters) {
          continue;
        }
        walk([...picked, option]);
      }
    }

    walk(const []);
    return out;
  }

  // ── 꼭 지킬 조건 ──

  /// 예산을 넘는 곳인지 (근처에 예산에 맞는 곳이 없어 넣은 곳, CourseApiService.overBudgetLabel)
  static bool overBudget(GroupPoolPlace p) => p.verified.contains(CourseApiService.overBudgetLabel);

  /// [place]를 코스에 넣을 수 없는 이유 (넣어도 되면 null). 처음 코스를 찾을 때 모두에게 지킨 조건과 같다 (2026-12-03 새 규칙 ⑦):
  /// - 누군가 못 먹는 음식이 주메뉴인 곳 (업종·이름) → '못 먹는 음식'
  /// - 누군가 피하고 싶은 것 중 업종으로 빼는 것 (술자리) → '피하고 싶은 곳'
  /// - 누군가 메모로 싫다고 한 음식의 식당 → '먹기 싫은 음식'
  /// - 예산을 넘는 곳, '너무 비싼 곳'을 피하는 사람이 있는데 매우 비싼 곳 → '예산'.
  ///   다만 지금 그 칸([current])도 근처에 예산에 맞는 곳이 없어 넣은 곳이면, 그보다 비싸지 않은 곳은 받는다.
  /// 시끄러운 곳·웨이팅은 모임에서 빼지 않고 그 사람의 만족도에서만 깎는다 (CourseApiService.avoidPlaceWords).
  /// [budget]이 false면 예산은 보지 않는다 ([cleanPool]이 칸 전체를 보고 따로 정한다).
  static String? blockedReason(
    GroupPoolPlace place,
    Map<String, MemberTaste> tastes, {
    GroupPoolPlace? current,
    bool budget = true,
  }) {
    final stop = stopOf(place);
    for (final t in tastes.values) {
      if (CourseApiService.isExcludedCategory(place.categoryName, t.dietary) ||
          CourseApiService.isExcludedName(place.name, t.dietary) ||
          // '조금도 안 돼요(알레르기)'면 그 재료를 많이 쓰는 업종도 (2026-12-07)
          CourseApiService.dietaryAllergyConflict(place.categoryName, t.strictDietary) != null ||
          // 카카오맵 대표 메뉴에 드러난 것도 (2026-12-10)
          CourseApiService.menuDietConflict(place.placeId, t.strictDietary) != null) {
        return '못 먹는 음식';
      }
      if (CourseApiService.isExcludedCategory(place.categoryName, t.avoid)) return '피하고 싶은 곳';
      if (place.slot == '식사' && t.dislikes.any((f) => GroupRecommendService.dislikeHits(f, stop))) {
        return '먹기 싫은 음식';
      }
      if (t.avoid.contains('너무 비싼 곳') && (stop.price ?? 0) >= 4) return '예산';
    }
    if (budget && overBudget(place)) {
      final now = current;
      if (now == null || !overBudget(now)) return '예산';
      final mine = stop.price;
      final theirs = GroupRecommendService.priceRankOf(now.verified);
      if (mine != null && theirs != null && mine > theirs) return '예산';
    }
    return null;
  }

  /// 처음 코스를 짜기 전에 칸마다 후보를 거른다: 꼭 지킬 조건에 걸리는 곳은 빼고,
  /// 예산을 넘는 곳은 그 칸에 예산에 맞는 곳이 하나라도 있으면 뺀다 (모두 넘으면 칸이 비지 않게 그대로 둔다,
  /// 2026-11-25 사용 테스트 S29: 예산 '~1만원'에 맞는 식당이 없어서 식사 칸이 통째로 빠졌다)
  static Map<String, List<GroupPoolPlace>> cleanPool(
    Map<String, List<GroupPoolPlace>> pool,
    Map<String, MemberTaste> tastes,
  ) {
    final out = <String, List<GroupPoolPlace>>{};
    for (final e in pool.entries) {
      final allowed = [
        for (final p in e.value)
          if (blockedReason(p, tastes, budget: false) == null) p,
      ];
      final inBudget = [for (final p in allowed) if (!overBudget(p)) p];
      out[e.key] = inBudget.isNotEmpty ? inBudget : allowed;
    }
    return out;
  }

  // ── 한 칸 바꾸기에서 보여 줄 곳 ──

  /// [userId]에게 칸마다 먼저 보여 줄 바꿀 곳 (칸 → 최대 [count]곳, 2026-12-03 새 규칙 ⑥).
  /// 칸마다 모아 둔 후보([pool])에서 [rankOptions]로 고른다. 모자라면 화면이 근처에서 더 찾는다.
  static Map<String, List<GroupPoolPlace>> backupsFor({
    required String userId,
    required List<GroupPoolPlace> course,
    required Map<String, List<GroupPoolPlace>> pool,
    required Map<String, MemberTaste> tastes,
    required TravelRule rule,
    int count = backupCount,
  }) =>
      {
        for (var k = 0; k < course.length; k++)
          course[k].slot: rankOptions(
            userId: userId,
            course: course,
            index: k,
            options: pool[course[k].slot] ?? const [],
            tastes: tastes,
            rule: rule,
          ).take(count).toList(),
      };

  /// [options] 중 [course]의 [index]번 칸을 바꿀 수 있는 곳을 [userId]에게 맞는 순으로.
  /// - 그 칸만 바꿨을 때 앞뒤 장소와 이동 규칙의 85% 안 ([walkableAround])
  /// - 꼭 지킬 조건([blockedReason])에 걸리지 않는 곳
  /// - 순서: 그 칸만 바꾼 코스에서 이 사람의 만족도 → 칸 안 순위
  /// 다른 친구에게 덜 맞는 곳도 빼지 않는다. 누구의 취향 표시도 그 칸의 주인이 아니고, 반영할지는 마감에 모두의 만족도로 정한다.
  /// 식사 칸은 음식 종류가 달라도 된다 (일식 → 한식). 코스에 이미 있는 곳·같은 곳은 한 번만.
  static List<GroupPoolPlace> rankOptions({
    required String userId,
    required List<GroupPoolPlace> course,
    required int index,
    required List<GroupPoolPlace> options,
    required Map<String, MemberTaste> tastes,
    required TravelRule rule,
  }) {
    if (index < 0 || index >= course.length) return const [];
    final scored = <(GroupPoolPlace, double, int)>[];
    for (final raw in options) {
      // 한강공원은 앞 장소(1번이면 만나는 곳)에서 가장 가까운 지점으로 ([atNearestPoint])
      final option = atNearestPoint(raw, index == 0 ? rule.meeting : coordOf(course[index - 1]));
      if (course.any((p) => samePlace(p, option))) continue;
      if (scored.any((s) => samePlace(s.$1, option))) continue;
      final next = replaced(course, index, option);
      if (!walkableAround(next, [index], rule)) continue;
      if (blockedReason(option, tastes, current: course[index]) != null) continue;
      scored.add((option, satisfactionOf(next, tastes)[userId] ?? 0, scored.length));
    }
    // 나에게 맞는 순 → 칸 안 순위 → 받은 순서 (새로 찾은 곳은 찾은 순서가 좋은 순이다)
    scored.sort((a, b) {
      final byFit = (b.$2 * 1e6).round().compareTo((a.$2 * 1e6).round());
      if (byFit != 0) return byFit;
      final byRank = a.$1.rank.compareTo(b.$1.rank);
      return byRank != 0 ? byRank : a.$3.compareTo(b.$3);
    });
    return [for (final s in scored) s.$1];
  }

  /// [slot]을 [place]로 바꿀 수 있는지 미리 본다 (말로 찾은 곳을 고를 때).
  /// 괜찮으면 null, 아니면 [GroupOpinionResult.unchanged]·[GroupOpinionResult.travel]·[GroupOpinionResult.blocked]
  static String? previewChange({
    required List<GroupPoolPlace> course,
    required String slot,
    required GroupPoolPlace place,
    required Map<String, MemberTaste> tastes,
    required TravelRule rule,
  }) {
    final k = course.indexWhere((p) => p.slot == slot);
    if (k < 0 || course.any((p) => samePlace(p, place))) return GroupOpinionResult.unchanged;
    if (!walkableAround(replaced(course, k, place), [k], rule)) return GroupOpinionResult.travel;
    if (blockedReason(place, tastes, current: course[k]) != null) return GroupOpinionResult.blocked;
    return null;
  }

  /// 혼자 [index]번 칸을 [place]로 바꾸자고 하면 마감에 반영될 만한지 (다른 의견이 없다고 보고 미리 본다).
  /// [merge]와 같은 기준: 바꾼 코스가 처음 코스보다 모두의 만족도로 낫거나 같으면 true (같으면 반영한 의견 수로 앞선다).
  /// 화면은 false인 곳을 빼지 않고 '다른 친구에게는 덜 맞아서 반영되지 않을 수 있어요'라고만 알린다.
  static bool wouldApply({
    required List<GroupPoolPlace> course,
    required int index,
    required GroupPoolPlace place,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
  }) {
    if (index < 0 || index >= course.length) return false;
    final base = mergeKey(course, satisfactionOf(course, tastes), reflected: 0, honoreeId: honoreeId);
    final next = replaced(course, index, place);
    return compareKeys(mergeKey(next, satisfactionOf(next, tastes), reflected: 1, honoreeId: honoreeId), base) < 0;
  }

  // ── 한 번에 합치기 ──

  /// 바꾸자는 의견을 한 번에 합친다 (2026-12-03 새 규칙 ⑦).
  /// 1. 의견을 칸마다 정리한다. 같은 곳으로 바꾸자는 의견은 하나로 묶는다. 코스에 없는 칸·이미 있는 곳은 '바꿀 것 없음',
  ///    꼭 지킬 조건에 걸리는 곳은 '조건'으로 뺀다.
  /// 2. 처음 코스를 기준으로, 칸마다 '그대로' 또는 바꾸자는 곳 하나를 넣은 모든 조합을 만든다 ([mergePlans]).
  ///    다른 칸의 의견끼리도 함께 견준다. 바뀐 곳 앞뒤가 이동 규칙의 85%를 넘는 조합은 뺀다.
  /// 3. [mergeKey] 순서로 가장 나은 조합을 고른다 (0.5 미만 → 최저 → 평균 → 반영한 의견 수). 먼저 낸 순서는 보지 않는다.
  ///    만족도는 모두 설문으로 짐작한 그대로다 (바꾸자고 한 사람도, [satisfactionOf]). 바꾸자는 뜻은 4번으로 센다.
  ///    누가 0.5 아래라는 이유만으로 모든 바꾸기를 막지 않는다: 전체가 나아지는 바꾸기는 받는다.
  ///    나아지는 조합이 없으면 처음 코스 그대로.
  /// [rejected]: 실제 길로 확인해서 넘은 조합 ([MergePlan.signature]). 건너뛰고 다음으로 나은 조합을 고른다.
  /// [keepDraft]: 실제 길 확인을 여러 번 넘어서 처음 코스로 정할 때
  static MergeOutcome merge({
    required List<GroupPoolPlace> draft,
    required List<GroupOpinion> opinions,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required TravelRule rule,
    Set<String> rejected = const {},
    bool keepDraft = false,
  }) {
    final results = <String, GroupOpinionResult>{};
    final wishes = <int, List<AppliedChange>>{};
    GroupOpinionResult resultOf(GroupOpinion o, String outcome) {
      final k = draft.indexWhere((p) => p.slot == o.slot);
      return GroupOpinionResult(
        userId: o.userId,
        slot: o.slot,
        from: k < 0 ? '' : draft[k].name,
        to: o.place!.name,
        outcome: outcome,
      );
    }

    for (final o in opinions) {
      if (!o.isChange) continue;
      final to = o.place!;
      final k = draft.indexWhere((p) => p.slot == o.slot);
      if (k < 0 || draft.any((p) => samePlace(p, to))) {
        results[o.userId] = resultOf(o, GroupOpinionResult.unchanged);
        continue;
      }
      if (blockedReason(to, tastes, current: draft[k]) != null) {
        results[o.userId] = resultOf(o, GroupOpinionResult.blocked);
        continue;
      }
      final list = wishes.putIfAbsent(k, () => []);
      final same = list.indexWhere((w) => samePlace(w.place, to));
      if (same >= 0) {
        list[same] = (slot: list[same].slot, place: list[same].place, by: [...list[same].by, o.userId]);
      } else {
        list.add((slot: o.slot, place: to, by: [o.userId]));
      }
    }

    final plans = mergePlans(draft: draft, wishes: wishes, tastes: tastes, honoreeId: honoreeId, rule: rule);
    final baseline = plans.firstWhere((p) => p.applied.isEmpty);
    final chosen =
        keepDraft ? baseline : plans.firstWhere((p) => p.applied.isEmpty || !rejected.contains(p.signature));

    bool contains(MergePlan plan, String slot, GroupPoolPlace place) =>
        plan.applied.any((c) => c.slot == slot && samePlace(c.place, place));
    // 고른 조합에 이 바꾸기 하나만 더 넣은 조합 (앞뒤 장소와 너무 멀어지면 [plans]에 없다)
    MergePlan? withAlso(String slot, GroupPoolPlace place) => plans
        .where((p) =>
            p.applied.length == chosen.applied.length + 1 &&
            contains(p, slot, place) &&
            chosen.applied.every((c) => contains(p, c.slot, c.place)))
        .firstOrNull;
    for (final o in opinions) {
      if (!o.isChange || results.containsKey(o.userId)) continue;
      final k = draft.indexWhere((p) => p.slot == o.slot);
      final to = o.place!;
      final String outcome;
      if (contains(chosen, o.slot, to)) {
        outcome = GroupOpinionResult.applied;
      } else if (!samePlace(chosen.course[k], draft[k])) {
        // 같은 칸을 다른 곳으로 바꾸는 쪽이 모두에게 더 나았다
        outcome = GroupOpinionResult.conflict;
      } else {
        final also = withAlso(o.slot, to);
        // 합친 코스에 넣으면 앞뒤 장소와 너무 멀거나, 넣으려 했지만 실제 길로 재 보니 기준을 넘었다
        // (실제 길 확인이 여러 번 넘어서 처음 코스로 정한 때도 이동 때문이다)
        outcome = keepDraft || also == null || rejected.contains(also.signature)
            ? GroupOpinionResult.travel
            : GroupOpinionResult.notBetter;
      }
      results[o.userId] = resultOf(o, outcome);
    }
    return (course: chosen.course, applied: chosen.applied, results: results, signature: chosen.signature);
  }

  /// [merge]로 고른 조합의 바뀐 곳 앞뒤 구간을 실제 길([checkLegs], 앱은 TMAP)로 확인하면서 합친다.
  /// 넘으면 그 조합을 빼고 다음으로 나은 조합을 고르고, [tries]번 넘으면 처음 코스로 정한다 (길찾기를 끝없이 부르지 않게).
  /// [checkLegs]가 실패(예외)하면 직선 어림(이동 기준의 85%)으로 이미 확인한 조합이라 그대로 쓴다: 길찾기가 안 돼도 확정은 멈추지 않는다.
  /// [checkLegs]: (코스, 잴 구간: j번은 j-1번 → j번, 0번은 만나는 곳 → 1번) → 모두 기준 안이면 true
  static Future<MergeOutcome> mergeChecked({
    required List<GroupPoolPlace> draft,
    required List<GroupOpinion> opinions,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required TravelRule rule,
    required Future<bool> Function(List<GroupPoolPlace> course, Set<int> legs) checkLegs,
    int tries = 4,
    void Function(String message)? log,
  }) async {
    final rejected = <String>{};
    for (var attempt = 0;; attempt++) {
      final merged = merge(
        draft: draft,
        opinions: opinions,
        tastes: tastes,
        honoreeId: honoreeId,
        rule: rule,
        rejected: rejected,
        keepDraft: attempt >= tries,
      );
      if (merged.applied.isEmpty) return merged;
      final legs = <int>{
        for (var i = 0; i < merged.course.length; i++)
          if (!samePlace(merged.course[i], draft[i])) ...[i, i + 1],
      };
      try {
        if (await checkLegs(merged.course, legs)) return merged;
      } catch (e) {
        log?.call('실제 길 확인 실패, 직선 어림으로 정함: $e');
        return merged;
      }
      // 실제 길로는 기준을 넘는다: 이 조합을 빼고 다음으로 나은 조합을 고른다
      log?.call('실제 길로 기준을 넘어서 다음 조합으로: ${merged.signature}');
      rejected.add(merged.signature);
    }
  }

  /// 처음 코스([draft])에 칸마다 '그대로' 또는 바꾸자는 곳([wishes]: 칸 번호 → 바꾸자는 곳들) 하나를 넣은 모든 조합을
  /// 좋은 순으로 ([mergeKey], 같으면 [MergePlan.signature] 순). 바뀐 곳 앞뒤가 이동 규칙의 85%를 넘거나
  /// 같은 곳이 두 칸에 들어가는 조합은 뺀다. 처음 코스(바꾸기 없음)는 늘 들어 있다.
  /// 의견이 6개여도 조합은 많아야 수십 개라 모두 견준다.
  static List<MergePlan> mergePlans({
    required List<GroupPoolPlace> draft,
    required Map<int, List<AppliedChange>> wishes,
    required Map<String, MemberTaste> tastes,
    String? honoreeId,
    required TravelRule rule,
  }) {
    final slots = wishes.keys.where((k) => k >= 0 && k < draft.length).toList()..sort();
    final plans = <MergePlan>[];
    void walk(int i, List<GroupPoolPlace> course, List<AppliedChange> applied, List<int> changed) {
      if (i == slots.length) {
        if (applied.isNotEmpty) {
          for (var a = 0; a < course.length; a++) {
            for (var b = a + 1; b < course.length; b++) {
              if (samePlace(course[a], course[b])) return;
            }
          }
          if (!walkableAround(course, changed, rule)) return;
        }
        final sat = satisfactionOf(course, tastes);
        final reflected = applied.fold<int>(0, (t, c) => t + c.by.length);
        plans.add((
          course: course,
          applied: applied,
          satisfaction: sat,
          key: mergeKey(course, sat, reflected: reflected, honoreeId: honoreeId, meeting: rule.meeting),
          signature: [for (final c in applied) '${c.slot}=${_keyOf(c.place)}'].join('|'),
        ));
        return;
      }
      final k = slots[i];
      walk(i + 1, course, applied, changed); // 이 칸은 그대로
      for (final w in wishes[k]!) {
        walk(i + 1, replaced(course, k, w.place), [...applied, w], [...changed, k]);
      }
    }

    walk(0, List<GroupPoolPlace>.unmodifiable(draft), const [], const []);
    plans.sort((a, b) {
      final byKey = compareKeys(a.key, b.key);
      return byKey != 0 ? byKey : a.signature.compareTo(b.signature);
    });
    return plans;
  }

  /// [draft]에 [changes]를 차례로 넣은 코스 (칸이 없는 바꾸기는 건너뛴다)
  static List<GroupPoolPlace> applyChanges(List<GroupPoolPlace> draft, List<AppliedChange> changes) {
    var course = List.of(draft);
    for (final c in changes) {
      final k = course.indexWhere((p) => p.slot == c.slot);
      if (k >= 0) course = replaced(course, k, c.place);
    }
    return course;
  }

  /// 장소 좌표 (모르면 null)
  static (double, double)? coordOf(GroupPoolPlace p) => p.hasCoord ? (p.x, p.y) : null;

  /// 한강공원 후보([option])를 [from](앞 장소, 1번이면 만나는 곳)에서 가장 가까운 그 공원 지점으로 옮긴 곳 (2026-12-07).
  /// 한강공원은 강을 따라 2~7km씩 길어서, 후보로 넣을 때 잡은 지점(찾은 곳에서 가장 가까운 지점)이 앞 장소에서는 멀 수 있다
  /// (바뀐 설문 반영 확인 G3: 카페 볼베르에서 망원역 기준 지점까지 1,054m라 장소 사이 기준 1,000m를 넘었는데,
  /// 볼베르에서 가장 가까운 지점은 821m). 혼자 코스·모임 3-2단계와 같은 '앞 장소에서 가장 가까운 지점'
  /// (docs/specs/course_rules.md 한강공원). 목록의 한강공원이 아니거나(나들목 등) 탈것으로 가는 곳이면 그대로.
  static GroupPoolPlace atNearestPoint(GroupPoolPlace option, (double, double)? from) {
    if (from == null || option.ride || !option.hasCoord) return option;
    final park = HanRiverParks.parkOf(option.name, id: option.placeId);
    if (park == null) return option;
    final spot = HanRiverParks.nearest(from, parks: [park]);
    if (spot == null || (spot.at.$1 == option.x && spot.at.$2 == option.y)) return option;
    return GroupRecommendService.poolPlaceOf(
      option.slot,
      HanRiverParks.placeOf(spot),
      option.verified,
      rank: option.rank,
      ride: option.ride,
    );
  }

  /// [course]의 [index]번 칸만 [place]로 바꾼 코스
  static List<GroupPoolPlace> replaced(List<GroupPoolPlace> course, int index, GroupPoolPlace place) => [
        for (var i = 0; i < course.length; i++) i == index ? place : course[i],
      ];

  /// 같은 장소인지 (카카오 id, 없으면 이름)
  static bool samePlace(GroupPoolPlace a, GroupPoolPlace b) => _keyOf(a) == _keyOf(b);

  static String _keyOf(GroupPoolPlace p) => p.placeId.isNotEmpty ? p.placeId : p.name;

  // ── 취향 표시 ──

  /// 이 장소가 [taste]의 무엇을 반영했는지 (카드의 '내 취향 반영 · 일식', 2026-12-03 새 규칙 ⑤). 없으면 빈 목록, 많아야 2개.
  /// 식사는 고른 음식, 활동은 고른 활동, 그리고 그 칸에서 맞는 자리 조건 (만족도의 '맞음'과 같은 기준).
  /// 표시일 뿐 그 칸의 주인이라는 뜻이 아니다: 한 곳에 여러 사람이 표시될 수 있고, 다른 친구가 그 칸을 바꾸자고 해도 막지 않는다.
  static List<String> tasteMarks(MemberTaste taste, GroupPoolPlace place) {
    final out = <String>[];
    if (place.slot == '식사') {
      final food = GroupRecommendService.matchedFood(taste.foods, place.categoryName, place.name);
      if (food != null) out.add(food);
    } else if (place.slot == '활동') {
      // 고른 그대로 본다 ('잠깐' 하위인 셀프사진관을 고른 사람에게 타로카페는 반영이 아니다. 2026-12-07 사용자 요청,
      // 만족도 [GroupRecommendService.activityFit]와 같은 기준)
      final activity = taste.activities
          .where((a) => ActivityCatalog.matchesValue(a, place.categoryName, place.name))
          .firstOrNull;
      if (activity != null) out.add(activity);
    }
    for (final label in GroupRecommendService.matchedConditions(taste, stopOf(place))) {
      if (!out.contains(label)) out.add(label);
    }
    return out.take(2).toList();
  }

  /// 코스의 장소마다 사람마다 취향 표시 (칸 순서대로, userId → 표시). 표시가 없는 사람은 뺀다.
  static List<Map<String, List<String>>> marksFor(List<GroupPoolPlace> course, Map<String, MemberTaste> tastes) => [
        for (final p in course)
          {
            for (final e in tastes.entries)
              if (tasteMarks(e.value, p) case final marks when marks.isNotEmpty) e.key: marks,
          },
      ];

  // ── 저장 (Firestore 참여자 전용 문서) ──

  static Map<String, dynamic> tasteToMap(MemberTaste t) => {
        'foods': t.foods,
        'conditions': t.conditions,
        'activities': t.activities,
        'avoid': t.avoid,
        'dietary': t.dietary,
        'strictDietary': t.strictDietary,
        'dislikes': t.dislikes,
        'slotRanks': t.slotRanks,
      };

  static MemberTaste tasteFromMap(Object? raw) {
    final map = raw is Map ? raw : const {};
    List<String> list(String key) => [for (final v in (map[key] as List<dynamic>? ?? const [])) v.toString()];
    return MemberTaste(
      foods: list('foods'),
      conditions: list('conditions'),
      activities: list('activities'),
      avoid: list('avoid'),
      dietary: list('dietary'),
      // 2026-12-07 전에 만든 모임은 없다 (주메뉴만 피하기)
      strictDietary: list('strictDietary'),
      dislikes: list('dislikes'),
      // 2026-12-09 전에 만든 모임은 없다 (칸마다 같은 무게)
      slotRanks: list('slotRanks'),
    );
  }
}

/// 의견 받기에 쓰는 계산 재료 (Firestore group_sessions/{id}/private/consensus, 참여자만 읽고 쓴다. firestore.rules).
/// 취향에는 못 먹는 것·피할 것이 들어 있어서, 로그인한 누구나 읽을 수 있는 모임 문서에는 두지 않는다.
/// - [round]: 어느 코스(모임의 round)의 재료인지
/// - [pool]: 칸마다 모은 확인된 후보 (바꿀 곳을 먼저 고르는 곳)
/// - [draft]: 처음 코스 (칸 순서대로)
/// - [tastes]: 설문을 낸 사람마다 취향 (설문 + 메모에서 읽은 것)
/// - [budget]: 모두의 예산 중 가장 낮은 것 ('말로 바꾸기'·근처에서 더 찾기로 새로 찾을 때도 지킨다). 없으면 null
class GroupConsensusState {
  final int round;
  final List<String> order;
  final Map<String, List<GroupPoolPlace>> pool;
  final List<GroupPoolPlace> draft;
  final Map<String, MemberTaste> tastes;
  final TravelRule rule;
  final int maxWalkMinutes;
  final String? budget;

  const GroupConsensusState({
    required this.round,
    required this.order,
    required this.pool,
    required this.draft,
    required this.tastes,
    required this.rule,
    required this.maxWalkMinutes,
    this.budget,
  });

  Map<String, dynamic> toMap() => {
        'round': round,
        'order': order,
        'pool': {
          for (final e in pool.entries) e.key: [for (final p in e.value) p.toMap()],
        },
        'draft': [for (final p in draft) p.toMap()],
        'tastes': {for (final e in tastes.entries) e.key: GroupConsensus.tasteToMap(e.value)},
        'hopMeters': rule.hopMeters,
        'firstMeters': rule.firstMeters,
        'meetingX': rule.meeting?.$1,
        'meetingY': rule.meeting?.$2,
        'maxWalkMinutes': maxWalkMinutes,
        'budget': budget,
      };

  /// 모양이 맞지 않으면 null
  static GroupConsensusState? fromMap(Map<String, dynamic>? map) {
    if (map == null) return null;
    List<GroupPoolPlace> places(Object? raw) => [
          for (final p in (raw as List<dynamic>? ?? const []))
            if (p is Map) GroupPoolPlace.fromMap(Map<String, dynamic>.from(p)),
        ];
    final rawPool = map['pool'];
    final rawTastes = map['tastes'];
    final x = (map['meetingX'] as num?)?.toDouble();
    final y = (map['meetingY'] as num?)?.toDouble();
    final draft = places(map['draft']);
    if (draft.isEmpty) return null;
    return GroupConsensusState(
      round: (map['round'] as num?)?.toInt() ?? 0,
      order: [for (final s in (map['order'] as List<dynamic>? ?? const [])) s.toString()],
      pool: {
        if (rawPool is Map)
          for (final e in rawPool.entries) e.key.toString(): places(e.value),
      },
      draft: draft,
      tastes: {
        if (rawTastes is Map)
          for (final e in rawTastes.entries) e.key.toString(): GroupConsensus.tasteFromMap(e.value),
      },
      rule: (
        hopMeters: (map['hopMeters'] as num?)?.toInt() ?? 1000,
        firstMeters: (map['firstMeters'] as num?)?.toInt() ?? 1000,
        meeting: x == null || y == null ? null : (x, y),
      ),
      maxWalkMinutes: (map['maxWalkMinutes'] as num?)?.toInt() ?? 20,
      budget: map['budget']?.toString(),
    );
  }
}
