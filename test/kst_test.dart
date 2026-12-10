import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:course_app/utils/kst.dart';
import 'package:flutter_test/flutter_test.dart';

/// 앱 시각은 한국 기준: 폰(이 테스트를 돌리는 컴퓨터) 시간대와 상관없이 같은 결과여야 한다.
void main() {
  test('Firestore에 쓰는 값: 한국 11/20 00:00 = 세계 표준시 11/19 15:00', () {
    final ts = Kst.timestamp(DateTime(2026, 11, 20));
    expect(ts.toDate().toUtc(), DateTime.utc(2026, 11, 19, 15));
  });

  test('Firestore에서 읽은 값: 다른 시간대 폰이 쓴 순간도 한국 날짜·시각으로', () {
    // 한국 폰이 저장한 "11/20 모임" (세계 표준시 11/19 15:00)
    final date = Kst.fromTimestamp(Timestamp.fromDate(DateTime.utc(2026, 11, 19, 15)));
    expect([date.year, date.month, date.day, date.hour], [2026, 11, 20, 0]);
    expect(date.weekday, DateTime.friday);

    // 설문 마감 한국 11/13 04:00
    final deadline = Kst.fromTimestamp(Timestamp.fromDate(DateTime.utc(2026, 11, 12, 19)));
    expect([deadline.day, deadline.hour], [13, 4]);
  });

  test('쓰고 다시 읽으면 그대로', () {
    final at = DateTime(2026, 12, 31, 23, 30);
    expect(Kst.fromTimestamp(Kst.timestamp(at)), at);
  });

  test('지금 시각은 실제 순간 + 9시간의 벽시계', () {
    final real = DateTime.now().toUtc();
    final kst = Kst.now();
    final expected = real.add(Kst.offset);
    expect(DateTime.utc(kst.year, kst.month, kst.day, kst.hour, kst.minute).difference(
          DateTime.utc(expected.year, expected.month, expected.day, expected.hour, expected.minute),
        ).inMinutes.abs(), lessThanOrEqualTo(1));
  });

  test('블로그 글 날짜: +09:00이 붙은 글자', () {
    final d = Kst.tryParse('2026-11-12T20:05:00.000+09:00')!;
    expect([d.month, d.day, d.hour, d.minute], [11, 12, 20, 5]);
    expect(Kst.tryParse('2026-11-12T20:05:00')!.hour, 20); // 시간대 없으면 그대로
    expect(Kst.tryParse(''), isNull);
  });
}
