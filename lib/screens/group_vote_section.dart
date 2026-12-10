import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../services/group_course_reasons.dart';
import '../services/group_service.dart';
import '../utils/kst.dart';
import '../widgets/group_reservation_row.dart';
import '../widgets/primary_button.dart';
import 'group_candidate_detail_screen.dart';
import 'group_opinion_section.dart' show GroupConfirmedReasonBanner, GroupOpinionResults;
import 'group_course_edit.dart';
import 'home_screen.dart';
import 'login_required.dart';
import 'schedule_screen.dart';
import '../widgets/host_finish_button.dart';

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

  /// 2026-11-24 버그 점검 M16: 투표 대상 (설문을 낸 사람 + 투표한 사람). 과반·'모두 투표'를 이걸로 센다.
  List<GroupMember> get _voters => widget.session.votersAmong(widget.members);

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

  /// 방장: 투표 마감을 기다리지 않고 지금까지의 표로 정한다 (2026-11-26, 다시 추천하지 않는다)
  Future<void> _finishNow() async {
    final waiting = [
      for (final m in _voters)
        if (m.votesIn(widget.session.round) == null) m.nickname,
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('투표를 지금 마칠까요?'),
        content: Text(
          '${waiting.isEmpty ? '' : '아직 ${waiting.join(', ')}님이 투표하지 않았어요. '}'
          '지금까지의 표로 가장 많이 고른 코스를 정하고, 새 후보는 만들지 않아요.',
          style: AppText.body,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('지금 마치기')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _submitting = true);
    try {
      await GroupService().finishVotingNow(widget.session.id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('투표를 마치지 못했어요.\n${groupErrorMessage(e)}')),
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

    // 모두 투표했는데 과반이 없을 때의 안내는 여기(위쪽 상자)가 아니라 팝업으로 띄운다 (VoteStallPopup, 2026-11-26)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('괜찮은 코스를 모두 골라 주세요', style: AppText.title3),
        const SizedBox(height: 4),
        // G8: 주인공이 투표 대상이면 주인공이 투표한 뒤에 확정된다 (GroupService.pendingHonoree)
        Text(
          _voters.any((m) => m.userId == session.honoreeId)
              ? '여러 개 골라도 돼요. 과반이 괜찮다고 한 코스가 나오면 확정돼요. (주인공이 투표한 뒤에)'
              : '여러 개 골라도 돼요. 과반이 괜찮다고 한 코스가 나오면 확정돼요.',
          style: AppText.caption,
        ),
        // 방장이 고른 구성과 달라진 이유 (예: 술집 대신 카페). 누가 그랬는지는 밝히지 않는다.
        if (session.candidates.map((c) => c.notice).firstWhere((n) => n.isNotEmpty, orElse: () => '')
            case final notice when notice.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline_rounded, size: 15, color: AppColors.primaryDark),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(notice, style: AppText.caption.copyWith(color: AppColors.primaryDark)),
                ),
              ],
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
        // 2026-11-26: 새 후보는 두 번까지 (GroupSession.maxVoteRounds). 마지막 묶음에서는 '다 별로예요'를 받지 않는다.
        if (session.isLastVoteRound)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '마지막 후보예요. 새 후보는 더 받을 수 없어서, 이 중에서 괜찮은 코스를 골라 주세요.',
              style: AppText.caption.copyWith(color: AppColors.primaryDark),
            ),
          )
        else ...[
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
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '새 후보는 ${session.newCandidatesLeft}번 더 받을 수 있어요',
              textAlign: TextAlign.center,
              style: AppText.small.copyWith(color: AppColors.textTertiary),
            ),
          ),
        ],
        // 방장은 투표 마감을 기다리지 않고 지금 정할 수 있다 (2026-11-26)
        if (session.isHost(widget.myUserId))
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: HostFinishButton(
              title: '투표 지금 마치기',
              subtitle: '마감 전에 지금까지의 표로 바로 정해요',
              busy: _submitting,
              onPressed: _finishNow,
            ),
          ),
      ],
    );
  }
}

