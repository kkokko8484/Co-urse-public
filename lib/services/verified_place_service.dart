import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import '../models/models.dart';
import 'course_api_service.dart';
import 'hot_place_service.dart';
import 'kakao_local_service.dart';

/// 홈 '검증된 동네 맛집' (analysis/verified_places/README.md)
/// 한국관광공사 맛집차트(T맵 목적지 검색)의 시군구 × 종류 5개 × 현지인·외지인 TOP 10 가게를 앱에 넣어 두었다(assets/data).
/// 서울(2026-11-25)에서 시작해 2026-12-09 전국 시도로 넓혔다. 시도마다 파일 하나([VerifiedPlaceService.assetPathFor]).
/// - 홈: 기준 위치가 있는 구의 현지인 순위 1~5위 그대로 ([VerifiedPlaceService.guTop]).
/// - '근처 N곳 보기': 기준 위치에서 걸어서 20분 안인 곳을 순위대로 ([VerifiedPlaceService.near]).
/// 2026-12-08 사용자 요청으로 체인(프랜차이즈)도 넣었다 ([VerifiedPlace.isChain]). 빼고 나니 구 순위가 1·2·4·5위처럼 비었다.

/// 순위 한 칸: 어느 구 목록, 어느 종류에서 현지인·외지인 몇 위
class VerifiedRank {
  final String gu;

  /// 전체 · 한식 · 외국식 · 카페&베이커리 · 기타
  final String kind;
  final bool local;
  final int rank;

  const VerifiedRank({required this.gu, required this.kind, required this.local, required this.rank});

  /// 구 전체 순위인지 (아니면 종류별 순위)
  bool get overall => kind == '전체';

  String get who => local ? '현지인' : '방문객';

  /// 시트 순위 칸 아래 글: '마포구 현지인' / '서대문구 카페&베이커리 현지인'
  String get scope => overall ? '$gu $who' : '$gu $kind $who';

  /// '마포구 현지인 1위' / '서대문구 카페&베이커리 현지인 2위'
  String get label => '$scope $rank위';
}

/// 검증된 가게 하나
class VerifiedPlace {
  final String name;

  /// 가게가 있는 구 (주소 기준)
  final String gu;
  final String address;
  final double lat;
  final double lng;

  /// 카카오 분류 ('음식점 > 한식 > 육류,고기 > 갈비'). 카카오에서 못 찾은 곳은 비어 있다.
  final String kakaoCategory;

  /// 맛집차트 업종 (한식 · 제과점 · 카페기타 · 분식 …)
  final String chartCategory;
  final String kakaoId;
  final List<VerifiedRank> ranks;

  /// 체인(프랜차이즈) 가게인지 (자산의 ch. 데이터를 만들 때 앱 ChainStore와 같은 기준으로 정했다)
  final bool isChain;

  const VerifiedPlace({
    required this.name,
    required this.gu,
    required this.address,
    required this.lat,
    required this.lng,
    required this.kakaoCategory,
    required this.chartCategory,
    required this.kakaoId,
    required this.ranks,
    this.isChain = false,
  });

  static const Set<String> _cafeCategories = {'카페기타', '커피전문점', '이색카페', '테마카페', '전통찻집'};

  /// 목록 두 번째 줄 업종: 차트 업종을 알아보기 쉽게
  static const Map<String, String> _chartLabels = {
    '제과점': '베이커리',
    '카페기타': '카페',
    '커피전문점': '카페',
    '이색카페': '카페',
    '테마카페': '카페',
    '전통찻집': '찻집',
    '떡/한과': '떡집',
    '다이어트/샐러드': '샐러드',
    '세계요리': '세계음식',
    '패밀리레스토랑': '레스토랑',
    '부페': '뷔페',
    '전문음식점': '음식점',
    '음식점기타': '음식점',
  };

