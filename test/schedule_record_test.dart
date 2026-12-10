import 'package:course_app/services/firestore_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 일정 목록에 보여 줄 장소 순서·시간, 지난 일정 판단 (2026-11-24 버그 점검 M22·M23·M24)
SavedCoursePlace _place(String id, String timeRange, {int? order}) => SavedCoursePlace(
      id: id,
      name: id,
      category: '식사',
      timeRange: timeRange,
      info: '음식점 · 서울 마포구 · 120m',
      x: 126.92,
      y: 37.55,
      placeUrl: 'https://place.map.kakao.com/1',
      reason: '분위기가 좋아요',
      googlePlaceId: 'ChIJ1',
      order: order,
    );

SavedScheduleRecord _schedule(DateTime date, String start, String end) => SavedScheduleRecord(
      id: 's1',
      courseId: 'c1',
      title: '홍대 저녁',
      estimatedDuration: '4시간',
      date: date,
      startTime: start,
      endTime: end,
      participants: const ['나'],
      stops: const [],
    );

List<String> _ids(List<SavedCoursePlace> places) => [for (final p in places) p.id];

void main() {
  group('장소 순서 (M22)', () {
    test('순서(order)가 있으면 시간과 상관없이 그 순서', () {
      final sorted = SavedCoursePlace.inCourseOrder([
        _place('술집', '00:20 ~ 01:30', order: 2),
        _place('식사', '21:00 ~ 22:30', order: 0),
        _place('카페', '22:30 ~ 00:20', order: 1),
      ], startTime: '21:00');
      expect(_ids(sorted), ['식사', '카페', '술집']);
    });

    test('예전 문서(순서 없음)는 시작 시각부터 지난 시간 순서: 자정을 넘긴 장소가 앞에 오지 않는다', () {
      final sorted = SavedCoursePlace.inCourseOrder([
        _place('술집', '00:20 ~ 01:30'),
        _place('식사', '21:00 ~ 22:30'),
        _place('카페', '22:30 ~ 00:20'),
      ], startTime: '21:00');
      expect(_ids(sorted), ['식사', '카페', '술집']);
    });

    test('자정을 넘지 않는 코스는 예전처럼 시간 순서, 시각을 모르는 장소는 맨 뒤', () {
      final sorted = SavedCoursePlace.inCourseOrder([
        _place('시간 모름', ''),
        _place('카페', '14:30 ~ 16:00'),
        _place('식사', '12:00 ~ 14:00'),
        _place('활동', '16:10 ~ 18:00'),
      ], startTime: '12:00');
      expect(_ids(sorted), ['식사', '카페', '활동', '시간 모름']);
    });

    test('일부만 순서가 있으면 시간으로 정렬한다', () {
      final sorted = SavedCoursePlace.inCourseOrder([
        _place('카페', '22:30 ~ 00:20', order: 0),
        _place('식사', '21:00 ~ 22:30'),
      ], startTime: '21:00');
      expect(_ids(sorted), ['식사', '카페']);
    });

    test('Firestore 문서의 order 읽기 (없거나 숫자가 아니면 null)', () {
      expect(SavedCoursePlace.fromMap('a', {'order': 2}).order, 2);
      expect(SavedCoursePlace.fromMap('a', {'order': 1.0}).order, 1);
      expect(SavedCoursePlace.fromMap('a', {}).order, isNull);
      expect(SavedCoursePlace.fromMap('a', {'order': 'x'}).order, isNull);
    });
  });

  group('날짜·시간 변경 때 장소 시간 옮기기 (M23)', () {
    test('시작 시각 차이 (앞당기면 하루를 돌아 이어서 센다)', () {
      expect(SavedCoursePlace.minutesBetweenClocks('18:00', '19:30'), 90);
      expect(SavedCoursePlace.minutesBetweenClocks('18:00', '17:00'), 23 * 60);
      expect(SavedCoursePlace.minutesBetweenClocks('23:00', '01:00'), 120);
      expect(SavedCoursePlace.minutesBetweenClocks('18:00', '18:00'), 0);
      expect(SavedCoursePlace.minutesBetweenClocks(null, '18:00'), 0);
      expect(SavedCoursePlace.minutesBetweenClocks('18:00', '시간 미정'), 0);
    });

    test('장소 시간 글자를 옮긴다 (자정을 넘기면 0시부터)', () {
      expect(SavedCoursePlace.shiftTimeRange('18:00 ~ 19:30', 90), '19:30 ~ 21:00');
      expect(SavedCoursePlace.shiftTimeRange('23:30 ~ 00:30', 60), '00:30 ~ 01:30');
      final earlier = SavedCoursePlace.minutesBetweenClocks('18:00', '17:00');
      expect(SavedCoursePlace.shiftTimeRange('18:00 ~ 19:30', earlier), '17:00 ~ 18:30');
      expect(SavedCoursePlace.shiftTimeRange('9:05~10:00', 60), '10:05~11:00');
      expect(SavedCoursePlace.shiftTimeRange('시간 미정', 60), '시간 미정');
      expect(SavedCoursePlace.shiftTimeRange('18:00 ~ 19:30', 0), '18:00 ~ 19:30');
    });

    test('시간만 바뀌고 나머지 정보는 그대로', () {
      final place = _place('식사', '18:00 ~ 19:30', order: 0);
      final moved = place.shiftedBy(120);
      expect(moved.timeRange, '20:00 ~ 21:30');
      expect([moved.id, moved.name, moved.category, moved.info], [place.id, place.name, place.category, place.info]);
      expect([moved.x, moved.y, moved.placeUrl, moved.reason, moved.googlePlaceId, moved.order],
          [place.x, place.y, place.placeUrl, place.reason, place.googlePlaceId, place.order]);
      expect(identical(place.shiftedBy(0), place), isTrue);
    });

    test('옮긴 뒤에도 코스 순서는 그대로 (새 시작 시각 기준)', () {
      final shift = SavedCoursePlace.minutesBetweenClocks('18:00', '23:00');
      final moved = [
        for (final p in [
          _place('식사', '18:00 ~ 19:30'),
          _place('카페', '19:30 ~ 21:00'),
          _place('활동', '21:00 ~ 22:00'),
        ])
          p.shiftedBy(shift),
      ];
      expect([for (final p in moved) p.timeRange], ['23:00 ~ 00:30', '00:30 ~ 02:00', '02:00 ~ 03:00']);
      expect(_ids(SavedCoursePlace.inCourseOrder(moved.reversed, startTime: '23:00')), ['식사', '카페', '활동']);
    });
  });

  group('지난 일정 (M24)', () {
    final day = DateTime(2026, 11, 24);

    test('오늘 일정도 끝나는 시각이 지나면 지난 일정', () {
      final s = _schedule(day, '18:00', '20:00');
      expect(s.isPastAt(DateTime(2026, 11, 24, 17)), isFalse);
      expect(s.isPastAt(DateTime(2026, 11, 24, 19)), isFalse); // 진행 중
      expect(s.isPastAt(DateTime(2026, 11, 24, 20)), isTrue);
      expect(s.isPastAt(DateTime(2026, 11, 24, 23)), isTrue);
    });

    test('자정을 넘는 일정은 다음 날 끝나는 시각까지 다가오는 일정', () {
      final s = _schedule(day, '22:00', '02:00');
      expect(s.isPastAt(DateTime(2026, 11, 25, 1, 30)), isFalse);
      expect(s.isPastAt(DateTime(2026, 11, 25, 2)), isTrue);
      expect(
        SavedScheduleRecord.endOf(date: DateTime(2026, 11, 30), startTime: '21:00', endTime: '01:00'),
        DateTime(2026, 12, 1, 1),
      );
    });

    test('끝 시각을 모르면 시작 시각, 둘 다 모르면 그날이 끝날 때', () {
      expect(_schedule(day, '18:00', '').isPastAt(DateTime(2026, 11, 24, 17, 59)), isFalse);
      expect(_schedule(day, '18:00', '').isPastAt(DateTime(2026, 11, 24, 18)), isTrue);
      expect(_schedule(day, '', '').isPastAt(DateTime(2026, 11, 24, 23, 59)), isFalse);
      expect(_schedule(day, '', '').isPastAt(DateTime(2026, 11, 25)), isTrue);
    });

    test('어제 일정은 지난 일정, 내일 일정은 다가오는 일정', () {
      final now = DateTime(2026, 11, 24, 9);
      expect(_schedule(DateTime(2026, 11, 23), '18:00', '22:00').isPastAt(now), isTrue);
      expect(_schedule(DateTime(2026, 11, 25), '10:00', '12:00').isPastAt(now), isFalse);
    });
  });

  group('일정 제목 (2026-11-25: 모임 코스를 고친 뒤에도 처음 이름이 보였다)', () {
    const title = FirestoreService.scheduleTitleOf;
    const course = {'headerTitle': '한옥달에서 즐기는\n저녁'};

    test('모임 코스를 함께 고쳤으면 가장 큰 번호 장소에 적힌 이름', () {
      final t = title(schedule: const {}, course: course, latestPlaces: const [
        {'name': '통인스윗', 'courseTitle': '디저트와 산책으로 채운 저녁'},
        {'name': '사직근린공원', 'courseTitle': '디저트와 산책으로 채운 저녁'},
      ]);
      expect(t.title, '디저트와 산책으로 채운 저녁');
      expect(t.edited, isFalse);
    });

    test('고친 적이 없으면 코스 이름 (두 줄은 한 줄로), 그것도 없으면 "저장된 코스"', () {
      expect(title(schedule: const {}, course: course, latestPlaces: const [{'name': '한옥달'}]).title, '한옥달에서 즐기는 저녁');
      expect(title(schedule: const {}, course: const {}).title, '저장된 코스');
    });

    test('내 일정에서 직접 바꾼 제목은 코스 이름이 바뀌어도 그대로, 바꾼 제목으로 본다', () {
      final renamed = title(
        schedule: const {'title': '체리 생일', 'titleEdited': true},
        course: course,
        latestPlaces: const [{'courseTitle': '디저트와 산책으로 채운 저녁'}],
      );
      expect(renamed.title, '체리 생일');
      expect(renamed.edited, isTrue);

      // 표시가 없던 예전 일정: 코스 이름과 다르면 바꾼 제목
      expect(title(schedule: const {'title': '체리 생일'}, course: course).edited, isTrue);
    });

    test('일정 편집 저장이 적은 제목은 코스 이름과 같아서 바꾼 제목이 아니다', () {
      final saved = title(
        schedule: const {'title': '카페와 야경으로 채운 저녁'},
        course: const {'headerTitle': '카페와 야경으로 채운 저녁'},
      );
      expect(saved.title, '카페와 야경으로 채운 저녁');
      expect(saved.edited, isFalse);
    });
  });
}