/// 2026-11-26: 모두(투표 대상) 투표했는데 과반이 없으면 투표 영역 위쪽 안내 상자 대신 팝업으로 알린다
/// (단톡방 투표처럼 표가 바뀌기를 기다리는 중). 라운드마다 이 기기에서 한 번만 띄운다.
/// 대기실 본문을 감싸서 쓴다. 투표 영역은 목록 안이라 화면 밖으로 스크롤되면 사라질 수 있어서 바깥에 둔다.
/// - 다른 화면(후보 자세히 보기, 약속 정보 고치기 등)이 위에 있으면 대기실로 돌아왔을 때 띄운다.
/// - 과반이 나오거나 확정·새 후보로 넘어가면 떠 있던 팝업을 저절로 닫는다.
class VoteStallPopup extends StatefulWidget {
  /// 이 모임 (못 불러왔거나 삭제됐으면 null)
  final GroupSession? session;
  final List<GroupMember> members;
  final Widget child;

  const VoteStallPopup({
    super.key,
    required this.session,
    required this.members,
    required this.child,
  });

  @override
  State<VoteStallPopup> createState() => _VoteStallPopupState();
}

class _VoteStallPopupState extends State<VoteStallPopup> {
  /// 팝업을 확인한 라운드 ('모임:라운드'. 띄웠거나, 이 기기에서 전에 띄운 적이 있음)
  String? _checked;

  /// 떠 있는 팝업 (저절로 닫으려고 들고 있는다)
  Route<void>? _dialog;

  /// 팝업에 보여 줄 최신 모임 (자동으로 정하는 시각은 팝업이 뜬 뒤에 들어올 수 있다)
  ValueNotifier<GroupSession>? _live;

  @override
  void didUpdateWidget(VoteStallPopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 그리는 중에는 다른 화면(팝업)을 다시 그리게 할 수 없어서 다음 프레임에 넘긴다
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final session = widget.session;
      if (mounted && session != null) _live?.value = session;
    });
  }

  @override
  void dispose() {
    _close();
    _live?.dispose();
    super.dispose();
  }

  /// 팝업을 이번 라운드에 한 번 띄운다. 이 기기에서 전에 띄웠으면 다시 띄우지 않는다.
  Future<void> _maybeShow() async {
    final session = widget.session;
    if (!mounted || session == null || _dialog != null) return;
    final key = '${session.id}:${session.round}';
    if (_checked == key) return;
    _checked = key;

    final prefsKey = 'voteStallShown:$key';
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefsKey) == true) return;
    } catch (e) {
      debugPrint('과반 없음 팝업 기록 읽기 실패: $e');
    }
    if (!mounted) return;
    // 확인하는 사이 과반이 나왔거나 다른 화면이 위에 올라왔으면 지금은 띄우지 않는다 (돌아오면 다시 확인)
    final latest = widget.session;
    if (latest == null ||
        '${latest.id}:${latest.round}' != key ||
        !GroupService.isWaitingForMajority(latest, widget.members) ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      _checked = null;
      return;
    }
    if (prefs != null) unawaited(prefs.setBool(prefsKey, true));

    final live = _live ??= ValueNotifier(latest);
    live.value = latest;
    final navigator = Navigator.of(context, rootNavigator: true);
    // showDialog와 같은 팝업이지만, 저절로 닫을 수 있게 화면(route)을 직접 만들어 들고 있는다
    final route = DialogRoute<void>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      builder: (_) => ValueListenableBuilder<GroupSession>(
        valueListenable: live,
        builder: (_, session, __) => VoteStallDialog(session: session),
      ),
    );
    _dialog = route;
    await navigator.push(route);
    if (identical(_dialog, route)) _dialog = null;
  }

  /// 떠 있는 팝업을 닫는다 (과반이 나왔거나, 확정·새 후보로 넘어갔거나, 대기실을 나갈 때)
  void _close() {
    final route = _dialog;
    if (route == null) return;
    _dialog = null;
    // 그리는 중에는 화면을 닫을 수 없어서 다음 프레임에 닫는다
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = route.navigator;
      if (navigator == null || !route.isActive) return;
      if (route.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(route);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session != null && GroupService.isWaitingForMajority(session, widget.members)) {
      // 대기실이 맨 위 화면일 때만 (아니면 돌아왔을 때 다시 그려지면서 띄운다)
      if (ModalRoute.isCurrentOf(context) ?? true) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShow());
      }
    } else {
      _close();
    }
    return widget.child;
  }
}

