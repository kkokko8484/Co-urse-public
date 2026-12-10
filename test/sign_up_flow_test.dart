import 'package:course_app/models/models.dart';
import 'package:course_app/screens/avoid_screen.dart';
import 'package:course_app/screens/preference_screen.dart';
import 'package:course_app/screens/sign_up_flow.dart';
import 'package:course_app/services/member_profile.dart';
import 'package:course_app/widgets/primary_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-02 가입 마무리 (sign_up_flow.dart): 안내 팝업 → 실명 → 취향 → 피할 것. 도중에 나가려면 한 번 묻는다.
void main() {
  void phoneSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  /// 버튼 하나로 안내 팝업을 띄우는 화면. 팝업이 닫히면 [closed]가 true.
  Future<ValueNotifier<bool>> pumpGuide(
    WidgetTester tester, {
    required bool needsName,
    required bool needsPreferences,
    bool retake = false,
  }) async {
    phoneSize(tester);
    final closed = ValueNotifier(false);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                await showSignUpGuide(
                  context,
                  needsName: needsName,
                  needsPreferences: needsPreferences,
                  retake: retake,
                );
                closed.value = true;
              },
              child: const Text('가입'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('가입'));
    await tester.pumpAndSettle();
    return closed;
  }

  testWidgets('이메일 가입 직후 안내 팝업: 취향을 고르라고 알리고, 버튼을 눌러야만 닫힌다', (tester) async {
    final closed = await pumpGuide(tester, needsName: false, needsPreferences: true);

    expect(find.text('취향을 알려 주세요'), findsOneWidget);
    expect(find.textContaining('가입 마지막 단계예요.'), findsOneWidget);
    expect(find.text('1분이면 끝나요'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);

    // 바깥(어두운 곳)을 눌러도, 폰 뒤로 버튼을 눌러도 그대로
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('취향을 알려 주세요'), findsOneWidget);
    expect(closed.value, isFalse);

    await tester.tap(find.text('취향 고르러 가기'));
    await tester.pumpAndSettle();
    expect(find.text('취향을 알려 주세요'), findsNothing);
    expect(closed.value, isTrue);
  });

  testWidgets('구글·카카오 첫 로그인은 이름과 취향을, 실명만 없는 예전 계정은 실명을 알린다', (tester) async {
    await pumpGuide(tester, needsName: true, needsPreferences: true);
    expect(find.text('이름과 취향을 알려 주세요'), findsOneWidget);
    expect(find.text('시작하기'), findsOneWidget);

    await pumpGuide(tester, needsName: true, needsPreferences: false);
    expect(find.text('실명을 알려 주세요'), findsOneWidget);
    expect(find.text('이름 적으러 가기'), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
  });

  testWidgets('이름 화면: 비어 있으면 다음을 못 누르고, 닉네임 같은 이름은 다음을 누를 때 안내한다', (tester) async {
    phoneSize(tester);
    await tester.pumpWidget(const MaterialApp(
      home: SignUpNameScreen(stepTotal: 3, needsPreferences: true),
    ));
    await tester.pumpAndSettle();

    expect(find.text('이름을 알려 주세요'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    PrimaryButton button() => tester.widget<PrimaryButton>(find.byType(PrimaryButton));
    expect(button().onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'ㅋㅋ');
    await tester.pump();
    expect(button().onPressed, isNotNull);
    // 입력하는 동안에는 안내하지 않는다 (한글은 조합 중에 자음만 보일 때가 있다)
    expect(find.text('실명을 한글이나 영문으로 적어 주세요.'), findsNothing);

    await tester.tap(find.byType(PrimaryButton));
    await tester.pump();
    expect(find.text('실명을 한글이나 영문으로 적어 주세요.'), findsOneWidget);

    // 고치기 시작하면 안내를 지운다
    await tester.enterText(find.byType(TextField), '김민');
    await tester.pump();
    expect(find.text('실명을 한글이나 영문으로 적어 주세요.'), findsNothing);
  });

  testWidgets('가입 마무리 첫 화면에서 뒤로 가면 그만둘지 묻고, 그만두면 false로 닫힌다', (tester) async {
    phoneSize(tester);
    Object? result = 'not closed';
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => const SignUpQuitGuard(
                      child: SignUpNameScreen(stepTotal: 3, needsPreferences: true),
                    ),
                  ),
                );
              },
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();

    // 앱바 뒤로: 묻기만 하고 아직 닫지 않는다
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
    await tester.pumpAndSettle();
    expect(find.text('가입을 그만둘까요?'), findsOneWidget);

    await tester.tap(find.text('계속하기'));
    await tester.pumpAndSettle();
    expect(find.text('이름을 알려 주세요'), findsOneWidget);
    expect(result, 'not closed');

    // 폰 뒤로 버튼도 같게 묻는다
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('가입을 그만둘까요?'), findsOneWidget);

    await tester.tap(find.text('그만두기'));
    await tester.pumpAndSettle();
    expect(find.text('이름을 알려 주세요'), findsNothing);
    expect(result, isFalse);
  });

  testWidgets('가입 마무리의 취향 단계는 회원가입 제목과 안내, 마지막 버튼은 가입 완료', (tester) async {
    phoneSize(tester);
    await tester.pumpWidget(MaterialApp(
      home: PreferenceScreen(
        data: CourseFlowData(mode: FlowMode.solo),
        stepIndex: 2,
        stepTotal: 3,
        editingProfile: true,
        signUp: true,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('회원가입'), findsOneWidget);
    expect(find.textContaining('취향까지 고르면 가입이 끝나요.'), findsOneWidget);
    // 흐름 중간이라 닫기(X)는 없다
    expect(find.byIcon(Icons.close_rounded), findsNothing);

    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: AvoidScreen(
        data: CourseFlowData(mode: FlowMode.solo),
        stepIndex: 3,
        stepTotal: 3,
        editingProfile: true,
        signUp: true,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('회원가입'), findsOneWidget);
    expect(find.widgetWithText(PrimaryButton, '가입 완료'), findsOneWidget);
  });

  testWidgets('예전 설문으로 고른 취향이 있는 계정은 취향을 다시 고르라고 알린다', (tester) async {
    await pumpGuide(tester, needsName: false, needsPreferences: true, retake: true);
    expect(find.text('취향을 다시 골라 주세요'), findsOneWidget);
    expect(find.textContaining('취향 설문이 더 자세해졌어요.'), findsOneWidget);
    expect(find.text('전에 고른 답은 채워 뒀어요'), findsOneWidget);
    expect(find.text('1분이면 끝나요'), findsNothing);
    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
    await tester.tap(find.text('취향 다시 고르기'));
    await tester.pumpAndSettle();
    expect(find.text('취향을 다시 골라 주세요'), findsNothing);

    // 실명도 없는 예전 계정은 이름부터
    await pumpGuide(tester, needsName: true, needsPreferences: true, retake: true);
    expect(find.text('이름과 새 취향을 알려 주세요'), findsOneWidget);
    expect(find.text('시작하기'), findsOneWidget);
  });

  testWidgets('취향 다시 고르기: 전에 고른 답을 새 설문 모양으로 채워서 열고, 마지막 버튼은 저장하기', (tester) async {
    phoneSize(tester);
    final status = MemberProfileStatus.of({
      'name': '김민진',
      'preferences': {
        'foodTypes': ['한식'],
        'moods': ['조용한'],
        'activities': ['게임·오락'],
        'priorities': ['가성비'],
        'budget': '~1만원',
        'dietaryRestrictions': ['갑각류'],
      },
    });
    final data = signUpFlowData(status);
    expect(data.foodTypes, ['한식']);
    expect(data.activities, ['놀이']);
    expect(data.budget, '1~2만원');
    expect(data.dietaryRestrictions, ['갑각류']);

    // 새 가입은 빈 설문
    final fresh = signUpFlowData(MemberProfileStatus.of({'name': '김민진'}));
    expect(fresh.foodTypes, isEmpty);
    expect(fresh.budget, isNull);

    await tester.pumpWidget(MaterialApp(
      home: PreferenceScreen(data: data, stepIndex: 1, stepTotal: 2, editingProfile: true, retake: true),
    ));
    await tester.pumpAndSettle();
    expect(find.text('취향 다시 고르기'), findsOneWidget);
    expect(find.textContaining('설문이 더 자세해졌어요.'), findsOneWidget);
    expect(find.textContaining('취향까지 고르면 가입이 끝나요.'), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    // 음식·우선순위·예산이 채워져 있어서 바로 다음을 누를 수 있다
    expect(tester.widget<PrimaryButton>(find.byType(PrimaryButton)).onPressed, isNotNull);

    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: AvoidScreen(data: data, stepIndex: 2, stepTotal: 2, editingProfile: true, retake: true),
    ));
    await tester.pumpAndSettle();
    expect(find.text('취향 다시 고르기'), findsOneWidget);
    expect(find.widgetWithText(PrimaryButton, '저장하기'), findsOneWidget);
  });

  testWidgets('취향 다시 고르기 도중 뒤로 가면 그만둘지 묻는다 (그만두면 로그아웃)', (tester) async {
    phoneSize(tester);
    Object? result = 'not closed';
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => SignUpQuitGuard(
                      retake: true,
                      child: PreferenceScreen(
                        data: CourseFlowData(mode: FlowMode.solo),
                        stepIndex: 1,
                        stepTotal: 2,
                        editingProfile: true,
                        retake: true,
                      ),
                    ),
                  ),
                );
              },
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('취향 다시 고르기를 그만둘까요?'), findsOneWidget);
    expect(find.textContaining('지금 나가면 로그아웃돼요.'), findsOneWidget);

    await tester.tap(find.text('그만두기'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  testWidgets('마이페이지 내 취향 편집은 예전 제목·버튼 그대로', (tester) async {
    phoneSize(tester);
    await tester.pumpWidget(MaterialApp(
      home: AvoidScreen(
        data: CourseFlowData(mode: FlowMode.solo),
        stepIndex: 2,
        stepTotal: 2,
        editingProfile: true,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('내 취향 편집'), findsOneWidget);
    expect(find.widgetWithText(PrimaryButton, '저장하기'), findsOneWidget);
  });
}
