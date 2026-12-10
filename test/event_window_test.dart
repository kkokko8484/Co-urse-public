import 'package:course_app/models/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 행사로 만든 코스의 날짜·시간 막기 (models.dart EventWindow, docs/specs/home_events.md)
void main() {
  EventWindow window(String time, {DateTime? start, DateTime? end}) => EventWindow(
        title: '행사',
        start: start ?? DateTime(2026, 11, 13),
        end: end ?? DateTime(2026, 11, 29),
        timeText: time,
      );

  const t = TimeOfDay.new;

  test('기간: 마지막 날 다음 날·첫날 전 날은 안 된다', () {
    final w = window('');
    expect(w.check(DateTime(2026, 11, 29), t(hour: 18, minute: 0)), isNull);
    expect(w.check(DateTime(2026, 11, 30), t(hour: 18, minute: 0)), '이 행사는 11/29에 끝나요');
    expect(w.check(DateTime(2026, 11, 12), t(hour: 18, minute: 0)), '이 행사는 11/13부터 열려요');
  });

  test('운영 시간대: 그 안에서 시작하고 30분 이상 남아야 한다', () {
    final w = window('매일 19:00~23:00');
    expect(w.ranges, [(19 * 60, 23 * 60)]);
    final day = DateTime(2026, 11, 20);
    expect(w.check(day, t(hour: 19, minute: 0)), isNull);
    expect(w.check(day, t(hour: 22, minute: 30)), isNull);
    expect(w.check(day, t(hour: 18, minute: 0)), contains('19:00~23:00'));
    expect(w.check(day, t(hour: 22, minute: 45)), isNotNull);
  });

  test('공연 시작 시각만 있으면: 공연 1시간 전 ~ 시작 사이', () {
    final w = window('금요일 19:30, 토·일요일 15:00');
    expect(w.ranges, isEmpty);
    expect(w.showTimes, [15 * 60, 19 * 60 + 30]);
    final day = DateTime(2026, 11, 20);
    expect(w.check(day, t(hour: 18, minute: 30)), isNull);
    expect(w.check(day, t(hour: 19, minute: 30)), isNull);
    expect(w.check(day, t(hour: 14, minute: 0)), isNull);
    expect(w.check(day, t(hour: 18, minute: 0)), contains('15:00, 19:30'));
    expect(w.check(day, t(hour: 20, minute: 0)), isNotNull); // 공연이 이미 시작함
  });

  test('쉬는 요일: "월요일 휴관"이면 월요일은 고를 수 없다', () {
    final w = window('10:00~18:00 (월요일 휴관)');
    expect(w.closedWeekdays, {DateTime.monday});
    expect(w.check(DateTime(2026, 11, 16), t(hour: 12, minute: 0)), '이 행사는 월요일에 쉬어요'); // 11/16 월
    expect(w.check(DateTime(2026, 11, 17), t(hour: 12, minute: 0)), isNull);
    expect(w.openOn(DateTime(2026, 11, 16)), isFalse);
    expect(w.firstOpenDay(DateTime(2026, 11, 16)), DateTime(2026, 11, 17));
  });

  test('"10시~18시", 자정을 넘는 시간대, 시간 안내가 없으면 날짜만', () {
    expect(window('10시~18시').ranges, [(10 * 60, 18 * 60)]);
    final night = window('22:00~02:00');
    expect(night.ranges, [(22 * 60, 26 * 60)]);
    expect(night.check(DateTime(2026, 11, 20), t(hour: 23, minute: 0)), isNull);
    expect(window('상시 관람').check(DateTime(2026, 11, 20), t(hour: 9, minute: 0)), isNull);
  });

  test('첫날 전이면 첫 열리는 날, 다 지났으면 null', () {
    final w = window('', start: DateTime(2026, 11, 22), end: DateTime(2026, 11, 23));
    expect(w.firstOpenDay(DateTime(2026, 11, 17)), DateTime(2026, 11, 22));
    expect(w.firstOpenDay(DateTime(2026, 11, 24)), isNull);
    expect(w.summary, '11/22 ~ 11/23');
  });
}
