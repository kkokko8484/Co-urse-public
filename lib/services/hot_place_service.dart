import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/models.dart';
import '../utils/kst.dart';
import 'course_api_service.dart';

/// 홈 '요즘 뜨는 곳' (docs/specs/home_hot_places.md)
/// 서버 함수(functions/hotplaces.js hotPlacesDaily)가 매일 새벽 동네 1~2곳씩 돌아가며 다시 세서
/// `hot_places/{동네 코드}`에 저장해 둔다. 앱은 동네 문서(10개 안팎)를 모두 읽고,
/// 기준 위치에서 가장 가까운 동네를 먼저 보여 준다. (카카오·구글 키는 서버에만 쓴다)
///
/// 동네 하나에 두 층이 있다.
/// - 요즘 뜨는 곳 [HotArea.rising]: 최근 4주 블로그 글이 평소보다 늘었고, 구글 리뷰로도 확인된 곳.
///   구글 확인을 자동 통과했거나(auto) 팀원이 확인한(approved) 곳만 보여 준다.
/// - 많이 찾아가는 곳 [HotArea.popular]: 관광공사 '운전자 음식점 검색 순위'(T맵)에서 체인을 뺀 곳.

/// 요즘 뜨는 가게 하나 (서버가 저장한 모양 그대로)
class HotPlace {
  final String kakaoId;
  final String name;

  /// 카카오 업종의 마지막 단계 (예: "디저트카페")
  final String category;

  /// '카페' 또는 '음식점'
  final String group;
  final String address;
  final String roadAddress;
  final String phone;
  final String placeUrl;
  final double lat;
  final double lng;

  /// 최근 4주 블로그 글 수 (가게 이름이 든 글, 협찬 표시가 보이는 글 제외)
  final int recent;

  /// 그 전 8주(28~84일 전) 글 수
  final int prior;

  /// 최근 4주 ÷ 평소(그 전 8주의 4주 평균). 평소 글이 없으면 null
  final double? ratio;

  /// 최근에 처음 글이 올라오기 시작한 가게
  final bool isNew;

  /// 주별 글 수 12주 (오래된 주 → 이번 주)
  final List<int> weekly;

  /// 최근 4주 글 중 가장 많이 몰린 7일의 비율 (0~1)
  final double burst;

  /// 센 글 중 동네 이름이 같이 나온 비율 (0~1)
  final double strictShare;

  /// 본문에 협찬 문구('제공받아' 등)가 있는 글의 비율. 확인하지 않았으면 null
  final double? sponsoredShare;

  /// 같은 이름 매장 수 (전국)
  final int branches;

  /// Google 장소 id (약관상 id만 저장한다. 평점·리뷰 수는 볼 때마다 가져온다)
  final String? googlePlaceId;

  /// auto(구글 확인 자동 통과) / pending(사람 확인 대기) / approved(팀원 확인) / rejected
  final String review;

  /// 사람 확인으로 간 이유 (예: '구글 리뷰가 적어요')
  final List<String> reasons;

  const HotPlace({
    required this.kakaoId,
    required this.name,
    required this.category,
    required this.group,
    required this.address,
    required this.roadAddress,
    required this.phone,
    required this.placeUrl,
    required this.lat,
    required this.lng,
    required this.recent,
    required this.prior,
    required this.ratio,
    required this.isNew,
    required this.weekly,
    required this.burst,
    required this.strictShare,
    required this.sponsoredShare,
    required this.branches,
    required this.googlePlaceId,
    required this.review,
    required this.reasons,
  });

  /// 홈에 보여도 되는 곳 (구글 확인 자동 통과 또는 팀원 확인)
  bool get visible => review == 'auto' || review == 'approved';

  // 서버(functions/hotplaces.js RULES)가 사람 확인으로 보내는 기준. 시트의 '이렇게 확인했어요' 줄에 쓴다.
  // 2026-11-24 버그 점검 L20: 팀원 확인으로 통과한 곳은 이 기준을 넘었을 수 있어서 실제 값을 보고 문구를 고른다.
  static const double maxBurst = 0.6;
  static const double maxSponsoredShare = 0.3;
  static const int minGoogleReviews = 30;

