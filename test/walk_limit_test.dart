import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 기준점에서 북쪽으로 [meters]m 떨어진 가게 (위도 1도 ≈ 111km)
KakaoPlace _north(String id, double meters) => KakaoPlace(
      id: id,
      name: id,
      categoryName: '음식점 > 카페',
      addressName: '',
      roadAddressName: '',
      phone: '',
      placeUrl: '',
      x: 126.97,
      y: 37.57 + meters / 111000,
      distance: 0,
    );

void main() {
  const from = (126.97, 37.57);

  group('장소 사이 도보 시간: 기준을 넘는 곳은 재 보지도 않는다', () {
    // 2026-11-24 버그 점검 M6: 가까운 순으로 다시 세우지 않는다. 후보 순서(확인한 곳 먼저, 좋은 순)를 그대로 둔다.
    test('후보 순서(좋은 순) 그대로, 일직선으로 걸어도 20분(1,340m)이 넘으면 뺀다, 같은 곳은 한 번만', () {
      final order = CourseApiService.withinWalkOrder(
        from,
        [_north('멀다', 1500), _north('조금', 1200), _north('가깝다', 300), _north('가깝다', 300)],
        20,
      );
      expect(order.map((p) => p.id), ['조금', '가깝다']);
    });

    test('다음 장소가 있으면 그곳까지도 일직선 기준 안인 곳만 (H2)', () {
      // 다음 장소는 북쪽 1,200m. 남쪽 300m는 다음 장소까지 1,500m라 10분(670m) 기준을 넘는다.
      const next = (126.97, 37.57 + 1200 / 111000);
      final order = CourseApiService.withinWalkOrder(
        from,
        [_north('남쪽', -300), _north('가운데', 600)],
        10,
        to: next,
      );
      expect(order.map((p) => p.id), ['가운데']);
    });

    test("'걷는 거리가 먼 곳'을 피하면 10분(670m) 안만", () {
      final order = CourseApiService.withinWalkOrder(from, [_north('a', 300), _north('b', 900)], 10);
      expect(order.map((p) => p.id), ['a']);
    });

    test('일직선 거리가 기준 안이라고 통과는 아니다 (실제 길은 따로 잰다), 순서만 정한다', () {
      // 1,300m는 일직선 19.4분이라 후보에는 남지만, 실제 길(어림 25분)로 다시 재서 넘으면 쓰지 않는다.
      expect(CourseApiService.withinWalkOrder(from, [_north('a', 1300)], 20).length, 1);
      expect(CourseApiService.walkMinutesFor(1300), greaterThan(20));
    });
  });
}
