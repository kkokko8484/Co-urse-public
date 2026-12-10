import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../screens/home_screen.dart';

/// 취향 선택 단계 화면들에서 공통으로 쓰는 뼈대
/// (뒤로가기 + "취향 선택 n/m" 타이틀 + 닫기 + 스크롤 가능한 본문 + 하단 고정 버튼)
class StepScaffold extends StatelessWidget {
  final String title;
  final int stepIndex;
  final int stepTotal;
  final Widget body;
  final Widget bottomButton;

  /// 오른쪽 위 닫기(X)를 보일지. 마이페이지 '내 취향 편집'처럼 흐름 중간에 잠깐 여는 화면은 뒤로만 둔다.
  final bool showClose;

  const StepScaffold({
    super.key,
    required this.title,
    required this.stepIndex,
    required this.stepTotal,
    required this.body,
    required this.bottomButton,
    this.showClose = true,
  });

  /// HomeScreen의 첫 탭(홈)
  static const int _homeTab = 0;

  /// 2026-11-24 버그 점검 M31: 단계마다 화면이 쌓여서 홈으로 돌아가려면 뒤로를 여러 번 눌러야 했다.
  /// 닫기는 흐름 화면을 한 번에 닫고 홈 탭으로 간다. (일정 저장 후 이동과 같은 방법: schedule_save.dart)
  static void _closeFlow(BuildContext context) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    HomeScreen.tabRequest.value = _homeTab;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18, color: AppColors.textPrimary),
          // 폰 뒤로 버튼과 같게: 화면이 막아 둔 뒤로(가입 마무리의 '그만둘까요?', sign_up_flow.dart)도 지킨다.
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          Padding(
            padding: EdgeInsets.only(right: showClose ? 0 : 16),
            child: Center(
              child: Text(
                '$stepIndex / $stepTotal',
                style: const TextStyle(
                  color: AppColors.textTertiary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (showClose)
            IconButton(
              tooltip: '닫기',
              icon: const Icon(Icons.close_rounded, size: 22, color: AppColors.textPrimary),
              onPressed: () => _closeFlow(context),
            ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: body,
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: bottomButton,
        ),
      ),
    );
  }
}
