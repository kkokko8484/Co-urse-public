import 'dart:math' as math;

import '../models/models.dart';
import 'korea_areas.dart';

export 'korea_areas.dart';

/// 서울 권역 — 서울시 도시기본계획의 5개 생활권.
/// 탐색 '동네 고르기' 창의 탭 순서이기도 하다.
enum SeoulRegion {
  downtown('도심', '종로·중구·용산'),
  northeast('동북', '성동·광진·동대문·중랑·성북·강북·도봉·노원'),
  northwest('서북', '마포·서대문·은평'),
  southwest('서남', '영등포·동작·관악·구로·금천·양천·강서'),
  southeast('동남', '강남·서초·송파·강동');

  const SeoulRegion(this.label, this.districts);

  /// 탭에 쓰는 짧은 이름
  final String label;

  /// 이 권역에 드는 구 (구는 빼고 씀)
  final String districts;
}

/// 동네 고르기 창의 큰 지역 (2026-12-09 전국으로 넓힘). 서울은 [SeoulRegion] 5개 권역으로 한 번 더 나눈다.
enum Province {
  seoul('서울'),
  gyeonggiIncheon('경기·인천'),
  gangwon('강원'),
  chungcheong('대전·충청'),
  honam('광주·전라'),
  daeguGyeongbuk('대구·경북'),
  busanGyeongnam('부산·경남'),
  jeju('제주');

  const Province(this.label);

  final String label;
}

/// 탐색에서 고를 수 있는 동네 한 곳 (서울 70곳 [seoulAreas] + 서울 밖 주요 동네 [otherAreas]).
class TownArea {
  /// 서울은 서울시 주요 장소 코드 (POI068 등, 홈 '요즘 뜨는 곳' 자료와 같은 코드), 서울 밖은 'KR' 번호.
  final String code;

  /// 화면에 쓰는 짧은 이름 (예: 성수)
  final String name;

  /// 목록의 원래 이름 (예: 성수카페거리)
  final String official;

  /// 이 동네로 합친 다른 이름 (예: 이태원 ← 이태원역, 이태원 앤틱가구거리)
  final List<String> also;

  /// 시군구 (카카오 행정구역 이름: '마포구', '수원시 팔달구')
  final String gu;

  /// 서울 권역 (서울 밖은 null)
  final SeoulRegion? region;

  final Province province;

  /// 화면에 쓰는 도시 이름 ('서울', '부산', '수원')
  final String city;

  /// 주소 앞 시도 약칭 ('서울', '경기', '부산')
  final String sido;

  /// 영역 가운데 점 (WGS84)
  final double lat;
  final double lng;

  const TownArea(
    this.code,
    this.name, {
    required this.official,
    this.also = const [],
    required this.gu,
    this.region,
    this.province = Province.seoul,
    this.city = '서울',
    this.sido = '서울',
    required this.lat,
    required this.lng,
  });

  /// 주소 앞부분 ('서울 마포구', '경기 수원시 팔달구', '세종')
  String get areaLabel => gu.isEmpty ? sido : '$sido $gu';

  /// 탐색 기준 위치로 쓸 때 (카카오 좌표: x = 경도, y = 위도)
  SelectedLocation toLocation() => SelectedLocation(
        displayName: name,
        address: areaLabel,
        x: lng,
        y: lat,
      );

  /// 검색어가 이 동네를 가리키는지 (짧은 이름·원래 이름·합친 이름, 띄어쓰기·대소문자 무시)
  bool matches(String query) {
    final q = _normalize(query);
    if (q.isEmpty) return false;
    return [name, official, ...also].any((text) => _normalize(text).contains(q));
  }

  static String _normalize(String text) => text.replaceAll(' ', '').toLowerCase();
}

/// 탐색 동네 칩에 먼저 보여 주는 대표 동네 (목록 안에서 고름)
const List<String> featuredAreaNames = ['성수', '연남동', '홍대', '익선동', '이태원', '강남역', '잠실', '여의도'];

/// 서울과 서울 밖 동네 모두
const List<TownArea> allAreas = [...seoulAreas, ...otherAreas];

/// 이름이 같은 동네 (없으면 null). 서울 목록을 먼저 본다.
TownArea? seoulAreaNamed(String name) {
  for (final area in allAreas) {
    if (area.name == name) return area;
  }
  return null;
}

/// 서울 권역별 동네 (가나다 순)
List<TownArea> seoulAreasIn(SeoulRegion region) =>
    seoulAreas.where((area) => area.region == region).toList();

/// 서울 밖 지역의 동네를 도시별로 (도시·동네 모두 목록 순서)
Map<String, List<TownArea>> areasByCity(Province province) {
  final out = <String, List<TownArea>>{};
  for (final area in otherAreas.where((a) => a.province == province)) {
    (out[area.city] ??= []).add(area);
  }
  return out;
}

