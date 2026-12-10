import 'dart:async';

import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../data/activity_catalog.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../services/ride_leg_service.dart';
import '../services/ride_legs.dart';
import '../widgets/course_progress_view.dart';
import '../widgets/inline_title.dart';
import '../widgets/primary_button.dart';
import '../services/course_api_service.dart';
import '../services/course_share_service.dart';
import '../services/course_title.dart';
import '../services/firestore_service.dart';
import '../services/group_course_reasons.dart';
import '../services/group_service.dart' show groupErrorMessage;
import '../services/kakao_local_service.dart';
import '../services/restore_codec.dart';
import '../services/screen_restore.dart';
import '../services/solo_course_reasons.dart';
import '../services/weather_service.dart';
import '../widgets/course_reasons.dart';
import '../widgets/course_timeline.dart';
import '../widgets/schedule_save.dart';
import '../widgets/weather_chip.dart';
import 'group_edit_chat_screen.dart' show GroupEditChatScreen;
import 'home_screen.dart';
import 'place_detail_screen.dart';
import 'visited_places_screen.dart';

class ApiCourseRecommendScreen extends StatefulWidget {
  final CourseFlowData data;
  final bool isAlternate;

  /// 분석 화면에서 이미 시작한 추천 (없으면 이 화면에서 새로 추천받는다)
  final Future<RecommendedCourse?>? preloaded;

  /// 일정 탭에서 저장된 코스를 고칠 때의 일정 id. 있으면 처음부터 편집 모드로 열고,
  /// 아래 버튼이 [취소] [저장하기]가 된다. 저장하면 고친 코스를 돌려주며 닫힌다.
  final String? editScheduleId;

  /// 모임 확정 코스를 고쳐 제안할 때: 저장 대신 이 함수를 부른다. 있으면 편집 모드로 열고,
  /// 아래 버튼이 [취소] [saveLabel]이 된다. 성공하면 고친 코스를 돌려주며 닫힌다.
  final Future<void> Function(RecommendedCourse course)? onSave;
  final String saveLabel;

  /// 편집 화면 제목
  final String editTitle;

  /// 편집 화면 맨 위 회색 안내 한 줄 (예: 방장이 모두의 코스를 고칠 때 "저장하면 지수·서연님 일정도 같이 바뀌고 알림이 가요")
  final String? editNote;

  /// 일정 탭에서 사용자가 직접 바꾼 이름이면 true: 장소를 고쳐도 코스 이름을 다시 짓지 않는다.
  final bool keepTitle;

  /// 웹에서 되살린 화면이면 그때 보던 코스·날짜·이름 ([ApiCourseRecommendScreen.fromRestore])
  final _RestoredCourse? _restored;

  const ApiCourseRecommendScreen({
    super.key,
    required this.data,
    required this.isAlternate,
    this.preloaded,
    this.editScheduleId,
    this.onSave,
    this.saveLabel = '저장하기',
    this.editTitle = '코스 편집',
    this.editNote,
    this.keepTitle = false,
  }) : _restored = null;

  const ApiCourseRecommendScreen._restore({
    required this.data,
    required this.isAlternate,
    required _RestoredCourse restored,
  })  : _restored = restored,
        preloaded = null,
        editScheduleId = null,
        onSave = null,
        saveLabel = '저장하기',
        editTitle = '코스 편집',
        editNote = null,
        keepTitle = false;

  /// 웹에서 사파리가 페이지를 다시 열었을 때, 적어 둔 값([_ApiCourseRecommendScreenState.restoreData])으로
  /// 보던 추천 코스 화면을 다시 만든다 (services/screen_restore.dart). 값이 모자라면 null
  static ApiCourseRecommendScreen? fromRestore(Map<String, dynamic> saved) {
    final data = RestoreCodec.flowFrom(saved['flow']);
    final course = RestoreCodec.courseFrom(saved['course']);
    if (data == null || course == null) return null;
    final original = saved['original'];
    return ApiCourseRecommendScreen._restore(
      data: data,
      isAlternate: saved['alt'] == true,
      restored: _RestoredCourse(
        course: course,
        when: RestoreCodec.whenFrom(saved['when']),
        title: saved['title'] is String ? saved['title'] as String : null,
        original: original is Map && original['title'] is String && original['names'] is List
            ? (
                title: original['title'] as String,
                names: [for (final n in original['names'] as List) n.toString()],
              )
            : null,
        shown: [if (saved['shown'] is List) for (final n in saved['shown'] as List) n.toString()],
        editing: saved['editing'] == true,
      ),
    );
  }

  @override
  State<ApiCourseRecommendScreen> createState() =>
      _ApiCourseRecommendScreenState();
}

/// 되살릴 때 쓰는 그때의 화면 값
class _RestoredCourse {
  final RecommendedCourse course;
  final ScheduleWhen? when;
  final String? title;
  final ({String title, List<String> names})? original;
  final List<String> shown;
  final bool editing;

  const _RestoredCourse({
    required this.course,
    required this.when,
    required this.title,
    required this.original,
    required this.shown,
    required this.editing,
  });
}

