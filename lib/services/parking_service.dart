import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../config/api_keys.dart';
import '../models/transport.dart';
import 'kakao_local_service.dart';
import 'travel_time_service.dart';

/// 주차장 한 곳 (카카오 장소 검색 PK6)
class ParkingLot {
  final String name;

  /// 경도·위도
  final double x;
  final double y;

  /// 공영주차장인지 (이름에 '공영')
  final bool public;

  /// 찾은 기준(장소)에서 직선거리(m)
  final int meters;

  const ParkingLot({
    required this.name,
    required this.x,
    required this.y,
    this.public = false,
    this.meters = 0,
  });

  /// 장소까지 걷는 분 (직선 어림, 코스 엔진과 같은 식)
  int get walkMinutes => math.max(1, TransportRules.walkMinutesFor(meters.toDouble()));
}

/// 자차 코스의 주차장 찾기 (2026-12-05 이동 수단, docs/specs/transport_modes.md).
/// 장소 둘레 [radius]m 안 주차장 중 가장 가까운 곳. 공영주차장이 가장 가까운 곳보다 [publicExtraMeters]m 안쪽으로만
/// 더 멀면 공영을 고른다 (요금이 싸고 오래 세우기 좋다). 못 찾으면 null.
/// 같은 곳은 앱이 켜져 있는 동안 메모리에만 1시간 둔다 (저장하지 않는다).
class ParkingService {
  ParkingService({KakaoLocalService? local})
      : _local = local ?? KakaoLocalService(),
        _configured = local != null || ApiKeys.kakaoRestApiKey.isNotEmpty;

  final KakaoLocalService _local;
  final bool _configured;

  static const int radius = 500;
  static const int publicExtraMeters = 150;

  static final Map<String, (DateTime, ParkingLot?)> _kept = {};
  static final Map<String, Future<ParkingLot?>> _asking = {};

  /// 테스트용: 기억을 지운다
  @visibleForTesting
  static void forgetAll() {
    _kept.clear();
    _asking.clear();
  }

  /// [x]·[y](경도·위도) 둘레에서 세울 주차장. 검색이 실패하거나 없으면 null (카카오 키가 없으면 묻지 않는다)
  Future<ParkingLot?> nearest(double x, double y) async {
    if (!_configured) return null;
    final key = '${x.toStringAsFixed(4)},${y.toStringAsFixed(4)}';
    final kept = _kept[key];
    if (kept != null && DateTime.now().difference(kept.$1) < TravelTimeService.rememberFor) return kept.$2;
    final asking = _asking[key];
    if (asking != null) return asking;
    final request = () async {
      try {
        final places = await _local.searchCategory('PK6', x: x, y: y, radius: radius);
        final lot = pick(places, x, y);
        _kept[key] = (DateTime.now(), lot);
        return lot;
      } catch (e) {
        debugPrint('주차장 찾기 실패: $e');
        return null;
      }
    }();
    _asking[key] = request;
    try {
      return await request;
    } finally {
      _asking.remove(key);
    }
  }

  /// 검색 결과([places])에서 세울 곳: 가장 가까운 곳, 공영이 [publicExtraMeters]m 안쪽으로만 더 멀면 공영
  static ParkingLot? pick(List<KakaoPlace> places, double x, double y) {
    final lots = [
      for (final p in places)
        if (p.x != 0 && p.y != 0)
          ParkingLot(
            name: p.name,
            x: p.x,
            y: p.y,
            public: p.name.contains('공영'),
            meters: p.distance > 0 ? p.distance : (TravelTimeService.straightKm(x, y, p.x, p.y) * 1000).round(),
          ),
    ]..sort((a, b) => a.meters.compareTo(b.meters));
    if (lots.isEmpty) return null;
    final nearest = lots.first;
    if (nearest.public) return nearest;
    final public = lots.where((l) => l.public && l.meters - nearest.meters <= publicExtraMeters).firstOrNull;
    return public ?? nearest;
  }
}
