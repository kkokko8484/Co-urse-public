import 'package:course_app/models/transport.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-03 이동 시안: 이동 방법·'어디까지'·시간대·정해 두는 규칙
void main() {
  group('TimeBand.of — 약속 시각이 드는 시간대', () {
    test('금 저녁 6시는 평일 출퇴근, 토 낮 12시는 주말 낮, 금 밤 11시는 밤, 수 오후 1시는 평일 낮', () {
      expect(TimeBand.of(DateTime(2026, 12, 4, 18)), TimeBand.weekdayRush);
      expect(TimeBand.of(DateTime(2026, 12, 5, 12)), TimeBand.weekendDay);
      expect(TimeBand.of(DateTime(2026, 12, 4, 23)), TimeBand.night);
      expect(TimeBand.of(DateTime(2026, 12, 9, 13)), TimeBand.weekdayDay);
    });

    test('경계 시각', () {
      expect(TimeBand.of(DateTime(2026, 12, 7, 8, 30)), TimeBand.weekdayRush, reason: '월 아침 출근');
      expect(TimeBand.of(DateTime(2026, 12, 7, 10)), TimeBand.weekdayDay);
      expect(TimeBand.of(DateTime(2026, 12, 7, 16, 59)), TimeBand.weekdayDay);
      expect(TimeBand.of(DateTime(2026, 12, 7, 17)), TimeBand.weekdayRush);
      expect(TimeBand.of(DateTime(2026, 12, 7, 20)), TimeBand.weekdayDay);
      expect(TimeBand.of(DateTime(2026, 12, 6, 21, 59)), TimeBand.weekendDay, reason: '일요일 밤 10시 전');
      expect(TimeBand.of(DateTime(2026, 12, 6, 22)), TimeBand.night);
      expect(TimeBand.of(DateTime(2026, 12, 5, 5, 59)), TimeBand.night, reason: '토 새벽');
      expect(TimeBand.of(DateTime(2026, 12, 5, 6)), TimeBand.weekendDay);
    });
  });

  test('TransportMode: 이름, 탈것인지, 차도인지, 저장 이름', () {
    expect(TransportMode.values.map((m) => m.label), ['걷기만', '대중교통', '택시', '자차']);
    expect(TransportMode.walk.usesRide, isFalse);
    expect(TransportMode.transit.usesRide, isTrue);
    expect(TransportMode.transit.onRoad, isFalse);
    expect(TransportMode.taxi.onRoad, isTrue);
    expect(TransportMode.car.onRoad, isTrue);
    expect(TransportMode.fromName('car'), TransportMode.car);
    expect(TransportMode.fromName('bike'), TransportMode.walk);
    expect(TransportMode.fromName(null), TransportMode.walk);
  });

  test('ReachRange: 20분 안 / 30분 안', () {
    expect(ReachRange.within20.label, '20분 안');
    expect(ReachRange.within30.label, '30분 안');
    expect(ReachRange.fromMinutes(null), ReachRange.within20);
    expect(ReachRange.fromMinutes(20), ReachRange.within20);
    expect(ReachRange.fromMinutes(30), ReachRange.within30);
  });

  group('TransportRules — 고르지 않고 정해 두는 규칙', () {
    test('걸어서 15분 안이면 걷는다 (걷는 거리가 먼 곳 피하기면 10분)', () {
      expect(TransportRules.shouldWalk(15), isTrue);
      expect(TransportRules.shouldWalk(16), isFalse);
      expect(TransportRules.shouldWalk(10, avoidLongWalk: true), isTrue);
      expect(TransportRules.shouldWalk(11, avoidLongWalk: true), isFalse);
      expect(TransportRules.maxRidesPerCourse, 1);
    });

    test('먼 곳은 근처보다 15% 이상 나을 때만', () {
      expect(TransportRules.farIsWorthIt(1.2, 1.0), isTrue);
      expect(TransportRules.farIsWorthIt(1.1, 1.0), isFalse);
      expect(TransportRules.farIsWorthIt(1.0, 1.0), isFalse);
      expect(TransportRules.farIsWorthIt(0.5, 0), isTrue);
      expect(TransportRules.farIsWorthIt(-0.5, -1.0), isTrue);
    });

    test('직선거리 → 걷는 분은 코스 엔진과 같은 식 (×1.3 ÷ 67m)', () {
      expect(TransportRules.walkMinutesFor(1000), 19);
      expect(TransportRules.walkMinutesFor(773), 15);
      expect(TransportRules.walkMinutesFor(0), 0);
    });
  });
}