class _ApiCourseRecommendScreenState
    extends State<ApiCourseRecommendScreen> with RestorableScreen<ApiCourseRecommendScreen> {
  final CourseApiService _api = CourseApiService();

  // 웹: 네이버 지도 등에 다녀오는 사이 사파리가 페이지를 다시 열어도 이 추천 코스로 돌아오게 (services/screen_restore.dart).
  // 일정·모임 코스를 고치는 화면은 저장할 곳이 따로 있어 적지 않는다.
  @override
  String? get restoreKind => _editingSchedule ? null : 'course';

  @override
  Map<String, dynamic>? restoreData() {
    final course = _course;
    if (course == null) return null;
    final original = _original;
    return {
      'flow': RestoreCodec.flow(widget.data),
      'alt': widget.isAlternate,
      'course': RestoreCodec.course(course),
      'when': RestoreCodec.when(_when),
      if (_title != null) 'title': _title,
      if (original != null) 'original': {'title': original.title, 'names': original.names},
      if (_shownNames.isNotEmpty) 'shown': _shownNames.toList(),
      if (_editing) 'editing': true,
    };
  }

  late Future<RecommendedCourse?> _courseFuture;

  // ── 편집 (코스 구성 칩 / 다시 추천 / 직접 찾기 / 삭제) ──
  // 식사·카페·활동 칸마다 한 곳씩, 최소 1곳 최대 3곳

  /// 편집 중인 코스 (처음엔 추천 결과 그대로)
  RecommendedCourse? _course;
  bool _editing = false;
  bool _saving = false;

  bool get _editingSchedule => widget.editScheduleId != null || widget.onSave != null;

  /// '다시 추천'을 눌렀을 때 이미 보여준 장소는 다시 안 나오게
  final Set<String> _shownNames = {};
  int? _replacingIndex;

  /// 흐린 칩을 눌러 다시 넣는 중인 칸
  String? _restoringSlot;

  /// 바꾸는 중·넣는 중·저장하는 중에는 편집을 막는다 (저장하는 동안 코스가 바뀌지 않게, 2026-11-24 버그 점검 L10)
  bool get _busy => _replacingIndex != null || _restoringSlot != null || _saving;

  /// 홈 화면 하단 탭의 첫 번째(홈). HomeScreen.tabRequest로 고른다 (schedule_save.dart의 일정 탭 이동과 같은 방법)
  static const int _homeTab = 0;

  /// 저장을 기다리는 최대 시간. 넘으면 잠금을 풀고 다시 시도하게 한다 (저장 중 뒤로 가기를 막는 동안 화면에 갇히지 않게)
  static const Duration _saveTimeout = Duration(seconds: 20);

  /// 장소 검색이 실패했을 때(연결 문제) 안내 (L2)
  static const String _connectionMessage = '연결이 불안정해서 장소를 찾지 못했어요. 인터넷 연결을 확인해 주세요';

  /// 추천을 기다리는 동안 보여 줄 진행 단계 (저장된 취향으로 바로 추천, 다시 추천)
  int _progress = 0;

  /// 진행 화면이 100%까지 차고 잠깐 보인 뒤 true. 그 전에는 추천이 끝나도 진행 화면을 둔다 (2026-12-11).
  /// 분석 화면에서 미리 받은 코스(preloaded)는 거기서 이미 100%를 보여 줬다.
  late bool _progressShown = widget.preloaded != null;

  // ── 한 화면에서 바로 일정 등록 (일정·모임 코스 고치기가 아닐 때) ──

  /// 날짜·시작 시각 (위 요약 카드의 [변경]으로 고친다)
  late ScheduleWhen _when = ScheduleWhen.fromFlow(widget.data);

  /// 일정 이름. 처음엔 추천 제목, 누르면 바로 고친다. (null이면 추천 제목 그대로)
  String? _title;

  /// 처음 받은 코스의 이름과 장소. 장소를 고치면 이것과 비교해 이름을 다시 짓는다 (CourseTitle.afterEdit)
  ({String title, List<String> names})? _original;

  /// 장소 사이 도보 정보 (i번째 → i+1번째). [_walkStops]가 바뀌면 다시 계산한다.
  List<WalkInfo?> _walks = [];
  List<CourseStop>? _walkStops;

  /// 시간대를 나눌 때 쓰는 약속 정보: 바로 등록할 때는 고친 날짜·시각을 반영한다.
  CourseFlowData get _flowData => _editingSchedule ? widget.data : _when.applyTo(widget.data);

  String _titleOf(RecommendedCourse course) =>
      _title ?? course.headerTitle.replaceAll('\n', ' ').trim();

  /// 직선거리 추정치를 먼저 보여 주고, TMAP 실제 경로로 바꾼다. (장소가 바뀔 때마다)
  /// 탈것 구간은 걷지 않으니 TMAP을 부르지 않는다.
  List<WalkInfo?> _walksFor(List<CourseStop> stops) {
    if (!identical(_walkStops, stops)) {
      _walkStops = stops;
      _walks = WalkInfo.estimateAll(stops);
      WalkInfo.routeAll(stops, _walks, skip: _ridesOf(stops)).then((routes) {
        if (mounted && identical(_walkStops, stops)) setState(() => _walks = routes);
      });
    }
    return _walks;
  }

  /// 구간마다(i → i+1) 탈것 구간인지: 탈것을 고른 약속에서 걸어서 기준(15분, 피하면 10분)이 넘는 구간 (2026-12-05 이동 수단)
  List<bool> _ridesOf(List<CourseStop> stops) =>
      RideLegService.ridesOf(stops, widget.data.transportMode, widget.data.walkLimit, startRide: _startRideOf(stops));

  /// 만나는 곳 → 1번을 탈것으로 가는지 (탐색 '다른 동네'에서 고른 가게, [RideLegs.startIsRide], 2026-12-09)
  bool _startRideOf(List<CourseStop> stops) =>
      stops.isNotEmpty && RideLegs.startIsRide(_flowData, RideLegService.coordOf(stops.first));

  /// 행사로 만든 코스이고 그 행사가 아직 코스에 있으면 행사 기간·시간 (날짜 변경·저장을 그 안으로 막는다)
  EventWindow? _eventWindowFor(RecommendedCourse? course) {
    final start = widget.data.startPlace;
    final window = start?.eventWindow;
    if (window == null || course == null) return null;
    return course.stops.any((s) => s.name == start!.name) ? window : null;
  }

  Future<void> _editDateTime() async {
    final changed = await editScheduleWhen(context, _when, event: _eventWindowFor(_course));
    if (changed == null || !mounted || _course == null) return;
    _when = changed;
    _applyStops(_course!.stops); // 시작 시각에 맞춰 장소별 시간을 다시 나눈다
  }

  /// [이 코스로 일정 등록]: 로그인 확인 → 저장 → 일정 탭으로
  Future<void> _register(RecommendedCourse course) async {
    if (_saving) return;
    // '되돌리기' 안내가 남아 있으면 '일정에 등록했어요'를 가리지 않게 먼저 닫는다 (M8)
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => _saving = true);
    await registerCourseSchedule(
      context,
      data: widget.data,
      when: _when,
      event: _eventWindowFor(course),
      // 이름을 직접 바꿨으면 나중에 일정에서 장소를 고쳐도 그 이름을 그대로 둔다
      titleEdited: _title != null,
      course: RecommendedCourse(
        headerTitle: _titleOf(course),
        estimatedDuration: '${_when.durationHours}시간',
        detail: course.detail,
        detailStopIndex: course.detailStopIndex,
        stops: course.stops,
        summary: course.summary,
        aiGenerated: course.aiGenerated,
        notice: course.notice,
        skippedPlaces: course.skippedPlaces,
      ),
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  void initState() {
    super.initState();
    final restored = widget._restored;
    if (restored != null) {
      // 웹에서 되살린 화면: 추천을 다시 받지 않고 그때 보던 코스·날짜·이름 그대로
      _course = restored.course;
      _courseFuture = Future.value(restored.course);
      if (restored.when case final savedWhen?) _when = savedWhen;
      _title = restored.title;
      _original = restored.original;
      _shownNames.addAll(restored.shown);
      _editing = restored.editing;
      return;
    }
    _courseFuture = widget.preloaded ?? _loadCourse();
    _editing = _editingSchedule;
    // 코스가 오면 (웹) 바로 적어 둔다. 실패는 화면(FutureBuilder)이 안내한다
    _courseFuture.then<void>((_) => ScreenRestore.instance.changed(), onError: (Object _) {});
  }

  /// 고친 코스를 일정에 저장하고 닫는다.
  Future<void> _saveToSchedule(RecommendedCourse course) async {
    if (_saving) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => _saving = true);
    try {
      final onSave = widget.onSave;
      // 저장하는 동안 뒤로 가기를 막으므로(L10), 연결이 끊겨 저장이 끝나지 않아도 [_saveTimeout] 뒤에는 풀어 준다.
      if (onSave != null) {
        await onSave(course).timeout(_saveTimeout);
      } else {
        await FirestoreService().replaceScheduleCourse(
          scheduleId: widget.editScheduleId!,
          data: widget.data,
          course: course,
          titleEdited: widget.keepTitle,
        ).timeout(_saveTimeout);
      }
      if (!mounted) return;
      Navigator.of(context).pop(course);
    } on TimeoutException {
      debugPrint('일정 코스 저장 시간 초과');
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage('연결이 불안정해서 저장을 마치지 못했어요. 연결을 확인하고 다시 시도해 주세요.');
    } catch (e) {
      debugPrint('일정 코스 저장 실패: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      // 모임 수정 제안은 이유("바뀐 곳이 없어요", "이미 진행 중인 제안이 있어요")를 그대로 보여 준다.
      _showMessage(widget.onSave != null
          ? groupErrorMessage(e)
          : '저장하지 못했어요. 잠시 후 다시 시도해 주세요.');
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
      _original = null;
      _progress = 0;
      _progressShown = false;
      _courseFuture = _loadCourse();
    });
    _courseFuture.then<void>((_) => ScreenRestore.instance.changed(), onError: (Object _) {});
  }

  void _showMessage(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: Duration(seconds: action == null ? 2 : 4),
          action: action,
          // 2026-11-24 버그 점검 M8: Flutter 3.41은 버튼(action)이 있으면 기본으로 계속 떠 있다.
          // '되돌리기' 안내가 일정 탭까지 따라가 '일정에 등록했어요'를 가리지 않게 시간이 지나면 닫는다.
          persist: false,
        ),
      );
  }

  /// 장소 목록이 바뀌면 시간대를 다시 나누고, 상세 정보가 붙은 장소의 위치를 따라간다.
  /// 코스 이름도 고친 코스로 바로 다시 짓는다 (2026-11-25, CourseTitle):
  /// - 바로 등록하는 추천 코스: 이름은 늘 앱이 장소 느낌으로 지은 것이라, 장소·순서·시간이 바뀔 때마다 다시 짓는다.
  /// - 일정·모임 코스 고치기: 처음 이름(AI가 쓴 이름일 수 있다)은 장소나 순서가 바뀌면 다시 짓고, 처음 코스로 되돌리면 처음 이름.
  /// - 직접 바꾼 이름([_title], [ApiCourseRecommendScreen.keepTitle])은 그대로.
  void _applyStops(List<CourseStop> stops) {
    final course = _course!;
    final original = _original ??= (
      title: course.headerTitle,
      names: [for (final s in course.stops) s.name],
    );
    final detailName = course.detailStopIndex >= 0 &&
            course.detailStopIndex < course.stops.length
        ? course.stops[course.detailStopIndex].name
        : null;
    // 탈것 구간으로 가는 장소는 타고 가는 시간만큼 늦게 시작한다 (추천 엔진과 같은 규칙, RideLegs.withRides)
    // 만나는 곳 → 1번을 탈것으로 가면 1번은 타고 가는 시간만큼 늦게 시작한다 (2026-12-09, 엔진과 같은 [RideLegs.startLeadMinutes])
    final flow = _flowData;
    final first = stops.isEmpty ? null : RideLegService.coordOf(stops.first);
    final slots = RideLegs.withRides(
      mode: flow.transportMode,
      walkLimit: flow.walkLimit,
      coords: [for (final s in stops) RideLegService.coordOf(s)],
      times: _api.timeSlotsFor(
        flow,
        [for (final s in stops) s.category],
        lead: RideLegs.startLeadMinutes(flow, first),
      ),
      date: flow.date,
      startRide: RideLegs.startIsRide(flow, first),
    );
    final timed = [
      for (var i = 0; i < stops.length; i++) stops[i].withTimeRange(slots[i]),
    ];
    final String title;
    if (widget.keepTitle) {
      title = course.headerTitle;
    } else if (!_editingSchedule) {
      title = CourseTitle.ofCourse(_flowData, timed);
    } else {
      title = CourseTitle.afterEdit(
        title: original.title,
        before: original.names,
        after: [for (final s in timed) s.name],
        data: _flowData,
        stops: [for (final s in timed) (category: s.category, info: s.info, timeRange: s.timeRange)],
      );
    }

    setState(() {
      _course = RecommendedCourse(
        headerTitle: title,
        estimatedDuration: course.estimatedDuration,
        detail: course.detail,
        detailStopIndex: stops.indexWhere((s) => s.name == detailName),
        stops: timed,
        summary: course.summary,
        aiGenerated: course.aiGenerated,
        notice: course.notice,
        skippedPlaces: course.skippedPlaces,
      );
    });
  }

  /// 만나는 곳에서 1번 장소까지 걷는 시간(분). 좌표가 없거나 만나는 곳 바로 그 가게(1분 이하)면 null.
  /// (장소 사이 도보 시간은 [WalkRow]가 TMAP 경로로 보여 준다)
  int? _startWalkMinutes(RecommendedCourse course) {
    if (course.stops.isEmpty) return null;
    final stop = course.stops.first;
    final meeting =
        widget.data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
    final minutes = _api.walkMinutesBetween(meeting?.x, meeting?.y, stop.x, stop.y);
    if (minutes == null || minutes <= 1) return null;
    return minutes;
  }

  /// 같은 종류의 다른 장소를 자동으로 추천받아 바꾼다.
  Future<void> _replaceStop(int index) async {
    final stops = List.of(_course!.stops);
    final current = stops[index];
    setState(() => _replacingIndex = index);

    try {
      // 앞 장소(1번이면 만나는 곳) 근처에서 찾는다. 다음 장소가 있으면 그곳까지도 걸어서 기준 안이어야 한다 (H2).
      final meeting =
          widget.data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
      final next = index + 1 < stops.length ? stops[index + 1] : null;
      final alternative = await _api.findAlternative(
        widget.data,
        current,
        {..._shownNames, ...stops.map((s) => s.name)},
        nearX: index == 0 ? meeting?.x : stops[index - 1].x,
        nearY: index == 0 ? meeting?.y : stops[index - 1].y,
        nextX: next?.x,
        nextY: next?.y,
      );
      if (!mounted) return;

      if (alternative == null) {
        _showMessage('걸어서 갈 수 있는 거리 안에서 다른 ${current.category} 장소를 찾지 못했어요');
        return;
      }

      // 2026-11-24 버그 점검 H4: 바뀌어 나간 원래 장소도 기록해서 다음 '다시 추천'에 다시 나오지 않게
      // (전에는 경의선숲길 → 와우산 → 경의선숲길 → 없음처럼 몇 곳만 돌았다)
      _shownNames
        ..add(current.name)
        ..add(alternative.name);
      stops[index] = alternative;
      _applyStops(stops);
    } catch (e) {
      debugPrint('장소 바꾸기 실패: $e');
      if (mounted) {
        _showMessage(e is CourseSearchException ? _connectionMessage : '다른 장소를 찾지 못했어요. 잠시 후 다시 시도해 주세요.');
      }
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

    // 바뀌어 나간 원래 장소도 '다시 추천'에 다시 나오지 않게 (H4)
    _shownNames
      ..add(target.name)
      ..add(picked.name);
    final updated = List.of(_course!.stops);
    updated[index] = picked;
    _applyStops(updated);
    _showMessage('${target.name} 대신 ${picked.name}(으)로 바꿨어요');
  }

  /// AI에게 말로 고치기 (2026-12-07): 모임 수정 요청과 같은 채팅 화면을 혼자 코스로 연다.
  /// '이대로 바꾸기'로 돌아오면 그 장소들로 바꾸고, 시간대·탈것·이름은 [_applyStops]가 다시 맞춘다.
  Future<void> _openChatEdit(RecommendedCourse course) async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final edited = await Navigator.of(context).push<RecommendedCourse>(
      MaterialPageRoute(
        builder: (_) => GroupEditChatScreen.solo(data: _flowData, course: course),
      ),
    );
    if (edited == null || !mounted || _course == null) return;
    // 바뀌어 나간 곳·새로 들어온 곳은 '다시 추천'에 다시 나오지 않게 (H4)
    _shownNames
      ..addAll(course.stops.map((s) => s.name))
      ..addAll(edited.stops.map((s) => s.name));
    _applyStops(edited.stops);
    _showMessage('AI와 고친 코스로 바꿨어요');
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

    // 2026-11-24 버그 점검 H2: 가운데 장소를 빼서 새로 이어진 두 장소가 걷는 시간 기준을 넘으면 알려 준다 (직선거리 어림)
    String? far;
    if (index > 0 && index < stops.length) {
      final a = stops[index - 1];
      final b = stops[index];
      final minutes = _api.walkMinutesBetween(a.x, a.y, b.x, b.y);
      final limit = widget.data.walkLimit;
      if (minutes != null && minutes > limit) {
        far = '${a.name}에서 ${b.name}까지 걸어서 약 $minutes분이라 기준($limit분)보다 멀어요';
      }
    }

    _showMessage(
      far == null ? '${removed.name}을(를) 코스에서 삭제했어요' : '${removed.name}을(를) 삭제했어요\n$far',
      action: SnackBarAction(
        label: '되돌리기',
        textColor: AppColors.primary,
        onPressed: () => _undoRemove(index, removed),
      ),
    );
  }

  /// '되돌리기': 지운 장소를 제자리에 다시 넣는다.
  /// 2026-11-24 버그 점검 M8: 그사이 코스가 바뀌어 3곳을 넘거나 같은 칸이 겹치면 막고 알려 준다.
  void _undoRemove(int index, CourseStop removed) {
    if (!mounted || _course == null) return;
    if (_busy) {
      _showMessage('지금은 되돌릴 수 없어요. 잠시 후 다시 해 주세요');
      return;
    }
    final now = _course!.stops;
    final slot = CourseApiService.slotOf(removed.category);
    if (now.length >= CourseApiService.maxStops) {
      _showMessage('코스는 최대 ${CourseApiService.maxStops}곳이라 되돌리지 못했어요');
      return;
    }
    if (now.any((s) => CourseApiService.slotOf(s.category) == slot)) {
      _showMessage('이미 $slot 칸이 있어서 되돌리지 못했어요');
      return;
    }
    _applyStops(List.of(now)..insert(index.clamp(0, now.length), removed));
  }

  /// 코스 구성 칩을 끌어서 순서를 바꾼다.
  void _moveStop(int from, int to) {
    final stops = List.of(_course!.stops);
    if (to > from) to -= 1;
    if (to == from) return;
    stops.insert(to, stops.removeAt(from));
    _applyStops(stops);
  }

  /// 식사 → 카페 → 활동 → 술집 순서에서 [slot] 칸이 들어갈 자리 (술집은 2차라 맨 뒤)
  static int _insertAt(List<CourseStop> stops, String slot) {
    const order = CourseApiService.allSlots;
    final at = stops.indexWhere(
      (s) => order.indexOf(CourseApiService.slotOf(s.category)) > order.indexOf(slot),
    );
    return at < 0 ? stops.length : at;
  }

  /// 빠진 칸(흐린 칩)을 누르면: AI가 골라 넣기 / 직접 찾아 넣기 (2026-11-24, 피드백 "추가는 AI 재추천 또는 직접 추가")
  Future<void> _chooseHowToAdd(String slot) async {
    final direct = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text('$slot 칸 넣기', style: AppText.title3),
              ),
              ListTile(
                leading: const Icon(Icons.auto_awesome, color: AppColors.ai),
                title: const Text('AI가 골라 넣기'),
                subtitle: const Text('앞 장소 근처에서 취향에 맞는 곳을 추천받아요'),
                onTap: () => Navigator.of(sheetContext).pop(false),
              ),
              ListTile(
                leading: const Icon(Icons.search_rounded, color: AppColors.primary),
                title: const Text('직접 찾아 넣기'),
                subtitle: const Text('가고 싶은 곳을 검색해서 넣어요'),
                onTap: () => Navigator.of(sheetContext).pop(true),
              ),
            ],
          ),
        ),
      ),
    );
    if (direct == null || !mounted) return;
    direct ? await _addSlotDirectly(slot) : await _restoreSlot(slot);
  }

  /// 빠진 칸에 직접 검색해서 고른 곳을 기본 순서 자리에 넣는다.
  /// (직접 고른 곳은 걷는 시간 기준으로 막지 않고 "조금 멀어요"로만 알려 준다. course_distance_rules.md 4번)
  Future<void> _addSlotDirectly(String slot) async {
    final kind = CourseApiService.stopKinds[slot]!;
    final stops = _course!.stops;
    final picked = await _openPlaceSheet(
      replacing: CourseStop(category: slot, timeRange: '', name: '', info: '', icon: kind.$2, color: kind.$3),
      exclude: stops.map((s) => s.name).toSet(),
    );
    if (picked == null || !mounted) return;

    _shownNames.add(picked.name);
    final updated = List.of(_course!.stops);
    updated.insert(_insertAt(updated, slot), picked);
    _applyStops(updated);
    _showMessage('$slot 칸에 ${picked.name}을(를) 넣었어요');
  }

  /// 빠진 칸(흐린 칩)을 다시 넣는다. 근처 장소를 새로 추천받아 기본 순서 자리에 넣는다.
  Future<void> _restoreSlot(String slot) async {
    final kind = CourseApiService.stopKinds[slot]!;
    setState(() => _restoringSlot = slot);

    try {
      final stops = List.of(_course!.stops);
      final at = _insertAt(stops, slot);
      // 2026-11-24 버그 점검 M4: 넣을 자리의 시간대로 영업시간·요일을 본다
      // (전에는 시간대가 비어 '시작 시각의 정시'로 계산해서, 18:30 시작이면 다음 날로 보기도 했다)
      final times = _api.timeSlotsFor(_flowData, [for (final s in stops) s.category]..insert(at, slot));

      // 들어갈 자리의 앞 장소(맨 앞이면 만나는 곳) 근처에서 찾는다. 뒤 장소가 있으면 그곳까지도 걸어서 기준 안 (H2)
      final meeting =
          widget.data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
      final next = at < stops.length ? stops[at] : null;
      final found = await _api.findAlternative(
        widget.data,
        CourseStop(
          category: slot,
          timeRange: times[at],
          name: '',
          info: '',
          icon: kind.$2,
          color: kind.$3,
        ),
        {..._shownNames, ...stops.map((s) => s.name)},
        nearX: at == 0 ? meeting?.x : stops[at - 1].x,
        nearY: at == 0 ? meeting?.y : stops[at - 1].y,
        nextX: next?.x,
        nextY: next?.y,
      );
      if (!mounted) return;

      if (found == null) {
        _showMessage('걸어서 갈 수 있는 거리 안에서 $slot 장소를 찾지 못했어요');
        return;
      }

      _shownNames.add(found.name);
      _applyStops(stops..insert(at, found));
    } catch (e) {
      debugPrint('장소 넣기 실패: $e');
      if (mounted) {
        _showMessage(e is CourseSearchException ? _connectionMessage : '장소를 찾지 못했어요. 잠시 후 다시 시도해 주세요.');
      }
    } finally {
      if (mounted) setState(() => _restoringSlot = null);
    }
  }

  Future<CourseStop?> _openPlaceSheet({
    required CourseStop replacing,
    required Set<String> exclude,
  }) {
    return showPlaceSearchSheet(
      context,
      api: _api,
      data: widget.data,
      exclude: exclude,
      replacing: replacing,
    );
  }

  @override
  Widget build(BuildContext context) {
    // 2026-11-24 버그 점검 L10: 저장하는 동안에는 뒤로 가기를 막는다.
    // (저장은 되는데 안내가 없어서 다시 저장하면 같은 일정이 두 개가 됐다)
    // 2026-12-10 아이폰 웹: 왼쪽 끝을 밀면(사파리 뒤로 가기) 묻지 않고 결과 화면이 닫혀 설문으로 돌아가고 코스가 사라졌다.
    // 아직 일정에 등록하지 않은 코스가 보이면 뒤로 가기(스와이프·뒤로 버튼·안드로이드 뒤로 키)를 먼저 묻는다.
    // 등록·다시 추천·홈으로(X)는 Navigator.pop·popUntil·pushReplacement라 여기에 걸리지 않는다.
    final askBeforeLeave = !_editingSchedule && _course != null;
    return PopScope<Object?>(
      canPop: !_saving && !askBeforeLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_saving) {
          _showMessage('저장하는 중이에요. 잠시만 기다려 주세요');
        } else if (askBeforeLeave) {
          _confirmBack();
        }
      },
      child: FutureBuilder<RecommendedCourse?>(
        future: _courseFuture,
        builder: (context, snapshot) {
          // 되살린 화면은 코스가 이미 있어서 진행 화면을 한 번도 보여 주지 않는다
          final finished = snapshot.connectionState == ConnectionState.done;
          if (_course == null && (!finished || !_progressShown)) {
            // 분석 화면과 같은 진행 화면 (저장된 취향으로 바로 추천, 다시 추천에서)
            // 2026-12-11: 추천이 끝나면 100%까지 채우고 잠깐 보여 준 뒤 결과로 바꾼다 (전에는 100% 전에 바로 바뀌었다)
            return Scaffold(
              backgroundColor: AppColors.background,
              body: SafeArea(
                child: CourseProgressView(
                  step: finished ? CourseApiService.progressSteps.length : _progress,
                  onFull: () => Future<void>.delayed(const Duration(milliseconds: 450), () {
                    if (mounted && !_progressShown) setState(() => _progressShown = true);
                  }),
                ),
              ),
            );
          }

          // 처음 받은 추천을 편집용 상태로 옮긴다.
          _course ??= snapshot.data;
          final course = _course;

          if (course == null) {
            // 예외(연결 문제 등)와 결과 없음을 나눠 안내한다 (L5)
            return _buildFallbackScreen(context, failed: snapshot.hasError);
          }

          return _buildCourseScreen(context, course);
        },
      ),
    );
  }

  PreferredSizeWidget _appBar({List<Widget>? actions}) {
    return AppBar(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: true,
      leading: IconButton(
        icon: Icon(
          Icons.arrow_back_ios_new,
          size: 18,
          color: _saving ? AppColors.textTertiary : AppColors.textPrimary,
        ),
        // 저장하는 동안에는 뒤로 가지 않는다 (L10)
        onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
      ),
      title: Text(
        _editingSchedule ? widget.editTitle : '추천 코스',
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
      actions: [
        ...?actions,
        // 2026-11-24 버그 점검 M31: 결과 화면은 홈 위로 여러 단계가 쌓여 있어서 한 번에 홈으로 가는 닫기(X)
        if (!_editingSchedule)
          IconButton(
            tooltip: '홈으로',
            icon: Icon(
              Icons.close_rounded,
              color: _saving ? AppColors.textTertiary : AppColors.textPrimary,
            ),
            onPressed: _saving ? null : _goHome,
          ),
      ],
    );
  }

  /// 뒤로 가기 전에 묻는 창이 떠 있는지 (스와이프를 여러 번 해도 창이 겹치지 않게)
  bool _askingBack = false;

  /// 아직 등록하지 않은 코스에서 뒤로 가기: 나갈지 묻고, 나가면 이 화면만 닫는다 (2026-12-10)
  Future<void> _confirmBack() async {
    if (_askingBack) return;
    _askingBack = true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('이 코스를 저장하지 않고 나갈까요?'),
        content: const Text('아직 일정에 등록하지 않았어요.\n나가면 지금 코스는 사라지고 다시 만들어야 해요.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('계속 보기'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('나가기'),
          ),
        ],
      ),
    );
    _askingBack = false;
    if (leave != true || !mounted || _saving) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).pop();
  }

  /// 앱바 닫기(X): 흐름 화면을 모두 닫고 홈 탭으로. 아직 일정에 등록하지 않은 코스가 있으면 먼저 확인한다. (M31)
  Future<void> _goHome() async {
    if (_saving) return;
    if (_course != null) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('홈으로 갈까요?'),
          content: const Text('이 코스는 아직 일정에 등록하지 않았어요.\n홈으로 가면 지금 코스는 사라져요.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('계속 보기'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('홈으로'),
            ),
          ],
        ),
      );
      if (leave != true || !mounted || _saving) return;
    }
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).popUntil((route) => route.isFirst);
    HomeScreen.tabRequest.value = _homeTab;
  }

  /// 추천을 못 받았을 때. [failed]: 예외(연결 문제 등)로 실패했는지, 아니면 조건에 맞는 곳이 없었는지
  /// (2026-11-24 버그 점검 L5: 전에는 모두 "카카오 REST API 키 확인"으로 안내했다)
  Widget _buildFallbackScreen(BuildContext context, {required bool failed}) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: _appBar(),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                failed ? '장소를 불러오지 못했어요' : '조건에 맞는 곳을 찾지 못했어요',
                textAlign: TextAlign.center,
                style: AppText.title3,
              ),
              const SizedBox(height: 8),
              Text(
                failed
                    ? '인터넷 연결을 확인하고 다시 시도해 주세요.'
                    : '걷는 시간이나 코스 구성을 바꿔서 다시 찾아보세요.',
                textAlign: TextAlign.center,
                style: AppText.caption,
              ),
              const SizedBox(height: 20),
              PrimaryButton(
                label: failed ? '다시 시도' : '다시 찾기',
                onPressed: _retry,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 2026-12-07 카톡 코스 카드 (docs/specs/share.md): 일정에 등록하기 전에도 친구에게 보내 볼 수 있다.
  /// 카카오톡이 없으면 글(장소 링크 + 코스 보기 링크)로 보낸다. 사진·후기는 담지 않는다.
  Future<void> _shareCourse(RecommendedCourse course) async {
    final flow = _flowData;
    final window = WeatherService.windowOf(flow);
    String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    await CourseShareService.share(SharedCourse(
      title: _titleOf(course),
      date: flow.date,
      start: window == null ? '' : hm(window.$1),
      end: window == null ? '' : hm(window.$2),
      meeting: flow.meetingLocation?.displayName ?? '',
      stops: [
        for (final stop in course.stops)
          SharedStop(
            name: stop.name,
            category: stop.category,
            time: stop.timeRange.replaceAll(' ', ''),
            placeId: SharedStop.placeIdOf(stop.placeUrl),
            area: SharedStop.areaFromInfo(stop.info),
            lat: stop.y,
            lng: stop.x,
          ),
      ],
    ));
  }

  Widget _buildCourseScreen(
    BuildContext context,
    RecommendedCourse course,
  ) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: _appBar(actions: [
        if (!_editingSchedule)
          IconButton(
            tooltip: '카톡으로 보내기',
            icon: Icon(
              Icons.ios_share_rounded,
              size: 20,
              color: _saving ? AppColors.textTertiary : AppColors.textPrimary,
            ),
            onPressed: _saving ? null : () => _shareCourse(_course ?? course),
          ),
      ]),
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
                    if (!_editingSchedule) ...[
                      ScheduleSummaryCard(
                        summary: _when.summary,
                        subSummary: _when.subSummary(widget.data),
                        onEdit: _editDateTime,
                        // 2026-12-07 약속 시간 날씨 (docs/specs/weather.md). 16일보다 먼 약속·연결 문제면 보이지 않는다.
                        // 날짜·시간을 바꾸면 그 시간 날씨로 다시 받는다 (코스를 짤 때 받은 것은 30분 동안 모아 둔다)
                        // 2026-12-09 모임 대기실 가독성 C안처럼 큰 날씨 카드 대신 요약 상자 안 알약 한 줄 (누르면 시간별 예보)
                        footer: WeatherForWindow(
                          lat: _flowData.meetingLocation?.y,
                          lng: _flowData.meetingLocation?.x,
                          window: WeatherService.windowOf(_flowData),
                          padding: const EdgeInsets.only(top: 10),
                          compact: true,
                          onGray: true,
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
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

  /// 'AI가 이렇게 짠 이유' 띠 (2026-12-09, 모임 대기실 가독성 C안을 상황별에도). 누르면 이유마다 짧은 제목 + 원래 안내 문장,
  /// 맨 아래 '가기 전에 확인해 주세요'. 예전에는 코스 위 주황 상자에 안내가 여러 줄, 지난번 아쉬웠던 곳이 한 줄([관리]),
  /// 식사 장소 위에 알레르기 한 줄이 따로 있었다. [관리]는 창의 '지난번 아쉬웠던 곳 뺌' 줄에 있다.
  /// 이유·AI 한 줄 소개·주의가 하나도 없으면 띠를 그리지 않는다.
  Widget? _reasonBanner(RecommendedCourse course, List<CourseReason> reasons, List<CourseReason> cautions) {
    if (!SoloCourseReasons.hasAny(course, reasons, cautions)) return null;
    final preview = SoloCourseReasons.preview(course, reasons);
    // 이유도 AI 소개도 없이 주의만 있으면 '가기 전에 확인해 주세요' 띠 (이유라고 하지 않는다)
    final onlyCautions = preview.isEmpty;
    final title = onlyCautions ? GroupCourseReasons.cautionTitle : SoloCourseReasons.titleFor(course);
    return CourseReasonBanner(
      title: title,
      preview: onlyCautions ? cautions.map((c) => c.title).toSet().take(2).join(' · ') : preview,
      icon: onlyCautions
          ? Icons.error_outline_rounded
          : course.aiGenerated
              ? Icons.auto_awesome
              : Icons.info_outline_rounded,
      onTap: () => showCourseReasonsSheet(
        context,
        title: title,
        summary: course.summary,
        reasons: reasons,
        cautions: cautions,
        onAction: (reason) {
          if (reason.kind == CourseReasonKind.skipped) {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VisitedPlacesScreen()));
          }
        },
      ),
    );
  }

  void _openPlace(RecommendedCourse course, int i) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlaceDetailScreen(
            stop: course.stops[i],
            index: i,
            reviewContext: ReviewContext.fromFlow(widget.data),
          ),
        ),
      );

  /// 코스 이름(바로 등록할 때, 누르면 고친다) + [편집] / 타임라인(만나는 곳 → 장소 → 도보 줄).
  /// 평소엔 코스 확인 화면과 같은 카드라 3곳이 거의 한 화면에 보이고, 편집 중엔 카드마다 고치는 버튼이 붙는다.
  Widget _buildCourseCard(RecommendedCourse course) {
    // 2026-12-09 모임 대기실 가독성 C안을 상황별에도: 안내는 'AI가 이렇게 짠 이유' 띠 하나로, 주의는 장소 카드 배지로
    final reasons = SoloCourseReasons.reasonsOf(course);
    final cautions = SoloCourseReasons.cautionsOf(course, dietary: CourseApiService.needsDietaryNotice(widget.data));
    final badges = SoloCourseReasons.badgesFor(course.stops, reasons, cautions);
    // 편집 중에는 띠를 숨긴다 (칸 칩·고치는 버튼만)
    final banner = _editingSchedule || _editing ? null : _reasonBanner(course, reasons, cautions);
    final walks = _walksFor(course.stops);
    final rides = _ridesOf(course.stops);
    final mode = widget.data.transportMode;
    // 다른 동네 가게(1번)까지 탈것으로 가면 '○○에서 만나요' 줄 + 탈것 줄로 시작한다 (2026-12-09 시안 '④ 추천 코스')
    final startRide = _startRideOf(course.stops);
    final meeting = _flowData.meetingLocation;
    final carCourse = mode == TransportMode.car && course.stops.isNotEmpty && course.stops.first.hasCoordinate;
    // 자차 코스는 만나는 곳 대신 1번 근처 주차장에서 시작한다 (시안 '추천 결과 · 자차')
    final car = carCourse && !startRide;
    final startMinutes = car || startRide ? null : _startWalkMinutes(course);
    final firstWalk = rides.indexOf(false);

    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 방장이 모두의 코스를 고칠 때: 저장하면 친구 일정도 바뀐다는 회색 안내 (2026-12-08 B안)
          if (_editingSchedule && (widget.editNote ?? '').isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(Icons.group_outlined, size: 16, color: AppColors.textSecondary),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(widget.editNote!, style: AppText.caption)),
                ],
              ),
            ),
          // AI가 짠 코스면 제목 위에 작은 주황 글자
          if (!_editingSchedule && course.aiGenerated)
            const Padding(
              padding: EdgeInsets.only(bottom: 2),
              child: Text(
                'AI 맞춤 코스',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (_editingSchedule)
                const Expanded(child: Text('코스 순서', style: AppText.title3))
              else
                Expanded(
                  child: InlineTitle(
                    title: _titleOf(course),
                    style: AppText.title2,
                    onSaved: (title) async => setState(() => _title = title),
                  ),
                ),
              const SizedBox(width: 8),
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
                  textStyle: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 14, fontWeight: FontWeight.w600),
                ),
                child: Text(_editing ? '완료' : '편집'),
              ),
            ],
          ),
          // 탈것 구간이 있는 코스만: '걷기 13분' · '지하철 1번 · 13분' (자차는 '주차 2번'도)
          if (rides.contains(true) || startRide)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: CourseMoveChips(
                mode: mode,
                stops: course.stops,
                rides: rides,
                walks: walks,
                startMinutes: startMinutes,
                date: _flowData.date,
                startFrom: startRide && meeting != null ? (meeting.x, meeting.y) : null,
                startDepartAt: RideLegs.meetAt(_flowData),
              ),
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
          // 혼자 코스(바로 등록·일정 고치기)는 모임처럼 AI에게 말로도 고칠 수 있다 (2026-12-11, 12/07 보류분 살림).
          // 편집을 누르지 않아도 제목 아래에 늘 보인다. 모임 수정 요청은 따로 채팅 화면이 있다.
          if (widget.onSave == null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _AiChatButton(onPressed: _busy ? null : () => _openChatEdit(course)),
            ),
          // 음식 제한을 고른 경우의 알레르기 한 줄은 2026-12-09부터 띠 창의 '가기 전에 확인해 주세요'와 먹는 곳 배지로 옮겼다
          if (banner != null) ...[
            const SizedBox(height: 12),
            banner,
          ],
          const SizedBox(height: 14),
          // 1번이 만나는 곳에서 떨어져 있으면 (예: 홈 행사로 만든 코스) 가는 길을 먼저 알려 준다.
          // 걷는 시간이 이 약속에서 고른 시간(walkLimit)을 넘으면 '조금 멀어요', 30분이 넘으면 버스·택시를 권한다.
          if (startRide && meeting != null) ...[
            CourseMeetRow(place: meeting.displayName, time: _clock(_flowData.startTime)),
            RideRow.start(
              mode: mode,
              from: (meeting.x, meeting.y),
              to: course.stops.first,
              departAt: RideLegs.meetAt(_flowData),
            ),
          ] else if (car)
            CarStartRow(first: course.stops.first)
          else if (startMinutes != null)
            CourseStartRow(minutes: startMinutes, limit: widget.data.walkLimit),
          for (int i = 0; i < course.stops.length; i++) ...[
            CourseStopTile(
              // 확인한 정보 줄(가격대·블로그 글 수 등)은 카드가 복잡해져서 이 화면에서는 보여 주지 않는다 (2026-11-24)
              index: i,
              stop: course.stops[i],
              lineAbove: i > 0 || startMinutes != null || car || startRide,
              isLast: i == course.stops.length - 1,
              busy: _replacingIndex == i,
              badges: i < badges.length ? badges[i] : const [],
              onTap: () => _openPlace(course, i),
              footer: _editing ? _editActions(i) : null,
            ),
            if (i < course.stops.length - 1)
              if (i < rides.length && rides[i])
                RideRow(
                  mode: mode,
                  from: course.stops[i],
                  to: course.stops[i + 1],
                  toNumber: i + 2,
                  departAt: RideLegService.departAt(_flowData.date, course.stops[i].timeRange),
                  carStart: car ? course.stops.first : null,
                )
              else
                WalkRow(
                  walk: i < walks.length ? walks[i] : null,
                  limit: widget.data.walkLimit,
                  note: carCourse && i == firstWalk ? '차는 주차장에 두고 걸어요' : '',
                ),
          ],
          // 가게 정보(카카오맵)를 보여 줄 때는 출처를 함께 표시한다.
          if (course.stops.any((s) => s.rating != null || s.photoUrl.isNotEmpty))
            const Padding(
              padding: EdgeInsets.only(top: 10, bottom: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '사진·평점 출처: 카카오맵',
                  style: TextStyle(fontSize: 11, color: AppColors.textTertiary),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// '12:00'
  static String _clock(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// 편집 중 카드 아래 버튼: [다시 추천] [직접 찾기] [삭제]
  Widget _editActions(int i) {
    return Row(
      children: [
        _EditAction(
          icon: Icons.refresh_rounded,
          label: '다시 추천',
          color: AppColors.textPrimary,
          onPressed: !_busy ? () => _replaceStop(i) : null,
        ),
        const SizedBox(width: 6),
        _EditAction(
          icon: Icons.search_rounded,
          label: '직접 찾기',
          color: AppColors.textPrimary,
          onPressed: !_busy ? () => _searchReplaceStop(i) : null,
        ),
        const SizedBox(width: 6),
        _EditAction(
          icon: Icons.delete_outline_rounded,
          label: '삭제',
          color: AppColors.danger,
          onPressed: !_busy ? () => _removeStop(i) : null,
        ),
      ],
    );
  }

  /// 코스 구성 칩: 지금 코스의 칸(끌어서 순서 변경, ×로 빼기) + 빠진 칸(흐린 칩, 누르면 다시 넣기)
  /// 코스는 최대 3곳이라 3곳이면 넣을 칩은 안 보인다. 술집은 '술자리'를 피하는 약속이면 넣지 않는다.
  Widget _buildCompositionChips(RecommendedCourse course) {
    final stops = course.stops;
    final present = stops.map((s) => CourseApiService.slotOf(s.category)).toSet();
    final missing = stops.length >= CourseApiService.maxStops
        ? const <String>[]
        : CourseApiService.allSlots
            .where((slot) => !present.contains(slot))
            .where((slot) => !(slot == '술집' && widget.data.avoidFactors.contains('술자리')))
            .toList();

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
                onTap: !_busy ? () => _chooseHowToAdd(slot) : null,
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
                label: _saving
                    ? (widget.onSave != null ? '보내는 중...' : '저장하는 중...')
                    : widget.saveLabel,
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
              // 저장하는 동안에는 화면을 바꾸지 않는다 (L10)
              onPressed: _saving
                  ? null
                  : () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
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
              label: _saving ? '등록하는 중...' : '이 코스로 일정 등록',
              success: true,
              onPressed: _saving || _busy ? null : () => _register(course),
            ),
          ),
        ],
      ),
    );
  }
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

