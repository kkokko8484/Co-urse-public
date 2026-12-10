import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../data/big_places.dart';
import '../models/models.dart';
import 'google_places_service.dart';
import 'kakao_hours_service.dart';
import 'kakao_local_service.dart';

/// 카카오 가게에 가게 정보(영업시간, 가격대, 평점, 사진)를 붙인다.
/// 2026-12-10 사용자 결정 "구글 버리고": 카카오맵 장소 화면 정보(함수 kakaoPlaceHours)에서 읽어 [GooglePlace] 모양으로 준다.
/// 아래는 예전 Google 방식 설명이다.
/// (docs/specs/ai_course.md 4번)
/// - 요금: 이름 검색은 장소 id만 받고(무료), 앞의 2곳만 id로 정보를 가져온다(1,000번에 $20).
///   평점까지 한 번에 받는 검색(1,000번에 $35)은 쓰지 않는다. ([GooglePlacesService.searchIds])
/// - 같은 가게 찾기: "가게 이름"으로 좌표 근처를 검색하고, 100m 안에 있고 이름도 비슷할 때만 같은 가게로 본다.
///   이름이 똑같으면 300m, Google이 공원·궁궐처럼 넓은 곳이라고 하면 700m까지 본다. ([isSamePlace])
/// - Google 약관상 Places 정보(평점·영업시간·사진 등)는 오래 저장하지 않는다. 앱이 켜져 있는 동안만 메모리에 둔다.
///   대신 약관상 저장해도 되는 **장소 id**만 기기에 30일 저장해, 다음에는 이름 검색 없이 id로 바로 가져온다. ([_savedIds])
/// - 키가 없거나 실패하면 null (정보 없이 카카오만으로 추천한다).
class PlaceInfoService {
  static final GooglePlacesService _places = GooglePlacesService();

  /// 카카오 가게 키 → Google 정보 (못 찾았으면 null도 저장해서 다시 묻지 않는다)
  static final Map<String, GooglePlace?> _cache = {};

  static const double _sameShopMeters = 100;

  /// 이름이 글자까지 똑같으면 이 거리까지 같은 곳으로 본다.
  static const double _sameNameMeters = 300;

  /// Google이 넓은 곳(공원·궁궐·박물관 등)이라고 알려 주면 이름이 비슷할 때 이 거리까지 같은 곳으로 본다.
  /// 넓은 곳은 카카오와 Google이 찍은 점이 크게 떨어진다. (실측: 장충단공원 119m, 경복궁 223m, 월드컵공원 372m)
  static const double _widePlaceMeters = 700;

  /// 넓은 곳을 뜻하는 Google primaryType
  static const Set<String> _wideTypes = {
    'park', 'city_park', 'national_park', 'state_park', 'garden', 'botanical_garden',
    'hiking_area', 'lake', 'beach', 'plaza',
    'cultural_landmark', 'historical_landmark', 'historical_place', 'monument',
    'tourist_attraction', 'museum', 'art_museum', 'history_museum', 'cultural_center',
    'amusement_park', 'amusement_center', 'theme_park', 'water_park', 'zoo', 'aquarium',
    'convention_center', 'stadium', 'university', 'shopping_mall', 'market',
  };

  /// 전화번호·주소가 같을 때 같은 곳으로 보는 최대 거리 (이보다 멀면 다른 지점)
  static const double _sameContactMeters = 1000;

  /// 같은 건물로 보는 거리. 이 안이면 한쪽 이름이 다른 쪽에 들어 있기만 해도 같은 곳 ("카페마메" = "마메")
  static const double _sameBuildingMeters = 30;

  /// 카카오 장소(이름)와 [meters]만큼 떨어진 Google 장소가 같은 곳인지.
  /// 1. 전화번호가 같으면 같은 곳 (대표번호·안심번호는 여러 지점이 같거나 앱마다 달라서 보지 않는다)
  /// 2. 도로명 주소(도로 + 건물번호)가 같고 이름도 비슷하면 같은 곳 (같은 건물 다른 가게는 이름으로 거른다)
  /// 3. 이름이 똑같으면 300m 안
  /// 4. Google이 넓은 곳이라고 하면 700m 안 + 이름 비슷
  /// 5. 가게: 100m 안 + 이름 비슷 (옆 가게의 평점·사진이 붙지 않게)
  static bool isSamePlace(
    String kakaoName,
    String googleName, {
    required double meters,
    String googleType = '',
    String kakaoPhone = '',
    String googlePhone = '',
    String kakaoAddress = '',
    String googleAddress = '',
  }) {
    if (meters > _sameContactMeters) return false;

    final phone = _comparablePhone(kakaoPhone);
    if (phone.isNotEmpty && phone == _comparablePhone(googlePhone)) return true;

    final road = roadKey(kakaoAddress);
    final sameName = isSameName(kakaoName, googleName);
    final sameRoad = road.isNotEmpty && road == roadKey(googleAddress);
    if (sameRoad && sameName) return true;

    // 같은 건물(도로명 주소가 같거나 30m 안)이면 한쪽 이름이 다른 쪽에 들어 있기만 해도 같은 곳.
    // (2026-11-25 사용 테스트: 카카오 "카페마메" = Google "마메", 3m 거리 같은 주소인데 이름 비교로 다른 곳으로 봐서
    // 영업시간(19시에 닫음)을 몰랐고, 21시 칸에 들어갔다)
    final kakaoCore = coreName(kakaoName);
    final googleCore = normalizeName(googleName);
    if ((sameRoad || meters <= _sameBuildingMeters) &&
        kakaoCore.length >= 2 &&
        googleCore.length >= 2 &&
        (kakaoCore.contains(googleCore) || googleCore.contains(kakaoCore))) {
      return true;
    }

    if (meters <= _sameNameMeters &&
        normalizeName(kakaoName) == normalizeName(googleName)) {
      return true;
    }
    final limit = _wideTypes.contains(googleType) ? _widePlaceMeters : _sameShopMeters;
    return meters <= limit && sameName;
  }

