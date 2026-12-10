import 'package:course_app/models/models.dart';
import 'package:course_app/models/visit.dart';
import 'package:course_app/screens/course_reuse_screen.dart';
import 'package:course_app/services/firestore_service.dart';
import 'package:course_app/services/google_places_service.dart';
import 'package:course_app/services/place_info_service.dart';
import 'package:course_app/services/visit_service.dart';
import 'package:course_app/widgets/schedule_save.dart';
import 'package:course_app/widgets/visit_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 다녀온 코스 기억하기 (2026-12-03) 화면 조각: 홈 카드, 장소마다 남기기 창, 다시 가기 카드, 일정 상세 배지,
/// '언제 다시 갈까요?' 창. 앱은 늘 폭 411 기준으로 그린다 (ResponsiveScale).

SavedScheduleRecord _record({VisitRecord visit = VisitRecord.empty, List<String> withWhom = const ['친구']}) =>
    SavedScheduleRecord(
      id: 's5',
      courseId: 'c5',
      title: '연남동에서 보내는 토요일 저녁',
      estimatedDuration: '4시간',
      date: DateTime(2026, 12, 5),
      startTime: '18:00',
      endTime: '21:20',
      participants: const ['나'],
      stops: const [
        SavedCoursePlace(
          id: '1',
          name: '골목 국숫집',
          category: '식사',
          timeRange: '18:00 ~ 19:20',
          info: '음식점 · 서울 마포구 연남동 239-49 · 120m',
          placeUrl: 'http://place.map.kakao.com/101',
        ),
        SavedCoursePlace(
          id: '2',
          name: '모퉁이 디저트',
          category: '카페',
          timeRange: '19:30 ~ 20:20',
          info: '카페 · 서울 마포구 연남동 1 · 300m',
          placeUrl: 'http://place.map.kakao.com/102',
        ),
        SavedCoursePlace(
          id: '3',
          name: '성수 사진 전시관',
          category: '활동',
          timeRange: '20:30 ~ 21:20',
          info: '전시 · 서울 성동구 성수동2가 1 · 1.2km',
        ),
      ],
      reviewContext: ReviewContext(withWhom: withWhom),
      visit: visit,
    );

/// 가짜 영업시간 조회: 가게 이름 → Google 정보 (없으면 확인 못 함)
class _FakePlaceInfo extends PlaceInfoService {
  final Map<String, GooglePlace?> byName;

  _FakePlaceInfo(this.byName);

  @override
  Future<GooglePlace?> lookupStopResolving(CourseStop stop, {String address = '', bool rethrowErrors = false}) async =>
      byName[stop.name];
}

GooglePlace _google(String name, List<(int, int, int?, int?)> periods) => GooglePlace(
      id: 'g-$name',
      name: name,
      address: '',
      lat: 0,
      lng: 0,
      rating: 4.3,
      userRatingCount: 40,
      primaryType: 'restaurant',
      googleMapsUri: '',
      photoNames: const [],
      businessStatus: 'OPERATIONAL',
      openPeriods: periods,
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(411 * 3, 820 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _pumpInList(WidgetTester tester, Widget child) async {
  _phone(tester);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ListView(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16), children: [child]),
    ),
  ));
}

/// 버튼 하나로 아래 창을 여는 화면
Future<void> _pumpOpener(WidgetTester tester, Future<void> Function(BuildContext context) open) async {
  _phone(tester);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(onPressed: () => open(context), child: const Text('열기')),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('열기'));
  await tester.pumpAndSettle();
}

