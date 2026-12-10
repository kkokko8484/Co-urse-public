import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../services/group_service.dart';
import '../utils/kst.dart';
import 'course_reasons.dart';
import 'deadline_setting.dart';

/// 취향 응답을 모으는 대기실의 안내 (2026-12-08 대기실 가독성 B안, 결과 화면 '우리 코스'와 같은 모양).
/// - 마감 상자 한 줄: "내일 09:00 마감 | 응답 0/2명"
/// - 안내 띠 한 줄: "모두 응답하면 AI가 바로 코스를 짜요" → 누르면 '코스는 이렇게 만들어져요' 창 ([rules])
/// 전에는 세 줄짜리 안내 상자 하나에 다 적었고, 마감 시각은 약속 정보 배지에, 응답 수는 참여자 제목에도 또 있었다.
/// 진행 규칙은 [GroupService.surveyStep]과 같다 (예상 인원이 모두 응답 / 방장 마감 뒤 2명 이상 / 강제 마감).
class SurveyWaitInfo {
  /// 마감 상자 왼쪽 (예: '내일 09:00 마감', '마감이 지났어요')
  final String title;

  /// 마감 상자 오른쪽 (예: '응답 0/2명')
  final String count;

  /// 안내 띠 한 줄
  final String banner;

  /// 띠를 누르면 나오는 창의 규칙
  final List<SurveyWaitRule> rules;

  const SurveyWaitInfo({required this.title, required this.count, required this.banner, required this.rules});

  factory SurveyWaitInfo.of(GroupSession session, List<GroupMember> members, {DateTime? now}) {
    final today = now ?? Kst.now();
    String short(DateTime t) => formatDeadlineShort(t, now: today);

    final responded = members.where((m) => m.isCompleted).length;
    final target = members.length > session.expectedCount ? members.length : session.expectedCount;
    // 예상 인원만큼은 응답했고, 더 들어온 친구를 기다리는 중
    final enough = responded >= session.expectedCount;
    final allRule = SurveyWaitRule(
      icon: Icons.group_outlined,
      title: enough ? '들어온 친구가 모두 응답하면 바로' : '${session.expectedCount}명이 모두 응답하면 바로',
      body: '모두의 취향을 모아 AI가 코스를 짜요',
    );

    // 2026-12-09 번개 모임: 마감 시각 없이 모두 응답하거나 방장이 마친다
    if (session.isFlash) {
      return SurveyWaitInfo(
        title: '번개 모임 · 마감 없음',
        count: '응답 $responded/$target명',
        banner: '모두 응답하거나 방장이 마치면 바로 코스를 짜요',
        rules: [
          allRule,
          const SurveyWaitRule(
            icon: Icons.schedule_rounded,
            title: '방장이 응답 받기를 마치면',
            body: '다 모이지 않아도 응답한 사람 기준으로 짜요. 시간이 지나도 저절로 끝나지 않아요',
          ),
          const SurveyWaitRule(
            icon: Icons.check_circle_outline_rounded,
            title: '코스가 나오면 모두 좋아요를 누르거나 방장이 마칠 때까지',
            body: '좋아요·수정 요청을 받아 코스를 확정해요',
          ),
        ],
      );
    }
    final deadline = session.deadline;
    final cutoff = session.surveyCutoff;
    final cutoffLabel = surveyCutoffLabelFor(session.meetingStart, cutoff);
    // 방장 마감이 안전장치보다 늦으면 그 마감이 곧 강제 마감이다 (G7)
    final forcedEnd = GroupService.surveyForcedEnd(session);
    // 방장 마감이 지났고 강제 마감 전: 응답이 2명이 되는 순간 진행한다
    final hostPassed = deadline != null && deadline != forcedEnd && today.isAfter(deadline);
    final oneMore = responded >= 1 ? '한 명만 더 응답하면' : '두 명이 응답하면';

    final String deadlineTitle;
    final String deadlineBody;
    const noOneCancels = '아무도 응답하지 않으면 모임이 취소돼요';
    if (deadline == null) {
      deadlineTitle = '${short(cutoff)}${cutoffLabel.isEmpty ? '' : '($cutoffLabel)'}에는';
      deadlineBody = '다 모이지 않아도 응답한 사람 기준으로 짜요. $noOneCancels';
    } else if (deadline == forcedEnd) {
      deadlineTitle = '${short(deadline)}에는';
      deadlineBody = '다 모이지 않아도 응답한 사람 기준으로 짜요. $noOneCancels';
    } else if (hostPassed) {
      deadlineTitle = '마감이 지났어요';
      deadlineBody = '$oneMore 응답한 사람 기준으로 짜요';
    } else {
      deadlineTitle = '${short(deadline)}까지 다 안 모이면';
      deadlineBody = '응답한 사람(2명 이상) 기준으로 짜요';
    }

    // 코스가 나온 뒤 의견을 받는 끝 (방장이 정한 의견 마감, 껐으면 약속 30분 전)
    final voteEnd = GroupService.voteForcedEnd(session);
    final voteOn = session.voteDeadlineEnabled && session.voteDeadline != null;

    return SurveyWaitInfo(
      title: hostPassed ? '마감이 지났어요' : '${short(deadline ?? cutoff)} 마감',
      count: '응답 $responded/$target명',
      banner: hostPassed
          ? '$oneMore 바로 코스를 짜요'
          : enough
              ? '들어온 친구가 모두 응답하면 바로 코스를 짜요'
              : '모두 응답하면 AI가 바로 코스를 짜요',
      rules: [
        allRule,
        SurveyWaitRule(icon: Icons.schedule_rounded, title: deadlineTitle, body: deadlineBody),
        SurveyWaitRule(
          icon: Icons.check_circle_outline_rounded,
          title: '코스가 나오면 ${short(voteEnd)}${voteOn ? '' : '($voteCutoffLabel)'}까지',
          body: '좋아요·수정 요청을 받아 코스를 확정해요',
        ),
      ],
    );
  }
}