/// '과반이 없어요' 팝업 내용 (2026-11-26: 투표 영역 위쪽 안내 상자에 있던 말).
/// 자동으로 정하는 시각을 아직 모르면(방금 모두 투표함) '10분 안에'라고 하고, 알게 되면 그 시각으로 바뀐다.
class VoteStallDialog extends StatelessWidget {
  final GroupSession session;

  const VoteStallDialog({super.key, required this.session});

  @override
  Widget build(BuildContext context) {
    final decideAt = session.stallDecideAt;
    return AlertDialog(
      title: const Text('과반이 없어요'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '모두 투표했지만 과반이 괜찮다고 한 코스가 아직 없어요. 다른 코스도 괜찮으면 더 골라 주세요.',
            style: AppText.body,
          ),
          const SizedBox(height: 10),
          Text(
            '과반이 나오면 바로 확정돼요. '
            '${decideAt == null ? '10분 안에' : formatDeadline(decideAt)} 과반이 없으면 가장 많이 고른 코스로 정해요. '
            '(같은 표면 ${session.honoreeId == null ? '' : '주인공이 고른 코스, 그다음 '}아무도 크게 아쉽지 않은 코스)',
            style: AppText.caption,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('확인'),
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

  /// [괜찮아요] 고르기·취소 (투표를 보내는 중이면 null)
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

  /// 만족도 0~1 → 말과 색 (예전 ●●● / ●●○ / ●○○과 같은 기준)
  static (String, Color) _fit(double value) => value >= 0.9
      ? ('잘 맞아요', AppColors.success)
      : value >= 0.5
          ? ('괜찮아요', AppColors.textSecondary)
          : ('조금 아쉬워요', AppColors.danger);

  @override
  Widget build(BuildContext context) {
    // 친구 순서는 참여 순서 (방장 먼저)
    final order = nicknames.keys.toList();
    int rank(String id) {
      final i = order.indexOf(id);
      return i < 0 ? order.length : i;
    }

    final memberIds = {...candidate.satisfaction.keys, ...candidate.reasons.keys}.toList()
      ..sort((a, b) => rank(a).compareTo(rank(b)));

    return Container(
      width: double.infinity,
      // 고르면 테두리가 2로 두꺼워져도 안의 내용은 움직이지 않게
      padding: EdgeInsets.all(selected ? 15 : 16),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: selected ? AppColors.primary : AppColors.divider,
          width: selected ? 2 : 1,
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
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  candidate.id,
                  style: AppText.label.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  candidate.title,
                  style: AppText.headline.copyWith(fontWeight: FontWeight.w700),
                ),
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
          const SizedBox(height: 12),
          // 장소는 시간·종류·이름만. 사진·평점은 [자세히 보기]에서.
          _StopTimeline(
            stops: candidate.stops,
            dotColor: selected ? AppColors.primary : AppColors.textTertiary,
          ),
          if (candidate.walkMinutes > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  const Icon(Icons.directions_walk_rounded, size: 15, color: AppColors.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                    '장소 사이 도보 약 ${candidate.walkMinutes}분',
                    style: AppText.small.copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          // 방장이 고른 칸 중 이 후보에서 빠진 칸 (걸어서 갈 만한 곳이 없거나 그 시간에 다 닫음)
          if (candidate.slotNote.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded, size: 15, color: AppColors.textSecondary),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      candidate.slotNote,
                      style: AppText.small.copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          // 누군가의 피할 것·못 먹는 음식과 부딪히는 곳 (누군지는 밝히지 않는다, 2026-11-25 사용 테스트 G4·G5)
          for (final caution in candidate.cautions)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.error_outline_rounded, size: 15, color: AppColors.primaryDark),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      caution,
                      style: AppText.small.copyWith(color: AppColors.primaryDark),
                    ),
                  ),
                ],
              ),
            ),
          // 친구별로 얼마나 맞는지 + AI가 쓴 이유 (AI가 실패하면 이유 없이 정도만)
          if (memberIds.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: BoxDecoration(
                color: AppColors.aiSoft,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.auto_awesome, size: 15, color: AppColors.ai),
                      const SizedBox(width: 6),
                      Text(
                        '친구들과 얼마나 맞을까요',
                        style: AppText.caption.copyWith(color: AppColors.ai, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  for (final id in memberIds)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  nicknames[id] ?? '참여자',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.caption.copyWith(
                                    color: AppColors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (candidate.satisfaction[id] != null) ...[
                                const SizedBox(width: 6),
                                _FitBadge(fit: _fit(candidate.satisfaction[id]!)),
                              ],
                            ],
                          ),
                          if ((candidate.reasons[id] ?? '').isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                candidate.reasons[id]!,
                                style: AppText.caption.copyWith(color: AppColors.textPrimary),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          if (approvers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '괜찮아요 ${approvers.length}명 · ${approvers.join(', ')}',
                style: AppText.small.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColors.primaryDark,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: onDetail,
                  style: TextButton.styleFrom(
                    backgroundColor: AppColors.surface,
                    minimumSize: const Size(0, 42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
                  ),
                  child: Text(
                    '자세히 보기',
                    style: AppText.label.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // '괜찮아요' 고르기·취소 (고르면 주황으로 채워진다)
              Expanded(
                child: Semantics(
                  selected: selected,
                  child: TextButton(
                    onPressed: onTap,
                    style: TextButton.styleFrom(
                      backgroundColor: selected ? AppColors.primary : AppColors.background,
                      foregroundColor: selected ? Colors.white : AppColors.textPrimary,
                      minimumSize: const Size(0, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        side: selected ? BorderSide.none : const BorderSide(color: AppColors.divider),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(selected ? Icons.check_rounded : Icons.thumb_up_outlined, size: 17),
                        const SizedBox(width: 4),
                        Text(
                          '괜찮아요',
                          style: AppText.label.copyWith(
                            color: selected ? Colors.white : AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 후보 코스의 장소들을 세로 타임라인으로: 점과 선 + "18:00 · 식사" + 장소 이름
class _StopTimeline extends StatelessWidget {
  final List<GroupStop> stops;
  final Color dotColor;

  const _StopTimeline({required this.stops, required this.dotColor});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < stops.length; i++)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 위아래 장소를 잇는 선 (첫 장소 위·마지막 장소 아래는 비운다)
                SizedBox(
                  width: 12,
                  child: Column(
                    children: [
                      Container(width: 2, height: 5, color: i == 0 ? null : AppColors.divider),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                      ),
                      Expanded(
                        child: Container(width: 2, color: i == stops.length - 1 ? null : AppColors.divider),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: i == stops.length - 1 ? 0 : 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${stops[i].timeRange.split('~').first.trim()} · ${stops[i].category}',
                          style: AppText.caption,
                        ),
                        Text(stops[i].name, style: AppText.bodyStrong),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 친구 한 명과 얼마나 맞는지 (잘 맞아요 / 괜찮아요 / 조금 아쉬워요). 민트 상자 위라 흰 바탕.
class _FitBadge extends StatelessWidget {
  final (String, Color) fit;

  const _FitBadge({required this.fit});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: const ShapeDecoration(shape: StadiumBorder(), color: AppColors.background),
      child: Text(
        fit.$1,
        style: AppText.small.copyWith(color: fit.$2, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 확정된 코스 + 코스 자세히 보기(게스트도) + 일정 탭으로 이동(회원만)
class GroupConfirmedSection extends StatelessWidget {
  final GroupSession session;

  /// 모임 참여자 (코스 상세의 멤버별 만족도·이유에 닉네임을 보여 준다)
  final List<GroupMember> members;

  /// 나 (수정 제안의 찬반·취소 버튼)
  final String? myUserId;

  const GroupConfirmedSection({super.key, required this.session, this.members = const [], this.myUserId});

  void _openSchedules(BuildContext context) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    HomeScreen.tabRequest.value = HomeScreen.scheduleTab;
    // 일정 탭 목록 대신 이 모임의 일정 상세를 바로 연다 (2026-12-09)
    ScheduleScreen.openRequest.value = ScheduleScreen.groupRequest(session.id);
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
          myUserId: myUserId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final winner = session.confirmedCandidate;
    final changed = winner == null ? const <String>{} : GroupConfirmedReasonBanner.changedPlaces(winner);
    // 2026-12-07 예약 담당 (docs/specs/reservation.md 4절): 예약 필수·추천인 곳은 누가 예약할지 정한다
    final reservable = {
      for (final (stop, hint) in GroupReservationRow.stopsOf(session, Kst.now())) stop.reservationKey: hint,
    };
    final myNickname = members.where((m) => m.userId == myUserId).map((m) => m.nickname).firstOrNull ?? '참여자';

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
          // 2026-12-03 최종 방식: 의견으로 바뀐 곳 + 내 의견이 어떻게 됐는지 (누가 냈는지는 밝히지 않는다)
          if (session.opinionFlow)
            GroupOpinionResults(
              session: session,
              myUserId: myUserId,
              myRequestIds: {
                for (final m in members)
                  if (m.userId == myUserId)
                    for (final r in m.requests) r.id,
              },
            ),
          if (winner != null) ...[
            const SizedBox(height: 12),
            Text(winner.title, style: AppText.bodyStrong),
            if (reservable.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Text('예약이 필요한 곳은 한 사람이 맡아 주세요. 예약하면 모두에게 표시돼요.', style: AppText.caption),
              ),
            // 2026-12-10 시안: 합친 뒤 AI가 다시 쓴 이유를 의견 받기 때와 같은 띠로, 바뀐 칸에는 '바뀜'
            if (session.opinionFlow) ...[
              const SizedBox(height: 8),
              GroupConfirmedReasonBanner(session: session, candidate: winner, myUserId: myUserId),
            ],
            const SizedBox(height: 8),
            for (final stop in winner.stops) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text.rich(
                  TextSpan(
                    text: '${stop.category} · ${stop.timeRange}  ${stop.name}',
                    children: [
                      if (session.opinionFlow && changed.contains(stop.name))
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.successSoft,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              GroupCourseReasons.opinionSwapBadge,
                              style: AppText.small.copyWith(color: AppColors.success, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                    ],
                  ),
                  style: AppText.label.copyWith(color: AppColors.textPrimary),
                ),
              ),
              if (reservable[stop.reservationKey] case final hint?)
                GroupReservationRow(
                  key: ValueKey('reservation_${stop.reservationKey}'),
                  session: session,
                  stop: stop,
                  hint: hint,
                  myUserId: myUserId,
                  myNickname: myNickname,
                ),
            ],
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
          // 확정 뒤에도 다 같이 고치기: 각자 수정 요청 → 요청마다 찬반 → 통과한 것만 합쳐 모두의 코스에 반영
          if (winner != null) ...[
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 12),
            // 의견 받기로 정한 모임(2026-12-03 최종 방식)은 확정 뒤 방장이 정한다 (친구는 방장에게 제안)
            Text(session.opinionFlow ? '코스 고치기' : '다 같이 코스 고치기', style: AppText.headline),
            const SizedBox(height: 2),
            Text(
                // 2026-12-08 B안: 확정 뒤에는 방장만 고친다 (친구 제안 버튼은 12/7에 뺐고, 일정 탭의 '내 일정만' 고치기도 없앴다)
                session.opinionFlow
                    ? session.isHost(myUserId)
                        ? '방장은 바로 고칠 수 있어요. 고치면 친구들 일정도 같이 바뀌고 알림이 가요.'
                        : '방장이 고치면 모두의 코스와 내 일정이 같이 바뀌어요.'
                    : '바꾸고 싶은 곳을 요청하면 30분 동안 반대를 받아요. 반대가 찬성보다 많지 않으면 모두의 코스에 반영돼요 '
                        '(과반이 찬성하면 바로). 방장이 고친 곳은 바로 반영되고, 찬반 중인 요청은 바뀐 코스 위에 이어서 받아요.',
                style: AppText.caption),
            const SizedBox(height: 10),
            CourseEditPanel(session: session, members: members, myUserId: myUserId),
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
