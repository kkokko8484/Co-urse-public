import 'package:course_app/widgets/course_mode_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-03: 장소 화면의 [이 장소로 코스 짜기]를 누르면 뜨는 아래 창 (시안 1번: 아래 창 + 설명 줄)
void main() {
  /// 버튼 하나로 아래 창을 띄우는 화면. 창이 닫히면 고른 것이 [picked]에 들어간다 (그냥 닫으면 null).
  Future<ValueNotifier<Object?>> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final picked = ValueNotifier<Object?>('아직');
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                picked.value = await showCourseModeSheet(context, placeName: '스타벅스 한국프레스센터점');
              },
              child: const Text(startCourseHereLabel),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text(startCourseHereLabel));
    await tester.pumpAndSettle();
    return picked;
  }

  testWidgets('홈 메인 카드와 같은 이름의 두 길을 설명과 함께 보여 준다', (tester) async {
    await open(tester);

    // 창 제목은 방금 누른 버튼 이름과 같다 (버튼 + 창 제목)
    expect(find.text(startCourseHereLabel), findsNWidgets(2));
    expect(find.text('스타벅스 한국프레스센터점'), findsOneWidget);
    expect(find.text(soloModeTitle), findsOneWidget);
    expect(find.text('이 장소를 첫 장소로 AI가 코스를 짜요'), findsOneWidget);
    expect(find.text(groupModeTitle), findsOneWidget);
    expect(find.text('이 장소를 포함한 코스를 친구들과 함께 정해요'), findsOneWidget);
  });

  testWidgets('고르면 그 방법을 돌려주고, 그냥 닫으면 아무것도 시작하지 않는다', (tester) async {
    var picked = await open(tester);
    await tester.tap(find.text(soloModeTitle));
    await tester.pumpAndSettle();
    expect(picked.value, CourseMode.solo);
    expect(find.text(soloModeTitle), findsNothing);

    picked = await open(tester);
    await tester.tap(find.text(groupModeTitle));
    await tester.pumpAndSettle();
    expect(picked.value, CourseMode.group);

    picked = await open(tester);
    await tester.tapAt(const Offset(180, 40)); // 위쪽 어두운 곳
    await tester.pumpAndSettle();
    expect(find.text(soloModeTitle), findsNothing);
    expect(picked.value, isNull);
  });
}
