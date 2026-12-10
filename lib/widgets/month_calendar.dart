import 'package:flutter/material.dart';
import '../app_colors.dart';

/// 별도 패키지 없이 만든 월간 달력 (날짜 선택용)
class MonthCalendar extends StatefulWidget {
  final DateTime selectedDate;
  final ValueChanged<DateTime> onSelected;

  /// 이 날짜보다 이전 날짜는 선택할 수 없다. (null이면 제한 없음)
  final DateTime? firstDate;

  /// 이 날짜보다 이후 날짜는 선택할 수 없다. (null이면 제한 없음. 예: 행사 마지막 날)
  final DateTime? lastDate;

  /// 이 밖에 고를 수 없는 날 (예: 행사가 쉬는 요일). null이면 없음.
  final bool Function(DateTime date)? isClosed;

  const MonthCalendar({
    super.key,
    required this.selectedDate,
    required this.onSelected,
    this.firstDate,
    this.lastDate,
    this.isClosed,
  });

  @override
  State<MonthCalendar> createState() => _MonthCalendarState();
}

class _MonthCalendarState extends State<MonthCalendar> {
  late DateTime _visibleMonth;

  static const List<String> _weekdayLabels = [
    '일',
    '월',
    '화',
    '수',
    '목',
    '금',
    '토',
  ];

  @override
  void initState() {
    super.initState();
    _visibleMonth = DateTime(
      widget.selectedDate.year,
      widget.selectedDate.month,
      1,
    );
  }

  /// 날짜 한 줄의 높이 (선택 동그라미 32 + 위아래 여백)
  static const double _rowHeight = 36;

  /// 이전·다음 달 화살표. 기본 IconButton(48)보다 낮게 36으로.
  Widget _monthArrow(IconData icon, VoidCallback onPressed) => IconButton(
        icon: Icon(icon),
        iconSize: 22,
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      );

  void _changeMonth(int delta) {
    setState(() {
      _visibleMonth = DateTime(
        _visibleMonth.year,
        _visibleMonth.month + delta,
        1,
      );
    });
  }

  bool _isDisabled(DateTime date) {
    final first = widget.firstDate;
    if (first != null && date.isBefore(DateTime(first.year, first.month, first.day))) return true;
    final last = widget.lastDate;
    if (last != null && date.isAfter(DateTime(last.year, last.month, last.day))) return true;
    return widget.isClosed?.call(date) ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateTime(
      _visibleMonth.year,
      _visibleMonth.month + 1,
      0,
    ).day;

    final firstWeekday = DateTime(
      _visibleMonth.year,
      _visibleMonth.month,
      1,
    ).weekday % 7;

    final selected = widget.selectedDate;

    // 화면을 너무 차지하지 않게 낮게: 날짜 줄 높이를 정사각형(폭만큼) 대신 [_rowHeight]로 고정
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _monthArrow(Icons.chevron_left, () => _changeMonth(-1)),
              Text(
                '${_visibleMonth.year}년 ${_visibleMonth.month}월',
                style: AppText.bodyStrong,
              ),
              _monthArrow(Icons.chevron_right, () => _changeMonth(1)),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: _weekdayLabels
                .map(
                  (d) => Expanded(
                child: Center(
                  child: Text(
                    d,
                    style: AppText.small.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            )
                .toList(),
          ),
          const SizedBox(height: 4),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: daysInMonth + firstWeekday,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisExtent: _rowHeight,
            ),
            itemBuilder: (context, index) {
              if (index < firstWeekday) {
                return const SizedBox.shrink();
              }

              final day = index - firstWeekday + 1;

              final date = DateTime(
                _visibleMonth.year,
                _visibleMonth.month,
                day,
              );

              final isSelected = date.year == selected.year &&
                  date.month == selected.month &&
                  date.day == selected.day;

              final disabled = _isDisabled(date);

              return Center(
                child: InkWell(
                  onTap: disabled ? null : () => widget.onSelected(date),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AppColors.primary
                          : Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$day',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                        isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isSelected
                            ? Colors.white
                            : disabled
                            ? AppColors.textTertiary.withValues(alpha: 0.5)
                            : AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
