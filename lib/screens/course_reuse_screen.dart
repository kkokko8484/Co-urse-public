import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/models.dart';
import '../models/transport.dart';
import '../models/visit.dart';
import '../services/course_api_service.dart';
import '../services/ride_leg_service.dart';
import '../services/course_title.dart';
import '../services/firestore_service.dart';
import '../services/google_places_service.dart';
import '../services/place_info_service.dart';
import '../services/visit_service.dart';
import '../utils/kst.dart';
import '../widgets/course_timeline.dart';
import '../widgets/month_calendar.dart';
import '../widgets/schedule_save.dart';
import '../widgets/visit_widgets.dart';
import '../widgets/wheel_time_picker.dart';
import 'api_course_recommend_screen.dart' show showPlaceSearchSheet;

/// 좋았던 코스로 다시 가기 (2026-12-03 시안 5·6·7번)
/// 1. [startCourseReuse]: 홈·일정·마이 › 다녀온 곳에서 '이 코스로 다시 가기'를 누르면
/// 2. [showReuseWhenSheet]: '언제 다시 갈까요?' 날짜·시작 시간을 고르고 (함께 보낼 시간은 지난번과 같다)
/// 3. [CourseReuseScreen]: 장소마다 그날 영업하는지 다시 보고, 쉬는 곳은 비슷한 곳·직접 찾기·빼기로 고쳐 새 일정으로 저장한다.
/// 지난 일정은 그대로 두고 새 코스·새 일정을 만든다. 모임 코스였어도 다시 갈 때는 내 혼자 코스로 저장한다.
Future<void> startCourseReuse(BuildContext context, SavedScheduleRecord record) async {
  if (record.stops.isEmpty) return;
  final now = Kst.now();
  final startMinutes = SavedCoursePlace.clockMinutes(record.startTime) ?? 18 * 60;
  final minutes = VisitRules.durationOf(record.startTime, record.endTime);
  final first = ScheduleWhen(
    date: VisitRules.defaultReuseDate(record.date, now, startMinutes: startMinutes),
    startTime: TimeOfDay(hour: startMinutes ~/ 60, minute: startMinutes % 60),
    durationHours: (minutes / 60).round().clamp(1, 12),
    durationMinutes: minutes,
  );
  final when = await showReuseWhenSheet(context, record: record, current: first);
  if (when == null || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => CourseReuseScreen(record: record, when: when)),
  );
}

/// '언제 다시 갈까요?' 날짜·시작 시간을 고르는 아래 창 (시안 6번). 닫으면 null.
/// [names]: 지금 코스의 장소 이름 (다시 확인 화면에서 장소를 바꾼 뒤 [바꾸기]로 열 때). 없으면 지난 일정 그대로.
Future<ScheduleWhen?> showReuseWhenSheet(
  BuildContext context, {
  required SavedScheduleRecord record,
  required ScheduleWhen current,
  List<String>? names,
}) {
  return showModalBottomSheet<ScheduleWhen>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (_) => _ReuseWhenSheet(
      record: record,
      current: current,
      names: names ?? [for (final s in record.stops) s.name],
    ),
  );
}

class _ReuseWhenSheet extends StatefulWidget {
  final SavedScheduleRecord record;
  final ScheduleWhen current;
  final List<String> names;

  const _ReuseWhenSheet({required this.record, required this.current, required this.names});

  @override
  State<_ReuseWhenSheet> createState() => _ReuseWhenSheetState();
}

class _ReuseWhenSheetState extends State<_ReuseWhenSheet> {
  late DateTime _date =
      widget.current.date.isBefore(ScheduleWhen.today) ? ScheduleWhen.today : widget.current.date;
  late TimeOfDay _time = widget.current.startTime;
  String? _problem;

  bool get _sameAsBefore =>
      SavedCoursePlace.clockMinutes(widget.record.startTime) == _time.hour * 60 + _time.minute;

