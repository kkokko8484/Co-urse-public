import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../services/group_service.dart';
import '../utils/kst.dart';
import 'wheel_time_picker.dart';

/// 카카오톡 투표처럼 '마감 시간 설정'을 켜고, 날짜·시간을 골라 정한다.
/// 설문 마감과 투표 마감에 함께 쓴다.
/// 2026-11-24 버그 점검 M19: 고를 수 있는 범위를 미리 보여 주고, 잘못 고르면 화면 아래 안내(SnackBar) 대신
/// 이 칸 바로 아래에 빨간 글자로 알린다. (대기실 [수정] 시트에서는 SnackBar가 시트 뒤에 가려 보이지 않았다)
class DeadlineSetting extends StatefulWidget {
  final String title;
  final bool enabled;
  final DateTime value;

  /// 이 시각부터 고를 수 있다 (투표 마감은 응답 마감 10분 뒤부터). null이거나 이미 지났으면 '지금'보다 뒤
  /// (2026-11-25 사용 테스트 G7: 마감 사이 10분을 지키려고 '이 시각 뒤'에서 '이 시각부터'로 바꿨다)
  final DateTime? earliest;
  final String earliestLabel;

  /// 마감은 이 시각(강제 마감)을 넘길 수 없다.
  final DateTime latest;

  /// [latest]가 무엇인지 (예: '약속 30분 전'). 빈 글자면 괄호 설명 없이 시각만 보여 준다.
  final String latestLabel;

  /// 켜졌을 때 / 꺼졌을 때 아래에 보여줄 설명
  final String onNote;
  final String offNote;

  /// 2026-11-24 버그 점검 M18: 다른 마감·약속 시간 때문에 이 마감을 옮겼을 때 알리는 말
  /// (예: "응답 마감에 맞춰 투표 마감을 오늘 20:30으로 옮겼어요"). 없으면 null
  final String? notice;

  /// 화면이 확인한 문제 (예: 모임을 만들 때 이미 지난 마감). 칸 아래 빨간 글자로 보인다.
  final String? error;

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
    this.notice,
    this.error,
  });

  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  static String format(DateTime t) =>
      '${t.month}월 ${t.day}일 (${_weekdays[t.weekday - 1]}) '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  State<DeadlineSetting> createState() => _DeadlineSettingState();
}

class _DeadlineSettingState extends State<DeadlineSetting> {
  /// 방금 고른 시각의 문제 (고를 수 있는 범위 밖)
  String? _pickError;

  @override
  void didUpdateWidget(DeadlineSetting oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 값이 바뀌었거나 꺼졌으면 지난 안내는 지운다.
    if (oldWidget.value != widget.value || oldWidget.enabled != widget.enabled) _pickError = null;
  }

  /// 지금 고를 수 있는 가장 이른 시각 ([earliest]면 그 시각부터, '지금'이면 지금보다 뒤)
  DateTime get _lower {
    final now = Kst.now();
    final earliest = widget.earliest;
    return earliest != null && earliest.isAfter(now) ? earliest : now;
  }

  bool get _hasEarliest => widget.earliest != null && widget.earliest!.isAfter(Kst.now());

  /// [t]를 고를 수 있는 아래쪽 범위 안인지
  bool _afterLower(DateTime t) => _hasEarliest ? !t.isBefore(widget.earliest!) : t.isAfter(Kst.now());

  String get _latestText => widget.latestLabel.isEmpty
      ? formatDeadlineShort(widget.latest)
      : '${formatDeadlineShort(widget.latest)}(${widget.latestLabel})';

  /// 고를 수 있는 범위 (예: "응답 마감 10분 뒤(내일 09:10)부터 11/28(토) 17:50(약속 10분 전)까지 고를 수 있어요")
  String get _rangeText {
    if (widget.latest.isBefore(_lower) || (!_hasEarliest && !widget.latest.isAfter(_lower))) {
      return '고를 수 있는 시간이 없어요. 약속 시간을 확인해 주세요.';
    }
    if (_hasEarliest) {
      return '${widget.earliestLabel}(${formatDeadlineShort(widget.earliest!)})부터 $_latestText까지 고를 수 있어요';
    }
    return '$_latestText까지 고를 수 있어요';
  }

