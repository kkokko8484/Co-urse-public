import 'package:course_app/models/models.dart';
import 'package:course_app/screens/date_time_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 첫 단계 '언제 만나요?'의 코스 구성 (2026-11-24 피드백 반영)
/// 식사·카페·활동·술집 중 최대 3곳. 카페 종류는 2026-12-08부터 취향 화면에서 고른다 (cafe_kind_taste_test.dart)
/// 장소 사이 걷는 시간은 2026-12-05부터 다음 단계(만나는 곳)에서 이동 방법과 함께 고른다 (meeting_place_screen_test.dart)
void main() {
  Future<CourseFlowData> pump(WidgetTester tester, FlowMode mode) async {
    // 작은 휴대폰 화면 (넘치면 테스트가 실패한다)
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final data = CourseFlowData(mode: mode);
    await tester.pumpWidget(MaterialApp(home: DateTimeScreen(data: data, stepTotal: 6)));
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

  testWidgets('술집 칸이 있고, 최대 3곳까지만 고를 수 있다', (tester) async {
    await pump(tester, FlowMode.solo);
    expect(find.text('술집'), findsOneWidget);
    // 안 고르면 어떻게 짜는지는 코스 구성 칸 바로 아래에, 아래 요약 상자에는 짧게
    expect(find.text('누른 순서대로 짜요 · 최대 3곳'), findsOneWidget);
    expect(find.text('안 고르면 AI가 식사·카페·활동으로 3곳을 정해요'), findsOneWidget);
    expect(find.text('코스는 AI가 정해요'), findsOneWidget);

    await tapText(tester, '식사');
    await tapText(tester, '활동');
    await tapText(tester, '술집');
    expect(find.text('식사 → 활동 → 술집'), findsOneWidget);

    // 4번째는 안 들어가고 안내가 뜬다
    await tapText(tester, '카페');
    expect(find.text('코스는 최대 3곳까지예요. 하나를 빼고 골라 주세요.'), findsOneWidget);
    expect(find.text('카페 종류'), findsNothing);
  });

  testWidgets('카페를 골라도 카페 종류는 여기서 묻지 않고, 걷는 시간도 여기서 고르지 않는다', (tester) async {
    await pump(tester, FlowMode.solo);
    await tapText(tester, '식사');
    await tapText(tester, '카페');
    // 2026-12-08 피드백 "카페만 종류를 따로 묻는 게 어색하다": 취향 화면 자리 조건의 카페 줄 옆으로 옮겼다
    expect(find.text('카페 종류'), findsNothing);
    expect(find.text('동네 카페'), findsNothing);
    expect(find.text('프랜차이즈'), findsNothing);
    // 아래 요약 줄은 칸 이름 그대로
    expect(find.text('식사 → 카페'), findsOneWidget);
    expect(find.text('장소 사이 걷는 시간'), findsNothing);
    expect(find.text('15분 이내'), findsNothing);
  });

  testWidgets('모임도 걷는 시간을 여기서 고르지 않는다 (만나는 곳에서)', (tester) async {
    await pump(tester, FlowMode.friends);
    expect(find.text('장소 사이 걷는 시간'), findsNothing);
    expect(find.text('술집'), findsOneWidget);
    expect(find.text('안 고르면 식사 → 카페 → 활동으로 짜요'), findsOneWidget);
    expect(find.text('식사 → 카페 → 활동'), findsOneWidget);
  });
}
