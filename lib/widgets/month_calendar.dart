import 'package:flutter/material.dart';
import '../app_colors.dart';

/// 별도 패키지 없이 만든 월간 달력 (날짜 선택용)
class MonthCalendar extends StatefulWidget {
  final DateTime selectedDate;
  final ValueChanged<DateTime> onSelected;

  /// 이 날짜보다 이전 날짜는 선택할 수 없다. (null이면 제한 없음)
  final DateTime? firstDate;

  const MonthCalendar({
    super.key,
    required this.selectedDate,
    required this.onSelected,
    this.firstDate,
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
    if (first == null) return false;
    return date.isBefore(DateTime(first.year, first.month, first.day));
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

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _changeMonth(-1),
              ),
              Text(
                '${_visibleMonth.year}년 ${_visibleMonth.month}월',
                style: AppText.bodyStrong,
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _changeMonth(1),
              ),
            ],
          ),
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
          const SizedBox(height: 6),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: daysInMonth + firstWeekday,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1,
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
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 34,
                    height: 34,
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
