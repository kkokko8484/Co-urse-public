import 'dart:async';

import 'package:course_app/models/models.dart';
import 'package:course_app/widgets/schedule_save.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-24 버그 점검: 일정 저장 (schedule_save.dart)
/// - M10: 지난 날짜를 말없이 오늘로 바꾸지 않고, 등록할 때 막고 안내한다
/// - L4: '누구와'·'상황'에 직접 적은 말이 요약과 후기 요약 정보에 들어간다
/// - L10: 같은 약속은 한 번만 저장한다 (저장 중 다시 눌러도, 시간 제한 뒤 다시 눌러도)
void main() {
  const course = RecommendedCourse(
    headerTitle: '성수동에서 보내는 저녁',
    stops: [],
    estimatedDuration: '4시간',
    detail: PlaceDetail(
      category: '',
      rating: 0,
      reviewCount: 0,
      description: '',
      hours: '',
      menu: '',
      priceRange: '',
      facility: '',
      icon: Icons.place,
      color: Colors.white,
    ),
  );

  group('M10 지난 날짜', () {
    test('흐름의 날짜가 지났어도 오늘로 바꾸지 않는다 (시각은 그대로라 약속이 하루 밀렸다)', () {
      final data = CourseFlowData(mode: FlowMode.solo)
        ..date = DateTime(2020, 1, 1)
        ..startTime = const TimeOfDay(hour: 23, minute: 30);
      final when = ScheduleWhen.fromFlow(data);
      expect(when.date, DateTime(2020, 1, 1));
      expect(when.startTime, const TimeOfDay(hour: 23, minute: 30));
    });

    testWidgets('등록할 때 지난 시간이면 저장하지 않고 [변경]으로 안내한다', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (c) {
            context = c;
            return const SizedBox();
          }),
        ),
      ));

      final data = CourseFlowData(mode: FlowMode.solo)..date = DateTime(2020, 1, 1);
      final saved = registerCourseSchedule(
        context,
        data: data,
        course: course,
        when: ScheduleWhen.fromFlow(data),
      );
      await tester.pump();
      expect(await saved, isFalse);
      expect(find.text('이미 지난 시간이에요. [변경]에서 날짜와 시작 시간을 다시 골라 주세요.'), findsOneWidget);
    });
  });

  group('L4 직접 적은 말', () {
    final when = ScheduleWhen(
      date: DateTime(2026, 11, 27),
      startTime: const TimeOfDay(hour: 18, minute: 0),
      durationHours: 4,
    );
    const here = SelectedLocation(displayName: '하안동', address: '', x: 126.87, y: 37.46);

    test('요약과 후기 요약 정보에 메모가 들어간다', () {
      final data = CourseFlowData(mode: FlowMode.solo)
        ..meetingLocation = here
        ..withWhom.addAll(['친구', '기타'])
        ..withWhomNote = '동호회 사람들'
        ..situation = '기타'
        ..situationNote = '부모님 생신';

      expect(when.subSummary(data), '하안동 · 친구, 동호회 사람들 · 4시간');
      final review = ReviewContext.fromFlow(data);
      expect(review.withWhom, ['친구', '동호회 사람들']);
      expect(review.situation, '부모님 생신');
    });

    test('메모가 없으면 전과 같다', () {
      final data = CourseFlowData(mode: FlowMode.solo)
        ..meetingLocation = here
        ..withWhom.add('연인')
        ..situation = '데이트';

      expect(when.subSummary(data), '하안동 · 연인 · 4시간');
      final review = ReviewContext.fromFlow(data);
      expect(review.withWhom, ['연인']);
      expect(review.situation, '데이트');
    });
  });

  group('L10 같은 약속은 한 번만 저장', () {
    test('저장 중에 다시 등록해도 새로 저장하지 않고 같은 결과를 기다린다', () async {
      final data = CourseFlowData(mode: FlowMode.solo);
      final pending = Completer<String>();
      var saves = 0;
      Future<String> save() {
        saves++;
        return pending.future;
      }

      final first = saveScheduleOnce(data, save);
      final second = saveScheduleOnce(data, save);
      expect(saves, 1);

      pending.complete('schedule-1');
      expect(await first, 'schedule-1');
      expect(await second, 'schedule-1');

      // 저장이 끝난 뒤 다시 등록해도 같은 일정
      expect(await saveScheduleOnce(data, save), 'schedule-1');
      expect(saves, 1);
    });

    test('저장에 실패하면 다시 시도할 수 있다', () async {
      final data = CourseFlowData(mode: FlowMode.solo);
      var saves = 0;

      await expectLater(
        saveScheduleOnce(data, () async {
          saves++;
          throw Exception('offline');
        }),
        throwsException,
      );
      await Future<void>.delayed(Duration.zero);

      final retried = await saveScheduleOnce(data, () async {
        saves++;
        return 'schedule-2';
      });
      expect(retried, 'schedule-2');
      expect(saves, 2);
    });

    test('다른 약속은 따로 저장한다', () async {
      final a = await saveScheduleOnce(CourseFlowData(mode: FlowMode.solo), () async => 'a');
      final b = await saveScheduleOnce(CourseFlowData(mode: FlowMode.solo), () async => 'b');
      expect([a, b], ['a', 'b']);
    });

    test('저장한 뒤 코스나 시간을 바꿔 다시 등록하면 바꾼 코스를 새로 저장한다', () async {
      final data = CourseFlowData(mode: FlowMode.solo);
      var saves = 0;
      Future<String> save() async => 'schedule-${++saves}';

      expect(await saveScheduleOnce(data, save, signature: '식사:A|카페:B'), 'schedule-1');
      // 같은 내용이면 다시 저장하지 않는다
      expect(await saveScheduleOnce(data, save, signature: '식사:A|카페:B'), 'schedule-1');
      // 카페를 바꿨으면 새로 저장한다
      expect(await saveScheduleOnce(data, save, signature: '식사:A|카페:C'), 'schedule-2');
      expect(saves, 2);
    });
  });
}
