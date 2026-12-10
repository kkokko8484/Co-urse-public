import 'package:course_app/services/group_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('모임 날짜는 요일까지', () {
    expect(formatGroupDate(DateTime(2026, 11, 20)), '11월 20일 (금)');
  });

  test('모임 시간: 자정을 넘기면 끝 시각에 다음 날', () {
    expect(formatGroupTimeRange(const TimeOfDay(hour: 18, minute: 0), 4), '18:00 ~ 22:00');
    expect(formatGroupTimeRange(const TimeOfDay(hour: 22, minute: 30), 4), '22:30 ~ 다음 날 02:30');
    expect(formatGroupTimeRange(const TimeOfDay(hour: 20, minute: 0), 4), '20:00 ~ 다음 날 00:00');
  });

  test('응답 마감은 지금 기준으로 오늘·내일·어제, 그 밖은 날짜', () {
    final now = DateTime(2026, 11, 18, 17, 30);
    expect(formatDeadlineShort(DateTime(2026, 11, 18, 20, 19), now: now), '오늘 20:19');
    expect(formatDeadlineShort(DateTime(2026, 11, 19, 9, 0), now: now), '내일 09:00');
    expect(formatDeadlineShort(DateTime(2026, 11, 17, 20, 19), now: now), '어제 20:19');
    expect(formatDeadlineShort(DateTime(2026, 11, 20, 20, 19), now: now), '11/20(금) 20:19');
    // 달이 바뀌어도 하루 차이면 내일
    expect(formatDeadlineShort(DateTime(2026, 12, 1, 0, 30), now: DateTime(2026, 11, 30, 23, 0)), '내일 00:30');
  });
}