/// 코스 제목 아래: AI와 대화로 코스 다듬기 (AI 색 연한 바탕)
class _AiChatButton extends StatelessWidget {
  final VoidCallback? onPressed;

  const _AiChatButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.auto_awesome, size: 18),
        label: const Text('AI와 대화로 코스 다듬기'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.ai,
          backgroundColor: AppColors.aiSoft,
          side: BorderSide.none,
          minimumSize: const Size.fromHeight(44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: AppText.label.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// 장소 검색 시트('직접 찾기')를 연다. 고른 장소를 돌려준다 (닫으면 null).
/// 추천 코스 편집과 같은 코스로 다시 가기 화면(course_reuse_screen.dart)이 함께 쓴다.
Future<CourseStop?> showPlaceSearchSheet(
  BuildContext context, {
  required CourseApiService api,
  required CourseFlowData data,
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
      api: api,
      data: data,
      exclude: exclude,
      replacing: replacing,
    ),
  );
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

  /// 고른 칩이 활동 대분류(놀이·운동 등)일 때 그 아래 줄에서 고른 하위 (2026-12-03 활동 세분화 A안: 그 자리에서 펼치기)
  String? _subKind;
  List<KakaoPlace> _results = [];
  bool _loading = false;
  String? _error;

  /// 마지막으로 시작한 검색 번호. 늦게 온 앞 검색의 결과는 버린다. (2026-11-24 버그 점검 M12)
  int _request = 0;

  /// 사용자가 검색창으로 직접 검색을 시작했는지 (그 뒤에는 칩 자동 검색을 하지 않는다)
  bool _typed = false;

  /// 장소를 고르는 중 (사진·평점을 붙이는 동안). 검색 로딩(_loading)과 따로 둬서 두 번 고르거나 두 번 닫히지 않게 한다.
  bool _picking = false;

  String get _slot => CourseApiService.slotOf(widget.replacing.category);

  /// 설문에서 고른 활동·음식·카페 종류 칩을 앞에, 기본 칩을 뒤에 (M11)
  List<(String, List<String>, String)> get _kinds => [
        ...CourseApiService.editSearchKinds(_slot, widget.data),
        // 아이와 함께일 때만 카페 칸에 키즈카페
        if (_slot == '카페' && CourseApiService.withKids(widget.data))
          ('키즈카페', ['키즈카페'], '카페'),
      ];

  /// 고른 칩이 활동 대분류면 그 하위들 (아래 줄에 펼친다. 대분류가 아니거나 다른 칸이면 빈 목록)
  List<ActivityKind> get _subKinds {
    final i = _kindIndex;
    if (_slot != '활동' || i == null || i >= _kinds.length) return const [];
    final label = _kinds[i].$1;
    if (!ActivityCatalog.isGroup(label)) return const [];
    final who = widget.data.withWhom;
    return [for (final k in ActivityCatalog.groupOf(label)!.kinds) if (k.suits(who)) k];
  }

  @override
  void initState() {
    super.initState();
    // 첫 칩(설문에서 고른 것이 있으면 그것)으로 후보를 먼저 보여 준다 (M11).
    // 그사이 사용자가 직접 검색을 시작했으면 자동 검색은 하지 않는다 (M12).
    if (_kinds.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _typed || _picking) return;
        _selectKind(0);
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// [queries]로 찾는다. 이 검색을 시작한 뒤 다른 검색이 시작됐으면 결과를 버린다 (M12: 늦게 끝난 칩 검색이 직접 검색 결과를 덮었다)
  Future<void> _load(List<String> queries) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _results = [];
    });

    try {
      final places = await widget.api.searchForEdit(widget.data, queries);
      if (!mounted || request != _request) return;
      setState(() {
        _results = places
            .where((p) => !widget.exclude.contains(p.name))
            // 만화카페(쉼)를 골랐으면 활동 칸에 만화카페도 (2026-12-03 활동 세분화: 예전 '독서' 칩 대신)
            .where((p) => CourseApiService.fitsSlot(p, _slot,
                allowReadingCafe: ActivityCatalog.allowsReadingCafe(widget.data.activities)))
            .take(10)
            .toList();
        if (_results.isEmpty) {
          _error = '근처에서 $_slot 장소를 찾지 못했어요.\n다른 말로 검색해 보세요.';
        }
      });
    } catch (e) {
      debugPrint('직접 찾기 검색 실패: $e');
      if (mounted && request == _request) {
        setState(() => _error = '검색하지 못했어요.\n인터넷 연결을 확인하고 다시 시도해 주세요.');
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _selectKind(int index) {
    if (_picking) return;
    _searchController.clear();
    setState(() {
      _kindIndex = index;
      _subKind = null;
    });
    _load(_kinds[index].$2);
  }

  /// 대분류 칩 아래 줄의 하위를 골랐을 때: 그 하위의 검색어로 찾는다 (한 번 더 누르면 대분류 전체로)
  void _selectSubKind(ActivityKind kind) {
    if (_picking || _kindIndex == null) return;
    _searchController.clear();
    final again = _subKind == kind.label;
    setState(() => _subKind = again ? null : kind.label);
    _load(again ? _kinds[_kindIndex!].$2 : kind.queries);
  }

  /// 짧은 말은 그대로, "조용하고 창가 자리 있는 카페" 같은 문장은 AI가 이 칸의 검색어로 바꿔서 찾는다.
  Future<void> _search([String? text]) async {
    if (_picking) return;
    final query = (text ?? _searchController.text).trim();
    if (query.isEmpty) return;
    if (text != null) _searchController.text = text;
    FocusScope.of(context).unfocus();
    // 직접 검색을 시작했으니 앞서 시작한 칩 검색의 결과가 늦게 와도 덮지 않게 번호를 올린다 (M12)
    _typed = true;
    final request = ++_request;
    setState(() {
      _kindIndex = null;
      _subKind = null;
      _loading = true;
      _error = null;
      _results = [];
    });
    final queries = await widget.api.queriesForSearch(_slot, query);
    // 검색어를 바꾸는 사이 다른 검색(칩·새 검색어)을 시작했으면 이 검색은 그만둔다
    if (!mounted || request != _request) return;
    _load(queries);
  }

  Future<void> _pick(KakaoPlace place) async {
    if (_picking) return;
    final category = CourseApiService.categoryFor(place, _slot);
    final kind = CourseApiService.stopKinds[category]!;

    // 사진·평점을 붙이는 동안 잠깐 로딩을 보여 준다. 고르기 잠금은 풀지 않는다 (시트가 두 번 닫히지 않게, M12)
    setState(() => _picking = true);
    CourseStop stop;
    try {
      stop = await widget.api.toCourseStopWithInfo(
        place,
        category: category,
        icon: kind.$2,
        color: kind.$3,
      );
    } catch (e) {
      // 사진·평점을 못 붙여도 고른 곳은 넣는다
      debugPrint('직접 찾기 장소 정보 붙이기 실패: $e');
      stop = widget.api.toCourseStop(place, category: category, timeRange: '', icon: kind.$2, color: kind.$3);
    }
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
                  // 빠진 칸에 새로 넣을 때는 바꿀 장소가 없다
                  replacing.name.isEmpty ? '$_slot 칸에 넣을 곳 찾기' : '$_slot 칸에서 찾기',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  replacing.name.isEmpty ? '고른 곳을 코스에 넣어요' : '지금: ${replacing.name}',
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _searchController,
                  enabled: !_picking,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    hintText: switch (_slot) {
                      '식사' => '가고 싶은 곳을 입력해 보세요 (예: 파스타, 국밥)',
                      '카페' => '가고 싶은 곳을 입력해 보세요 (예: 조용한 카페)',
                      '술집' => '가고 싶은 곳을 입력해 보세요 (예: 이자카야, 와인바)',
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
                        onSelected: _picking ? null : (_) => _selectKind(i),
                      ),
                  ],
                ),
                // 고른 칩이 활동 대분류면 하위를 한 줄로 펼친다 (옆으로 밀어서 보기)
                if (_subKinds case final subs when subs.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      key: const ValueKey('search-sub-kinds'),
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final k in subs)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(k.label),
                              selected: _subKind == k.label,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              selectedColor: AppColors.primarySoft,
                              backgroundColor: AppColors.surface,
                              labelStyle: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _subKind == k.label ? AppColors.primary : AppColors.textSecondary,
                              ),
                              side: BorderSide(
                                color: _subKind == k.label ? AppColors.primary : AppColors.chipBorder,
                              ),
                              onSelected: _picking ? null : (_) => _selectSubKind(k),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Expanded(
                  child: _loading || _picking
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
                                  onTap: _picking ? null : () => _pick(place),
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
