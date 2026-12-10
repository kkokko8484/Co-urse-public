import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';

class GooglePlace {
  final String id;
  final String name;
  final String address;
  final double lat;
  final double lng;
  final double? rating;
  final int userRatingCount;
  final String primaryType;
  final String googleMapsUri;

  /// 사진 리소스 이름 (places/.../photos/...). 사진 URL은 [GooglePlacesService.photoUrl]로 만든다.
  final List<String> photoNames;

  /// 영업 상태: OPERATIONAL / CLOSED_TEMPORARILY / CLOSED_PERMANENTLY (모르면 빈 문자열)
  final String businessStatus;

  /// 가격대: PRICE_LEVEL_INEXPENSIVE ~ PRICE_LEVEL_VERY_EXPENSIVE (모르면 빈 문자열)
  final String priceLevel;

  /// 1인 가격 범위(원). Google이 1만원 단위 구간으로 준다 (예: 10000~20000, "1만원 이하"는 1~10000).
  /// 끝이 없으면 "그 이상". 모르면 null. 가격대(priceLevel)와 같은 요금 등급이라 더 들지 않는다. (2026-11-24 실측: 한국 가게에도 있음)
  final int? priceStart;
  final int? priceEnd;

  /// 정기 영업시간. (요일 0=일요일, 시작 분, 종료 분) 목록. 종료가 없으면 24시간 영업.
  /// 정보가 없으면 null.
  final List<(int, int, int?, int?)>? openPeriods;

  /// 요일별 영업시간 문구 (예: "월요일: 오전 11:00~오후 9:00"). 정보가 없으면 빈 목록.
  final List<String> weekdayHours;

  /// 전화번호 (없으면 빈 문자열)
  final String phone;

  const GooglePlace({
    required this.id,
    required this.name,
    required this.address,
    required this.lat,
    required this.lng,
    required this.rating,
    required this.userRatingCount,
    required this.primaryType,
    required this.googleMapsUri,
    required this.photoNames,
    this.businessStatus = '',
    this.priceLevel = '',
    this.priceStart,
    this.priceEnd,
    this.openPeriods,
    this.weekdayHours = const [],
    this.phone = '',
  });

  /// priceRange의 시작·끝 가격(원). {"startPrice": {"currencyCode": "KRW", "units": "10000"}} 모양이고,
  /// 원화가 아니거나 없으면 null.
  static int? _won(dynamic range, String key) {
    if (range is! Map<String, dynamic>) return null;
    final money = range[key];
    if (money is! Map<String, dynamic>) return null;
    final currency = money['currencyCode']?.toString() ?? '';
    if (currency.isNotEmpty && currency != 'KRW') return null;
    return int.tryParse(money['units']?.toString() ?? '');
  }

  /// [periods] JSON을 (여는 요일, 여는 시각(분), 닫는 요일, 닫는 시각(분))로 바꾼다.
  static List<(int, int, int?, int?)>? _parsePeriods(dynamic hours) {
    if (hours is! Map<String, dynamic>) return null;
    final periods = hours['periods'];
    if (periods is! List) return null;

    int minutes(Map<String, dynamic> point) =>
        ((point['hour'] as num?)?.toInt() ?? 0) * 60 +
        ((point['minute'] as num?)?.toInt() ?? 0);

    return [
      for (final p in periods.whereType<Map<String, dynamic>>())
        if (p['open'] is Map<String, dynamic>)
          (
            ((p['open'] as Map<String, dynamic>)['day'] as num?)?.toInt() ?? 0,
            minutes(p['open'] as Map<String, dynamic>),
            p['close'] is Map<String, dynamic>
                ? ((p['close'] as Map<String, dynamic>)['day'] as num?)?.toInt()
                : null,
            p['close'] is Map<String, dynamic>
                ? minutes(p['close'] as Map<String, dynamic>)
                : null,
          ),
    ];
  }

