import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';

/// 경로 위 안내 지점 (예: "횡단보도 후 보행자도로 을 따라 50m 이동")
class TmapGuidePoint {
  final double lng;
  final double lat;
  final String description;

  /// TMAP 회전 코드. 12 좌회전, 13 우회전, 14 유턴, 211~217 횡단보도, 201 도착 등
  final int turnType;

  const TmapGuidePoint({
    required this.lng,
    required this.lat,
    required this.description,
    required this.turnType,
  });
}

/// TMAP 보행자 경로 결과
class TmapWalkRoute {
  final int distanceMeters; // 총 보행 거리 (m)
  final int durationSeconds; // 총 소요 시간 (초)

  /// 실제 도보 경로 좌표 목록. 각 항목은 (경도, 위도) 입니다.
  /// 지도에 경로 선을 그릴 때 사용합니다.
  final List<(double, double)> path;

  /// 턴바이턴 안내 지점 (경로 순서대로). 도보 안내 모드에서 사용합니다.
  final List<TmapGuidePoint> guides;

  const TmapWalkRoute({
    required this.distanceMeters,
    required this.durationSeconds,
    this.path = const [],
    this.guides = const [],
  });
}

/// SK open API - TMAP 보행자 경로안내 API
/// 좌표는 카카오와 같은 WGS84 (x = 경도, y = 위도) 를 사용합니다.
class TmapService {
  static const String _pedestrianUrl =
      'https://apis.openapi.sk.com/tmap/routes/pedestrian?version=1';

  /// 요청 하나를 기다리는 최대 시간. 넘으면 실패(null)로 보고 부르는 쪽이 추정치를 쓴다.
  /// (2026-11-24 버그 점검 H11: 와이파이가 끊기면 걷는 시간 확인·길찾기가 끝없이 멈췄다)
  static const Duration timeout = Duration(seconds: 10);

  bool get isConfigured => ApiKeys.tmapAppKey.isNotEmpty;

  /// 같은 구간을 여러 번 묻지 않도록 앱 전체가 함께 쓰는 기억.
  /// 2026-11-25 발표회: 무료 한도(보행자 경로 하루 1,000건)를 아끼려고 넣었다.
  /// 추천 엔진이 잰 구간을 추천·저장·일정·모임 화면이 열릴 때마다 다시 묻지 않는다.
  /// TMAP 약관상 받은 데이터를 24시간 넘게 쓰지 않으므로 24시간이 지나면 다시 묻는다.
  static final Map<String, (DateTime, TmapWalkRoute)> _remembered = {};

  /// 같은 구간을 동시에 물으면(예: 화면 두 곳이 한꺼번에) 요청 하나만 보낸다.
  static final Map<String, Future<TmapWalkRoute?>> _asking = {};

  static const Duration _rememberFor = Duration(hours: 24);

  /// 좌표를 소수 5자리(약 1m)로 맞춘 구간 이름. 방향이 다르면 다른 구간이다.
  static String _segmentKey(double startX, double startY, double endX, double endY) =>
      '${startX.toStringAsFixed(5)},${startY.toStringAsFixed(5)}>${endX.toStringAsFixed(5)},${endY.toStringAsFixed(5)}';

  /// 두 지점 사이의 실제 도보 경로 거리/시간을 조회합니다.
  /// 키가 없거나 요청이 실패하면 null 을 반환합니다. (호출하는 쪽에서 추정치로 대체)
  /// 24시간 안에 같은 구간을 물은 적이 있으면 TMAP을 다시 부르지 않습니다. 실패는 기억하지 않습니다.
  Future<TmapWalkRoute?> pedestrianRoute({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    String startName = '출발지',
    String endName = '도착지',
  }) async {
    if (!isConfigured) {
      debugPrint('TMAP_APP_KEY 가 없어 도보 경로 조회를 건너뜁니다.');
      return null;
    }

    final key = _segmentKey(startX, startY, endX, endY);
    final remembered = _remembered[key];
    if (remembered != null && DateTime.now().difference(remembered.$1) < _rememberFor) {
      return remembered.$2;
    }
    final asking = _asking[key];
    if (asking != null) return asking;

    final request = _request(
      startX: startX,
      startY: startY,
      endX: endX,
      endY: endY,
      startName: startName,
      endName: endName,
    );
    _asking[key] = request;
    try {
      final route = await request;
      if (route != null) _remembered[key] = (DateTime.now(), route);
      return route;
    } finally {
      _asking.remove(key);
    }
  }