  /// 최근 4주 글의 60% 이상이 한 주(7일)에 몰렸는지
  bool get bursty => burst >= maxBurst || reasons.contains('한 주에 몰렸어요');

  /// 본문에 협찬 문구가 있는 글이 30% 이상인지 (확인하지 못했으면 false)
  bool get manySponsored =>
      (sponsoredShare ?? 0) >= maxSponsoredShare || reasons.contains('협찬 문구가 많아요');

  /// 카드 알약용 짧은 업종: 카카오 업종의 쉼표 앞 (예: '돈까스,우동' → '돈까스')
  String get shortCategory => category.split(',').first.trim();

  /// 평소(그 전 8주의 4주 평균) 글 수
  double get usual => prior / 2;

  /// 카드의 알약 글자: '평소의 7.1배' / '새로 생긴 곳'
  String get trendLabel {
    final r = ratio;
    if (isNew || r == null) return '새로 생긴 곳';
    return '평소의 ${r.toStringAsFixed(1)}배';
  }

  /// 만날 곳으로 쓸 위치
  SelectedLocation get location => SelectedLocation(
        displayName: name,
        address: roadAddress.isNotEmpty ? roadAddress : address,
        x: lng,
        y: lat,
      );

  /// '이 장소로 코스 짜기': 이 가게를 코스 1번 장소로 넣는다.
  StartPlace toStartPlace() => StartPlace(
        id: kakaoId,
        name: name,
        // 코스 화면은 마지막 '>' 뒤를 업종 글자로 쓴다.
        categoryName: '${group == '카페' ? '음식점 > 카페' : '음식점'} > $category',
        categoryGroupCode: group == '카페' ? 'CE7' : 'FD6',
        addressName: address,
        roadAddressName: roadAddress,
        phone: phone,
        placeUrl: placeUrl,
        x: lng,
        y: lat,
        note: '요즘 뜨는 곳 · 최근 4주 블로그 글 $recent개',
      );

