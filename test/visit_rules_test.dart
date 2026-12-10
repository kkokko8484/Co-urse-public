import 'package:course_app/models/visit.dart';
import 'package:course_app/services/firestore_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/kakao_local_service.dart';
import 'package:course_app/services/visit_service.dart';
import 'package:course_app/utils/kst.dart';
import 'package:course_app/widgets/schedule_save.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 다녀온 코스 기억하기 (2026-12-03): 언제 묻는지, 장소 열쇠, 후기 모양, 안내 문구, 다시 안 넣는 곳 빼기,
/// 길찾기 도착 기록, 같은 코스로 다시 가기(날짜 기본값·함께 보낼 시간·그날 영업 확인)

SavedCoursePlace _place(
  String name, {
  String category = '식사',
  String time = '18:00 ~ 19:20',
  String url = '',
  String info = '음식점 · 서울 마포구 연남동 239-49 · 120m',
}) =>
    SavedCoursePlace(id: name, name: name, category: category, timeRange: time, info: info, placeUrl: url);

SavedScheduleRecord _schedule(
  String id,
  DateTime date, {
  String start = '18:00',
  String end = '22:00',
  List<SavedCoursePlace>? stops,
  VisitRecord visit = VisitRecord.empty,
}) =>
    SavedScheduleRecord(
      id: id,
      courseId: 'c-$id',
      title: '연남동 저녁',
      estimatedDuration: '4시간',
      date: date,
      startTime: start,
      endTime: end,
      participants: const ['나'],
      stops: stops ?? [_place('골목 국숫집')],
      visit: visit,
    );

KakaoPlace _kakao(String id, String name) => KakaoPlace(
      id: id,
      name: name,
      categoryName: '음식점 > 카페 > 디저트카페',
      addressName: '서울 마포구 연남동 1',
      roadAddressName: '서울 마포구 동교로 1',
      phone: '',
      placeUrl: id.isEmpty ? '' : 'http://place.map.kakao.com/$id',
      x: 126.92,
      y: 37.56,
      distance: 100,
    );

GooglePlace _google({String status = 'OPERATIONAL', List<(int, int, int?, int?)>? periods}) => GooglePlace(
      id: 'g1',
      name: '모퉁이 디저트',
      address: '',
      lat: 37.56,
      lng: 126.92,
      rating: 4.4,
      userRatingCount: 80,
      primaryType: 'cafe',
      googleMapsUri: '',
      photoNames: const [],
      businessStatus: status,
      openPeriods: periods,
    );

