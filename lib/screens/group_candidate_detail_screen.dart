import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../widgets/course_timeline.dart';
import '../widgets/primary_button.dart';
import 'login_required.dart';
import 'place_detail_screen.dart';

/// 모임 투표 후보(A/B/C) 하나를 자세히 보는 화면.
/// 혼자 추천의 '코스 확인' 화면처럼 장소별 사진·별점·도보 시간을 보여 주고,
/// 멤버별 만족도와 AI가 쓴 이유를 함께 보여 준다.
/// 아래 버튼은 '괜찮아요' 선택만 바꿔서 돌려준다 (제출은 목록의 [투표하기]).
class GroupCandidateDetailScreen extends StatefulWidget {
  final GroupSession session;
  final GroupCandidate candidate;
  final Map<String, String> nicknames;

  /// 이 후보를 '괜찮아요' 한 사람들의 닉네임
  final List<String> approvers;

  /// 지금 목록에서 이 후보를 골라 둔 상태인지
  final bool selected;

  /// 투표를 제출하는 중이면 false (선택을 바꿀 수 없다)
  final bool canSelect;

  /// 확정된 코스를 보는 중이면 true (투표 버튼 없이 보기만). 게스트도 여기서 코스를 본다.
  final bool confirmed;

  const GroupCandidateDetailScreen({
    super.key,
    required this.session,
    required this.candidate,
    required this.nicknames,
    required this.approvers,
    required this.selected,
    required this.canSelect,
    this.confirmed = false,
  });

  @override
  State<GroupCandidateDetailScreen> createState() => _GroupCandidateDetailScreenState();
}

class _GroupCandidateDetailScreenState extends State<GroupCandidateDetailScreen> {
  late final List<CourseStop> _stops = [
    for (final s in widget.candidate.stops) _toCourseStop(s),
  ];
  late List<WalkInfo?> _walks = WalkInfo.estimateAll(_stops);

  @override
  void initState() {
    super.initState();
    _loadWalks();
  }

  Future<void> _loadWalks() async {
    final routes = await WalkInfo.routeAll(_stops, _walks);
    if (mounted) setState(() => _walks = routes);
  }

  static CourseStop _toCourseStop(GroupStop s) {
    final kind = CourseApiService.stopKinds[s.category];
    return CourseStop(
      category: s.category,
      timeRange: s.timeRange,
      name: s.name,
      info: s.info,
      icon: kind?.$2 ?? Icons.place,
      color: kind?.$3 ?? AppColors.primary,
      x: s.x,
      y: s.y,
      placeUrl: s.placeUrl,
      // AI가 이 코스의 기준에 맞춰 쓴 추천 이유 (예전 후보는 빈 문자열)
      reason: s.reason,
    );
  }

  /// 만족도 0~1 → ●●● / ●●○ / ●○○ (목록 카드와 같은 기준)
  static String _dots(double value) {
    final filled = value >= 0.9 ? 3 : value >= 0.5 ? 2 : 1;
    return '●' * filled + '○' * (3 - filled);
  }

  @override
  Widget build(BuildContext context) {
    final candidate = widget.candidate;
    // 장소 정보 화면의 맞춤 후기 요약은 모임 모두의 설문 답을 합쳐서 쓴다.
    final reviewContext = ReviewContext(
      situation: widget.session.situation,
      groupSessionId: widget.session.id,
    );

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(widget.confirmed ? '확정된 코스' : '${candidate.id} 코스'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 이 후보를 만든 기준 (AI가 짠 코스면 AI 맞춤도)
              if (candidate.criterion.isNotEmpty) ...[
                Text(
                  candidate.aiGenerated ? '${candidate.criterion} · AI 맞춤' : candidate.criterion,
                  style: AppText.caption.copyWith(color: AppColors.ai, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
              ],
              Text(candidate.title, style: AppText.title2),
              if (candidate.summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(candidate.summary, style: AppText.label),
              ],
              const SizedBox(height: 16),
              _MembersCard(
                candidate: candidate,
                nicknames: widget.nicknames,
                approvers: widget.approvers,
                dots: _dots,
              ),
              const SizedBox(height: 22),
              const Text('코스 순서', style: AppText.title3),
              const SizedBox(height: 14),
              for (var i = 0; i < _stops.length; i++) ...[
                CourseStopTile(
                  index: i,
                  stop: _stops[i],
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PlaceDetailScreen(
                        stop: _stops[i],
                        index: i,
                        reviewContext: reviewContext,
                      ),
                    ),
                  ),
                ),
                if (i < _stops.length - 1) WalkRow(walk: i < _walks.length ? _walks[i] : null),
              ],
            ],
          ),
        ),
      ),
      // 확정된 코스는 투표할 게 없다. 게스트에게는 일정 저장 안내만.
      bottomNavigationBar: widget.confirmed
          ? (isMemberLoggedIn
              ? null
              : const SafeArea(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: Text(
                      '회원가입하면 내 일정에 저장하고 도보 안내도 받을 수 있어요',
                      textAlign: TextAlign.center,
                      style: AppText.caption,
                    ),
                  ),
                ))
          : SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              widget.selected
                  ? PrimaryButton(
                      label: '괜찮아요 선택 취소',
                      outlined: true,
                      onPressed: widget.canSelect ? () => Navigator.of(context).pop(false) : null,
                    )
                  : PrimaryButton(
                      label: '이 코스 괜찮아요',
                      onPressed: widget.canSelect ? () => Navigator.of(context).pop(true) : null,
                    ),
              const SizedBox(height: 6),
              const Text(
                '고른 뒤 목록에서 [투표하기]를 눌러야 제출돼요',
                style: AppText.small,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 멤버별 만족도 + AI가 쓴 이유 + '괜찮아요' 한 사람
class _MembersCard extends StatelessWidget {
  final GroupCandidate candidate;
  final Map<String, String> nicknames;
  final List<String> approvers;
  final String Function(double) dots;

  const _MembersCard({
    required this.candidate,
    required this.nicknames,
    required this.approvers,
    required this.dots,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '우리에게 맞는 정도',
            style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 8),
          for (final entry in candidate.satisfaction.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(
                      nicknames[entry.key] ?? '참여자',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ),
                  Text(
                    dots(entry.value),
                    style: AppText.caption.copyWith(color: AppColors.primaryDark),
                  ),
                  if ((candidate.reasons[entry.key] ?? '').isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        candidate.reasons[entry.key]!,
                        style: AppText.caption.copyWith(color: AppColors.ai),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (approvers.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '괜찮아요 ${approvers.length}명 · ${approvers.join(', ')}',
              style: AppText.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.primaryDark,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
