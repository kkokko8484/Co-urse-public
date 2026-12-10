import 'package:course_app/widgets/activity_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-03 활동 세분화 A안: 설문 '하고 싶은 활동' 두 단계 칩 (화면 시안 Main.dc.html과 같은 동작)
void main() {
  late List<String> values;

  Future<void> pump(WidgetTester tester, {List<String> selected = const [], int? band, String? timeLabel}) async {
    values = List.of(selected);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => ActivityPicker(
              selected: values,
              band: band,
              timeLabel: timeLabel,
              onChanged: (v) => setState(() => values = v),
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final finder = find.text(text).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
  }

  testWidgets('대분류를 누르면 아래에 펼쳐지고 알아서가 기본, 하위를 고르면 알아서가 꺼진다', (tester) async {
    await pump(tester);
    expect(find.text('큰 갈래를 고르면 그 안에서 더 자세히 고를 수 있어요'), findsOneWidget);
    for (final name in ['놀이', '운동', '만들기', '전시', '영화', '구경·쇼핑', '산책·명소', '책·음악', '동물', '이색 체험', '쉼']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }

    await tap(tester, '운동');
    expect(find.text('운동 중에 특히?'), findsOneWidget);
    expect(find.text('볼링·당구처럼 몸을 쓰는 것'), findsOneWidget);
    expect(values, ['운동']);
    // 칸에 있는 표시만 설명한다
    expect(find.textContaining('해 본 사람: 칠 줄 아는 사람끼리'), findsOneWidget);
    expect(find.textContaining('잠깐: 10~30분이면 끝나요'), findsNothing);

    await tap(tester, '클라이밍');
    await tap(tester, '볼링');
    expect(values, ['클라이밍', '볼링']);

    // 알아서를 누르면 고른 하위를 비운다
    await tap(tester, '알아서');
    expect(values, ['운동']);
  });

  testWidgets('다른 대분류를 고르면 앞의 칸은 한 줄로 접히고, 그 줄을 누르면 다시 펼친다', (tester) async {
    await pump(tester);
    await tap(tester, '운동');
    await tap(tester, '클라이밍');
    await tap(tester, '볼링');
    await tap(tester, '전시');

    expect(find.text('전시 중에 특히?'), findsOneWidget);
    expect(find.text('운동 중에 특히?'), findsNothing);
    expect(find.byKey(const ValueKey('activity-summary-운동')), findsOneWidget);
    expect(find.text('클라이밍, 볼링'), findsOneWidget);
    expect(values, ['클라이밍', '볼링', '전시']);

    await tester.tap(find.byKey(const ValueKey('activity-summary-운동')));
    await tester.pump();
    expect(find.text('운동 중에 특히?'), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-summary-전시')), findsOneWidget);
    expect(find.text('알아서 골라요'), findsOneWidget);

    // 고른 대분류 칩을 다시 누르면 빠진다 (펼쳐 있던 칸이면 닫힌다)
    await tap(tester, '운동');
    expect(values, ['전시']);
    expect(find.text('운동 중에 특히?'), findsNothing);
    expect(find.text('전시 중에 특히?'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('activity-summary-전시')));
    await tester.pump();
    await tap(tester, '접기');
    expect(find.text('전시 중에 특히?'), findsNothing);
    expect(values, ['전시']);
  });

  testWidgets('그 시간에 대부분 닫는 하위는 흐리게, 누르면 알리고 고르지 않는다', (tester) async {
    await pump(tester, band: 2, timeLabel: '밤 9시');
    await tap(tester, '만들기');
    expect(find.text('흐린 칩은 밤 9시엔 대부분 닫혀 있어요'), findsOneWidget);

    await tap(tester, '도자기');
    await tester.pump();
    expect(find.text('도자기 — 밤 9시엔 대부분 닫혀 있어요'), findsOneWidget);
    expect(values, ['만들기']);

    // 밤에도 여는 그림(드로잉카페)은 고를 수 있다
    await tap(tester, '그림');
    expect(values, ['그림']);
  });

  testWidgets('예전 칩은 옮겨서 접힌 줄로 보여 주고, 영화는 펼칠 칸 없이 안내만', (tester) async {
    await pump(tester, selected: ['야경', '게임·오락', '공연·영화']);
    expect(find.byKey(const ValueKey('activity-summary-산책·명소')), findsOneWidget);
    expect(find.text('전망대·야경'), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-summary-놀이')), findsOneWidget);
    expect(find.text('영화는 2시간 넘게 만날 때 넣어요'), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-summary-영화')), findsNothing);

    await tap(tester, '쉼');
    expect(values, ['전망대·야경', '놀이', '영화', '쉼']);
  });

  test('활동 시각 말', () {
    DateTime at(int h, [int m = 0]) => DateTime(2026, 12, 5, h, m);
    expect(ActivityPicker.timeLabelOf(at(14)), '낮 2시');
    expect(ActivityPicker.timeLabelOf(at(12)), '낮 12시');
    expect(ActivityPicker.timeLabelOf(at(19, 30)), '저녁 7시 반');
    expect(ActivityPicker.timeLabelOf(at(21)), '밤 9시');
    expect(ActivityPicker.timeLabelOf(at(10, 15)), '오전 10시 15분');
    expect(ActivityPicker.timeLabelOf(at(1)), '새벽 1시');
  });
}
