import 'dart:convert';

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
    this.openPeriods,
    this.weekdayHours = const [],
    this.phone = '',
  });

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

    for (final (openDay, openMin, closeDay, closeMin) in periods) {
      if (closeDay == null || closeMin == null) return true; // 24시간 영업
      final open = openDay * 24 * 60 + openMin;
      var close = closeDay * 24 * 60 + closeMin;
      if (close <= open) close += week; // 자정·주말을 넘겨 닫는 경우

      for (final t in [at, at + week]) {
        if (t >= open && t + stayMinutes <= close) return true;
      }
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
class GooglePlacesService {
  static const String _baseUrl =
      'https://places.googleapis.com/v1';

  /// 응답에 포함할 필드. 필드가 많을수록 요금 등급이 올라가므로 필요한 것만 요청한다.
  static const String _searchFieldMask =
      'places.id,places.displayName,places.formattedAddress,'
      'places.location,places.rating,places.userRatingCount,'
      'places.primaryType,places.googleMapsUri,places.photos,'
      'places.businessStatus,places.regularOpeningHours,places.priceLevel,'
      'places.nationalPhoneNumber';

  bool get isConfigured =>
      ApiKeys.googlePlacesApiKey.isNotEmpty;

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
        'X-Goog-Api-Key': ApiKeys.googlePlacesApiKey,
        'X-Goog-FieldMask': _searchFieldMask,
      },
      body: jsonEncode(body),
    );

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

  /// Google 장소 id로 정보를 가져온다. 장소가 없어졌으면 null.
  /// (Google 약관상 장소 id는 계속 저장해도 된다)
  Future<GooglePlace?> details(String placeId) async {
    if (!isConfigured) return null;

    final response = await http.get(
      Uri.parse('$_baseUrl/places/$placeId?languageCode=ko&regionCode=KR'),
      headers: {
        'X-Goog-Api-Key': ApiKeys.googlePlacesApiKey,
        // 검색과 같은 필드를 받는다. (상세 조회는 "places." 접두어 없이 쓴다)
        'X-Goog-FieldMask': _searchFieldMask.replaceAll('places.', ''),
      },
    );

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
    return '$_baseUrl/$photoName/media'
        '?maxWidthPx=$maxWidth'
        '&key=${ApiKeys.googlePlacesApiKey}';
  }
}