  /// 종류별 순위 태그 이름 ('빵집 2위', '분식 3위'). 종류 목록 안 순위라 그 업종 안 순위와 같거나 더 높다.
  static const Map<String, String> _tagLabels = {
    '제과점': '빵집',
    '카페기타': '카페',
    '커피전문점': '카페',
    '이색카페': '카페',
    '테마카페': '카페',
    '전통찻집': '찻집',
    '떡/한과': '떡집',
    '다이어트/샐러드': '샐러드',
    '세계요리': '세계음식',
    '패밀리레스토랑': '레스토랑',
    '부페': '뷔페',
    '전문음식점': '외국식',
    '음식점기타': '음식점',
  };

  static const Map<String, String> _kindLabels = {'외국식': '외국식', '카페&베이커리': '카페·빵', '기타': '분식·간식'};

  /// 카카오 분류 끝을 읽기 쉽게 ('커피전문점' → '카페', '족발,보쌈' → '족발·보쌈')
  static const Map<String, String> _kakaoRenames = {
    '커피전문점': '카페',
    '제과,베이커리': '베이커리',
    '육류,고기': '고기',
    '호프,요리주점': '술집',
  };

  bool get isCafe => _cafeCategories.contains(chartCategory) || kakaoCategory.startsWith('음식점 > 카페');

  bool get isBakery => chartCategory == '제과점' || kakaoCategory.contains('제과,베이커리');

  /// '모두 보기' 칩: 카페·빵 / 식사
  bool get isCafeOrBakery => isCafe || isBakery;

  /// 목록 두 번째 줄 업종 ('갈비', '베이커리', '카페')
  String get categoryLabel {
    final leaf = kakaoCategory.split('>').last.trim();
    if (leaf.isNotEmpty && leaf != '음식점') return _kakaoRenames[leaf] ?? leaf.replaceAll(',', '·');
    if (chartCategory.isEmpty) return '음식점';
    return _chartLabels[chartCategory] ?? chartCategory;
  }

  /// 구 전체 순위에 올랐는지 (아니면 종류별 순위에만)
  bool get inOverall => ranks.any((r) => r.overall);

  /// 태그·정렬에 쓰는 대표 순위: 전체 순위가 있으면 그중에서, 현지인 순위 먼저, 높은 순위
  VerifiedRank get bestRank {
    final overall = ranks.where((r) => r.overall).toList();
    final pool = overall.isNotEmpty ? overall : ranks;
    final local = pool.where((r) => r.local).toList();
    final pick = local.isNotEmpty ? local : pool;
    return pick.reduce((a, b) => b.rank < a.rank ? b : a);
  }

  /// 목록 태그: '현지인 1위' / '방문객 9위' / '빵집 2위' / '한식 10위'
  String get tag {
    final best = bestRank;
    if (best.overall) return '${best.who} ${best.rank}위';
    final label = best.kind == '한식' ? '한식' : (_tagLabels[chartCategory] ?? chartCategory);
    return '${label.isNotEmpty ? label : (_kindLabels[best.kind] ?? best.kind)} ${best.rank}위';
  }

  /// 태그를 주황으로 강조할지: 구 전체 현지인 순위
  bool get strongTag => bestRank.overall && bestRank.local;

  /// 시트 '왜 검증된 곳인가요?'에 보일 순위: 구 전체 → 종류별, 현지인 먼저, 높은 순위. 같은 목록은 한 번만.
  List<VerifiedRank> topRanks([int max = 2]) {
    final sorted = [...ranks]..sort((a, b) {
        if (a.overall != b.overall) return a.overall ? -1 : 1;
        if (a.local != b.local) return a.local ? -1 : 1;
        return a.rank - b.rank;
      });
    final seen = <String>{};
    final out = <VerifiedRank>[];
    for (final r in sorted) {
      if (!seen.add('${r.gu}|${r.kind}|${r.local}')) continue;
      out.add(r);
      if (out.length == max) break;
    }
    return out;
  }

  String get placeUrl => kakaoId.isEmpty ? '' : 'https://place.map.kakao.com/$kakaoId';

  SelectedLocation get location => SelectedLocation(displayName: name, address: address, x: lng, y: lat);

