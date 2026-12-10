import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app_colors.dart';

/// 일정 탭 맨 위 달력.
/// 처음에는 고른 날짜가 있는 한 주만 보이고, 카드를 아래로 끌면 한 달 전체로 펼쳐진다. (위로 끌면 다시 접힘)
/// 접힌 상태에서 옆으로 밀면 한 주씩, 펼친 상태에서는 한 달씩 넘어간다.
class CollapsibleCalendar extends StatefulWidget {
  /// 고른 날짜 (날짜만 본다)
  final DateTime selectedDate;

  /// 오늘 (한국 시각)
  final DateTime today;

  /// 일정이 있는 날 (그날 0시). 숫자 아래 작은 주황 점으로 표시한다.
  final Set<DateTime> scheduledDays;

  final ValueChanged<DateTime> onSelected;

  const CollapsibleCalendar({
    super.key,
    required this.selectedDate,
    required this.today,
    required this.scheduledDays,
    required this.onSelected,
  });

  @override
  State<CollapsibleCalendar> createState() => _CollapsibleCalendarState();
}

class _CollapsibleCalendarState extends State<CollapsibleCalendar> with SingleTickerProviderStateMixin {
  static const double _rowHeight = 50;
  static const List<String> _weekdayLabels = ['일', '월', '화', '수', '목', '금', '토'];

