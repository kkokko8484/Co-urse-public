import 'package:course_app/models/models.dart';
import 'package:course_app/screens/date_time_screen.dart';
import 'package:course_app/screens/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-24 버그 점검: 첫 단계 '언제 만나요?'
/// - M9: 23:31~23:59에 시작 시각이 24:00이 되던 것 → 내일 00:00
/// - M10: 화면을 켜 둔 채 자정이 지나면 어제 날짜가 그대로 넘어가던 것 → 막고 안내
/// - L3: 탐색 가게로 시작하면 고른 칸이 말없이 빠지던 것 → 그 가게의 칸을 1번에 고정
/// - M31: 단계 화면의 닫기(X)로 흐름을 한 번에 닫고 홈 탭으로
void main() {
  Future<CourseFlowData> pump(
    WidgetTester tester,
    CourseFlowData data, {
    required DateTime Function() clock,
  }) async {
    // 작은 휴대폰 화면 (넘치면 테스트가 실패한다)
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    // 한 테스트에서 두 번 띄울 때 새 화면으로 바뀌게 (같은 MaterialApp이면 첫 화면이 남는다)
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: DateTimeScreen(data: data, stepTotal: 6, clock: clock)));
    await tester.pumpAndSettle();
    return data;
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  StartPlace start(String categoryName) => StartPlace(
        id: '1',
        name: '진미식당',
        categoryName: categoryName,
        categoryGroupCode: '',
        addressName: '서울 성동구 성수동2가 1',
        roadAddressName: '',
        phone: '',
        placeUrl: '',
        x: 127.05,
        y: 37.54,
      );

  group('M9·M10 지난 시간', () {
    testWidgets('23:31이 넘으면 시작 시각을 24:00이 아니라 내일 00:00으로 옮긴다 (M9)', (tester) async {
      var now = DateTime(2026, 11, 24, 23, 25); // 화요일
      final data = await pump(tester, CourseFlowData(mode: FlowMode.solo), clock: () => now);
      // 지금 이후 가장 이른 시각
      expect(find.textContaining('11월 24일 (화) 23:30 ~'), findsOneWidget);

      // 화면을 켜 둔 사이 23:31이 됐다
      now = DateTime(2026, 11, 24, 23, 31);
      await tapText(tester, '다음');
      expect(find.text('시간이 지나서 날짜와 시작 시간을 바꿨어요. 확인하고 다시 눌러 주세요.'), findsOneWidget);
      expect(find.textContaining('11월 25일 (수) 00:00 ~'), findsOneWidget);
      expect(data.date, isNull); // 아직 넘어가지 않았다

      await tapText(tester, '다음');
      expect(data.date, DateTime(2026, 11, 25));
      expect(data.startTime, const TimeOfDay(hour: 0, minute: 0));
    });

    testWidgets('화면을 켜 둔 채 자정이 지나면 어제 날짜로 넘어가지 않고 막는다 (M10)', (tester) async {
      var now = DateTime(2026, 11, 24, 23, 0);
      final data = await pump(
        tester,
        CourseFlowData(mode: FlowMode.solo)..startTime = const TimeOfDay(hour: 23, minute: 30),
        clock: () => now,
      );
      expect(find.textContaining('11월 24일 (화) 23:30 ~'), findsOneWidget);

      now = DateTime(2026, 11, 25, 0, 10);
      await tapText(tester, '다음');
      expect(find.text('고른 날짜가 지나서 11월 25일로 바꿨어요. 확인하고 다시 눌러 주세요.'), findsOneWidget);
      expect(find.textContaining('11월 25일 (수) 23:30 ~'), findsOneWidget);
      expect(data.date, isNull);
    });

    testWidgets('낮에는 전처럼 지난 시각만 지금 이후로 옮긴다', (tester) async {
      var now = DateTime(2026, 11, 24, 17, 50);
      final data = await pump(tester, CourseFlowData(mode: FlowMode.solo), clock: () => now);
      expect(find.textContaining('11월 24일 (화) 18:00 ~'), findsOneWidget);

      now = DateTime(2026, 11, 24, 18, 5);
      await tapText(tester, '다음');
      expect(find.text('시간이 지나서 시작 시간을 지금 이후로 바꿨어요.'), findsOneWidget);
      expect(find.textContaining('11월 24일 (화) 18:30 ~'), findsOneWidget);
      expect(data.date, isNull);
    });
  });

  group('L3 탐색 가게로 시작', () {
    DateTime noon() => DateTime(2026, 11, 24, 12);

    testWidgets('가게의 칸이 1번으로 고정되고, 더 고른 칸은 빠지지 않는다', (tester) async {
      final data = await pump(
        tester,
        CourseFlowData(mode: FlowMode.solo)..startPlace = start('음식점 > 한식 > 육류,고기'),
        clock: noon,
      );
      expect(find.text('1번 식사는 고른 곳이에요 · 진미식당'), findsOneWidget);
      expect(find.text('더 안 고르면 나머지 2곳은 AI가 정해요'), findsOneWidget);
      expect(find.text('식사 → 나머지는 AI가 정해요'), findsOneWidget);

      // 고정 칸은 뺄 수 없다
      await tapText(tester, '식사');
      expect(find.text('고른 곳에서 시작해서 이 칸은 뺄 수 없어요.'), findsOneWidget);

      await tapText(tester, '카페');
      await tapText(tester, '활동');
      expect(find.text('식사 → 카페 → 활동'), findsOneWidget);
      // 더 고른 칸은 고른 가게 근처에서 찾는다고 알린다 (2026-12-09 시안 '② 약속 정보')
      expect(find.text('카페·활동은 이 가게 근처에서 AI가 골라요'), findsOneWidget);
      // 가게의 칸까지 3곳이라 더는 안 들어간다 (전에는 고른 칸 하나가 말없이 빠졌다)
      await tapText(tester, '술집');
      expect(find.text('코스는 최대 3곳까지예요. 하나를 빼고 골라 주세요.'), findsOneWidget);

      await tapText(tester, '다음');
      expect(data.courseSlots, ['식사', '카페', '활동']);
    });

    testWidgets('더 고르지 않으면 코스 구성은 비워 두고(AI가 나머지), 카페 가게면 카페 종류는 묻지 않는다',
        (tester) async {
      final data = await pump(
        tester,
        CourseFlowData(mode: FlowMode.solo)..startPlace = start('음식점 > 카페 > 커피전문점'),
        clock: noon,
      );
      expect(find.text('카페 → 나머지는 AI가 정해요'), findsOneWidget);
      expect(find.text('카페 종류'), findsNothing);

      await tapText(tester, '다음');
      expect(data.courseSlots, isEmpty);
      expect(data.cafeKind, isNull);
    });

    testWidgets('칸은 엔진과 같은 순서로 정한다: 술집 업종은 술집, 행사·업종 모름은 활동', (tester) async {
      await pump(tester, CourseFlowData(mode: FlowMode.solo)..startPlace = start('음식점 > 술집 > 와인바'), clock: noon);
      expect(find.text('술집 → 나머지는 AI가 정해요'), findsOneWidget);

      await pump(tester, CourseFlowData(mode: FlowMode.solo)..startPlace = start('문화,예술 > 축제'), clock: noon);
      expect(find.text('활동 → 나머지는 AI가 정해요'), findsOneWidget);
    });

    testWidgets('업종 정보가 없으면 활동 칸으로 본다', (tester) async {
      await pump(tester, CourseFlowData(mode: FlowMode.solo)..startPlace = start(''), clock: noon);
      expect(find.text('활동 → 나머지는 AI가 정해요'), findsOneWidget);
    });
  });

  testWidgets('M31: 단계 화면의 닫기를 누르면 흐름을 한 번에 닫고 홈 탭으로 간다', (tester) async {
    addTearDown(() => HomeScreen.tabRequest.value = null);
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => DateTimeScreen(
                  data: CourseFlowData(mode: FlowMode.solo),
                  stepTotal: 6,
                  clock: () => DateTime(2026, 11, 24, 10),
                ),
              )),
              child: const Text('코스 만들기'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('코스 만들기'));
    await tester.pumpAndSettle();
    await tapText(tester, '다음');
    expect(find.text('2 / 6'), findsOneWidget);

    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(find.text('코스 만들기'), findsOneWidget);
    expect(find.byType(DateTimeScreen), findsNothing);
    expect(HomeScreen.tabRequest.value, 0);
  });
}
