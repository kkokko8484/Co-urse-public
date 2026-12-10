import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../web/web_bridge.dart' show webOrientationEvents;

/// 폰 나침반: 사용자가 보고 있는 방향을 진북 기준 각도(0~360, 동쪽 90)로 알려 준다.
/// 폰을 눕혀 들면 화면 윗부분, 세워 들면 폰 뒷면이 향한 쪽이다.
/// 가속도(중력)와 자기장 센서를 합쳐 계산하고, 흔들림을 줄이려고 센서 값을 부드럽게 거른다.
/// 센서가 없는 기기에서는 아무 값도 내보내지 않는다. (길 안내는 GPS 진행 방향으로 대신한다)
/// 화면이 세로일 때 기준이라, 쓰는 화면은 세로로 고정한다.
class CompassService {
  /// 한국의 자기 편각: 자북이 진북보다 서쪽으로 약 8.5도. 지도는 진북 기준이라 더해 준다.
  static const double koreaDeclination = -8.5;

  /// 센서 값을 거르는 정도 (0~1, 작을수록 부드럽지만 늦게 따라온다)
  static const double _smoothing = 0.2;

  /// 방향(도)을 계속 내보낸다. 듣기를 멈추면 센서도 끈다.
  /// 웹(아이폰 사파리·안드로이드 크롬)은 이 센서들을 못 읽어서 브라우저가 계산한 폰 방향을 쓴다 (2026-12-09).
  /// 아이폰은 버튼을 누를 때 권한을 받아야 값이 온다 (web_bridge의 requestCompassPermission).
  Stream<double> headings() {
    if (kIsWeb) {
      return webOrientationEvents()
          .map((e) => headingFromWebOrientation(
                iosHeading: e.iosHeading,
                alpha: e.alpha,
                beta: e.beta,
                gamma: e.gamma,
                absolute: e.absolute,
                screenAngle: e.screenAngle,
              ))
          .where((heading) => heading != null)
          .map((heading) => normalize(heading! + koreaDeclination));
    }
    late final StreamController<double> controller;
    StreamSubscription<AccelerometerEvent>? accelerometer;
    StreamSubscription<MagnetometerEvent>? magnetometer;
    List<double>? gravity;
    List<double>? field;

    List<double> smooth(List<double>? previous, double x, double y, double z) {
      if (previous == null) return [x, y, z];
      return [
        previous[0] + _smoothing * (x - previous[0]),
        previous[1] + _smoothing * (y - previous[1]),
        previous[2] + _smoothing * (z - previous[2]),
      ];
    }

    void emit() {
      final g = gravity;
      final m = field;
      if (g == null || m == null) return;
      final heading = headingFromSensors(g[0], g[1], g[2], m[0], m[1], m[2]);
      if (heading != null) controller.add(normalize(heading + koreaDeclination));
    }

    controller = StreamController<double>(
      onListen: () {
        accelerometer = accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen(
          (e) => gravity = smooth(gravity, e.x, e.y, e.z),
          onError: (Object e) => debugPrint('나침반: 가속도 센서를 쓸 수 없어요 ($e)'),
          cancelOnError: true,
        );
        magnetometer = magnetometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen(
          (e) {
            field = smooth(field, e.x, e.y, e.z);
            emit();
          },
          onError: (Object e) => debugPrint('나침반: 자기장 센서를 쓸 수 없어요 ($e)'),
          cancelOnError: true,
        );
      },
      onCancel: () async {
        await accelerometer?.cancel();
        await magnetometer?.cancel();
      },
    );
    return controller.stream;
  }

