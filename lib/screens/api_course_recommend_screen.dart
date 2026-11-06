import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../widgets/course_progress_view.dart';
import '../widgets/inline_title.dart';
import '../widgets/primary_button.dart';
import '../services/course_api_service.dart';
import '../services/firestore_service.dart';
import '../services/kakao_local_service.dart';
import '../services/place_info_service.dart';
import 'place_detail_screen.dart';
import 'save_schedule_screen.dart';

class ApiCourseRecommendScreen extends StatefulWidget {
  final CourseFlowData data;
  final bool isAlternate;

  /// 분석 화면에서 이미 시작한 추천 (없으면 이 화면에서 새로 추천받는다)
  final Future<RecommendedCourse?>? preloaded;

  /// 일정 탭에서 저장된 코스를 고칠 때의 일정 id. 있으면 처음부터 편집 모드로 열고,
  /// 아래 버튼이 [취소] [저장하기]가 된다. 저장하면 고친 코스를 돌려주며 닫힌다.
  final String? editScheduleId;

  const ApiCourseRecommendScreen({
    super.key,
    required this.data,
    required this.isAlternate,
    this.preloaded,
    this.editScheduleId,
  });

  @override
  State<ApiCourseRecommendScreen> createState() =>
      _ApiCourseRecommendScreenState();
}

