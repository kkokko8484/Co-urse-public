import 'package:course_app/data/dummy_data.dart';
import 'package:course_app/widgets/option_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<Set<String>> pump(WidgetTester tester, Set<String> selected) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: FoodChoiceGrid(
            options: OptionSets.foodTypes,
            selected: selected,
            onChanged: () {},
          ),
        ),
      ),
    ));
    return selected;
  }

  testWidgets('기타를 누르면 입력칸이 열리고, 적은 음식이 목록에 들어간다', (tester) async {
    final selected = await pump(tester, {'아시아'});
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text('기타'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), '마라탕, 곱창');
    await tester.pump();
    expect(selected, {'아시아', '마라탕', '곱창'});
  });

  testWidgets('기타를 다시 누르면 입력칸이 닫히고 적은 음식은 빠진다', (tester) async {
    final selected = await pump(tester, {'한식', '마라탕'});
    // 예전에 적어 둔 음식이 있으면 처음부터 열려 있다.
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text('기타'));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(selected, {'한식'});
  });

  test('디저트는 음식 선택지에서 빠졌다', () {
    expect(OptionSets.foodTypes, isNot(contains('디저트')));
    expect(OptionSets.foodTypes, contains('아시아'));
  });
}
