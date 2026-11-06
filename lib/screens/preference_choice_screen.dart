import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../services/preference_service.dart';
import '../widgets/step_scaffold.dart';
import 'api_course_recommend_screen.dart';
import 'my_preferences_screen.dart';
import 'preference_screen.dart';

/// 상황 선택 다음 단계 (로그인 사용자, 두 흐름 공통):
/// 마이페이지에 저장한 '내 취향'으로 바로 추천받을지, 이번 약속용으로 새로 설문할지 고른다.
class PreferenceChoiceScreen extends StatelessWidget {
  final CourseFlowData data;
  final int stepIndex;
  final int stepTotal;

  const PreferenceChoiceScreen({
    super.key,
    required this.data,
    required this.stepIndex,
    required this.stepTotal,
  });

  void _useSaved(BuildContext context, UserPreferences preferences) {
    data.applyPreferences(preferences);

    // 취향 설문을 건너뛰고 바로 추천 결과로 (기다리는 동안 결과 화면이 진행 단계를 보여 준다)
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ApiCourseRecommendScreen(
          data: data,
          isAlternate: false,
        ),
      ),
    );
  }

  void _surveyAgain(BuildContext context) {
    // 이번 약속용으로 처음부터 다시 설문 (마이페이지의 '내 취향'은 바뀌지 않음)
    data.applyPreferences(const UserPreferences());

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PreferenceScreen(
          data: data,
          stepIndex: stepIndex,
          stepTotal: stepTotal,
        ),
      ),
    );
  }

  void _registerPreferences(BuildContext context) {
    // 등록 후 돌아오면 아래 StreamBuilder가 갱신되어 '기존 취향' 버튼이 켜진다.
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MyPreferencesScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      title: '취향 선택',
      stepIndex: stepIndex,
      stepTotal: stepTotal,
      body: StreamBuilder<UserPreferences?>(
        stream: PreferenceService().watch(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final saved = snapshot.data;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              const Text(
                '취향은 어떻게 할까요?',
                style: AppText.title1,
              ),
              const SizedBox(height: 6),
              const Text(
                '내 정보에 저장해 둔 취향으로 바로 추천받을 수 있어요',
                style: AppText.label,
              ),
              const SizedBox(height: 20),
              _ChoiceCard(
                icon: Icons.bolt,
                title: '기존 내 취향으로 추천받기',
                lines: saved == null
                    ? const ['마이페이지에서 취향을 등록하면 사용할 수 있어요']
                    : saved.summaryLines,
                highlighted: saved != null,
                enabled: saved != null,
                onTap: saved == null ? null : () => _useSaved(context, saved),
                action: saved == null
                    ? TextButton(
                        onPressed: () => _registerPreferences(context),
                        child: const Text('등록하러 가기 >'),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              _ChoiceCard(
                icon: Icons.edit_outlined,
                title: '이번엔 새로 고를래요',
                lines: const ['이번 약속에 맞게 취향 설문을 다시 해요'],
                onTap: () => _surveyAgain(context),
              ),
            ],
          );
        },
      ),
      bottomButton: const SizedBox.shrink(),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<String> lines;
  final bool highlighted;
  final bool enabled;
  final VoidCallback? onTap;
  final Widget? action;

  const _ChoiceCard({
    required this.icon,
    required this.title,
    required this.lines,
    required this.onTap,
    this.highlighted = false,
    this.enabled = true,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final titleColor = !enabled
        ? AppColors.textTertiary
        : highlighted
            ? AppColors.primaryDark
            : AppColors.textPrimary;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: highlighted ? AppColors.primarySoft : AppColors.background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: highlighted ? AppColors.primary : AppColors.divider,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: titleColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppText.headline.copyWith(color: titleColor),
                  ),
                  for (final line in lines) ...[
                    const SizedBox(height: 6),
                    Text(
                      line,
                      style: AppText.label,
                    ),
                  ],
                  if (action != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: action,
                    ),
                ],
              ),
            ),
            if (enabled)
              const Icon(Icons.chevron_right, color: AppColors.textTertiary),
          ],
        ),
      ),
    );
  }
}
