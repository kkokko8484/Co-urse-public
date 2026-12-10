import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';

class KakaoPlace {
  final String id;
  final String name;
  final String categoryName;
  final String addressName;
  final String roadAddressName;
  final String phone;
  final String placeUrl;
  final double x;
  final double y;
  final int distance;

  /// 카카오 업종 코드 (FD6 음식점, CE7 카페, MT1 대형마트, HP8 병원 등). 없으면 빈 문자열
  final String categoryGroupCode;

  const KakaoPlace({
    required this.id,
    required this.name,
    required this.categoryName,
    required this.addressName,
    required this.roadAddressName,
    required this.phone,
    required this.placeUrl,
    required this.x,
    required this.y,
    required this.distance,
    this.categoryGroupCode = '',
  });

  factory KakaoPlace.fromJson(
      Map<String, dynamic> json,
      ) {
    return KakaoPlace(
      id: json['id']?.toString() ?? '',
      name: json['place_name']?.toString() ?? '',
      categoryName:
      json['category_name']?.toString() ?? '',
      addressName:
      json['address_name']?.toString() ?? '',
      roadAddressName:
      json['road_address_name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      placeUrl:
      json['place_url']?.toString() ?? '',
      x: double.tryParse(
        json['x']?.toString() ?? '',
      ) ??
          0,
      y: double.tryParse(
        json['y']?.toString() ?? '',
      ) ??
          0,
      distance: int.tryParse(
        json['distance']?.toString() ?? '',
      ) ??
          0,
      categoryGroupCode: json['category_group_code']?.toString() ?? '',
    );
  }
}

class KakaoAddress {
  final String addressName;
  final String roadAddressName;
  final double x;
  final double y;

  /// 구/동 이름 (좌표 → 주소 변환 결과에만 채워짐)
  final String region2;
  final String region3;

  const KakaoAddress({
    required this.addressName,
    required this.roadAddressName,
    required this.x,
    required this.y,
    this.region2 = '',
    this.region3 = '',
  });

  String get shortName {
    final road = roadAddressName.trim();

    if (road.isNotEmpty) {
      final parts = road.split(' ');

      if (parts.length >= 3) {
        return '${parts[0]} ${parts[1]} ${parts[2]}';
      }

      return road;
    }

    final address = addressName.trim();
    final parts = address.split(' ');

    if (parts.length >= 3) {
      return '${parts[0]} ${parts[1]} ${parts[2]}';
    }

    return address;
  }
}

class KakaoLocalService {
  static const String _baseUrl =
      'https://dapi.kakao.com/v2/local';

  /// 요청 하나를 기다리는 최대 시간. 넘으면 TimeoutException(예외)으로 부르는 쪽의 오류 처리를 탄다.
  /// (2026-11-24 버그 점검 H11: 와이파이가 끊기면 코스 만드는 화면·검색이 끝없이 멈췄다)
  static const Duration timeout = Duration(seconds: 10);

  Map<String, String> get _headers => {
    'Authorization':
    'KakaoAK ${ApiKeys.kakaoRestApiKey}',
  };

  Future<List<KakaoPlace>> searchKeyword(
      String query, {
        int size = 15,
        double? x,
        double? y,
        int? radius,
      }) async {
    final params = <String, String>{
      'query': query,
      'size': size.toString(),
    };

    if (x != null && y != null) {
      params['x'] = x.toString();
      params['y'] = y.toString();
    }

    if (radius != null) {
      params['radius'] = radius.toString();
    }

    final uri = Uri.parse(
      '$_baseUrl/search/keyword.json',
    ).replace(
      queryParameters: params,
    );

    debugPrint('==============================');
    debugPrint('카카오 키워드 검색');
    debugPrint('검색어: $query');
    debugPrint('URL: $uri');

    final response = await http.get(
      uri,
      headers: _headers,
    ).timeout(timeout);

    debugPrint(
      '상태코드: ${response.statusCode}',
    );
    debugPrint(
      '응답: ${response.body}',
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Kakao Local API error: '
            '${response.statusCode} ${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw Exception(
        '카카오 API 응답 형식이 올바르지 않습니다.',
      );
    }

