import 'dart:math' as math;

import '../models/models.dart';
import 'google_places_service.dart';
import 'kakao_local_service.dart';

/// 탐색 검색의 '다른 동네'와 카카오 지도에 없는 가게 찾기 (2026-12-09, 시안 '펼친 A안'·'① 마시또 검색').
/// - 근처: 기준 위치에서 [nearMeters] 안 (지금까지의 검색)
/// - 다른 동네: [nearMeters] 밖 ~ [farMeters] 안, 가까운 순 (대중교통 약 1시간 반 안쪽)
/// - 카카오에서 하나도 못 찾으면 구글 지도에서 한 번 더 찾는다 ([GooglePlacesService.findStores]).
///   구글에도 없으면 지도 링크·주소로 직접 넣는다 ([coordsFromLink]).
class StoreSearch {
  StoreSearch._();

  static const int nearMeters = 5000;
  static const int farMeters = 30000;

  /// '다른 동네' 칸 머리의 거리 범위 ("5~30km")
  static String get farRangeLabel => '${nearMeters ~/ 1000}~${farMeters ~/ 1000}km';

  /// 구글·직접 넣기로 만든 장소의 id 머리 (카카오 장소 id와 섞이지 않게)
  static const String googlePrefix = 'google:';
  static const String manualPrefix = 'manual:';

  static bool isFromGoogle(KakaoPlace place) => place.id.startsWith(googlePrefix);