  /// [time]에 문을 열었고, 적어도 [stayMinutes]분은 더 열려 있는지.
  /// 영업시간 정보가 없으면 true (모르는 가게를 막지 않는다).
  bool isOpenFor(DateTime time, {int stayMinutes = 60}) {
    final periods = openPeriods;
    if (periods == null || periods.isEmpty) return true;

    const week = 7 * 24 * 60;
    // DateTime.weekday: 월=1 … 일=7 → Google: 일=0 … 토=6
    final at = (time.weekday % 7) * 24 * 60 + time.hour * 60 + time.minute;

    final spans = <(int, int)>[];
    for (final (openDay, openMin, closeDay, closeMin) in periods) {
      if (closeDay == null || closeMin == null) return true; // 24시간 영업
      final open = openDay * 24 * 60 + openMin;
      var close = closeDay * 24 * 60 + closeMin;
      if (close <= open) close += week; // 자정·주말을 넘겨 닫는 경우
      spans.add((open, close));
    }
    // 닫는 시각에 다음 구간이 바로 열리면 이어서 본다 (2026-12-10: 카카오는 24시간 가게를 날마다 00:00~다음 날 00:00으로
    // 주고, 11:00~24:00 + 00:00~02:00처럼 하루를 나눠 주기도 한다. 이어 보지 않으면 자정을 넘는 약속에 '닫음'이 됐다)
    int? reach(int t) {
      for (final (open, close) in spans) {
        for (final shift in const [0, week, -week]) {
          if (t >= open + shift && t < close + shift) return close + shift;
        }
      }
      return null;
    }
    for (final t in [at, at + week]) {
      var end = reach(t);
      final want = t + stayMinutes;
      var guard = 0;
      while (end != null && end < want && guard++ < 14) {
        end = reach(end);
      }
      if (end != null && end >= want) return true;
    }
    return false;
  }

  factory GooglePlace.fromJson(
      Map<String, dynamic> json,
      ) {
    final location =
    json['location'] as Map<String, dynamic>?;
    final displayName =
    json['displayName'] as Map<String, dynamic>?;
    final photos = json['photos'];

    return GooglePlace(
      id: json['id']?.toString() ?? '',
      name: displayName?['text']?.toString() ?? '',
      address:
      json['formattedAddress']?.toString() ?? '',
      lat: (location?['latitude'] as num?)?.toDouble() ?? 0,
      lng: (location?['longitude'] as num?)?.toDouble() ?? 0,
      rating: (json['rating'] as num?)?.toDouble(),
      userRatingCount:
      (json['userRatingCount'] as num?)?.toInt() ?? 0,
      primaryType:
      json['primaryType']?.toString() ?? '',
      googleMapsUri:
      json['googleMapsUri']?.toString() ?? '',
      photoNames: photos is List
          ? photos
          .whereType<Map<String, dynamic>>()
          .map((p) => p['name']?.toString() ?? '')
          .where((name) => name.isNotEmpty)
          .toList()
          : const [],
      businessStatus: json['businessStatus']?.toString() ?? '',
      priceLevel: json['priceLevel']?.toString() ?? '',
      priceStart: _won(json['priceRange'], 'startPrice'),
      priceEnd: _won(json['priceRange'], 'endPrice'),
      openPeriods: _parsePeriods(json['regularOpeningHours']),
      weekdayHours: [
        for (final line in ((json['regularOpeningHours'] as Map<String, dynamic>?)?[
                    'weekdayDescriptions'] as List<dynamic>? ??
                const []))
          line.toString(),
      ],
      phone: json['nationalPhoneNumber']?.toString() ?? '',
    );
  }
}

/// Google Places API (New) 연동.
/// 키는 `--dart-define=GOOGLE_PLACES_API_KEY=...`로 전달한다.
/// [GooglePlacesService.findStores]로 찾은 곳: 이름·주소·좌표·종류만 (평점·영업시간은 따로 조회)
class GoogleFoundPlace {
  final String id;
  final String name;
  final String address;
  final double lat;
  final double lng;
  final String primaryType;

  /// 종류 이름 (예: "중국 음식점"). 없으면 빈 글자
  final String typeLabel;
  final List<String> types;
  final String googleMapsUri;

