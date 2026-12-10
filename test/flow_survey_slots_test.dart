import 'package:course_app/models/models.dart';
import 'package:course_app/screens/preference_screen.dart';
import 'package:course_app/widgets/primary_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-11-24 버그 점검 H5: '새로 고를래요' 설문은 첫 단계에서 고른 코스 구성에 맞는 질문만 묻는다.
/// 음식은 식사·술집 칸, 활동은 활동 칸이 있을 때만. 우선순위·예산은 늘. 못 먹는 음식은 먹는 칸이 있을 때만.
/// 2026-12-03 설문 바꾸기 3단계: 분위기(늘, 필수) 대신 칸별 자리 조건 (코스에 있는 식사·카페·술집 칸만, 안 골라도 된다).
void main() {
  Future<CourseFlowData> pump(
    WidgetTester tester,
    List<String> slots, {
    bool editingProfile = false,
    void Function(CourseFlowData data)? setup,
  }) async {
    // 작은 휴대폰 화면 (넘치면 테스트가 실패한다)
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final data = CourseFlowData(mode: FlowMode.solo)..courseSlots.addAll(slots);
    setup?.call(data);
    // 한 테스트에서 두 번 띄울 때 새 화면으로 바뀌게 (같은 MaterialApp이면 첫 화면이 남는다)
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: PreferenceScreen(data: data, stepIndex: 5, stepTotal: 6, editingProfile: editingProfile),
    ));
    await tester.pumpAndSettle();
    return data;
  }

  bool canProceed(WidgetTester tester) =>
      tester.widget<PrimaryButton>(find.byType(PrimaryButton)).onPressed != null;

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// 늘 묻는 질문 (우선순위·예산). 자리 조건은 안 골라도 된다
  Future<void> answerCommon(WidgetTester tester) async {
    await tapText(tester, '맛집');
    await tapText(tester, '1~2만원');
  }

  testWidgets('카페만 고르면 음식·활동은 묻지 않고, 우선순위·예산만 답하면 넘어간다 (자리 조건은 카페 칸만)', (tester) async {
    await pump(tester, ['카페']);
    expect(find.text('음식 취향'), findsNothing);
    expect(find.text('하고 싶은 활동'), findsNothing);
    expect(find.text('자리 조건'), findsOneWidget);
    expect(find.text('카공'), findsOneWidget);
    expect(find.text('단체석'), findsNothing, reason: '식사·술집 칸이 없으면 그 칸 조건은 묻지 않는다');
    expect(find.text('우선순위'), findsOneWidget);
    expect(find.text('예산 범위'), findsOneWidget);
    expect(canProceed(tester), isFalse);

    await answerCommon(tester);
    expect(canProceed(tester), isTrue);
  });

  testWidgets('식사를 고르면 음식은 묻고(꼭 골라야 함), 활동 칸이 없으면 활동은 묻지 않는다', (tester) async {
    await pump(tester, ['식사']);
    expect(find.text('음식 취향'), findsOneWidget);
    expect(find.text('하고 싶은 활동'), findsNothing);

    await answerCommon(tester);
    expect(canProceed(tester), isFalse);
    await tapText(tester, '한식');
    expect(canProceed(tester), isTrue);
  });

  testWidgets('술집을 고르면 음식을 묻고, 활동을 고르면 활동을 묻는다', (tester) async {
    await pump(tester, ['카페', '술집']);
    expect(find.text('음식 취향'), findsOneWidget);
    expect(find.text('하고 싶은 활동'), findsNothing);

    await pump(tester, ['활동']);
    expect(find.text('음식 취향'), findsNothing);
    expect(find.text('하고 싶은 활동'), findsOneWidget);
  });

  testWidgets('코스 구성을 안 골랐거나(AI가 정함) 내 취향 편집이면 전부 묻는다', (tester) async {
    await pump(tester, const []);
    expect(find.text('음식 취향'), findsOneWidget);
    expect(find.text('하고 싶은 활동'), findsOneWidget);

    await pump(tester, ['카페'], editingProfile: true);
    expect(find.text('음식 취향'), findsOneWidget);
    expect(find.text('하고 싶은 활동'), findsOneWidget);
  });

  testWidgets('묻지 않은 질문의 예전 답은 넘어갈 때 비우고, 활동만이면 못 먹는 음식도 묻지 않는다', (tester) async {
    // 뒤로 가서 코스 구성을 '활동'으로 바꾼 경우: 예전에 고른 음식이 남아 있다
    final data = await pump(tester, ['활동'], setup: (d) {
      d.foodTypes.add('한식');
      d.activities.add('야경');
      d.dietaryRestrictions.add('갑각류');
    });
    expect(find.text('못 먹는 음식 · 알레르기'), findsNothing);
    await answerCommon(tester);
    await tapText(tester, '다음');

    expect(find.text('피하고 싶은 요소가 있나요?'), findsOneWidget);
    expect(data.foodTypes, isEmpty);
    // 2026-12-03 활동 세분화: 예전 '야경' 칩은 산책·명소의 하위 '전망대·야경'으로 옮겨진다
    expect(data.activities, ['전망대·야경']);
    // 못 먹는 음식은 숨겨도 지우지 않는다 (남아 있어도 해가 없고, 잃으면 위험하다)
    expect(data.dietaryRestrictions, ['갑각류']);
    expect(find.text('못 먹는 음식 · 알레르기'), findsNothing);
  });

  // 2026-12-03 설문 바꾸기 회의: 못 먹는 음식·알레르기는 피할 요소 화면에서 음식 취향 바로 아래(취향 화면)로 옮겼다
  testWidgets('먹는 칸(카페)이 있으면 취향 화면에서 못 먹는 음식을 묻고, 활동은 비운다', (tester) async {
    final data = await pump(tester, ['카페'], setup: (d) => d.activities.add('야경'));
    expect(find.text('못 먹는 음식 · 알레르기'), findsOneWidget);
    await tapText(tester, '갑각류');
    final note = find.byType(TextField).last;
    await tester.ensureVisible(note);
    await tester.enterText(note, '오이');
    await answerCommon(tester);
    await tapText(tester, '다음');

    // 피할 요소 화면에는 이제 못 먹는 음식이 없다
    expect(find.text('피하고 싶은 요소가 있나요?'), findsOneWidget);
    expect(find.text('못 먹는 음식 · 알레르기'), findsNothing);
    expect(data.activities, isEmpty);
    expect(data.dietaryRestrictions, ['갑각류']);
    expect(data.dietaryNote, '오이');
  });

  testWidgets('식사를 고르면 못 먹는 음식이 음식 취향 바로 아래에 있다', (tester) async {
    await pump(tester, ['식사']);
    final food = tester.getTopLeft(find.text('음식 취향')).dy;
    final dietary = tester.getTopLeft(find.text('못 먹는 음식 · 알레르기')).dy;
    // 2026-12-03 3단계: 그 아래가 분위기 대신 자리 조건
    final conditions = tester.getTopLeft(find.text('자리 조건')).dy;
    expect(food < dietary && dietary < conditions, isTrue);
  });
}
