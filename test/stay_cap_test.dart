import 'package:course_app/models/models.dart';
import 'package:course_app/services/course_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08 혼자 코스 시험: 긴 약속(5~6시간)에 세 곳이면 칸 비중대로 나눠 떡볶이집에 2시간 25분, 해장국집에 2시간이 잡혔다.
/// 칸마다 머무는 시간 상한(식사 100분·카페 90분, 카공 카페 180분·술집 150분)을 넘는 시간은 활동 칸으로 보낸다.
void main() {
  List<int> lengths(List<int> b) => [for (var i = 0; i + 1 < b.length; i++) b[i + 1] - b[i]];

  test('6시간 세 곳(식사 → 카페 → 활동): 식사 100분·카페 90분, 남는 시간은 활동', () {
    final b = CourseApiService.splitMinutes(start: 15 * 60, total: 360, kinds: ['식사', '카페', '활동']);
    final l = lengths(b);
    expect(l[0], lessThanOrEqualTo(100));
    expect(l[1], lessThanOrEqualTo(90));
    expect(l[2], greaterThanOrEqualTo(165));
    expect(b.first, 15 * 60);
    expect(b.last, 21 * 60);
  });

  test('5시간 점심 시작(식사 → 활동 → 카페): 식사가 2시간이 되지 않는다', () {
    final l = lengths(CourseApiService.splitMinutes(start: 11 * 60, total: 300, kinds: ['식사', '활동', '카페']));
    expect(l[0], lessThanOrEqualTo(100));
    expect(l[2], lessThanOrEqualTo(90));
  });

  test('4시간 세 곳은 전과 같다 (상한에 걸리지 않는다)', () {
    for (final kinds in [
      ['식사', '카페', '활동'],
      ['활동', '카페', '식사'],
      ['카페', '식사', '활동'],
    ]) {
      for (final hour in [11, 14, 18]) {
        expect(
          CourseApiService.splitMinutes(start: hour * 60, total: 240, kinds: kinds),
          CourseApiService.splitMinutes(start: hour * 60, total: 240, kinds: kinds, capStays: false),
          reason: '$hour시 $kinds',
        );
      }
    }
  });

  test('활동 없이 식사·카페만 고른 긴 약속은 넘는 시간을 받을 칸이 없어 그대로', () {
    expect(
      CourseApiService.splitMinutes(start: 12 * 60, total: 360, kinds: ['식사', '카페']),
      CourseApiService.splitMinutes(start: 12 * 60, total: 360, kinds: ['식사', '카페'], capStays: false),
    );
  });

  test('카공 카페는 오래 앉아 있어도 된다 (혼자 공부 4시간 카페 → 식사: 식사 100분, 나머지는 카페)', () {
    final l = lengths(CourseApiService.splitMinutes(start: 14 * 60, total: 240, kinds: ['카페', '식사'], longCafe: true));
    expect(l[1], lessThanOrEqualTo(100));
    expect(l[0], greaterThanOrEqualTo(140));
  });

  test('저녁 식사를 17:30으로 늦출 때 앞 칸을 다시 나눠도 카페가 길어지지 않는다', () {
    // 14시 5시간 활동 → 카페 → 식사: 식사가 17:20에 시작해서 17:30으로 늦추고 앞 두 칸을 다시 나눈다
    final b = CourseApiService.splitMinutes(start: 14 * 60, total: 300, kinds: ['활동', '카페', '식사']);
    final l = lengths(b);
    expect(b[2], 17 * 60 + 30);
    expect(l[1], lessThanOrEqualTo(90));
  });

  group('맨 뒤 식사는 브레이크 타임(15~17시)을 피한다 (2026-12-08 혼자 코스 시험 S01: 16:25 식사에 문 연 곳이 곱창집뿐)', () {
    test('14시 4시간 활동 → 카페 → 식사: 식사 17:00~18:00, 앞 두 칸은 14~17시에', () {
      final b = CourseApiService.splitMinutes(start: 14 * 60, total: 240, kinds: ['활동', '카페', '식사']);
      expect(b[2], 17 * 60);
      expect(b.last, 18 * 60);
      expect(b[1] - b[0], greaterThan(b[2] - b[1]));
    });

    test('15시 4시간은 전처럼 17:30 (저녁 시간대까지 늦출 수 있으면 17:30)', () {
      expect(CourseApiService.splitMinutes(start: 15 * 60, total: 240, kinds: ['활동', '카페', '식사'])[2], 17 * 60 + 30);
    });

    test('17시 전에 끝나는 약속이면 늦출 수 없어 그대로', () {
      final b = CourseApiService.splitMinutes(start: 14 * 60, total: 210, kinds: ['활동', '카페', '식사']);
      expect(b, CourseApiService.splitMinutes(start: 14 * 60, total: 210, kinds: ['활동', '카페', '식사'], keepMeal: true));
    });

    test('점심 시간대의 30분 늦추기는 그대로 (10시 2시간 활동 → 식사: 10:55 → 11:00)', () {
      expect(CourseApiService.splitMinutes(start: 10 * 60, total: 120, kinds: ['활동', '식사'])[1], 11 * 60);
    });

    test('AI 순서가 활동 → 식사 → 카페(식사 16:30로 끼임)면 식사를 맨 뒤 17시로', () {
      final data = CourseFlowData(mode: FlowMode.solo)
        ..date = DateTime(2026, 12, 12)
        ..startTime = const TimeOfDay(hour: 14, minute: 0)
        ..durationHours = 4;
      final o = CourseApiService.courseOrder(data, ['활동', '식사', '카페']);
      expect(o.last, '식사');
      expect(CourseApiService.mealFits(data, o), isTrue);
    });
  });

  test('상한: 식사 100 · 카페 90(카공 180) · 술집 150 · 활동 없음', () {
    expect(CourseApiService.stayCap('식사'), 100);
    expect(CourseApiService.stayCap('카페'), 90);
    expect(CourseApiService.stayCap('카페', longCafe: true), 180);
    expect(CourseApiService.stayCap('술집'), 150);
    expect(CourseApiService.stayCap('활동'), isNull);
  });
}
