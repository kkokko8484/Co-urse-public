import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../services/preference_service.dart';
import '../widgets/primary_button.dart';
import 'preference_screen.dart';

/// 로그인/가입 직후 안내 (저장된 취향이 없을 때):
/// 취향을 지금 등록할지, 나중에 할지 고른다. (필수 아님)
class WelcomePreferencesScreen extends StatelessWidget {
  /// 방금 가입한 회원이면 환영 문구, 기존 회원이면 등록 권유 문구
  final bool isNewUser;

  const WelcomePreferencesScreen({super.key, this.isNewUser = true});

  Future<void> _later(BuildContext context) async {
    final navigator = Navigator.of(context);
    // 이 계정에는 다시 띄우지 않는다. (분기 화면의 '등록하러 가기'로 언제든 등록 가능)
    await PreferenceService().markWelcomeDismissed();
    navigator.pop();
  }

  void _registerNow(BuildContext context) {
    // 이 화면을 취향 편집으로 바꿔 끼운다. 저장이 끝나면 편집 화면이 닫히면서
    // 가입을 시작한 화면(마이페이지)으로 돌아간다.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PreferenceScreen(
          data: CourseFlowData(mode: FlowMode.solo),
          stepIndex: 1,
          stepTotal: 2,
          editingProfile: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            children: [
              const Spacer(flex: 2),
              Text(isNewUser ? '🎉' : '🍽️', style: const TextStyle(fontSize: 52)),
              const SizedBox(height: 16),
              Text(
                isNewUser ? '가입을 환영해요!' : '내 취향을 등록해 볼까요?',
                style: AppText.title1,
              ),
              const SizedBox(height: 10),
              const Text(
                '취향을 등록해 두면 코스를 만들 때\n설문 없이 바로 추천받을 수 있어요.',
                textAlign: TextAlign.center,
                style: AppText.label,
              ),
              const Spacer(flex: 3),
              PrimaryButton(
                label: '지금 등록하기',
                onPressed: () => _registerNow(context),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => _later(context),
                child: const Text('나중에 할게요'),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
