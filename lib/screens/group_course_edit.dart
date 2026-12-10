import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/group.dart';
import '../models/models.dart';
import '../services/course_api_service.dart';
import '../services/group_service.dart';
import '../services/place_info_service.dart';
import 'api_course_recommend_screen.dart';
import 'group_edit_chat_screen.dart';

/// 확정 코스 공동 편집 (docs/specs/group_recommend.md 7번)
/// 각자 바꾸고 싶은 곳을 요청하면 한 화면에 요청마다 카드로 보여 주고 따로 찬반한다.
/// 찬성 과반이면 바로 통과, 아니면 마지막 요청부터 30분 뒤 반대가 찬성보다 많지 않은 요청을 합쳐 모두의 코스에 반영한다
/// (2026-11-26 모임 시나리오 시험: 과반 찬성을 10분 기다리면 요청 대부분이 시간이 다 돼서 빠졌다. 이제 반대하는 사람만 누르면 된다).
/// 방장이 올린 요청은 투표 없이, 다른 요청이 찬반 중이어도 바로 반영된다 (2026-11-24 버그 점검 H7).
/// 의견 받기로 정한 모임(2026-12-03 최종 방식)은 찬반 없이 방장이 정한다: 방장은 바로 고치고,
/// 친구는 방장에게 제안하고, 방장이 [받기]·[안 받기]를 누른다.
/// 2026-12-07부터 친구의 제안 버튼은 빠졌고, 2026-12-08 B안부터 일정 탭의 연필도 방장만 쓴다
/// (방장은 모두의 코스를 고치고 [openHostCourseEditor], 친구 일정에는 '코스는 방장 ○○님이 고쳐요' 한 줄).
class CourseEditPanel extends StatefulWidget {
  final GroupSession session;
  final List<GroupMember> members;
  final String? myUserId;

  const CourseEditPanel({
    super.key,
    required this.session,
    required this.members,
    required this.myUserId,
  });

  @override
  State<CourseEditPanel> createState() => _CourseEditPanelState();
}

class _CourseEditPanelState extends State<CourseEditPanel> {
  final GroupService _groupService = GroupService();
  bool _opening = false;
  bool _voting = false;

  GroupSession get session => widget.session;

