import 'package:course_app/services/course_api_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_hours_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:flutter_test/flutter_test.dart';

GooglePlace _place(List<(int, int, int?, int?)> periods) => GooglePlace(
      id: 'x',
      name: 'x',
      address: '',
      lat: 0,
      lng: 0,
      rating: null,
      userRatingCount: 0,
      googleMapsUri: '',
      photoNames: const [],
      primaryType: '',
      openPeriods: periods,
    );

void main() {
  test('카카오 24시간(날마다 00:00~다음 날 00:00)은 토요일 밤 23시~새벽 3시에도 연다', () {
    final kakao = [for (var d = 0; d < 7; d++) (d, 0, (d + 1) % 7, 0)];
    final sat = DateTime(2026, 12, 12, 23);
    expect(_place(kakao).isOpenFor(sat, stayMinutes: 240), isTrue);
    final g = PlaceInfoService.fromKakao('1', KakaoPlaceHours(periods: kakao));
    expect(g.isOpenFor(sat, stayMinutes: 240), isTrue);
    expect(g.weekdayHours.first, '월요일: 24시간 영업');
  });

  test('자정에 이어지는 두 구간은 이어서 본다, 이어지지 않으면 닫음', () {
    // 금 11:00~24:00 + 토 00:00~02:00
    final split = [(5, 660, 6, 0), (6, 0, 6, 120)];
    expect(_place(split).isOpenFor(DateTime(2026, 12, 11, 23), stayMinutes: 120), isTrue);
    expect(_place(split).isOpenFor(DateTime(2026, 12, 11, 23), stayMinutes: 240), isFalse);
    expect(_place([(5, 660, 5, 1320)]).isOpenFor(DateTime(2026, 12, 11, 21), stayMinutes: 120), isFalse);
  });

  test('토요일만 24시간인 가게는 일요일 낮에 닫음 (매일 연 걸로 보지 않는다)', () {
    final hours = [(6, 0, 0, 0), (1, 660, 1, 1320)]; // 토 하루 종일, 월 11~22시
    final g = PlaceInfoService.fromKakao('1', KakaoPlaceHours(periods: hours));
    expect(g.isOpenFor(DateTime(2026, 12, 12, 15), stayMinutes: 60), isTrue); // 토
    expect(g.isOpenFor(DateTime(2026, 12, 13, 15), stayMinutes: 60), isFalse); // 일
    expect(g.weekdayHours, contains('토요일: 24시간 영업'));
  });

  test('밤 10시~새벽 5시 칸만 문 닫은 칸으로 본다', () {
    expect(CourseApiService.isLateHour(DateTime(2026, 12, 12, 22, 40)), isTrue);
    expect(CourseApiService.isLateHour(DateTime(2026, 12, 12, 19)), isFalse);
    expect(CourseApiService.missingSlotsNotice(['카페'], 20, lateAt: DateTime(2026, 12, 13, 0, 0)), startsWith('밤 12시에는'));
  });

  test('웹에서는 네이버 블로그 사진(막힘)을 뺀다', () {
    const photos = ['https://postfiles.pstatic.net/a.jpg', 'https://t1.daumcdn.net/b.jpg'];
    expect(PlaceInfoService.usablePhotos(photos, web: true), ['https://t1.daumcdn.net/b.jpg']);
    expect(PlaceInfoService.usablePhotos(photos, web: false), photos);
  });
}
