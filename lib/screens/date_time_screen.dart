import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../widgets/month_calendar.dart';
import '../widgets/primary_button.dart';
import '../widgets/selectable_chip.dart';
import '../widgets/step_scaffold.dart';
import 'meeting_place_screen.dart';

/// 두 흐름 공통 첫 단계: 언제 만나요? (날짜 + 시작 시간 + 함께 보낼 시간)
class DateTimeScreen extends StatefulWidget {
  final CourseFlowData data;
  final int stepTotal;

  const DateTimeScreen({
    super.key,
    required this.data,
    required this.stepTotal,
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

  /// 코스 구성: 누른 순서대로 번호가 붙고, 그 순서로 코스를 짠다. (혼자·모임 모두)
  late final List<String> _slots = List.of(widget.data.courseSlots);

  /// 안 골랐을 때 안내 (혼자는 AI가 정하고, 모임 후보는 식사 → 카페 → 활동)
  String get _noSlotsHint => widget.data.mode == FlowMode.solo
      ? '안 고르면 AI가 3곳을 정해요'
      : '안 고르면 식사 → 카페 → 활동으로 짜요';

  static const _slotIcons = {
    '식사': Icons.restaurant_rounded,
    '카페': Icons.local_cafe_rounded,
    '활동': Icons.local_activity_rounded,
  };

  void _toggleSlot(String slot) {
    setState(() => _slots.contains(slot) ? _slots.remove(slot) : _slots.add(slot));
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

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _date = widget.data.date ?? DateTime(now.year, now.month, now.day);
    // 오늘 고를 수 있는 시간이 이미 없으면(밤 늦게) 내일로
    if (_date.isBefore(_firstDay)) _date = _firstDay;
    _startTime = widget.data.startTime;
    _durationHours = widget.data.durationHours;
    _fixPastTime();
  }

  // ── 지난 시간 막기: 오늘이면 지금 이후(30분 단위로 올림)만 고를 수 있다 ──

  /// 오늘 지금 이후 가장 이른 시작 시각(분). 자정을 넘기면 오늘은 고를 수 없다.
  int get _earliestTodayMinutes {
    final now = DateTime.now();
    final minutes = now.hour * 60 + now.minute;
    return ((minutes + 29) ~/ 30) * 30;
  }

  /// 고를 수 있는 첫 날짜 (오늘, 오늘 남은 시간이 없으면 내일)
  DateTime get _firstDay {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return _earliestTodayMinutes >= 24 * 60
        ? today.add(const Duration(days: 1))
        : today;
  }

  bool get _isToday {
    final now = DateTime.now();
    return _date.year == now.year &&
        _date.month == now.month &&
        _date.day == now.day;
  }

  bool _isPast(TimeOfDay t) =>
      _isToday && t.hour * 60 + t.minute < _earliestTodayMinutes;

  /// 지난 시간이 골라져 있으면 지금 이후 가장 이른 시각으로 옮긴다.
  void _fixPastTime() {
    if (!_isPast(_startTime)) return;
    final m = _earliestTodayMinutes;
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
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime,
    );

    if (picked == null || !mounted) return;
    if (_isPast(picked)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('이미 지난 시간이에요. 지금 이후로 골라 주세요.')),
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
    // 화면을 오래 켜 둔 사이 시간이 지났을 수 있다.
    if (_isPast(_startTime)) {
      setState(_fixPastTime);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('시간이 지나서 시작 시간을 지금 이후로 바꿨어요.')),
      );
      return;
    }
    widget.data
      ..date = _date
      ..startTime = _startTime
      ..durationHours = _durationHours;
    widget.data.courseSlots
      ..clear()
      ..addAll(_slots);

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
              onSelected: (date) => setState(() {
                _date = date;
                _fixPastTime();
              }),
            ),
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
                  Text('누른 순서대로 코스를 짜요', style: AppText.small),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final slot in CourseApiService.slots) ...[
                    if (slot != CourseApiService.slots.first) const SizedBox(width: 8),
                    _slotTile(slot),
                  ],
                ],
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
                        Text(
                            _slots.isEmpty ? _noSlotsHint : _slots.join(' → '),
                            style: AppText.caption,
                          ),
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