  void _show(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// 확정 코스(이미 요청했으면 내 요청)를 편집 화면(다시 추천·직접 찾기·빼기·순서)으로 열고,
  /// 저장하면 수정 요청으로 보낸다.
  /// 2026-11-24 버그 점검 H8: 연 때의 코스와 번호를 같이 보내서, 그사이 다른 수정이 반영돼도 바꾼 칸만 반영되게 한다.
  Future<void> _request() async {
    final winner = session.confirmedCandidate;
    if (winner == null || _opening) return;
    setState(() => _opening = true);

    final openedVersion = session.courseVersion;
    final mine = session.activeProposalOf(widget.myUserId);
    CourseFlowData? data;
    RecommendedCourse? course;
    try {
      data = await _groupService.courseEditFlowData(session);
      course = await _toCourse(winner, mine?.stops ?? winner.stops);
    } catch (e) {
      debugPrint('코스 수정 요청 열기 실패: $e');
    }
    if (!mounted) return;
    setState(() => _opening = false);
    if (data == null || course == null) {
      _show('코스를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.');
      return;
    }

    // AI에게 말로 요청하는 채팅 화면. 위의 '직접 편집'으로 기존 편집 화면도 열 수 있다.
    final sent = await Navigator.of(context).push<RecommendedCourse>(
      MaterialPageRoute(
        builder: (_) => GroupEditChatScreen(
          data: data!,
          course: course!,
          confirmedStops: winner.stops,
          hasMine: mine != null,
          onSubmit: (edited) async {
            final changes = describeChanges(winner.stops, edited.stops);
            if (changes.isEmpty) throw Exception('바뀐 곳이 없어요. 장소를 바꾸거나 빼 보세요.');
            await _groupService.proposeCourseEdit(
              sessionId: session.id,
              title: winner.title,
              stops: [for (final s in edited.stops) _toGroupStop(s)],
              changes: changes,
              baseStops: winner.stops,
              baseVersion: openedVersion,
            );
          },
        ),
      ),
    );
    if (sent != null && mounted) {
      // 2026-11-24 버그 점검 H7: 방장이 올린 요청은 다른 요청이 찬반 중이어도 바로 반영된다 (문구와 동작을 맞춤)
      _show(session.isHost(widget.myUserId)
          ? '방장 요청이라 바로 반영했어요.'
          : session.opinionFlow
              ? '방장에게 제안했어요. 방장이 받으면 모두의 코스에 반영돼요.'
              : '수정 요청을 올렸어요. 30분 동안 반대가 찬성보다 많지 않으면 모두의 코스에 반영돼요.');
    }
  }

  /// 방장: 마감을 기다리지 않고 지금 정리 (통과한 요청만 반영)
  Future<void> _finishNow() async {
    setState(() => _voting = true);
    try {
      await _groupService.finishCourseEdits(session.id);
    } catch (e) {
      if (mounted) _show(groupErrorMessage(e));
    }
    if (mounted) setState(() => _voting = false);
  }

  Future<void> _vote(CourseEditProposal p, bool approve) async {
    setState(() => _voting = true);
    try {
      await _groupService.voteCourseEdit(sessionId: session.id, proposalId: p.id, approve: approve);
    } catch (e) {
      if (mounted) _show(groupErrorMessage(e));
    }
    if (mounted) setState(() => _voting = false);
  }

  Future<void> _close(CourseEditProposal p, {required bool apply}) async {
    setState(() => _voting = true);
    try {
      await _groupService.closeCourseEdit(sessionId: session.id, proposalId: p.id, apply: apply);
    } catch (e) {
      if (mounted) _show(groupErrorMessage(e));
    }
    if (mounted) setState(() => _voting = false);
  }

  /// 확정 코스([stops]: 확정 코스나 내 요청) → 편집 화면용 코스. 사진·평점은 Google에서 다시 가져온다.
  static Future<RecommendedCourse> _toCourse(GroupCandidate winner, List<GroupStop> from) async {
    final placeInfo = PlaceInfoService();
    final stops = await Future.wait(from.map((s) async {
      final kind = CourseApiService.stopKinds[s.category];
      final base = CourseStop(
        category: s.category,
        timeRange: s.timeRange,
        name: s.name,
        info: s.info,
        icon: kind?.$2 ?? Icons.place,
        color: kind?.$3 ?? AppColors.primary,
        x: s.x,
        y: s.y,
        placeUrl: s.placeUrl,
        reason: s.reason,
      );
      try {
        final info = await placeInfo.lookupStopResolving(base);
        if (info == null) return base;
        return CourseStop(
          category: base.category,
          timeRange: base.timeRange,
          name: base.name,
          info: base.info,
          icon: base.icon,
          color: base.color,
          x: base.x,
          y: base.y,
          placeUrl: base.placeUrl,
          reason: base.reason,
          photoUrl: placeInfo.photoUrlOf(info),
          rating: info.rating,
          ratingCount: info.userRatingCount,
          googlePlaceId: info.id,
        );
      } catch (_) {
        return base;
      }
    }));

    return RecommendedCourse(
      headerTitle: winner.title,
      estimatedDuration: '',
      detail: const PlaceDetail(
        category: '',
        rating: 0,
        reviewCount: 0,
        description: '',
        hours: '',
        menu: '',
        priceRange: '',
        facility: '',
        icon: Icons.place,
        color: AppColors.primary,
      ),
      detailStopIndex: -1,
      stops: stops,
      aiGenerated: winner.aiGenerated,
    );
  }

  static GroupStop _toGroupStop(CourseStop s) {
    // 카카오 가게 링크(https://place.map.kakao.com/123)의 끝 번호가 장소 id
    final id = s.placeUrl.isEmpty ? s.name : s.placeUrl.split('/').last;
    return GroupStop(
      category: s.category,
      timeRange: s.timeRange,
      name: s.name,
      info: s.info,
      placeId: id,
      placeUrl: s.placeUrl,
      x: s.x,
      y: s.y,
      reason: s.reason,
    );
  }

  /// 2026-11-24 버그 점검 H8: 내 요청이 다른 수정과 겹쳐 방금 빠졌으면 그 이유 (다음 수정이 반영되기 전까지 보인다)
  String? get _myDroppedNote {
    final mineAll = [
      for (final p in session.editProposals)
        if (p.byUserId == widget.myUserId) p,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final last = mineAll.lastOrNull;
    if (last == null || last.status != CourseEditStatus.rejected || last.note.isEmpty) return null;
    // 의견 받기 모임: 방장이 안 받은 제안은 코스가 그대로여도 알린다 (새로 제안하기 전까지)
    if (session.opinionFlow && last.note == GroupService.declinedNote) return last.note;
    return last.baseVersion + 1 == session.courseVersion ? last.note : null;
  }

  @override
  Widget build(BuildContext context) {
    final active = session.activeProposals;
    final mine = session.activeProposalOf(widget.myUserId);
    final isHost = session.isHost(widget.myUserId);
    final nicknames = {for (final m in widget.members) m.userId: m.nickname};
    final droppedNote = mine == null ? _myDroppedNote : null;
    // 의견 받기 모임은 방장이 정한다 (찬반·마감 없음)
    final hostDecides = session.opinionFlow;
    final what = hostDecides ? '제안' : '요청';

    final requestButton = OutlinedButton.icon(
      onPressed: _opening || _voting ? null : _request,
      icon: _opening
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.edit_outlined, size: 18),
      label: Text(_opening
          ? '코스 불러오는 중...'
          : mine != null
              ? '내 $what 고치기'
              : isHost
                  ? '코스 고치기 (방장은 바로 반영)'
                  : hostDecides
                      ? '방장에게 바꾸고 싶은 곳 제안하기'
                      : active.isEmpty
                          ? '바꾸고 싶은 곳 요청하기'
                          : '나도 바꾸고 싶은 곳 요청하기'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (active.isNotEmpty && hostDecides) ...[
          Text('방장에게 온 제안 ${active.length}개', style: AppText.bodyStrong),
          const SizedBox(height: 2),
          Text(
            isHost
                ? '받으면 바로 모두의 코스에 반영돼요. 안 받으면 올린 친구에게 알려 줘요.'
                : '방장이 받으면 모두의 코스에 반영돼요.',
            style: AppText.caption,
          ),
        ] else if (active.isNotEmpty) ...[
          // 요청마다 따로 찬반한다. 반대하는 사람만 눌러도 된다 (2026-11-26).
          Text(
            '수정 요청 ${active.length}개 · 반대하면 눌러 주세요',
            style: AppText.bodyStrong,
          ),
          const SizedBox(height: 2),
          Text(
            '과반이 찬성하면 바로 반영돼요. 아니면'
            '${session.editRoundUntil == null ? ' 30분 뒤' : ' ${formatDeadline(session.editRoundUntil!)}'}에 '
            '반대가 찬성보다 많지 않은 요청을 합쳐서 모두의 코스가 바뀌어요.',
            style: AppText.caption,
          ),
        ],
        if (active.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final p in active) ...[
            _ProposalCard(
              proposal: p,
              memberCount: widget.members.length,
              nicknames: nicknames,
              myUserId: widget.myUserId,
              isHost: isHost,
              hostDecides: hostDecides,
              busy: _voting,
              onVote: (approve) => _vote(p, approve),
              onApplyNow: () => _close(p, apply: true),
              onCancel: () => _close(p, apply: false),
            ),
            const SizedBox(height: 10),
          ],
          if (isHost && !hostDecides)
            TextButton(
              onPressed: _voting ? null : _finishNow,
              style: TextButton.styleFrom(foregroundColor: AppColors.primary),
              child: const Text('기다리지 않고 지금 정리하기 (통과한 요청만 반영)'),
            ),
        ] else if (session.lastEditChanges.isNotEmpty) ...[
          Text('최근에 바뀐 곳', style: AppText.small.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: 2),
          for (final c in session.lastEditChanges)
            Text('· $c', style: AppText.caption),
          const SizedBox(height: 8),
        ],
        if (droppedNote != null) ...[
          Text(
            '내 $what은 빠졌어요. $droppedNote',
            style: AppText.caption.copyWith(color: AppColors.danger),
          ),
          const SizedBox(height: 8),
        ],
        // 2026-12-07: 의견 받기 모임은 확정 뒤 방장만 고친다 (친구의 '방장에게 제안' 버튼은 뺐다).
        // 2026-12-08 B안: 일정 탭에서 '내 일정만' 고치기도 없앴다 (고친 사람만 친구들과 다른 가게가 됐다)
        if (!session.isPast && (isHost || !hostDecides || mine != null))
          requestButton
        else if (!session.isPast && hostDecides)
          const Text(
            '확정된 코스는 방장이 고쳐요. 바꾸고 싶은 곳은 방장에게 말해 주세요.',
            style: AppText.caption,
          ),
      ],
    );
  }
}


