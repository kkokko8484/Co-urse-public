import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import 'travel_time_service.dart';

/// 버스·지하철 한 대의 도착 (서버 transitArrivals 답 하나). 예: text '3분 후', sub '2정거장 전' / '성수행'
class TransitArrival {
  final String text;
  final String sub;

  const TransitArrival({required this.text, this.sub = ''});

  /// '3분 후 · 2정거장 전'
  String get label => sub.isEmpty ? text : '$text · $sub';
}

/// 버스·지하철 실시간 도착 (2026-12-08, docs/specs/transport_modes.md 10절).
/// 서울 API가 http만이라 앱은 서버 함수 transitArrivals를 부른다. 받은 값은 저장하지 않는다.
/// 서울 밖 버스는 국토교통부 TAGO로 서버가 찾는다(타는 곳 좌표를 같이 보냄). 서울 밖 지하철은 실시간 정보가 없다.
class TransitArrivalService {
  TransitArrivalService({Future<List<Object?>> Function(List<Map<String, String>> rides)? call})
      : _call = call ?? _callServer;

  final Future<List<Object?>> Function(List<Map<String, String>> rides) _call;

  /// 서버가 한 번에 받는 타는 곳 수 (functions/transit.js MAX_RIDES)
  static const int maxRides = 4;

  static Future<List<Object?>> _callServer(List<Map<String, String>> rides) async {
    final result = await FirebaseFunctions.instanceFor(region: 'asia-northeast3')
        .httpsCallable('transitArrivals', options: HttpsCallableOptions(timeout: const Duration(seconds: 15)))
        .call({'rides': rides});
    final data = result.data;
    final list = data is Map ? data['results'] : null;
    return list is List ? list : const [];
  }

  /// 타는 것마다 도착 두 대까지. 못 받은 곳은 빈 목록. 서버 오류면 null (화면은 카카오맵 안내로).
  Future<List<List<TransitArrival>>?> arrivals(List<TransitRide> rides) async {
    final asked = rides.take(maxRides).toList();
    if (asked.isEmpty) return const [];
    try {
      final results = await _call([
        for (final r in asked)
          {
            'kind': r.kind,
            'line': r.line,
            'from': r.from,
            'next': r.next,
            // 서울 밖 버스는 서버가 좌표로 정류소를 찾는다 (2026-12-09)
            if (r.fromX != null && r.fromY != null) ...{'x': r.fromX!.toStringAsFixed(6), 'y': r.fromY!.toStringAsFixed(6)},
          },
      ]);
      return [
        for (var i = 0; i < asked.length; i++) parse(i < results.length ? results[i] : null),
      ];
    } catch (e) {
      debugPrint('실시간 도착 실패: $e');
      return null;
    }
  }

  /// 서버 답 하나 → 도착 목록 ({ok:true, arrivals:[{text, sub}]} 말고는 빈 목록)
  @visibleForTesting
  static List<TransitArrival> parse(Object? result) {
    if (result is! Map || result['ok'] != true) return const [];
    final list = result['arrivals'];
    if (list is! List) return const [];
    return [
      for (final a in list)
        if (a is Map && (a['text']?.toString() ?? '').isNotEmpty)
          TransitArrival(text: a['text'].toString(), sub: a['sub']?.toString() ?? ''),
    ];
  }
}
