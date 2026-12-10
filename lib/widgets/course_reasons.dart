import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/group_course_reasons.dart';

/// 모임 '우리 코스' 대기실의 'AI가 이렇게 짠 이유' 띠 (2026-12-08 가독성 C안 + 안내 띠, 문구 1번).
/// 마감 상자 아래, 코스 바로 위의 연한 주황 띠 한 줄. 아랫줄에 이유를 짧게 미리 보여 주고, 누르면 [CourseReasonsSheet].
/// 상황별 추천 결과에서도 코스 이름 아래에 같은 띠를 쓴다 (2026-12-09, [SoloCourseReasons]).
class CourseReasonBanner extends StatelessWidget {
  /// 윗줄 제목. 응답을 모으는 대기실은 '모두 응답하면 AI가 바로 코스를 짜요' 같은 안내 한 줄 (2026-12-08 대기실 가독성 B안)
  final String title;

  /// 아랫줄 미리 보기 ([GroupCourseReasons.preview]). 비어 있으면 제목 한 줄만
  final String preview;
  final VoidCallback onTap;

  /// 왼쪽 아이콘. AI가 짜지 않은 코스나 주의만 있을 때는 반짝이 대신 다른 아이콘
  final IconData icon;

  const CourseReasonBanner({
    super.key,
    this.title = GroupCourseReasons.title,
    required this.preview,
    required this.onTap,
    this.icon = Icons.auto_awesome,
  });

  @override
  Widget build(BuildContext context) {
    // 위아래 줄과 섞이지 않고 이 띠만 한 문장으로 읽힌다 (누르기도 여기서)
    return Semantics(
      container: true,
      button: true,
      label: '$title${preview.isEmpty ? '' : '. $preview'}. 누르면 자세히',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: AppColors.aiCardBase,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: const BorderSide(color: AppColors.primarySoftBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(
              children: [
                Icon(icon, size: 20, color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                      if (preview.isNotEmpty)
                        Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, size: 22, color: AppColors.primaryText),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 띠를 누르면 나오는 창. [onAction]: 글자 버튼이 있는 줄(예: 아쉬웠던 곳 '관리')을 눌렀을 때 (창을 닫은 뒤 부른다)
Future<void> showCourseReasonsSheet(
  BuildContext context, {
  String title = GroupCourseReasons.title,
  required String summary,
  required List<CourseReason> reasons,
  required List<CourseReason> cautions,
  void Function(CourseReason reason)? onAction,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => CourseReasonsSheet(
      title: title,
      summary: summary,
      reasons: reasons,
      cautions: cautions,
      onAction: onAction,
    ),
  );
}

/// 'AI가 이렇게 짠 이유' 창: AI의 한 줄 소개(회색) → 이유마다 짧은 제목 + 설명 → 맨 아래 '가기 전에 확인해 주세요'(주황)
class CourseReasonsSheet extends StatelessWidget {
  final String title;

  /// AI가 쓴 코스 한 줄 소개 ([GroupCandidate.summary]). 비어 있으면 안 보인다
  final String summary;
  final List<CourseReason> reasons;
  final List<CourseReason> cautions;
  final void Function(CourseReason reason)? onAction;

  const CourseReasonsSheet({
    super.key,
    this.title = GroupCourseReasons.title,
    required this.summary,
    required this.reasons,
    required this.cautions,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppText.title3),
          if (summary.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(summary.trim(), style: AppText.caption),
          ],
          const SizedBox(height: 6),
          for (var i = 0; i < reasons.length; i++) _ReasonRow(reasons[i], divider: i > 0, onAction: _action(context)),
          // 위에 이유나 소개가 있을 때만 선과 '가기 전에 확인해 주세요' 제목으로 나눈다 (주의만 있으면 창 제목이 그 말이다)
          if (cautions.isNotEmpty && (reasons.isNotEmpty || summary.trim().isNotEmpty)) ...[
            const Padding(
              padding: EdgeInsets.only(top: 6, bottom: 14),
              child: Divider(height: 1, thickness: 1, color: AppColors.divider),
            ),
            Text(
              GroupCourseReasons.cautionTitle,
              style: AppText.caption.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
          for (var i = 0; i < cautions.length; i++) _ReasonRow(cautions[i], divider: i > 0),
        ],
      ),
    );
  }

  /// 글자 버튼: 창을 닫고 [onAction]
  void Function(CourseReason reason)? _action(BuildContext context) {
    final onAction = this.onAction;
    if (onAction == null) return null;
    return (reason) {
      Navigator.of(context).pop();
      onAction(reason);
    };
  }
}

class _ReasonRow extends StatelessWidget {
  final CourseReason reason;
  final bool divider;
  final void Function(CourseReason reason)? onAction;

  const _ReasonRow(this.reason, {required this.divider, this.onAction});

  IconData get _icon => switch (reason.kind) {
        CourseReasonKind.taste => Icons.group_outlined,
        CourseReasonKind.mine => Icons.person_outline_rounded,
        CourseReasonKind.weather => switch (reason.weather) {
            '눈 예보' => Icons.ac_unit_rounded,
            '미세먼지' => Icons.masks_outlined,
            '추위' || '더위' => Icons.thermostat_rounded,
            _ => Icons.umbrella_outlined,
          },
        CourseReasonKind.notice || CourseReasonKind.swap => Icons.swap_horiz_rounded,
        CourseReasonKind.missing => Icons.remove_circle_outline_rounded,
        CourseReasonKind.far => Icons.near_me_outlined,
        CourseReasonKind.repeat => Icons.replay_rounded,
        CourseReasonKind.skipped => Icons.thumb_down_alt_outlined,
        CourseReasonKind.quickStop => Icons.storefront_outlined,
        CourseReasonKind.kept => Icons.check_circle_outline_rounded,
        CourseReasonKind.other => Icons.info_outline_rounded,
        CourseReasonKind.caution => Icons.error_outline_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final warn = reason.isCaution;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: divider ? const BoxDecoration(border: Border(top: BorderSide(color: AppColors.dividerSoft))) : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: warn ? AppColors.primarySoft : AppColors.surface,
              shape: BoxShape.circle,
            ),
            child: Icon(_icon, size: 18, color: warn ? AppColors.primary : AppColors.textSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  reason.title,
                  style: AppText.label.copyWith(
                    fontWeight: FontWeight.w700,
                    color: warn ? AppColors.primaryText : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(reason.text, style: AppText.caption.copyWith(height: 1.5)),
              ],
            ),
          ),
          if (reason.actionLabel case final label? when onAction != null)
            TextButton(
              onPressed: () => onAction!(reason),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.primaryText,
                minimumSize: const Size(44, 36),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.underline,
                  decorationColor: AppColors.primaryText,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
