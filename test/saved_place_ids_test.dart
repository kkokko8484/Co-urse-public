import 'dart:convert';

import 'package:course_app/services/place_info_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 13, 12);
  int daysAgo(int d) => now.subtract(Duration(days: d)).millisecondsSinceEpoch;

  group('기기에 저장한 Google 장소 id (30일)', () {
    test('30일이 안 지난 것만 쓴다. Google에 없던 가게는 빈 문자열', () {
      final raw = jsonEncode({
        '123': ['ChIJabc', daysAgo(3)],
        '456': [PlaceInfoService.notFoundMark, daysAgo(1)],
        '789': ['ChIJold', daysAgo(31)],
      });
      final saved = PlaceInfoService.parseSavedIds(raw, now: now);
      expect(saved.ids, {'123': 'ChIJabc', '456': ''});
      expect(saved.savedAt.keys, ['123', '456']);
    });

    // 2026-11-25 사용 테스트 S1: 'Google에 없음'은 [notFoundDays]일만 믿고 다시 찾는다 (그사이 Google에 올라왔을 수 있다).
    // 예전 방식의 빈 문자열 표시는 반경 안 찾기(locationRestriction)로 잘못 남은 것이 많아서 버린다.
    test("'Google에 없음'은 며칠만: 예전 빈 문자열 표시와 오래된 표시는 버린다", () {
      final raw = jsonEncode({
        'old-empty': ['', daysAgo(1)],
        // 같은 가게 판단을 바꾸기 전 표시 (Google id로 읽으면 안 된다)
        'old-mark': ['none:2', daysAgo(1)],
        'stale': [PlaceInfoService.notFoundMark, daysAgo(PlaceInfoService.notFoundDays + 1)],
        'fresh': [PlaceInfoService.notFoundMark, daysAgo(PlaceInfoService.notFoundDays - 1)],
      });
      final saved = PlaceInfoService.parseSavedIds(raw, now: now);
      expect(saved.ids, {'fresh': ''});
    });

    test('저장된 게 없거나 형식이 다르면 빈 목록', () {
      expect(PlaceInfoService.parseSavedIds(null, now: now).ids, isEmpty);
      expect(PlaceInfoService.parseSavedIds('', now: now).ids, isEmpty);
      expect(PlaceInfoService.parseSavedIds('[]', now: now).ids, isEmpty);
      expect(PlaceInfoService.parseSavedIds(jsonEncode({'1': 'x'}), now: now).ids, isEmpty);
    });
  });
}
