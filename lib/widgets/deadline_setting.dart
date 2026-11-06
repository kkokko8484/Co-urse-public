import 'package:flutter/material.dart';
import '../app_colors.dart';

/// 카카오톡 투표처럼 '마감 시간 설정'을 켜고, 날짜·시간을 골라 정한다.
/// 설문 마감과 투표 마감에 함께 쓴다.
class DeadlineSetting extends StatelessWidget {
  final String title;
  final bool enabled;
  final DateTime value;

  /// 마감은 이 시각 이후여야 한다 (투표 마감은 설문 마감 이후). null이면 '지금'
  final DateTime? earliest;
  final String earliestLabel;

  /// 마감은 이 시각(강제 마감)을 넘길 수 없다.
  final DateTime latest;
  final String latestLabel;

  /// 켜졌을 때 / 꺼졌을 때 아래에 보여줄 설명
  final String onNote;
  final String offNote;

  final void Function(bool enabled, DateTime value) onChanged;

  const DeadlineSetting({
    super.key,
    required this.title,
    required this.enabled,
    required this.value,
    required this.latest,
    required this.onNote,
    required this.offNote,
    required this.onChanged,
    this.earliest,
    this.earliestLabel = '지금',
    this.latestLabel = '약속 시작',
  });

  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  static String format(DateTime t) =>
      '${t.month}월 ${t.day}일 (${_weekdays[t.weekday - 1]}) '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final lower = earliest != null && earliest!.isAfter(now) ? earliest! : now;
    final lastDay = DateTime(latest.year, latest.month, latest.day);
    final firstDay = DateTime(lower.year, lower.month, lower.day);
    final initial = value.isBefore(lower) ? lower : value;

    final date = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(lastDay) ? lastDay : initial,
      firstDate: firstDay,
      lastDate: lastDay.isBefore(firstDay) ? firstDay : lastDay,
      helpText: '마감 날짜',
    );
    if (date == null || !context.mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: '마감 시간',
    );
    if (time == null || !context.mounted) return;

    final picked = DateTime(date.year, date.month, date.day, time.hour, time.minute);

    String? problem;
    if (!picked.isAfter(lower)) {
      problem = '마감은 $earliestLabel 이후로 정해 주세요';
    } else if (picked.isAfter(latest)) {
      problem = '마감은 $latestLabel(${format(latest)}) 전이어야 해요';
    }

    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
      return;
    }

    onChanged(true, picked);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: AppText.label.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              ),
            ),
            Switch(
              value: enabled,
              activeThumbColor: AppColors.primary,
              onChanged: (on) => onChanged(on, value),
            ),
          ],
        ),
        if (enabled)
          InkWell(
            onTap: () => _pick(context),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.schedule, size: 18, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${format(value)} 마감',
                      style: AppText.label.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ),
                  Text(
                    '변경 ›',
                    style: AppText.caption.copyWith(color: AppColors.primary),
                  ),
                ],
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(top: enabled ? 6 : 0),
          child: Text(
            enabled ? onNote : offNote,
            style: AppText.small.copyWith(color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// 설문 마감 설명 문구
const surveyDeadlineOnNote =
    '마감까지 다 모이지 않으면 응답한 사람(2명 이상) 기준으로 코스를 만들어요';
const surveyDeadlineOffNote =
    '모두 응답할 때까지 기다리되, 약속 1시간 30분 전에는 응답한 사람 기준으로 진행해요';

/// 강제 마감 안내 (방장 설정과 상관없이 적용)
const surveyCutoffLabel = '약속 1시간 30분 전';
const voteCutoffLabel = '약속 30분 전';

/// 투표 마감 설명 문구
const voteDeadlineOnNote =
    '모두 투표하고 과반수가 괜찮다고 한 코스가 있으면 마감 전이라도 바로 확정돼요';
const voteDeadlineOffNote =
    '모두 투표하면 바로 확정돼요 (동점이면 정해진 순서로). 약속 30분 전에는 자동으로 확정돼요';