    final documents =
    decoded['documents'];

    if (documents is! List) {
      debugPrint('documents가 List가 아닙니다.');
      return [];
    }

    debugPrint(
      '검색 결과 개수: ${documents.length}',
    );

    final results = documents
        .whereType<Map<String, dynamic>>()
        .map(
          (item) => KakaoPlace.fromJson(item),
    )
        .toList();

    for (final item in results) {
      debugPrint(
        '장소: ${item.name} / '
            '${item.roadAddressName.isNotEmpty ? item.roadAddressName : item.addressName}',
      );
    }

    debugPrint('==============================');

    return results;
  }

  /// 탐색 검색의 '다른 동네' (2026-12-09): [x]·[y](경도·위도)에서 [minMeters] 밖, [maxMeters] 안인 곳을 가까운 순으로.
  /// 카카오는 한 검색어에 가까운 순으로 45곳(15곳씩 3쪽)까지만 준다. 그 안에서 고른다.
  /// 3쪽 첫 곳도 [minMeters] 안이면 앞쪽은 모두 근처라 3쪽만 본다 ('파스타'처럼 흔한 검색어는 요청 1번으로 끝난다).
  Future<List<KakaoPlace>> searchFarther(
    String query, {
    required double x,
    required double y,
    int minMeters = 5000,
    int maxMeters = 30000,
  }) async {
    Future<List<KakaoPlace>> page(int n) async {
      final uri = Uri.parse('$_baseUrl/search/keyword.json').replace(queryParameters: {
        'query': query,
        'x': x.toString(),
        'y': y.toString(),
        'sort': 'distance',
        'size': '15',
        'page': '$n',
      });
      final response = await http.get(uri, headers: _headers).timeout(timeout);
      if (response.statusCode != 200) {
        throw Exception('Kakao Local API error: ${response.statusCode} ${response.body}');
      }
      final decoded = jsonDecode(response.body);
      final documents = decoded is Map<String, dynamic> ? decoded['documents'] : null;
      if (documents is! List) return [];
      return documents.whereType<Map<String, dynamic>>().map(KakaoPlace.fromJson).toList();
    }

    final last = await page(3);
    final pages = last.isNotEmpty && last.first.distance <= minMeters
        ? [last]
        : [...await Future.wait([page(1), page(2)]), last];
    final seen = <String>{};
    return [
      for (final list in pages)
        for (final p in list)
          if (p.distance > minMeters && p.distance <= maxMeters && seen.add(p.id)) p,
    ]..sort((a, b) => a.distance.compareTo(b.distance));
  }