  /// 중력(가속도 센서 a)·자기장(e) 값 → 자북 기준 방향(도, 0~360). 계산할 수 없으면 null.
  /// Android SensorManager.getRotationMatrix 와 같은 방법으로 동(H)·북(M) 축을 구한 뒤,
  /// 폰 좌표의 (0, 1, -1) 방향(화면 위쪽 + 뒷면)이 동·북으로 얼마나 향하는지 본다.
  /// 그래서 폰을 눕혀 들어도, 세워 들어도, 그 사이로 기울여 들어도 보는 쪽이 나온다.
  static double? headingFromSensors(
    double ax,
    double ay,
    double az,
    double ex,
    double ey,
    double ez,
  ) {
    var hx = ey * az - ez * ay;
    var hy = ez * ax - ex * az;
    var hz = ex * ay - ey * ax;
    final normH = math.sqrt(hx * hx + hy * hy + hz * hz);
    final normA = math.sqrt(ax * ax + ay * ay + az * az);
    // 떨어지는 중이거나 자기장이 이상하면(자석 근처 등) 계산하지 않는다.
    if (normH < 0.1 || normA < 0.1) return null;
    hx /= normH;
    hy /= normH;
    hz /= normH;
    final gx = ax / normA;
    final gy = ay / normA;
    final gz = az / normA;
    final my = gz * hx - gx * hz;
    final mz = gx * hy - gy * hx;

    final east = hy - hz;
    final north = my - mz;
    if (east.abs() < 1e-6 && north.abs() < 1e-6) return null;
    return normalize(math.atan2(east, north) * 180 / math.pi);
  }

  /// 브라우저의 폰 방향 이벤트 하나 → 자북 기준 방향(도, 0~360). 계산할 수 없으면 null (2026-12-09 웹 나침반)
  /// - [iosHeading]: 아이폰 사파리의 webkitCompassHeading (자북 기준, 화면 위쪽). 있으면 그대로 쓴다.
  /// - 아니면 지구 기준([absolute])의 [alpha]·[beta]·[gamma]로 [headingFromOrientation]
  ///   (처음 켠 방향 기준인 alpha는 북쪽을 몰라서 쓰지 않는다)
  /// - [screenAngle]: 화면을 가로로 돌렸으면 그 각도만큼 더한다 (세로 0, 왼쪽으로 눕히면 90)
  static double? headingFromWebOrientation({
    double? iosHeading,
    double? alpha,
    double? beta,
    double? gamma,
    required bool absolute,
    double screenAngle = 0,
  }) {
    double? heading;
    if (iosHeading != null && iosHeading >= 0) {
      heading = iosHeading;
    } else if (absolute && alpha != null && beta != null && gamma != null) {
      heading = headingFromOrientation(alpha, beta, gamma);
    }
    return heading == null ? null : normalize(heading + screenAngle);
  }

  /// 지구 기준 폰 방향(DeviceOrientationEvent의 alpha·beta·gamma, 도) → 폰 좌표 (0, 1, -1) 방향
  /// (화면 위쪽 + 뒷면)의 자북 기준 각도. [headingFromSensors]와 같은 생각이라 눕혀 들어도, 세워 들어도 보는 쪽이 나온다.
  /// 회전 행렬 R = Rz(alpha)·Rx(beta)·Ry(gamma)의 둘째 열(위쪽)에서 셋째 열(화면 앞쪽)을 빼 동·북 성분을 얻는다.
  static double? headingFromOrientation(double alpha, double beta, double gamma) {
    const rad = math.pi / 180;
    final cz = math.cos(alpha * rad), sz = math.sin(alpha * rad);
    final cx = math.cos(beta * rad), sx = math.sin(beta * rad);
    final cy = math.cos(gamma * rad), sy = math.sin(gamma * rad);
    final east = -sz * cx - (cz * sy + sz * sx * cy);
    final north = cz * cx - (sz * sy - cz * sx * cy);
    if (east.abs() < 1e-6 && north.abs() < 1e-6) return null;
    return normalize(math.atan2(east, north) / rad);
  }

  /// 각도를 0 이상 360 미만으로
  static double normalize(double degrees) => degrees % 360;

  /// 두 방향 사이의 가장 짧은 차이 (0~180도)
  static double difference(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }
}