  /// 비교에 쓸 전화번호 숫자. 지점마다 같은 대표번호(1588-…)나
  /// 앱마다 다르게 붙는 안심번호(050…)는 빈 문자열.
  static String _comparablePhone(String phone) {
    var digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('82')) digits = '0${digits.substring(2)}';
    if (digits.length < 9) return '';
    if (RegExp(r'^1[5-9]\d{6}$').hasMatch(digits)) return '';
    if (digits.startsWith('050')) return '';
    return digits;
  }

  /// 도로명 주소에서 "도로이름 건물번호"만 뽑는다. 예: "대한민국 서울특별시 중구 동호로 261" → "동호로261"
  /// 도로명 주소가 아니면 빈 문자열.
  static String roadKey(String address) {
    // 지번 주소("을지로3가 123")를 도로명으로 잘못 읽지 않도록 번호 바로 뒤에 글자가 오면 뺀다.
    final m = RegExp(r'([가-힣0-9]+(?:로|길))\s*(\d+(?:-\d+)?)(?![가-힣0-9])')
        .firstMatch(address);
    return m == null ? '' : '${m.group(1)}${m.group(2)}';
  }

  /// 리뷰 수 규칙 (docs/specs/ai_course.md 4번)
  /// - 리뷰가 [minReviewsForRating]개 미만이면 별점을 믿지 않는다 (화면에도 별점 대신 리뷰 수만).
  /// - 리뷰가 [minReviewsToJudge]개 이상인데 평점이 [lowRating] 미만이면 후보에서 뺀다.
  /// - 리뷰가 적거나 Google에 없다는 이유만으로는 빼지 않는다.
  static const int minReviewsForRating = 5;
  static const int minReviewsToJudge = 20;
  static const double lowRating = 3.5;

  /// 확실히 믿을 만한 곳 (2026-12-10 사용자 결정 "확실하게 평점 높고 리뷰 많은 곳만, 식사·카페는 특히, 활동도"):
  /// Google 평점 [trustedRating] 이상 + 리뷰 [trustedReviewsFor]개 이상. 코스 후보는 이런 곳이 있으면 이런 곳만 쓴다
  /// ([CourseApiService]의 후보 고르기, 없을 때만 한 단계씩 낮춘다).
  /// 2026-12-10 카카오맵으로 바꿈: 카카오 평점은 Google보다 낮고 넓게 퍼진다 (같은 32곳 평균 0.4점 낮음, 소문난성수감자탕
  /// 카카오 2.9 / Google 4.1). 10개 동네 412곳 실측: 리뷰 15개+ 가게 중 Google 4.0 이상은 97%, 카카오 3.5 이상은 86%.
  /// '확실히 믿을 만한 곳'이라 Google 때보다 조금 엄하게 3.5
  static const double trustedRating = 3.5;

  /// 칸마다 리뷰 수 기준: 식사·술집 25개, 카페·활동 15개 (카카오 리뷰 수는 Google의 절반쯤: 같은 가게 중간값 108 vs 191)
  static int trustedReviewsFor(String slot) => slot == '식사' || slot == '술집' ? 25 : 15;

  static bool isTrusted(GooglePlace? info, String slot) =>
      info != null &&
      (info.rating ?? 0) >= trustedRating &&
      info.userRatingCount >= trustedReviewsFor(slot);

  /// 후보를 좋은 순으로 모으는 점수 (0~1). docs/specs/ai_course.md 4번
  /// - 평점 50%: 리뷰가 적으면 평균(3.8)쪽으로 당긴 평점 (리뷰 2개 5.0점이 리뷰 500개 4.5점을 이기지 않게)
  /// - 리뷰 수 25%: 많이 검증된 곳 (1000개면 만점, 로그)
  /// - 최근 블로그 글 25%: 요즘 인기 (최근 90일 15개면 만점)
  /// 정보가 없으면 그 항목은 평균 이하로 본다. (모르는 곳보다 검증된 곳을 먼저)
  static double qualityScore({double? rating, int reviews = 0, int? recentPosts}) {
    final p = _scoreParts(rating: rating, reviews: reviews, recentPosts: recentPosts);
    return 0.5 * p.rating + 0.25 * p.reviews + 0.25 * p.blog;
  }

  /// 활동 칸의 좋은 순 점수 (0~1): 평점 30% · 리뷰 수 40% · 최근 블로그 글 30%.
  /// 활동은 '사람들이 일부러 찾아가는 곳'인지가 중요해서 식당·카페([qualityScore])보다 리뷰 수를 크게 본다.
  /// (2026-11-25 활동 시험: 리뷰 4개뿐인 갤러리가 평점 5.0으로 이름난 곳보다 앞섰다)
  static double activityScore({double? rating, int reviews = 0, int? recentPosts}) {
    final p = _scoreParts(rating: rating, reviews: reviews, recentPosts: recentPosts);
    return 0.3 * p.rating + 0.4 * p.reviews + 0.3 * p.blog;
  }

  /// '요즘 인기' 코스(모임 C)의 순서 점수 (0~1): 리뷰 수 40% · 최근 블로그 글 40% · 평점 20%
  /// (좋은 순 [qualityScore]와 같은 재료를 쓰고, 많이 찾는 곳인지를 더 크게 본다)
  static double popularityScore({double? rating, int reviews = 0, int? recentPosts}) {
    final p = _scoreParts(rating: rating, reviews: reviews, recentPosts: recentPosts);
    return 0.2 * p.rating + 0.4 * p.reviews + 0.4 * p.blog;
  }

  /// '요즘 인기' 기준: Google 리뷰 [popularReviews]개 이상이거나, 최근 3개월 블로그 글(협찬 표시 글 제외)
  /// [popularPosts]개 이상. 모임 C 코스는 이 기준을 넘는 곳이 2곳 이상이면 그곳만 AI에게 보여 준다.
  static const int popularReviews = 50;
  static const int popularPosts = 5;

  static bool isPopular({int reviews = 0, int? recentPosts}) =>
      reviews >= popularReviews || (recentPosts ?? 0) >= popularPosts;

  /// 복합쇼핑몰은 Google 리뷰가 이만큼 이상인 곳만 코스에 넣는다 (관광객도 많이 가는 검증된 곳, CourseApiService.isVerifiedMall).
  /// 카카오 '복합쇼핑몰' 업종에는 사무실·작은 상가·새로 연 곳이 섞여 나온다. 실측 (2026-11-24):
  /// 스타필드 코엑스몰 24,882 · 롯데몰 광명 4,813 · 영등포 타임스퀘어 3,583 · IFC몰 2,188 /
  /// 아브뉴프랑 광명 565 · 더샵스앳센터필드 43 · 예스APM 29 · 스탈릿성수 0 · 농협경제지주 온라인사업부 0
  static const int verifiedMallReviews = 500;

  /// 점수 재료 (각 0~1): 평점(리뷰가 적으면 3.8 쪽으로 당김) · 리뷰 수(1000개면 만점, 로그) · 최근 90일 블로그 글(15개면 만점)
  static ({double rating, double reviews, double blog}) _scoreParts({
    double? rating,
    int reviews = 0,
    int? recentPosts,
  }) {
    // 카카오맵 평점 기준 (2026-12-10): 리뷰 10개+ 가게 중간값 4.1, 아래 25% 3.7 (Google보다 넓게 퍼져서 3.2~4.8을 0~1로)
    const priorRating = 3.8;
    const priorWeight = 10;
    final adjusted = rating == null
        ? priorRating
        : (rating * reviews + priorRating * priorWeight) / (reviews + priorWeight);
    return (
      rating: ((adjusted - 3.2) / 1.6).clamp(0.0, 1.0).toDouble(),
      reviews: (math.log(reviews + 1) / math.log(1001)).clamp(0.0, 1.0).toDouble(),
      blog: ((recentPosts ?? 0) / 15).clamp(0.0, 1.0).toDouble(),
    );
  }

  /// 별점을 믿을 만큼 리뷰가 쌓였는지
  static bool ratingReliable(double? rating, int count) =>
      rating != null && count >= minReviewsForRating;

  /// 카카오맵 정보는 서버 함수로 받아서 키가 따로 없다 (2026-12-10)
  bool get isConfigured => true;

  static String _key(KakaoPlace place) =>
      place.id.isNotEmpty ? place.id : '${place.name}@${place.x},${place.y}';

  // 궁·큰 공원은 코스에서 문 자리로 옮겨 두지만, Google 장소는 카카오 대표 좌표로 맞춘다 ([BigPlaces.lookupPoint], 2026-12-08)
  Future<GooglePlace?> lookup(KakaoPlace place) =>
      lookupAt(
        place.name,
        lat: BigPlaces.lookupPoint(place)?.$2 ?? place.y,
        lng: BigPlaces.lookupPoint(place)?.$1 ?? place.x,
        cacheKey: _key(place),
        phone: place.phone,
        address: place.roadAddressName,
      );

  /// 코스에 저장된 장소(이름 + 좌표)로 찾는다. 장소 정보 화면에서 쓴다.
  /// 이름 + 주소로 찾은 좌표 (앱이 켜져 있는 동안 기억)
  static final Map<String, (double, double)?> _coordCache = {};

  /// 장소 좌표. 저장된 좌표가 없으면(예전에 저장한 코스 등) 이름 + 주소로 카카오에서 찾는다.
  Future<(double, double)?> resolveCoords(CourseStop stop, {String address = ''}) async {
    if (stop.x != null && stop.y != null) return (stop.x!, stop.y!);
    final key = '${stop.name}|$address';
    if (_coordCache.containsKey(key)) return _coordCache[key];

    (double, double)? found;
    try {
      final queries = [if (address.isNotEmpty) '$address ${stop.name}', stop.name];
      for (final q in queries) {
        final results = await KakaoLocalService().searchKeyword(q, size: 5);
        final match = results.where((p) => isSameName(stop.name, p.name)).firstOrNull;
        if (match != null) {
          found = (match.x, match.y);
          break;
        }
      }
    } catch (e) {
      debugPrint('장소 좌표 찾기 실패 (${stop.name}): $e');
      return null;
    }
    _coordCache[key] = found;
    return found;
  }

  /// 좌표가 없어도 이름 + 주소로 위치를 찾아서 조회한다. (일정 탭 썸네일, 장소 정보 화면)
  Future<GooglePlace?> lookupStopResolving(
    CourseStop stop, {
    String address = '',
    bool rethrowErrors = false,
  }) async {
    if (stop.googlePlaceId.isNotEmpty) {
      final byId = await lookupById(stop.googlePlaceId, rethrowErrors: rethrowErrors);
      if (byId != null) return byId;
    }
    final c = await resolveCoords(stop, address: address);
    if (c == null) return null;
    return lookupAt(
      stop.name,
      lat: c.$2,
      lng: c.$1,
      cacheKey: '${stop.name}@${c.$1},${c.$2}',
      address: address,
      rethrowErrors: rethrowErrors,
    );
  }

  Future<GooglePlace?> lookupStop(CourseStop stop) {
    if (stop.googlePlaceId.isNotEmpty && !stop.hasCoordinate) {
      return lookupById(stop.googlePlaceId);
    }
    if (stop.x == null || stop.y == null) return Future.value(null);
    return lookupAt(
      stop.name,
      lat: stop.y!,
      lng: stop.x!,
      cacheKey: '${stop.name}@${stop.x},${stop.y}',
      googlePlaceId: stop.googlePlaceId,
    );
  }

  Future<GooglePlace?> lookupAt(
    String name, {
    required double lat,
    required double lng,
    required String cacheKey,
    // 카카오 쪽 전화번호·도로명 주소 (같은 곳인지 확인할 때 쓴다. 모르면 빈 문자열)
    String phone = '',
    String address = '',
    // 코스를 저장할 때 같이 저장한 Google 장소 id. 있으면 다시 맞춰 보지 않고 id로 바로 가져온다.
    String googlePlaceId = '',
    // true면 조회 실패(한도 초과·네트워크)를 null 대신 예외로 알린다. (장소 정보 화면에서 '등록 안 됨'과 구분)
    bool rethrowErrors = false,
  }) async {
    // 2026-12-10 사용자 결정 "구글 버리고": 가게 정보는 카카오맵에서 읽는다 ([_kakaoLookup]).
    return _kakaoLookup(name, lat: lat, lng: lng, cacheKey: cacheKey, savedId: googlePlaceId);
  }

  /// 카카오맵 정보를 [GooglePlace] 모양으로 (엔진·화면은 그대로 쓴다). id는 'kakao:카카오 id'
  static const String kakaoIdPrefix = 'kakao:';

  static final RegExp _digits = RegExp(r'^\d+$');

  Future<GooglePlace?> _kakaoLookup(
    String name, {
    required double lat,
    required double lng,
    required String cacheKey,
    String savedId = '',
  }) async {
    if (savedId.startsWith(kakaoIdPrefix)) {
      final byId = await lookupById(savedId);
      if (byId != null) return byId;
    }
    if (_cache.containsKey(cacheKey)) return _cache[cacheKey];
    var id = _digits.hasMatch(cacheKey) ? cacheKey : null;
    if (id == null) {
      // 코스에 저장된 장소(이름 + 좌표): 카카오에서 이름으로 찾아 300m 안 같은 이름
      try {
        final hits = await KakaoLocalService().searchKeyword(name, size: 5, x: lng, y: lat, radius: 1000);
        id = hits
            .where((p) => isSameName(name, p.name) && _meters(lat, lng, p.y, p.x) <= _sameNameMeters)
            .firstOrNull
            ?.id;
      } catch (e) {
        debugPrint('카카오 장소 찾기 실패 ($name): $e');
        return null;
      }
      if (id == null || id.isEmpty) {
        _cache[cacheKey] = null;
        return null;
      }
    }
    final found = await _kakaoById(id, name: name, lat: lat, lng: lng);
    // 받지 못했으면(연결 끊김 등) 기억하지 않고 다음에 다시 묻는다
    if (found != null) _cache[cacheKey] = found;
    return found;
  }

  Future<GooglePlace?> _kakaoById(String id, {String name = '', double lat = 0, double lng = 0}) async {
    final key = 'id:$kakaoIdPrefix$id';
    // id만으로 받은 것(이름·좌표 없음)은 이름을 아는 부름에서 다시 채운다 (2026-12-10 점검)
    final hit = _cache[key];
    if (hit != null && (name.isEmpty || hit.name.isNotEmpty)) return hit;
    final info = (await KakaoHoursService.fetch([id]))[id];
    if (info == null) return null;
    final place = fromKakao(id, info, name: name, lat: lat, lng: lng);
    _cache[key] = place;
    return place;
  }

  /// 화면에 띄울 수 있는 사진만. 카카오가 주는 사진 중 네이버 블로그 사진(pstatic.net)은 다른 사이트에서 띄우면
  /// 네이버가 막아서(Referer 확인) 웹에서는 빈 칸이 된다 → 웹에서는 뺀다 (2026-12-10 감나무집기사식당 6장 모두 네이버)
  static List<String> usablePhotos(List<String> photos, {bool web = kIsWeb}) =>
      web ? [for (final p in photos) if (!p.contains('pstatic.net')) p] : photos;

  static const List<String> _dayNames = ['일요일', '월요일', '화요일', '수요일', '목요일', '금요일', '토요일'];

  /// 카카오맵 정보 → [GooglePlace] 모양. 가격은 메뉴 가격 중간값을 1만원 구간으로 (예: 13,000원 → 1인 1~2만원)
  static GooglePlace fromKakao(String id, KakaoPlaceHours k, {String name = '', double lat = 0, double lng = 0}) {
    final median = k.medianPrice;
    final start = median == null ? null : (median ~/ 10000 == 0 ? 1 : median ~/ 10000 * 10000);
    String hm(int m) => '${(m ~/ 60 % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    // 카카오는 24시간 가게를 날마다 00:00~다음 날 00:00으로 준다. 영업 판단은 이 구간 그대로 이어 보고
    // ([GooglePlace.isOpenFor]), 요일별 글만 '24시간 영업'으로 쓴다. 닫는 시각 없는 구간으로 바꾸면
    // 하루만 24시간인 가게도 매일 연 걸로 보게 된다 (2026-12-10 점검)
    final periods = k.periods;
    bool allDay((int, int, int?, int?) p) => p.$3 == null || (p.$2 == 0 && p.$4 == 0 && p.$3 == (p.$1 + 1) % 7);
    final photos = usablePhotos(k.photos.isNotEmpty ? k.photos : [if (k.photo.isNotEmpty) k.photo]);
    return GooglePlace(
      id: '$kakaoIdPrefix$id',
      name: name,
      address: '',
      lat: lat,
      lng: lng,
      rating: k.rating,
      userRatingCount: k.reviews,
      primaryType: '',
      googleMapsUri: 'https://place.map.kakao.com/$id',
      photoNames: photos,
      priceStart: start,
      priceEnd: start == null ? null : (start <= 1 ? 10000 : start + 10000),
      openPeriods: periods,
      weekdayHours: periods == null
          ? const []
          : [
              for (var d = 1; d <= 7; d++)
                () {
                  final day = d % 7;
                  final today = [for (final p in periods) if (p.$1 == day) p];
                  if (today.isEmpty) return '${_dayNames[day]}: 휴무일';
                  return '${_dayNames[day]}: ${today.map((p) => allDay(p) ? '24시간 영업' : '${hm(p.$2)}~${hm(p.$4 ?? 0)}').join(', ')}';
                }(),
            ],
      phone: k.phone,
    );
  }

  // ── 카카오 가게 → Google 장소 id 기억 (기기에 30일) ──
  // Google 약관상 Places 정보는 오래 저장할 수 없지만 장소 id는 저장해도 된다. 그래서 "이 가게 = 이 Google id"
  // 또는 "Google에 없음"(빈 문자열)만 저장한다. 앱을 다시 켜도 같은 동네를 다시 추천할 때 이름 검색을 건너뛰어
  // Google 요금이 줄어든다 (id 조회가 이름 검색보다 싸고, Google에 없는 가게는 아예 다시 묻지 않는다).
  static const savedIdDays = 30;

  /// "Google에 없음"은 이 기간만 기억한다. 맞추는 방법이 바뀌거나(예: 폐업 확인 재검색) 가게가 새로
  /// 등록될 수 있어서 길게 두지 않는다. (2026-11-25 사용 테스트 S1: 전에는 30일 동안 다시 묻지 않았다)
  static const notFoundDays = 3;

  /// 저장할 때 "Google에 없음" 표시. 예전 방식(빈 문자열)으로 저장한 "없음"은 폐업 확인 재검색 전에 정한 것이라
  /// 읽을 때 버린다 (한 번 다시 찾는다).
  /// 'none:3' (2026-11-25): 같은 건물 이름 판단을 넓혀서(카카오 '카페마메' = Google '마메') 그 전에 저장한 'none:2'도 버린다.
  static const notFoundMark = 'none:3';
  /// 저장된 값({key: [googleId, 저장 시각(ms)]})에서 [savedIdDays]일이 안 지난 것만
  static ({Map<String, String> ids, Map<String, int> savedAt}) parseSavedIds(String? raw, {required DateTime now}) {
    final ids = <String, String>{};
    final savedAt = <String, int>{};
    if (raw == null || raw.isEmpty) return (ids: ids, savedAt: savedAt);
    final oldest = now.subtract(const Duration(days: savedIdDays)).millisecondsSinceEpoch;
    final oldestNotFound = now.subtract(const Duration(days: notFoundDays)).millisecondsSinceEpoch;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return (ids: ids, savedAt: savedAt);
    for (final e in decoded.entries) {
      final v = e.value;
      if (v is! List || v.length < 2 || v[1] is! num) continue;
      final at = (v[1] as num).toInt();
      if (at < oldest) continue;
      final id = v[0].toString();
      // 예전 방식의 "Google에 없음"(빈 문자열, 'none:2' 같은 예전 표시)은 버리고, 새 표시는 [notFoundDays]일만 (S1)
      if (id.isEmpty || (id.startsWith('none:') && id != notFoundMark)) continue;
      if (id == notFoundMark) {
        if (at < oldestNotFound) continue;
        ids[e.key] = '';
      } else {
        ids[e.key] = id;
      }
      savedAt[e.key] = at;
    }
    return (ids: ids, savedAt: savedAt);
  }

  /// Google 장소 id로 정보를 가져온다. (앱이 켜져 있는 동안 기억)
  Future<GooglePlace?> lookupById(String googlePlaceId, {bool rethrowErrors = false}) async {
    // 2026-12-10 카카오맵으로 바꿈: 'kakao:' id만 읽는다. 예전 코스에 남은 Google id는 null → 이름 + 좌표로 다시 찾는다
    if (googlePlaceId.startsWith(kakaoIdPrefix)) return _kakaoById(googlePlaceId.substring(kakaoIdPrefix.length));
    return null;
  }

  /// 사진 주소 여러 장 (장소 정보 화면의 사진 넘겨 보기)
  List<String> photoUrlsOf(GooglePlace info, {int max = 5}) => [
        for (final name in info.photoNames.take(max)) _places.photoUrl(name, maxWidth: 800),
      ];

  /// 가격대 문구 (모르면 빈 문자열). 1인 가격 범위가 있으면 함께 (예: "보통 · 1인 2~3만원")
  static String priceLabel(GooglePlace info) {
    final level = switch (_priceRank(info.priceLevel)) {
      0 => '무료',
      1 => '저렴한 편',
      2 => '보통',
      3 => '비싼 편',
      4 => '매우 비싼 편',
      _ => '',
    };
    final range = priceRangeLabel(info);
    return [level, range].where((s) => s.isNotEmpty).join(' · ');
  }

  /// 1인 가격 범위 문구 (예: "1인 1~2만원", "1인 ~1만원", "1인 5만원~"). 모르면 빈 문자열
  static String priceRangeLabel(GooglePlace info) {
    final start = info.priceStart;
    final end = info.priceEnd;
    if (start == null) return '';
    String man(int won) => won % 10000 == 0 ? '${won ~/ 10000}' : (won / 10000).toStringAsFixed(1);
    // Google은 "1만원 이하"를 1~10000으로 준다.
    if (start <= 1) return end == null ? '' : '1인 ~${man(end)}만원';
    if (end == null) return '1인 ${man(start)}만원~';
    return '1인 ${man(start)}~${man(end)}만원';
  }

  /// 여러 가게를 한 번에 (동시에) 조회한다.
  Future<Map<String, GooglePlace?>> lookupAll(List<KakaoPlace> places) async {
    // 카카오맵 정보는 한 번에 묻는다 (가게마다 따로 부르지 않게)
    await KakaoHoursService.fetch([for (final p in places) p.id]);
    final results = await Future.wait(places.map(lookup));
    return {
      for (var i = 0; i < places.length; i++) _key(places[i]): results[i],
    };
  }

  static String keyOf(KakaoPlace place) => _key(place);

  /// 이 가게를 후보에서 뺄 이유 (없으면 null)
  /// - 폐업·휴업, 그 시간에 문을 닫음(R2), 예산보다 비쌈, '너무 비싼 곳' 피하기
  /// [stayMinutes]: 이 칸에 머무는 시간. 머무는 동안 계속 열려 있어야 한다.
  /// (2026-11-25 사용 테스트 S5: 전에는 칸 길이와 상관없이 60분만 봐서, 22시에 닫는 분식집이 21:00~22:10 칸에 들어갔다)
  static String? excludeReason(
    GooglePlace info,
    CourseFlowData data, {
    required DateTime visitAt,
    int stayMinutes = 60,
    String categoryName = '',
  }) {
    if (info.businessStatus == 'CLOSED_PERMANENTLY' ||
        info.businessStatus == 'CLOSED_TEMPORARILY') {
      return '폐업·휴업';
    }
    if (!info.isOpenFor(visitAt, stayMinutes: stayMinutes)) return '그 시간에 영업 안 함';

    final rating = info.rating;
    if (rating != null &&
        info.userRatingCount >= minReviewsToJudge &&
        rating < lowRating) {
      return '평점 낮음';
    }

    if (overBudget(info, data.budget, categoryName: categoryName)) return overBudgetReason;
    if (data.avoidFactors.contains('너무 비싼 곳') && tooExpensive(info)) return '너무 비쌈';
    return null;
  }

  /// [excludeReason]의 '예산 초과'. 다른 기준은 모두 통과했다는 뜻이라, 칸에 남는 곳이 하나도 없으면 다시 넣는다
  /// (CourseApiService, 2026-11-25 사용 테스트 S29·S27: 예산 '~1만원'에 맞는 식당이 없어서 식사 칸이 통째로 빠졌다)
  static const String overBudgetReason = '예산 초과';

  /// 영업시간을 아는 가게인지 (Google에 있고 요일별 영업시간이 있음)
  static bool hoursKnown(GooglePlace? info) {
    final periods = info?.openPeriods;
    return periods != null && periods.isNotEmpty;
  }

  /// 영업시간을 모르는 가게를 넣기엔 위험한 시간인지 (2026-11-25 사용 테스트 S2).
  /// 영업시간을 모르면 '열려 있음'으로 보는데, 이른 아침·밤에는 문 닫은 곳이 많다.
  /// 실측: 독립서점 22:10~23:00, 소품샵 토 10:00, 평일 19:30 미술관이 영업시간 모르는 채로 들어갔다.
  /// - 술집: 17시 전에 시작하거나 새벽 2시를 넘기면
  /// - 활동(전시·소품샵·공방 등): 11시 전에 시작하거나 20시를 넘기면
  /// - 식사·카페: 10시 30분 전에 시작하거나 21시 30분을 넘기면
  static bool riskyWithoutHours(String slot, DateTime visitAt, int stayMinutes) {
    final start = visitAt.hour * 60 + visitAt.minute;
    // 자정을 넘긴 새벽 시작(0~5시)은 전날 밤의 연장으로 본다
    final from = start < 6 * 60 ? start + 24 * 60 : start;
    final end = from + stayMinutes;
    return switch (slot) {
      '술집' => from < 17 * 60 || end > 26 * 60,
      '활동' => from < 11 * 60 || end > 20 * 60,
      _ => from < 10 * 60 + 30 || end > 21 * 60 + 30,
    };
  }

  /// 1인 예산의 윗값(원). '5만원~'이나 모르는 값은 null (제한 없음)
  static int? budgetMaxWon(String? budget) => switch (budget) {
        '~1만원' => 10000,
        '1~2만원' => 20000,
        '2~3만원' => 30000,
        '3~5만원' => 50000,
        _ => null,
      };

  /// 1인 가격 범위가 없을 때 쓰는 가격대(priceLevel) 상한.
  /// 한국 가게 실측(2026-11-24, 성수·홍대 20곳): 저렴한 편 = 1만원 이하·1~2만원, 보통 = 2~3만원, 비싼 편 = 2~8만원.
  /// (예전에는 1~2만원 예산에 '보통'까지 허용해서 2~3만원 가게가 통과했다)
  static int? _budgetCap(String? budget) => switch (budget) {
        '~1만원' || '1~2만원' => 1,
        '2~3만원' => 2,
        '3~5만원' => 3,
        _ => null,
      };

  /// 예산을 넘는 가게인지. 1인 가격 범위가 있으면 가장 싼 쪽이 예산 윗값 이상일 때
  /// (예: 1~2만원 예산에 "2~3만원" 가게), 없으면 가격대로 본다. 둘 다 모르면 넘지 않는 것으로 본다.
  static bool overBudget(GooglePlace info, String? budget, {String categoryName = ''}) {
    final max = budgetMaxWon(budget);
    if (max == null) return false;
    final start = info.priceStart;
    if (start != null) return start >= max;
    final level = _priceRank(info.priceLevel) ?? pricyCategoryRank(categoryName);
    final cap = _budgetCap(budget);
    return level != null && cap != null && level > cap;
  }

  /// 1인 가격이 시작하는 값(원)을 어림한다. 1인 가격 범위가 있으면 그 시작값, 없으면 가격대([priceLevel])로,
  /// 그것도 없으면 비싼 업종([pricyCategoryRank])으로 어림한다. 모두 모르면 null.
  /// 가격대 실측(2026-11-24, [_budgetCap]): 저렴한 편 = 1만원 이하·1~2만원, 보통 = 2~3만원, 비싼 편 = 2~8만원.
  /// 2026-12-08 (혼자 코스 시험 S22, 스테이크 + 예산 1~2만원): 예산을 넘는 곳을 싼 순으로 다시 넣을 때
  /// 가격을 모르는 곳을 맨 뒤로 보내서, 1인 10만원부터인 가게가 '비싼 편' 스테이크집보다 앞에 섰다.
  static int? estimatedPriceStart(GooglePlace info, {String categoryName = ''}) {
    final start = info.priceStart;
    if (start != null) return start;
    return switch (_priceRank(info.priceLevel) ?? pricyCategoryRank(categoryName)) {
      0 => 0,
      1 => 10000,
      2 => 20000,
      3 => 40000,
      4 => 80000,
      _ => null,
    };
  }

  /// Google에 가격이 없을 때 업종으로 어림한 가격대 (비싼 업종만 3, 나머지는 모름 null).
  /// 2026-12-08 시연 시나리오 점검 D12: 예산 1~2만원인 친구가 있는데 가격 정보 없는 스테이크집(로리스더프라임립)이 뽑혔다.
  static int? pricyCategoryRank(String categoryName) =>
      _pricyWords.any(categoryName.contains) ? 3 : null;

  static const _pricyWords = ['스테이크', '오마카세', '한우', '파인다이닝', '코스요리', '랍스터', '프랑스음식', '뷔페 > 호텔', '참치회'];

  /// 가성비 좋은 곳 (2026-12-07 규칙 다시 짜기, 중요한 것 '가성비'): 가격대가 무료·저렴한 편이거나,
  /// 1인 가격 범위의 끝이 2만원 이하인 곳. 2만원은 가격대 실측(저렴한 편 = 1만원 이하·1~2만원, [_budgetCap])과 같은 선이다.
  /// 가격 정보가 없으면 false (모르는 곳을 싸다고 보지 않는다).
  static bool isGoodValue(GooglePlace info) {
    final end = info.priceEnd;
    if (end != null) return end <= 20000;
    final level = _priceRank(info.priceLevel);
    return level != null && level <= 1;
  }

  /// '너무 비싼 곳'으로 빼는 가게: 매우 비쌈이거나 1인 5만원 이상부터 시작하는 곳.
  /// (모임 만족도는 이보다 한 단계 낮은 '비싼 편'부터 깎는다. 빼는 건 확실히 비싼 곳만)
  static bool tooExpensive(GooglePlace info) =>
      (_priceRank(info.priceLevel) ?? 0) >= 4 || (info.priceStart ?? 0) >= 50000;

  /// 1=저렴 … 4=매우 비쌈 (무료는 0, 모르면 null)
  static int? _priceRank(String level) => switch (level) {
        'PRICE_LEVEL_FREE' => 0,
        'PRICE_LEVEL_INEXPENSIVE' => 1,
        'PRICE_LEVEL_MODERATE' => 2,
        'PRICE_LEVEL_EXPENSIVE' => 3,
        'PRICE_LEVEL_VERY_EXPENSIVE' => 4,
        _ => null,
      };

  /// AI에게 보여 줄 한 줄 정보 (예: "평점 4.5(120) · 보통 가격(1인 2~3만원)")
  /// 리뷰가 적으면 평점 대신 "리뷰 2개뿐"으로 알려서 AI가 별점을 믿지 않게 한다.
  static String summaryFor(GooglePlace info) {
    final level = switch (_priceRank(info.priceLevel)) {
      1 => '저렴한 편',
      2 => '보통 가격',
      3 => '비싼 편',
      4 => '매우 비쌈',
      _ => '',
    };
    final range = priceRangeLabel(info);
    final parts = <String>[
      if (ratingReliable(info.rating, info.userRatingCount))
        '평점 ${info.rating!.toStringAsFixed(1)}(${info.userRatingCount})'
      else if (info.userRatingCount > 0)
        '리뷰 ${info.userRatingCount}개뿐',
      level.isEmpty ? range : (range.isEmpty ? level : '$level($range)'),
    ]..removeWhere((p) => p.isEmpty);
    return parts.join(' · ');
  }

  /// 카드에 보여 줄 사진 주소 (없으면 빈 문자열)
  String photoUrlOf(GooglePlace info) =>
      info.photoNames.isEmpty ? '' : _places.photoUrl(info.photoNames.first);

  /// 카카오 가게 이름과 Google 가게 이름이 같은 가게를 가리키는지.
  /// 지점명("하안사거리점")을 뺀 핵심 이름과 Google 이름의 글자쌍이
  /// 어느 한쪽 기준으로 60% 이상 겹치면 같다고 본다. (Google 이름이 더 짧은 경우도 있어서 양쪽을 본다)
  /// 예: "매머드커피 하안사거리점" ↔ "메머드커피(MMTH) 독산역점" 같음,
  ///     "철망산근린공원" ↔ "철망산공원" 같음,
  ///     "매머드커피 하안사거리점" ↔ "해머스미스커피광명하안점" 다름
  static bool isSameName(String kakaoName, String googleName) {
    final core = coreName(kakaoName);
    final target = normalizeName(googleName);
    if (core.isEmpty || target.isEmpty) return false;
    if (target.contains(core)) return true;

    final pairs = _bigrams(core);
    final targetPairs = _bigrams(target);
    if (pairs.isEmpty || targetPairs.isEmpty) return false;
    final shared = pairs.where(targetPairs.contains).length;
    // Google 이름 기준 비율은 "카페"처럼 너무 짧은 이름이 아무 데나 붙지 않게 3글자 이상일 때만 본다.
    return shared / pairs.length >= 0.6 ||
        (target.length >= 3 && shared / targetPairs.length >= 0.6);
  }

  /// 지점명("○○점")과 공백·기호를 뺀 가게 이름의 핵심. 예: "매머드커피 하안사거리점" → "매머드커피"
  static String coreName(String kakaoName) {
    final tokens = kakaoName.trim().split(RegExp(r'\s+'));
    if (tokens.length > 1 && tokens.last.endsWith('점')) tokens.removeLast();
    return normalizeName(tokens.join());
  }

  /// 소문자로 바꾸고 한글·영문·숫자만 남긴다.
  static String normalizeName(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^0-9a-z가-힣]'), '');

  static Set<String> _bigrams(String s) => {
        for (var i = 0; i + 1 < s.length; i++) s.substring(i, i + 2),
      };

  static double _meters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLng = rad(lng2 - lng1);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(h));
  }
}
