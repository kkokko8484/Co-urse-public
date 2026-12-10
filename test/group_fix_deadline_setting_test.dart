import 'package:course_app/utils/kst.dart';
import 'package:course_app/widgets/deadline_setting.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-24 버그 점검 M18·M19: 마감 칸 안에 고를 수 있는 범위·옮긴 안내·문제를 보여 준다
void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

  final now = Kst.now();
  final latest = DateTime(now.year, now.month, now.day).add(const Duration(days: 2, hours: 19, minutes: 30));
  String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  testWidgets('켜져 있으면 언제까지 고를 수 있는지 미리 보여 준다', (tester) async {
    await tester.pumpWidget(wrap(DeadlineSetting(
      title: '투표 마감 시간 설정',
      enabled: true,
      value: latest.subtract(const Duration(hours: 1)),
      latest: latest,
      latestLabel: voteCutoffLabel,
      onNote: voteDeadlineOnNote,
      offNote: voteDeadlineOffNote,
      onChanged: (_, __) {},
    )));
    expect(find.textContaining('${hm(latest)}(약속 30분 전)까지 고를 수 있어요'), findsOneWidget);
  });

  testWidgets('옮긴 안내와 문제는 칸 바로 아래에 (문제가 있으면 문제만)', (tester) async {
    Widget setting({String? notice, String? error}) => wrap(DeadlineSetting(
          title: '투표 마감 시간 설정',
          enabled: true,
          value: latest.subtract(const Duration(hours: 1)),
          latest: latest,
          onNote: voteDeadlineOnNote,
          offNote: voteDeadlineOffNote,
          notice: notice,
          error: error,
          onChanged: (_, __) {},
        ));

    await tester.pumpWidget(setting(notice: '응답 마감에 맞춰 투표 마감을 옮겼어요'));
    expect(find.text('응답 마감에 맞춰 투표 마감을 옮겼어요'), findsOneWidget);

    await tester.pumpWidget(setting(notice: '응답 마감에 맞춰 투표 마감을 옮겼어요', error: '투표 마감이 이미 지났어요. 다시 골라 주세요.'));
    expect(find.text('투표 마감이 이미 지났어요. 다시 골라 주세요.'), findsOneWidget);
    expect(find.text('응답 마감에 맞춰 투표 마감을 옮겼어요'), findsNothing);
  });

  testWidgets('꺼져 있으면 범위·안내 없이 꺼졌을 때 설명만', (tester) async {
    await tester.pumpWidget(wrap(DeadlineSetting(
      title: '응답 마감 시간 설정',
      enabled: false,
      value: latest.subtract(const Duration(hours: 1)),
      latest: latest,
      onNote: surveyDeadlineOnNote,
      offNote: surveyDeadlineOffNote,
      error: '응답 마감이 이미 지났어요. 다시 골라 주세요.',
      onChanged: (_, __) {},
    )));
    expect(find.text(surveyDeadlineOffNote), findsOneWidget);
    expect(find.textContaining('고를 수 있어요'), findsNothing);
    expect(find.textContaining('이미 지났어요'), findsNothing);
  });
}