  /// '이 장소로 코스 짜기': 이 가게를 코스 1번 장소로 넣는다. 카페면 카페 칸, 아니면 식사 칸.
  StartPlace toStartPlace() => StartPlace(
        id: kakaoId.isNotEmpty ? kakaoId : 'verified_$name',
        name: name,
        categoryName: kakaoCategory.isNotEmpty ? kakaoCategory : (isCafe ? '음식점 > 카페' : '음식점 > $categoryLabel'),
        categoryGroupCode: isCafe ? 'CE7' : 'FD6',
        addressName: address,
        roadAddressName: address,
        phone: '',
        placeUrl: placeUrl,
        x: lng,
        y: lat,
        note: '검증된 동네 맛집 · ${bestRank.label} (T맵 목적지 검색)',
      );

  static VerifiedPlace? fromJson(Map<String, dynamic> map) {
    final name = map['n']?.toString().trim() ?? '';
    final lat = (map['lat'] as num?)?.toDouble();
    final lng = (map['lng'] as num?)?.toDouble();
    final ranks = <VerifiedRank>[];
    for (final row in (map['r'] as List?) ?? const []) {
      if (row is! List || row.length < 4) continue;
      final rank = (row[3] as num?)?.toInt();
      if (rank == null) continue;
      ranks.add(VerifiedRank(gu: row[0].toString(), kind: row[1].toString(), local: row[2] == 'L', rank: rank));
    }
    if (name.isEmpty || lat == null || lng == null || ranks.isEmpty) return null;
    return VerifiedPlace(
      name: name,
      gu: map['g']?.toString() ?? '',
      address: map['a']?.toString() ?? '',
      lat: lat,
      lng: lng,
      kakaoCategory: map['c']?.toString() ?? '',
      chartCategory: map['cc']?.toString() ?? '',
      kakaoId: map['k']?.toString() ?? '',
      ranks: ranks,
      isChain: map['ch'] == 1 || map['ch'] == true,
    );
  }
}

/// 기준 위치에서 본 가게 하나
class NearbyVerified {
  final VerifiedPlace place;
  final int walkMinutes;

  const NearbyVerified(this.place, this.walkMinutes);
}

/// 홈 구 순위 한 줄: 가게 · 그 구 현지인 목록의 순위 · 기준 위치에서 거리
class RankedVerified extends NearbyVerified {
  final VerifiedRank rank;
  final double meters;

  const RankedVerified(super.place, super.walkMinutes, {required this.rank, required this.meters});

  /// 걸어서 이 분까지는 '도보 16분', 더 멀면 '2.3km' (구 순위에는 걸어가기 먼 곳도 나온다)
  static const int maxWalkMinutes = 30;

  String get distanceLabel =>
      walkMinutes <= maxWalkMinutes ? '도보 $walkMinutes분' : '${(meters / 1000).toStringAsFixed(1)}km';
}

/// 앱에 넣어 둔 한 달 치 데이터
class VerifiedPlaceData {
  /// '2026-10'
  final String month;
  final List<VerifiedPlace> places;

  const VerifiedPlaceData({required this.month, required this.places});

  /// '10월'
  String get monthLabel {
    final m = int.tryParse(month.split('-').last);
    return m == null ? '' : '$m월';
  }

  /// '2026년 10월'
  String get fullMonthLabel {
    final parts = month.split('-');
    if (parts.length != 2) return '';
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    return (y == null || m == null) ? '' : '$y년 $m월';
  }

  factory VerifiedPlaceData.fromJson(Map<String, dynamic> json) {
    final places = <VerifiedPlace>[];
    for (final item in (json['places'] as List?) ?? const []) {
      if (item is! Map) continue;
      final place = VerifiedPlace.fromJson(Map<String, dynamic>.from(item));
      if (place != null) places.add(place);
    }
    return VerifiedPlaceData(month: json['month']?.toString() ?? '', places: places);
  }
}

/// 기준 위치의 동네 (카카오 좌표 → 주소)
class VerifiedArea {
  /// '서대문구', '수원시 팔달구' (세종은 '')
  final String gu;

  /// 법정동 '남가좌동'
  final String dong;

  /// 시도 파일 이름 ('seoul', 'busan' …, [VerifiedPlaceService.sidoOf]). 모르면 ''.
  final String sido;

  const VerifiedArea({required this.gu, required this.dong, required this.sido});