  Future<void> _pickTime() async {
    final picked = await showWheelTimePicker(
      context: context,
      initialTime: _time,
      title: '시작 시간',
      date: _date,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _time = picked;
      _problem = null;
    });
  }

  void _confirm() {
    final picked = widget.current.copyWith(date: _date, startTime: _time);
    if (picked.startAt.isBefore(Kst.now())) {
      setState(() => _problem = '이미 지난 시간이에요. 다른 날짜나 시간을 골라 주세요.');
      return;
    }
    Navigator.of(context).pop(picked);
  }

  @override
  Widget build(BuildContext context) {
    final dateLabel = VisitRules.dateLabel(_date);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('언제 다시 갈까요?', style: AppText.title2),
            const SizedBox(height: 4),
            Text(
              '같은 코스로 새 일정을 만들어요. ${VisitRules.shortDate(widget.record.date)} 일정은 그대로 남아요.',
              style: AppText.caption,
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  const Icon(Icons.route_rounded, size: 16, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      VisitRules.route(widget.names),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            MonthCalendar(
              selectedDate: _date,
              firstDate: ScheduleWhen.today,
              onSelected: (d) => setState(() {
                _date = d;
                _problem = null;
              }),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _WhenBox(
                    label: '시작 시간',
                    note: _sameAsBefore ? '지난번과 같아요' : null,
                    value: readableTime(_time),
                    onTap: _pickTime,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _WhenBox(
                    label: '함께 보낼 시간',
                    value: VisitRules.durationLabel(widget.current.totalMinutes),
                  ),
                ),
              ],
            ),
            if (_problem != null) ...[
              const SizedBox(height: 8),
              Text(_problem!, style: AppText.caption.copyWith(color: AppColors.danger)),
            ],
            const SizedBox(height: 14),
            const Row(
              children: [
                Icon(Icons.storefront_outlined, size: 16, color: AppColors.textSecondary),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '장소마다 그날 문을 여는지 다시 확인해요',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                onPressed: _confirm,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                  textStyle: AppText.headline,
                ),
                child: Text('$dateLabel${VisitRules.ro(dateLabel)} 다시 확인하기'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WhenBox extends StatelessWidget {
  final String label;
  final String? note;
  final String value;
  final VoidCallback? onTap;

  const _WhenBox({required this.label, this.note, required this.value, this.onTap});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.lg);
    return Material(
      color: AppColors.surface,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // '시작 시간 · 지난번과 같아요'가 칸보다 길면 자르지 않고 조금 줄인다
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        note == null ? label : '$label · $note',
                        maxLines: 1,
                        style: const TextStyle(fontSize: 12, color: AppColors.textTertiary),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                  ],
                ),
              ),
              if (onTap != null) const Icon(Icons.expand_more_rounded, size: 20, color: AppColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// 다시 확인 화면의 장소 한 곳
class _ReuseStop {
  _ReuseStop({required this.stop, required this.address, this.verdict, this.replaced = false});

  /// 지금 날짜·시각에 맞춘 장소
  CourseStop stop;

  /// 이름 + 주소로 Google 정보를 찾을 때 쓰는 주소·동네 (바꿔 넣은 곳은 빈 글자)
  final String address;

  /// 지난번에 남긴 후기 (바꿔 넣은 곳은 null)
  final PlaceVerdict? verdict;

  /// 이 화면에서 바꿔 넣은 곳인지
  final bool replaced;

  /// 영업시간을 확인했는지 (확인 중이면 false)
  bool checked = false;
  GooglePlace? info;
}

const PlaceDetail _noDetail = PlaceDetail(
  category: '',
  rating: 0,
  reviewCount: 0,
  description: '',
  hours: '',
  menu: '',
  priceRange: '',
  facility: '',
  icon: Icons.place,
  color: AppColors.primary,
);

/// 같은 코스로 다시 가기: 새 날짜로 장소마다 영업을 다시 확인하고 새 일정으로 저장 (시안 7번)
class CourseReuseScreen extends StatefulWidget {
  final SavedScheduleRecord record;
  final ScheduleWhen when;

  /// 영업시간 조회 (시험에서 바꿔 끼운다. 없으면 기본)
  final PlaceInfoService? placeInfo;

  const CourseReuseScreen({super.key, required this.record, required this.when, this.placeInfo});

  @override
  State<CourseReuseScreen> createState() => _CourseReuseScreenState();
}

class _CourseReuseScreenState extends State<CourseReuseScreen> {
  final CourseApiService _api = CourseApiService();
  late final PlaceInfoService _placeInfo = widget.placeInfo ?? PlaceInfoService();

  late ScheduleWhen _when = widget.when;
  late final List<_ReuseStop> _stops = _initialStops();

  /// 코스를 만들 때의 설문 답 (비슷한 곳 추천에 쓴다). 불러오기 전에는 일정에 남은 정보로 채운다.
  late CourseFlowData _data = _fallbackData(widget.record);

  /// 비슷한 곳을 찾는 중인 장소
  int? _busyIndex;
  bool _saving = false;

  /// '비슷한 곳 추천'에 이미 나온 곳은 다시 나오지 않게
  final Set<String> _shownNames = {};

  List<WalkInfo?> _walks = [];
  int _walkRequest = 0;

  bool get _busy => _busyIndex != null || _saving;

  /// 날짜·시각을 반영한 약속 정보
  CourseFlowData get _flowData => _when.applyTo(_data);

  @override
  void initState() {
    super.initState();
    _shownNames.addAll(_stops.map((s) => s.stop.name));
    _walks = WalkInfo.estimateAll([for (final s in _stops) s.stop]);
    _routeWalks();
    for (final s in _stops) {
      _check(s);
    }
    _loadFlow();
  }

  List<_ReuseStop> _initialStops() {
    final record = widget.record;
    final shift = SavedCoursePlace.minutesBetweenClocks(record.startTime, widget.when.startText);
    return [
      for (final p in record.stops)
        _ReuseStop(
          stop: () {
            final kind = CourseApiService.stopKinds[p.category];
            return CourseStop(
              category: p.category,
              timeRange: SavedCoursePlace.shiftTimeRange(p.timeRange, shift),
              name: p.name,
              info: p.info,
              icon: kind?.$2 ?? Icons.place_rounded,
              color: kind?.$3 ?? AppColors.primary,
              x: p.x,
              y: p.y,
              placeUrl: p.placeUrl,
              reason: p.reason,
              googlePlaceId: p.googlePlaceId,
            );
          }(),
          address: p.location,
          verdict: record.visit.placeVerdict(VisitPlaceKey.of(name: p.name, placeUrl: p.placeUrl)),
        ),
    ];
  }

  /// 설문 답을 불러오기 전(또는 못 불러왔을 때) 쓰는 약속 정보: 일정에 남은 누구와·상황·만날 곳
  static CourseFlowData _fallbackData(SavedScheduleRecord record) {
    final context = record.reviewContext;
    final data = CourseFlowData(mode: FlowMode.solo)
      ..situation = context.situation
      ..meetingLocation = record.meetingLocation
      ..transportMode = record.transportMode;
    data.withWhom.addAll(context.withWhom.where((w) => w != '단체 모임'));
    data.conditions.addAll(context.conditions);
    data.priorities.addAll(context.priorities);
    data.avoidFactors.addAll(context.avoidFactors);
    return data;
  }

  /// 불러온 설문 답을 내 혼자 코스로 옮긴다 (모임 코스였어도 다시 갈 때는 내 일정)
  static CourseFlowData _soloCopy(CourseFlowData d, SavedScheduleRecord record) {
    final copy = CourseFlowData(mode: FlowMode.solo)
      ..situation = d.situation
      ..withWhomNote = d.withWhomNote
      ..situationNote = d.situationNote
      ..budget = d.budget
      ..cafeKind = d.cafeKind
      ..dietaryNote = d.dietaryNote
      ..maxWalkMinutes = d.maxWalkMinutes
      ..transportMode = d.transportMode
      ..reachRange = d.reachRange
      ..meetingLocation = d.meetingLocation ?? record.meetingLocation;
    copy.withWhom.addAll(d.withWhom.isNotEmpty ? d.withWhom : record.reviewContext.withWhom.where((w) => w != '단체 모임'));
    copy.courseSlots.addAll(d.courseSlots);
    copy.foodTypes.addAll(d.foodTypes);
    copy.conditions.addAll(d.conditions);
    copy.activities.addAll(d.activities);
    copy.priorities.addAll(d.priorities);
    copy.avoidFactors.addAll(d.avoidFactors);
    copy.dietaryRestrictions.addAll(d.dietaryRestrictions);
    copy.strictDietary.addAll(d.strictDietary);
    return copy;
  }

  Future<void> _loadFlow() async {
    if (widget.record.courseId.isEmpty) return;
    try {
      final loaded = await FirestoreService().loadCourseFlowData(widget.record.courseId);
      if (!mounted) return;
      setState(() => _data = _soloCopy(loaded, widget.record));
    } catch (e) {
      // 나간 모임의 코스처럼 읽을 수 없으면 일정에 남은 정보로 그대로 간다
      debugPrint('다시 가기: 코스 설문 불러오기 실패 $e');
    }
  }

  /// 장소의 Google 정보(영업시간)를 불러온다. 날짜를 바꾸면 다시 부르지 않고 이 정보로 다시 본다.
  Future<void> _check(_ReuseStop s) async {
    GooglePlace? info;
    try {
      info = await _placeInfo.lookupStopResolving(s.stop, address: s.address);
    } catch (e) {
      debugPrint('다시 가기: 영업시간 확인 실패 (${s.stop.name}) $e');
    }
    if (!mounted) return;
    setState(() {
      s.info = info;
      s.checked = true;
    });
  }

  /// 구간마다(i → i+1) 탈것 구간인지: 탈것을 고른 코스에서 걸어서 기준이 넘는 구간 (2026-12-05 이동 수단)
  List<bool> get _rides =>
      RideLegService.ridesOf([for (final s in _stops) s.stop], _data.transportMode, _data.walkLimit);

  void _routeWalks() {
    final stops = [for (final s in _stops) s.stop];
    final request = ++_walkRequest;
    // 탈것 구간은 걷지 않으니 TMAP을 부르지 않는다
    WalkInfo.routeAll(stops, _walks, skip: _rides).then((routes) {
      if (mounted && request == _walkRequest) setState(() => _walks = routes);
    }, onError: (Object e) => debugPrint('다시 가기: 도보 경로 실패 $e'));
  }

  /// 장소가 바뀌면 도보 줄을 다시 계산한다
  void _refreshWalks() {
    setState(() => _walks = WalkInfo.estimateAll([for (final s in _stops) s.stop]));
    _routeWalks();
  }

  DateTime _visitAt(CourseStop stop) => _when.startAt.add(
        Duration(minutes: SavedCoursePlace.minutesBetweenClocks(_when.startText, stop.timeRange)),
      );

  /// 그날 그 시간에 여는지 (확인 중이면 null)
  ReuseOpenStatus? _statusOf(_ReuseStop s) => s.checked
      ? ReuseOpenStatus.of(s.info, _visitAt(s.stop), CourseApiService.stayMinutesOf(s.stop.timeRange))
      : null;

  bool _isBad(_ReuseStop s) => !s.replaced && s.verdict == PlaceVerdict.bad;

  void _showMessage(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: Duration(seconds: action == null ? 2 : 4),
          action: action,
          // Flutter 3.41은 버튼이 있으면 기본으로 계속 떠 있어서 시간이 지나면 닫히게 한다 (버그 점검 M8)
          persist: false,
        ),
      );
  }

  Future<void> _changeWhen() async {
    if (_busy) return;
    final changed = await showReuseWhenSheet(
      context,
      record: widget.record,
      current: _when,
      names: [for (final s in _stops) s.stop.name],
    );
    if (changed == null || !mounted) return;
    final shift = SavedCoursePlace.minutesBetweenClocks(_when.startText, changed.startText);
    setState(() {
      _when = changed;
      for (final s in _stops) {
        s.stop = s.stop.withTimeRange(SavedCoursePlace.shiftTimeRange(s.stop.timeRange, shift));
      }
    });
  }

  /// [index] 자리를 [found]로 바꾼다. 시간대는 원래 자리 그대로.
  void _replace(int index, CourseStop found) {
    final old = _stops[index];
    final next = _ReuseStop(
      stop: found.withTimeRange(old.stop.timeRange),
      address: '',
      replaced: true,
    );
    setState(() => _stops[index] = next);
    _check(next);
    _refreshWalks();
    _showMessage('${old.stop.name} 대신 ${found.name}(으)로 바꿨어요');
  }

  /// 비슷한 곳 추천: 앞 장소(1번이면 만나는 곳) 근처에서 같은 칸의 다른 곳을 찾는다. 다음 장소까지도 걸어서 기준 안.
  /// 지난번 아쉬웠던 곳은 추천 엔진이 뺀다 (혼자 코스).
  Future<void> _suggest(int index) async {
    if (_busy) return;
    final stops = [for (final s in _stops) s.stop];
    final current = stops[index];
    final data = _flowData;
    final meeting = data.meetingLocation ?? CourseApiServiceLocation.selectedLocation;
    final next = index + 1 < stops.length ? stops[index + 1] : null;
    setState(() => _busyIndex = index);
    try {
      final found = await _api.findAlternative(
        data,
        current,
        {..._shownNames, ...stops.map((s) => s.name)},
        nearX: index == 0 ? meeting?.x : stops[index - 1].x,
        nearY: index == 0 ? meeting?.y : stops[index - 1].y,
        nextX: next?.x,
        nextY: next?.y,
      );
      if (!mounted) return;
      if (found == null) {
        _showMessage('걸어서 갈 수 있는 거리 안에서 다른 ${current.category} 장소를 찾지 못했어요');
        return;
      }
      _shownNames.add(found.name);
      setState(() => _busyIndex = null);
      _replace(index, found);
    } catch (e) {
      debugPrint('다시 가기: 비슷한 곳 찾기 실패 $e');
      if (mounted) {
        _showMessage(e is CourseSearchException
            ? '연결이 불안정해서 장소를 찾지 못했어요. 인터넷 연결을 확인해 주세요'
            : '다른 장소를 찾지 못했어요. 잠시 후 다시 시도해 주세요.');
      }
    } finally {
      if (mounted && _busyIndex == index) setState(() => _busyIndex = null);
    }
  }

  Future<void> _search(int index) async {
    if (_busy) return;
    final picked = await showPlaceSearchSheet(
      context,
      api: _api,
      data: _flowData,
      replacing: _stops[index].stop,
      exclude: _stops.map((s) => s.stop.name).toSet(),
    );
    if (picked == null || !mounted || index >= _stops.length) return;
    _shownNames.add(picked.name);
    _replace(index, picked);
  }

  void _remove(int index) {
    if (_busy) return;
    if (_stops.length <= 1) {
      _showMessage('코스에는 최소 한 곳이 있어야 해요');
      return;
    }
    late final _ReuseStop removed;
    setState(() => removed = _stops.removeAt(index));
    _refreshWalks();
    _showMessage(
      '${removed.stop.name}${VisitRules.object(removed.stop.name)} 코스에서 뺐어요',
      action: SnackBarAction(
        label: '되돌리기',
        textColor: AppColors.primary,
        onPressed: () {
          if (!mounted || _saving || _stops.contains(removed)) return;
          setState(() => _stops.insert(index.clamp(0, _stops.length), removed));
          _refreshWalks();
        },
      ),
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => _saving = true);
    final data = _flowData;
    final stops = [for (final s in _stops) s.stop];
    // 직접 바꾼 이름은 그대로, 아니면 새 날짜·장소로 다시 짓는다 (요일·시간대 말이 바뀔 수 있어서)
    final keepTitle = widget.record.titleEdited;
    await registerCourseSchedule(
      context,
      data: data,
      when: _when,
      titleEdited: keepTitle,
      course: RecommendedCourse(
        headerTitle: keepTitle ? widget.record.title : CourseTitle.ofCourse(data, stops),
        estimatedDuration: VisitRules.durationLabel(_when.totalMinutes),
        detail: _noDetail,
        detailStopIndex: -1,
        stops: stops,
        aiGenerated: true,
      ),
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 저장하는 동안 뒤로 가면 같은 일정을 또 저장하기 쉬워서 막는다 (버그 점검 L10과 같은 이유)
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('같은 코스로 다시 가기')),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  _buildWhenCard(),
                  const SizedBox(height: 12),
                  _buildBanner(),
                  const SizedBox(height: 16),
                  for (var i = 0; i < _stops.length; i++) ...[
                    _buildStop(i),
                    if (i + 1 < _stops.length) _buildWalk(i),
                  ],
                ],
              ),
            ),
            _buildBottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildWhenCard() {
    final rides = _rides;
    // 탈것으로 잇는 구간은 걷는 시간에서 뺀다
    final walks = [
      for (var i = 0; i < _walks.length; i++)
        if (_walks[i] != null && !(i < rides.length && rides[i])) _walks[i]!.minutes,
    ];
    final limit = _data.walkLimit;
    final longest = walks.isEmpty ? null : walks.reduce((a, b) => a > b ? a : b);
    final walkText = longest == null
        ? ''
        : longest <= limit
            ? '장소 사이 걸어서 $limit분 이내'
            : '장소 사이 걸어서 최대 $longest분';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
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
                  _when.summary,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  [VisitRules.durationLabel(_when.totalMinutes), if (walkText.isNotEmpty) walkText].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _busy ? null : _changeWhen,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primaryText,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 44),
            ),
            child: const Text('바꾸기', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _buildBanner() {
    final n = _stops.length;
    final statuses = [for (final s in _stops) _statusOf(s)];
    final closed = [for (var i = 0; i < n; i++) if (statuses[i]?.isProblem == true) i];
    final bad = [for (var i = 0; i < n; i++) if (_isBad(_stops[i]) && statuses[i]?.isProblem != true) i];
    final problems = closed.length + bad.length;

    if (problems > 0) {
      final String title;
      if (bad.isEmpty) {
        final dayOff = closed.every((i) => statuses[i]!.kind == ReuseOpenKind.closedDay);
        title = dayOff ? '$n곳 중 ${closed.length}곳이 그날 쉬어요' : '$n곳 중 ${closed.length}곳은 그 시간에 들어가기 어려워요';
      } else if (closed.isEmpty) {
        title = '$n곳 중 ${bad.length}곳은 지난번에 아쉬웠던 곳이에요';
      } else {
        title = '$n곳 중 $problems곳은 다시 골라 보면 좋아요';
      }
      return _Banner(
        icon: const Icon(Icons.warning_amber_rounded, size: 20, color: AppColors.primaryText),
        background: AppColors.primarySoft,
        title: title,
        detail: '비슷한 곳으로 바꾸거나 빼고 저장할 수 있어요',
      );
    }
    if (statuses.any((s) => s == null)) {
      return const _Banner(
        icon: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textTertiary),
        ),
        background: AppColors.surface,
        title: '장소마다 그날 영업하는지 확인하고 있어요',
      );
    }
    final unknown = statuses.where((s) => s!.kind == ReuseOpenKind.unknown).length;
    if (unknown > 0) {
      return _Banner(
        icon: const Icon(Icons.info_outline_rounded, size: 20, color: AppColors.textSecondary),
        background: AppColors.surface,
        title: '$n곳 중 $unknown곳은 영업시간을 확인하지 못했어요',
        detail: '가기 전에 한 번 더 확인해 주세요',
      );
    }
    return _Banner(
      icon: const Icon(Icons.check_circle_rounded, size: 20, color: visitSuccessText),
      background: visitSuccessText.withValues(alpha: 0.08),
      title: n == 1 ? '그날 문을 열어요' : '$n곳 모두 그날 문을 열어요',
      detail: '이대로 저장하면 돼요',
    );
  }

  Widget _buildStop(int index) {
    final s = _stops[index];
    final status = _statusOf(s);
    final problem = status?.isProblem == true || _isBad(s);
    final note = switch (s.verdict) {
      _ when s.replaced => '새로 넣은 곳',
      PlaceVerdict.good => '지난번에 좋았어요',
      PlaceVerdict.bad => '지난번에 아쉬웠어요',
      PlaceVerdict.notVisited => '지난번엔 안 갔어요',
      null => '후기 없음',
    };
    return Container(
      padding: EdgeInsets.fromLTRB(12, 10, 12, problem ? 12 : 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: problem ? AppColors.primary : AppColors.divider,
          width: problem ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              VisitNumberBadge(number: index + 1),
              const SizedBox(width: 10),
              VisitCategoryTile(category: s.stop.category, size: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${s.stop.category} · ${s.stop.timeRange.replaceAll('~', '–')}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                    ),
                    Text(
                      s.stop.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    Text(
                      // 업종이 칸 이름과 같으면(예전 저장 형식 '활동 · 주소', 카카오 '음식점 > 카페') 윗줄과 겹쳐서 뺀다
                      s.stop.kindLabel == s.stop.category ? note : '${s.stop.kindLabel} · $note',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 32),
            child: _buildStatusLine(s, status),
          ),
          if (problem) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 32),
              child: _buildActions(index),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusLine(_ReuseStop s, ReuseOpenStatus? status) {
    if (status == null) {
      return const Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textTertiary),
          ),
          SizedBox(width: 8),
          Text('영업시간 확인 중', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        ],
      );
    }
    final (icon, color) = switch (status.kind) {
      ReuseOpenKind.open => (Icons.check_circle_outline_rounded, visitSuccessText),
      ReuseOpenKind.unknown => (Icons.help_outline_rounded, AppColors.textSecondary),
      _ => (Icons.event_busy_rounded, AppColors.primaryText),
    };
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            status.label(_visitAt(s.stop)),
            style: TextStyle(
              fontSize: 13,
              fontWeight: status.kind == ReuseOpenKind.unknown ? FontWeight.w500 : FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActions(int index) {
    final finding = _busyIndex == index;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md));
    const text = TextStyle(fontFamily: AppText.fontFamily, fontSize: 13, fontWeight: FontWeight.w600);
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 44,
            child: FilledButton(
              onPressed: _busy ? null : () => _suggest(index),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primarySoft,
                foregroundColor: AppColors.primaryText,
                disabledBackgroundColor: AppColors.surface,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                shape: shape,
                textStyle: text,
              ),
              child: finding
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryText),
                    )
                  : const Text('비슷한 곳 추천'),
            ),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          height: 44,
          child: OutlinedButton(
            onPressed: _busy ? null : () => _search(index),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              side: const BorderSide(color: AppColors.divider),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: shape,
              textStyle: text.copyWith(fontWeight: FontWeight.w500),
            ),
            child: const Text('직접 찾기'),
          ),
        ),
        const SizedBox(width: 2),
        SizedBox(
          height: 44,
          child: TextButton(
            onPressed: _busy ? null : () => _remove(index),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              shape: shape,
              textStyle: text.copyWith(fontWeight: FontWeight.w500),
            ),
            child: const Text('빼기'),
          ),
        ),
      ],
    );
  }

  Widget _buildWalk(int index) {
    final rides = _rides;
    if (index < rides.length && rides[index]) {
      // 탈것 구간: '지하철 13분 [2호선] · 1,550원' / 왜 탈것으로 잇는지 (레일 없는 목록이라 글줄만)
      final from = _stops[index].stop;
      final car = _data.transportMode == TransportMode.car;
      return Padding(
        padding: const EdgeInsets.only(left: 22),
        child: RideRow(
          mode: _data.transportMode,
          from: from,
          to: _stops[index + 1].stop,
          toNumber: index + 2,
          departAt: RideLegService.departAt(_when.startAt, from.timeRange),
          carStart: car ? _stops.first.stop : null,
          rail: false,
        ),
      );
    }
    final walk = index < _walks.length ? _walks[index] : null;
    if (walk == null) return const SizedBox(height: 10);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 6, 0, 6),
      child: Row(
        children: [
          const Icon(Icons.directions_walk_rounded, size: 14, color: AppColors.textTertiary),
          const SizedBox(width: 4),
          Text('도보 ${walk.minutes}분 · ${walk.distanceLabel}', style: AppText.caption),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    final closedLeft = _stops.any((s) => _statusOf(s)?.isProblem == true);
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.divider, width: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (closedLeft)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  '쉬는 곳을 그대로 두면 그날 들어가지 못할 수 있어요',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: _busy ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.5),
                  disabledForegroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                  textStyle: AppText.headline,
                ),
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                      )
                    : const Text('이 코스로 일정 저장'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final Widget icon;
  final Color background;
  final String title;
  final String detail;

  const _Banner({required this.icon, required this.background, required this.title, this.detail = ''});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: icon),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.bodyStrong),
                if (detail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(detail, style: AppText.caption),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
