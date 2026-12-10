import 'package:course_app/data/dummy_data.dart';
import 'package:course_app/widgets/food_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 설문 '먹고 싶은 음식' (2026-12-08 사용자 요청 A안: 누른 순서 = 순위, 고른 음식 아래 세부 종류)
void main() {
  /// 화면처럼 값을 들고 있다가 바뀌면 다시 그린다. 지금 값은 [values]로 본다.
  Future<List<String> Function()> pump(WidgetTester tester, List<String> start) async {
    var values = start;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => FoodPicker(
              selected: values,
              onChanged: (v) => setState(() => values = v),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return () => values;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).first);
    await tester.pumpAndSettle();
  }

  testWidgets('누른 순서가 1·2·3순위, 다시 누르면 빠지고 뒤 순위가 당겨진다', (tester) async {
    final values = await pump(tester, []);
    expect(find.text('먼저 누른 음식이 1순위예요 (3개까지)'), findsOneWidget);

    await tap(tester, '일식');
    await tap(tester, '한식');
    await tap(tester, '분식');
    expect(values(), ['일식', '한식', '분식']);
    expect(find.text('1'), findsWidgets);
    expect(find.bySemanticsLabel('1순위 일식'), findsOneWidget);
    expect(find.bySemanticsLabel('3순위 분식'), findsOneWidget);

    // 4번째는 안 들어가고 알린다
    await tap(tester, '중식');
    expect(values(), ['일식', '한식', '분식']);
    expect(find.text('음식은 3순위까지 고를 수 있어요\n고른 칩을 다시 누르면 빠져요'), findsOneWidget);

    // 1순위를 빼면 한식이 1순위
    await tester.tap(find.byKey(const ValueKey('food-chip-일식')));
    await tester.pumpAndSettle();
    expect(values(), ['한식', '분식']);
    expect(find.bySemanticsLabel('1순위 한식'), findsOneWidget);
  });

  testWidgets('고른 갈래 아래 세부 종류: 알아서가 기본, 고르면 그 종류만, 다른 갈래를 고르면 한 줄로 접힌다', (tester) async {
    final values = await pump(tester, []);
    await tap(tester, '한식');
    expect(find.text('한식 중에 특히?'), findsOneWidget);
    expect(find.text('국물요리'), findsOneWidget);

    await tap(tester, '국물요리');
    await tap(tester, '면요리');
    expect(values(), ['국물요리', '면요리']);

    // 다른 갈래를 고르면 한식 칸은 접힌다
    await tap(tester, '일식');
    expect(find.text('한식 중에 특히?'), findsNothing);
    expect(find.text('일식 중에 특히?'), findsOneWidget);
    expect(find.text('국물요리, 면요리'), findsOneWidget);
    expect(values(), ['국물요리', '면요리', '일식']);

    // 접힌 줄을 누르면 다시 펼치고, '알아서'를 누르면 고른 세부를 비운다
    await tester.tap(find.byKey(const ValueKey('food-summary-한식')));
    await tester.pumpAndSettle();
    await tap(tester, '알아서');
    expect(values(), ['한식', '일식']);
  });

  testWidgets('칩에 없는 음식은 직접 적고, 순위 칩 뒤에 들어간다', (tester) async {
    final values = await pump(tester, ['마라탕']);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('칩에 없는 음식은 직접 적어 주세요'), findsOneWidget);
    expect(find.text('마라탕'), findsOneWidget);

    await tap(tester, '양식');
    expect(values(), ['양식', '마라탕']);

    await tester.enterText(find.byType(TextField), '곱창, 낙곱새');
    await tester.pump();
    expect(values(), ['양식', '곱창', '낙곱새']);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(values(), ['양식']);
  });

  testWidgets('예전 답: 디저트·퓨전은 옮기고, 4개 넘게 고른 갈래는 3순위까지만 남긴다', (tester) async {
    final values = await pump(tester, ['디저트', '퓨전', '한식', '양식', '일식', '곱창']);
    expect(values(), ['아시아', '한식', '양식', '곱창']);
    expect(find.bySemanticsLabel('1순위 아시아'), findsOneWidget);
  });

  test('갈래 칩은 예전 음식 칩 그대로 (디저트는 빠졌다)', () {
    expect(OptionSets.foodTypes, isNot(contains('디저트')));
    expect(OptionSets.foodTypes, contains('아시아'));
  });
}
