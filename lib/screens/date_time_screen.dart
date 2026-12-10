import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../widgets/month_calendar.dart';
import '../widgets/primary_button.dart';
import '../widgets/selectable_chip.dart';
import '../widgets/step_scaffold.dart';
import '../widgets/wheel_time_picker.dart';
import 'meeting_place_screen.dart';
import '../utils/kst.dart';

/// 두 흐름 공통 첫 단계: 언제 만나요? (날짜 + 시작 시간 + 함께 보낼 시간)
class DateTimeScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepTotal;

  /// 테스트에서 바꿔 끼우는 지금 시각 (한국 시각). 없으면 [Kst.now]
  final DateTime Function()? clock;

  const DateTimeScreen({
    super.key,
    required this.data,
    required this.stepTotal,
    this.clock,
  });

  @override
  State<DateTimeScreen> createState() => _DateTimeScreenState();
}

class _DateTimeScreenState extends State<DateTimeScreen> {
  static const List<(String, TimeOfDay)> _quickTimes = [
    ('점심 12:00', TimeOfDay(hour: 12, minute: 0)),
    ('오후 15:00', TimeOfDay(hour: 15, minute: 0)),
    ('저녁 18:00', TimeOfDay(hour: 18, minute: 0)),
  ];

  static const List<int> _durations = [2, 3, 4];

  static const List<String> _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  late DateTime _date;
  late TimeOfDay _startTime;
  late int _durationHours;

  /// 지금 한국 시각 (테스트는 [DateTimeScreen.clock]으로 바꾼다)
  DateTime _now() => widget.clock?.call() ?? Kst.now();

  /// 코스 구성: 누른 순서대로 번호가 붙고, 그 순서로 코스를 짠다. (혼자·모임 모두)
  late final List<String> _slots = List.of(widget.data.courseSlots);

  // 장소 사이 걷는 시간은 다음 단계(만나는 곳)에서 이동 방법과 함께 고른다 (2026-12-05 이동 시안, 혼자·모임 같음)

  bool get _isSolo => widget.data.mode == FlowMode.solo;

  /// 안 골랐을 때 안내. 코스 구성 칸 바로 아래에 둔다 (혼자는 AI가 식사·카페·활동 중에서 정하고,
  /// 모임 후보는 식사 → 카페 → 활동. 술집은 누른 경우에만 넣는다)
  String get _noSlotsHint => _startSlot != null
      ? '더 안 고르면 나머지 2곳은 AI가 정해요'
      : widget.data.mode == FlowMode.solo
          ? '안 고르면 AI가 식사·카페·활동으로 3곳을 정해요'
          : '안 고르면 식사 → 카페 → 활동으로 짜요';

  /// 받침이 있으면 '은', 없으면 '는' (식사는 · 활동은 · 카페·활동은)
  static String _eunNeun(String word) {
    if (word.isEmpty) return '는';
    final code = word.codeUnitAt(word.length - 1);
    if (code < 0xAC00 || code > 0xD7A3) return '는';
    return (code - 0xAC00) % 28 == 0 ? '는' : '은';
  }

  /// 고른 곳 말고 사용자가 더 고른 칸 (예: 카페·활동)
  List<String> get _otherSlots => [for (final s in _slots) if (s != _startSlot) s];

  /// 고른 곳 아래 안내 (2026-12-09 시안 '② 약속 정보'): 더 고른 칸이 있으면 그 칸은 고른 곳 근처에서 AI가 고른다고,
  /// 없으면 나머지는 AI가 정한다고
  String get _startHint {
    final others = _otherSlots;
    if (others.isEmpty) return _noSlotsHint;
    final label = others.join('·');
    return '$label${_eunNeun(label)} ${_startSlot == '활동' ? '이곳' : '이 가게'} 근처에서 AI가 골라요';
  }

  /// 아래 요약 상자의 코스 구성 (안 골랐으면 짧게. 안내 문장은 칸 아래에만 둔다)
  String get _slotsSummary => _onlyStartSlot
      ? '$_slotsLabel → 나머지는 AI가 정해요'
      : _slots.isNotEmpty
          ? _slotsLabel
          : _isSolo
              ? '코스는 AI가 정해요'
              : '식사 → 카페 → 활동';

