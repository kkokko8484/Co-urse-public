import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../services/group_service.dart';
import '../widgets/primary_button.dart';
import 'group_candidate_detail_screen.dart';
import 'home_screen.dart';
import 'login_required.dart';

/// 대기실 투표 영역 ('괜찮아요' 승인 투표)
/// 괜찮은 후보를 여러 개 고른 뒤 [투표하기]. '다 별로예요'는 바로 제출. 마감 전까지 다시 제출 가능.
class GroupVoteSection extends StatefulWidget {
  final GroupSession session;
  final List<GroupMember> members;
  final String? myUserId;
  final Future<void> Function(List<String> choices) onSubmit;

  const GroupVoteSection({
    super.key,
    required this.session,
    required this.members,
    required this.myUserId,
    required this.onSubmit,
  });

  @override
  State<GroupVoteSection> createState() => _GroupVoteSectionState();
}

class _GroupVoteSectionState extends State<GroupVoteSection> {
  /// 아직 제출하지 않은 내 선택
  final Set<String> _selected = {};
  int _selectedRound = -1;
  bool _submitting = false;

  List<String>? get _mySubmitted => widget.members
      .where((m) => m.userId == widget.myUserId)
      .firstOrNull
      ?.votesIn(widget.session.round);

  /// 라운드가 바뀌면(새 후보) 선택을 비우고, 이미 제출한 표가 있으면 그걸로 채운다.
  void _syncSelection() {
    if (_selectedRound == widget.session.round) return;
    _selectedRound = widget.session.round;
    _selected
      ..clear()
      ..addAll((_mySubmitted ?? const []).where((v) => v != voteNone));
  }

  /// 한 코스를 과반수가 괜찮다고 했거나, '다 별로예요'가 과반수인지
  bool _hasMajority(Map<String, List<String>> approvers, int noneCount) {
    final half = widget.members.length / 2;
    return noneCount > half || approvers.values.any((names) => names.length > half);
  }

  /// 후보 상세를 열고, 거기서 '괜찮아요'를 바꿨으면 목록 선택에 반영한다.
  Future<void> _openDetail(
    GroupCandidate candidate,
    List<String> approvers,
    Map<String, String> nicknames,
  ) async {
    final pick = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => GroupCandidateDetailScreen(
          session: widget.session,
          candidate: candidate,
          nicknames: nicknames,
          approvers: approvers,
          selected: _selected.contains(candidate.id),
          canSelect: !_submitting,
        ),
      ),
    );
    if (pick == null || !mounted) return;
    setState(() => pick ? _selected.add(candidate.id) : _selected.remove(candidate.id));
  }

  Future<void> _submit(List<String> choices) async {
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(choices);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('투표하지 못했어요.\n${groupErrorMessage(e)}')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncSelection();

    final session = widget.session;
    final submitted = _mySubmitted;
    final votedNone = submitted?.contains(voteNone) ?? false;
    final changed = submitted == null ||
        votedNone ||
        submitted.toSet().difference(_selected).isNotEmpty ||
        _selected.difference(submitted.toSet()).isNotEmpty;

    final approvers = <String, List<String>>{};
    var noneCount = 0;
    for (final member in widget.members) {
      final votes = member.votesIn(session.round);
      if (votes == null) continue;
      if (votes.contains(voteNone)) {
        noneCount++;
        continue;
      }
      for (final id in votes) {
        approvers.putIfAbsent(id, () => []).add(member.nickname);
      }
    }

    final nicknames = {for (final m in widget.members) m.userId: m.nickname};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('괜찮은 코스를 모두 골라 주세요', style: AppText.title3),
        const SizedBox(height: 4),
        Text(
          session.voteDeadline == null
              ? '모두 투표하면 가장 많은 사람이 괜찮다고 한 코스로 정해요'
              : '모두 투표하고 과반수가 괜찮다고 한 코스가 있으면 바로 확정돼요\n'
                  '아니면 ${formatDeadline(session.voteDeadline!)} 가장 많이 고른 코스로 정해요',
          style: AppText.caption,
        ),
        // 모두 투표했는데 과반수가 없어서 마감을 기다리는 중
        if (session.voteDeadline != null &&
            widget.members.every((m) => m.votesIn(session.round) != null) &&
            !_hasMajority(approvers, noneCount))
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '모두 투표했지만 아직 과반수가 고른 코스가 없어요.\n'
              '마감 전까지 다른 코스도 괜찮다면 추가로 골라 주세요.',
              style: AppText.caption.copyWith(color: AppColors.textPrimary),
            ),
          ),
        const SizedBox(height: 12),
        for (final candidate in session.candidates) ...[
          _CandidateCard(
            candidate: candidate,
            selected: _selected.contains(candidate.id),
            approvers: approvers[candidate.id] ?? const [],
            nicknames: nicknames,
            onTap: _submitting
                ? null
                : () => setState(() {
                      _selected.contains(candidate.id)
                          ? _selected.remove(candidate.id)
                          : _selected.add(candidate.id);
                    }),
            onDetail: () => _openDetail(
              candidate,
              approvers[candidate.id] ?? const [],
              nicknames,
            ),
          ),
          const SizedBox(height: 10),
        ],
        PrimaryButton(
          onPressed: _selected.isEmpty || !changed || _submitting
              ? null
              : () => _submit(_selected.toList()..sort()),
          label: submitted == null || votedNone
              ? '투표하기${_selected.isEmpty ? '' : ' (${_selected.length}개)'}'
              : changed
                  ? '투표 바꾸기 (${_selected.length}개)'
                  : '투표 완료 ✓',
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _submitting
                ? null
                : () {
                    setState(_selected.clear);
                    _submit(const [voteNone]);
                  },
            style: OutlinedButton.styleFrom(
              foregroundColor:
                  votedNone ? AppColors.primaryDark : AppColors.textSecondary,
              backgroundColor: votedNone ? AppColors.primarySoft : null,
              side: votedNone
                  ? const BorderSide(color: AppColors.primaryBorder)
                  : BorderSide.none,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: Text('다 별로예요 · 새 후보 받기 ($noneCount명)'),
          ),
        ),
      ],
    );
  }
}

