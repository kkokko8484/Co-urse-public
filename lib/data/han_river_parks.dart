import 'dart:math' as math;

import '../models/transport.dart';
import '../services/kakao_local_service.dart';
import '../services/ride_legs.dart';
import 'activity_catalog.dart';

/// 서울 한강공원 한 곳 (2026-12-05 카카오 장소 검색으로 모음)
class HanRiverPark {
  const HanRiverPark(
    this.name, {
    required this.kakaoId,
    required this.category,
    required this.roadAddress,
    required this.address,
    required this.at,
    required this.points,
  });

  final String name;

  /// 카카오 장소 id (장소 화면 http://place.map.kakao.com/{id})
  final String kakaoId;

  /// 카카오 업종 (예: '여행 > 공원 > 도시근린공원')
  final String category;
  final String roadAddress;
  final String address;

  /// 카카오 대표 좌표 (경도, 위도)
  final (double, double) at;

  /// 공원 안 지점 (경도, 위도): 나들목·주차장·화장실·운동장처럼 이름에 공원(지구) 이름이 있는 곳, 강을 따라 줄 세움
  final List<(double, double)> points;
}

/// 코스에 넣을 한강공원 자리: 공원, 들어갈 지점(경도, 위도), 기준점에서 그 지점까지 직선거리(m)
typedef HanRiverSpot = ({HanRiverPark park, (double, double) at, double meters});

/// 한강공원 규칙 — "광장이나 공원 그런 건 사용자가 고른 거리 안에 한강공원이 있으면 무조건 한강공원으로" (2026-12-05 사용자 결정,
/// docs/specs/course_rules.md 한강공원).
///
/// 한강공원은 강을 따라 2~7km씩 길어서 대표 좌표 하나로는 거리를 잴 수 없다 (망원한강공원 대표 좌표는 성산대교 쪽, 동쪽 끝은 마포대교).
/// 그래서 공원마다 카카오 장소 검색('○○한강공원', '○○한강공원 화장실·주차장', '○○나들목' 등)으로 공원 안 지점을 모아
/// 250m 간격으로 줄였다. 코스에는 앞 장소에서 가장 가까운 지점을 그 공원 자리로 넣는다 (지도·길 안내가 그 지점으로 간다).
/// - 다리 북단·남단 계단은 이름의 공원과 강 건너편일 수 있어서 뺐다 (한강공원잠실철교북단 → 북쪽 강가)
/// - 이름에 공원(지구) 이름이 없는 출입구는 강 건너 공원으로 붙을 수 있어서 뺐다 (압구정나들목 → 뚝섬으로 붙었음)
/// - '잠실지구대 개방화장실'은 경찰 지구대라 뺐다 (이름에 '잠실지구'가 들어 있을 뿐 공원 밖)
class HanRiverParks {
  HanRiverParks._();