  // ── 2026-11-24 버그 점검 L3: 탐색 가게(홈 핫플·행사)로 시작하면 그 곳의 칸을 코스 구성에 미리 넣고 뺄 수 없게 한다 ──
  // (전에는 칸을 고르면 엔진이 고른 곳의 칸을 1번에 끼우고 칸 수를 그대로 둬서, 고른 칸 하나가 말없이 빠졌다)

  /// 시작 가게가 들어갈 칸. 추천 엔진과 같은 순서로 정한다: 카페 → 술집 → 식사 → 나머지는 활동 (업종을 모르면 활동)
  late final String? _startSlot =
      widget.data.startPlace == null ? null : CourseApiService.slotForStart(widget.data.startPlace!);

  /// 시작 가게의 칸만 있고 더 고르지 않았는지 (그러면 나머지는 AI가 정한다)
  bool get _onlyStartSlot => _startSlot != null && _slots.length == 1 && _slots.first == _startSlot;

  static const _slotIcons = {
    '식사': Icons.restaurant_rounded,
    '카페': Icons.local_cafe_rounded,
    '활동': Icons.local_activity_rounded,
    '술집': Icons.local_bar_rounded,
  };

  // 카페 종류(상관없음·동네 카페·프랜차이즈)는 2026-12-08부터 여기서 묻지 않는다: 피드백 "카페만 종류를 따로 묻는 게
  // 어색하다"로 취향 화면 자리 조건의 카페 줄 옆으로 옮겼다 (PlaceConditionPicker, 내 취향에도 저장).

  /// 코스 구성 한 줄 (예: "식사 → 카페 → 술집")
  String get _slotsLabel => _slots.join(' → ');

  /// 술집 칸을 골랐는데 약속이 저녁 전에 끝나면 (술집은 대부분 저녁에 연다)
  bool get _barTooEarly => _slots.contains('술집') && _startTime.hour + _durationHours <= 17;

