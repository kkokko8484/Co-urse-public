import 'package:course_app/services/nearby_event_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 홈 '이번 주 근처 행사': 서버가 저장한 항목 읽기, 이번 주·거리로 거르기, 글자 (docs/specs/home_events.md)
void main() {
  // 2026-11-17 (화), 홈 위치: 경복궁역 근처
  final today = DateTime(2026, 11, 17);
  const lat = 37.5757;
  const lng = 126.9735;

  Map<String, dynamic> item(
    String id, {
    String start = '2026-11-10',
    String end = '2026-11-30',
    double dLat = 0,
    double dLng = 0,
    String src = 'seoul',
  }) =>
      {
        'id': id,
        'src': src,
        'title': '행사 $id',
        'kind': '전시',
        'place': src == 'seoul' ? '서울역사박물관' : '',
        'addr': '서울 종로구',
        'area': '서울 종로구',
        'start': start,
        'end': end,
        'time': '',
        'fee': '무료',
        'free': true,
        'img': 'https://example.com/a.jpg',
        'link': '',
        'lat': lat + dLat,
        'lng': lng + dLng,
      };

  test('서버 항목 읽기: 날짜·좌표·무료, 필수 값이 없으면 null', () {
    final e = NearbyEvent.fromMap(item('a'))!;
    expect(e.start, DateTime(2026, 11, 10));
    expect(e.end, DateTime(2026, 11, 30));
    expect(e.isFree, isTrue);
    expect(e.sourceLabel, startsWith('서울특별시 공공데이터')); // 서울 열린데이터광장 약관 제10조
    expect(e.location.displayName, '서울역사박물관');
    expect(e.location.x, closeTo(lng, 1e-9)); // x = 경도
    expect(NearbyEvent.fromMap({...item('b'), 'lat': null}), isNull);
    expect(NearbyEvent.fromMap({...item('c'), 'start': ''}), isNull);
  });

  test('관광공사 행사는 장소 이름 대신 행사 이름으로 만나는 곳을 정한다', () {
    final e = NearbyEvent.fromMap(item('t', src: 'tour'))!;
    expect(e.placeLabel, '서울 종로구');
    expect(e.location.displayName, '행사 t');
    expect(e.sourceLabel, '한국관광공사');
  });

  test('이번 주에 열리는 것만, 8km 안, 가까운 순, 같은 id는 한 번', () {
    final events = NearbyEventService.pickThisWeek(
      [
        item('far', dLat: 0.2), // 약 22km
        item('near2', dLat: 0.02), // 약 2.2km
        item('near1', dLat: 0.005), // 약 0.6km
        item('ended', end: '2026-11-16'), // 어제 끝남
        item('next', start: '2026-11-24'), // 다음 주 화요일 시작
        item('sunday', start: '2026-11-23', end: '2026-11-23', dLng: 0.01), // 이번 주 일요일 하루
        item('near1', dLat: 0.005), // 같은 행사가 두 칸에 걸쳐 또 온 경우
      ],
      lat: lat,
      lng: lng,
      today: today,
    );
    expect(events.map((e) => e.id), ['near1', 'sunday', 'near2']);
    expect(events.first.distanceMeters, inInclusiveRange(500, 600));
    expect(events.first.distanceLabel, endsWith('m'));
    expect(events.last.distanceLabel, '2.2km');
  });

  test('지도 칸: 서버와 같은 계산, 둘레 3×3', () {
    expect(NearbyEventService.cellId(37.5788, 126.977), 'c375_1269'); // functions/events.test.js와 같은 값
    final cells = NearbyEventService.cellsAround(37.5788, 126.977);
    expect(cells.length, 9);
    expect(cells, contains('c374_1268'));
    expect(cells, contains('c376_1270'));
  });

  test('행사 시간에서 코스 시작 시각 (첫 시각, 9~21시만)', () {
    TimeOfDay? hint(String time) => NearbyEvent.fromMap({...item('t'), 'time': time})!.startTimeHint;
    expect(hint('매일 19:00~23:00'), const TimeOfDay(hour: 19, minute: 0));
    expect(hint('금요일 19:30, 토·일요일 15:00'), const TimeOfDay(hour: 19, minute: 30));
    expect(hint('1회차 14:00 / 2회차 19:00'), const TimeOfDay(hour: 14, minute: 0));
    expect(hint(''), isNull);
    expect(hint('상시 관람'), isNull);
    expect(hint('22:00~24:00 심야 상영'), isNull); // 너무 늦으면 흐름 기본 시각
  });

  test('행사를 코스 1번 장소로: 활동 칸, 종류 글자, 포스터, 설명', () {
    final event = NearbyEvent.fromMap({...item('seoul_1'), 'kind': '공연·행사', 'time': '매일 19:00~23:00'})!;
    final start = event.toStartPlace(today);
    expect(start.isEvent, isTrue);
    expect(start.name, '행사 seoul_1');
    expect(start.categoryName, '문화,예술 > 공연/행사'); // '·'는 업종 글자를 자르므로 '/'
    expect(start.imageUrl, 'https://example.com/a.jpg');
    expect(start.note, '이번 주 공연·행사 · 매일 19:00~23:00');
    expect(start.x, closeTo(lng, 1e-9));
    expect(start.y, closeTo(lat, 1e-9));
    // 만나는 곳(행사장)과 같은 좌표라 코스 추천이 1번 장소로 받아들인다 (50m 안)
    expect(event.location.x, start.x);
    expect(event.location.y, start.y);

    final noTime = NearbyEvent.fromMap(item('b', start: '2026-11-26', end: '2026-11-26'))!.toStartPlace(today);
    expect(noTime.note, '이번 주 전시 · 11/26 (목)');
  });

  test('기간·상태 글자와 코스 짤 날', () {
    final ongoing = NearbyEvent.fromMap(item('a'))!;
    expect(ongoing.periodLabel(today), '~ 11/30');
    expect(ongoing.statusLabel(today), '진행 중');
    expect(ongoing.courseDate(today), today);

    final oneDay = NearbyEvent.fromMap(item('b', start: '2026-11-26', end: '2026-11-26'))!;
    expect(oneDay.periodLabel(today), '11/26 (목)');
    expect(oneDay.statusLabel(today), '11/26 시작');
    expect(oneDay.courseDate(today), DateTime(2026, 11, 26));

    final upcoming = NearbyEvent.fromMap(item('c', start: '2026-11-20', end: '2027-03-28'))!;
    expect(upcoming.periodLabel(today), '11/20 ~ 2027.3.28');
  });
}
