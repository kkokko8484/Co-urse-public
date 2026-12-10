import 'package:course_app/app_colors.dart';
import 'package:course_app/widgets/collapsible_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-09 일정 탭 달력 A안 (시안 build/mockups/calendar_today_1209.html):
/// - 고른 날: 진한 주황 동그라미 + 흰 숫자. 처음에는 오늘이고, 다른 날을 누르면 그 날로 옮겨 간다.
/// - 오늘(고르지 않았을 때): 주황 테두리 + 주황 숫자. 다른 날을 골라도 오늘이 보인다.
/// - 일정이 있는 날: 동그라미는 칠하지 않고 숫자 아래 작은 주황 점 (고른 날 위에서는 흰 점)
/// - 그 밖의 날: 보통 숫자
void main() {
  final today = DateTime(2026, 11, 26);

  Future<void> pump(WidgetTester tester, {required DateTime selected, required Set<DateTime> scheduled}) async {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CollapsibleCalendar(
          selectedDate: selected,
          today: today,
          scheduledDays: scheduled,
          onSelected: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  /// 11월 [day]일 칸의 동그라미 색·테두리 색·숫자 색 (ARGB)·굵기·숫자 밑 점 색(점이 없으면 null).
  /// 2026년 11월 칸은 11/1~12/5라 6일부터는 한 번씩만 나온다.
  ({int fill, int ring, int text, FontWeight? weight, int? dot}) cell(WidgetTester tester, int day) {
    final number = find.text('$day');
    expect(number, findsOneWidget, reason: '$day일');
    final circle = find.ancestor(of: number, matching: find.byType(AnimatedContainer));
    final decoration = tester.widget<AnimatedContainer>(circle).decoration! as BoxDecoration;
    final style = tester.widget<Text>(number).style!;
    final dots = find.descendant(of: circle, matching: find.byType(Positioned));
    int? dot;
    if (dots.evaluate().isNotEmpty) {
      final box = tester.widget<AnimatedContainer>(find.descendant(of: dots, matching: find.byType(AnimatedContainer)));
      dot = (box.decoration! as BoxDecoration).color!.toARGB32();
    }
    return (
      fill: decoration.color!.toARGB32(),
      ring: (decoration.border! as Border).top.color.toARGB32(),
      text: style.color!.toARGB32(),
      weight: style.fontWeight,
      dot: dot,
    );
  }

  testWidgets('처음에는 오늘이 진한 주황, 일정 있는 날은 숫자 밑 주황 점, 나머지는 숫자만', (tester) async {
    await pump(tester, selected: today, scheduled: {DateTime(2026, 11, 13), DateTime(2026, 11, 28)});

    final todayCell = cell(tester, 26);
    expect(todayCell.fill, AppColors.primary.toARGB32());
    expect(todayCell.text, Colors.white.toARGB32());
    expect(todayCell.dot, isNull);

    for (final day in [13, 28]) {
      final c = cell(tester, day);
      expect(Color(c.fill).a, 0, reason: '$day일: 일정이 있어도 동그라미는 칠하지 않는다 (11/26~12/8에는 연한 주황)');
      expect(c.dot, AppColors.primary.toARGB32(), reason: '$day일: 숫자 밑 주황 점');
      expect(c.text, AppColors.textPrimary.toARGB32(), reason: '$day일 숫자는 검정');
      expect(c.weight, FontWeight.w600);
    }

    // 일정 없는 날은 동그라미·테두리·점이 없다
    final plain = cell(tester, 14);
    expect(Color(plain.fill).a, 0);
    expect(Color(plain.ring).a, 0);
    expect(plain.text, AppColors.textPrimary.toARGB32());
    expect(plain.weight, FontWeight.w500);
    expect(plain.dot, isNull);
  });

  testWidgets('다른 날을 고르면 진한 주황은 그 날로 옮겨 가고, 오늘은 주황 테두리 + 주황 숫자로 남는다', (tester) async {
    await pump(tester, selected: DateTime(2026, 11, 10), scheduled: {DateTime(2026, 11, 13)});
    final picked = cell(tester, 10);
    expect(picked.fill, AppColors.primary.toARGB32());
    expect(Color(picked.ring).a, 0, reason: '고른 날에는 테두리가 없다');

    final todayCell = cell(tester, 26);
    expect(Color(todayCell.fill).a, 0);
    expect(todayCell.ring, AppColors.primary.toARGB32());
    expect(todayCell.text, AppColors.primaryDark.toARGB32());
    expect(todayCell.weight, FontWeight.w700);

    // 오늘이 아닌 날에는 테두리가 없다
    expect(Color(cell(tester, 27).ring).a, 0);

    // 오늘에 일정이 있으면 테두리 + 주황 점
    await pump(tester, selected: DateTime(2026, 11, 10), scheduled: {today});
    final scheduledToday = cell(tester, 26);
    expect(Color(scheduledToday.fill).a, 0);
    expect(scheduledToday.ring, AppColors.primary.toARGB32());
    expect(scheduledToday.dot, AppColors.primary.toARGB32());
  });

  testWidgets('일정 있는 날을 고르면 진한 주황 + 흰 숫자 + 흰 점', (tester) async {
    await pump(tester, selected: DateTime(2026, 11, 13), scheduled: {DateTime(2026, 11, 13)});
    final c = cell(tester, 13);
    expect(c.fill, AppColors.primary.toARGB32());
    expect(c.text, Colors.white.toARGB32());
    expect(c.dot, Colors.white.toARGB32());
  });
}
