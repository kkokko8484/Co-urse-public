import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/firestore_service.dart';
import '../widgets/inline_title.dart';
import '../widgets/course_timeline.dart';
import '../widgets/month_calendar.dart';
import 'home_screen.dart';
import 'login_required.dart';
import 'place_detail_screen.dart';
import 'schedule_screen.dart';

/// 코스 확정 후 보는 '코스 확인' 화면.
/// 날짜·시간은 흐름 첫 단계에서 이미 골랐으므로 요약으로만 보여 주고([변경]으로 날짜·시작 시각만 수정),
/// 확정할 코스를 장소별 사진·추천 이유·도보 시간과 함께 보여 준 뒤 일정에 등록한다.
/// 함께할 시간은 코스 구성(장소 수)과 묶여 있어서 여기서는 바꾸지 않는다.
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
  static const List<String> _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  late DateTime _selectedDate;
  late TimeOfDay _startTime;
  late final int _durationHours = widget.data.durationHours;

  /// 일정 제목. 처음엔 추천 제목(두 줄 제목은 한 줄로), 등록 전에 바꿀 수 있다.
  late String _title = widget.course.headerTitle.replaceAll('\n', ' ').trim();

  bool _saving = false;

  /// 장소 사이 도보 정보 (i번째 → i+1번째). 좌표가 없으면 null.
  List<WalkInfo?> _walks = [];

  final FirestoreService _firestoreService = FirestoreService();
  final CourseApiService _api = CourseApiService();

  @override
  void initState() {
    super.initState();

    // 흐름에서 고른 날짜·시작 시각을 기본값으로 (날짜가 없거나 지났으면 오늘)
    final today = _today;
    final date = widget.data.date ?? today;
    _selectedDate = date.isBefore(today)
        ? today
        : DateTime(date.year, date.month, date.day);
    _startTime = widget.data.startTime;

    // 직선거리 추정치를 먼저 보여 주고, TMAP 실제 경로로 바꾼다.
    _walks = WalkInfo.estimateAll(widget.course.stops);
    _loadWalks();
  }

  Future<void> _loadWalks() async {
    final routes = await WalkInfo.routeAll(widget.course.stops, _walks);
    if (mounted) setState(() => _walks = routes);
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  int get _startMinutes => _startTime.hour * 60 + _startTime.minute;
  int get _endMinutes => _startMinutes + _durationHours * 60;

  DateTime get _startAt => DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
        _startTime.hour,
        _startTime.minute,
      );

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String _fmtMinutes(int minutes) {
    final m = minutes % (24 * 60);
    return _fmt(TimeOfDay(hour: m ~/ 60, minute: m % 60));
  }

  /// 예: 11월 2일 (토) 22:00 ~ 다음 날 02:00
  String get _summary {
    final nextDay = _endMinutes >= 24 * 60 ? '다음 날 ' : '';
    return '${_selectedDate.month}월 ${_selectedDate.day}일 '
        '(${_weekdays[_selectedDate.weekday - 1]}) '
        '${_fmt(_startTime)} ~ $nextDay${_fmtMinutes(_endMinutes)}';
  }

  /// 예: 하안동 · 친구 · 4시간
  String get _subSummary {
    final data = widget.data;
    return [
      if (data.meetingLocation != null) data.meetingLocation!.displayName,
      if (data.withWhom.isNotEmpty) data.withWhom.join(', '),
      '$_durationHours시간',
    ].join(' · ');
  }

  /// 시작 시각에 맞춰 장소별 시간을 다시 나눈 코스
  RecommendedCourse get _course {
    final course = widget.course;
    final slots = _api.timeSlotsFor(
      _flowData,
      [for (final s in course.stops) s.category],
    );

    return RecommendedCourse(
      headerTitle: _title,
      estimatedDuration: '$_durationHours시간',
      detail: course.detail,
      detailStopIndex: course.detailStopIndex,
      stops: [
        for (var i = 0; i < course.stops.length; i++)
          course.stops[i].withTimeRange(slots[i]),
      ],
      summary: course.summary,
      aiGenerated: course.aiGenerated,
    );
  }

  /// 이 화면에서 고친 날짜·시간을 반영한 약속 정보 (코스 저장에 함께 기록된다)
  CourseFlowData get _flowData => widget.data
    ..date = _selectedDate
    ..startTime = _startTime
    ..durationHours = _durationHours;

  /// [변경]: 날짜·시작 시각만 고치는 바텀시트
  Future<void> _editDateTime() async {
    var date = _selectedDate;
    var time = _startTime;

    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '날짜·시간 변경',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '함께할 시간($_durationHours시간)은 코스에 맞춰 그대로 둬요.',
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 14),
                MonthCalendar(
                  selectedDate: date,
                  firstDate: _today,
                  onSelected: (d) => setSheet(() => date = d),
                ),
                const SizedBox(height: 14),
                _TimeBox(
                  label: '시작 시간',
                  time: _fmt(time),
                  onTap: () async {
                    final picked = await showTimePicker(
                      context: sheetContext,
                      initialTime: time,
                    );
                    if (picked != null) setSheet(() => time = picked);
                  },
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                      ),
                    ),
                    onPressed: () => Navigator.of(sheetContext).pop(true),
                    child: const Text(
                      '변경하기',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (changed == true && mounted) {
      setState(() {
        _selectedDate = date;
        _startTime = time;
      });
    }
  }

  Future<void> _saveSchedule() async {
    if (_saving) return;

    // 이미 지난 시각으로는 저장하지 않는다.
    if (_startAt.isBefore(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('이미 지난 시간이에요. [변경]에서 시작 시간을 다시 골라 주세요.')),
      );
      return;
    }

    // 모임 참여용 게스트(익명) 계정도 일정 저장은 회원가입이 필요하다.
    // 이 화면은 스택에 남아 있으므로 로그인하고 돌아와도 만든 약속 정보가 유지된다.
    final loggedIn = await ensureMemberLogin(
      context,
      feature: '일정 등록은',
      detail: '로그인하면 지금 만든 코스를 바로 일정에 등록해 드릴게요.',
    );
    if (!loggedIn || !mounted) return;

    setState(() {
      _saving = true;
    });

    try {
      // 1. 코스 저장
      final courseId = await _firestoreService.saveCourse(
        data: _flowData,
        course: _course,
      );

      // 2. 일정 저장 (종료가 자정을 넘기면 다음 날 시각으로 저장된다)
      final scheduleId = await _firestoreService.saveSchedule(
        courseId: courseId,
        date: _selectedDate,
        startTime: _fmt(_startTime),
        endTime: _fmtMinutes(_endMinutes),
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('일정에 등록했어요!'),
        ),
      );

      // 3. 홈의 일정 탭으로 돌아가서 방금 저장한 일정 상세를 연다.
      //    상세 화면이 흐름 화면들과 함께 닫히지 않도록 먼저 홈까지 닫는다.
      Navigator.of(context).popUntil(
            (route) => route.isFirst,
      );

      HomeScreen.tabRequest.value = HomeScreen.scheduleTab;
      ScheduleScreen.openRequest.value = scheduleId;
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('저장하지 못했어요.\n$e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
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
          icon: const Icon(
            Icons.arrow_back_ios_new,
            size: 18,
            color: AppColors.textPrimary,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          '코스 확인',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SummaryCard(
                summary: _summary,
                subSummary: _subSummary,
                onEdit: _editDateTime,
              ),
              const SizedBox(height: 28),
              // 일정 제목: 누르면 그 자리에서 바로 고친다 (등록할 때 이 제목으로 저장)
              InlineTitle(
                title: _title.isEmpty ? '코스 순서' : _title,
                style: AppText.title2,
                onSaved: (title) async => setState(() => _title = title),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < course.stops.length; i++) ...[
                CourseStopTile(
                  index: i,
                  stop: course.stops[i],
                  onTap: () =>Navigator.of(context).push(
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
                  WalkRow(walk: i < _walks.length ? _walks[i] : null),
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
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: _saving ? null : _saveSchedule,
              child: _saving
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      '이 코스로 일정 등록',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 위쪽 약속 요약 + [변경]
class _SummaryCard extends StatelessWidget {
  final String summary;
  final String subSummary;
  final VoidCallback onEdit;

  const _SummaryCard({
    required this.summary,
    required this.subSummary,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      // 주황 배경 대신 회색 바탕 (주황은 버튼에만)
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        children: [
          const Icon(Icons.calendar_today_rounded, size: 20, color: AppColors.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  summary,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subSummary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onEdit,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              backgroundColor: AppColors.background,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: AppColors.divider),
              ),
            ),
            child: const Text('변경', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

class _TimeBox extends StatelessWidget {
  final String label;
  final String time;
  final VoidCallback onTap;

  const _TimeBox({
    required this.label,
    required this.time,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textTertiary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              time,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
