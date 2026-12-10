import 'package:course_app/widgets/course_progress_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// 2026-12-10 시안 A안: 의견을 합치는 동안 처음 만들기와 같은 모양의 화면 전체
void main() {
  test('지난 시간으로 합치기 단계를 짐작한다', () {
    expect(GroupOpinionMergingView.stepAt(0), 0);
    expect(GroupOpinionMergingView.stepAt(3), 1);
    expect(GroupOpinionMergingView.stepAt(7), 2);
    expect(GroupOpinionMergingView.stepAt(12), 3);
    expect(GroupOpinionMergingView.stepAt(600), GroupOpinionMergingView.steps.length - 1);
  });

  testWidgets('제목과 다섯 단계를 보여 준다', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: GroupOpinionMergingView())));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('모두의 의견을 합치고 있어요'), findsOneWidget);
    for (final s in GroupOpinionMergingView.steps) {
      expect(find.text(s), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