class _ApiCourseRecommendScreenState
    extends State<ApiCourseRecommendScreen> {
  final CourseApiService _api = CourseApiService();

  late Future<RecommendedCourse?> _courseFuture;

  // ── 편집 (코스 구성 칩 / 다시 추천 / 직접 찾기 / 삭제) ──
  // 식사·카페·활동 칸마다 한 곳씩, 최소 1곳 최대 3곳

  /// 편집 중인 코스 (처음엔 추천 결과 그대로)
  RecommendedCourse? _course;
  bool _editing = false;
  bool _saving = false;

  bool get _editingSchedule => widget.editScheduleId != null;

  /// '다시 추천'을 눌렀을 때 이미 보여준 장소는 다시 안 나오게
  final Set<String> _shownNames = {};
  int? _replacingIndex;

  /// 흐린 칩을 눌러 다시 넣는 중인 칸
  String? _restoringSlot;

  bool get _busy => _replacingIndex != null || _restoringSlot != null;

  /// 추천을 기다리는 동안 보여 줄 진행 단계 (저장된 취향으로 바로 추천, 다시 추천)
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _courseFuture = widget.preloaded ?? _loadCourse();
    _editing = _editingSchedule;
  }

  /// 고친 코스를 일정에 저장하고 닫는다.
  Future<void> _saveToSchedule(RecommendedCourse course) async {
    setState(() => _saving = true);
    try {
      await FirestoreService().replaceScheduleCourse(
        scheduleId: widget.editScheduleId!,
        data: widget.data,
        course: course,
      );
      if (!mounted) return;
      Navigator.of(context).pop(course);
    } catch (e) {
      debugPrint('일정 코스 저장 실패: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage('저장하지 못했어요. 잠시 후 다시 시도해 주세요.');
    }
  }

  Future<RecommendedCourse?> _loadCourse() {
    return _api.buildCourse(
      widget.data,
      isAlternate: widget.isAlternate,
      onProgress: (step) {
        if (mounted && step > _progress) setState(() => _progress = step);
      },
    );
  }

  void _retry() {
    setState(() {
      _course = null;
      _progress = 0;
      _courseFuture = _loadCourse();
    });
  }

  void _showMessage(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: Duration(seconds: action == null ? 2 : 4),
          action: action,
        ),
      );
  }

  /// 장소 목록이 바뀌면 시간대를 다시 나누고, 상세 정보가 붙은 장소의 위치를 따라간다.
  void _applyStops(List<CourseStop> stops) {
    final course = _course!;
    final detailName = course.detailStopIndex >= 0 &&
            course.detailStopIndex < course.stops.length
        ? course.stops[course.detailStopIndex].name
        : null;
    final slots = _api.timeSlotsFor(
      widget.data,
      [for (final s in stops) s.category],
    );

    setState(() {
      _course = RecommendedCourse(
        headerTitle: course.headerTitle,
        estimatedDuration: course.estimatedDuration,
        detail: course.detail,
        detailStopIndex: stops.indexWhere((s) => s.name == detailName),
        stops: [
          for (var i = 0; i < stops.length; i++) stops[i].withTimeRange(slots[i]),
        ],
        summary: course.summary,
        aiGenerated: course.aiGenerated,
        notice: course.notice,
      );
    });
  }

  /// 제목만 바꾼 코스
  RecommendedCourse _withTitle(RecommendedCourse course, String title) => RecommendedCourse(
        headerTitle: title,
        estimatedDuration: course.estimatedDuration,
        detail: course.detail,
        detailStopIndex: course.detailStopIndex,
        stops: course.stops,
        summary: course.summary,
        aiGenerated: course.aiGenerated,
        notice: course.notice,
      );

  /// [index]번 장소까지 걷는 시간 안내. 1번은 만나는 곳에서, 그다음은 앞 장소에서.
  /// 20분이 넘으면 '조금 멀어요', 30분이 넘으면 버스·택시를 권한다.
  String? _walkText(RecommendedCourse course, int index) {
    final stop = course.stops[index];
    final int? minutes;
    final String from;
    if (index == 0) {
      final meeting =
          widget.data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
      minutes = _api.walkMinutesBetween(meeting?.x, meeting?.y, stop.x, stop.y);
      from = '만나는 곳에서 ';
    } else {
      final prev = course.stops[index - 1];
      minutes = _api.walkMinutesBetween(prev.x, prev.y, stop.x, stop.y);
      from = '';
    }
    if (minutes == null) return null;
    if (index == 0 && minutes <= 1) return null; // 만나는 곳 바로 그 가게
    final suffix = minutes > 30
        ? ' · 버스나 택시를 추천해요'
        : minutes > 20
            ? ' · 조금 멀어요'
            : '';
    return '$from도보 약 $minutes분$suffix';
  }

  /// 같은 종류의 다른 장소를 자동으로 추천받아 바꾼다.
  Future<void> _replaceStop(int index) async {
    final stops = List.of(_course!.stops);
    setState(() => _replacingIndex = index);

    try {
      // 앞 장소(1번이면 만나는 곳) 근처에서 찾는다.
      final meeting =
          widget.data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
      final alternative = await _api.findAlternative(
        widget.data,
        stops[index],
        {..._shownNames, ...stops.map((s) => s.name)},
        nearX: index == 0 ? meeting?.x : stops[index - 1].x,
        nearY: index == 0 ? meeting?.y : stops[index - 1].y,
      );
      if (!mounted) return;

      if (alternative == null) {
        _showMessage('근처에서 다른 ${stops[index].category} 장소를 찾지 못했어요');
        return;
      }

      _shownNames.add(alternative.name);
      stops[index] = alternative;
      _applyStops(stops);
    } catch (e) {
      if (mounted) _showMessage('다른 장소를 찾지 못했어요.\n$e');
    } finally {
      if (mounted) setState(() => _replacingIndex = null);
    }
  }

  /// 검색창에 직접 입력해서 고른 장소로 바꾼다.
  Future<void> _searchReplaceStop(int index) async {
    final stops = _course!.stops;
    final target = stops[index];
    final picked = await _openPlaceSheet(
      replacing: target,
      exclude: stops.map((s) => s.name).toSet(),
    );
    if (picked == null || !mounted) return;

    _shownNames.add(picked.name);
    final updated = List.of(_course!.stops);
    updated[index] = picked;
    _applyStops(updated);
    _showMessage('${target.name} 대신 ${picked.name}(으)로 바꿨어요');
  }

  /// 코스에서 장소를 삭제한다. 실수로 지웠을 때를 위해 되돌리기를 제공한다.
  void _removeStop(int index) {
    final stops = List.of(_course!.stops);
    if (stops.length <= 1) {
      _showMessage('코스에는 최소 한 곳이 있어야 해요');
      return;
    }
    final removed = stops.removeAt(index);
    _applyStops(stops);
    _showMessage(
      '${removed.name}을(를) 코스에서 삭제했어요',
      action: SnackBarAction(
        label: '되돌리기',
        textColor: AppColors.primary,
        onPressed: () {
          if (!mounted || _course == null) return;
          final restored = List.of(_course!.stops)
            ..insert(index.clamp(0, _course!.stops.length), removed);
          _applyStops(restored);
        },
      ),
    );
  }

  /// 코스 구성 칩을 끌어서 순서를 바꾼다.
  void _moveStop(int from, int to) {
    final stops = List.of(_course!.stops);
    if (to > from) to -= 1;
    if (to == from) return;
    stops.insert(to, stops.removeAt(from));
    _applyStops(stops);
  }

  /// 빠진 칸(흐린 칩)을 다시 넣는다. 근처 장소를 새로 추천받아 기본 순서 자리에 넣는다.
  Future<void> _restoreSlot(String slot) async {
    final kind = CourseApiService.stopKinds[slot]!;
    setState(() => _restoringSlot = slot);

    try {
      final stops = List.of(_course!.stops);

      // 식사 → 카페 → 활동 순서에서 이 칸이 들어갈 자리
      const order = CourseApiService.slots;
      var at = stops.indexWhere(
        (s) =>
            order.indexOf(CourseApiService.slotOf(s.category)) >
            order.indexOf(slot),
      );
      if (at < 0) at = stops.length;

      // 들어갈 자리의 앞 장소(맨 앞이면 만나는 곳) 근처에서 찾는다.
      final meeting =
          widget.data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
      final found = await _api.findAlternative(
        widget.data,
        CourseStop(
          category: slot,
          timeRange: '',
          name: '',
          info: '',
          icon: kind.$2,
          color: kind.$3,
        ),
        {..._shownNames, ...stops.map((s) => s.name)},
        nearX: at == 0 ? meeting?.x : stops[at - 1].x,
        nearY: at == 0 ? meeting?.y : stops[at - 1].y,
      );
      if (!mounted) return;

      if (found == null) {
        _showMessage('근처에서 $slot 장소를 찾지 못했어요');
        return;
      }

      _shownNames.add(found.name);
      _applyStops(stops..insert(at, found));
    } catch (e) {
      if (mounted) _showMessage('장소를 찾지 못했어요.\n$e');
    } finally {
      if (mounted) setState(() => _restoringSlot = null);
    }
  }

  Future<CourseStop?> _openPlaceSheet({
    required CourseStop replacing,
    required Set<String> exclude,
  }) {
    return showModalBottomSheet<CourseStop>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (_) => _PlaceSearchSheet(
        api: _api,
        data: widget.data,
        exclude: exclude,
        replacing: replacing,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<RecommendedCourse?>(
      future: _courseFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          // 분석 화면과 같은 진행 화면 (저장된 취향으로 바로 추천, 다시 추천에서)
          return Scaffold(
            backgroundColor: AppColors.background,
            body: SafeArea(child: CourseProgressView(step: _progress)),
          );
        }

        // 처음 받은 추천을 편집용 상태로 옮긴다.
        _course ??= snapshot.data;
        final course = _course;

        if (course == null) {
          return _buildFallbackScreen(context);
        }

        return _buildCourseScreen(context, course);
      },
    );
  }

  PreferredSizeWidget _appBar({List<Widget>? actions}) {
    return AppBar(
      backgroundColor: _Palette.background,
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
      title: Text(
        _editingSchedule ? '코스 편집' : '추천 코스',
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
      actions: actions,
    );
  }

  Widget _buildFallbackScreen(BuildContext context) {
    return Scaffold(
      backgroundColor: _Palette.background,
      appBar: _appBar(),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '실제 장소를 불러오지 못했어요.',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '카카오 REST API 키가 설정되어 있는지 확인해주세요.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              PrimaryButton(
                label: '다시 검색',
                onPressed: _retry,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCourseScreen(
    BuildContext context,
    RecommendedCourse course,
  ) {
    return Scaffold(
      backgroundColor: _Palette.background,
      appBar: _appBar(),
      body: SafeArea(
        child: Column(
          children: [
            // 장소를 추가해도 넘치지 않도록 코스 부분만 스크롤
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(course),
                    const SizedBox(height: 18),
                    _buildCourseCard(course),
                  ],
                ),
              ),
            ),
            _buildBottomButtons(course),
          ],
        ),
      ),
    );
  }

  /// 제목 + AI 배지 + 요약(장소 수 · 예상 소요시간)
  Widget _buildHeader(RecommendedCourse course) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 코스 제목: 누르면 바로 고칠 수 있고, 고친 제목으로 일정에 저장된다.
            Expanded(
              child: InlineTitle(
                title: course.headerTitle,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                  letterSpacing: -0.5,
                  color: AppColors.textPrimary,
                ),
                onSaved: (title) async => setState(() => _course = _withTitle(course, title)),
              ),
            ),
            // AI가 실제로 기획하거나 고른 코스에만 배지를 단다.
            if (course.aiGenerated) ...[
              const SizedBox(width: 8),
              Container(
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _Palette.mint,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: const Text(
                  'AI 맞춤',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _Palette.mintDark,
                  ),
                ),
              ),
            ],
          ],
        ),
        if (course.summary.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            course.summary,
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
        ],
        if (course.notice.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(course.notice, style: AppText.caption.copyWith(color: AppColors.primaryDark)),
        ],
        const SizedBox(height: 8),
        Text(
          '장소 ${course.stops.length}곳 · 약 ${course.estimatedDuration}',
          style: AppText.caption,
        ),
        if (CourseApiService.needsDietaryNotice(widget.data)) ...[
          const SizedBox(height: 4),
          const Text('알레르기 성분은 메뉴에서 직접 확인해 주세요', style: AppText.small),
        ],
      ],
    );
  }

  /// 흰색 카드 안의 타임라인. 오른쪽 위 [편집]으로 편집 모드를 켜고 끈다.
  Widget _buildCourseCard(RecommendedCourse course) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('코스 순서', style: AppText.title3),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => _editing = !_editing),
                style: TextButton.styleFrom(
                  foregroundColor: _editing ? Colors.white : AppColors.textSecondary,
                  backgroundColor: _editing ? AppColors.primary : AppColors.background,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: _editing ? BorderSide.none : const BorderSide(color: AppColors.divider),
                  ),
                  textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                child: Text(_editing ? '완료' : '편집'),
              ),
            ],
          ),
          if (_editing) ...[
            const Padding(
              padding: EdgeInsets.only(top: 2, bottom: 10),
              child: Text(
                '칩을 길게 눌러 순서를 바꾸고, ×로 빼거나 흐린 칩으로 다시 넣을 수 있어요',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
            _buildCompositionChips(course),
          ],
          const SizedBox(height: 12),
          for (int i = 0; i < course.stops.length; i++)
            _ApiStopTile(
              index: i,
              stop: course.stops[i],
              walkText: _walkText(course, i),
              isLast: i == course.stops.length - 1,
              editing: _editing,
              replacing: _replacingIndex == i,
              onReplace: !_busy ? () => _replaceStop(i) : null,
              onSearch: !_busy ? () => _searchReplaceStop(i) : null,
              onRemove: !_busy ? () => _removeStop(i) : null,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PlaceDetailScreen(
                    stop: course.stops[i],
                    index: i,
                    reviewContext: ReviewContext.fromFlow(widget.data),
                  ),
                ),
              ),
            ),
          // Google Places 정보를 보여 줄 때는 출처를 함께 표시한다.
          if (course.stops.any((s) => s.rating != null || s.photoUrl.isNotEmpty))
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '사진·평점 출처: Google',
                  style: TextStyle(fontSize: 11, color: AppColors.textTertiary),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 코스 구성 칩: 지금 코스의 칸(끌어서 순서 변경, ×로 빼기) + 빠진 칸(흐린 칩, 누르면 다시 넣기)
  Widget _buildCompositionChips(RecommendedCourse course) {
    final stops = course.stops;
    final present = stops.map((s) => CourseApiService.slotOf(s.category)).toSet();
    final missing =
        CourseApiService.slots.where((slot) => !present.contains(slot)).toList();

    return SizedBox(
      height: 36,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: ReorderableListView(
              scrollDirection: Axis.horizontal,
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              proxyDecorator: (child, _, __) =>
                  Material(color: Colors.transparent, child: child),
              onReorder: _busy ? (_, __) {} : _moveStop,
              children: [
                for (int i = 0; i < stops.length; i++)
                  ReorderableDelayedDragStartListener(
                    key: ValueKey('chip_${stops[i].name}'),
                    index: i,
                    enabled: !_busy,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _CompositionChip(
                        label: '${i + 1} ${CourseApiService.slotOf(stops[i].category)}',
                        onRemove: !_busy && stops.length > 1
                            ? () => _removeStop(i)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (final slot in missing)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _CompositionChip(
                label: slot,
                ghost: true,
                loading: _restoringSlot == slot,
                onTap: !_busy ? () => _restoreSlot(slot) : null,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomButtons(RecommendedCourse course) {
    if (_editingSchedule) {
      return Container(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        color: AppColors.background,
        child: Row(
          children: [
            Expanded(
              child: PrimaryButton(
                label: '취소',
                outlined: true,
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: PrimaryButton(
                label: _saving ? '저장하는 중...' : '저장하기',
                onPressed: _saving || _busy ? null : () => _saveToSchedule(course),
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      color: AppColors.background,
      child: Row(
        children: [
          Expanded(
            child: PrimaryButton(
              label: '다시 추천',
              outlined: true,
              onPressed: () {
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (_) => ApiCourseRecommendScreen(
                      data: widget.data,
                      isAlternate: !widget.isAlternate,
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: PrimaryButton(
              label: '이 코스로 확정하기',
              success: true,
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SaveScheduleScreen(
                      data: widget.data,
                      course: course,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 일정 상세 화면과 맞춘 색
class _Palette {
  static const background = AppColors.background;
  static const mint = AppColors.aiSoft;
  static const mintDark = AppColors.ai;
}

/// 코스 구성 칩. [ghost]면 코스에서 빠진 칸이라 흐리게 보이고, 누르면 다시 넣는다.
class _CompositionChip extends StatelessWidget {
  final String label;
  final bool ghost;
  final bool loading;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  const _CompositionChip({
    required this.label,
    this.ghost = false,
    this.loading = false,
    this.onTap,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final color = ghost ? AppColors.textTertiary : AppColors.primary;

    return Material(
      color: ghost ? Colors.white : AppColors.primarySoft,
      shape: StadiumBorder(
        side: ghost
            ? const BorderSide(color: AppColors.chipBorder)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: EdgeInsets.only(left: 12, right: onRemove != null ? 4 : 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ghost) ...[
                loading
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2, color: color),
                      )
                    : Icon(Icons.add, size: 15, color: color),
                const SizedBox(width: 3),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              if (onRemove != null)
                InkWell(
                  onTap: onRemove,
                  customBorder: const CircleBorder(),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.close_rounded, size: 15, color: color),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 타임라인 한 칸: 번호 + 세로선 / 시간·카테고리 / 장소 카드
/// 편집 모드에서는 카드 아래에 [다시 추천] [직접 찾기] [삭제] 버튼이 붙는다.
class _ApiStopTile extends StatelessWidget {
  final int index;
  final CourseStop stop;
  final bool isLast;
  final VoidCallback onTap;

  final bool editing;
  final bool replacing;
  final VoidCallback? onReplace;
  final VoidCallback? onSearch;
  final VoidCallback? onRemove;

  /// "만나는 곳에서 도보 약 9분" / "도보 약 12분" (좌표가 없으면 null)
  final String? walkText;

  const _ApiStopTile({
    required this.index,
    required this.stop,
    this.walkText,
    required this.isLast,
    required this.onTap,
    required this.editing,
    required this.replacing,
    required this.onReplace,
    required this.onSearch,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 30,
            child: Column(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: AppColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(width: 1.5, color: AppColors.divider),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: Text(
                      stop.timeRange.isEmpty
                          ? stop.category
                          : '${stop.category}  ·  ${stop.timeRange}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  if (walkText != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          const Icon(Icons.directions_walk_rounded,
                              size: 14, color: AppColors.textTertiary),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              walkText!,
                              style: TextStyle(
                                fontSize: 12,
                                color: walkText!.contains('·')
                                    ? AppColors.primary
                                    : AppColors.textTertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // 카드 테두리 없이 한 줄 (사진 · 이름 · 업종과 별점)
                  InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Container(
                              width: 56,
                              height: 56,
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                color: stop.color.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              // Google 사진이 있으면 사진, 없거나 못 불러오면 업종 아이콘
                              child: stop.photoUrl.isEmpty
                                  ? Icon(stop.icon, color: stop.color, size: 26)
                                  : Image.network(
                                      stop.photoUrl,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          Icon(stop.icon, color: stop.color, size: 26),
                                    ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    stop.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.headline,
                                  ),
                                  const SizedBox(height: 3),
                                  // 업종 · ★ 4.3 (132) — 리뷰가 적으면 별점을 믿기 어려워 업종만
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          stop.kindLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppText.caption,
                                        ),
                                      ),
                                      if (PlaceInfoService.ratingReliable(stop.rating, stop.ratingCount)) ...[
                                        const Text('  ·  ', style: AppText.caption),
                                        const Icon(Icons.star_rounded, size: 14, color: AppColors.star),
                                        const SizedBox(width: 2),
                                        Text(
                                          '${stop.rating!.toStringAsFixed(1)} (${stop.ratingCount})',
                                          style: AppText.caption.copyWith(color: AppColors.textPrimary),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (replacing)
                              const Padding(
                                padding: EdgeInsets.only(left: 8),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.primary,
                                  ),
                                ),
                              )
                            else if (!editing)
                              const Icon(
                                Icons.chevron_right_rounded,
                                color: AppColors.textTertiary,
                              ),
                          ],
                        ),
                    ),
                  ),
                  // AI가 이 장소를 고른 이유
                  if (stop.reason.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
                      decoration: BoxDecoration(
                        color: _Palette.mint,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.auto_awesome,
                            size: 14,
                            color: _Palette.mintDark,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              stop.reason,
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.4,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (editing) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _EditAction(
                          icon: Icons.refresh_rounded,
                          label: '다시 추천',
                          color: AppColors.textPrimary,
                          onPressed: onReplace,
                        ),
                        const SizedBox(width: 6),
                        _EditAction(
                          icon: Icons.search_rounded,
                          label: '직접 찾기',
                          color: AppColors.textPrimary,
                          onPressed: onSearch,
                        ),
                        const SizedBox(width: 6),
                        _EditAction(
                          icon: Icons.delete_outline_rounded,
                          label: '삭제',
                          color: AppColors.danger,
                          onPressed: onRemove,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onPressed;

  const _EditAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          // 흰 바탕 + 얇은 테두리 보조 버튼 (글자색만 다르게, 삭제는 빨강)
          foregroundColor: color,
          side: const BorderSide(color: AppColors.divider),
          backgroundColor: AppColors.background,
          minimumSize: const Size.fromHeight(36),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          visualDensity: VisualDensity.compact,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: AppText.small.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// 장소 검색 시트 ('직접 찾기').
/// 바꾸는 장소와 같은 칸 안에서만 고른다. (식사 칸: 음식점·술집 / 카페 칸: 카페·디저트·북카페 / 활동 칸: 놀거리·전시·공원)
class _PlaceSearchSheet extends StatefulWidget {
  final CourseApiService api;
  final CourseFlowData data;
  final Set<String> exclude;
  final CourseStop replacing;

  const _PlaceSearchSheet({
    required this.api,
    required this.data,
    required this.exclude,
    required this.replacing,
  });

  @override
  State<_PlaceSearchSheet> createState() => _PlaceSearchSheetState();
}

class _PlaceSearchSheetState extends State<_PlaceSearchSheet> {
  final TextEditingController _searchController = TextEditingController();

  /// 고른 종류 칩 (직접 입력해서 검색하면 null)
  int? _kindIndex;
  List<KakaoPlace> _results = [];
  bool _loading = false;
  String? _error;

  String get _slot => CourseApiService.slotOf(widget.replacing.category);

  List<(String, List<String>, String)> get _kinds => [
        ...?CourseApiService.slotSearches[_slot],
        // 아이와 함께일 때만 카페 칸에 키즈카페
        if (_slot == '카페' && CourseApiService.withKids(widget.data))
          ('키즈카페', ['키즈카페'], '카페'),
      ];

  @override
  void initState() {
    super.initState();
    // 바꾸는 장소와 같은 종류(예: 술집이면 술집)의 후보를 먼저 보여준다.
    final index =
        _kinds.indexWhere((k) => k.$3 == widget.replacing.category);
    if (_kinds.isNotEmpty) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _selectKind(index < 0 ? 0 : index));
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load(List<String> queries) async {
    setState(() {
      _loading = true;
      _error = null;
      _results = [];
    });

    try {
      final places = await widget.api.searchForEdit(widget.data, queries);
      if (!mounted) return;
      setState(() {
        _results = places
            .where((p) => !widget.exclude.contains(p.name))
            .where((p) => CourseApiService.fitsSlot(p, _slot))
            .take(10)
            .toList();
        if (_results.isEmpty) {
          _error = '근처에서 $_slot 장소를 찾지 못했어요.\n다른 말로 검색해 보세요.';
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = '검색하지 못했어요.\n$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _selectKind(int index) {
    _searchController.clear();
    setState(() => _kindIndex = index);
    _load(_kinds[index].$2);
  }

  /// 짧은 말은 그대로, "조용하고 창가 자리 있는 카페" 같은 문장은 AI가 이 칸의 검색어로 바꿔서 찾는다.
  Future<void> _search([String? text]) async {
    final query = (text ?? _searchController.text).trim();
    if (query.isEmpty) return;
    if (text != null) _searchController.text = text;
    FocusScope.of(context).unfocus();
    setState(() {
      _kindIndex = null;
      _loading = true;
    });
    final queries = await widget.api.queriesForSearch(_slot, query);
    if (!mounted) return;
    _load(queries);
  }

  Future<void> _pick(KakaoPlace place) async {
    if (_loading) return;
    final category = CourseApiService.categoryFor(place, _slot);
    final kind = CourseApiService.stopKinds[category]!;

    // 사진·평점을 붙이는 동안 잠깐 로딩을 보여 준다.
    setState(() => _loading = true);
    final stop = await widget.api.toCourseStopWithInfo(
      place,
      category: category,
      icon: kind.$2,
      color: kind.$3,
    );
    if (!mounted) return;
    Navigator.of(context).pop(stop);
  }

  @override
  Widget build(BuildContext context) {
    final replacing = widget.replacing;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$_slot 칸에서 찾기',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '지금: ${replacing.name}',
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    hintText: switch (_slot) {
                      '식사' => '가고 싶은 곳을 입력해 보세요 (예: 파스타, 이자카야)',
                      '카페' => '가고 싶은 곳을 입력해 보세요 (예: 조용한 카페)',
                      _ => '가고 싶은 곳을 입력해 보세요 (예: 방탈출, 미술관)',
                    },
                    hintStyle: const TextStyle(fontSize: 14, color: AppColors.textTertiary),
                    prefixIcon: const Icon(Icons.search_rounded, color: AppColors.primary),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.arrow_forward_rounded),
                      onPressed: _search,
                    ),
                    filled: true,
                    fillColor: AppColors.surface,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < _kinds.length; i++)
                      ChoiceChip(
                        label: Text(_kinds[i].$1),
                        selected: _kindIndex == i,
                        showCheckmark: false,
                        selectedColor: AppColors.primarySoft,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: _kindIndex == i ? AppColors.primary : AppColors.textPrimary,
                        ),
                        side: BorderSide(
                          color: _kindIndex == i ? AppColors.primary : AppColors.chipBorder,
                        ),
                        onSelected: (_) => _selectKind(i),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(color: AppColors.primary),
                        )
                      : _error != null
                          ? Center(
                              child: Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppColors.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _results.length,
                              separatorBuilder: (_, __) => const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final place = _results[index];
                                final category =
                                    place.categoryName.split('>').last.trim();
                                final distance = place.distance > 0
                                    ? ' · ${(place.distance / 1000).toStringAsFixed(1)}km'
                                    : '';
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    place.name,
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  subtitle: Text('$category$distance'),
                                  trailing: const Icon(
                                    Icons.swap_horiz_rounded,
                                    color: AppColors.primary,
                                  ),
                                  onTap: () => _pick(place),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
