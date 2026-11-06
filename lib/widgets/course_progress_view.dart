import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/course_api_service.dart';

/// 코스 추천 진행 화면: 경로 아이콘, 지금 단계, "n / 5 단계", 진행 막대, 팁 한 줄.
/// [step]: CourseApiService.progressSteps 중 지금 단계 (0부터). 다 끝났으면 단계 수와 같다.
/// 분석 화면, 저장된 취향으로 바로 추천, 다시 추천에서 같이 쓴다.
class CourseProgressView extends StatelessWidget {
  final int step;

  const CourseProgressView({super.key, required this.step});

  static const List<String> _steps = CourseApiService.progressSteps;

  @override
  Widget build(BuildContext context) {
    final done = step >= _steps.length;
    final shown = done ? _steps.length - 1 : step;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.route_rounded, size: 36, color: AppColors.primary),
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Text(
                done ? '코스를 완성했어요' : _steps[shown],
                key: ValueKey(done ? -1 : shown),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${shown + 1} / ${_steps.length} 단계',
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            FractionallySizedBox(
              widthFactor: 0.8,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: done ? 1 : (step + 1) / _steps.length),
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOut,
                builder: (context, value, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 8,
                    color: AppColors.primary,
                    backgroundColor: AppColors.surface,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 36),
            const Text(
              '리뷰가 적은 곳은 평점보다\n최근 블로그 글을 함께 봐요',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