  bool get inSeoul => sido == 'seoul';
}

typedef VerifiedAreaResolver = Future<VerifiedArea?> Function(double lat, double lng);

class VerifiedPlaceService {
  VerifiedPlaceService._();

  static const String assetPath = 'assets/data/verified_places_seoul.json';
  static const int walkLimitMinutes = 20;
  static const String attribution = '한국관광공사 맛집차트(T맵 목적지 검색)';

  /// 자산이 있는 시도 (analysis/verified_places: 서울은 build_verified·make_app_asset, 나머지는 build_region)
  static const List<String> sidos = [
    'seoul', 'busan', 'daegu', 'incheon', 'gwangju', 'daejeon', 'ulsan', 'sejong', 'gyeonggi',
    'gangwon', 'chungbuk', 'chungnam', 'jeonbuk', 'jeonnam', 'gyeongbuk', 'gyeongnam', 'jeju',
  ];

  /// 광역시 이름 (서울 밖 광역시는 '동구'·'중구'처럼 같은 구 이름이 많아 제목에 도시 이름을 붙인다)
  static const Map<String, String> _metroNames = {
    'busan': '부산', 'daegu': '대구', 'incheon': '인천', 'gwangju': '광주', 'daejeon': '대전', 'ulsan': '울산',
  };

  /// 순위 제목에 쓸 동네 이름: 서울은 '마포구' 그대로, 서울 밖 광역시는 '광주 동구', 도는 '창원시 진해구', 세종은 '세종'
  static String areaTitle(VerifiedArea area) {
    if (area.gu.isEmpty) return area.sido == 'sejong' ? '세종' : '';
    final metro = _metroNames[area.sido];
    return metro == null ? area.gu : '$metro ${area.gu}';
  }

  static String assetPathFor(String sido) => 'assets/data/verified_places_$sido.json';

  static const Map<String, String> _sidoPrefixes = {
    '서울': 'seoul', '부산': 'busan', '대구': 'daegu', '인천': 'incheon', '광주': 'gwangju', '대전': 'daejeon',
    '울산': 'ulsan', '세종': 'sejong', '경기': 'gyeonggi', '강원': 'gangwon', '충북': 'chungbuk', '충청북': 'chungbuk',
    '충남': 'chungnam', '충청남': 'chungnam', '전북': 'jeonbuk', '전라북': 'jeonbuk', '전남': 'jeonnam', '전라남': 'jeonnam',
    '경북': 'gyeongbuk', '경상북': 'gyeongbuk', '경남': 'gyeongnam', '경상남': 'gyeongnam', '제주': 'jeju',
  };

  /// 카카오 주소(첫 낱말 = 시도)와 시군구로 시도 파일 이름. 모르는 곳이면 ''.
  /// 광주·전남은 2026년 '전남광주통합특별시'로 묶여서, 구가 있으면 광주, 시·군이면 전남으로 본다.
  static String sidoOf(String addressName, String region2) {
    final top = addressName.trim().split(' ').first;
    if (top.contains('전남광주') || top.contains('광주전남')) return region2.endsWith('구') ? 'gwangju' : 'jeonnam';
    for (final entry in _sidoPrefixes.entries) {
      if (top.startsWith(entry.key)) return entry.value;
    }
    return '';
  }

  static final Map<String, Future<VerifiedPlaceData>> _cache = {};

  /// 앱에 넣어 둔 [sido] 데이터 (시도마다 한 번만 읽는다)
  static Future<VerifiedPlaceData> load({String sido = 'seoul', AssetBundle? bundle}) =>
      _cache[sido] ??= _read(sido, bundle ?? rootBundle);

  static Future<VerifiedPlaceData> _read(String sido, AssetBundle bundle) async {
    try {
      final text = await bundle.loadString(assetPathFor(sido));
      return VerifiedPlaceData.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } catch (e) {
      // 못 읽었으면 다음에 다시 읽게 한다.
      _cache.remove(sido);
      rethrow;
    }
  }