/// '코스는 이렇게 만들어져요' 창의 한 줄
class SurveyWaitRule {
  final IconData icon;
  final String title;
  final String body;

  const SurveyWaitRule({required this.icon, required this.title, required this.body});
}

/// 마감 상자 + 안내 띠. 띠를 누르면 규칙 창이 열린다.
class SurveyWaitSection extends StatelessWidget {
  final GroupSession session;
  final List<GroupMember> members;

  const SurveyWaitSection({super.key, required this.session, required this.members});

  @override
  Widget build(BuildContext context) {
    final info = SurveyWaitInfo.of(session, members);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SurveyWaitStatus(info: info),
        const SizedBox(height: 10),
        CourseReasonBanner(
          title: info.banner,
          preview: '',
          onTap: () => showSurveyWaitRulesSheet(context, info.rules),
        ),
      ],
    );
  }
}

/// 마감 상자 한 줄 (결과 화면의 "36분 남았어요 · 오늘 13:35 확정 | 응답 1/2명"과 같은 모양)
class SurveyWaitStatus extends StatelessWidget {
  final SurveyWaitInfo info;

  const SurveyWaitStatus({super.key, required this.info});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '${info.title}, ${info.count}',
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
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
              child: Icon(Icons.schedule_rounded, size: 16, color: AppColors.primaryDark),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                info.title,
                style: AppText.caption.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            Text(info.count, style: AppText.caption),
          ],
        ),
      ),
    );
  }
}

/// 띠를 누르면 나오는 창
Future<void> showSurveyWaitRulesSheet(BuildContext context, List<SurveyWaitRule> rules) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SurveyWaitRulesSheet(rules: rules),
  );
}

/// '코스는 이렇게 만들어져요' 창: 규칙마다 짧은 제목 + 설명 ('AI가 이렇게 짠 이유' 창과 같은 모양)
class SurveyWaitRulesSheet extends StatelessWidget {
  static const title = '코스는 이렇게 만들어져요';

  final List<SurveyWaitRule> rules;

  const SurveyWaitRulesSheet({super.key, required this.rules});

  @override
  Widget build(BuildContext context) {
    // 위쪽 손잡이는 앱 테마(bottomSheetTheme.showDragHandle)가 그린다.
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(title, style: AppText.title3),
          const SizedBox(height: 6),
          for (var i = 0; i < rules.length; i++) _RuleRow(rules[i], divider: i > 0),
        ],
      ),
    );
  }
}

class _RuleRow extends StatelessWidget {
  final SurveyWaitRule rule;
  final bool divider;

  const _RuleRow(this.rule, {required this.divider});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: divider ? const BoxDecoration(border: Border(top: BorderSide(color: AppColors.dividerSoft))) : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(color: AppColors.surface, shape: BoxShape.circle),
            child: Icon(rule.icon, size: 18, color: AppColors.textSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rule.title,
                  style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(rule.body, style: AppText.caption.copyWith(height: 1.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