class _CandidateCard extends StatelessWidget {
  final GroupCandidate candidate;
  final bool selected;

  /// 이 후보를 '괜찮아요' 한 사람들의 닉네임
  final List<String> approvers;
  final Map<String, String> nicknames;
  final VoidCallback? onTap;

  /// 코스 자세히 보기 (장소별 사진·도보 시간)
  final VoidCallback onDetail;

  const _CandidateCard({
    required this.candidate,
    required this.selected,
    required this.approvers,
    required this.nicknames,
    required this.onTap,
    required this.onDetail,
  });

  /// 만족도 0~1 → ●●● / ●●○ / ●○○
  String _dots(double value) {
    final filled = value >= 0.9 ? 3 : value >= 0.5 ? 2 : 1;
    return '●' * filled + '○' * (3 - filled);
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : AppColors.background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.primaryBorder : AppColors.divider,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: selected ? AppColors.primary : AppColors.textSecondary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    candidate.id,
                    style: AppText.label.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(candidate.title, style: AppText.bodyStrong),
                ),
                Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected ? AppColors.primary : AppColors.textTertiary,
                ),
              ],
            ),
            // 이 후보를 만든 기준 (모두의 취향 / 주인공 맞춤 / 요즘 인기). 예전 후보는 없다.
            if (candidate.criterion.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    _Tag(candidate.criterion, color: AppColors.textPrimary, background: AppColors.surface),
                    if (candidate.aiGenerated) ...[
                      const SizedBox(width: 6),
                      const _Tag('AI 맞춤', color: AppColors.ai, background: AppColors.aiSoft),
                    ],
                  ],
                ),
              ),
            if (candidate.summary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  candidate.summary,
                  style: AppText.caption,
                ),
              ),
            if (approvers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '괜찮아요 ${approvers.length}명 · ${approvers.join(', ')}',
                  style: AppText.small.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryDark,
                  ),
                ),
              ),
            const SizedBox(height: 10),
            for (final stop in candidate.stops)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${stop.category} · ${stop.timeRange.split('~').first.trim()}  ${stop.name}',
                      style: AppText.label.copyWith(color: AppColors.textPrimary),
                    ),
                    // 검증 정보 (예: 평점 4.5(300) · 최근 3개월 블로그 12개)
                    if (stop.verified.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          stop.verified,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.small.copyWith(color: AppColors.textSecondary),
                        ),
                      ),
                  ],
                ),
              ),
            if (candidate.walkMinutes > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '이동 도보 약 ${candidate.walkMinutes}분',
                  style: AppText.small.copyWith(color: AppColors.textSecondary),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                for (final entry in candidate.satisfaction.entries)
                  Text(
                    '${nicknames[entry.key] ?? '참여자'} ${_dots(entry.value)}',
                    style: AppText.small.copyWith(color: AppColors.primaryDark),
                  ),
              ],
            ),
            // AI가 쓴 멤버별 이유 (AI가 실패하면 없음)
            for (final entry in candidate.reasons.entries)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${nicknames[entry.key] ?? '참여자'}: ${entry.value}',
                  style: AppText.small.copyWith(color: AppColors.ai),
                ),
              ),
            const SizedBox(height: 10),
            // 카드를 누르면 '괜찮아요' 선택, 이 버튼은 상세 화면
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onDetail,
                icon: const Icon(Icons.map_outlined, size: 17),
                label: const Text('코스 자세히 보기'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  textStyle: AppText.caption.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 확정된 코스 + 코스 자세히 보기(게스트도) + 일정 탭으로 이동(회원만)
class GroupConfirmedSection extends StatelessWidget {
  final GroupSession session;

  /// 모임 참여자 (코스 상세의 멤버별 만족도·이유에 닉네임을 보여 준다)
  final List<GroupMember> members;

  const GroupConfirmedSection({super.key, required this.session, this.members = const []});

  void _openSchedules(BuildContext context) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    HomeScreen.tabRequest.value = HomeScreen.scheduleTab;
  }

  /// 확정된 코스의 순서·지도·장소 정보. 일정 탭은 회원 전용이라 게스트는 여기서 본다.
  void _openDetail(BuildContext context, GroupCandidate winner) {
    final round = session.round;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GroupCandidateDetailScreen(
          session: session,
          candidate: winner,
          nicknames: {for (final m in members) m.userId: m.nickname},
          approvers: [
            for (final m in members)
              if ((m.votesIn(round) ?? const []).contains(winner.id)) m.nickname,
          ],
          selected: false,
          canSelect: false,
          confirmed: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final winner = session.confirmedCandidate;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('🎉 코스가 확정됐어요!', style: AppText.title3),
          const SizedBox(height: 4),
          Text(
            isMemberLoggedIn ? '참여한 모두의 일정에 등록했어요' : '코스 순서와 장소 정보를 자세히 볼 수 있어요',
            style: AppText.caption,
          ),
          if (session.confirmReason != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                session.confirmReason!,
                style: AppText.caption.copyWith(color: AppColors.primaryDark),
              ),
            ),
          if (winner != null) ...[
            const SizedBox(height: 12),
            Text(winner.title, style: AppText.bodyStrong),
            const SizedBox(height: 8),
            for (final stop in winner.stops)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${stop.category} · ${stop.timeRange}  ${stop.name}',
                  style: AppText.label.copyWith(color: AppColors.textPrimary),
                ),
              ),
          ],
          const SizedBox(height: 12),
          // 게스트는 일정 탭(회원 전용)에 못 들어가므로 코스 상세를 주 버튼으로
          if (winner != null)
            SizedBox(
              width: double.infinity,
              child: isMemberLoggedIn
                  ? OutlinedButton.icon(
                      onPressed: () => _openDetail(context, winner),
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: const Text('코스 자세히 보기'),
                    )
                  : ElevatedButton.icon(
                      onPressed: () => _openDetail(context, winner),
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: const Text('코스 자세히 보기'),
                    ),
            ),
          if (isMemberLoggedIn) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => _openSchedules(context),
                child: const Text('일정에서 보기'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 후보 카드의 작은 이름표 (기준, AI 맞춤)
class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  final Color background;

  const _Tag(this.text, {required this.color, required this.background});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(text, style: AppText.small.copyWith(color: color, fontWeight: FontWeight.w600)),
    );
  }
}