  Future<TmapWalkRoute?> _request({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    required String startName,
    required String endName,
  }) async {
    try {
      final response = await http.post(
        Uri.parse(_pedestrianUrl),
        headers: {
          'appKey': ApiKeys.tmapAppKey,
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({
          'startX': startX.toString(),
          'startY': startY.toString(),
          'endX': endX.toString(),
          'endY': endY.toString(),
          // TMAP 은 출발/도착지 이름을 UTF-8 URL 인코딩해서 받습니다.
          'startName': Uri.encodeComponent(startName),
          'endName': Uri.encodeComponent(endName),
          'reqCoordType': 'WGS84GEO',
          'resCoordType': 'WGS84GEO',
          'searchOption': '0', // 0: 추천 경로
        }),
      ).timeout(timeout);

      // 204: 경로를 찾지 못함 (출발/도착이 너무 멀거나 국내 도보 경로 범위 밖)
      if (response.statusCode == 204) {
        debugPrint('TMAP 보행자 경로 없음(204): ($startY, $startX) → ($endY, $endX)');
        return null;
      }

      if (response.statusCode != 200) {
        debugPrint('TMAP 보행자 경로 오류: ${response.statusCode} ${response.body}');
        return null;
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;

      final features = decoded['features'];
      if (features is! List) return null;

      int? distance;
      int? duration;
      final path = <(double, double)>[];
      final guides = <TmapGuidePoint>[];

      for (final feature in features.whereType<Map<String, dynamic>>()) {
        // 총 거리/시간은 출발지(SP) feature 의 properties 에 들어 있습니다.
        final properties = feature['properties'];
        if (distance == null && properties is Map<String, dynamic>) {
          final totalDistance = properties['totalDistance'];
          final totalTime = properties['totalTime'];
          if (totalDistance is num && totalTime is num) {
            distance = totalDistance.round();
            duration = totalTime.round();
          }
        }

        // 경로 선은 geometry.type 이 LineString 인 feature 들의 좌표를 이어 붙인 것입니다.
        final geometry = feature['geometry'];

        // 안내 문구는 geometry.type 이 Point 인 feature 의 description 에 들어 있습니다.
        if (geometry is Map<String, dynamic> &&
            geometry['type'] == 'Point' &&
            properties is Map<String, dynamic>) {
          final point = geometry['coordinates'];
          final description = properties['description']?.toString() ?? '';
          if (point is List && point.length >= 2 && point[0] is num && point[1] is num && description.isNotEmpty) {
            guides.add(TmapGuidePoint(
              lng: (point[0] as num).toDouble(),
              lat: (point[1] as num).toDouble(),
              description: description,
              turnType: (properties['turnType'] as num?)?.toInt() ?? 0,
            ));
          }
        }

        if (geometry is Map<String, dynamic> && geometry['type'] == 'LineString') {
          final coordinates = geometry['coordinates'];
          if (coordinates is List) {
            for (final point in coordinates) {
              if (point is List && point.length >= 2 && point[0] is num && point[1] is num) {
                final next = ((point[0] as num).toDouble(), (point[1] as num).toDouble());
                if (path.isEmpty || path.last != next) path.add(next);
              }
            }
          }
        }
      }

      if (distance == null || duration == null) {
        debugPrint('TMAP 응답에서 totalDistance/totalTime 을 찾지 못했습니다.');
        return null;
      }

      return TmapWalkRoute(
        distanceMeters: distance,
        durationSeconds: duration,
        path: path,
        guides: guides,
      );
    } catch (e) {
      debugPrint('TMAP 보행자 경로 요청 실패: $e');
      return null;
    }
  }
}