void main() {
  group('홈 어제 다녀온 코스 카드', () {
    testWidgets('답하기 전: 세 가지 답, 위쪽을 누르면 일정 상세', (tester) async {
      CourseVerdict? answered;
      var opened = 0;
      await _pumpInList(
        tester,
        VisitAskCard(
          record: _record(),
          verdict: null,
          daysAgo: 1,
          onOpen: () => opened++,
          onAnswer: (v) => answered = v,
          onPlaces: () {},
          onUndo: () {},
        ),
      );
      expect(find.text('어제 · 12월 5일 (토) · 장소 3곳'), findsOneWidget);
      expect(find.text('다녀온 코스는 어땠어요?'), findsOneWidget);
      expect(find.text('좋았어요'), findsOneWidget);
      expect(find.text('안 갔어요'), findsOneWidget);

      await tester.tap(find.text('아쉬웠어요'));
      expect(answered, CourseVerdict.disliked);
      await tester.tap(find.text('좋았어요'));
      expect(answered, CourseVerdict.liked);
      await tester.tap(find.text('연남동에서 보내는 토요일 저녁'));
      expect(opened, 1);
    });

    testWidgets('답한 뒤: 그 자리에서 답한 모습 + 장소별로 + 되돌리기', (tester) async {
      for (final (verdict, title, button) in [
        (CourseVerdict.liked, '좋았던 코스로 모아 둘게요', '장소별로 남기기'),
        (CourseVerdict.disliked, '아쉬웠던 곳은 다음 코스에 넣지 않을게요', '장소별로 고치기'),
      ]) {
        var places = 0;
        var undo = 0;
        await _pumpInList(
          tester,
          VisitAskCard(
            record: _record(),
            verdict: verdict,
            daysAgo: 2,
            onOpen: () {},
            onAnswer: (_) {},
            onPlaces: () => places++,
            onUndo: () => undo++,
          ),
        );
        expect(find.text('그저께 · 12월 5일 (토) · 장소 3곳'), findsOneWidget);
        expect(find.text(title), findsOneWidget);
        expect(find.text('다녀온 코스는 어땠어요?'), findsNothing);
        await tester.tap(find.text(button));
        await tester.tap(find.text('되돌리기'));
        expect((places, undo), (1, 1));
      }
    });

    testWidgets('안 갔어요: 기록하지 않는다고만 + 되돌리기', (tester) async {
      var undo = 0;
      await _pumpInList(
        tester,
        VisitAskCard(
          record: _record(),
          verdict: CourseVerdict.skipped,
          daysAgo: 1,
          onOpen: () {},
          onAnswer: (_) {},
          onPlaces: () {},
          onUndo: () => undo++,
        ),
      );
      expect(find.text('알겠어요. 이 코스는 기록하지 않을게요'), findsOneWidget);
      expect(find.text('장소별로 남기기'), findsNothing);
      await tester.tap(find.text('되돌리기'));
      expect(undo, 1);
    });
  });

  group('장소마다 남기기 창', () {
    testWidgets('아무것도 안 고르면 저장할 수 없고, 고른 곳만 돌려준다. 길찾기 도착도 보인다', (tester) async {
      final record = _record();
      final stops = VisitRules.stopsOf(record);
      Map<String, PlaceVerdict>? result;
      await _pumpOpener(tester, (context) async {
        result = await showVisitPlacesSheet(
          context,
          heading: '어제 · ${record.title}',
          stops: stops,
          visit: VisitRecord(arrivals: {stops.first.key: DateTime(2026, 12, 5, 18, 4)}),
        );
      });
      expect(find.text('장소마다 어땠어요?'), findsOneWidget);
      expect(find.text('어제 · 연남동에서 보내는 토요일 저녁'), findsOneWidget);
      expect(find.text('식사 · 18:00 – 19:20'), findsOneWidget);
      expect(find.text('길찾기로 도착했어요 · 18:04'), findsOneWidget);

      final save = find.widgetWithText(FilledButton, '저장하기');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.tap(find.text('좋았어요').at(0));
      await tester.tap(find.text('아쉬웠어요').at(1));
      // 한 번 더 누르면 고른 것이 풀린다
      await tester.tap(find.text('안 갔어요').at(2));
      await tester.pump();
      await tester.tap(find.text('안 갔어요').at(2));
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(result, {'k101': PlaceVerdict.good, 'k102': PlaceVerdict.bad});
    });

    testWidgets('코스 전체를 좋았다고 했으면 장소마다 좋았어요로 미리 골라 둔다', (tester) async {
      final record = _record();
      Map<String, PlaceVerdict>? result;
      await _pumpOpener(tester, (context) async {
        result = await showVisitPlacesSheet(
          context,
          heading: '어제 · ${record.title}',
          stops: VisitRules.stopsOf(record),
          visit: const VisitRecord(course: CourseVerdict.liked),
        );
      });
      await tester.tap(find.widgetWithText(FilledButton, '저장하기'));
      await tester.pumpAndSettle();
      expect(result?.values.toSet(), {PlaceVerdict.good});
      expect(result?.length, 3);
    });
  });

  group('다시 가기', () {
    testWidgets('예정된 일정이 없을 때 좋았던 코스 카드', (tester) async {
      var reuse = 0;
      var more = 0;
      await _pumpInList(
        tester,
        ReuseSuggestionCard(
          record: _record(visit: const VisitRecord(course: CourseVerdict.liked)),
          onReuse: () => reuse++,
          onMore: () => more++,
        ),
      );
      expect(find.text('예정된 일정이 없어요'), findsOneWidget);
      expect(find.text('12월 5일 · 친구와'), findsOneWidget);
      expect(find.text('골목 국숫집 → 모퉁이 디저트 → 성수 사진 전시관'), findsOneWidget);
      await tester.tap(find.text('이 코스로 다시 가기'));
      await tester.tap(find.text('더 보기'));
      expect((reuse, more), (1, 1));
    });

    testWidgets('언제 다시 갈까요?: 지난번 시작 시간·함께 보낼 시간 그대로, 고른 날짜로 돌려준다', (tester) async {
      final today = ScheduleWhen.today;
      final next = DateTime(today.year, today.month, today.day + 7);
      final current = ScheduleWhen(
        date: next,
        startTime: const TimeOfDay(hour: 18, minute: 0),
        durationHours: 3,
        durationMinutes: 200,
      );
      ScheduleWhen? result;
      await _pumpOpener(tester, (context) async {
        result = await showReuseWhenSheet(context, record: _record(), current: current);
      });
      expect(find.text('언제 다시 갈까요?'), findsOneWidget);
      expect(find.text('같은 코스로 새 일정을 만들어요. 12월 5일 일정은 그대로 남아요.'), findsOneWidget);
      expect(find.text('시작 시간 · 지난번과 같아요'), findsOneWidget);
      expect(find.text('3시간 20분'), findsOneWidget);

      final label = VisitRules.dateLabel(next);
      final confirm = find.text('$label${VisitRules.ro(label)} 다시 확인하기');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(result?.date, next);
      expect(result?.startTime, const TimeOfDay(hour: 18, minute: 0));
      expect(result?.totalMinutes, 200);
    });
  });


  group('같은 코스로 다시 가기 화면', () {
    DateTime nextMonday() {
      final today = ScheduleWhen.today;
      var d = DateTime(today.year, today.month, today.day + 1);
      while (d.weekday != DateTime.monday) {
        d = DateTime(d.year, d.month, d.day + 1);
      }
      return d;
    }

    testWidgets('그날 쉬는 곳·지난번에 아쉬웠던 곳을 알려 주고, 빼기는 되돌릴 수 있다', (tester) async {
      _phone(tester);
      final record = _record(
        visit: const VisitRecord(course: CourseVerdict.disliked, places: {'k102': PlaceVerdict.bad}),
      );
      final when = ScheduleWhen(
        date: nextMonday(),
        startTime: const TimeOfDay(hour: 18, minute: 0),
        durationHours: 3,
        durationMinutes: 200,
      );
      final info = _FakePlaceInfo({
        // 월요일 휴무
        '골목 국숫집': _google('골목 국숫집', [for (final day in [0, 2, 3, 4, 5, 6]) (day, 11 * 60, day, 21 * 60)]),
        '모퉁이 디저트': _google('모퉁이 디저트', [for (var day = 0; day < 7; day++) (day, 10 * 60, day, 22 * 60)]),
        '성수 사진 전시관': null,
      });
      await tester.pumpWidget(MaterialApp(home: CourseReuseScreen(record: record, when: when, placeInfo: info)));
      await tester.pumpAndSettle();

      expect(find.text('3시간 20분'), findsOneWidget);
      expect(find.text('3곳 중 2곳은 다시 골라 보면 좋아요'), findsOneWidget);
      expect(find.text('월요일은 쉬어요'), findsOneWidget);
      expect(find.textContaining('지난번에 아쉬웠어요'), findsOneWidget);
      expect(find.text('그날 영업해요 · 10:00 – 22:00'), findsOneWidget);
      expect(find.text('영업시간을 확인하지 못했어요'), findsOneWidget);
      expect(find.text('비슷한 곳 추천'), findsNWidgets(2));
      expect(find.text('쉬는 곳을 그대로 두면 그날 들어가지 못할 수 있어요'), findsOneWidget);

      await tester.tap(find.text('빼기').first);
      await tester.pumpAndSettle();
      expect(find.text('골목 국숫집'), findsNothing);
      expect(find.text('2곳 중 1곳은 지난번에 아쉬웠던 곳이에요'), findsOneWidget);
      expect(find.text('쉬는 곳을 그대로 두면 그날 들어가지 못할 수 있어요'), findsNothing);

      await tester.tap(find.text('되돌리기'));
      await tester.pumpAndSettle();
      expect(find.text('골목 국숫집'), findsOneWidget);
      expect(find.text('3곳 중 2곳은 다시 골라 보면 좋아요'), findsOneWidget);
    });

    testWidgets('모두 여는 날이면 그대로 저장하면 된다고', (tester) async {
      _phone(tester);
      final everyDay = [for (var day = 0; day < 7; day++) (day, 9 * 60, day, 23 * 60)];
      final info = _FakePlaceInfo({
        for (final name in ['골목 국숫집', '모퉁이 디저트', '성수 사진 전시관']) name: _google(name, everyDay),
      });
      final when = ScheduleWhen(
        date: nextMonday(),
        startTime: const TimeOfDay(hour: 18, minute: 0),
        durationHours: 3,
        durationMinutes: 200,
      );
      await tester.pumpWidget(MaterialApp(home: CourseReuseScreen(record: _record(), when: when, placeInfo: info)));
      await tester.pumpAndSettle();
      expect(find.text('3곳 모두 그날 문을 열어요'), findsOneWidget);
      expect(find.text('비슷한 곳 추천'), findsNothing);
      expect(find.text('이 코스로 일정 저장'), findsOneWidget);
    });
  });

  testWidgets('일정 상세의 장소 아래 후기 배지', (tester) async {
    await _pumpInList(
      tester,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VisitPlaceNote(verdict: PlaceVerdict.good, arrival: DateTime(2026, 12, 5, 18, 4)),
          const VisitPlaceNote(verdict: PlaceVerdict.bad),
          // 2026-12-03 기기 확인: 다녀온 곳에서 [다시 넣기]를 한 곳은 '다음엔 빼요'를 붙이지 않는다
          const VisitPlaceNote(verdict: PlaceVerdict.bad, skipped: false),
          const VisitPlaceNote(verdict: PlaceVerdict.notVisited),
          const VisitPlaceNote(verdict: null),
        ],
      ),
    );
    expect(find.text('좋았어요'), findsOneWidget);
    expect(find.text('길찾기 도착 18:04'), findsOneWidget);
    expect(find.text('아쉬웠어요 · 다음엔 빼요'), findsOneWidget);
    expect(find.text('아쉬웠어요'), findsOneWidget);
    expect(find.text('안 갔어요'), findsOneWidget);
    expect(find.text('후기를 남기지 않았어요'), findsOneWidget);
  });
}