  Future<void> _pick(BuildContext context) async {
    final lower = _lower;
    final latest = widget.latest;
    final lastDay = DateTime(latest.year, latest.month, latest.day);
    final firstDay = DateTime(lower.year, lower.month, lower.day);
    final value = widget.value;
    final initial = value.isBefore(lower) ? lower : value;

    final date = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(lastDay) ? (lastDay.isBefore(firstDay) ? firstDay : lastDay) : initial,
      firstDate: firstDay,
      lastDate: lastDay.isBefore(firstDay) ? firstDay : lastDay,
      helpText: '마감 날짜',
    );
    if (date == null || !context.mounted) return;

    final time = await showWheelTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      title: '마감 시간',
      date: date,
    );
    if (time == null || !context.mounted) return;

    final picked = DateTime(date.year, date.month, date.day, time.hour, time.minute);

    // '…전(19:30) 전이어야 해요'처럼 '전'이 겹치지 않게 "까지만 / 부터 / 뒤로"로 쓴다.
    String? problem;
    if (!_afterLower(picked)) {
      problem = _hasEarliest
          ? '${widget.earliestLabel}(${formatDeadlineShort(widget.earliest!)})부터 골라 주세요'
          : '지금보다 뒤로 골라 주세요';
    } else if (picked.isAfter(latest)) {
      problem = '$_latestText까지만 고를 수 있어요';
    }

    if (problem != null) {
      setState(() => _pickError = problem);
      return;
    }

    setState(() => _pickError = null);
    widget.onChanged(true, picked);
  }

  @override
  Widget build(BuildContext context) {
    final error = _pickError ?? widget.error;
    final enabled = widget.enabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                style: AppText.label.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              ),
            ),
            Switch(
              value: enabled,
              activeThumbColor: AppColors.primary,
              onChanged: (on) => widget.onChanged(on, widget.value),
            ),
          ],
        ),
        if (enabled)
          InkWell(
            onTap: () => _pick(context),
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: error == null ? null : Border.all(color: AppColors.danger),
              ),
              child: Row(
                children: [
                  const Icon(Icons.schedule, size: 18, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${DeadlineSetting.format(widget.value)} 마감',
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
        if (enabled && error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(error, style: AppText.small.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600)),
          ),
        if (enabled && widget.notice != null && error == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              widget.notice!,
              style: AppText.small.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w600),
            ),
          ),
        if (enabled)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_rangeText, style: AppText.small.copyWith(color: AppColors.textSecondary)),
          ),
        Padding(
          padding: EdgeInsets.only(top: enabled ? 2 : 0),
          child: Text(
            enabled ? widget.onNote : widget.offNote,
            style: AppText.small.copyWith(color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// 마감 시간 요약 상자 (2026-12-08 모임 만들기 가독성 B안): "응답 마감  12월 9일 (수) 09:00" 같은 줄 + [바꾸기 ›].
/// 누르면 [onTap] (마감 칸이 든 창을 연다). 꺼 둔 마감은 '마감 없음'.
/// 마감 칸 두 개(켜기·시각·고를 수 있는 범위·설명 두 줄씩)가 화면 아래 절반을 차지해서, 기본값 그대로 둘 때가 많은 이 칸을 접었다.
class DeadlineSummary extends StatelessWidget {
  /// (이름, 시각). 시각이 null이면 꺼 둔 마감
  final List<(String, DateTime?)> rows;
  final VoidCallback onTap;

  /// 확인한 문제 (예: 이미 지난 마감). 빨간 테두리 + 상자 아래 빨간 글자
  final String? error;

  /// 상자 아래 회색 한 줄 (예: '약속 시간에 맞춰 정해 뒀어요'). [error]가 있으면 보이지 않는다
  final String? note;

  const DeadlineSummary({super.key, required this.rows, required this.onTap, this.error, this.note});

  static String valueText(DateTime? value) => value == null ? '마감 없음' : DeadlineSetting.format(value);

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    final note = this.note;
    final spoken = [for (final (label, value) in rows) '$label ${valueText(value)}'].join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          container: true,
          button: true,
          label: '마감 시간. $spoken. 누르면 바꿀 수 있어요',
          onTap: onTap,
          excludeSemantics: true,
          child: Material(
            color: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              side: error == null ? BorderSide.none : const BorderSide(color: AppColors.danger),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 이름이 '응답 마감'·'의견 마감'으로 길이가 같아서 시각이 저절로 줄 맞춰진다
                          for (final (label, value) in rows)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(label, style: AppText.label),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      valueText(value),
                                      style: AppText.label.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '바꾸기',
                      style: AppText.caption.copyWith(color: AppColors.primary, fontWeight: FontWeight.w600),
                    ),
                    const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.primary),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(error, style: AppText.small.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600)),
          )
        else if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(note, style: AppText.small.copyWith(color: AppColors.textSecondary)),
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

/// 강제 마감 안내 (방장이 마감을 껐을 때 저절로 진행시키는 안전장치)
const surveyCutoffLabel = '약속 1시간 30분 전';
const voteCutoffLabel = '약속 30분 전';

/// 2026-11-25 사용 테스트 G7: 방장이 고를 수 있는 범위의 이름표 (순서 규칙: 응답 마감 < 투표 마감 < 약속, 10분씩)
/// 가장 늦은 응답 마감: 투표 마감을 켰으면 '약속 20분 전', 껐으면 '약속 40분 전' (GroupService.surveyLatest)
String surveyLatestLabel({required bool voteOn}) =>
    '약속 ${GroupService.surveyLatestLead(voteOn: voteOn).inMinutes}분 전';

/// 가장 늦은 투표 마감 (GroupService.voteLatest)
String get voteLatestLabel => '약속 ${GroupService.deadlineGap.inMinutes}분 전';

/// 가장 이른 투표 마감 (응답 마감을 켰을 때)
String get voteEarliestLabel => '응답 마감 ${GroupService.deadlineGap.inMinutes}분 뒤';

/// 설문 강제 마감의 이름표: 평소(약속 1시간 30분 전)면 [surveyCutoffLabel], 약속이 가까워 바뀌었으면 빈 글자
/// (2026-11-24 버그 점검 H6: 가까운 약속은 정한 뒤 최대 15분까지 응답을 받아서 '약속 1시간 30분 전'이 아니다)
String surveyCutoffLabelFor(DateTime meetingStart, DateTime cutoff) =>
    cutoff == meetingStart.subtract(const Duration(minutes: 90)) ? surveyCutoffLabel : '';

/// 투표 마감 설명 문구
const voteDeadlineOnNote =
    '과반수가 괜찮다고 하면 마감 전이라도 바로 확정돼요. 마감까지 과반이 없으면 가장 많이 고른 코스로 정해요';
const voteDeadlineOffNote =
    '과반수가 괜찮다고 할 때까지 투표를 열어 둬요. 약속 30분 전까지 과반이 없으면 가장 많이 고른 코스로 정해요';

/// 의견 마감 설명 문구 (2026-12-03 최종 방식: 모두에게 맞춘 코스 1개에 각자 의견을 내고, 마감에 한 번 합친다.
/// 같은 날 새 규칙: 모두 [좋아요]일 때만 마감 전에 정하고, 바꾸자는 의견은 마감에 모두의 만족도를 견줘 합친다)
const opinionDeadlineOnNote =
    '모두 좋아요를 누르면 마감 전이라도 바로 정해요. 바꾸자는 의견이 있으면 마감에 모두의 만족도를 견줘 한 번에 정해요';
const opinionDeadlineOffNote =
    '모두 좋아요를 누르면 바로 정하고, 아니면 약속 30분 전에 그때까지 낸 의견을 모두의 만족도로 견줘 코스를 정해요';