  /// 걸어서 몇 분 (앱 공통 셈 [CourseApiService.walkMinutesFor])
  static int walkMinutesTo(double fromLat, double fromLng, double lat, double lng) =>
      math.max(1, CourseApiService.walkMinutesFor(HotPlaceService.meters(fromLat, fromLng, lat, lng)));

  /// 걸어서 [limit]분 안 가게를 보여 줄 순서대로
  static List<NearbyVerified> near(
    List<VerifiedPlace> places, {
    required double lat,
    required double lng,
    int limit = walkLimitMinutes,
  }) {
    final out = <NearbyVerified>[];
    for (final p in places) {
      final walk = walkMinutesTo(lat, lng, p.lat, p.lng);
      if (walk <= limit) out.add(NearbyVerified(p, walk));
    }
    out.sort(compare);
    return out;
  }

  /// 홈: [gu] 전체 현지인 순위 1~[count]위 (2026-12-08 사용자 결정 '구 순위 1~5위 그대로').
  /// 순위가 나온 구 목록([VerifiedRank.gu])으로 고른다. 주소는 다른 구인데 이 구 목록에 오른 가게도 있다.
  /// 걸어서 20분이 넘는 곳도 넣고, 거리는 [RankedVerified.distanceLabel]로 보여 준다.
  static List<RankedVerified> guTop(
    List<VerifiedPlace> places,
    String gu, {
    required double lat,
    required double lng,
    int count = 5,
  }) {
    final out = <RankedVerified>[];
    for (final p in places) {
      for (final r in p.ranks) {
        if (r.gu != gu || !r.overall || !r.local) continue;
        final meters = HotPlaceService.meters(lat, lng, p.lat, p.lng);
        out.add(RankedVerified(p, math.max(1, CourseApiService.walkMinutesFor(meters)), rank: r, meters: meters));
      }
    }
    out.sort((a, b) => a.rank.rank - b.rank.rank);
    return out.take(count).toList();
  }

  /// 걸어서 20분 안에 없을 때: [maxMeters] 안에서 가장 가까운 [count]곳
  static List<NearbyVerified> closest(
    List<VerifiedPlace> places, {
    required double lat,
    required double lng,
    int count = 3,
    double maxMeters = 3000,
  }) {
    final withDistance = <(VerifiedPlace, double)>[];
    for (final p in places) {
      final d = HotPlaceService.meters(lat, lng, p.lat, p.lng);
      if (d <= maxMeters) withDistance.add((p, d));
    }
    withDistance.sort((a, b) => a.$2.compareTo(b.$2));
    return [
      for (final (p, d) in withDistance.take(count))
        NearbyVerified(p, math.max(1, CourseApiService.walkMinutesFor(d))),
    ];
  }

  /// 순서: 구 전체 순위에 오른 곳 → 종류별 순위만, 현지인 순위 먼저, 높은 순위, 가까운 곳
  static int compare(NearbyVerified a, NearbyVerified b) {
    final pa = a.place;
    final pb = b.place;
    if (pa.inOverall != pb.inOverall) return pa.inOverall ? -1 : 1;
    final ra = pa.bestRank;
    final rb = pb.bestRank;
    if (ra.local != rb.local) return ra.local ? -1 : 1;
    if (ra.rank != rb.rank) return ra.rank - rb.rank;
    return a.walkMinutes - b.walkMinutes;
  }

  static final KakaoLocalService _kakao = KakaoLocalService();
  static final Map<String, Future<VerifiedArea?>> _areaCache = {};

  /// 기준 위치의 법정동 이름과 서울인지 (같은 자리는 한 번만 묻는다)
  static Future<VerifiedArea?> resolveArea(double lat, double lng) {
    final key = '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
    return _areaCache[key] ??= _resolve(key, lat, lng);
  }

  static Future<VerifiedArea?> _resolve(String key, double lat, double lng) async {
    try {
      final address = await _kakao.coordToAddress(x: lng, y: lat);
      if (address == null || address.region3.isEmpty) return null;
      return VerifiedArea(gu: address.region2, dong: address.region3, sido: sidoOf(address.addressName, address.region2));
    } catch (e) {
      // 연결 문제면 다음에 다시 묻는다.
      _areaCache.remove(key);
      rethrow;
    }
  }
}
