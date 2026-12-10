import 'package:course_app/screens/walk_navigation_screen.dart';
import 'package:course_app/widgets/tmap_navigation_map.dart';
import 'package:flutter_test/flutter_test.dart';

/// 도보 길안내: 도착 판정(M26·L21), 지도가 생기기 전 명령 쌓아 두기(M28)
void main() {
  group('도착 판정은 실제 GPS 위치로만', () {
    test('GPS 정확도가 35m 안이고 장소까지 30m 안이면 도착', () {
      expect(isWalkArrival(accuracy: 10, straightMeters: 25), isTrue);
      expect(isWalkArrival(accuracy: 35, straightMeters: 30), isTrue);
      expect(isWalkArrival(accuracy: 10, straightMeters: 31), isFalse);
    });

    test('GPS 정확도가 35m보다 나쁘면 가까워도 도착이 아니다 (L21)', () {
      expect(isWalkArrival(accuracy: 36, straightMeters: 5), isFalse);
      expect(isWalkArrival(accuracy: 80, straightMeters: 0, remainingMeters: 0, offRouteMeters: 0), isFalse);
      // 아직 GPS 위치가 없으면(정확도 모름) 도착이 아니다
      expect(isWalkArrival(accuracy: double.infinity, straightMeters: 0), isFalse);
    });

    test('정확도를 알려 주지 않는 기기(0)는 그대로 믿는다', () {
      expect(isWalkArrival(accuracy: 0, straightMeters: 20), isTrue);
    });

    test('큰 장소: 핀까지는 멀어도 경로 위에서 남은 경로가 15m 안이면 도착 (L21)', () {
      expect(isWalkArrival(accuracy: 12, straightMeters: 80, remainingMeters: 12, offRouteMeters: 8), isTrue);
      expect(isWalkArrival(accuracy: 12, straightMeters: 80, remainingMeters: 16, offRouteMeters: 8), isFalse);
      // 경로에서 멀리 벗어나 있으면 남은 경로가 짧게 나와도 도착이 아니다
      expect(isWalkArrival(accuracy: 12, straightMeters: 80, remainingMeters: 5, offRouteMeters: 60), isFalse);
      // 남은 경로를 모르면 직선거리로만 본다
      expect(isWalkArrival(accuracy: 12, straightMeters: 80), isFalse);
    });
  });

  test('지도 위젯이 생기기 전에 보낸 명령도 버리지 않고 순서대로 쌓아 둔다 (M28)', () {
    final map = TmapNavigationMapController();
    map.setStart(37.5, 127.0);
    map.focusPoint(37.5, 127.0);
    map.setHeading(10);
    map.setHeading(20); // 나침반 방향은 마지막 것만
    map.setStopStates(selected: 1);

    expect(map.debugQueuedScripts, [
      'setStart(37.5, 127.0)',
      'focusPoint(37.5, 127.0)',
      'setHeading(20.0)',
      'setStopStates(1, [])',
    ]);
  });
}