  static const List<HanRiverPark> all = [
    HanRiverPark(
      '광나루한강공원',
      kakaoId: '17384968',
      category: '여행 > 공원',
      roadAddress: '',
      address: '서울 강동구 천호동 481-9',
      at: (127.118316, 37.544134),
      points: [
        (127.102459, 37.524597),
        (127.105495, 37.527426),
        (127.113207, 37.538554),
        (127.116377, 37.541370),
        (127.118316, 37.544134),
        (127.120586, 37.546685),
        (127.122256, 37.551134),
        (127.123289, 37.553980),
        (127.124723, 37.557253),
        (127.129313, 37.562602),
        (127.156972, 37.570075),
      ],
    ),
    HanRiverPark(
      '잠실한강공원',
      kakaoId: '10952965',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '',
      address: '서울 송파구 잠실동 1-1',
      at: (127.082358, 37.517799),
      points: [
        (127.100050, 37.521617),
        (127.094104, 37.519910),
        (127.090245, 37.518201),
        (127.085957, 37.517961),
        (127.082358, 37.517799),
        (127.074782, 37.518617),
      ],
    ),
    HanRiverPark(
      '뚝섬한강공원',
      kakaoId: '8136085',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '',
      address: '서울 광진구 자양동 427-6',
      at: (127.068921, 37.529297),
      points: [
        (127.087988, 37.528609),
        (127.084746, 37.527290),
        (127.078667, 37.527788),
        (127.074727, 37.529579),
        (127.068921, 37.529297),
        (127.067267, 37.531616),
        (127.062407, 37.532184),
        (127.053149, 37.534864),
        (127.028503, 37.542212),
      ],
    ),
    HanRiverPark(
      '잠원한강공원',
      kakaoId: '17384905',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '',
      address: '서울 강남구 압구정동 386',
      at: (127.019047, 37.527334),
      points: [
        (127.021518, 37.529658),
        (127.019047, 37.527334),
        (127.015827, 37.524965),
        (127.012688, 37.521366),
        (127.009923, 37.519518),
        (127.007013, 37.516361),
      ],
    ),
    HanRiverPark(
      '반포한강공원',
      kakaoId: '8142957',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '',
      address: '서울 서초구 반포동 115-5',
      at: (126.997161, 37.510820),
      points: [
        (126.965074, 37.509469),
        (126.984946, 37.506440),
        (126.989522, 37.506795),
        (126.992590, 37.506951),
        (126.993865, 37.509081),
        (126.997161, 37.510820),
        (127.001683, 37.512058),
        (127.004932, 37.514712),
      ],
    ),
    HanRiverPark(
      '이촌한강공원',
      kakaoId: '8625698',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '서울 용산구 이촌로72길 62',
      address: '서울 용산구 이촌동 302-17',
      at: (126.970527, 37.517240),
      points: [
        (126.953478, 37.523802),
        (126.952448, 37.529193),
        (126.956248, 37.522966),
        (126.959361, 37.521575),
        (126.962272, 37.520255),
        (126.966069, 37.519351),
        (126.970527, 37.517240),
        (126.973350, 37.516520),
        (126.977038, 37.515606),
        (126.983636, 37.515823),
        (126.987241, 37.516190),
        (126.993358, 37.518943),
        (127.007598, 37.528585),
        (127.019772, 37.541114),
        (127.024233, 37.543994),
      ],
    ),
    HanRiverPark(
      '여의도한강공원',
      kakaoId: '10952963',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '',
      address: '서울 영등포구 여의도동 85',
      at: (126.935129, 37.526389),
      points: [
        (126.915587, 37.534827),
        (126.912601, 37.527222),
        (126.919116, 37.533398),
        (126.923745, 37.532356),
        (126.926981, 37.531457),
        (126.931209, 37.528820),
        (126.935129, 37.526389),
        (126.936039, 37.524056),
        (126.934789, 37.517028),
        (126.939701, 37.522477),
        (126.942776, 37.519256),
      ],
    ),
    HanRiverPark(
      '망원한강공원',
      kakaoId: '8126939',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '서울 마포구 마포나루길 467',
      address: '서울 마포구 망원동 205-4',
      at: (126.900028, 37.551725),
      points: [
        (126.945852, 37.534265),
        (126.941576, 37.537145),
        (126.933204, 37.541783),
        (126.921781, 37.543548),
        (126.910187, 37.544745),
        (126.907444, 37.546444),
        (126.900028, 37.551725),
        (126.898711, 37.554466),
        (126.895538, 37.555217),
        (126.892936, 37.556875),
      ],
    ),
    HanRiverPark(
      '난지한강공원',
      kakaoId: '8126938',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '',
      address: '서울 마포구 상암동 495-72',
      at: (126.875608, 37.567040),
      points: [
        (126.889029, 37.560533),
        (126.885179, 37.560959),
        (126.884529, 37.563229),
        (126.879348, 37.564049),
        (126.875608, 37.567040),
        (126.873640, 37.569822),
        (126.871294, 37.571955),
        (126.867920, 37.572293),
        (126.864338, 37.574599),
      ],
    ),
    HanRiverPark(
      '강서한강공원',
      kakaoId: '8631818',
      category: '여행 > 공원 > 도시근린공원',
      roadAddress: '',
      address: '서울 강서구 개화동 276-1',
      at: (126.813125, 37.588374),
      points: [
        (126.813125, 37.588374),
        (126.819464, 37.584275),
        (126.822831, 37.583362),
        (126.843996, 37.574499),
        (126.852235, 37.569694),
      ],
    ),
    HanRiverPark(
      '양화한강공원',
      kakaoId: '8143124',
      category: '여행 > 공원',
      roadAddress: '서울 영등포구 노들로 221',
      address: '서울 영등포구 당산동 96-1',
      at: (126.902938, 37.537808),
      points: [
        (126.902938, 37.537808),
        (126.899526, 37.540108),
        (126.896773, 37.542023),
        (126.892709, 37.545018),
      ],
    ),
  ];

  static final Set<String> _ids = {for (final p in all) p.kakaoId};

  /// 목록의 한강공원 하나 (카카오 id, 없으면 이름이 같은 것). 나들목·주차장처럼 공원 안의 다른 장소는 null
  static HanRiverPark? parkOf(String name, {String id = ''}) {
    final n = name.replaceAll(' ', '');
    for (final p in all) {
      if ((id.isNotEmpty && p.kakaoId == id) || p.name.replaceAll(' ', '') == n) return p;
    }
    return null;
  }

  /// 한강공원(또는 그 안의 장소)인지: 이름에 '한강공원'·'한강시민공원'이 있거나 목록의 카카오 id
  static bool isHanRiver(String name, {String id = ''}) {
    final n = name.replaceAll(' ', '');
    return n.contains('한강공원') || n.contains('한강시민공원') || (id.isNotEmpty && _ids.contains(id));
  }

