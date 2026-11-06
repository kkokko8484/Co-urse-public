import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import 'google_places_service.dart';
import 'kakao_local_service.dart';

/// 카카오 가게에 Google Places 정보(영업 상태, 영업시간, 가격대, 평점, 사진)를 붙인다.
/// (docs/specs/ai_course.md 4번)
/// - 같은 가게 찾기: "가게 이름"으로 좌표 근처를 검색하고, 100m 안에 있고 이름도 비슷할 때만 같은 가게로 본다.
///   이름이 똑같으면 300m, Google이 공원·궁궐처럼 넓은 곳이라고 하면 700m까지 본다. ([isSamePlace])
/// - Google 약관상 Places 정보는 오래 저장하지 않는다. 앱이 켜져 있는 동안만 메모리에 둔다.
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
    if (road.isNotEmpty && road == roadKey(googleAddress) && sameName) return true;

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

  /// 후보를 좋은 순으로 모으는 점수 (0~1). docs/specs/ai_course.md 4번
  /// - 평점 50%: 리뷰가 적으면 평균(3.8)쪽으로 당긴 평점 (리뷰 2개 5.0점이 리뷰 500개 4.5점을 이기지 않게)
  /// - 리뷰 수 25%: 많이 검증된 곳 (1000개면 만점, 로그)
  /// - 최근 블로그 글 25%: 요즘 인기 (최근 90일 15개면 만점)
  /// 정보가 없으면 그 항목은 평균 이하로 본다. (모르는 곳보다 검증된 곳을 먼저)
  static double qualityScore({double? rating, int reviews = 0, int? recentPosts}) {
    const priorRating = 3.8;
    const priorWeight = 20;
    final adjusted = rating == null
        ? priorRating
        : (rating * reviews + priorRating * priorWeight) / (reviews + priorWeight);
    final ratingPart = ((adjusted - 3.5) / 1.3).clamp(0.0, 1.0);
    final reviewPart = (math.log(reviews + 1) / math.log(1001)).clamp(0.0, 1.0);
    final blogPart = ((recentPosts ?? 0) / 15).clamp(0.0, 1.0);
    return 0.5 * ratingPart + 0.25 * reviewPart + 0.25 * blogPart;
  }

  /// 별점을 믿을 만큼 리뷰가 쌓였는지
  static bool ratingReliable(double? rating, int count) =>
      rating != null && count >= minReviewsForRating;

  bool get isConfigured => _places.isConfigured;

  static String _key(KakaoPlace place) =>
      place.id.isNotEmpty ? place.id : '${place.name}@${place.x},${place.y}';

  Future<GooglePlace?> lookup(KakaoPlace place) =>
      lookupAt(
        place.name,
        lat: place.y,
        lng: place.x,
        cacheKey: _key(place),
        phone: place.phone,
        address: place.roadAddressName,
      );

  /// 코스에 저장된 장소(이름 + 좌표)로 찾는다. 장소 정보 화면에서 쓴다.
  // ── 동시에 보내는 Google 조회 수 제한 ──
  static const int _maxConcurrent = 3;
  static int _running = 0;
  static final List<Completer<void>> _waiting = [];

  static Future<T> _throttled<T>(Future<T> Function() task) async {
    if (_running >= _maxConcurrent) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    _running++;
    try {
      return await task();
    } finally {
      _running--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }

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
    if (!_places.isConfigured) return null;
    if (googlePlaceId.isNotEmpty) {
      final byId = await lookupById(googlePlaceId, rethrowErrors: rethrowErrors);
      if (byId != null) return byId;
      // id로 못 찾으면(장소가 지워짐 등) 이름 + 위치로 다시 찾는다.
    }
    if (_cache.containsKey(cacheKey)) return _cache[cacheKey];

    GooglePlace? found;
    try {
      // 일정 탭처럼 여러 장소를 한꺼번에 조회하면 분당 한도에 걸리기 쉬워서
      // 동시에 [_maxConcurrent]개까지만 보내고, 실패하면 한 번만 다시 시도한다.
      Future<List<GooglePlace>> search() => _throttled(() => _places.searchText(
            name,
            maxResults: 3,
            lat: lat,
            lng: lng,
            radius: 300,
          ));
      List<GooglePlace> results;
      try {
        results = await search();
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        results = await search();
      }
      for (final g in results) {
        // 같은 건물의 다른 가게를 잡지 않도록 거리와 이름을 함께 본다.
        if (isSamePlace(
          name,
          g.name,
          meters: _meters(lat, lng, g.lat, g.lng),
          googleType: g.primaryType,
          kakaoPhone: phone,
          googlePhone: g.phone,
          kakaoAddress: address,
          googleAddress: g.address,
        )) {
          found = g;
          break;
        }
      }
    } catch (e) {
      debugPrint('Google 장소 정보 조회 실패 ($name): $e');
      if (rethrowErrors) rethrow;
      return null; // 실패는 저장하지 않고 다음에 다시 시도한다.
    }

    _cache[cacheKey] = found;
    return found;
  }

  /// Google 장소 id로 정보를 가져온다. (앱이 켜져 있는 동안 기억)
  Future<GooglePlace?> lookupById(String googlePlaceId, {bool rethrowErrors = false}) async {
    if (!_places.isConfigured || googlePlaceId.isEmpty) return null;
    final key = 'id:$googlePlaceId';
    if (_cache.containsKey(key)) return _cache[key];

    GooglePlace? found;
    try {
      try {
        found = await _throttled(() => _places.details(googlePlaceId));
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        found = await _throttled(() => _places.details(googlePlaceId));
      }
    } catch (e) {
      debugPrint('Google 장소 id 조회 실패 ($googlePlaceId): $e');
      if (rethrowErrors) rethrow;
      return null;
    }
    _cache[key] = found;
    return found;
  }

  /// 사진 주소 여러 장 (장소 정보 화면의 사진 넘겨 보기)
  List<String> photoUrlsOf(GooglePlace info, {int max = 5}) => [
        for (final name in info.photoNames.take(max)) _places.photoUrl(name, maxWidth: 800),
      ];

  /// 가격대 문구 (모르면 빈 문자열)
  static String priceLabel(GooglePlace info) => switch (_priceRank(info.priceLevel)) {
        0 => '무료',
        1 => '저렴한 편',
        2 => '보통',
        3 => '비싼 편',
        4 => '매우 비싼 편',
        _ => '',
      };

  /// 여러 가게를 한 번에 (동시에) 조회한다.
  Future<Map<String, GooglePlace?>> lookupAll(List<KakaoPlace> places) async {
    final results = await Future.wait(places.map(lookup));
    return {
      for (var i = 0; i < places.length; i++) _key(places[i]): results[i],
    };
  }

  static String keyOf(KakaoPlace place) => _key(place);

  /// 이 가게를 후보에서 뺄 이유 (없으면 null)
  /// - 폐업·휴업, 그 시간에 문을 닫음(R2), 예산보다 비쌈, '너무 비싼 곳' 피하기
  static String? excludeReason(
    GooglePlace info,
    CourseFlowData data, {
    required DateTime visitAt,
  }) {
    if (info.businessStatus == 'CLOSED_PERMANENTLY' ||
        info.businessStatus == 'CLOSED_TEMPORARILY') {
      return '폐업·휴업';
    }
    if (!info.isOpenFor(visitAt)) return '그 시간에 영업 안 함';

    final rating = info.rating;
    if (rating != null &&
        info.userRatingCount >= minReviewsToJudge &&
        rating < lowRating) {
      return '평점 낮음';
    }

    final level = _priceRank(info.priceLevel);
    if (level != null) {
      final cap = _budgetCap(data.budget);
      if (cap != null && level > cap) return '예산 초과';
      if (data.avoidFactors.contains('너무 비싼 곳') && level >= 4) {
        return '너무 비쌈';
      }
    }
    return null;
  }

  /// 1=저렴 … 4=매우 비쌈 (무료는 0, 모르면 null)
  static int? _priceRank(String level) => switch (level) {
        'PRICE_LEVEL_FREE' => 0,
        'PRICE_LEVEL_INEXPENSIVE' => 1,
        'PRICE_LEVEL_MODERATE' => 2,
        'PRICE_LEVEL_EXPENSIVE' => 3,
        'PRICE_LEVEL_VERY_EXPENSIVE' => 4,
        _ => null,
      };

  /// 설문 예산(1인)으로 허용하는 최고 가격대
  static int? _budgetCap(String? budget) => switch (budget) {
        '~1만원' => 1,
        '1~2만원' => 2,
        '3~5만원' => 3,
        _ => null,
      };

  /// AI에게 보여 줄 한 줄 정보 (예: "평점 4.5(120) · 보통 가격")
  /// 리뷰가 적으면 평점 대신 "리뷰 2개뿐"으로 알려서 AI가 별점을 믿지 않게 한다.
  static String summaryFor(GooglePlace info) {
    final parts = <String>[
      if (ratingReliable(info.rating, info.userRatingCount))
        '평점 ${info.rating!.toStringAsFixed(1)}(${info.userRatingCount})'
      else if (info.userRatingCount > 0)
        '리뷰 ${info.userRatingCount}개뿐',
      switch (_priceRank(info.priceLevel)) {
        1 => '저렴한 편',
        2 => '보통 가격',
        3 => '비싼 편',
        4 => '매우 비쌈',
        _ => '',
      },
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