  /// 폐업한 곳인지
  final bool closed;

  const GoogleFoundPlace({
    required this.id,
    required this.name,
    required this.address,
    required this.lat,
    required this.lng,
    this.primaryType = '',
    this.typeLabel = '',
    this.types = const [],
    this.googleMapsUri = '',
    this.closed = false,
  });

  factory GoogleFoundPlace.fromJson(Map<String, dynamic> json) {
    final location = json['location'] as Map<String, dynamic>?;
    final types = json['types'];
    return GoogleFoundPlace(
      id: json['id']?.toString() ?? '',
      name: (json['displayName'] as Map<String, dynamic>?)?['text']?.toString() ?? '',
      address: json['formattedAddress']?.toString() ?? '',
      lat: (location?['latitude'] as num?)?.toDouble() ?? 0,
      lng: (location?['longitude'] as num?)?.toDouble() ?? 0,
      primaryType: json['primaryType']?.toString() ?? '',
      typeLabel: (json['primaryTypeDisplayName'] as Map<String, dynamic>?)?['text']?.toString() ?? '',
      types: types is List ? [for (final t in types) t.toString()] : const [],
      googleMapsUri: json['googleMapsUri']?.toString() ?? '',
      closed: json['businessStatus']?.toString() == 'CLOSED_PERMANENTLY',
    );
  }
}

class GooglePlacesService {
  static const String _baseUrl =
      'https://places.googleapis.com/v1';

  /// 요청 하나를 기다리는 최대 시간. 넘으면 TimeoutException(예외)으로 부르는 쪽의 오류 처리를 탄다. (2026-11-24 버그 점검 H11)
  static const Duration timeout = Duration(seconds: 10);

  /// 응답에 포함할 필드. 필드가 많을수록 요금 등급이 올라가므로 필요한 것만 요청한다.
  static const String _searchFieldMask =
      'places.id,places.displayName,places.formattedAddress,'
      'places.location,places.rating,places.userRatingCount,'
      'places.primaryType,places.googleMapsUri,places.photos,'
      'places.businessStatus,places.regularOpeningHours,places.priceLevel,places.priceRange,'
      'places.nationalPhoneNumber';

  bool get isConfigured =>
      ApiKeys.googlePlacesApiKey.isNotEmpty;

  /// 구글 키는 우리 웹 주소에서 온 요청만 받게 막아 두었다 (Google Cloud 콘솔 키 제한, 2026-12-09 보안 점검 1번:
  /// 웹 파일에 든 키를 꺼내 가도 다른 곳에서는 못 쓰게). 브라우저는 페이지 주소를 알아서 붙이고,
  /// 휴대폰 앱·PC 시험 도구는 이 주소를 직접 붙인다. 서버 함수(functions/hotplaces.js)도 같은 값을 붙인다.
  static const String appReferer = 'https://course-80961.web.app/';

  /// 구글에 보낼 키 헤더 (웹이 아니면 출처 주소도. 브라우저는 출처 헤더를 직접 못 바꾼다)
  static Map<String, String> keyHeaders() => {
        'X-Goog-Api-Key': ApiKeys.googlePlacesApiKey,
        if (!kIsWeb) 'Referer': appReferer,
      };

  /// [photoUrl]로 만든 사진 주소를 Image.network로 띄울 때 넘길 헤더. 구글 사진 주소가 아니거나 웹이면 null
  static Map<String, String>? imageHeaders(String? url) =>
      !kIsWeb && url != null && url.startsWith(_baseUrl) ? const {'Referer': appReferer} : null;