void main() {
  group('장소 열쇠', () {
    test('카카오 가게 번호가 있으면 번호로, 없으면 띄어쓰기·기호를 뺀 이름으로', () {
      expect(VisitPlaceKey.of(name: '골목 국숫집', placeUrl: 'http://place.map.kakao.com/26338954'), 'k26338954');
      expect(VisitPlaceKey.of(name: '골목 국숫집', placeUrl: 'https://place.map.kakao.com/m/123'), 'k123');
      expect(VisitPlaceKey.of(name: 'Cafe 모퉁이!'), 'ncafe모퉁이');
      expect(VisitPlaceKey.ofKakao(id: '77', name: '아무 이름'), 'k77');
      expect(VisitPlaceKey.ofKakao(id: '', name: '모퉁이 디저트'), 'n모퉁이디저트');
    });

    test('주소에서 동네 이름', () {
      expect(VisitStop.areaOf('서울 마포구 연남동 239-49'), '연남동');
      expect(VisitStop.areaOf('서울 성동구 성수동2가 1'), '성수동2가');
      expect(VisitStop.areaOf('서울 종로구 종로1가 1'), '종로1가');
      expect(VisitStop.areaOf('서울 강남구 테헤란로 123'), '강남구');
      expect(VisitStop.areaOf(''), '');
    });

    test('일정의 코스 장소 → 후기를 묻는 장소', () {
      final record = _schedule('s1', DateTime(2026, 12, 5), stops: [
        _place('골목 국숫집', url: 'http://place.map.kakao.com/26338954'),
        _place('창고 로스터리', category: '카페', time: '19:30 ~ 20:30', info: '카페 · 서울 성동구 성수동2가 1 · 300m'),
      ]);
      final stops = VisitRules.stopsOf(record);
      expect(stops.map((s) => s.key), ['k26338954', 'n창고로스터리']);
      expect(stops.map((s) => s.area), ['연남동', '성수동2가']);
      expect(stops[1].category, '카페');
      expect(stops[1].timeRange, '19:30 ~ 20:30');
    });
  });

  group('후기 모양', () {
    test('좋았어요는 한 번 눌러 끝: 장소를 따로 고르지 않아도 좋았던 곳으로 본다', () {
      const liked = VisitRecord(course: CourseVerdict.liked);
      expect(liked.placeVerdict('k1'), PlaceVerdict.good);
      const disliked = VisitRecord(course: CourseVerdict.disliked, places: {'k1': PlaceVerdict.bad});
      expect(disliked.placeVerdict('k1'), PlaceVerdict.bad);
      expect(disliked.placeVerdict('k2'), isNull);
    });

    test('장소 후기로 코스 후기를 정한다', () {
      expect(VisitRecord.courseFrom(const {}), isNull);
      expect(VisitRecord.courseFrom(const {'a': PlaceVerdict.good, 'b': PlaceVerdict.bad}), CourseVerdict.disliked);
      expect(VisitRecord.courseFrom(const {'a': PlaceVerdict.good, 'b': PlaceVerdict.notVisited}), CourseVerdict.liked);
      expect(VisitRecord.courseFrom(const {'a': PlaceVerdict.notVisited}), CourseVerdict.skipped);
    });

    test('같은 답인지는 후기만 본다 (도착 기록은 보지 않는다)', () {
      final a = VisitRecord(
        course: CourseVerdict.disliked,
        places: const {'k1': PlaceVerdict.bad},
        arrivals: {'k1': DateTime(2026, 12, 5, 18)},
      );
      const b = VisitRecord(course: CourseVerdict.disliked, places: {'k1': PlaceVerdict.bad});
      const c = VisitRecord(course: CourseVerdict.disliked, places: {'k1': PlaceVerdict.notVisited});
      expect(a.sameAnswer(b), isTrue);
      expect(a.sameAnswer(c), isFalse);
      expect(a.sameAnswer(VisitRecord.empty), isFalse);
      expect(a.copyWith(clearCourse: true, places: const {}).answered, isFalse);
      expect(a.copyWith(clearCourse: true, places: const {}).hasAnything, isTrue); // 도착 기록은 남는다
    });

    test('Firestore 값 읽기: 모르는 값은 버린다', () {
      final arrived = Kst.timestamp(DateTime(2026, 12, 5, 18, 4));
      final record = VisitRecord.fromMap({
        'course': 'disliked',
        'places': {'k1': 'bad', 'k2': 'weird'},
        'arrivals': {'k1': arrived, 'k2': 'not a time'},
      });
      expect(record.course, CourseVerdict.disliked);
      expect(record.places, {'k1': PlaceVerdict.bad});
      expect(record.arrivals, {'k1': DateTime(2026, 12, 5, 18, 4)});
      expect(VisitRecord.fromMap(null).hasAnything, isFalse);
      expect(VisitRecord.fromMap('junk').answered, isFalse);
    });

    test('후기만 바꾼 일정 복사본은 다른 칸을 그대로 둔다', () {
      final record = _schedule('s1', DateTime(2026, 12, 5));
      final copy = record.withVisit(const VisitRecord(course: CourseVerdict.liked));
      expect(copy.visit.course, CourseVerdict.liked);
      expect(copy.id, record.id);
      expect(copy.title, record.title);
      expect(copy.startTime, record.startTime);
      expect(copy.stops, same(record.stops));
    });
  });

  group('홈에서 언제 묻는지', () {
    final now = DateTime(2026, 12, 6, 10); // 일요일 오전
    final yesterday = _schedule('s5', DateTime(2026, 12, 5));
    final threeDaysAgo = _schedule('s3', DateTime(2026, 12, 3));
    final fourDaysAgo = _schedule('s2', DateTime(2026, 12, 2));
    final todayDone = _schedule('s6', DateTime(2026, 12, 6), start: '08:00', end: '09:00');

    test('다음 날부터 3일 동안, 가장 최근 일정 하나만', () {
      expect(VisitRules.toAsk([threeDaysAgo, yesterday, todayDone, fourDaysAgo], now, recording: true)?.id, 's5');
      expect(VisitRules.toAsk([threeDaysAgo, todayDone, fourDaysAgo], now, recording: true)?.id, 's3');
      expect(VisitRules.toAsk([todayDone, fourDaysAgo], now, recording: true), isNull);
    });

    test('기록하기를 끄면 묻지 않는다', () {
      expect(VisitRules.toAsk([yesterday], now, recording: false), isNull);
    });

    test('장소가 없는 일정은 묻지 않는다', () {
      expect(VisitRules.toAsk([_schedule('e', DateTime(2026, 12, 5), stops: const [])], now, recording: true), isNull);
    });

    test('이미 답한 일정은 건너뛰고, 이번에 답한 일정은 답한 모습으로 남긴다', () {
      final answered = yesterday.withVisit(const VisitRecord(course: CourseVerdict.liked));
      expect(VisitRules.toAsk([answered, threeDaysAgo], now, recording: true)?.id, 's3');
      expect(VisitRules.toAsk([answered, threeDaysAgo], now, recording: true, keepId: 's5')?.id, 's5');
    });

    test('스트림보다 먼저 누른 답을 본다', () {
      final asked = VisitRules.toAsk(
        [yesterday, threeDaysAgo],
        now,
        recording: true,
        verdictOf: (r) => r.id == 's5' ? CourseVerdict.skipped : r.visit.course,
      );
      expect(asked?.id, 's3');
    });

    test('자정을 넘긴 일정은 끝난 뒤에 묻는다', () {
      final late = _schedule('late', DateTime(2026, 12, 5), start: '22:00', end: '02:00');
      expect(VisitRules.toAsk([late], DateTime(2026, 12, 6, 1), recording: true), isNull);
      expect(VisitRules.toAsk([late], now, recording: true)?.id, 'late');
    });

    test('좋았던 코스·다녀온 기록은 최근 것이 위', () {
      final likedOld = _schedule('a', DateTime(2026, 11, 28), visit: const VisitRecord(course: CourseVerdict.liked));
      final likedNew = _schedule('b', DateTime(2026, 12, 5), visit: const VisitRecord(course: CourseVerdict.liked));
      final disliked = _schedule('c', DateTime(2026, 12, 3), visit: const VisitRecord(course: CourseVerdict.disliked));
      final noStops = _schedule('d', DateTime(2026, 12, 4),
          stops: const [], visit: const VisitRecord(course: CourseVerdict.liked));
      final future = _schedule('e', DateTime(2026, 12, 10), visit: const VisitRecord(course: CourseVerdict.liked));
      final all = [likedOld, disliked, noStops, likedNew, future, yesterday];
      expect(VisitRules.likedCourses(all, now).map((s) => s.id), ['b', 'a']);
      expect(VisitRules.visited(all).map((s) => s.id), ['e', 'b', 'd', 'c', 'a']);
    });
  });

  group('말', () {
    test('날짜·시각', () {
      expect(VisitRules.daysAgoLabel(1), '어제');
      expect(VisitRules.daysAgoLabel(2), '그저께');
      expect(VisitRules.daysAgoLabel(3), '3일 전');
      expect(VisitRules.dateLabel(DateTime(2026, 12, 5)), '12월 5일 (토)');
      expect(VisitRules.shortDate(DateTime(2026, 12, 5)), '12월 5일');
      expect(VisitRules.clock(DateTime(2026, 12, 5, 18, 4)), '18:04');
    });

    test('은/는, 로/으로', () {
      expect(VisitRules.topic('모퉁이 디저트'), '는');
      expect(VisitRules.topic('골목 국숫집'), '은');
      expect(VisitRules.object('체부동잔치집'), '을');
      expect(VisitRules.object('스태픽스'), '를');
      expect(VisitRules.ro('12월 27일 (일)'), '로'); // ㄹ 받침
      expect(VisitRules.ro('12월 25일 (목)'), '으로');
      expect(VisitRules.ro('12월 26일 (금)'), '으로');
      expect(VisitRules.ro('12월 24일 (수)'), '로');
      expect(VisitRules.ro('abc'), '로');
    });

    test('함께 보낼 시간', () {
      expect(VisitRules.durationLabel(240), '4시간');
      expect(VisitRules.durationLabel(200), '3시간 20분');
      expect(VisitRules.durationLabel(50), '50분');
      expect(VisitRules.durationOf('18:00', '21:20'), 200);
      expect(VisitRules.durationOf('22:00', '02:00'), 240);
      expect(VisitRules.durationOf('', ''), 240);
      expect(VisitRules.durationOf('18:00', '18:00', fallback: 180), 180);
    });

    test('누구와 갔는지', () {
      expect(VisitRules.withWhomLabel(['친구']), '친구와');
      expect(VisitRules.withWhomLabel(['연인']), '연인과');
      expect(VisitRules.withWhomLabel(['가족', '친구']), '가족과');
      expect(VisitRules.withWhomLabel(['부모님']), '부모님과');
      expect(VisitRules.withWhomLabel(['회사 동료']), '회사 동료와');
      expect(VisitRules.withWhomLabel(['반려동물과']), '반려동물과');
      expect(VisitRules.withWhomLabel(['아이와 함께']), '아이와');
      expect(VisitRules.withWhomLabel(['소개팅']), '소개팅');
      expect(VisitRules.withWhomLabel(['비즈니스 미팅']), '비즈니스 미팅');
      expect(VisitRules.withWhomLabel(['친구', '혼자']), '혼자');
      expect(VisitRules.withWhomLabel(['단체 모임']), '모임');
      expect(VisitRules.withWhomLabel(['기타']), '');
      expect(VisitRules.withWhomLabel(const []), '');
    });

    test('추천 결과 안내와 저장 안내', () {
      expect(VisitRules.skippedNotice(['모퉁이 디저트']), '지난번 아쉬웠던 모퉁이 디저트는 빼고 골랐어요');
      expect(VisitRules.skippedNotice(['모퉁이 디저트', '골목 국숫집']), '지난번 아쉬웠던 모퉁이 디저트·골목 국숫집은 빼고 골랐어요');
      expect(VisitRules.savedMessage(const []), '후기를 남겼어요');
      expect(VisitRules.savedMessage(['골목 국숫집']), '골목 국숫집은 다음 코스에 넣지 않을게요');
      expect(VisitRules.savedMessage(const [], edited: true), '후기를 고쳤어요');
      // 2026-12-03 기기 확인: 후기를 고칠 때 전에도 아쉬웠던 곳은 다시 알리지 않는다 (새로 아쉬운 곳만)
      const stops = [
        VisitStop(key: 'k1', name: '에무 영화관', category: '활동', timeRange: '15:00 ~ 16:00'),
        VisitStop(key: 'k2', name: '잔치집', category: '식사', timeRange: '16:00 ~ 17:30'),
        VisitStop(key: 'k3', name: '스태픽스', category: '카페', timeRange: '17:30 ~ 19:00'),
      ];
      const before = {'k1': PlaceVerdict.good, 'k2': PlaceVerdict.bad};
      expect(VisitRules.newlyBadNames(stops, const {}, before), ['잔치집']);
      expect(VisitRules.newlyBadNames(stops, before, {...before, 'k3': PlaceVerdict.notVisited}), isEmpty);
      expect(VisitRules.newlyBadNames(stops, before, {...before, 'k3': PlaceVerdict.bad}), ['스태픽스']);
      expect(VisitRules.newlyBadNames(stops, before, {'k1': PlaceVerdict.bad, 'k2': PlaceVerdict.good}), ['에무 영화관']);
      expect(VisitRules.route(['골목 국숫집', '창고 로스터리']), '골목 국숫집 → 창고 로스터리');
    });
  });

  group('다시 안 넣는 곳', () {
    test('후기를 저장할 때: 새로 아쉬운 곳만 더하고, [다시 넣기]한 곳은 다른 장소만 고쳐도 다시 빼지 않는다', () {
      const stops = [
        VisitStop(key: 'k1', name: '에무 영화관', category: '활동', timeRange: '15:00 ~ 16:00'),
        VisitStop(key: 'k2', name: '잔치집', category: '식사', timeRange: '16:00 ~ 17:30'),
        VisitStop(key: 'k3', name: '스태픽스', category: '카페', timeRange: '17:30 ~ 19:00'),
      ];
      // 처음 남길 때: 아쉬운 곳은 더하고, 나머지는 (이 일정이 넣었을 수도 있으니) 뺀다
      var plan = VisitRules.skipChanges(
        scheduleId: 's1',
        stops: stops,
        before: const {},
        after: const {'k1': PlaceVerdict.good, 'k2': PlaceVerdict.bad},
        skipped: const [],
      );
      expect(plan.add.map((s) => s.key), ['k2']);
      expect(plan.remove, ['k1', 'k3']);

      // 잔치집은 마이 › 다녀온 곳에서 [다시 넣기]로 목록에서 빠졌다. 스태픽스 후기만 고쳐도 잔치집을 다시 더하지 않는다
      const before = {'k1': PlaceVerdict.good, 'k2': PlaceVerdict.bad};
      plan = VisitRules.skipChanges(
        scheduleId: 's1',
        stops: stops,
        before: before,
        after: {...before, 'k3': PlaceVerdict.notVisited},
        skipped: const [],
      );
      expect(plan.add, isEmpty);
      expect(plan.remove, ['k1', 'k3']);

      // 아쉽지 않던 곳을 새로 아쉽다고 하면 더한다
      plan = VisitRules.skipChanges(
        scheduleId: 's1',
        stops: stops,
        before: before,
        after: {...before, 'k3': PlaceVerdict.bad},
        skipped: const [],
      );
      expect(plan.add.map((s) => s.key), ['k3']);

      // 다른 일정에서 아쉬웠다고 한 곳은 이 일정에서 좋았다고 해도 그대로 둔다
      plan = VisitRules.skipChanges(
        scheduleId: 's1',
        stops: stops,
        before: before,
        after: const {'k1': PlaceVerdict.good, 'k2': PlaceVerdict.good},
        skipped: const [
          SkippedPlace(key: 'k1', name: '에무 영화관', scheduleId: 's0'),
          SkippedPlace(key: 'k2', name: '잔치집', scheduleId: 's1'),
        ],
      );
      expect(plan.add, isEmpty);
      expect(plan.remove, ['k2', 'k3']);
    });

    test('그 가게 하나만 뺀다: 같은 이름의 다른 지점(번호가 다름)은 그대로', () {
      const skipped = [
        SkippedPlace(key: 'k1', name: '모퉁이 디저트'),
        SkippedPlace(key: 'n골목국숫집', name: '골목 국숫집'),
      ];
      final (kept, dropped) = VisitRules.dropSkipped([
        _kakao('1', '모퉁이 디저트'),
        _kakao('3', '모퉁이 디저트'),
        _kakao('', '골목 국숫집'),
        _kakao('9', '창고 로스터리'),
      ], skipped);
      expect(kept.map((p) => p.id), ['3', '9']);
      expect(dropped, ['모퉁이 디저트', '골목 국숫집']);
    });

    test('없으면 후보 그대로', () {
      final places = [_kakao('1', '모퉁이 디저트')];
      final (kept, dropped) = VisitRules.dropSkipped(places, const []);
      expect(kept, same(places));
      expect(dropped, isEmpty);
    });

    test('회원 문서 읽기: 최근에 더한 곳이 위, 기록하기는 기본 켜짐', () {
      final prefs = VisitPrefs.fromUserDoc({
        'skipPlaces': {
          'k1': {'name': '오래된 곳', 'addedAt': Kst.timestamp(DateTime(2026, 11, 20))},
          'k2': {'name': '최근 곳', 'addedAt': Kst.timestamp(DateTime(2026, 12, 3))},
          'k3': 'junk',
          'k4': {'name': '시각 모름'},
        },
      });
      expect(prefs.recording, isTrue);
      expect(prefs.skipped.map((s) => s.name), ['최근 곳', '오래된 곳', '시각 모름']);
      expect(VisitPrefs.fromUserDoc({'visitRecording': false}).recording, isFalse);
      expect(VisitPrefs.fromUserDoc(null).skipped, isEmpty);
    });

    test('저장했다가 다시 읽으면 같은 곳', () {
      final stop = VisitStop.of(
        name: '모퉁이 디저트',
        category: '카페',
        timeRange: '19:30 ~ 20:30',
        placeUrl: 'http://place.map.kakao.com/42',
        location: '서울 마포구 연남동 1',
      );
      final place = SkippedPlace.fromStop(stop, scheduleId: 's5', visitedOn: DateTime(2026, 12, 5, 18));
      final back = SkippedPlace.fromMap(place.key, place.toMap());
      expect(back.key, 'k42');
      expect(back.name, '모퉁이 디저트');
      expect(back.category, '카페');
      expect(back.area, '연남동');
      expect(back.scheduleId, 's5');
      expect(back.visitedOn, DateTime(2026, 12, 5));
      expect(back.matches(id: '42', name: '아무 이름'), isTrue);
      expect(back.matches(id: '43', name: '모퉁이 디저트'), isFalse);
    });
  });

  group('다녀온 곳은 다음 혼자 코스에서 뒤로 (2026-12-07)', () {
    final now = DateTime(2026, 12, 7, 12);
    final past = DateTime(2026, 12, 5);

    test('끝난 일정의 장소만: 좋았어요·안 갔어요는 빼고, 후기를 안 남긴 곳·아쉬웠던 곳은 다녀온 곳', () {
      final schedules = [
        // 후기 없음 → 일정대로 다녀왔다고 본다
        _schedule('s1', past, stops: [_place('골목 국숫집'), _place('창고 로스터리', category: '카페')]),
        // 장소마다 고른 후기
        _schedule('s2', DateTime(2026, 12, 1), stops: [
          _place('모퉁이 디저트', url: 'http://place.map.kakao.com/42'),
          _place('잔치집'),
          _place('스태픽스'),
        ], visit: const VisitRecord(course: CourseVerdict.disliked, places: {
          'k42': PlaceVerdict.bad,
          'n잔치집': PlaceVerdict.good,
          'n스태픽스': PlaceVerdict.notVisited,
        })),
        // 코스 전체 좋았어요 → 모든 장소가 좋았던 곳
        _schedule('s3', DateTime(2026, 11, 28), stops: [_place('에무 영화관')],
            visit: const VisitRecord(course: CourseVerdict.liked)),
        // 코스 전체 안 갔어요
        _schedule('s4', DateTime(2026, 11, 27), stops: [_place('바다 횟집')],
            visit: const VisitRecord(course: CourseVerdict.skipped)),
        // 아직 안 끝난 일정 (오늘 저녁)
        _schedule('s5', DateTime(2026, 12, 7), stops: [_place('저녁 파스타')]),
      ];
      expect(VisitRules.visitedKeys(schedules, now), {'n골목국숫집', 'n창고로스터리', 'k42'});
    });

    test('다른 일정에서 한 번이라도 좋았다고 한 곳은 뒤로 미루지 않는다', () {
      final schedules = [
        _schedule('s1', past, stops: [_place('골목 국숫집')]),
        _schedule('s2', DateTime(2026, 11, 20), stops: [_place('골목 국숫집')],
            visit: const VisitRecord(course: CourseVerdict.liked)),
      ];
      expect(VisitRules.visitedKeys(schedules, now), isEmpty);
    });

    test('후보 맞추기: 번호로 적힌 곳은 번호로만, 이름으로 적힌 곳은 이름으로', () {
      const keys = {'k42', 'n골목국숫집'};
      expect(VisitRules.isVisited(keys, _kakao('42', '아무 이름')), isTrue);
      expect(VisitRules.isVisited(keys, _kakao('43', '모퉁이 디저트')), isFalse);
      expect(VisitRules.isVisited(keys, _kakao('7', '골목 국숫집')), isTrue);
      expect(VisitRules.isVisited(keys, _kakao('', '골목 국숫집')), isTrue);
      expect(VisitRules.isVisited(const {}, _kakao('42', '모퉁이 디저트')), isFalse);
    });

    test('기록하기를 끄면 쓰지 않고, 일정은 부를 때 시각으로 다시 본다', () {
      final service = VisitService.instance;
      addTearDown(() {
        service.noteSchedules(const []);
        service.prefs.value = VisitPrefs.initial;
      });
      service.noteSchedules([_schedule('s1', DateTime(2026, 12, 7), stops: [_place('저녁 파스타')])]);
      // 18:00~22:00 일정: 끝나기 전에는 다녀온 곳이 아니고, 끝난 뒤에는 다녀온 곳
      expect(service.visitedKeys(now: DateTime(2026, 12, 7, 21)), isEmpty);
      expect(service.visitedKeys(now: DateTime(2026, 12, 7, 23)), {'n저녁파스타'});
      service.prefs.value = const VisitPrefs(recording: false);
      expect(service.visitedKeys(now: DateTime(2026, 12, 7, 23)), isEmpty);
    });
  });

  group('길찾기 도착 기록', () {
    final date = DateTime(2026, 12, 5);

    test('일정 시작 3시간 전부터 끝나고 3시간 뒤까지만', () {
      bool counts(DateTime now, {String start = '18:00', String end = '22:00'}) =>
          VisitRules.arrivalCounts(date: date, startTime: start, endTime: end, now: now);
      expect(counts(DateTime(2026, 12, 5, 15)), isTrue);
      expect(counts(DateTime(2026, 12, 5, 14, 59)), isFalse);
      expect(counts(DateTime(2026, 12, 6, 1)), isTrue);
      expect(counts(DateTime(2026, 12, 6, 1, 1)), isFalse);
      expect(counts(DateTime(2026, 12, 6, 4, 30), start: '22:00', end: '02:00'), isTrue); // 자정을 넘긴 일정
    });
  });

  group('같은 코스로 다시 가기', () {
    final saturday = DateTime(2026, 12, 5);

    test('날짜 기본값: 지난번과 같은 요일 중 시작 시각이 아직 안 지난 가장 가까운 날', () {
      expect(VisitRules.defaultReuseDate(saturday, DateTime(2026, 12, 6, 10), startMinutes: 18 * 60),
          DateTime(2026, 12, 12));
      expect(VisitRules.defaultReuseDate(saturday, DateTime(2026, 12, 12, 10), startMinutes: 18 * 60),
          DateTime(2026, 12, 12));
      expect(VisitRules.defaultReuseDate(saturday, DateTime(2026, 12, 12, 19), startMinutes: 18 * 60),
          DateTime(2026, 12, 19));
    });

    test('함께 보낼 시간은 지난번 그대로 분까지', () {
      final when = ScheduleWhen(
        date: DateTime(2026, 12, 12),
        startTime: const TimeOfDay(hour: 18, minute: 0),
        durationHours: 3,
        durationMinutes: 200,
      );
      expect(when.totalMinutes, 200);
      expect(when.endText, '21:20');
      expect(when.summary, '12월 12일 (토) 18:00 ~ 21:20');
      final moved = when.copyWith(startTime: const TimeOfDay(hour: 22, minute: 0));
      expect(moved.totalMinutes, 200);
      expect(moved.summary, '12월 12일 (토) 22:00 ~ 다음 날 01:20');
      final hoursOnly = ScheduleWhen(
        date: DateTime(2026, 12, 12),
        startTime: const TimeOfDay(hour: 18, minute: 0),
        durationHours: 4,
      );
      expect(hoursOnly.totalMinutes, 240);
      expect(hoursOnly.endText, '22:00');
    });

    group('그날 영업 확인', () {
      // 화~일 11:00 – 21:00, 월요일 휴무 (Google 요일: 일=0 … 토=6)
      final regular = _google(periods: [
        for (final day in [0, 2, 3, 4, 5, 6]) (day, 11 * 60, day, 21 * 60),
      ]);
      final saturdayEvening = DateTime(2026, 12, 12, 18);

      test('모르면 확인하지 못했다고만', () {
        final status = ReuseOpenStatus.of(null, saturdayEvening, 60);
        expect(status.kind, ReuseOpenKind.unknown);
        expect(status.isProblem, isFalse);
        expect(status.label(saturdayEvening), '영업시간을 확인하지 못했어요');
        expect(ReuseOpenStatus.of(_google(), saturdayEvening, 60).kind, ReuseOpenKind.unknown);
      });

      test('문을 닫은 가게·임시 휴업', () {
        final closed = ReuseOpenStatus.of(_google(status: 'CLOSED_PERMANENTLY'), saturdayEvening, 60);
        expect(closed.isProblem, isTrue);
        expect(closed.label(saturdayEvening), '문을 닫은 가게예요');
        final paused = ReuseOpenStatus.of(_google(status: 'CLOSED_TEMPORARILY'), saturdayEvening, 60);
        expect(paused.label(saturdayEvening), '임시 휴업 중이에요');
      });

      test('24시간', () {
        final status = ReuseOpenStatus.of(_google(periods: const [(0, 0, null, null)]), saturdayEvening, 60);
        expect(status.kind, ReuseOpenKind.open);
        expect(status.label(saturdayEvening), '그날 영업해요 · 24시간');
      });

      test('그날 영업, 쉬는 요일, 그 시간엔 닫음', () {
        final open = ReuseOpenStatus.of(regular, saturdayEvening, 60);
        expect(open.kind, ReuseOpenKind.open);
        expect(open.label(saturdayEvening), '그날 영업해요 · 11:00 – 21:00');

        final monday = DateTime(2026, 12, 14, 18);
        final dayOff = ReuseOpenStatus.of(regular, monday, 60);
        expect(dayOff.kind, ReuseOpenKind.closedDay);
        expect(dayOff.isProblem, isTrue);
        expect(dayOff.label(monday), '월요일은 쉬어요');

        final late = DateTime(2026, 12, 12, 20, 30);
        final tooLate = ReuseOpenStatus.of(regular, late, 60);
        expect(tooLate.kind, ReuseOpenKind.closedTime);
        expect(tooLate.label(late), '그 시간엔 문을 닫아요 · 영업 11:00 – 21:00');
      });

      test('전날 밤에 열어 자정을 넘겨 여는 술집은 쉬는 날로 보지 않는다', () {
        final bar = _google(periods: const [(5, 18 * 60, 6, 2 * 60)]); // 금 18:00 ~ 토 02:00
        final afterMidnight = DateTime(2026, 12, 12, 1); // 토 01:00
        final status = ReuseOpenStatus.of(bar, afterMidnight, 30);
        expect(status.kind, ReuseOpenKind.open);
        expect(status.label(afterMidnight), '그날 영업해요');
      });
    });
  });
}
