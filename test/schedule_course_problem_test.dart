import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:course_app/services/auth_stream.dart';
import 'package:course_app/services/firestore_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 코스를 다 읽지 못한 일정 (2026-12-09, 아이폰 웹 일정 탭의 빈 '저장된 코스')
/// 전에는 까닭과 상관없이 이름이 '저장된 코스'이고 안이 빈 일정으로 보였다 (방장이 아니었던 확정 모임에서 나감,
/// 방장이 모임을 지움, 코스가 지워짐). 이제 이런 일정은 목록에 보여 주지 않고, 서버가 되살리거나 지운다.
SavedScheduleRecord _record(String id, {int day = 3, int stops = 2}) => SavedScheduleRecord(
      id: id,
      courseId: 'c-$id',
      title: '코스 $id',
      estimatedDuration: '',
      date: DateTime(2026, 12, day),
      startTime: '18:00',
      endTime: '21:00',
      participants: const ['나'],
      stops: [
        for (var i = 0; i < stops; i++)
          SavedCoursePlace(id: 'p$i', category: '식당', timeRange: '18:00 - 19:00', name: '가게 $i', info: ''),
      ],
    );

ScheduleLoad _failed(String id, ScheduleCourseProblem problem) => ScheduleLoad.failed(id, problem);

void main() {
  group('못 읽은 까닭', () {
    test('보안 규칙이 거절하거나 코스가 없으면 볼 수 없는 코스 (서버에 맡긴다)', () {
      for (final code in ['permission-denied', 'not-found']) {
        expect(
          ScheduleCourseProblem.of(FirebaseException(plugin: 'cloud_firestore', code: code)),
          ScheduleCourseProblem.unavailable,
        );
      }
    });

    test('연결 문제 등 그 밖의 실패는 이번에만 못 읽은 것 (잠시 뒤 다시 읽는다)', () {
      for (final code in ['unavailable', 'deadline-exceeded', 'internal']) {
        expect(
          ScheduleCourseProblem.of(FirebaseException(plugin: 'cloud_firestore', code: code)),
          ScheduleCourseProblem.loadFailed,
        );
      }
      expect(ScheduleCourseProblem.of(Exception('boom')), ScheduleCourseProblem.loadFailed);
      expect(ScheduleCourseProblem.of(const FormatException('x')), ScheduleCourseProblem.loadFailed);
    });
  });

  group('목록에 보일 일정 고르기 (sortOutSchedules)', () {
    test('다 읽은 일정만 날짜 늦은 순으로 보여 주고, 못 읽은 일정은 빈 카드로 보여 주지 않는다', () {
      final lastGood = <String, SavedScheduleRecord>{};
      final sorted = FirestoreService.sortOutSchedules([
        ScheduleLoad.loaded(_record('a', day: 3)),
        _failed('gone', ScheduleCourseProblem.unavailable),
        ScheduleLoad.loaded(_record('b', day: 9)),
        _failed('blank', ScheduleCourseProblem.empty),
        _failed('offline', ScheduleCourseProblem.loadFailed),
      ], lastGood);

      expect(sorted.visible.map((r) => r.id), ['b', 'a']);
      expect(sorted.visible.every((r) => r.stops.isNotEmpty), isTrue);
      // 볼 수 없는 코스·장소 없는 코스는 서버에 맡기고, 연결 문제는 다시 읽는다
      expect(sorted.repair, ['gone', 'blank']);
      expect(sorted.empty, ['blank']);
      expect(sorted.retry, isTrue);
      expect(lastGood.keys, unorderedEquals(['a', 'b']));
    });

    test('전에 다 읽어 둔 일정은 잠깐 못 읽어도(연결·서버가 되살리는 중) 그대로 보여 준다', () {
      final lastGood = <String, SavedScheduleRecord>{};
      FirestoreService.sortOutSchedules([ScheduleLoad.loaded(_record('a')), ScheduleLoad.loaded(_record('b'))], lastGood);

      final sorted = FirestoreService.sortOutSchedules([
        _failed('a', ScheduleCourseProblem.loadFailed),
        _failed('b', ScheduleCourseProblem.unavailable),
      ], lastGood);
      expect(sorted.visible.map((r) => r.id), unorderedEquals(['a', 'b']));
      expect(sorted.visible.every((r) => r.stops.isNotEmpty), isTrue);
      expect(sorted.repair, ['b']);
      expect(sorted.retry, isTrue);
    });

    test('지운 일정은 기억에서도 지운다 (다시 못 읽혀도 되살아나지 않게)', () {
      final lastGood = <String, SavedScheduleRecord>{};
      FirestoreService.sortOutSchedules([ScheduleLoad.loaded(_record('a')), ScheduleLoad.loaded(_record('b'))], lastGood);
      FirestoreService.sortOutSchedules([ScheduleLoad.loaded(_record('a'))], lastGood);
      expect(lastGood.keys, ['a']);
    });

    test('모두 읽으면 서버에 맡길 것도, 다시 읽을 것도 없다', () {
      final sorted = FirestoreService.sortOutSchedules([ScheduleLoad.loaded(_record('a'))], {});
      expect(sorted.repair, isEmpty);
      expect(sorted.empty, isEmpty);
      expect(sorted.retry, isFalse);
    });
  });

  group('일정 목록 다시 읽기 신호 합치기 (mergeStreams)', () {
    test('어느 것에서 와도 보내고, 하나가 끝나도 남은 것은 계속 받는다', () async {
      final places = StreamController<String>();
      final repaired = StreamController<String>.broadcast();
      final retry = StreamController<String>();
      final got = <String>[];
      final sub = mergeStreams([places.stream, repaired.stream, retry.stream]).listen(got.add);

      places.add('장소 바뀜');
      repaired.add('서버가 고침');
      retry.add('다시 읽기');
      // 장소 실시간 구독이 거절되면 한 번 보내고 끝난다 (FirestoreService._placeChanges)
      await places.close();
      repaired.add('서버가 또 고침');
      await Future<void>.delayed(Duration.zero);

      expect(got, ['장소 바뀜', '서버가 고침', '다시 읽기', '서버가 또 고침']);
      await sub.cancel();
      expect(repaired.hasListener, isFalse);
      expect(retry.hasListener, isFalse);
    });

    test('모두 끝나면 끝난다', () async {
      final done = Completer<void>();
      mergeStreams([Stream.value(1), Stream.value(2)]).listen(null, onDone: done.complete);
      await done.future.timeout(const Duration(seconds: 1));
      final empty = Completer<void>();
      mergeStreams<int>([]).listen(null, onDone: empty.complete);
      await empty.future.timeout(const Duration(seconds: 1));
    });
  });
}
