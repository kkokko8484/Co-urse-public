import 'package:cloud_firestore/cloud_firestore.dart';

/// 앱의 날짜·시각은 모두 **한국 시각** 기준이다. (docs/specs/time.md)
///
/// 폰 시간대가 한국이 아니어도(에뮬레이터 기본값 GMT, 해외 시간대로 둔 폰) 모임·일정·마감이 똑같이 보이고
/// 똑같이 진행되게 한다. 앱 안의 DateTime은 "한국 벽시계 시각"을 담는다 (year·month·day·hour·weekday를
/// 그대로 읽으면 한국 날짜·시각). 실제 순간이 필요한 곳(Firestore·서버 시각)과는 여기서만 바꾼다.
/// - 지금 시각: `DateTime.now()` 대신 [now]
/// - Firestore에 쓸 때: `Timestamp.fromDate(x)` 대신 [timestamp]
/// - Firestore에서 읽을 때: `t.toDate()` 대신 [fromTimestamp]
/// 한국 폰에서는 모두 그대로라 동작이 바뀌지 않는다. 한국은 서머타임이 없어 +9시간 고정이다.
/// (앱 안에서 잠깐 기다리는 시간처럼 Firestore와 섞이지 않는 시각은 그냥 DateTime.now()를 써도 된다)
class Kst {
  Kst._();

  static const Duration offset = Duration(hours: 9);

  /// 지금 한국 시각
  static DateTime now() => fromInstant(DateTime.now());

  /// 실제 순간(Firestore·서버·다른 API의 시각) → 한국 시각
  static DateTime fromInstant(DateTime instant) {
    final k = instant.toUtc().add(offset);
    return DateTime(k.year, k.month, k.day, k.hour, k.minute, k.second, k.millisecond, k.microsecond);
  }

  /// 한국 시각 → 실제 순간 (UTC)
  static DateTime toInstant(DateTime kst) => DateTime.utc(
        kst.year,
        kst.month,
        kst.day,
        kst.hour,
        kst.minute,
        kst.second,
        kst.millisecond,
        kst.microsecond,
      ).subtract(offset);

  /// Firestore에 쓸 값
  static Timestamp timestamp(DateTime kst) => Timestamp.fromDate(toInstant(kst));

  /// Firestore에서 읽은 값 → 한국 시각
  static DateTime fromTimestamp(Timestamp t) => fromInstant(t.toDate());

  /// "2026-11-12T20:05:00.000+09:00"처럼 시간대가 붙은 글자 → 한국 시각.
  /// 시간대가 없으면 이미 한국 시각으로 보고 그대로 둔다.
  static DateTime? tryParse(String? text) {
    final parsed = DateTime.tryParse(text ?? '');
    if (parsed == null) return null;
    return parsed.isUtc ? fromInstant(parsed) : parsed;
  }
}
