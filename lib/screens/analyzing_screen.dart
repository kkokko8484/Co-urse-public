import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../widgets/course_progress_view.dart';
import 'api_course_recommend_screen.dart';

/// 코스 추천을 기다리는 화면. 실제 추천 단계를 한 줄과 진행 막대로 보여 준다.
/// (단계는 CourseApiService.progressSteps, 추천이 그 단계를 시작할 때 바뀐다)
class AnalyzingScreen extends StatefulWidget {
  final CourseFlowData data;
  const AnalyzingScreen({super.key, required this.data});

  @override
  State<AnalyzingScreen> createState() => _AnalyzingScreenState();
}

class _AnalyzingScreenState extends State<AnalyzingScreen> {
  /// 지금 진행 중인 단계 (0부터). 다 끝나면 단계 수
  int _current = 0;

  /// 실제 추천 (AI 기획 → 후보 찾기 → AI 선택 → 걷는 시간 확인). 화면이 뜨자마자 시작한다.
  late final Future<RecommendedCourse?> _course = CourseApiService().buildCourse(
    widget.data,
    isAlternate: false,
    onProgress: (step) {
      if (mounted && step > _current) setState(() => _current = step);
    },
  );

  @override
  void initState() {
    super.initState();
    _waitAndOpen();
  }

  Future<void> _waitAndOpen() async {
    try {
      await _course;
    } catch (_) {
      // 실패는 추천 화면에서 안내한다.
    }
    if (!mounted) return;
    setState(() => _current = CourseApiService.progressSteps.length);
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ApiCourseRecommendScreen(
          data: widget.data,
          isAlternate: false,
          preloaded: _course,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: CourseProgressView(step: _current)),
    );
  }
}