  /// 업종 묶음([code], 예: PK6 주차장)으로 [x]·[y](경도·위도) 둘레 [radius]m 안을 가까운 순으로 찾는다.
  /// (2026-12-05 자차 코스의 주차장 찾기, ParkingService)
  Future<List<KakaoPlace>> searchCategory(
    String code, {
    required double x,
    required double y,
    int radius = 500,
    int size = 15,
  }) async {
    final uri = Uri.parse('$_baseUrl/search/category.json').replace(
      queryParameters: {
        'category_group_code': code,
        'x': '$x',
        'y': '$y',
        'radius': '$radius',
        'sort': 'distance',
        'size': '$size',
      },
    );
    final response = await http.get(uri, headers: _headers).timeout(timeout);
    if (response.statusCode != 200) {
      throw Exception('Kakao Local API error: ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    final documents = decoded is Map<String, dynamic> ? decoded['documents'] : null;
    if (documents is! List) return [];
    return documents.whereType<Map<String, dynamic>>().map(KakaoPlace.fromJson).toList();
  }

  /// 브랜드 매장이 전국에 몇 곳인지: 그 업종 묶음(FD6 음식점·CE7 카페)에서 이름이 [brand]로 시작하는 곳을
  /// [pages]쪽(쪽마다 15곳)까지 센다. 다 차면 그 수 이상이라는 뜻 (카카오는 한 검색에 최대 45곳).
  /// 매장이 몇 곳뿐인 브랜드를 체인으로 보지 않으려고 쓴다 (ChainStore, 2026-12-02).
  Future<int> countStoresNamed(
    String brand, {
    required String categoryGroupCode,
    int pages = 2,
  }) async {
    String squash(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final head = squash(brand);
    var count = 0;
    for (var page = 1; page <= pages; page++) {
      final uri = Uri.parse('$_baseUrl/search/keyword.json').replace(
        queryParameters: {
          'query': brand,
          'category_group_code': categoryGroupCode,
          'page': '$page',
          'size': '15',
        },
      );
      final response = await http.get(uri, headers: _headers).timeout(timeout);
      if (response.statusCode != 200) {
        throw Exception('Kakao Local API error: ${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) break;
      final docs = (decoded['documents'] as List?) ?? const [];
      count += docs
          .whereType<Map>()
          .where((d) => squash(d['place_name']?.toString() ?? '').startsWith(head))
          .length;
      final isEnd = (decoded['meta'] as Map?)?['is_end'] == true;
      if (isEnd || docs.length < 15) break;
    }
    return count;
  }

  /// 좌표를 주소로 변환한다. (현재 위치 표시용)
  Future<KakaoAddress?> coordToAddress({
    required double x,
    required double y,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl/geo/coord2address.json',
    ).replace(
      queryParameters: {
        'x': x.toString(),
        'y': y.toString(),
      },
    );

    final response = await http.get(
      uri,
      headers: _headers,
    ).timeout(timeout);

    if (response.statusCode != 200) {
      throw Exception(
        'Kakao Coord2Address API error: '
            '${response.statusCode} ${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw Exception(
        '카카오 좌표 변환 API 응답 형식이 올바르지 않습니다.',
      );
    }

    final documents = decoded['documents'];

    if (documents is! List || documents.isEmpty) {
      return null;
    }

    final data = documents.first as Map<String, dynamic>;
    final road = data['road_address'] as Map<String, dynamic>?;
    final address = data['address'] as Map<String, dynamic>?;

    return KakaoAddress(
      addressName: address?['address_name']?.toString() ?? '',
      roadAddressName: road?['address_name']?.toString() ?? '',
      x: x,
      y: y,
      region2: address?['region_2depth_name']?.toString() ?? '',
      region3: address?['region_3depth_name']?.toString() ?? '',
    );
  }

  Future<List<KakaoAddress>> searchAddress(
      String query,
      ) async {
    final uri = Uri.parse(
      '$_baseUrl/search/address.json',
    ).replace(
      queryParameters: {
        'query': query,
        'size': '10',
      },
    );

    debugPrint('==============================');
    debugPrint('카카오 주소 검색');
    debugPrint('검색어: $query');
    debugPrint('URL: $uri');

    final response = await http.get(
      uri,
      headers: _headers,
    ).timeout(timeout);

    debugPrint(
      '상태코드: ${response.statusCode}',
    );
    debugPrint(
      '응답: ${response.body}',
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Kakao Address API error: '
            '${response.statusCode} ${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw Exception(
        '카카오 주소 API 응답 형식이 올바르지 않습니다.',
      );
    }

    final documents =
    decoded['documents'];

    if (documents is! List) {
      return [];
    }

    final results = documents.map((item) {
      final data =
      item as Map<String, dynamic>;

      final road =
      data['road_address']
      as Map<String, dynamic>?;

      final address =
      data['address']
      as Map<String, dynamic>?;

      return KakaoAddress(
        addressName:
        address?['address_name']
            ?.toString() ??
            data['address_name']
                ?.toString() ??
            '',
        roadAddressName:
        road?['address_name']
            ?.toString() ??
            '',
        x: double.tryParse(
          data['x']?.toString() ?? '',
        ) ??
            0,
        y: double.tryParse(
          data['y']?.toString() ?? '',
        ) ??
            0,
      );
    }).toList();

    debugPrint(
      '주소 검색 결과 개수: ${results.length}',
    );
    debugPrint('==============================');

    return results;
  }
}