  /// 키워드로 장소를 검색한다. 좌표를 주면 그 주변 결과를 우선한다.
  Future<List<GooglePlace>> searchText(
      String query, {
        int maxResults = 10,
        double? lat,
        double? lng,
        double radius = 2000,
      }) async {
    if (!isConfigured) {
      debugPrint('GOOGLE_PLACES_API_KEY가 없어 구글 장소 검색을 건너뜁니다.');
      return [];
    }

    final body = <String, dynamic>{
      'textQuery': query,
      'languageCode': 'ko',
      'regionCode': 'KR',
      'pageSize': maxResults,
    };

    if (lat != null && lng != null) {
      body['locationBias'] = {
        'circle': {
          'center': {
            'latitude': lat,
            'longitude': lng,
          },
          'radius': radius,
        },
      };
    }

    debugPrint('==============================');
    debugPrint('구글 장소 검색');
    debugPrint('검색어: $query');

    final response = await http.post(
      Uri.parse('$_baseUrl/places:searchText'),
      headers: {
        'Content-Type': 'application/json',
        ...keyHeaders(),
        'X-Goog-FieldMask': _searchFieldMask,
      },
      body: jsonEncode(body),
    ).timeout(timeout);

    debugPrint(
      '상태코드: ${response.statusCode}',
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Google Places API error: '
            '${response.statusCode} ${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw Exception(
        '구글 장소 API 응답 형식이 올바르지 않습니다.',
      );
    }

    // 결과가 없으면 places 필드 자체가 빠진다.
    final places = decoded['places'];

    if (places is! List) {
      debugPrint('검색 결과 없음');
      debugPrint('==============================');
      return [];
    }

    final results = places
        .whereType<Map<String, dynamic>>()
        .map((item) => GooglePlace.fromJson(item))
        .toList();

    for (final item in results) {
      debugPrint(
        '장소: ${item.name} / ${item.address} / 평점 ${item.rating ?? '-'}',
      );
    }

    debugPrint('==============================');

