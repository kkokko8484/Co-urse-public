import 'package:course_app/widgets/course_progress_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-11: 다 끝나면 진행률이 100%까지 찬 뒤에야 onFull이 불린다 (전에는 100% 전에 다음 화면으로 넘어갔다)
void main() {
  Widget view(int step, VoidCallback onFull) => MaterialApp(
        home: Scaffold(
          body: CourseBuildingView(
            steps: const ['a', 'b', 'c', 'd', 'e'],
            step: step,
            title: '만드는 중',
            subtitle: '',
            doneTitle: '완성',
            onFull: onFull,
          ),
        ),
      );

  testWidgets('끝나면 100%를 그린 뒤에 onFull', (tester) async {
    var full = 0;
    String? percentAtFull;
    void onFull() {
      full++;
      percentAtFull = tester.widget<Text>(find.textContaining('%')).data;
    }

    await tester.pumpWidget(view(2, onFull));
    await tester.pump(const Duration(seconds: 2));
    expect(full, 0);

    await tester.pumpWidget(view(5, onFull));
    await tester.pump(const Duration(milliseconds: 300));
    expect(full, 0, reason: '채우는 중에는 아직 부르지 않는다');
    expect(find.text('100%'), findsNothing);

    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(full, 1);
    expect(percentAtFull, '100%');
    expect(find.text('100%'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(full, 1, reason: '한 번만');
  });
}
