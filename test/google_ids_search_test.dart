import 'dart:math' as math;

import 'package:course_app/services/google_places_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 이름 검색(id만, 무료)을 가게 둘레 네모 안으로만 제한하는지
void main() {
  double meters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLng = (lng2 - lng1) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(a));
  }

  test('네모는 가게 좌표에서 동서남북으로 700m', () {
    const lat = 37.5445, lng = 127.0560; // 성수
    final box = GooglePlacesService.rectangleAround(lat, lng, 700);
    final low = box['low'] as Map<String, double>;
    final high = box['high'] as Map<String, double>;

    expect(low['latitude']! < lat && lat < high['latitude']!, isTrue);
    expect(low['longitude']! < lng && lng < high['longitude']!, isTrue);
    expect(meters(lat, lng, high['latitude']!, lng), closeTo(700, 5));
    expect(meters(lat, lng, lat, high['longitude']!), closeTo(700, 5));
    expect(meters(lat, lng, low['latitude']!, lng), closeTo(700, 5));
  });
}