  /// 한강공원으로 바꿀 '광장·공원 같은 곳'의 카카오 업종 (마지막이 '공원'으로 끝나는 업종도: 도시근린공원·어린이공원 등)
  static const Set<String> _parkLike = {'공원', '광장', '하천', '호수', '숲', '도보여행'};

  /// 이름이 '공원'으로 끝나도 바꾸지 않는 업종
  static const List<String> _notPark = ['놀이공원', '테마파크', '수목원', '식물원'];

  /// 한강공원으로 바꿀 '광장·공원 같은 곳'인지 (카카오 업종만 본다: '광장시장'처럼 이름만 광장인 가게가 있다).
  /// 공원(도시근린공원·어린이공원 등)·광장·하천·호수·숲·도보여행(산책길). 놀이공원·테마파크·수목원·식물원·고궁·거리·산은 아니다.
  static bool isParkLike(String categoryName) {
    final segments = [
      for (final s in categoryName.split('>'))
        if (s.trim().isNotEmpty) s.trim(),
    ];
    if (segments.any((s) => _notPark.any(s.contains))) return false;
    return segments.any((s) => _parkLike.contains(s) || s.endsWith('공원'));
  }

  /// 이 장소를 한강공원으로 바꿀지 (광장·공원 같은 곳인데 한강공원이 아닌 곳)
  static bool shouldReplace(KakaoPlace place) =>
      isParkLike(place.categoryName) && !isHanRiver(place.name, id: place.id);

  /// 하고 싶은 활동이 공원·산책 쪽인지 (산책·명소 '알아서', 한강·큰 공원(예전 '큰 공원'), 숲길·하천·호수, 러닝·걷기).
  /// 수목원·식물원을 고른 것은 아니다 (한강공원이 대신할 수 없다)
  static bool wantsParkWalk(Iterable<String> activities) => activities.any((v) {
        final r = ActivityCatalog.resolve(v);
        return r == '산책·명소' || r == '한강·큰 공원' || r == '숲길·하천·호수' || r == '러닝·걷기';
      });

  /// [from](경도, 위도)에서 가장 가까운 한강공원 지점 (직선). [parks]를 주면 그 공원들 중에서. 없으면 null
  static HanRiverSpot? nearest((double, double) from, {Iterable<HanRiverPark>? parks}) {
    HanRiverSpot? best;
    for (final park in parks ?? all) {
      for (final p in [park.at, ...park.points]) {
        final m = metersBetween(from, p);
        if (best == null || m < best.meters) best = (park: park, at: p, meters: m);
      }
    }
    return best;
  }

  /// 걸어서 [maxWalk]분 안일 수도 있는 거리인지 (직선으로 곧장 걸어도 분당 67m: 이보다 멀면 실제 길은 잴 필요가 없다)
  static bool maybeWalkable(HanRiverSpot spot, int maxWalk) => spot.meters / 67 <= maxWalk;

  /// 탈것 코스에서 '어디까지'([rangeMinutes]분) 안에 드는 한강공원: 만나는 곳([meeting])에서 가장 가까운 지점까지
  /// 탈것 어림 시간([RideLegs.estimateMinutes], API를 부르지 않는다)이 [rangeMinutes]분 안인 공원
  static List<HanRiverPark> withinReach(
    TransportMode mode,
    int rangeMinutes,
    (double, double) meeting,
    DateTime departAt,
  ) {
    if (!mode.usesRide) return const [];
    return [
      for (final park in all)
        if (nearest(meeting, parks: [park]) case final spot?)
          if (RideLegs.estimateMinutes(mode, spot.meters / 1000, departAt) <= rangeMinutes) park,
    ];
  }

  /// 공원 [spot]을 코스 장소로: 이름·업종·주소·링크는 공원 것, 좌표는 들어갈 지점
  static KakaoPlace placeOf(HanRiverSpot spot) => KakaoPlace(
        id: spot.park.kakaoId,
        name: spot.park.name,
        categoryName: spot.park.category,
        addressName: spot.park.address,
        roadAddressName: spot.park.roadAddress,
        phone: '',
        placeUrl: 'http://place.map.kakao.com/${spot.park.kakaoId}',
        x: spot.at.$1,
        y: spot.at.$2,
        distance: 0,
      );

  /// 두 좌표(경도, 위도) 사이 직선거리(m)
  static double metersBetween((double, double) a, (double, double) b) {
    const earth = 6371000.0;
    double rad(double deg) => deg * math.pi / 180;
    final dLat = rad(b.$2 - a.$2);
    final dLng = rad(b.$1 - a.$1);
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(a.$2)) * math.cos(rad(b.$2)) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * earth * math.asin(math.sqrt(h));
  }
}