/// 수정 요청 하나: 그 사람이 바꾼 곳, 그 요청대로라면 바뀌는 코스, 찬성 현황, 찬성/반대 버튼
/// 통과한 요청은 찬반 버튼 대신 "통과" 표시 (다른 요청이 정해지면 함께 반영)
class _ProposalCard extends StatelessWidget {
  final CourseEditProposal proposal;
  final int memberCount;
  final Map<String, String> nicknames;
  final String? myUserId;
  final bool isHost;

  /// 의견 받기 모임: 찬반 없이 방장이 [받기]·[안 받기]로 정한다 (2026-12-03 최종 방식)
  final bool hostDecides;
  final bool busy;
  final ValueChanged<bool> onVote;
  final VoidCallback onApplyNow;

  /// 올린 사람: 취소 / 의견 받기 모임의 방장: 안 받기 (서비스가 누가 눌렀는지로 가른다)
  final VoidCallback onCancel;

  const _ProposalCard({
    required this.proposal,
    required this.memberCount,
    required this.nicknames,
    required this.myUserId,
    required this.isHost,
    this.hostDecides = false,
    required this.busy,
    required this.onVote,
    required this.onApplyNow,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final needed = CourseEditProposal.needed(memberCount);
    final approved = proposal.approvedBy(myUserId);
    final rejected = proposal.rejectedBy(myUserId);
    final mine = proposal.byUserId == myUserId;
    final passed = proposal.status == CourseEditStatus.accepted;
    String names(List<String> ids) => ids.map((u) => nicknames[u] ?? '참여자').join(', ');
    if (hostDecides) return _hostDecidesCard(mine: mine);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: passed ? AppColors.primarySoft : AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: passed ? AppColors.primary : AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  mine ? '${proposal.byNickname}님(나)의 수정 요청' : '${proposal.byNickname}님의 수정 요청',
                  style: AppText.bodyStrong,
                ),
              ),
              if (passed)
                Text('통과', style: AppText.label.copyWith(color: AppColors.primary, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 6),
          for (final c in proposal.changes)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text('· $c', style: AppText.label.copyWith(color: AppColors.textPrimary)),
            ),
          const SizedBox(height: 8),
          Text('이 요청대로라면', style: AppText.small.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: 2),
          for (final s in proposal.stops)
            Text('${s.category} · ${s.timeRange}  ${s.name}', style: AppText.caption),
          const SizedBox(height: 10),
          Text(
            passed
                ? '통과했어요. 다른 요청이 정해지면 함께 반영돼요.'
                : '찬성 ${proposal.approvals.length} · 반대 ${proposal.rejections.length} · '
                    '찬성 $needed명이면 바로, 아니면 마감에 반대가 더 많지 않으면 반영'
                    '${proposal.rejections.isEmpty ? '' : ' (반대: ${names(proposal.rejections)})'}',
            style: AppText.small.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w600),
          ),
          if (proposal.approvals.isNotEmpty)
            Text('찬성: ${names(proposal.approvals)}', style: AppText.small.copyWith(color: AppColors.textSecondary)),
          if (!passed) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _VoteButton(
                    label: '찬성',
                    icon: Icons.thumb_up_alt_outlined,
                    selected: approved,
                    onTap: busy ? null : () => onVote(true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _VoteButton(
                    label: '반대',
                    icon: Icons.thumb_down_alt_outlined,
                    selected: rejected,
                    onTap: busy || mine ? null : () => onVote(false),
                  ),
                ),
              ],
            ),
          ],
          if (mine || (isHost && !passed))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (mine)
                    TextButton(onPressed: busy ? null : onCancel, child: const Text('요청 취소')),
                  if (isHost && !passed)
                    TextButton(
                      onPressed: busy ? null : onApplyNow,
                      style: TextButton.styleFrom(foregroundColor: AppColors.primary),
                      child: const Text('방장 권한으로 통과'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

extension on _ProposalCard {
  /// 의견 받기 모임의 제안 카드: 바꾼 곳 + 그 제안대로라면 바뀌는 코스 + [받기]/[안 받기] 또는 [제안 취소]
  Widget _hostDecidesCard({required bool mine}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            mine ? '${proposal.byNickname}님(나)의 제안' : '${proposal.byNickname}님의 제안',
            style: AppText.bodyStrong,
          ),
          const SizedBox(height: 6),
          for (final c in proposal.changes)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text('· $c', style: AppText.label.copyWith(color: AppColors.textPrimary)),
            ),
          const SizedBox(height: 8),
          Text('이 제안대로라면', style: AppText.small.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: 2),
          for (final s in proposal.stops)
            Text('${s.category} · ${s.timeRange}  ${s.name}', style: AppText.caption),
          if (!isHost) ...[
            const SizedBox(height: 10),
            Text(
              '방장이 정하기를 기다리는 중이에요',
              style: AppText.small.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w600),
            ),
          ],
          if (mine || isHost)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (mine)
                    TextButton(onPressed: busy ? null : onCancel, child: const Text('제안 취소'))
                  else ...[
                    TextButton(
                      onPressed: busy ? null : onCancel,
                      style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                      child: const Text('안 받기'),
                    ),
                    const SizedBox(width: 4),
                    ElevatedButton(
                      onPressed: busy ? null : onApplyNow,
                      child: const Text('받기'),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _VoteButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  const _VoteButton({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        backgroundColor: selected ? AppColors.primarySoft : null,
        foregroundColor: selected ? AppColors.primaryDark : null,
        side: BorderSide(color: selected ? AppColors.primary : AppColors.divider),
      ),
    );
  }
}

/// 방장이 확정 코스를 편집 화면(다시 추천·직접 찾기·삭제·순서)으로 바로 고친다 (2026-12-08 B안: 일정 탭의 연필).
/// 모임 화면의 [코스 고치기]와 같은 재료(모두의 취향·못 먹는 것·가장 낮은 예산, [GroupService.courseEditFlowData])로
/// 다시 추천하고, 같은 저장([GroupService.proposeCourseEdit], 방장은 바로 반영)을 써서 친구 일정도 같이 바뀌고
/// '확정 코스가 수정됐어요' 알림이 간다. [friendNames]: 편집 화면 위 안내에 넣을 친구 이름.
/// [onLoaded]: 코스를 다 불러와 편집 화면을 열기 직전 (부르는 쪽의 불러오는 중 표시를 끈다).
/// 저장하고 닫았으면 true, 그냥 닫았으면 false. 코스를 불러오지 못하면 예외.
Future<bool> openHostCourseEditor(
  BuildContext context, {
  required GroupSession session,
  required List<String> friendNames,
  VoidCallback? onLoaded,
}) async {
  final winner = session.confirmedCandidate;
  if (winner == null) throw Exception('확정된 코스가 없어요.');
  final service = GroupService();
  // H8: 연 때의 코스·번호를 같이 보내서, 그사이 다른 수정이 반영돼도 바꾼 칸만 반영되게 한다
  final openedVersion = session.courseVersion;
  final data = await service.courseEditFlowData(session);
  final course = await _CourseEditPanelState._toCourse(winner, winner.stops);
  onLoaded?.call();
  if (!context.mounted) return false;

  final names = [
    for (final n in friendNames)
      if (n.trim().isNotEmpty) n.trim(),
  ];
  final edited = await Navigator.of(context).push<RecommendedCourse>(
    MaterialPageRoute(
      builder: (_) => ApiCourseRecommendScreen(
        data: data,
        isAlternate: false,
        preloaded: Future.value(course),
        editTitle: '모임 코스 편집',
        saveLabel: '모두의 코스로 저장',
        editNote: names.isEmpty
            ? '저장하면 친구들 일정도 같이 바뀌고 알림이 가요'
            : '저장하면 ${names.join('·')}님 일정도 같이 바뀌고 알림이 가요',
        onSave: (edited) async {
          final changes = describeChanges(winner.stops, edited.stops);
          if (changes.isEmpty) throw Exception('바뀐 곳이 없어요. 장소를 바꾸거나 빼 보세요.');
          await service.proposeCourseEdit(
            sessionId: session.id,
            title: winner.title,
            stops: [for (final s in edited.stops) _CourseEditPanelState._toGroupStop(s)],
            changes: changes,
            baseStops: winner.stops,
            baseVersion: openedVersion,
          );
        },
      ),
    ),
  );
  return edited != null;
}

/// 원래 코스와 고친 코스를 비교해 무엇이 바뀌었는지 한 줄씩 (예: "카페: 스타벅스 → 블루보틀", "활동 빼기 (서울숲)")
/// 2026-11-24 버그 점검 H8: 합치기(GroupService.mergeEdits)와 같은 기준으로 칸마다 비교한다. [before]는 편집을 연 때의 코스.
List<String> describeChanges(List<GroupStop> before, List<CourseStop> after) => GroupService.describeSlots(
      [for (final s in before) (s.category, s.name)],
      [for (final s in after) (s.category, s.name)],
    );
