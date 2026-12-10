import 'package:course_app/services/compass_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 한국의 지구 자기장: 북쪽을 향하면서 아래로 기울어 있다. (세계 좌표 동 0, 북 30, 위 -40)
// 가속도 센서는 멈춰 있으면 위쪽으로 9.8을 읽는다.
void main() {
  test('폰을 눕혀 화면 위쪽이 북쪽이면 0도', () {
    // 폰 좌표 = 세계 좌표 (x 동, y 북, z 위)
    final h = CompassService.headingFromSensors(0, 0, 9.8, 0, 30, -40);
    expect(h, closeTo(0, 0.01));
  });

  test('폰을 눕혀 화면 위쪽이 동쪽이면 90도', () {
    // 폰 y = 동, x = 남, z = 위 → 자기장은 폰 좌표로 (-30, 0, -40)
    final h = CompassService.headingFromSensors(0, 0, 9.8, -30, 0, -40);
    expect(h, closeTo(90, 0.01));
  });

  test('폰을 세워 들고 뒷면이 북쪽이면 0도', () {
    // 폰 x = 동, y = 위, z(화면 쪽) = 남 → 중력 (0, 9.8, 0), 자기장 (0, -40, -30)
    final h = CompassService.headingFromSensors(0, 9.8, 0, 0, -40, -30);
    expect(h, closeTo(0, 0.01));
  });

  test('폰을 세워 들고 뒷면이 서쪽이면 270도', () {
    // 폰 x = 북, y = 위, z(화면 쪽) = 동 → 중력 (0, 9.8, 0), 자기장 (30, -40, 0)
    final h = CompassService.headingFromSensors(0, 9.8, 0, 30, -40, 0);
    expect(h, closeTo(270, 0.01));
  });

  test('떨어지는 중(중력 없음)이면 계산하지 않는다', () {
    expect(CompassService.headingFromSensors(0, 0, 0, 0, 30, -40), isNull);
  });

  // 웹 나침반 (2026-12-09): 브라우저 DeviceOrientationEvent의 alpha(위에서 보아 반시계)·beta(앞뒤 기울기)·gamma(좌우 기울기)
  group('브라우저 폰 방향 → 방향', () {
    test('폰을 눕혀 화면 위쪽이 북쪽이면 0도, 동쪽이면 90도', () {
      expect(CompassService.headingFromOrientation(0, 0, 0), closeTo(0, 0.01));
      // 시계 방향으로 90도 돌리면 alpha는 270
      expect(CompassService.headingFromOrientation(270, 0, 0), closeTo(90, 0.01));
    });

    test('폰을 세워 들고 뒷면이 북쪽이면 0도, 서쪽이면 270도', () {
      expect(CompassService.headingFromOrientation(0, 90, 0), closeTo(0, 0.01));
      expect(CompassService.headingFromOrientation(90, 90, 0), closeTo(270, 0.01));
    });

    test('45도로 기울여 들어도 보는 쪽 그대로', () {
      expect(CompassService.headingFromOrientation(0, 45, 0), closeTo(0, 0.01));
      expect(CompassService.headingFromOrientation(270, 45, 0), closeTo(90, 0.01));
    });

    test('아이폰 webkitCompassHeading은 그대로, 화면을 눕히면 그만큼 더한다', () {
      expect(CompassService.headingFromWebOrientation(iosHeading: 123, absolute: false), closeTo(123, 0.01));
      expect(
        CompassService.headingFromWebOrientation(iosHeading: 300, absolute: false, screenAngle: 90),
        closeTo(30, 0.01),
      );
    });

    test('지구 기준이 아닌 alpha만 있으면(북쪽을 모름) 계산하지 않는다', () {
      expect(CompassService.headingFromWebOrientation(alpha: 10, beta: 0, gamma: 0, absolute: false), isNull);
      expect(CompassService.headingFromWebOrientation(iosHeading: -1, absolute: false), isNull);
      expect(
        CompassService.headingFromWebOrientation(alpha: 270, beta: 0, gamma: 0, absolute: true),
        closeTo(90, 0.01),
      );
    });
  });

  test('각도 차이는 360도를 넘어가도 짧은 쪽으로', () {
    expect(CompassService.difference(359, 1), closeTo(2, 0.001));
    expect(CompassService.difference(10, 350), closeTo(20, 0.001));
    expect(CompassService.normalize(-8.5), closeTo(351.5, 0.001));
  });
}