/// 기준 위치에서 가장 가까운 동네의 지역 (위치가 없거나 50km 안에 동네가 없으면 서울)
Province provinceNear(double? lat, double? lng) {
  if (lat == null || lng == null) return Province.seoul;
  TownArea? best;
  var bestKm = double.infinity;
  for (final area in allAreas) {
    final km = _roughKm(lat, lng, area.lat, area.lng);
    if (km < bestKm) {
      bestKm = km;
      best = area;
    }
  }
  return best == null || bestKm > 50 ? Province.seoul : best.province;
}

/// 기준 위치에서 가까운 동네 [count]곳 (가까운 순)
List<TownArea> nearestAreas(double lat, double lng, int count) {
  final sorted = [...allAreas]
    ..sort((a, b) => _roughKm(lat, lng, a.lat, a.lng).compareTo(_roughKm(lat, lng, b.lat, b.lng)));
  return sorted.take(count).toList();
}

double _roughKm(double lat1, double lng1, double lat2, double lng2) {
  const kmPerLat = 111.0;
  final kmPerLng = 111.0 * math.cos((lat1 + lat2) / 2 * math.pi / 180);
  final dy = (lat2 - lat1) * kmPerLat;
  final dx = (lng2 - lng1) * kmPerLng;
  return math.sqrt(dx * dx + dy * dy);
}

