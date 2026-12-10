import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../widgets/inline_title.dart';
import '../widgets/course_timeline.dart';
import '../widgets/schedule_save.dart';
import 'place_detail_screen.dart';

/// 코스 확정 후 보는 '코스 확인' 화면. (실제 장소 추천 화면은 이 단계 없이 한 화면에서 바로 등록한다.
/// 지금은 예시 코스 화면(course_recommend_screen.dart)에서만 온다.)
/// 날짜·시간은 흐름 첫 단계에서 이미 골랐으므로 요약으로만 보여 주고([변경]으로 날짜·시작 시각만 수정),
/// 확정할 코스를 장소별 사진·추천 이유·도보 시간과 함께 보여 준 뒤 일정에 등록한다.
class SaveScheduleScreen extends StatefulWidget {
  final CourseFlowData data;
  final RecommendedCourse course;

  const SaveScheduleScreen({
    super.key,
    required this.data,
    required this.course,
  });

  @override
  State<SaveScheduleScreen> createState() => _SaveScheduleScreenState();
}

class _SaveScheduleScreenState extends State<SaveScheduleScreen> {
  late ScheduleWhen _when = ScheduleWhen.fromFlow(widget.data);

  /// 일정 제목. 처음엔 추천 제목(두 줄 제목은 한 줄로), 등록 전에 바꿀 수 있다.
  late String _title = widget.course.headerTitle.replaceAll('\n', ' ').trim();

  bool _saving = false;

  /// 장소 사이 도보 정보 (i번째 → i+1번째). 좌표가 없으면 null.
  List<WalkInfo?> _walks = [];

  final CourseApiService _api = CourseApiService();

  @override
  void initState() {
    super.initState();
    // 직선거리 추정치를 먼저 보여 주고, TMAP 실제 경로로 바꾼다.
    _walks = WalkInfo.estimateAll(widget.course.stops);
    WalkInfo.routeAll(widget.course.stops, _walks).then((routes) {
      if (mounted) setState(() => _walks = routes);
    });
  }

  /// 시작 시각에 맞춰 장소별 시간을 다시 나눈 코스
  RecommendedCourse get _course {
    final course = widget.course;
    final slots = _api.timeSlotsFor(
      _when.applyTo(widget.data),
      [for (final s in course.stops) s.category],
    );
    return RecommendedCourse(
      headerTitle: _title,
      estimatedDuration: '${_when.durationHours}시간',
      detail: course.detail,
      detailStopIndex: course.detailStopIndex,
      stops: [
        for (var i = 0; i < course.stops.length; i++) course.stops[i].withTimeRange(slots[i]),
      ],
      summary: course.summary,
      aiGenerated: course.aiGenerated,
    );
  }

  Future<void> _editDateTime() async {
    final changed = await editScheduleWhen(context, _when);
    if (changed != null && mounted) setState(() => _when = changed);
  }

  Future<void> _saveSchedule() async {
    if (_saving) return;
    setState(() => _saving = true);
    await registerCourseSchedule(context, data: widget.data, course: _course, when: _when);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final course = _course;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          '코스 확인',
          style: TextStyle(color: AppColors.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScheduleSummaryCard(
                summary: _when.summary,
                subSummary: _when.subSummary(widget.data),
                onEdit: _editDateTime,
              ),
              const SizedBox(height: 20),
              // 일정 제목: 누르면 그 자리에서 바로 고친다 (등록할 때 이 제목으로 저장)
              InlineTitle(
                title: _title.isEmpty ? '코스 순서' : _title,
                style: AppText.title2,
                onSaved: (title) async => setState(() => _title = title),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < course.stops.length; i++) ...[
                CourseStopTile(
                  index: i,
                  stop: course.stops[i],
                  // 추천할 때 확인한 정보 (가격대·최근 블로그 글 수, 협찬 표시 글 제외)
                  verified: course.stops[i].verified,
                  isLast: i == course.stops.length - 1,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PlaceDetailScreen(
                        stop: course.stops[i],
                        index: i,
                        // AI 맞춤 후기 요약을 이 약속의 설문 답에 맞춘다.
                        reviewContext: ReviewContext.fromFlow(widget.data),
                      ),
                    ),
                  ),
                ),
                // 장소 사이 도보 시간만 보여 준다 (총합은 구간별 시간과 겹쳐서 넣지 않는다).
                if (i < course.stops.length - 1)
                  WalkRow(walk: i < _walks.length ? _walks[i] : null, limit: widget.data.walkLimit),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              onPressed: _saving ? null : _saveSchedule,
              child: _saving
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text(
                      '이 코스로 일정 등록',
                      style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