  void _toggleSlot(String slot) {
    // L3: 시작 가게의 칸은 뺄 수 없다.
    if (slot == _startSlot) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('고른 곳에서 시작해서 이 칸은 뺄 수 없어요.')));
      return;
    }
    if (_slots.contains(slot)) {
      setState(() => _slots.remove(slot));
      return;
    }
    // 코스는 최대 3곳 (식사·카페·활동·술집 중에서)
    if (_slots.length >= CourseApiService.maxStops) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('코스는 최대 3곳까지예요. 하나를 빼고 골라 주세요.')));
      return;
    }
    setState(() => _slots.add(slot));
  }

  /// 식사·카페·활동 한 칸. 고르면 주황 칸에 순서 번호가 붙는다.
  Widget _slotTile(String slot) {
    final order = _slots.indexOf(slot);
    final selected = order >= 0;
    return Expanded(
      child: GestureDetector(
        onTap: () => _toggleSlot(slot),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 84,
          decoration: BoxDecoration(
            color: selected ? AppColors.primarySoft : AppColors.background,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: selected ? AppColors.primary : AppColors.divider),
          ),
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _slotIcons[slot],
                      size: 26,
                      color: selected ? AppColors.primary : AppColors.textSecondary,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      slot,
                      style: AppText.label.copyWith(
                        fontSize: 15,
                        color: selected ? AppColors.primaryDark : AppColors.textPrimary,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: AppColors.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${order + 1}',
                      style: AppText.small.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 홈 '이번 주 근처 행사'로 만드는 코스면 그 행사의 기간·시간 (행사가 1번 장소라 그 안에서만 만든다)
  EventWindow? get _event => widget.data.startPlace?.eventWindow;

  /// 지금 고른 날짜·시각이 행사와 맞지 않으면 그 이유 (행사 코스가 아니면 null)
  String? get _eventProblem => _event?.check(_date, _startTime);

  @override
  void initState() {
    super.initState();
    final now = _now();
    _date = widget.data.date ?? DateTime(now.year, now.month, now.day);
    // 오늘 고를 수 있는 시간이 이미 없으면(밤 늦게) 내일로
    if (_date.isBefore(_firstDay)) _date = _firstDay;
    // 행사가 열리지 않는 날이면 고를 수 있는 첫 날로 (기간 전·쉬는 요일)
    final event = _event;
    if (event != null && !event.openOn(_date)) {
      _date = event.firstOpenDay(_date) ?? _date;
    }
    _startTime = widget.data.startTime;
    _durationHours = widget.data.durationHours;
    _fixPastTime();

    // L3: 시작 가게의 칸을 1번에 넣는다 (엔진도 그 가게를 1번 장소로 쓴다). 최대 3곳을 넘으면 뒤를 뺀다.
    final start = _startSlot;
    if (start != null) {
      _slots
        ..remove(start)
        ..insert(0, start);
      if (_slots.length > CourseApiService.maxStops) {
        _slots.removeRange(CourseApiService.maxStops, _slots.length);
      }
    }
  }

  // ── 지난 시간 막기: 오늘이면 지금 이후(30분 단위로 올림)만 고를 수 있다 ──

  /// 오늘 지금 이후 가장 이른 시작 시각(분). 자정을 넘기면 오늘은 고를 수 없다.
  int get _earliestTodayMinutes {
    final now = _now();
    final minutes = now.hour * 60 + now.minute;
    return ((minutes + 29) ~/ 30) * 30;
  }

  /// 고를 수 있는 첫 날짜 (오늘, 오늘 남은 시간이 없으면 내일)
  DateTime get _firstDay {
    final now = _now();
    final today = DateTime(now.year, now.month, now.day);
    return _earliestTodayMinutes >= 24 * 60
        ? today.add(const Duration(days: 1))
        : today;
  }

  bool get _isToday {
    final now = _now();
    return _date.year == now.year &&
        _date.month == now.month &&
        _date.day == now.day;
  }

  /// 2026-11-24 버그 점검 M10: 화면을 켜 둔 채 자정이 지나면 고른 날짜가 어제가 된다. 그 날은 모든 시각이 지난 시간이다.
  bool get _isPastDay {
    final now = _now();
    return _date.isBefore(DateTime(now.year, now.month, now.day));
  }

  bool _isPast(TimeOfDay t) =>
      _isPastDay || (_isToday && t.hour * 60 + t.minute < _earliestTodayMinutes);

  /// 지난 시간이 골라져 있으면 지금 이후 가장 이른 시각으로 옮긴다.
  void _fixPastTime() {
    if (!_isPast(_startTime)) return;
    // M10: 지난 날짜면 고를 수 있는 첫 날로 옮기고, 그 날에도 지난 시각이면 아래에서 고친다.
    if (_isPastDay) {
      _date = _firstDay;
      if (!_isPast(_startTime)) return;
    }
    final m = _earliestTodayMinutes;
    // 2026-11-24 버그 점검 M9: 23:31~23:59에는 가장 이른 시각이 24:00이 된다. 24시는 없으니 내일 00:00으로 옮긴다.
    if (m >= 24 * 60) {
      final now = _now();
      _date = DateTime(now.year, now.month, now.day + 1);
      _startTime = const TimeOfDay(hour: 0, minute: 0);
      return;
    }
    _startTime = TimeOfDay(hour: m ~/ 60, minute: m % 60);
  }

  bool get _isQuickTime => _quickTimes.any((t) => t.$2 == _startTime);

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String get _summary {
    final startMinutes = _startTime.hour * 60 + _startTime.minute;
    final endMinutes = startMinutes + _durationHours * 60;
    final end = TimeOfDay(
      hour: (endMinutes ~/ 60) % 24,
      minute: endMinutes % 60,
    );
    final nextDay = endMinutes >= 24 * 60 ? ' (다음날)' : '';

    return '${_date.month}월 ${_date.day}일 (${_weekdays[_date.weekday - 1]}) '
        '${_fmt(_startTime)} ~ ${_fmt(end)}$nextDay';
  }

  Future<void> _pickCustomTime() async {
    // 시·분 바퀴를 굴려 고르는 아래 창 (안드로이드 기본 시계 다이얼 대신)
    final picked = await showWheelTimePicker(
      context: context,
      initialTime: _startTime,
      title: '시작 시간',
      date: _date,
    );

    if (picked == null || !mounted) return;
    if (_isPast(picked)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isPastDay
              // M10: 날짜가 지난 경우에는 시각을 바꿔도 소용없으니 날짜를 고르게 한다.
              ? '고른 날짜가 지났어요. 날짜를 다시 골라 주세요.'
              : '이미 지난 시간이에요. 지금 이후로 골라 주세요.'),
        ),
      );
      return;
    }
    setState(() => _startTime = picked);
  }

  bool get _isQuickDuration => _durations.contains(_durationHours);

  /// 함께 보낼 시간 직접 고르기 (1~8시간). 자주 쓰는 2·3·4시간은 바로 고르는 칸에 있다.
  Future<void> _pickCustomDuration() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      // 8줄이 기본 시트 높이(화면의 9/16)보다 길어서 내용만큼 늘린다.
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('함께 보낼 시간', style: AppText.title3),
            ),
            for (var hours = 1; hours <= 8; hours++)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(
                  '$hours시간',
                  style: hours == _durationHours
                      ? AppText.bodyStrong.copyWith(color: AppColors.primary)
                      : AppText.body,
                ),
                trailing: hours == _durationHours
                    ? const Icon(Icons.check_rounded, color: AppColors.primary)
                    : null,
                onTap: () => Navigator.of(context).pop(hours),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _durationHours = picked);
  }

  void _next() {
    // 화면을 오래 켜 둔 사이 시간이 지났을 수 있다. (자정이 지나 날짜까지 지났으면 날짜도 옮긴다: M9·M10)
    if (_isPast(_startTime)) {
      final dateBefore = _date;
      final timeBefore = _startTime;
      setState(_fixPastTime);
      final dateChanged = _date != dateBefore;
      final message = dateChanged && _startTime != timeBefore
          ? '시간이 지나서 날짜와 시작 시간을 바꿨어요. 확인하고 다시 눌러 주세요.'
          : dateChanged
              ? '고른 날짜가 지나서 ${_date.month}월 ${_date.day}일로 바꿨어요. 확인하고 다시 눌러 주세요.'
              : '시간이 지나서 시작 시간을 지금 이후로 바꿨어요.';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    // 행사 코스는 행사 기간·시간 안에서만 만든다.
    final problem = _eventProblem;
    if (problem != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    widget.data
      ..date = _date
      ..startTime = _startTime
      ..durationHours = _durationHours;
    // L3: 시작 가게의 칸만 있으면(더 고르지 않음) 비워 둔다. 그러면 전처럼 엔진이 그 칸을 1번에 넣고 나머지를 AI가 정한다.
    // 더 골랐으면 시작 가게의 칸까지 넣어서, 고른 칸이 빠지지 않는다.
    widget.data.courseSlots
      ..clear()
      ..addAll(_onlyStartSlot ? const <String>[] : _slots);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MeetingPlaceScreen(
          data: widget.data,
          stepIndex: 2,
          stepTotal: widget.stepTotal,
        ),
      ),
    );
  }

  /// 행사 코스일 때 달력 아래: 행사 이름과 기간·시간 (그 안에서만 고를 수 있다)
  Widget _eventInfo(EventWindow event) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.local_activity_outlined, size: 18, color: AppColors.primaryDark),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${event.summary}\n이 기간·시간 안에서만 코스를 만들 수 있어요',
                  style: AppText.small.copyWith(color: AppColors.primaryDark, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chipRow(List<Widget> chips) {
    return Row(
      children: [
        for (var i = 0; i < chips.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: SizedBox(height: 44, child: chips[i])),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      title: '약속 정보',
      stepIndex: 1,
      stepTotal: widget.stepTotal,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            const Text('언제 만나요?', style: AppText.title1),
            const SizedBox(height: 6),
            const Text('약속 시간에 맞춰 코스 시간을 짜 드려요', style: AppText.label),
            const SizedBox(height: 20),
            MonthCalendar(
              selectedDate: _date,
              firstDate: _firstDay,
              // 행사 코스면 행사가 열리는 날만 (기간 밖·쉬는 요일은 흐리게)
              lastDate: _event?.end,
              isClosed: _event == null ? null : (date) => !_event!.openOn(date),
              onSelected: (date) => setState(() {
                _date = date;
                _fixPastTime();
              }),
            ),
            if (_event != null) ...[
              const SizedBox(height: 12),
              _eventInfo(_event!),
            ],
            const SizedBox(height: 20),
            const Text('시작 시간', style: AppText.headline),
            const SizedBox(height: 10),
            _chipRow([
              // 오늘이면 이미 지난 시간대 버튼은 보여 주지 않는다.
              for (final (label, time) in _quickTimes)
                if (!_isPast(time))
                  SelectableChip(
                    label: label,
                    selected: _startTime == time,
                    onTap: () => setState(() => _startTime = time),
                  ),
              SelectableChip(
                label: _isQuickTime ? '직접 선택' : _fmt(_startTime),
                selected: !_isQuickTime,
                onTap: _pickCustomTime,
              ),
            ]),
            // 행사 시간과 안 맞으면 바로 알려 준다 ([다음]도 막힌다)
            if (_eventProblem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _eventProblem!,
                  style: AppText.caption.copyWith(color: AppColors.danger),
                ),
              ),
            const SizedBox(height: 20),
            const Text('함께 보낼 시간', style: AppText.headline),
            const SizedBox(height: 10),
            _chipRow([
              for (final hours in _durations)
                SelectableChip(
                  label: '$hours시간',
                  selected: _durationHours == hours,
                  onTap: () => setState(() => _durationHours = hours),
                ),
              SelectableChip(
                label: _isQuickDuration ? '직접 선택' : '$_durationHours시간',
                selected: !_isQuickDuration,
                onTap: _pickCustomDuration,
              ),
            ]),
            ...[
              const SizedBox(height: 20),
              const Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('코스 구성', style: AppText.headline),
                  SizedBox(width: 6),
                  Text('누른 순서대로 짜요 · 최대 3곳', style: AppText.small),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final slot in CourseApiService.allSlots) ...[
                    if (slot != CourseApiService.allSlots.first) const SizedBox(width: 8),
                    _slotTile(slot),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              // L3: 시작 가게가 있으면 1번 칸이 그 곳으로 정해져 있다고 알려 준다.
              if (_startSlot != null && widget.data.startPlace != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '1번 $_startSlot${_eunNeun(_startSlot!)} 고른 곳이에요 · ${widget.data.startPlace!.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.small.copyWith(color: AppColors.primaryText),
                  ),
                ),
              // 안 고르면 어떻게 짜는지 (술집은 누른 경우에만 들어간다). 고른 곳이 있으면 더 고른 칸을 어디서 찾는지
              Text(
                _startSlot != null && widget.data.startPlace != null ? _startHint : _noSlotsHint,
                style: AppText.small.copyWith(color: AppColors.textSecondary),
              ),
              if (_barTooEarly)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '술집은 대부분 저녁에 열어서, 일찍 끝나는 약속이면 못 찾을 수 있어요',
                    style: AppText.small.copyWith(color: AppColors.primaryDark),
                  ),
                ),
            ],
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              // 요약은 회색 바탕 (주황은 선택한 것과 버튼에만)
              decoration: BoxDecoration(
                color: AppColors.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: Row(
                children: [
                  const Icon(Icons.schedule_rounded,
                      size: 18, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_summary, style: AppText.bodyStrong),
                        Text(_slotsSummary, style: AppText.caption),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
      bottomButton: PrimaryButton(
        label: '다음',
        onPressed: _next,
      ),
    );
  }
}
