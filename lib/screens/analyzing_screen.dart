import 'dart:async';

import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../widgets/course_progress_view.dart';
import 'api_course_recommend_screen.dart';

/// 코스 추천을 기다리는 화면. 둥근 진행률과 실제 추천 단계 목록을 보여 준다.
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

  /// 코스 만들기에 걸린 시간. 단계마다 로그로 남긴다 (adb logcat에서 실제 속도를 보려고, 2026-11-25).
  /// 로그 줄의 시각은 debugPrint가 몰아서 찍느라 늦을 수 있어서, 잰 값을 직접 남긴다.
  final Stopwatch _watch = Stopwatch()..start();

  /// 진행률이 100%까지 찼을 때 끝난다 (CourseProgressView.onFull)
  final Completer<void> _full = Completer<void>();

  /// 실제 추천 (AI 기획 → 후보 찾기 → AI 선택 → 걷는 시간 확인). 화면이 뜨자마자 시작한다.
  late final Future<RecommendedCourse?> _course = CourseApiService().buildCourse(
    widget.data,
    isAlternate: false,
    onProgress: (step) {
      debugPrint('[코스 만들기 시간] $step단계 시작 ${_watch.elapsedMilliseconds}ms');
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
    debugPrint('[코스 만들기 시간] 끝 ${_watch.elapsedMilliseconds}ms');
    if (!mounted) return;
    setState(() => _current = CourseApiService.progressSteps.length);
    // 진행률이 100%까지 다 찬 뒤 "완성됐어요"와 100%를 잠깐 보여 주고 넘어간다.
    // 2026-12-11: 전에는 0.6초만 기다려서 100%가 되기 전에 다음 화면으로 넘어갔다.
    // (화면이 그려지지 않아 100%가 끝내 안 오는 경우를 대비해 2초까지만 기다린다)
    await _full.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    if (!mounted) return;
    await Future.delayed(const Duration(milliseconds: 450));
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
      body: SafeArea(child: CourseProgressView(
        step: _current,
        onFull: () {
          if (!_full.isCompleted) _full.complete();
        },
      )),
    );
  }
}