  /// 서버가 저장한 항목 하나. 이름·좌표가 없으면 null.
  static HotPlace? fromMap(Map<String, dynamic> map) {
    final name = map['name']?.toString().trim() ?? '';
    final lat = (map['lat'] as num?)?.toDouble();
    final lng = (map['lng'] as num?)?.toDouble();
    if (name.isEmpty || lat == null || lng == null) return null;
    final weekly = (map['weekly'] as List?)?.map((e) => (e as num?)?.toInt() ?? 0).toList() ?? const <int>[];
    final googleId = map['googlePlaceId']?.toString().trim() ?? '';
    return HotPlace(
      kakaoId: map['kakaoId']?.toString() ?? '',
      name: name,
      category: map['category']?.toString() ?? '',
      group: map['group']?.toString() ?? '',
      address: map['address']?.toString() ?? '',
      roadAddress: map['roadAddress']?.toString() ?? '',
      phone: map['phone']?.toString() ?? '',
      placeUrl: map['placeUrl']?.toString() ?? '',
      lat: lat,
      lng: lng,
      recent: (map['recent'] as num?)?.toInt() ?? 0,
      prior: (map['prior'] as num?)?.toInt() ?? 0,
      ratio: (map['ratio'] as num?)?.toDouble(),
      isNew: map['isNew'] == true,
      weekly: weekly,
      burst: (map['burst'] as num?)?.toDouble() ?? 0,
      strictShare: (map['strictShare'] as num?)?.toDouble() ?? 0,
      sponsoredShare: (map['sponsoredShare'] as num?)?.toDouble(),
      branches: (map['branches'] as num?)?.toInt() ?? 0,
      googlePlaceId: googleId.isEmpty ? null : googleId,
      review: map['review']?.toString() ?? 'pending',
      reasons: (map['reasons'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[],
    );
  }
}

/// 많이 찾아가는 곳 하나 (관광공사 운전자 음식점 검색 순위, 체인 제외)
class PopularPlace {
  final String name;
  final String kakaoId;
  final String category;
  final String address;
  final String roadAddress;
  final String placeUrl;
  final double lat;
  final double lng;

  /// 구 안 현지인 순위 (10위 밖이면 null)
  final int? localRank;

  /// 구 안 외지인 순위 (10위 밖이면 null)
  final int? visitorRank;

  const PopularPlace({
    required this.name,
    required this.kakaoId,
    required this.category,
    required this.address,
    required this.roadAddress,
    required this.placeUrl,
    required this.lat,
    required this.lng,
    required this.localRank,
    required this.visitorRank,
  });

  /// 가장 높은 순위 (정렬용)
  int get bestRank => math.min(localRank ?? 99, visitorRank ?? 99);

  SelectedLocation get location => SelectedLocation(
        displayName: name,
        address: roadAddress.isNotEmpty ? roadAddress : address,
        x: lng,
        y: lat,
      );

  /// '이 장소로 코스 짜기': 이 식당을 코스 1번 장소로 넣는다. (순위는 음식점 분야라 식사 칸)
  StartPlace toStartPlace(String gu) => StartPlace(
        id: kakaoId.isNotEmpty ? kakaoId : 'popular_$name',
        name: name,
        categoryName: '음식점 > ${category.isNotEmpty ? category : '음식점'}',
        categoryGroupCode: 'FD6',
        addressName: address,
        roadAddressName: roadAddress,
        phone: '',
        placeUrl: placeUrl,
        x: lng,
        y: lat,
        note: '많이 찾아가는 곳 · $gu $rankLabel (T맵 운전자 검색)',
      );

  /// '현지인·외지인 1위' / '현지인 1위' / '외지인 6위'
  String get rankLabel {
    final l = localRank;
    final v = visitorRank;
    if (l != null && v != null) {
      if (l == v) return '현지인·외지인 $l위';
      return l < v ? '현지인 $l위' : '외지인 $v위';
    }
    if (l != null) return '현지인 $l위';
    if (v != null) return '외지인 $v위';
    return '';
  }

  static PopularPlace? fromMap(Map<String, dynamic> map) {
    final name = map['name']?.toString().trim() ?? '';
    final lat = (map['lat'] as num?)?.toDouble();
    final lng = (map['lng'] as num?)?.toDouble();
    if (name.isEmpty || lat == null || lng == null) return null;
    return PopularPlace(
      name: name,
      kakaoId: map['kakaoId']?.toString() ?? '',
      category: map['category']?.toString() ?? '',
      address: map['address']?.toString() ?? '',
      roadAddress: map['roadAddress']?.toString() ?? '',
      placeUrl: map['placeUrl']?.toString() ?? '',
      lat: lat,
      lng: lng,
      localRank: (map['localRank'] as num?)?.toInt(),
      visitorRank: (map['visitorRank'] as num?)?.toInt(),
    );
  }
}

/// 동네 하나 (서울시 주요 장소 영역)
class HotArea {
  final String code;

  /// 서울시 목록의 이름 (예: '성수카페거리')
  final String name;

  /// 칩에 쓰는 짧은 이름 (예: '성수')
  final String short;

  /// 동네가 속한 구 (많이 찾아가는 곳 순위의 단위)
  final String gu;
  final double lat;
  final double lng;

  /// 블로그 글을 센 날 (한국 날짜 'YYYY-MM-DD')
  final String baseDate;

  /// 요즘 뜨는 곳 (점수 순, 사람 확인 대기 포함)
  final List<HotPlace> rising;

  /// 많이 찾아가는 곳 (순위 순)
  final List<PopularPlace> popular;

  /// 많이 찾아가는 곳 순위의 달 ('YYYY-MM')
  final String? popularMonth;

  const HotArea({
    required this.code,
    required this.name,
    required this.short,
    required this.gu,
    required this.lat,
    required this.lng,
    required this.baseDate,
    required this.rising,
    required this.popular,
    required this.popularMonth,
  });

  /// 홈에 보여 줄 뜨는 곳 (자동 통과 + 팀원 확인)
  List<HotPlace> get shown => rising.where((p) => p.visible).toList();

  /// 홈에 보여 줄 많이 찾아가는 곳: 위 카드에 이미 나온 가게는 빼고 (예: ETF베이커리 성수는 두 층에 다 든다)
  List<PopularPlace> get popularShown {
    final ids = shown.map((p) => p.kakaoId).where((id) => id.isNotEmpty).toSet();
    return popular.where((p) => p.kakaoId.isEmpty || !ids.contains(p.kakaoId)).toList();
  }

  bool get isEmpty => shown.isEmpty && popular.isEmpty;

  /// '11월 24일 기준'
  String get baseLabel {
    final m = RegExp(r'^\d{4}-(\d{2})-(\d{2})').firstMatch(baseDate);
    if (m == null) return '';
    return '${int.parse(m.group(1)!)}월 ${int.parse(m.group(2)!)}일 기준';
  }

  /// '10월' (많이 찾아가는 곳 순위의 달)
  String get popularMonthLabel {
    final m = RegExp(r'^\d{4}-(\d{2})').firstMatch(popularMonth ?? '');
    return m == null ? '' : '${int.parse(m.group(1)!)}월';
  }

  static HotArea? fromMap(String id, Map<String, dynamic> map) {
    final center = map['center'];
    final lat = center is Map ? (center['lat'] as num?)?.toDouble() : null;
    final lng = center is Map ? (center['lng'] as num?)?.toDouble() : null;
    final name = map['name']?.toString().trim() ?? '';
    if (lat == null || lng == null || name.isEmpty) return null;

    List<Map<String, dynamic>> maps(Object? list) => list is List
        ? list.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
        : const [];

    final popular = maps(map['popular']).map(PopularPlace.fromMap).whereType<PopularPlace>().toList()
      ..sort((a, b) => a.bestRank.compareTo(b.bestRank));
    final short = map['short']?.toString().trim() ?? '';
    return HotArea(
      code: map['code']?.toString() ?? id,
      name: name,
      short: short.isEmpty ? name : short,
      gu: map['gu']?.toString() ?? '',
      lat: lat,
      lng: lng,
      baseDate: map['baseDate']?.toString() ?? '',
      rising: maps(map['rising']).map(HotPlace.fromMap).whereType<HotPlace>().toList(),
      popular: popular,
      popularMonth: map['popularMonth']?.toString(),
    );
  }
}

class HotPlaceService {
  HotPlaceService({FirebaseFirestore? firestore}) : _firestore = firestore;

  final FirebaseFirestore? _firestore;

  static const String collection = 'hot_places';

  /// 출처 표시 (서울시 공공데이터 이용약관·관광공사 데이터랩)
  static const String areaAttribution = '동네 영역: 서울특별시 공공데이터';
  static const String popularAttribution = '많이 찾아가는 곳: 한국관광공사 데이터랩 (T맵)';

  /// 같은 날에는 다시 읽지 않는다 (서버가 하루 한 번 바꾼다)
  static List<HotArea>? _cache;
  static String? _cacheDay;

  /// 동네 문서를 모두 읽는다. 문서가 아직 없으면 빈 목록.
  /// 오프라인이라 기기에 남은 것만 읽었는데 그마저 비어 있으면 읽지 못한 것으로 보고 오류를 던진다.
  Future<List<HotArea>> loadAreas() async {
    final today = _todayKey();
    final cached = _cache;
    if (cached != null && _cacheDay == today) return cached;

    final db = _firestore ?? FirebaseFirestore.instance;
    final snap = await db.collection(collection).get();
    final areas = <HotArea>[];
    for (final doc in snap.docs) {
      if (doc.id.startsWith('_')) continue; // _meta
      final area = HotArea.fromMap(doc.id, doc.data());
      if (area != null) areas.add(area);
    }
    // 2026-11-24 버그 점검 L15: 첫 읽기가 비거나 기기 캐시에서 왔을 때도 그날 내내 그 결과만 돌려줘서
    // '모으고 있어요'에서 멈췄다. 서버에서 받은 결과가 있을 때만 오늘 것으로 기억한다.
    final fromCache = snap.metadata.isFromCache;
    if (areas.isEmpty && fromCache) {
      throw Exception('요즘 뜨는 곳: 오프라인이라 서버에서 읽지 못했어요');
    }
    if (shouldRememberForToday(areas, fromCache: fromCache)) {
      _cache = areas;
      _cacheDay = today;
    }
    return areas;
  }

  /// 읽은 동네 목록을 오늘 것으로 기억할지: 서버에서 받았고(기기 캐시 아님) 비어 있지 않을 때만.
  @visibleForTesting
  static bool shouldRememberForToday(List<HotArea> areas, {required bool fromCache}) =>
      areas.isNotEmpty && !fromCache;

  /// 테스트·미리보기에서 서버 문서 대신 쓸 동네 목록 (오늘 읽은 것으로 넣어 둔다). null이면 비운다.
  @visibleForTesting
  static void debugSetAreas(List<HotArea>? areas) {
    _cache = areas;
    _cacheDay = areas == null ? null : _todayKey();
  }

  static String _todayKey() {
    final now = Kst.now();
    return '${now.year}-${now.month}-${now.day}';
  }

  /// 칩 순서: 기준 위치에서 가장 가까운 동네가 맨 앞(내 근처), 나머지는 보여 줄 뜨는 곳이 많은 순.
  /// 기준 위치가 없으면 모두 뜨는 곳이 많은 순. 보여 줄 것이 하나도 없는 동네는 뺀다.
  static List<HotArea> order(List<HotArea> areas, {double? lat, double? lng}) {
    final usable = areas.where((a) => !a.isEmpty).toList();
    int byCount(HotArea a, HotArea b) {
      final c = b.shown.length.compareTo(a.shown.length);
      return c != 0 ? c : b.popular.length.compareTo(a.popular.length);
    }

    if (lat == null || lng == null || usable.isEmpty) return usable..sort(byCount);
    usable.sort((a, b) => meters(lat, lng, a.lat, a.lng).compareTo(meters(lat, lng, b.lat, b.lng)));
    final nearest = usable.first;
    final rest = usable.skip(1).toList()..sort(byCount);
    return [nearest, ...rest];
  }

  /// 기준 위치가 가장 가까운 동네에서 이보다 멀면 '가까운 동네' 핀을 붙이지 않는다.
  static const int nearAreaMeters = 3000;

  /// '가까운 동네' 핀을 붙일 동네 코드: [nearAreaMeters] 안에서 가장 가까운 동네. 없으면 null.
  // 2026-11-24 버그 점검 L19: 기준 위치가 서울 밖(예: 부산)이어도 맨 앞 동네에 핀이 붙었다.
  static String? nearAreaCode(List<HotArea> areas, {double? lat, double? lng}) {
    if (lat == null || lng == null || areas.isEmpty) return null;
    HotArea? nearest;
    var best = double.infinity;
    for (final area in areas) {
      final d = meters(lat, lng, area.lat, area.lng);
      if (d < best) {
        best = d;
        nearest = area;
      }
    }
    return best <= nearAreaMeters ? nearest?.code : null;
  }

  /// 이 거리 안이면 카드에 '도보 N분'을, 더 멀면 동네 이름을 적는다.
  static const int walkLabelMeters = 2000;

  /// 기준 위치에서 걸어서 몇 분인지 (멀면 null). 앱 공통 규칙 [CourseApiService.walkMinutesFor]
  static int? walkMinutes(SelectedLocation? from, double lat, double lng) {
    if (from == null) return null;
    final d = meters(from.y, from.x, lat, lng);
    if (d > walkLabelMeters) return null;
    return math.max(1, CourseApiService.walkMinutesFor(d));
  }

  /// 두 점 사이 직선거리(m)
  static double meters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    const p = math.pi / 180;
    final a = math.pow(math.sin((lat2 - lat1) * p / 2), 2) +
        math.cos(lat1 * p) * math.cos(lat2 * p) * math.pow(math.sin((lng2 - lng1) * p / 2), 2);
    return 2 * r * math.asin(math.sqrt(a));
  }
}