    return results;
  }

  /// 이름으로 검색해 **장소 id만** 받는다. id만 받는 검색(Text Search Essentials IDs Only)은 무료라서,
  /// 평점·영업시간은 맞는 id만 [details]로 가져온다. (평점까지 한 번에 받는 검색은 1,000번에 $35,
  /// id 검색 + 상세 조회는 $0 + $20. 2026-11-12)
  /// [lat]·[lng]를 주면 그 둘레 [radius]m 네모 안에서만 찾는다 (밖이면 결과 없음 = 조회할 것도 없음).
  /// [bias]: 네모 안으로 제한하지 않고 그 둘레를 먼저 찾는다 (locationBias). 네모 안 검색은 폐업한 곳을
  /// 결과에서 빼서, 폐업 여부를 확인할 때 쓴다. (2026-11-25 사용 테스트 S1)
  Future<List<String>> searchIds(
    String query, {
    int maxResults = 2,
    double? lat,
    double? lng,
    double radius = 700,
    bool bias = false,
  }) async {
    if (!isConfigured) return [];

    final body = <String, dynamic>{
      'textQuery': query,
      'languageCode': 'ko',
      'regionCode': 'KR',
      'pageSize': maxResults,
    };
    if (lat != null && lng != null) {
      body[bias ? 'locationBias' : 'locationRestriction'] = bias
          ? {
              'circle': {
                'center': {'latitude': lat, 'longitude': lng},
                'radius': radius,
              },
            }
          : {'rectangle': rectangleAround(lat, lng, radius)};
    }

    final response = await http.post(
      Uri.parse('$_baseUrl/places:searchText'),
      headers: {
        'Content-Type': 'application/json',
        ...keyHeaders(),
        // id만 요청해야 무료 등급이 된다. 다른 필드를 하나라도 넣으면 그 필드의 등급으로 청구된다.
        'X-Goog-FieldMask': 'places.id',
      },
      body: jsonEncode(body),
    ).timeout(timeout);
    if (response.statusCode != 200) {
      throw Exception('Google Places API error: ${response.statusCode} ${response.body}');
    }
    final decoded = jsonDecode(response.body);
    final places = decoded is Map<String, dynamic> ? decoded['places'] : null;
    if (places is! List) return [];
    return [
      for (final p in places.whereType<Map<String, dynamic>>())
        if ((p['id']?.toString() ?? '').isNotEmpty) p['id'].toString(),
    ];
  }

  /// 탐색 검색에서 카카오 지도에 없는 가게를 찾는다 (2026-12-09 '다른 동네'). 이름·주소·좌표·종류만 받는다.
  /// 평점·영업시간까지 받는 검색은 요금 등급이 높아서(Enterprise), 목록에 보이는 곳만 [details]로 따로 조회한다.
  /// [lat]·[lng] 둘레 [radius]m를 먼저 찾는다 (locationBias. 밖의 곳도 나올 수 있어 부르는 쪽이 거리로 거른다)
  Future<List<GoogleFoundPlace>> findStores(
    String query, {
    double? lat,
    double? lng,
    double radius = 30000,
    int maxResults = 10,
  }) async {
    if (!isConfigured) return [];
    final body = <String, dynamic>{
      'textQuery': query,
      'languageCode': 'ko',
      'regionCode': 'KR',
      'pageSize': maxResults,
      if (lat != null && lng != null)
        'locationBias': {
          'circle': {
            'center': {'latitude': lat, 'longitude': lng},
            'radius': math.min(radius, 50000.0),
          },
        },
    };
    final response = await http.post(
      Uri.parse('$_baseUrl/places:searchText'),
      headers: {
        'Content-Type': 'application/json',
        ...keyHeaders(),
        // Text Search Pro 등급 필드만 (평점·영업시간·전화는 넣지 않는다)
        'X-Goog-FieldMask': 'places.id,places.displayName,places.formattedAddress,places.location,'
            'places.primaryType,places.primaryTypeDisplayName,places.types,places.googleMapsUri,places.businessStatus',
      },
      body: jsonEncode(body),
    ).timeout(timeout);
    if (response.statusCode != 200) {
      throw Exception('Google Places API error: ${response.statusCode} ${response.body}');
    }
    final decoded = jsonDecode(response.body);
    final places = decoded is Map<String, dynamic> ? decoded['places'] : null;
    if (places is! List) return [];
    return [
      for (final p in places.whereType<Map<String, dynamic>>())
        if (GoogleFoundPlace.fromJson(p) case final found when found.id.isNotEmpty && found.name.isNotEmpty) found,
    ];
  }

  /// ([lat], [lng])에서 동서남북으로 [meters]씩 떨어진 네모 (Text Search locationRestriction 형식)
  static Map<String, dynamic> rectangleAround(double lat, double lng, double meters) {
    final dLat = meters / 111320;
    final dLng = meters / (111320 * math.cos(lat * math.pi / 180));
    return {
      'low': {'latitude': lat - dLat, 'longitude': lng - dLng},
      'high': {'latitude': lat + dLat, 'longitude': lng + dLng},
    };
  }

  /// Google 장소 id로 정보를 가져온다. 장소가 없어졌으면 null.
  /// (Google 약관상 장소 id는 계속 저장해도 된다)
  Future<GooglePlace?> details(String placeId) async {
    if (!isConfigured) return null;

    final response = await http.get(
      Uri.parse('$_baseUrl/places/$placeId?languageCode=ko&regionCode=KR'),
      headers: {
        ...keyHeaders(),
        // 검색과 같은 필드를 받는다. (상세 조회는 "places." 접두어 없이 쓴다)
        'X-Goog-FieldMask': _searchFieldMask.replaceAll('places.', ''),
      },
    ).timeout(timeout);

    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw Exception(
        'Google Places API error: ${response.statusCode} ${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) return null;
    return GooglePlace.fromJson(decoded);
  }

  /// [GooglePlace.photoNames]의 항목으로 이미지 URL을 만든다. Image.network에 바로 쓸 수 있다.
  String photoUrl(
      String photoName, {
        int maxWidth = 400,
      }) {
    // 2026-12-10 카카오맵으로 바꾼 뒤: 사진 이름 자리에 카카오 사진 주소가 그대로 들어 있다
    if (photoName.startsWith('http')) return photoName;
    return '$_baseUrl/$photoName/media'
        '?maxWidthPx=$maxWidth'
        '&key=${ApiKeys.googlePlacesApiKey}';
  }
}