  /// 두 좌표(경도, 위도) 사이 직선거리(m)
  static double meters(double x1, double y1, double x2, double y2) {
    const r = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(y2 - y1);
    final dLng = rad(x2 - x1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(y1)) * math.cos(rad(y2)) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(a)));
  }

  /// 기준 위치에서 이 장소까지(m). 기준 위치가 없으면 0
  static int metersFrom(SelectedLocation? from, double x, double y) =>
      from == null ? 0 : meters(from.x, from.y, x, y).round();

  /// 구글 종류 → 카카오 모양 업종 이름·묶음 코드 (칸 판정 [CourseApiService.fitsSlot]·탐색 거르기에 쓴다)
  static (String, String) categoryOf(GoogleFoundPlace g) {
    final label = g.typeLabel.isNotEmpty ? g.typeLabel : '장소';
    final types = {g.primaryType, ...g.types};
    bool any(List<String> words) => types.any((t) => words.any((w) => t == w || t.endsWith('_$w')));
    if (any(['cafe', 'coffee_shop', 'cafeteria', 'tea_house', 'dessert_shop', 'bakery', 'ice_cream_shop', 'juice_shop'])) {
      return ('음식점 > 카페 > $label', 'CE7');
    }
    if (any(['bar', 'pub', 'wine_bar', 'night_club', 'beer_hall', 'cocktail_bar'])) {
      return ('음식점 > 술집 > $label', 'FD6');
    }
    if (any(['restaurant', 'food', 'meal_takeaway', 'meal_delivery', 'diner', 'buffet', 'food_court'])) {
      return ('음식점 > $label', 'FD6');
    }
    return (label, '');
  }

  /// 구글에서 찾은 곳 → 앱이 쓰는 장소 모양. [address]: 카카오로 좌표를 바꾼 주소 (구·동을 보여 주려고, 없으면 구글 주소)
  static KakaoPlace fromGoogle(GoogleFoundPlace g, {SelectedLocation? from, KakaoAddress? address}) {
    final (category, code) = categoryOf(g);
    final googleAddress = g.address.replaceFirst(RegExp(r'^대한민국\s*'), '');
    return KakaoPlace(
      id: '$googlePrefix${g.id}',
      name: g.name,
      categoryName: category,
      addressName: address?.addressName.isNotEmpty == true ? address!.addressName : googleAddress,
      roadAddressName: address?.roadAddressName.isNotEmpty == true ? address!.roadAddressName : googleAddress,
      phone: '',
      // 비워 두면 장소 화면의 지도 버튼이 이 좌표로 카카오맵을 연다
      placeUrl: '',
      x: g.lng,
      y: g.lat,
      distance: metersFrom(from, g.lng, g.lat),
      categoryGroupCode: code,
    );
  }

  /// 직접 넣은 가게 ([coordsFromLink] 또는 주소 검색으로 찾은 좌표)
  static KakaoPlace manual({
    required String name,
    required String slot,
    required KakaoAddress address,
    SelectedLocation? from,
  }) {
    final (category, code) = switch (slot) {
      '카페' => ('음식점 > 카페', 'CE7'),
      '술집' => ('음식점 > 술집', 'FD6'),
      '식사' => ('음식점', 'FD6'),
      _ => ('놀거리', ''),
    };
    return KakaoPlace(
      id: '$manualPrefix${address.y.toStringAsFixed(6)},${address.x.toStringAsFixed(6)}',
      name: name,
      categoryName: category,
      addressName: address.addressName,
      roadAddressName: address.roadAddressName,
      phone: '',
      placeUrl: '',
      x: address.x,
      y: address.y,
      distance: metersFrom(from, address.x, address.y),
      categoryGroupCode: code,
    );
  }

  static String _plain(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[\s\-·,.()\[\]]'), '');

  /// 구글 결과가 카카오 결과와 같은 가게인지: 150m 안이고 이름이 겹치면
  static bool sameStore(KakaoPlace a, KakaoPlace b) {
    if (meters(a.x, a.y, b.x, b.y) > 150) return false;
    final x = _plain(a.name);
    final y = _plain(b.name);
    if (x.isEmpty || y.isEmpty) return false;
    return x.contains(y) || y.contains(x);
  }

  /// 목록 줄의 동네: 근처는 '동'만, 다른 동네는 '구 동' (예: 명동1가 / 영등포구 대림동)
  static String areaOf(KakaoPlace place, {required bool far}) {
    final parts = place.addressName.split(' ').where((s) => s.isNotEmpty).toList();
    if (parts.length < 3) return '';
    return far ? '${parts[1]} ${parts[2]}' : parts[2];
  }

  /// 지도 공유 링크에서 좌표(경도, 위도)를 읽는다. 못 읽으면 null.
  /// - 네이버 지도: ...?lng=126.89&lat=37.49
  /// - 구글 지도: .../data=...!3d37.49!4d126.89 (가게 자리) 또는 .../@37.49,126.89,17z (화면 가운데)
  /// - 카카오맵: map.kakao.com/link/map/이름,37.49,126.89 (link/to·link/roadview도)
  static (double, double)? coordsFromLink(String text) {
    // 한글이 섞인 공유 글·링크(카카오맵 link/map/가게이름,…)는 Uri.decodeFull이 받지 않아 그대로 읽는다
    String t;
    try {
      t = Uri.decodeFull(text.trim());
    } on ArgumentError {
      t = text.trim();
    }
    (double, double)? ok(String? lng, String? lat) {
      final x = double.tryParse(lng ?? '');
      final y = double.tryParse(lat ?? '');
      if (x == null || y == null) return null;
      // 한국 둘레만 (위도 33~39, 경도 124~132)
      if (y < 33 || y > 39 || x < 124 || x > 132) return null;
      return (x, y);
    }

    final lat = RegExp(r'[?&]lat=(-?\d+(?:\.\d+)?)').firstMatch(t)?.group(1);
    final lng = RegExp(r'[?&](?:lng|lon)=(-?\d+(?:\.\d+)?)').firstMatch(t)?.group(1);
    final naver = ok(lng, lat);
    if (naver != null) return naver;

    final place = RegExp(r'!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)').firstMatch(t);
    if (place != null) {
      final found = ok(place.group(2), place.group(1));
      if (found != null) return found;
    }
    final at = RegExp(r'@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)').firstMatch(t);
    if (at != null) {
      final found = ok(at.group(2), at.group(1));
      if (found != null) return found;
    }
    final kakao = RegExp(r'map\.kakao\.com/link/(?:map|to|roadview)/[^,]*,(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)').firstMatch(t);
    if (kakao != null) return ok(kakao.group(2), kakao.group(1));
    return null;
  }

  /// 넣은 글이 링크인지 (아니면 주소로 찾는다)
  static bool isLink(String text) => RegExp(r'^\s*(https?://|www\.)', caseSensitive: false).hasMatch(text) ||
      RegExp(r'(naver\.me|goo\.gl|kko\.to|kakao\.com|naver\.com|google\.[a-z.]+/maps)', caseSensitive: false).hasMatch(text);

  /// 링크 속 주소만 골라낸다 (공유 글에 "[네이버 지도]\n가게 이름\n주소\nhttps://..."처럼 다른 줄이 붙어 올 때)
  static String? linkIn(String text) =>
      RegExp(r'https?://\S+', caseSensitive: false).firstMatch(text)?.group(0);
}
