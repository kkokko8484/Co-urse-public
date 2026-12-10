import 'package:course_app/models/models.dart';
import 'package:course_app/screens/date_time_screen.dart';
import 'package:course_app/widgets/wheel_time_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-26: 시간 고르기를 안드로이드 기본 시계 다이얼에서 시·분 바퀴 아래 창으로 바꿨다.
void main() {
  /// 바퀴 창 안에서만 찾는다 (뒤 화면의 달력 날짜·버튼과 겹치지 않게)
  Finder inSheet(Finder finder) => find.descendant(of: find.byType(WheelTimePickerSheet), matching: finder);

  /// 버튼을 눌러 바퀴 창을 띄운다. 닫히면 [onClosed]로 고른 값(취소면 null)을 넘긴다.
  Future<void> open(
    WidgetTester tester,
    TimeOfDay initial,
    void Function(TimeOfDay?) onClosed, {
    DateTime? date,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => onClosed(
                await showWheelTimePicker(context: context, initialTime: initial, title: '시작 시간', date: date),
              ),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
  }

  /// 바퀴를 [rows]줄 굴린다 (+면 위로 밀어 다음 값, -면 아래로 당겨 이전 값). 한 줄은 56 (바퀴의 줄 높이)
  Future<void> roll(WidgetTester tester, String from, int rows) async {
    await tester.drag(inSheet(find.text(from)), Offset(0, -56.0 * rows));
    await tester.pumpAndSettle();
  }

  group('읽기 쉬운 말·분 바퀴 값', () {
    test('오전·오후를 붙인다 (자정은 오전 12시, 정오는 오후 12시)', () {
      expect(readableTime(const TimeOfDay(hour: 0, minute: 0)), '오전 12시');
      expect(readableTime(const TimeOfDay(hour: 9, minute: 5)), '오전 9시 5분');
      expect(readableTime(const TimeOfDay(hour: 12, minute: 0)), '오후 12시');
      expect(readableTime(const TimeOfDay(hour: 18, minute: 30)), '오후 6시 30분');
    });

    test('분은 5분 단위이고, 단위에 없는 지금 값은 끼워 넣는다', () {
      expect(wheelMinutes(30, 5), [0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55]);
      expect(wheelMinutes(37, 5), [0, 5, 10, 15, 20, 25, 30, 35, 37, 40, 45, 50, 55]);
      expect(wheelMinutes(7, 1).length, 60);
    });
  });

  group('바퀴 창', () {
    testWidgets('처음 값과 제목·날짜·읽기 쉬운 말을 보여 주고, 안 굴리고 [확인]하면 그대로다', (tester) async {
      TimeOfDay? result;
      await open(tester, const TimeOfDay(hour: 18, minute: 0), (t) => result = t, date: DateTime(2026, 11, 27));

      expect(inSheet(find.text('시작 시간')), findsOneWidget);
      expect(inSheet(find.text('11월 27일 (금)')), findsOneWidget);
      expect(inSheet(find.text('오후 6시')), findsOneWidget);
      expect(inSheet(find.text('18')), findsOneWidget);
      expect(inSheet(find.text('00')), findsOneWidget);

      await tester.tap(inSheet(find.text('확인')));
      await tester.pumpAndSettle();
      expect(result, const TimeOfDay(hour: 18, minute: 0));
      expect(find.byType(WheelTimePickerSheet), findsNothing);
    });

    testWidgets('시·분 바퀴를 굴리면 그 값으로 정한다', (tester) async {
      TimeOfDay? result;
      await open(tester, const TimeOfDay(hour: 18, minute: 0), (t) => result = t);

      await roll(tester, '18', 1); // 19시
      await roll(tester, '00', 6); // 30분
      expect(inSheet(find.text('오후 7시 30분')), findsOneWidget);

      await tester.tap(inSheet(find.text('확인')));
      await tester.pumpAndSettle();
      expect(result, const TimeOfDay(hour: 19, minute: 30));
    });

    testWidgets('바퀴는 끝없이 돈다: 23시 다음은 00시, 55분 다음은 00분', (tester) async {
      TimeOfDay? result;
      await open(tester, const TimeOfDay(hour: 23, minute: 55), (t) => result = t);

      await roll(tester, '23', 1);
      await roll(tester, '55', 1);
      expect(inSheet(find.text('오전 12시')), findsOneWidget);

      await tester.tap(inSheet(find.text('확인')));
      await tester.pumpAndSettle();
      expect(result, const TimeOfDay(hour: 0, minute: 0));
    });

    testWidgets('5분 단위가 아닌 지금 값(14:37)은 안 굴리면 그대로 남는다', (tester) async {
      TimeOfDay? result;
      await open(tester, const TimeOfDay(hour: 14, minute: 37), (t) => result = t);

      expect(inSheet(find.text('37')), findsOneWidget);
      await tester.tap(inSheet(find.text('확인')));
      await tester.pumpAndSettle();
      expect(result, const TimeOfDay(hour: 14, minute: 37));
    });

    testWidgets('[취소]하면 null', (tester) async {
      TimeOfDay? result = const TimeOfDay(hour: 1, minute: 1);
      var closed = false;
      await open(tester, const TimeOfDay(hour: 18, minute: 0), (t) {
        result = t;
        closed = true;
      });

      await roll(tester, '18', 2);
      await tester.tap(inSheet(find.text('취소')));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNull);
    });
  });

  group('언제 만나요? 화면의 [직접 선택]', () {
    Future<void> pumpScreen(WidgetTester tester, DateTime now) async {
      tester.view.physicalSize = const Size(360 * 3, 780 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: DateTimeScreen(data: CourseFlowData(mode: FlowMode.solo), stepTotal: 6, clock: () => now),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('바퀴 창으로 고른 시각이 칸과 요약에 들어간다', (tester) async {
      await pumpScreen(tester, DateTime(2026, 11, 26, 10, 0)); // 목요일 오전 10시

      await tester.tap(find.text('직접 선택').first); // 시작 시간 칸 (아래 '함께 보낼 시간'에도 있다)
      await tester.pumpAndSettle();
      expect(inSheet(find.text('시작 시간')), findsOneWidget);
      expect(inSheet(find.text('11월 26일 (목)')), findsOneWidget);

      await roll(tester, '18', 1); // 19시
      await roll(tester, '00', 6); // 30분
      await tester.tap(inSheet(find.text('확인')));
      await tester.pumpAndSettle();

      expect(find.text('19:30'), findsOneWidget); // [직접 선택] 칸이 고른 시각으로 바뀐다
      expect(find.textContaining('11월 26일 (목) 19:30 ~'), findsOneWidget);
    });

    testWidgets('오늘 이미 지난 시각을 고르면 바꾸지 않고 알려 준다', (tester) async {
      await pumpScreen(tester, DateTime(2026, 11, 26, 15, 10)); // 가장 이른 시작은 15:30

      await tester.tap(find.text('직접 선택').first); // 시작 시간 칸 (아래 '함께 보낼 시간'에도 있다)
      await tester.pumpAndSettle();
      await roll(tester, '18', -4); // 14시
      await tester.tap(inSheet(find.text('확인')));
      await tester.pumpAndSettle();

      expect(find.text('이미 지난 시간이에요. 지금 이후로 골라 주세요.'), findsOneWidget);
      expect(find.textContaining('11월 26일 (목) 18:00 ~'), findsOneWidget);
    });
  });
}