  /// 0 = 한 주, 1 = 한 달
  late final AnimationController _expand = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void dispose() {
    _expand.dispose();
    super.dispose();
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  DateTime get _selected => _day(widget.selectedDate);

  /// 고른 날짜가 있는 달의 칸들 (앞뒤 달 날짜 포함, 일요일부터 7칸씩)
  List<DateTime> _monthCells() {
    final first = DateTime(_selected.year, _selected.month, 1);
    // 2026-11-24 버그 점검 L12: subtract(Duration(days: n))은 서머타임 날에 23·25시간이 되어 하루 밀린다.
    // 날짜 성분으로 계산한다.
    final start = DateTime(first.year, first.month, 1 - first.weekday % 7);
    final daysInMonth = DateTime(_selected.year, _selected.month + 1, 0).day;
    final rows = ((first.weekday % 7) + daysInMonth + 6) ~/ 7;
    return [
      for (var i = 0; i < rows * 7; i++) DateTime(start.year, start.month, start.day + i),
    ];
  }

  void _toggle() {
    if (_expand.value > 0.5) {
      _expand.animateTo(0, curve: Curves.easeOutCubic);
    } else {
      _expand.animateTo(1, curve: Curves.easeOutCubic);
    }
  }

  void _onDragUpdate(DragUpdateDetails details, double travel) {
    if (travel <= 0) return;
    _expand.value = (_expand.value + details.primaryDelta! / travel).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final open = velocity.abs() > 300 ? velocity > 0 : _expand.value > 0.5;
    _expand.animateTo(open ? 1 : 0, curve: Curves.easeOutCubic);
  }

  /// 옆으로 밀기: 접혀 있으면 한 주, 펼쳐져 있으면 한 달
  void _onSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 200) return;
    final forward = velocity < 0;
    if (_expand.value > 0.5) {
      _moveMonth(forward ? 1 : -1);
    } else {
      final s = _selected;
      widget.onSelected(DateTime(s.year, s.month, s.day + (forward ? 7 : -7)));
    }
  }

  void _moveMonth(int delta) {
    final target = DateTime(_selected.year, _selected.month + delta, 1);
    final today = _day(widget.today);
    // 이번 달로 돌아오면 오늘을, 다른 달이면 1일을 고른다.
    final pick = (target.year == today.year && target.month == today.month) ? today : target;
    widget.onSelected(pick);
  }

  /// 달 이름 알약: 아래에서 년·월·일 바퀴를 굴려 날짜를 고른다.
  Future<void> _pickDate() async {
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      backgroundColor: Colors.white,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (_) => _DateWheelSheet(initial: _selected, today: _day(widget.today)),
    );
    if (picked != null) widget.onSelected(_day(picked));
  }

  @override
  Widget build(BuildContext context) {
    final cells = _monthCells();
    final rows = cells.length ~/ 7;
    final selectedIndex = cells.indexWhere((d) => d == _selected);
    final selectedRow = selectedIndex < 0 ? 0 : selectedIndex ~/ 7;
    final travel = (rows - 1) * _rowHeight;
    final today = _day(widget.today);
    final isTodaySelected = _selected == today;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (d) => _onDragUpdate(d, travel),
      onVerticalDragEnd: _onDragEnd,
      onHorizontalDragEnd: _onSwipe,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(AppRadius.xl + 4)),
          boxShadow: [
            BoxShadow(color: Color(0x14000000), blurRadius: 20, offset: Offset(0, 6)),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── 달 이름 알약 + 오늘 ──
            Row(
              children: [
                Material(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _pickDate,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 9, 10, 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.calendar_month_rounded, size: 19, color: AppColors.textPrimary),
                          const SizedBox(width: 8),
                          Text(
                            '${_selected.year}년 ${_selected.month}월',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.keyboard_arrow_down_rounded, size: 22, color: AppColors.textSecondary),
                        ],
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                AnimatedOpacity(
                  opacity: isTodaySelected ? 0 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: IgnorePointer(
                    ignoring: isTodaySelected,
                    child: TextButton(
                      onPressed: () => widget.onSelected(today),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        backgroundColor: AppColors.primarySoft,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        minimumSize: const Size(0, 36),
                      ),
                      child: const Text('오늘', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // ── 요일 ──
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Center(
                      child: Text(
                        _weekdayLabels[i],
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: i == 0
                              ? AppColors.danger
                              : (i == 6 ? const Color(0xFF3182F6) : AppColors.textSecondary),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            // ── 날짜 칸: 접히면 고른 날짜의 주만 남도록 잘라 낸다 ──
            AnimatedBuilder(
              animation: _expand,
              builder: (context, _) {
                final t = _expand.value;
                return ClipRect(
                  child: SizedBox(
                    height: _rowHeight + travel * t,
                    child: OverflowBox(
                      alignment: Alignment.topCenter,
                      minHeight: rows * _rowHeight,
                      maxHeight: rows * _rowHeight,
                      child: Transform.translate(
                        offset: Offset(0, -selectedRow * _rowHeight * (1 - t)),
                        child: Column(
                          children: [
                            for (var r = 0; r < rows; r++)
                              SizedBox(
                                height: _rowHeight,
                                child: Row(
                                  children: [
                                    for (var c = 0; c < 7; c++)
                                      Expanded(
                                        child: _DayCell(
                                          date: cells[r * 7 + c],
                                          selected: cells[r * 7 + c] == _selected,
                                          today: cells[r * 7 + c] == today,
                                          // 다른 달 날짜는 펼쳤을 때만 흐리게
                                          dimmed: cells[r * 7 + c].month != _selected.month ? t : 0,
                                          scheduled: widget.scheduledDays.contains(cells[r * 7 + c]),
                                          onTap: () => widget.onSelected(cells[r * 7 + c]),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            // ── 끌어내리는 손잡이 ──
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggle,
              child: SizedBox(
                height: 22,
                width: double.infinity,
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 날짜 한 칸.
/// 2026-12-09 사용자 결정 A안 (시안 build/mockups/calendar_today_1209.html):
/// 다른 날을 누르면 오늘 표시가 사라져 오늘을 알 수 없었고, 연한 주황 동그라미가 줄지어 붙어 색이 무거웠다.
/// - 고른 날: 진한 주황 동그라미 + 흰 숫자. 처음에는 오늘이고, 다른 날을 누르면 그 날로 옮겨 간다.
/// - 오늘(고르지 않았을 때): 주황 테두리 + 주황 숫자. 다른 날을 골라도 오늘이 보인다.
/// - 일정이 있는 날: 동그라미는 칠하지 않고 숫자 아래 작은 주황 점 (고른 날 위에서는 흰 점)
/// - 그 밖의 날: 동그라미 없이 보통 숫자
/// (2026-11-26~12-08에는 일정 있는 날을 연한 주황 동그라미로 칠하고, 고르지 않은 오늘은 따로 보여 주지 않았다)
class _DayCell extends StatelessWidget {
  final DateTime date;
  final bool selected;

  /// 오늘인지 (고르지 않았을 때 주황 테두리)
  final bool today;

  /// 0 = 보통, 1 = 흐리게 (다른 달)
  final double dimmed;

  /// 일정이 있는 날인지 (숫자 아래 점)
  final bool scheduled;
  final VoidCallback onTap;

  const _DayCell({
    required this.date,
    required this.selected,
    required this.today,
    required this.dimmed,
    required this.scheduled,
    required this.onTap,
  });

  /// 칠하지 않는 날 (투명한 흰색이라 칠한 날에서 바뀔 때 어둡게 비치지 않는다)
  static const _noFill = Color(0x00FFFFFF);

  /// 테두리 없는 날 (투명한 주황이라 오늘 테두리와 오갈 때 어둡게 비치지 않는다)
  static const _noRing = Color(0x00FF7A29);

  /// 오늘 테두리 두께. 모든 칸에 같은 두께를 둬서(오늘이 아니면 투명) 숫자·점 자리가 칸마다 같다.
  static const double _ringWidth = 1.5;

  static const Duration _duration = Duration(milliseconds: 160);

  @override
  Widget build(BuildContext context) {
    final Color fill;
    final Color ring;
    final Color textColor;
    final FontWeight weight;
    if (selected) {
      fill = AppColors.primary;
      ring = _noRing;
      textColor = Colors.white;
      weight = FontWeight.w700;
    } else if (today) {
      fill = _noFill;
      ring = Color.lerp(AppColors.primary, AppColors.primarySoftBorder, dimmed)!;
      textColor = Color.lerp(AppColors.primaryDark, AppColors.textTertiary, dimmed)!;
      weight = FontWeight.w700;
    } else {
      fill = _noFill;
      ring = _noRing;
      textColor = Color.lerp(AppColors.textPrimary, AppColors.textTertiary, dimmed)!;
      weight = scheduled ? FontWeight.w600 : FontWeight.w500;
    }
    final Color? dot = !scheduled
        ? null
        : (selected ? Colors.white : Color.lerp(AppColors.primary, AppColors.primarySoftBorder, dimmed));

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: AnimatedContainer(
          duration: _duration,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
            border: Border.all(color: ring, width: _ringWidth),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                '${date.day}',
                style: TextStyle(fontSize: 14, fontWeight: weight, color: textColor),
              ),
              if (dot != null)
                Positioned(
                  // 테두리 안쪽에서 잰 자리라, 동그라미 바깥 아래에서 5px
                  bottom: 5 - _ringWidth,
                  child: AnimatedContainer(
                    duration: _duration,
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 년 · 월 · 일 세 바퀴를 위아래로 굴려 고르는 창
class _DateWheelSheet extends StatefulWidget {
  final DateTime initial;
  final DateTime today;

  const _DateWheelSheet({required this.initial, required this.today});

  @override
  State<_DateWheelSheet> createState() => _DateWheelSheetState();
}

class _DateWheelSheetState extends State<_DateWheelSheet> {
  static const double _itemExtent = 44;

  // 올해 기준 앞뒤 몇 년
  late final int _firstYear = widget.today.year - 5;
  late final int _lastYear = widget.today.year + 5;

  late int _year = widget.initial.year.clamp(_firstYear, _lastYear);
  late int _month = widget.initial.month;
  late int _day = widget.initial.day;

  late final FixedExtentScrollController _yearController =
      FixedExtentScrollController(initialItem: _year - _firstYear);
  late final FixedExtentScrollController _monthController =
      FixedExtentScrollController(initialItem: _month - 1);
  late final FixedExtentScrollController _dayController =
      FixedExtentScrollController(initialItem: _day - 1);

  int get _daysInMonth => DateTime(_year, _month + 1, 0).day;

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    _dayController.dispose();
    super.dispose();
  }

  /// 달이 바뀌어 그 날짜가 없으면(예: 2월 31일) 마지막 날로 맞춘다.
  void _clampDay() {
    final max = _daysInMonth;
    if (_day > max) {
      _day = max;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_dayController.hasClients) _dayController.jumpToItem(_day - 1);
      });
    }
  }

  Widget _wheel({
    required FixedExtentScrollController controller,
    required int count,
    required String Function(int index) label,
    required ValueChanged<int> onChanged,
  }) {
    return Expanded(
      child: CupertinoPicker.builder(
        scrollController: controller,
        itemExtent: _itemExtent,
        diameterRatio: 1.4,
        squeeze: 1.1,
        // 가운데 줄은 아래에 따로 그린 연한 주황 띠로 표시한다.
        selectionOverlay: const SizedBox.shrink(),
        onSelectedItemChanged: (i) => setState(() => onChanged(i)),
        childCount: count,
        itemBuilder: (context, i) => Center(
          child: Text(
            label(i),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final picked = DateTime(_year, _month, _day);
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('날짜 선택', style: AppText.title3),
                const Spacer(),
                Text(
                  '${picked.month}월 ${picked.day}일 ${weekdays[picked.weekday - 1]}요일',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.primary),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: _itemExtent * 5,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // 가운데 고른 줄
                  Container(
                    height: _itemExtent,
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                  ),
                  Row(
                    children: [
                      _wheel(
                        controller: _yearController,
                        count: _lastYear - _firstYear + 1,
                        label: (i) => '${_firstYear + i}년',
                        onChanged: (i) {
                          _year = _firstYear + i;
                          _clampDay();
                        },
                      ),
                      _wheel(
                        controller: _monthController,
                        count: 12,
                        label: (i) => '${i + 1}월',
                        onChanged: (i) {
                          _month = i + 1;
                          _clampDay();
                        },
                      ),
                      _wheel(
                        controller: _dayController,
                        count: _daysInMonth,
                        label: (i) => '${i + 1}일',
                        onChanged: (i) => _day = i + 1,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, widget.today),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textPrimary,
                      side: const BorderSide(color: AppColors.divider),
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                    ),
                    child: const Text('오늘로', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, picked),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                    ),
                    child: const Text('확인', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
