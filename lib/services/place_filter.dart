import 'course_api_service.dart';
import 'google_places_service.dart';
import 'kakao_local_service.dart';

/// 탐색 검색 결과의 정렬·필터 (docs/specs/explore_search.md)
/// 어떤 검색어(카페·갈비·공원…)든 똑같이 쓰도록, 가게 종류와 상관없는 정보로만 거른다.
/// 정보가 없는 곳(공원의 영업시간 등)은 그 필터에서 빼지 않고 뒤로 보낸다. (평점 필터만 예외)

enum PlaceSort {
  near('가까운'),
  reviews('리뷰 많은'),
  trending('요즘 뜨는'),
  rating('평점 높은');

  final String label;
  const PlaceSort(this.label);
}

class PlaceFilter {
  final PlaceSort sort;

  /// 영업 중인 곳만 (기준 시각은 [openAt], 없으면 지금)
  final bool openOnly;

  /// '시간 정하기'로 고른 시각 (약속 시간에 여는 곳). null이면 지금
  final DateTime? openAt;

  /// 평점 이상만 (null이면 전체)
  final double? minRating;

  /// 걸어서 몇 분 안만 (null이면 전체)
  final int? maxWalkMinutes;

  const PlaceFilter({
    this.sort = PlaceSort.near,
    this.openOnly = false,
    this.openAt,
    this.minRating,
    this.maxWalkMinutes,
  });

  static const none = PlaceFilter();

  bool get isEmpty => openOnly == false && minRating == null && maxWalkMinutes == null;

  PlaceFilter copyWith({
    PlaceSort? sort,
    bool? openOnly,
    DateTime? Function()? openAt,
    double? Function()? minRating,
    int? Function()? maxWalkMinutes,
  }) =>
      PlaceFilter(
        sort: sort ?? this.sort,
        openOnly: openOnly ?? this.openOnly,
        openAt: openAt != null ? openAt() : this.openAt,
        minRating: minRating != null ? minRating() : this.minRating,
        maxWalkMinutes: maxWalkMinutes != null ? maxWalkMinutes() : this.maxWalkMinutes,
      );

  /// 켠 조건을 사람 말로 (예: ["영업 중", "평점 4.0+", "걸어서 10분"])
  List<String> labels() => [
        if (openOnly) openAt == null ? '영업 중' : '${timeLabel(openAt!)} 영업',
        if (minRating != null) '평점 ${minRating!.toStringAsFixed(1)}+',
        if (maxWalkMinutes != null) '걸어서 $maxWalkMinutes분',
      ];

  /// "11/15(토) 18:00"
  static String timeLabel(DateTime t) =>
      '${t.month}/${t.day}(${const ['월', '화', '수', '목', '금', '토', '일'][t.weekday - 1]}) '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// 검색 결과 한 곳과 붙인 정보. [info]·[recentPosts]는 조회가 끝나기 전엔 null.
class PlaceRow {
  final KakaoPlace place;
  final GooglePlace? info;

  /// 최근 90일 블로그 글 수 (모르면 null)
  final int? recentPosts;

  /// 정보 조회가 끝났는지 (끝났는데 info가 null이면 Google에 없는 곳)
  final bool checked;

  const PlaceRow({required this.place, this.info, this.recentPosts, this.checked = false});

  /// 기준 위치에서 걸어서 몇 분 (위치 없이 검색했으면 null)
  int? get walkMinutes => place.distance > 0 ? CourseApiService.walkMinutesFor(place.distance.toDouble()) : null;

  /// 평점을 믿을 만한지 (리뷰 5개 이상)
  double? get rating => info?.rating != null && info!.userRatingCount >= 5 ? info!.rating : null;
}

/// 영업 상태
enum OpenState { open, closingSoon, closed, unknown }

/// [time]의 영업 상태와 닫는 시각(분, 0~1439). 영업시간 정보가 없으면 unknown.
/// 1시간 안에 닫으면 closingSoon.
(OpenState, int?) openStateAt(GooglePlace? info, DateTime time) {
  final periods = info?.openPeriods;
  if (periods == null || periods.isEmpty) return (OpenState.unknown, null);

  const week = 7 * 24 * 60;
  final at = (time.weekday % 7) * 24 * 60 + time.hour * 60 + time.minute;
  for (final (openDay, openMin, closeDay, closeMin) in periods) {
    if (closeDay == null || closeMin == null) return (OpenState.open, null); // 24시간
    final open = openDay * 24 * 60 + openMin;
    var close = closeDay * 24 * 60 + closeMin;
    if (close <= open) close += week;
    for (final t in [at, at + week]) {
      if (t >= open && t < close) {
        final left = close - t;
        return (left <= 60 ? OpenState.closingSoon : OpenState.open, close % (24 * 60));
      }
    }
  }
  return (OpenState.closed, null);
}

/// 카드에 쓸 영업 문구. [chosen]: '시간 정하기'로 고른 시각 기준인지
String openLabel(OpenState state, int? closeMinute, {bool chosen = false}) {
  String hhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  return switch (state) {
    OpenState.open => chosen ? '그 시간 영업' : '영업 중',
    OpenState.closingSoon => closeMinute == null ? '곧 마감' : '${hhmm(closeMinute)} 마감',
    OpenState.closed => chosen ? '그 시간 영업 안 함' : '영업 종료',
    OpenState.unknown => '영업시간 정보 없음',
  };
}

/// '요즘 뜨는' 배지: 최근 90일 글이 이 수 이상
const int trendingPosts = 10;

/// 필터를 적용하고 정렬한다. [now]: 지금 시각 (테스트용)
List<PlaceRow> applyPlaceFilter(List<PlaceRow> rows, PlaceFilter filter, DateTime now) {
  final at = filter.openAt ?? now;
  OpenState state(PlaceRow r) => openStateAt(r.info, at).$1;

  final kept = rows.where((r) {
    if (filter.openOnly && state(r) == OpenState.closed) return false;
    if (filter.minRating != null && (r.rating == null || r.rating! < filter.minRating!)) return false;
    final walk = r.walkMinutes;
    if (filter.maxWalkMinutes != null && walk != null && walk > filter.maxWalkMinutes!) return false;
    return true;
  }).toList();

  int byNumber(num? a, num? b) => (b ?? -1).compareTo(a ?? -1); // 큰 순, 모르면 뒤로
  final order = {for (var i = 0; i < kept.length; i++) kept[i]: i};
  int compare(PlaceRow a, PlaceRow b) {
    // 영업 중만 볼 때는 영업시간 모르는 곳을 뒤로
    if (filter.openOnly) {
      final ua = state(a) == OpenState.unknown, ub = state(b) == OpenState.unknown;
      if (ua != ub) return ua ? 1 : -1;
    }
    final c = switch (filter.sort) {
      PlaceSort.near => (a.place.distance <= 0 ? 1 << 30 : a.place.distance)
          .compareTo(b.place.distance <= 0 ? 1 << 30 : b.place.distance),
      PlaceSort.reviews => byNumber(a.info?.userRatingCount, b.info?.userRatingCount),
      PlaceSort.trending => byNumber(a.recentPosts, b.recentPosts),
      PlaceSort.rating => byNumber(a.rating, b.rating),
    };
    return c != 0 ? c : order[a]!.compareTo(order[b]!); // 같으면 검색 순서
  }

  return kept..sort(compare);
}