/// 서울 주요 장소 70곳 — 권역별 가나다 순.
///
/// 출처: 서울 열린데이터광장 '서울시 주요 121장소 영역'(실시간 도시데이터)에서
/// 발달상권·관광특구·인구밀집지역 83곳을 골라,
/// - 같은 곳을 가리키는 영역은 하나로 합치고 (also에 적음)
/// - 공항·도매시장과 지점(시의회 앞·숭례문) 4곳은 빼고
/// - 이름은 짧게 줄였다 (official에 원래 이름).
/// 가운데 점은 영역의 무게중심(영역 밖이면 영역 안 가장 가까운 점), 구는 그 점을 카카오 좌표→행정구역으로 바꿔 얻었다.
const List<TownArea> seoulAreas = [
  // ── 도심 ──
  TownArea('POI060', '광장시장', official: '광장(전통)시장', gu: '종로구', region: SeoulRegion.downtown, lat: 37.570002, lng: 126.999901),
  TownArea('POI115', '남대문시장', official: '남대문시장', gu: '중구', region: SeoulRegion.downtown, lat: 37.559916, lng: 126.97853),
  TownArea('POI083', '동대문·DDP', official: 'DDP(동대문디자인플라자)', also: ['동대문 관광특구', '동대문역'], gu: '중구', region: SeoulRegion.downtown, lat: 37.566988, lng: 127.010289),
  TownArea('POI003', '명동', official: '명동 관광특구', gu: '중구', region: SeoulRegion.downtown, lat: 37.564149, lng: 126.981851),
  TownArea('POI114', '북창동', official: '북창동 먹자골목', gu: '중구', region: SeoulRegion.downtown, lat: 37.562263, lng: 126.978496),
  TownArea('POI066', '북촌', official: '북촌한옥마을', gu: '종로구', region: SeoulRegion.downtown, lat: 37.582236, lng: 126.984001),
  TownArea('POI033', '서울역', official: '서울역', gu: '중구', region: SeoulRegion.downtown, lat: 37.556596, lng: 126.973034),
  TownArea('POI067', '서촌', official: '서촌', gu: '종로구', region: SeoulRegion.downtown, lat: 37.580368, lng: 126.969575),
  TownArea('POI076', '용리단길', official: '용리단길', also: ['삼각지역'], gu: '용산구', region: SeoulRegion.downtown, lat: 37.531186, lng: 126.971295),
  TownArea('POI046', '용산역', official: '용산역', gu: '용산구', region: SeoulRegion.downtown, lat: 37.530256, lng: 126.960823),
  TownArea('POI004', '이태원', official: '이태원 관광특구', also: ['이태원역', '이태원 앤틱가구거리'], gu: '용산구', region: SeoulRegion.downtown, lat: 37.534439, lng: 126.994377),
  TownArea('POI116', '익선동', official: '익선동', gu: '종로구', region: SeoulRegion.downtown, lat: 37.572661, lng: 126.989628),
  TownArea('POI078', '인사동', official: '인사동', gu: '종로구', region: SeoulRegion.downtown, lat: 37.573863, lng: 126.986063),
  TownArea('POI064', '정동길', official: '덕수궁길·정동길', gu: '중구', region: SeoulRegion.downtown, lat: 37.566349, lng: 126.971779),
  TownArea('POI006', '종로·청계', official: '종로·청계 관광특구', gu: '종로구', region: SeoulRegion.downtown, lat: 37.570002, lng: 126.99737),
  TownArea('POI082', '해방촌', official: '해방촌·경리단길', gu: '용산구', region: SeoulRegion.downtown, lat: 37.542371, lng: 126.987185),
  TownArea('POI054', '혜화역', official: '혜화역', gu: '종로구', region: SeoulRegion.downtown, lat: 37.582481, lng: 127.001762),
  // ── 동북 ──
  TownArea('POI015', '건대입구역', official: '건대입구역', gu: '광진구', region: SeoulRegion.northeast, lat: 37.53997, lng: 127.068204),
  TownArea('POI021', '군자역', official: '군자역', gu: '광진구', region: SeoulRegion.northeast, lat: 37.556316, lng: 127.080194),
  TownArea('POI025', '뚝섬역', official: '뚝섬역', gu: '성동구', region: SeoulRegion.northeast, lat: 37.54829, lng: 127.046136),
  TownArea('POI026', '미아사거리역', official: '미아사거리역', gu: '강북구', region: SeoulRegion.northeast, lat: 37.612195, lng: 127.030741),
  TownArea('POI068', '성수', official: '성수카페거리', gu: '성동구', region: SeoulRegion.northeast, lat: 37.542966, lng: 127.056596),
  TownArea('POI035', '성신여대입구역', official: '성신여대입구역', gu: '성북구', region: SeoulRegion.northeast, lat: 37.592389, lng: 127.016853),
  TownArea('POI036', '수유역', official: '수유역', gu: '강북구', region: SeoulRegion.northeast, lat: 37.641484, lng: 127.025695),
  TownArea('POI070', '쌍문역', official: '쌍문역', gu: '도봉구', region: SeoulRegion.northeast, lat: 37.647656, lng: 127.034032),
  TownArea('POI045', '왕십리역', official: '왕십리역', gu: '성동구', region: SeoulRegion.northeast, lat: 37.562216, lng: 127.038901),
  TownArea('POI049', '장한평역', official: '장한평역', gu: '동대문구', region: SeoulRegion.northeast, lat: 37.561804, lng: 127.064785),
  TownArea('POI079', '창동', official: '창동 신경제 중심지', gu: '노원구', region: SeoulRegion.northeast, lat: 37.656147, lng: 127.054703),
  TownArea('POI081', '청량리 시장', official: '청량리 제기동 일대 전통시장', gu: '동대문구', region: SeoulRegion.northeast, lat: 37.580829, lng: 127.03998),
  TownArea('POI056', '회기역', official: '회기역', gu: '동대문구', region: SeoulRegion.northeast, lat: 37.590541, lng: 127.056162),
  // ── 서북 ──
  TownArea('POI040', '신촌·이대', official: '신촌·이대역', also: ['신촌 스타광장'], gu: '서대문구', region: SeoulRegion.northwest, lat: 37.557035, lng: 126.938969),
  TownArea('POI073', '연남동', official: '연남동', gu: '마포구', region: SeoulRegion.northwest, lat: 37.561617, lng: 126.922338),
  TownArea('POI043', '연신내역', official: '연신내역', gu: '은평구', region: SeoulRegion.northwest, lat: 37.618661, lng: 126.920732),
  TownArea('POI052', '충정로역', official: '충정로역', gu: '서대문구', region: SeoulRegion.northwest, lat: 37.559696, lng: 126.96369),
  TownArea('POI053', '합정역', official: '합정역', gu: '마포구', region: SeoulRegion.northwest, lat: 37.549376, lng: 126.911733),
  TownArea('POI007', '홍대', official: '홍대 관광특구', also: ['홍대입구역(2호선)'], gu: '마포구', region: SeoulRegion.northwest, lat: 37.553919, lng: 126.921276),
  TownArea('POI084', 'DMC', official: 'DMC(디지털미디어시티)', gu: '마포구', region: SeoulRegion.northwest, lat: 37.579278, lng: 126.891797),
  // ── 서남 ──
  TownArea('POI013', '가산디지털단지역', official: '가산디지털단지역', gu: '금천구', region: SeoulRegion.southwest, lat: 37.48089, lng: 126.880107),
  TownArea('POI019', '구로디지털단지역', official: '구로디지털단지역', gu: '구로구', region: SeoulRegion.southwest, lat: 37.483878, lng: 126.896183),
  TownArea('POI020', '구로역', official: '구로역', gu: '구로구', region: SeoulRegion.southwest, lat: 37.502348, lng: 126.882117),
  TownArea('POI063', '노량진', official: '노량진', gu: '동작구', region: SeoulRegion.southwest, lat: 37.513894, lng: 126.944055),
  TownArea('POI023', '대림역', official: '대림역', gu: '영등포구', region: SeoulRegion.southwest, lat: 37.492667, lng: 126.895541),
  TownArea('POI032', '마곡나루', official: '서울식물원·마곡나루역', gu: '강서구', region: SeoulRegion.southwest, lat: 37.567597, lng: 126.831061),
  TownArea('POI027', '발산역', official: '발산역', gu: '강서구', region: SeoulRegion.southwest, lat: 37.559152, lng: 126.839176),
  TownArea('POI029', '사당역', official: '사당역', gu: '동작구', region: SeoulRegion.southwest, lat: 37.47793, lng: 126.981264),
  TownArea('POI031', '서울대입구역', official: '서울대입구역', gu: '관악구', region: SeoulRegion.southwest, lat: 37.480612, lng: 126.953061),
  TownArea('POI038', '신도림역', official: '신도림역', gu: '구로구', region: SeoulRegion.southwest, lat: 37.509098, lng: 126.890201),
  TownArea('POI039', '신림역', official: '신림역', gu: '관악구', region: SeoulRegion.southwest, lat: 37.484676, lng: 126.929334),
  TownArea('POI117', '신정네거리역', official: '신정네거리역', gu: '양천구', region: SeoulRegion.southwest, lat: 37.521307, lng: 126.855279),
  TownArea('POI072', '여의도', official: '여의도', gu: '영등포구', region: SeoulRegion.southwest, lat: 37.525022, lng: 126.925531),
  TownArea('POI074', '영등포 타임스퀘어', official: '영등포 타임스퀘어', gu: '영등포구', region: SeoulRegion.southwest, lat: 37.516863, lng: 126.906151),
  TownArea('POI044', '오목교·목동', official: '오목교역·목동운동장', gu: '양천구', region: SeoulRegion.southwest, lat: 37.528811, lng: 126.876642),
  TownArea('POI051', '이수역', official: '총신대입구(이수)역', gu: '동작구', region: SeoulRegion.southwest, lat: 37.486002, lng: 126.981042),
  // ── 동남 ──
  TownArea('POI059', '가로수길', official: '가로수길', gu: '강남구', region: SeoulRegion.southeast, lat: 37.521389, lng: 127.023572),
  TownArea('POI014', '강남역', official: '강남역', gu: '강남구', region: SeoulRegion.southeast, lat: 37.498857, lng: 127.028134),
  TownArea('POI016', '고덕역', official: '고덕역', gu: '강동구', region: SeoulRegion.southeast, lat: 37.553455, lng: 127.154871),
  TownArea('POI017', '고속터미널역', official: '고속터미널역', gu: '서초구', region: SeoulRegion.southeast, lat: 37.504814, lng: 127.005855),
  TownArea('POI018', '교대역', official: '교대역', gu: '서초구', region: SeoulRegion.southeast, lat: 37.492201, lng: 127.013957),
  TownArea('POI034', '선릉역', official: '선릉역', gu: '강남구', region: SeoulRegion.southeast, lat: 37.506054, lng: 127.049808),
  TownArea('POI121', '송리단길', official: '송리단길·호수단길', gu: '송파구', region: SeoulRegion.southeast, lat: 37.50741, lng: 127.105482),
  TownArea('POI037', '신논현·논현', official: '신논현역·논현역', gu: '강남구', region: SeoulRegion.southeast, lat: 37.50808, lng: 127.023406),
  TownArea('POI071', '압구정로데오', official: '압구정로데오거리', gu: '강남구', region: SeoulRegion.southeast, lat: 37.525495, lng: 127.038734),
  TownArea('POI041', '양재역', official: '양재역', gu: '강남구', region: SeoulRegion.southeast, lat: 37.485339, lng: 127.033969),
  TownArea('POI042', '역삼역', official: '역삼역', gu: '강남구', region: SeoulRegion.southeast, lat: 37.500392, lng: 127.038185),
  TownArea('POI120', '잠실', official: '잠실롯데타워·석촌호수', also: ['잠실 관광특구', '잠실역'], gu: '송파구', region: SeoulRegion.southeast, lat: 37.511559, lng: 127.103306),
  TownArea('POI118', '잠실새내역', official: '잠실새내역', gu: '송파구', region: SeoulRegion.southeast, lat: 37.510413, lng: 127.082656),
  TownArea('POI048', '장지역', official: '장지역', gu: '송파구', region: SeoulRegion.southeast, lat: 37.47875, lng: 127.123273),
  TownArea('POI050', '천호역', official: '천호역', gu: '강동구', region: SeoulRegion.southeast, lat: 37.53924, lng: 127.125015),
  TownArea('POI080', '청담동', official: '청담동 명품거리', gu: '강남구', region: SeoulRegion.southeast, lat: 37.526241, lng: 127.044016),
  TownArea('POI001', '코엑스', official: '강남 MICE 관광특구', gu: '강남구', region: SeoulRegion.southeast, lat: 37.510999, lng: 127.060061),
];
